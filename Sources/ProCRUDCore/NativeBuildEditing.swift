import AppKit
import Foundation
import Loro
import ProPresenterProto

public enum NativeDeliveryMode: String, Codable, Sendable {
	case bullet, underline, allAtOnce

	typealias Reveal = Rv_Data_Slide.Element.TextRevealType
	init(_ type: Reveal) throws {
		switch type {
		case .bullet: self = .bullet
		case .underline: self = .underline
		case .none: self = .allAtOnce
		default: throw NativeSemanticError.unsupportedNode(path: "/reveal_type", kind: "unknown text delivery")
		}
	}

	var reveal: Reveal {
		switch self {
		case .bullet: .bullet
		case .underline: .underline
		case .allAtOnce: .none
		}
	}

	func count(_ data: Data) throws -> Int {
		switch self {
		case .allAtOnce: return 1
		// Native continuation slides retain the entrance even with empty text.
		case .bullet: return try max(1, TextDelivery.unitCount(data))
		case .underline:
			let text = try NativeRichText.read(data)
			var units = 1
			text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: text.length)) { style, _, _ in
				if let value = style as? NSNumber, value.intValue != 0 {
					units += 1
				}
			}
			return units
		}
	}
}

public enum NativeBuildSide: String, Codable, Sendable {
	case entrance = "in"
	case exit = "out"

	var key: String {
		self == .entrance ? "build_in" : "build_out"
	}
}

public enum NativeBuildStart: String, Codable, Sendable {
	case onClick, withPrevious, afterPrevious, withSlide

	var code: Int64 {
		switch self {
		case .onClick: 0
		case .withPrevious: 1
		case .afterPrevious: 2
		case .withSlide: 3
		}
	}
}

/// Apply only changes to the build graph. Reading an existing element for
/// paragraph layout never serializes its graphics, effects or data links back.
enum NativeBuildEditing {
	typealias Value = NativeWorkspaceValue
	typealias Slide = Rv_Data_Slide

	static func validate(_ slide: Slide, index: Int) throws {
		let element = slide.elements[index]
		let issue: String?
		if element.revealType == .bullet || element.revealType == .underline {
			let mode = try NativeDeliveryMode(element.revealType)
			let count = try mode.count(element.element.text.rtfData)
			issue = TextDelivery.scheduleIssue(in: slide, elementIndex: index, count: count, label: mode.rawValue)
		} else {
			issue = try TextDelivery.issue(in: slide, elementIndex: index)
		}
		if let issue {
			throw NativeSemanticError.invalidValue(path: "/elements/\(element.element.uuid.string)", expected: issue)
		}
	}

	static func refresh(_ slide: Slide, index: Int, rtf: Data, native: LoroMap) throws {
		guard slide.elements[index].revealType != .none else { return }
		var updated = slide
		updated.elements[index].element.text.rtfData = rtf
		try delivery(slide: updated, index: index, initiallyVisible: nil, native: native, mode: NativeDeliveryMode(slide.elements[index].revealType))
	}

	static func delivery(slide: Slide, index: Int, initiallyVisible: Int?, native: LoroMap, mode: NativeDeliveryMode?) throws {
		let element = slide.elements[index]
		let path = "/elements/\(element.element.uuid.string)"
		guard let map = native.get(key: "elements")?.asLoroMovableList()?.get(index: UInt32(index))?.asLoroMap() else {
			throw NativeSemanticError.invalidValue(path: path, expected: "native text element")
		}
		var updated = slide
		let fields = try Value(map.getDeepValue()).object(at: path)
		let changes = try deliveryChanges(in: &updated, index: index, fields: fields, initiallyVisible: initiallyVisible, mode: mode)
		try NativeSubgraph().update(changes, in: map, type: "rv.data.Slide.Element")
		try order(updated.elementBuildOrder.map(\.string), native: native)
	}

