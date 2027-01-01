import Foundation
import Loro

public enum NativePlaylistEdit: Codable, Sendable, Equatable {
	case rename(UUID, String)
	case hidden(UUID, Bool)
	case move(UUID, parent: UUID, after: UUID?)
	case remove(UUID)
	case create(id: UUID, parent: UUID, name: String, kind: NewNode, after: UUID?)
	case link(item: UUID, presentation: UUID, linkedID: UUID, arrangement: UUID?)
	case unlink(UUID)
	case arrangement(item: UUID, arrangement: UUID?)

	public enum NewNode: Codable, Sendable, Equatable {
		case group, playlist, header, placeholder
		case cue(UUID)
		case presentation(UUID, arrangement: UUID?)
	}
}

enum NativePlaylistEditing {
	static func apply(_ edit: NativePlaylistEdit, document: LoroDoc, identity: NativeWorkspaceStream.Identity, context: NativeWorkspaceSnapshot?) throws {
		let selectedTree = try NativePlaylistTree(document, identity: identity, selecting: edit.branchSelector)
		let tree = selectedTree.tree
		let root = document.getMap(id: "root")
		let nodes = selectedTree.nodes
		let node = selectedTree.node
		let attributes = selectedTree.attributes
		let parent = selectedTree.parent
		func identities(_ value: NativeWorkspaceValue) -> Set<UUID> {
			switch value {
			case let .map(values):
				var ids = values.values.reduce(into: Set<UUID>()) { $0.formUnion(identities($1)) }
				if let value = values["uuid"], let id = try? value.uuid(at: "/uuid") {
					ids.insert(id)
				}
				return ids
			case let .list(values): return values.reduce(into: []) { $0.formUnion(identities($1)) }
			default: return []
			}
		}
		let existingIDs = try identities(NativeWorkspaceValue(root.getDeepValue()))
		func requireLocal(_ node: NativePlaylistLayout.Node) throws {
			try selectedTree.requireLocal(node)
		}
		func item(_ id: UUID) throws -> LoroMap {
			let selected = try node(id)
			guard selected.kind == .item else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "playlist item") }
			return try attributes(selected)
		}
		func localPresentation(_ id: UUID) throws -> LoroMap {
			let stored = try item(id)
			var type = try NativeContainerAccess.map(stored, keys: ["ItemType"])
			if case let .string(tag)? = type.get(key: "__tag")?.asValue(), ["planning_center", "placeholder"].contains(tag) {
				type = try NativeContainerAccess.map(type, keys: [tag, "linked_data", "ItemType"])
			}
			guard type.get(key: "__tag")?.asValue() == .string(value: "presentation") else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "linked local Presentation") }
			return try NativeContainerAccess.map(type, keys: ["presentation"])
		}
		switch edit {
		case let .rename(id, name):
			let selected = try node(id)
			try requireLocal(selected)
			guard !name.isEmpty, parent(id) != nil else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "non-root node and nonempty name") }
			try selectedTree.rename(selected, to: name)
		case let .hidden(id, hidden):
			let stored = try item(id)
			let current = stored.get(key: "is_hidden")?.asValue() ?? .bool(value: false)
			if current != .bool(value: hidden) {
				try stored.insert(key: "is_hidden", v: hidden)
			}
		case let .move(id, parentID, after):
			let selected = try node(id), destination = try node(parentID)
			try requireLocal(selected); try requireLocal(destination)
			guard parent(id) != nil, !NativePlaylistTree.flatten([selected]).contains(where: { $0.id == parentID }),
			      selected.kind == .item ? destination.kind == .playlist : destination.kind == .group
			else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "acyclic compatible parent, retaining the root") }
			if after == id {
				return
			}
			let index = try selectedTree.position(parent: destination, after: after, excluding: id)
			if parent(id)?.id == parentID, destination.children.firstIndex(where: { $0.id == id }) == Int(index) {
				return
			}
			tree.enableFractionalIndex(jitter: 0)
			try tree.movTo(target: NativeStructuralEditing.treeID(selected.nodeID), parent: .node(id: NativeStructuralEditing.treeID(destination.nodeID)), to: index)
		case let .remove(id):
			let selected = try node(id)
			try requireLocal(selected)
			guard parent(id) != nil, selected.children.isEmpty else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "non-root item or empty playlist/group") }
			try tree.delete(target: NativeStructuralEditing.treeID(selected.nodeID))
		case let .create(id, parentID, name, kind, after):
			let destination = try node(parentID)
			try requireLocal(destination)
			let tag: String
			switch kind { case .group: tag = "group"; case .playlist: tag = "playlist"; default: tag = "item" }
			guard !name.isEmpty, tag == "item" ? destination.kind == .playlist : destination.kind == .group else { throw NativeSemanticError.invalidValue(path: "/playlists/\(parentID)", expected: "compatible parent and nonempty node name") }
			if case let .cue(cue) = kind, id == cue || !nodes.contains(where: { $0.id == id }) && existingIDs.contains(cue) {
				throw NativeSemanticError.duplicateIdentity(path: "/cue", identity: cue.uuidString)
			}
			let value = try newAttributes(kind, name: name, context: context)
			if let existing = nodes.first(where: { $0.id == id }) {
				var actual = try existing.attributes.object(at: "/playlists/\(id)")
				var expected = try value.object(at: "/new")
				// Visibility is a separate local overlay, including when set later
				// in the same batch. Creation initializes it only for new nodes.
				actual.removeValue(forKey: "is_hidden"); expected.removeValue(forKey: "is_hidden")
				guard parent(id)?.id == parentID, existing.name == name, existing.kind.rawValue == tag, actual == expected else { throw NativeSemanticError.duplicateIdentity(path: "/playlists", identity: id.uuidString) }
				return
			}
			guard !existingIDs.contains(id) else { throw NativeSemanticError.duplicateIdentity(path: "/playlists", identity: id.uuidString) }
			let index = try selectedTree.position(parent: destination, after: after)
			let content: NativeWorkspaceValue = .map(["uuid": NativeContentFactory.id(id), "name": .string(name), "Kind": NativeContentFactory.union(tag, value)])
			try selectedTree.insert(content, parent: NativeStructuralEditing.treeID(destination.nodeID), at: index)
		case let .link(id, presentationID, linkedID, arrangement):
			guard !nodes.contains(where: { $0.id == linkedID }) else { throw NativeSemanticError.duplicateIdentity(path: "/linked_data", identity: linkedID.uuidString) }
			let stored = try item(id)
			let type = try NativeContainerAccess.map(stored, keys: ["ItemType"])
			guard type.get(key: "__tag")?.asValue() == .string(value: "planning_center") else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "Planning Center wrapper") }
			let planning = try NativeContainerAccess.map(type, keys: ["planning_center"])
			let link = try presentation(presentationID, arrangement: arrangement, context: context)
			let linked: NativeWorkspaceValue = .map(["uuid": .string(linkedID.uuidString), "name": .string(link.name), "ItemType": .map(["__tag": .string("presentation"), "presentation": link.value]), "is_hidden": .boolean(false)])
			if let existing = planning.get(key: "linked_data"), existing.asValue() != .null {
				guard try NativeWorkspaceValue(existing.asLoroMap()?.getDeepValue() ?? existing.asValue() ?? .null) == linked else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)/linked_data", expected: "unlinked item; unlink before assigning different content") }
				return
			}
			guard !existingIDs.contains(linkedID) else { throw NativeSemanticError.duplicateIdentity(path: "/linked_data", identity: linkedID.uuidString) }
			try NativeContainerAccess.write(linked, to: planning.insertContainer(key: "linked_data", child: LoroMap()), message: "rv.data.PlaylistItem")
		case let .unlink(id):
			let type = try NativeContainerAccess.map(item(id), keys: ["ItemType"])
			guard type.get(key: "__tag")?.asValue() == .string(value: "planning_center") else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "Planning Center wrapper") }
			let planning = try NativeContainerAccess.map(type, keys: ["planning_center"])
			if let existing = planning.get(key: "linked_data"), existing.asValue() != .null {
				try planning.delete(key: "linked_data")
			}
		case let .arrangement(id, arrangement):
			let stored = try localPresentation(id)
			let value = try NativeWorkspaceValue(stored.getDeepValue()).object(at: "/presentation")
			guard let context else { throw NativeSemanticError.invalidValue(path: "/context", expected: "workspace snapshot for Presentation selection") }
			let reference = try NativeWorkspaceReferenceResolver(streams: context.streams).presentation(value.required("document_path", at: "/presentation"))
			guard let target = reference.documentID else { throw NativeSemanticError.missingReference(path: "/presentation", identity: reference.logicalPath ?? "unresolved Presentation") }
			let selected = try presentation(target, arrangement: arrangement, context: context)
			let fields = try selected.value.object(at: "/presentation")
			for key in ["arrangement", "arrangement_name"] {
				let replacement = try NativeContainerAccess.atomic(fields[key] ?? .null)
				if stored.get(key: key)?.asValue() != replacement {
					try stored.insert(key: key, v: replacement)
				}
			}
		}
	}

	private static func newAttributes(_ kind: NativePlaylistEdit.NewNode, name: String, context: NativeWorkspaceSnapshot?) throws -> NativeWorkspaceValue {
		switch kind {
		case .group: return .map([:])
		case .playlist: return .map(["LinkData": .map(["__tag": .null])])
		case .placeholder: return .map(["is_hidden": .boolean(false), "ItemType": NativeContentFactory.union("placeholder", .map([:]))])
		case let .cue(cue): return .map(["is_hidden": .boolean(false), "ItemType": NativeContentFactory.union("cue", NativeContentFactory.cue(cue, actions: [], name: name))])
		case .header: return .map(["is_hidden": .boolean(false), "ItemType": .map(["__tag": .string("header"), "header": .map(["actions": .list([]), "color": .map(["red": .number(0), "green": .number(0), "blue": .number(0), "alpha": .number(1)])])])])
		case let .presentation(id, arrangement): return try .map(["is_hidden": .boolean(false), "ItemType": .map(["__tag": .string("presentation"), "presentation": presentation(id, arrangement: arrangement, context: context).value])])
		}
	}

	static func presentation(_ id: UUID, arrangement: UUID?, context: NativeWorkspaceSnapshot?) throws -> (name: String, value: NativeWorkspaceValue) {
		guard let stream = context?.streams.first(where: { $0.identity.documentID == id && $0.identity.scope == .shared && $0.identity.kind == "Presentation" }), let path = stream.identity.corePath else { throw NativeSemanticError.missingReference(path: "/Presentation", identity: id.uuidString) }
		let layout = try stream.presentationLayout()
		var selected: NativeWorkspaceValue = .null
		if let arrangement {
			guard let index = layout.arrangements.firstIndex(where: { $0.id == arrangement }) else { throw NativeSemanticError.missingReference(path: "/Presentation/\(id)/arrangements", identity: arrangement.uuidString) }
			let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			selected = try root.required("arrangements", at: "/root").array(at: "/arrangements")[index].object(at: "/arrangement").required("uuid", at: "/arrangement")
		}
		return (layout.name.isEmpty ? String(path.split(separator: "/").last ?? "") : layout.name, .map(["document_path": .map(["platform": .integer(1), "Storage": .null, "RelativeFilePath": .map(["__tag": .string("local"), "local": .map(["root": .integer(10), "path": .string("Libraries/\(path).pro")])])]), "arrangement": selected, "arrangement_name": .string(layout.arrangements.first { $0.id == arrangement }?.name ?? ""), "content_destination": .integer(0)]))
	}
}

