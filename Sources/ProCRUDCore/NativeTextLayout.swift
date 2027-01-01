import AppKit
import ProPresenterProto

/// The cap-height-based layout used by native 22 text without font scaling.
final class NativeTextLayout: NSObject, NSLayoutManagerDelegate {
	private let storage: NSTextStorage
	private let manager = NativeLayoutManager()
	private let usesFragmentHeight: Bool
	private let container: NSTextContainer
	private(set) var alignmentBounds = CGRect.null

	init(_ text: NSAttributedString, width: CGFloat, usesFragmentHeight: Bool) {
		self.usesFragmentHeight = usesFragmentHeight
		storage = NSTextStorage(attributedString: text)
		container = NSTextContainer(size: CGSize(width: width, height: .greatestFiniteMagnitude))
		super.init()
		container.lineFragmentPadding = 0
		manager.delegate = self
		storage.addLayoutManager(manager)
		manager.addTextContainer(container)
		manager.ensureLayout(for: container)
		manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { rect, used, _, glyphs, _ in
			let metrics = self.lineMetrics(for: glyphs, fragmentHeight: rect.height)
			// Leading precedes the cap-height-centered body. Include the corrected
			// body of every line when aligning the entire text block.
			self.alignmentBounds = self.alignmentBounds.union(CGRect(
				x: used.minX,
				y: rect.minY + metrics.inset,
				width: used.width,
				height: metrics.height,
			))
		}
	}

	func offset(in height: CGFloat, alignment: Rv_Data_Graphics.Text.VerticalAlignment) -> CGFloat {
		switch alignment {
		case .middle: height / 2 - alignmentBounds.midY
		case .bottom: height - alignmentBounds.maxY
		case .top, .UNRECOGNIZED: -alignmentBounds.minY
		}
	}

	func draw(in rect: CGRect, offset: CGFloat) {
		guard let context = NSGraphicsContext.current?.cgContext else { return }
		NSGraphicsContext.saveGraphicsState()
		defer { NSGraphicsContext.restoreGraphicsState() }
		// Composite the glyphs as a unit. Begin before clipping so that a
		// fractional content edge masks the text only once.
		context.beginTransparencyLayer(in: rect.integral, auxiliaryInfo: nil)
		defer { context.endTransparencyLayer() }
		context.translateBy(x: rect.minX, y: rect.maxY)
		context.scaleBy(x: 1, y: -1)
		// A full turn leaves layout unchanged but preserves Core Graphics'
		// glyph-edge coverage in both the 22 beta and 22.2 exports.
		context.rotate(by: 2 * .pi)
		context.clip(to: CGRect(origin: .zero, size: rect.size))
		NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
		if usesFragmentHeight {
			let bodyOrigin = offset + alignmentBounds.minY
			manager.underlineOffset = bodyOrigin.rounded() - bodyOrigin
		}
		manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: CGPoint(x: 0, y: offset))
	}

	func layoutManager(
		_ layoutManager: NSLayoutManager,
		lineSpacingAfterGlyphAt glyphIndex: Int,
		withProposedLineFragmentRect rect: NSRect,
	) -> CGFloat {
		let attributes = storage.attributes(at: layoutManager.characterIndexForGlyph(at: glyphIndex), effectiveRange: nil)
		return ((attributes[.paragraphStyle] as? NSParagraphStyle)?.lineSpacing ?? 0)
			+ ((attributes[.font] as? NSFont)?.leading ?? 0)
	}

	func layoutManager(
		_ layoutManager: NSLayoutManager,
		shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
		lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
		baselineOffset: UnsafeMutablePointer<CGFloat>,
		in textContainer: NSTextContainer,
		forGlyphRange glyphRange: NSRange,
	) -> Bool {
		let metrics = lineMetrics(for: glyphRange, fragmentHeight: lineFragmentRect.pointee.height)
		let bodyBaseline = baselineOffset.pointee - metrics.inset
		let correction = (metrics.height + metrics.capHeight) / 2 - bodyBaseline
		if metrics.capHeight > 0, metrics.height > 0, bodyBaseline > 0, abs(correction) <= metrics.height {
			baselineOffset.pointee += correction
		}
		return true
	}

	private func lineMetrics(for glyphs: NSRange, fragmentHeight: CGFloat) -> (capHeight: CGFloat, height: CGFloat, inset: CGFloat) {
		let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
		var capHeight: CGFloat = 0
		var descender: CGFloat = 0
		var defaultHeight: CGFloat = 0
		storage.enumerateAttribute(.font, in: characters) { value, _, _ in
			guard let font = value as? NSFont else { return }
			capHeight = max(capHeight, font.capHeight)
			descender = min(descender, font.descender)
			if !self.usesFragmentHeight {
				defaultHeight = max(defaultHeight, self.manager.defaultLineHeight(for: font))
			}
		}
		// 22.2 keeps fractional leading from TextKit. Paragraph spacing
		// precedes the line, and a tall fallback font can extend the body
		// past the fragment. The 22 beta instead aligned to its bottom edge.
		if usesFragmentHeight {
			let paragraph = storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle
			defaultHeight = fragmentHeight - (paragraph?.lineSpacing ?? 0)
		}
		let height = max(defaultHeight, capHeight - 2 * descender)
		let inset = fragmentHeight - height
		return (capHeight, height, usesFragmentHeight ? max(0, inset) : inset)
	}
}

/// 22.2 snaps the text block's origin for underlines alone. Moving the
/// glyphs as well changes their baselines at fractional line heights.
private final class NativeLayoutManager: NSLayoutManager {
	var underlineOffset: CGFloat = 0

	override func drawUnderline(
		forGlyphRange glyphRange: NSRange,
		underlineType: NSUnderlineStyle,
		baselineOffset: CGFloat,
		lineFragmentRect: NSRect,
		lineFragmentGlyphRange: NSRange,
		containerOrigin: NSPoint,
	) {
		super.drawUnderline(
			forGlyphRange: glyphRange,
			underlineType: underlineType,
			baselineOffset: baselineOffset,
			lineFragmentRect: lineFragmentRect,
			lineFragmentGlyphRange: lineFragmentGlyphRange,
			containerOrigin: CGPoint(x: containerOrigin.x, y: containerOrigin.y + underlineOffset),
		)
	}
}
