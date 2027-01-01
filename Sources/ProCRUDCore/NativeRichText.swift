import AppKit
import Foundation
import Loro
import ProPresenterProto

/// Native text ranges and NSAttributedString both use half-open UTF-16
/// offsets. Keep the auxiliary native runs attached to the original text.
struct NativeRichText {
	typealias Value = NativeWorkspaceValue
	typealias Attributes = Rv_Data_Graphics.Text.Attributes
	let owner: NativeSlideEditor
	let index: Int
	let path: String
	let native: LoroMap
	let attributes: [String: Value]
	let original: NSAttributedString
	let selection: NSRange

	init(owner: NativeSlideEditor, id: UUID, range: Range<Int>?) throws {
		self.owner = owner
		index = try owner.index(id)
		path = owner.path + "/elements/@\(id)/element/text"
		native = try NativeContainerAccess.map(owner.graphics(index), keys: ["text"])
		let text = owner.slide.elements[index].element.text
		attributes = try Value(native.getDeepValue()).object(at: path).optional("attributes")?.object(at: path) ?? [:]
		original = try Self.read(text.rtfData)
		let bounds = range ?? 0 ..< original.length
		let string = original.string as NSString
		guard bounds.lowerBound >= 0, bounds.upperBound <= original.length,
		      [bounds.lowerBound, bounds.upperBound].allSatisfy({ $0 == string.length || string.rangeOfComposedCharacterSequence(at: $0).location == $0 })
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a UTF-16 range on character boundaries within \(original.length) code units")
		}
		selection = NSRange(bounds)
	}

	static func read(_ data: Data) throws -> NSAttributedString {
		if data.isEmpty {
			return .init(string: "")
		}
		ProcessFontRegistry.registerFonts(referencedByRTF: data)
		return try .init(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
	}

	static func rtf(_ run: NSAttributedString) throws -> Data {
		try run.data(from: NSRange(location: 0, length: run.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
	}

	var all: Bool {
		selection.location == 0 && selection.length == original.length
	}

	func replace(_ content: NativeSlideTextContent) throws {
		let text = owner.slide.elements[index].element.text
		let addition: NSAttributedString
		switch content {
		case let .text(string):
			let defaults = original.length == 0 ? TemplateResolver.appKitAttributes(from: text.attributes)
				: original.attributes(at: min(selection.location, original.length - 1), effectiveRange: nil)
			addition = NSAttributedString(string: string, attributes: defaults)
		case let .rtf(data): addition = try Self.read(data)
		}
		let updated = NSMutableAttributedString(attributedString: original)
		updated.replaceCharacters(in: selection, with: addition)
		guard !updated.isEqual(to: original) else { return }
		var metadata = attributes
		metadata["custom_attributes"] = try .list(ranges(removing: nil, replacementLength: addition.length))
		if selection.location == 0, updated.length > 0, let font = updated.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
			metadata["font"] = try fontValue(font)
		}
		try save(updated, metadata: metadata)
	}

	func save(_ result: NSAttributedString, metadata: [String: Value]) throws {
		var changes: [String: Value] = ["attributes": .map(metadata)]
		if !result.isEqual(to: original) {
			let data = try Self.rtf(result)
			guard try Self.read(data).string == result.string else {
				throw NativeSemanticError.invalidValue(path: path, expected: "RTF that preserves all text")
			}
			if result.string != original.string || owner.slide.elements[index].revealType == .underline {
				try NativeBuildEditing.validate(owner.slide, index: index)
				try NativeBuildEditing.refresh(owner.slide, index: index, rtf: data, native: owner.native)
			}
			changes["rtf_data"] = .binary(data)
		}
		try NativeSubgraph().update(changes, in: native, type: "rv.data.Graphics.Text")
	}

	func fontValue(_ font: NSFont) throws -> Value {
		var fields = try attributes.optional("font")?.object(at: path) ?? [:]
		fields["name"] = .string(font.fontName)
		fields["family"] = .string(font.familyName ?? font.fontName)
		fields["size"] = .number(font.pointSize)
		fields["italic"] = .boolean(font.fontDescriptor.symbolicTraits.contains(.italic))
		fields["bold"] = .boolean(font.fontDescriptor.symbolicTraits.contains(.bold))
		fields["face"] = .null
		return .map(fields)
	}

	func attribute(_ key: String, value: NativeEditValue) throws {
		let type = "rv.data.Graphics.Text.Attributes.CustomAttribute"
		guard let field = try owner.builder.schema.message(named: type).fieldsByName[key],
		      field.protoName == key, field.oneof != nil, !field.isExcludedFromNativeStorage, selection.length > 0
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "one active custom attribute and a nonempty text range")
		}
		var result = try ranges(removing: [key], replacementLength: selection.length)
		if value != .null {
			let run = try owner.builder.value(value, field: field, path: path + "/" + key)
			try result.append(.map(["range": rangeValue(selection.location, NSMaxRange(selection)),
			                        "Attribute": NativeContentFactory.union(key, run)]))
		}
		var metadata = attributes
		metadata["custom_attributes"] = .list(result)
		try save(original, metadata: metadata)
	}

	private func rangeValue(_ start: Int, _ end: Int) throws -> Value {
		guard start >= 0, end >= start, Int32(exactly: end) != nil else {
			throw NativeSemanticError.invalidValue(path: path, expected: "valid native IntRange")
		}
		return .map(["start": .integer(Int64(start)), "end": .integer(Int64(end))])
	}

	/// Clip only overlapping runs. An insertion within a run inherits that
	/// run. When changing one attribute, split only that attribute's ranges.
	func ranges(removing keys: Set<String>?, replacementLength: Int) throws -> [Value] {
		let input = try attributes.optional("custom_attributes")?.array(at: path) ?? []
		let start = selection.location, end = NSMaxRange(selection)
		let delta = replacementLength - selection.length
		var result: [Value] = []
		for entry in input {
			var fields = try entry.object(at: path)
			if let keys {
				guard case let .map(wrapper) = fields["Attribute"], case let .string(name) = wrapper["__tag"], keys.contains(name) else {
					result.append(entry)
					continue
				}
			}
			let range = try fields.required("range", at: path).object(at: path)
			let a = try range.required("start", at: path).int(at: path), b = try range.required("end", at: path).int(at: path)
			guard a >= 0, a <= b, b <= original.length else {
				throw NativeSemanticError.invalidValue(path: path, expected: "custom attribute within the existing text")
			}
			func append(_ low: Int, _ high: Int) throws {
				guard low < high else { return }
				fields["range"] = try rangeValue(low, high)
				result.append(.map(fields))
			}
			if b <= start {
				result.append(entry)
			} else if a >= end {
				try append(a + delta, b + delta)
			} else if keys == nil, a < start, b > end {
				try append(a, b + delta)
			} else {
				try append(a, start)
				try append(start + replacementLength, b + delta)
			}
		}
		return result
	}
}