extension NativePlaylistEditing {
	static func setExpanded(_ expanded: Bool, node id: UUID, document: LoroDoc, identity: NativeWorkspaceStream.Identity, context: NativeWorkspaceSnapshot?, targetVersion: NativeEditingTarget?) throws {
		guard identity.scope == .client, ["PlaylistLibrary", "PlaylistMedia", "PlaylistAudio"].contains(identity.kind),
		      let shared = context?.streams.first(where: { $0.identity.documentID == identity.documentID && $0.identity.kind == identity.kind && $0.identity.scope == .shared })
		else { throw NativeSemanticError.invalidValue(path: "/node_states", expected: "client playlist with a matching shared stream") }
		let layout = try NativePlaylistLayout(root: shared.decodedValue().object(at: "/").required("root", at: "/"))
		func find(_ nodes: [NativePlaylistLayout.Node]) -> NativePlaylistLayout.Node? {
			for node in nodes {
				if node.id == id {
					return node
				}
				if let match = find(node.children) {
					return match
				}
			}
			return nil
		}
		guard let node = find(layout.playlists + layout.liveVideoPlaylists), node.kind != .item else {
			throw NativeSemanticError.missingReference(path: "/playlists", identity: id.uuidString)
		}
		let root = document.getMap(id: "root")
		guard root.get(key: "type")?.asValue() == .i64(value: Int64(layout.type)),
		      let states = root.get(key: "node_states")?.asLoroMap()
		else { throw NativeSemanticError.invalidValue(path: "/node_states", expected: "matching playlist type and native state map") }
		let keys = states.keys().filter { UUID(uuidString: $0) == id }
		let state: LoroMap
		if let key = keys.first {
			guard keys.count == 1, let existing = states.get(key: key)?.asLoroMap(),
			      case let .string(stored)? = existing.get(key: "uuid")?.asValue(), UUID(uuidString: stored) == id
			else { throw NativeSemanticError.invalidValue(path: "/node_states/\(id)", expected: "one client state with matching UUID") }
			state = existing
		} else {
			state = try states.insertContainer(key: id.uuidString, child: LoroMap())
			try state.insert(key: "uuid", v: id.uuidString)
			if targetVersion?.supportsPlaylistShell != false {
				_ = try state.insertContainer(key: "shell_items", child: LoroMap())
			}
		}
		if state.get(key: "expanded")?.asValue() != .bool(value: expanded) {
			try state.insert(key: "expanded", v: expanded)
		}
	}
}
