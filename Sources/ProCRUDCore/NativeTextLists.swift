import AppKit

extension NativeRichText {
	/// ProPresenter indexes the TextKit 1 string. A numbered paragraph
	/// includes both tabs and the marker. AppKit omits them by default.
	/// Compare paragraph contents to locate those prefixes without
	/// interpreting marker glyphs or deleting user-authored tabs.
	private func markers(in displayed: NSAttributedString, omitting content: String) throws -> [NSRange] {
		let visible = displayed.string as NSString, words = content as NSString
		var markers = [NSRange](), a = 0, b = 0
		let invalid = NativeSemanticError.invalidValue(path: path, expected: "RTF that preserves all text")
		while a < visible.length {
			let paragraph = visible.paragraphRange(for: NSRange(location: a, length: 0))
			let plain = words.paragraphRange(for: NSRange(location: b, length: 0))
			let count = paragraph.length - plain.length
			guard count >= 0, visible.substring(with: NSRange(location: a + count, length: plain.length)) == words.substring(with: plain) else { throw invalid }
			if count > 0 {
				guard let style = displayed.attribute(.paragraphStyle, at: a, effectiveRange: nil) as? NSParagraphStyle,
				      !style.textLists.isEmpty, visible.character(at: a) == 9, visible.character(at: a + count - 1) == 9 else { throw invalid }
				markers.append(NSRange(location: a, length: count))
			}
			a = NSMaxRange(paragraph)
			b = NSMaxRange(plain)
		}
		guard b == words.length else { throw invalid }
		return markers
	}

	/// Remove just the old markers in paragraphs whose list settings are
	/// changing. The RTF writer generates replacements from NSTextList.
	func resetLists(_ run: NSMutableAttributedString, in paragraphs: NSRange, metadata: inout [String: Value]) throws {
		let data = owner.slide.elements[index].element.text.rtfData
		let plain = try Self.read(data, includingMarkers: false)
		let deleted = try markers(in: original, omitting: plain.string).filter { NSLocationInRange($0.location, paragraphs) }
		for prefix in deleted.reversed() {
			run.deleteCharacters(in: prefix)
		}
		try adjustRanges(&metadata, markers: deleted, adding: false, length: original.length)
	}

	func includeListMarkers(in output: NSAttributedString, source: NSAttributedString, metadata: inout [String: Value]) throws {
		guard output.string != source.string else { return }
		let prefixes = try markers(in: output, omitting: source.string)
		try adjustRanges(&metadata, markers: prefixes, adding: true, length: source.length)
	}

	private func adjustRanges(_ metadata: inout [String: Value], markers: [NSRange], adding: Bool, length: Int) throws {
		guard !markers.isEmpty, case let .list(runs) = metadata["custom_attributes"] else { return }
		func position(_ index: Int, start: Bool) -> Int {
			var offset = index
			for marker in markers {
				if adding {
					if marker.location < offset || (start && marker.location == offset) {
						offset += marker.length
					}
				} else if marker.location < index {
					offset -= min(index - marker.location, marker.length)
				}
			}
			return offset
		}
		metadata["custom_attributes"] = try .list(runs.compactMap { raw in
			var fields = try raw.object(at: path)
			let range = try fields.required("range", at: path).object(at: path)
			let a = try range.required("start", at: path).int(at: path), b = try range.required("end", at: path).int(at: path)
			guard a >= 0, a <= b, b <= length else { throw NativeSemanticError.invalidValue(path: path, expected: "custom attribute within the existing text") }
			let start = a == 0 && b == length ? 0 : position(a, start: true)
			let end = position(b, start: false)
			guard start < end else { return nil }
			fields["range"] = try rangeValue(start, end)
			return .map(fields)
		})
	}
}
