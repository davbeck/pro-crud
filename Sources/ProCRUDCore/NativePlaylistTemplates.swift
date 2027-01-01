import Foundation
import Loro

extension NativePlaylistTree {
	static func hasTemplateActions(_ item: Value) -> Bool {
		guard case let .map(row) = item, case let .map(choice) = row["ItemType"],
		      case let .string(tag) = choice["__tag"], case let .map(fields) = choice[tag] else { return false }
		if case let .list(actions) = fields["actions"] {
			return !actions.isEmpty
		}
		return fields.optional("linked_data").map(hasTemplateActions) ?? false
	}

	static func copyItems(_ items: [Value], namespace: UUID) throws -> (items: [Value], copy: NativeIdentityCopy) {
		var copy = try NativeIdentityCopy(namespace: namespace)
		var seen = Set<UUID>()
		for value in items {
			guard let id = value.nativeID, seen.insert(id).inserted else { throw NativeSemanticError.invalidValue(path: "/playlist_items", expected: "distinct item identities") }
			try copy.collect(value, type: "rv.data.PlaylistItem")
		}
		let result = try items.map { try copy.remap($0, type: "rv.data.PlaylistItem") }
		return (result, copy)
	}

	/// The template editor uses resolved content names and starts every row
	/// visible. A saved placeholder carries its sample content until insertion.
	private static func templateItem(_ value: Value, applying: Bool) throws -> Value {
		let key = "/playlist_items"
		var item = try value.object(at: key)
		let type = try item.required("ItemType", at: key).tagged(at: key)
		var body = try type.value.object(at: key)
		item["is_hidden"] = .boolean(false)
		switch type.tag {
		case "presentation":
			if let file = body["document_path"]?.catalogResource(kind: "PlaylistLibrary"), let title = file.path.split(separator: "/").last {
				item["name"] = .string(String(title))
			}
		case "placeholder":
			if let linked = body.optional("linked_data") {
				let sample = try templateItem(linked, applying: false)
				item["name"] = try sample.object(at: key).required("name", at: key)
				body["linked_data"] = applying ? nil : sample
				item["ItemType"] = Content.union("placeholder", .map(body))
			}
		default: break
		}
		return .map(item)
	}

	func capture(_ playlist: UUID, namespace: UUID) throws -> (items: [Value], copy: NativeIdentityCopy) {
		let selected = try node(playlist)
		guard selected.kind == .playlist else { throw NativeSemanticError.invalidValue(path: branch, expected: "playlist") }
		try requireLocal(selected)
		let items = try selected.children.map { item in
			try requireLocal(item)
			return try Self.templateItem(item.asItem(), applying: false)
		}
		return try Self.copyItems(items, namespace: namespace)
	}

	func applyItems(_ items: [Value], to playlist: UUID, namespace: UUID, after: UUID?, replace: Bool) throws -> NativeIdentityCopy {
		let destination = try node(playlist)
		try requireLocal(destination)
		guard destination.kind == .playlist, !replace || after == nil else {
			throw NativeSemanticError.invalidValue(path: branch, expected: "a local playlist, without an anchor when replacing")
		}
		let result = try Self.copyItems(items.map { try Self.templateItem($0, applying: true) }, namespace: namespace)
		let owner = try NativeStructuralEditing.treeID(destination.nodeID)
		let start = try position(parent: destination, after: after)
		if replace {
			for row in destination.children {
				try requireLocal(row)
				try tree.delete(target: NativeStructuralEditing.treeID(row.nodeID))
			}
		}
		for (offset, item) in result.items.enumerated() {
			var attributes = try item.object(at: branch)
			guard let id = attributes.removeValue(forKey: "uuid"), let name = attributes.removeValue(forKey: "name"), let uuid = item.nativeID,
			      !nodes.contains(where: { $0.id == uuid })
			else {
				throw NativeSemanticError.invalidValue(path: branch, expected: "fresh, named playlist items. Use a new namespace for each insertion.")
			}
			let metadata: Value = .map(["uuid": id, "name": name, "Kind": Content.union("item", .map(attributes))])
			try insert(metadata, parent: owner, at: start + UInt32(offset))
		}
		return result.copy
	}