	static func deliveryChanges(in updated: inout Slide, index: Int, fields: [String: Value], initiallyVisible: Int?, mode: NativeDeliveryMode?) throws -> [String: Value] {
		let element = updated.elements[index]
		let path = "/elements/\(element.element.uuid.string)"
		guard element.element.hasText, let id = UUID(uuidString: element.element.uuid.string) else {
			throw NativeSemanticError.invalidValue(path: path, expected: "native text element")
		}
		if let mode {
			guard mode != .allAtOnce || initiallyVisible == 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "zero initially visible for allAtOnce") }
			let count = try mode.count(element.element.text.rtfData)
			try TextDelivery.synchronize(in: &updated, elementIndex: index, count: count, type: mode.reveal, initiallyVisible: initiallyVisible) { NativeIdentityCopy.derived(id, $0) }
		} else {
			TextDelivery.clear(in: &updated, elementIndex: index)
		}
		let replacement = updated.elements[index]
		var changes: [String: Value] = [
			"reveal_type": .integer(Int64(replacement.revealType.rawValue)),
			"reveal_from_index": .integer(Int64(replacement.revealFromIndex)),
		]
		let decoder = try NativeWireDecoder()
		if replacement.hasBuildIn != element.hasBuildIn {
			if replacement.hasBuildIn {
				var build = replacement.buildIn
				build.transition.effect.enabled = true
				changes["build_in"] = try decoder.decode(build.serializedData(), message: "rv.data.Slide.Element.Build")
			} else {
				changes["build_in"] = .null
			}
		}
		if element.childBuilds != replacement.childBuilds {
			let original = try fields.optional("childBuilds")?.array(at: path) ?? []
			changes["childBuilds"] = try .list(replacement.childBuilds.map { child in
				if let id = UUID(uuidString: child.uuid.string), let value = original.first(where: { $0.nativeID == id }) {
					return value
				}
				return try decoder.decode(child.serializedData(), message: "rv.data.Slide.Element.ChildBuild")
			})
		}
		return changes
	}

	static func order(_ order: [String], native: LoroMap) throws {
		guard Set(order).count == order.count, order.allSatisfy({ UUID(uuidString: $0) != nil }) else {
			throw NativeSemanticError.invalidValue(path: "/element_build_order_v2", expected: "unique build UUIDs")
		}
		try NativeSubgraph().update(["element_build_order_v2": .list(order.map(Value.string))], in: native, type: "rv.data.Slide")
	}

	static func owned(_ element: Slide.Element) -> Set<String> {
		var result = Set(element.childBuilds.map(\.uuid.string))
		if element.hasBuildIn {
			result.insert(element.buildIn.uuid.string)
		}
		if element.hasBuildOut {
			result.insert(element.buildOut.uuid.string)
		}
		return result
	}
}

extension NativeSlideEditor {
	func setBuild(element id: UUID, side: NativeBuildSide, build: UUID, start: NativeBuildStart, delay: Double, transition: NativeEditValue?) throws {
		let index = try index(id)
		let element = slide.elements[index]
		let existing = side == .entrance ? element.buildIn : element.buildOut
		let map = try elementMap(index)
		var order = slide.elementBuildOrder.map(\.string)
		let previous = try Value(map.getDeepValue()).object(at: path).optional(side.key)
		guard delay.isFinite && delay >= 0, previous == nil || UUID(uuidString: existing.uuid.string) == build else {
			throw NativeSemanticError.invalidValue(path: path, expected: "nonnegative delay and the existing build UUID for updates")
		}
		var fields = try previous?.object(at: path) ?? [:]
		if previous == nil {
			guard !slide.elements.contains(where: { NativeBuildEditing.owned($0).contains(build.uuidString) }) else {
				throw NativeSemanticError.duplicateIdentity(path: path, identity: build.uuidString)
			}
			fields["uuid"] = .string(build.uuidString)
			fields["elementUUID"] = .string(id.uuidString)
			let position = side == .entrance ? order.firstIndex(of: element.buildOut.uuid.string) : nil
			order.insert(build.uuidString, at: position ?? order.count)
		}
		fields["start"] = .integer(start.code)
		fields["delayTime"] = .number(delay)
		if let transition {
			fields["transition"] = try builder.message(transition, type: "rv.data.Transition", path: path + "/transition")
		} else if previous == nil {
			fields["transition"] = .map([
				"duration": .number(0), "favorite_uuid": .null, "effect": .map([
					"uuid": .string(NativeIdentityCopy.derived(build, "cut").uuidString), "name": .string("Cut"),
					"category": .string("None"), "behavior_description": .string("Cut"), "enabled": .boolean(true),
					"render_id": .string("AB29D07B-E9E2-4E0A-93BD-AD3EA58120FA"), "variables": .list([]),
				]),
			])
		}
		try NativeSubgraph().update([side.key: .map(fields)], in: map, type: "rv.data.Slide.Element")
		try NativeBuildEditing.order(order, native: native)
	}

	func removeBuild(element id: UUID, side: NativeBuildSide) throws {
		let index = try index(id)
		let element = slide.elements[index]
		if side == .entrance, element.revealType != .none {
			return try NativeBuildEditing.delivery(slide: slide, index: index, initiallyVisible: nil, native: native, mode: nil)
		}
		let build = side == .entrance ? element.buildIn : element.buildOut
		guard !build.uuid.string.isEmpty else { return }
		try NativeSubgraph().update([side.key: .null], in: elementMap(index), type: "rv.data.Slide.Element")
		try NativeBuildEditing.order(slide.elementBuildOrder.map(\.string).filter { $0 != build.uuid.string }, native: native)
	}

	func setOrder(_ builds: [UUID]) throws {
		let order = builds.map(\.uuidString)
		guard order.sorted() == slide.elementBuildOrder.map(\.string).sorted() else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a permutation of every scheduled build")
		}
		for element in slide.elements where element.hasBuildOut {
			if let exit = order.firstIndex(of: element.buildOut.uuid.string),
			   order.dropFirst(exit + 1).contains(where: NativeBuildEditing.owned(element).contains)
			{
				throw NativeSemanticError.invalidValue(path: path, expected: "an element's Build Out after its entrance and text builds")
			}
		}
		try NativeBuildEditing.order(order, native: native)
	}
}
