import Foundation

extension NativeSlideEditor {
	/// A slide can have independent content, fill and visibility links.
	/// Match on the union member, never the first row or its current offset.
	func dataLink(_ element: UUID, kind: NativeDataLinkKind, target: UUID?, payload: NativeEditValue?, occurrence: String?, context: NativeWorkspaceSnapshot) throws {
		_ = try index(element)
		let list = path + "/elements/@\(element)/data_links"
		let location: NativeNode?
		if let occurrence {
			let node = try editor.resolve(occurrence, as: NativeDataLinkCatalog.type)
			guard node.parent == list, node.index != nil,
			      try node.value?.object(at: list).required("PropertyType", at: list).tagged(at: list).tag == kind.rawValue
			else {
				throw NativeSemanticError.invalidValue(path: occurrence, expected: "a \(kind.rawValue) link on the specified element")
			}
			location = node
		} else {
			location = try editor.row(list) { attributes in
				try attributes.required("PropertyType", at: list).tagged(at: list).tag == kind.rawValue
			}
		}
		guard let payload else {
			if let location {
				try NativeFieldEditing.apply(.remove(path: location.path), document: editor.document, identity: editor.identity)
			}
			return
		}
		guard case var .object(fields) = payload, target == nil || kind.target != nil else { throw NativeSemanticError.invalidValue(path: list, expected: "a link payload and an applicable target") }
		if let source = kind.target {
			try bind(source, target: target, fields: &fields, element: element, context: context)
		}
		switch kind {
		case .visibilityLink:
			guard case let .array(rules) = fields["conditions"],!rules.isEmpty else { throw NativeSemanticError.invalidValue(path: list, expected: "one or more visibility conditions") }
			fields["conditions"] = try .array(rules.map { try condition($0, element: element, context: context) })
		case .rssFeed, .fileFeed:
			guard let url = fields["url"], url != .null else { throw NativeSemanticError.invalidValue(path: list, expected: "a feed URL") }
			_ = try NativeResourceLocation.parse(url, path: list + "/url")
		default: break
		}
		let input = NativeEditValue.object([kind.rawValue: .object(fields)])
		if let location {
			try editor.replaceEntry(location.path, input: input)
		} else {
			let value = try builder.message(input, type: NativeDataLinkCatalog.type, path: list)
			try editor.insert(value, in: editor.resolve(list, as: NativeDataLinkCatalog.type), after: nil)
		}
	}

	private func condition(_ value: NativeEditValue, element: UUID, context: NativeWorkspaceSnapshot) throws -> NativeEditValue {
		guard case let .object(rule) = value, rule.count == 1, let (type, member) = rule.first, case var .object(fields) = member else {
			throw NativeSemanticError.invalidValue(path: path, expected: "one typed condition")
		}
		switch type {
		case "element_visibility": try bind(.element, target: nil, fields: &fields, element: element, context: context)
		case "timer_visibility": try bind(.timer, target: nil, fields: &fields, element: element, context: context)
		case "video_input_visibility":
			guard let input = fields["video_input_index"]?.int, input >= 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "a video input index") }
		default: break
		}
		return .object([type: .object(fields)])
	}

	/// Source IDs are authoritative. Resolve the matching cached name from
	/// the current draft, including definitions made earlier in this batch.
	private func bind(_ source: NativeDataLinkKind.Target, target: UUID?, fields: inout [String: NativeEditValue], element: UUID, context: NativeWorkspaceSnapshot) throws {
		let keys = source.fields
		if let target, let explicit = fields[keys.id], explicit.uuid != target {
			throw NativeSemanticError.invalidValue(path: path, expected: "a single target identity")
		}
		guard let id = target ?? fields[keys.id]?.uuid else {
			guard fields[keys.id] == nil || fields[keys.id] == .null, let name = fields[keys.name]?.string,!name.isEmpty else { throw NativeSemanticError.invalidValue(path: path, expected: "target UUID or \(keys.name)") }
			return
		}
		let name: String?
		switch source {
		case .element:
			guard id != element else { throw NativeSemanticError.invalidValue(path: path, expected: "a different element on this slide") }
			name = try slide.elements[index(id)].element.name
		case .timer: name = try NativeActionAuthor(snapshot: context).definition(id, type: "Timer", in: "Timers").name
		case .screen: name = try NativeActionAuthor(snapshot: context).definition(id, type: "CloudProPresenterScreen", in: "Workspace").name
		}
		fields[keys.id] = .string(id.uuidString)
		fields[keys.name] = name.map(NativeEditValue.string) ?? .null
	}
}
