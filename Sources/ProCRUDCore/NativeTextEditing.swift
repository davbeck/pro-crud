import AppKit
import Foundation
import Loro
import ProPresenterProto

public enum NativeSlideTextContent: Codable, Sendable, Equatable {
	case text(String)
	case rtf(Data)
}

enum NativeTextEditing {
	/// Resolve a single action from its owning cue. Master-only placements
	/// and unrelated unknown fields do not require an interchange projection.
	static func action(_ id: UUID, root: LoroMap, layout: NativePresentationLayout) throws -> (LoroMap, Rv_Data_Action) {
		let path = "/actions/\(id)"
		var selected: (LoroMap, Rv_Data_Action)?
		let cues = try NativeContainerAccess.map(root, keys: ["cues"])
		for (key, value) in layout.cues {
			let cue = try value.object(at: "/cues/\(key)")
			let actions = try cue.optional("actions")?.array(at: path) ?? []
			for (index, item) in actions.enumerated() where item.nativeID == id {
				let stored = try cue.required("uuid", at: path).text(at: path)
				guard selected == nil, let map = cues.get(key: stored)?.asLoroMap()?.get(key: "actions")?.asLoroMovableList()?.get(index: UInt32(index))?.asLoroMap()
				else { throw NativeSemanticError.invalidValue(path: path, expected: "one native action occurrence") }
				var encoder = try NativeProtobufEncoder(schema: .nativeWorkspace())
				let bytes = try encoder.encode(item, message: Rv_Data_Action.protoMessageName, path: path)
				selected = try (map, Rv_Data_Action(serializedBytes: bytes))
			}
		}
		guard let selected else { throw NativeSemanticError.missingReference(path: path, identity: id.uuidString) }
		return selected
	}

	static func apply(_ content: NativeSlideTextContent, actionID: UUID, elementID: UUID, root: LoroMap, layout: NativePresentationLayout) throws {
		let (stored, action) = try action(actionID, root: root, layout: layout)
		guard action.type == .presentationSlide, case let .presentation(slide)? = action.slide.slide else {
			throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)", expected: "one Presentation slide action")
		}
		let baseSlide = try map(stored, keys: ["ActionTypeData", "slide", "Slide", "presentation", "base_slide"], path: "/actions/\(actionID)")
		try replace(content, elementID: elementID, slide: slide.baseSlide, native: baseSlide)
	}

	static func replace(_ content: NativeSlideTextContent, elementID: UUID, slide: Rv_Data_Slide, native: LoroMap) throws {
		let elements = slide.elements.indices.filter { UUID(uuidString: slide.elements[$0].element.uuid.string) == elementID }
		guard elements.count == 1, let elementIndex = elements.first else {
			throw NativeSemanticError.invalidValue(path: "/elements/\(elementID)", expected: "one existing slide element")
		}
		let original = slide.elements[elementIndex]
		let oldText = original.element.text
		switch content {
		case let .text(text):
			let existing = try NativeRichText.read(oldText.rtfData, includingMarkers: false).string
			if existing == text {
				return
			}
		case let .rtf(data): if oldText.rtfData == data {
				return
			}
		}
		try NativeBuildEditing.validate(slide, index: elementIndex)
		// Use the same rich-text policy for Presentation and Theme elements.
		var presentation = Rv_Data_Presentation.with {
			$0.cues = [.with { $0.actions = [.with { $0.slide.presentation.baseSlide = slide }] }]
		}
		let path = try ComponentPath("/cues[index=0]/actions[index=0]/slide/presentation/base_slide/elements[index=\(elementIndex)]/element/text")
		switch content {
		case let .text(text): try DocumentEditor.setText(in: &presentation, at: path, to: text)
		case let .rtf(data): try DocumentEditor.setRTF(in: &presentation, at: path, data: data)
		}
		var replacement = presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[elementIndex].element.text
		guard let elements = native.get(key: "elements")?.asLoroMovableList(), let element = elements.get(index: UInt32(elementIndex))?.asLoroMap() else {
			throw NativeSemanticError.invalidValue(path: path.description, expected: "native movable element list")
		}
		let text = try map(element, keys: ["element", "text"], path: path.description)
		let attributes = try map(text, keys: ["attributes"], path: path.description)
		guard let ranges = attributes.get(key: "custom_attributes")?.asLoroMovableList() else {
			throw NativeSemanticError.invalidValue(path: path.description, expected: "native movable custom-attribute list")
		}
		if oldText.attributes.font != replacement.attributes.font {
			guard case var .map(font)? = attributes.get(key: "font")?.asValue() else {
				throw NativeSemanticError.invalidValue(path: path.description, expected: "native atomic font map")
			}
			let updated = replacement.attributes.font
			font["name"] = .string(value: updated.name); font["family"] = .string(value: updated.family)
			font["size"] = .double(value: updated.size); font["bold"] = .bool(value: updated.bold); font["italic"] = .bool(value: updated.italic)
			try attributes.insert(key: "font", v: LoroValue.map(value: font))
		}
		if ranges.len() > 0 {
			var retained = [NativeWorkspaceValue]()
			if case .text = content {
				let previous = try NativeWorkspaceValue(ranges.getDeepValue()).array(at: path.description)
				let defaults = try NativeWorkspaceValue(attributes.getDeepValue()).object(at: path.description)
				let uniform = try NativeRichText.uniformRanges(previous, defaults: defaults, oldLength: NativeRichText.read(oldText.rtfData).length, newLength: NativeRichText.read(replacement.rtfData).length)
				retained = uniform.runs
				if uniform.hasFill {
					let formatted = try NSMutableAttributedString(attributedString: NativeRichText.read(replacement.rtfData))
					formatted.removeAttribute(.foregroundColor, range: NSRange(location: 0, length: formatted.length))
					replacement.rtfData = try NativeRichText.rtf(formatted)
				}
			}
			try NativeSubgraph().update(["custom_attributes": .list(retained)], in: attributes, type: "rv.data.Graphics.Text.Attributes")
		}
		try text.insert(key: "rtf_data", v: LoroValue.binary(value: replacement.rtfData))
		try NativeBuildEditing.refresh(slide, index: elementIndex, rtf: replacement.rtfData, native: native)
	}

	private static func map(_ parent: LoroMap, keys: [String], path: String) throws -> LoroMap {
		var current = parent
		for key in keys {
			guard let child = current.get(key: key)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "native \(key) map") }
			current = child
		}
		return current
	}
}