	/// Conversion is a local detach. Never modify the plan on the service.
	/// Replace the payload below each outer UUID in place so that triggers
	/// targeting the row and the tree positions survive conversion.
	func convert(_ playlist: UUID) throws {
		let selected = try node(playlist)
		let fields = try selected.attributes.object(at: branch)
		guard selected.kind == .playlist, try fields.required("LinkData", at: branch).tagged(at: branch).tag == "pco_plan" else {
			throw NativeSemanticError.invalidValue(path: branch, expected: "Planning Center playlist")
		}
		let graph = try NativeSubgraph()
		for row in selected.children {
			let input = try row.attributes.object(at: branch).required("ItemType", at: branch).tagged(at: branch)
			guard input.tag == "planning_center" else { continue }
			let remote = try input.value.object(at: branch)
			let content: Value
			if let nested = remote.optional("linked_data") {
				content = try nested.object(at: branch).required("ItemType", at: branch)
				let tag = try content.tagged(at: branch).tag
				guard ["presentation", "cue", "header", "placeholder"].contains(tag) else { throw NativeSemanticError.unsupportedNode(path: branch, kind: tag) }
			} else if try remote.required("item", at: branch).object(at: branch).optional("item_type") == .integer(3) {
				content = Content.union("header", .map(["actions": .list([]), "color": Content.color(0, 0, 0)]))
			} else {
				content = Content.union("placeholder", .map([:]))
			}
			try graph.update(["ItemType": content], in: attributes(row), type: "rv.data.PlaylistNode.Item")
		}
		try graph.update(["LinkData": .map(["__tag": .null])], in: attributes(selected), type: "rv.data.PlaylistNode.Playlist")
	}
}

extension NativeObjectEditor {
	func savePlaylistTemplate(name: String, items: [Value], path: String?) throws {
		guard identity.kind == "PlaylistTemplates", identity.scope == .shared,!name.isEmpty else {
			throw NativeSemanticError.invalidValue(path: "/stream", expected: "shared PlaylistTemplates and nonempty name")
		}
		let type = "rv.data.PlaylistTemplate.Template"
		let fields: [String: Value] = ["name": .string(name), "playlist_items": .list(items)]
		if let path {
			let node = try resolve(path, as: type)
			guard let map = try node.slot(in: document).map else { throw NativeSemanticError.invalidValue(path: path, expected: "an existing playlist template") }
			try checkReplacement(node)
			try NativeSubgraph().update(fields, in: map, type: type)
		} else {
			try insert(.map(fields), in: resolve("/root/templates", as: type), after: nil)
		}
	}

	func playlistTemplate(_ selector: NativePlaylistContentEdit.Template) throws -> [Value] {
		guard identity.kind == "PlaylistTemplates", identity.scope == .shared else {
			throw NativeSemanticError.invalidValue(path: "/source", expected: "shared PlaylistTemplates")
		}
		let type = "rv.data.PlaylistTemplate.Template"
		let template: Value
		switch selector {
		case let .path(path):
			let node = try resolve(path, as: type)
			guard let value = node.value, !node.collection else { throw NativeSemanticError.invalidValue(path: path, expected: "an existing playlist template") }
			template = value
		case let .name(name):
			let list = try resolve("/root/templates", as: type).value?.array(at: "/root/templates") ?? []
			let matches = try list.filter { try $0.object(at: "/templates")["name"] == .string(name) }
			guard matches.count == 1, let entry = matches.first else { throw NativeSemanticError.invalidValue(path: "/name", expected: "a unique template name or an occurrence path") }
			template = entry
		}
		return try template.object(at: "/template").required("playlist_items", at: "/template").array(at: "/template/playlist_items")
	}
}
