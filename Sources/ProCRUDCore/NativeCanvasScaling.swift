import AppKit
import Foundation
import Loro
import ProPresenterProto

extension NativeObjectEditor {
	/// Work from the cue maps, independently of which arrangement is selected.
	/// A cue in a repeated group must only be scaled once.
	func resizePresentation(_ size: CGSize) throws {
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		var slides: [NativeNode] = []
		try traversal.visit(Value(document.getDeepValue())) { node in
			if node.owner == "rv.data.PresentationSlide", node.message == "rv.data.Slide",
			   node.path.hasPrefix("/root/cues/"), node.readOnly == nil
			{
				slides.append(node)
			}
		}
		guard !slides.isEmpty else { throw NativeSemanticError.invalidValue(path: "/root/cues", expected: "at least one Presentation slide") }
		for node in slides {
			try NativeSlideEditor(editor: self, node: node).resizeContent(size)
		}
	}
}

extension NativeSlideEditor {
	func resizeContent(_ size: CGSize) throws {
		guard slide.size.width != size.width || slide.size.height != size.height else { return }
		try resize(size, scale: true)
		let x = size.width / slide.size.width, y = size.height / slide.size.height
		for (index, item) in slide.elements.enumerated() {
			let object = item.element
			if object.path.shape.type == .roundedRectangle {
				let bounds = object.bounds.size
				let extent = CGSize(width: bounds.width * x, height: bounds.height * y)
				let roundness = object.path.shape.roundedRectangle.roundness
				let path = try NativeShape.roundedRectangle.path(.object(["roundness": .number(roundness)]), size: extent).object(at: path)
				let nativePath = try NativeContainerAccess.map(graphics(index), keys: ["path"])
				try NativeSubgraph().update(["points": path.required("points", at: self.path)], in: nativePath, type: "rv.data.Graphics.Path")
			}
			if y != 1, object.hasText, let id = UUID(uuidString: object.uuid.string) {
				try NativeRichText(owner: self, id: id, range: nil).scaleFonts(by: y)
			}
		}
		guard node.owner == "rv.data.PresentationSlide",
		      let parent = try NativeStorageSlot.resolve(Array(node.route.dropLast()), in: editor.document, path: path).map,
		      let stored = parent.get(key: "template_guidelines")?.asLoroMovableList(), stored.len() > 0 else { return }
		let guides = try Value(stored.getDeepValue()).array(at: path)
		let changes = try guides.map { guide -> Value in
			var fields = try guide.object(at: path)
			guard case let .number(location) = fields["location"] else { throw NativeSemanticError.invalidValue(path: path, expected: "template guide location") }
			fields["location"] = .number(location * (fields["orientation"] == .integer(1) ? x : y))
			return .map(fields)
		}
		try NativeSubgraph().update(["template_guidelines": .list(changes)], in: parent, type: node.owner)
	}
}

extension NativeRichText {
	/// Native resize scales font and kern in each attributed run by the
	/// canvas height ratio. The fallback font still describes new input.
	func scaleFonts(by factor: Double) throws {
		var metadata = attributes
		if original.length == 0 {
			guard let raw = attributes.optional("font"), case var .map(font) = raw, case let .number(size) = font["size"], size > 0 else { return }
			font["size"] = .number(size * factor)
			metadata["font"] = .map(font)
			try save(original, metadata: metadata)
			return
		}
		let output = NSMutableAttributedString(attributedString: original)
		var offset = 0
		while offset < original.length {
			var run = NSRange()
			let style = original.attributes(at: offset, effectiveRange: &run)
			if let font = style[.font] as? NSFont {
				let size = font.pointSize * factor
				guard size.isFinite, size > 0, let scaled = NSFont(descriptor: font.fontDescriptor, size: size) else {
					throw NativeSemanticError.invalidValue(path: path, expected: "a usable scaled font")
				}
				output.addAttribute(.font, value: scaled, range: run)
			}
			if let kern = style[.kern] as? NSNumber {
				output.addAttribute(.kern, value: kern.doubleValue * factor, range: run)
			}
			offset = NSMaxRange(run)
		}
		if !metadata.isEmpty {
			metadata["ligature_style"] = .integer((original.attribute(.ligature, at: 0, effectiveRange: nil) as? NSNumber)?.intValue == 0 ? 1 : 0)
		}
		try save(output, metadata: metadata)
	}
}
