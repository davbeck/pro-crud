import Foundation
import Loro

public enum NativePlaylistContentEdit: Codable, Equatable, Sendable {
	public enum Template: Codable, Equatable, Sendable {
		case name(String)
		case path(String)
	}

	case importFile(NativeFileInput, parent: UUID, after: UUID?, namespace: UUID, library: String?, reusePresentations: Bool, bindings: [String: UUID] = [:])
	case duplicate(source: UUID, id: UUID, parent: UUID, name: String, after: UUID?, copyExpansion: Bool)
	case remove(UUID, removeExpansion: Bool)
	case folder(UUID, directory: String?, foreground: Bool)
	case presentation(item: UUID, presentation: UUID, arrangement: UUID?)
	case link(item: UUID, source: UUID, node: UUID, linked: UUID)
	case unlink(item: UUID)
	case capture(source: UUID, playlist: UUID, name: String, namespace: UUID, path: String?)
	case apply(source: UUID, template: Template, playlist: UUID, namespace: UUID, after: UUID?, replace: Bool)
	case reconcile(playlist: UUID, sourcePlaylist: UUID, checkpoint: Data, skipMissing: Bool, replaceExisting: Bool)
	case convert(playlist: UUID)
	case sequence(item: UUID, presentation: UUID, arrangement: UUID, name: String, linked: UUID)
}

extension NativeWorkspaceDraft {
	mutating func playlistContent(_ edit: NativePlaylistContentEdit, key: NativeStreamKey) throws {
		let destination = try stream(key)
		guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared playlist or templates") }
		let document = try destination.verifiedDocument()
		func tree(_ node: UUID) throws -> NativePlaylistTree {
			try NativePlaylistTree(document, identity: destination.identity, selecting: node)
		}
		let editor = NativeObjectEditor(document: document, identity: destination.identity)
		func link(_ id: UUID) throws -> NativePlaylistLink {
			if destination.identity.kind == "PlaylistTemplates" {
				return try editor.templateLink(id)
			}
			return try tree(id).playlistLink(id)
		}
		switch edit {
		case let .importFile(input, parent, after, namespace, library, reuse, bindings):
			try importPlaylist(input, editor: editor, parent: parent, after: after, namespace: namespace, library: library, reuse: reuse, bindings: bindings)
		case let .duplicate(source, id, parent, name, after, expansion):
			let branch = try tree(source)
			let copy = try branch.duplicate(source, id: id, parent: parent, name: name, after: after)
			recordPlaylistCopy(copy)
			assigned["node"] = id
			if expansion {
				let nodes = try NativePlaylistTree.flatten([branch.node(source)]).filter { $0.kind != .item }
				try editExpansion(key, nodes: nodes, copy: copy)
			}
		case let .remove(id, expansion):
			let branch = try tree(id)
			let selected = try branch.node(id)
			let nodes = NativePlaylistTree.flatten([selected])
			guard branch.parent(id) != nil else { throw NativeSemanticError.invalidValue(path: branch.branch, expected: "a non-root subtree") }
			for node in nodes {
				try branch.requireLocal(node)
			}
			if expansion {
				try editExpansion(key, nodes: nodes, copy: nil)
			}
			try branch.tree.delete(target: NativeStructuralEditing.treeID(selected.nodeID))
		case let .folder(id, directory, foreground):
			try tree(id).setFolder(id, directory: directory, foreground: foreground)
		case let .presentation(item, id, arrangement):
			let reference = try NativePlaylistEditing.presentation(id, arrangement: arrangement, context: current)
			try link(item).setPresentation(to: reference.value)
		case let .link(item, source, node, linked):
			let source = try stream(.init(documentID: source))
			let branch = try NativePlaylistTree(source.verifiedDocument(), identity: source.identity, selecting: node)
			let original = try branch.node(node)
			try branch.requireLocal(original)
			let value = try original.asItem()
			var copy = try NativeIdentityCopy(namespace: linked)
			try copy.collect(value, type: "rv.data.PlaylistItem")
			try copy.assign(node, to: linked)
			try link(item).setLink(to: copy.remap(value, type: "rv.data.PlaylistItem"))
			recordPlaylistCopy(copy)
			assigned["linkedItem"] = linked
		case let .unlink(item): try link(item).setLink(to: nil)
		case let .capture(source, playlist, name, namespace, path):
			let source = try stream(.init(documentID: source))
			let branch = try NativePlaylistTree(source.verifiedDocument(), identity: source.identity, selecting: playlist)
			let captured = try branch.capture(playlist, namespace: namespace)
			try editor.savePlaylistTemplate(name: name, items: captured.items, path: path)
			if captured.items.contains(where: NativePlaylistTree.hasTemplateActions) {
				warnings.append(.init(code: .playlistTemplateActions, path: path ?? "/root/templates", message: "ProPresenter 22.2 can discard header and cue actions, lose playlist item targets, or re-enable disabled actions when creating a playlist from a template. Use apply-playlist-template to retain the stored actions."))
			}
			recordPlaylistCopy(captured.copy)
		case let .apply(source, template, playlist, namespace, after, replace):
			let source = try stream(.init(documentID: source))
			let catalog = try NativeObjectEditor(document: source.verifiedDocument(), identity: source.identity)
			let items = try catalog.playlistTemplate(template)
			let copy = try tree(playlist).applyItems(items, to: playlist, namespace: namespace, after: after, replace: replace)
			recordPlaylistCopy(copy)
		case let .reconcile(playlist, sourcePlaylist, checkpoint, skipMissing, replace):
			remapped = try tree(playlist).reconcile(playlist, from: destination, checkpoint: checkpoint, sourcePlaylist: sourcePlaylist, skipMissing: skipMissing, replace: replace)
		case let .convert(playlist):
			guard destination.identity.kind == "PlaylistLibrary" else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "a Library playlist") }
			try tree(playlist).convert(playlist)
		case let .sequence(item, presentation, arrangement, name, linked):
			let sequence = try NativePlanningCenterSequence(snapshot: current, playlistStreamID: key.documentID, itemID: item, presentationID: presentation, arrangementID: arrangement, name: name, linkedItemID: linked)
			for operation in sequence.operations {
				try apply(operation)
			}
			assigned["arrangement"] = arrangement
			return
		}
		if let patch = try NativeLocalPatch.finish(document, stream: destination, workspaceID: original.workspaceID, referenceReadSet: nil) {
			put(key, patch.stream(replacing: destination))
		}
	}

	private mutating func recordPlaylistCopy(_ copy: NativeIdentityCopy) {
		remapped = copy.identities
		mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
	}

	private mutating func editExpansion(_ shared: NativeStreamKey, nodes: [NativePlaylistTree.Node], copy: NativeIdentityCopy?) throws {
		let key = NativeStreamKey(documentID: shared.documentID, scope: .client)
		try mutate(key) { [targetVersion] document in
			let states = try NativeContainerAccess.map(document.getMap(id: "root"), keys: ["node_states"])
			for node in nodes {
				let keys = states.keys().filter { UUID(uuidString: $0) == node.id }
				guard let name = keys.first else { continue }
				guard keys.count == 1, let stored = states.get(key: name)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: name, expected: "one local state map") }
				let fields = try NativeWorkspaceValue(stored.getDeepValue()).object(at: name)
				guard try fields.required("uuid", at: name).uuid(at: name) == node.id else { throw NativeSemanticError.invalidValue(path: name, expected: "matching state UUID") }
				if let copy, let id = copy.identities[node.id] {
					guard states.get(key: id.uuidString) == nil else { throw NativeSemanticError.duplicateIdentity(path: "/node_states", identity: id.uuidString) }
					// Only expansion is a user preference. The smart-playlist
					// shell cache belongs to the app and is never duplicated.
					var value = ["uuid": Content.id(id), "expanded": fields["expanded"] ?? .boolean(false)]
					if targetVersion?.supportsPlaylistShell != false {
						value["shell_items"] = .map([:])
					}
					try NativeContainerAccess.write(.map(value), to: states.insertContainer(key: id.uuidString, child: LoroMap()), message: "rv.data.PlaylistNodeLocal")
				} else if copy == nil {
					guard Set(fields.keys).isSubset(of: ["uuid", "expanded", "shell_items"]), try fields.optional("shell_items")?.object(at: name).isEmpty != false else {
						throw NativeSemanticError.unsupportedNode(path: name, kind: "additional local state, keep expansion data")
					}
					try states.delete(key: name)
				}
			}
		}
	}
}

extension NativePlaylistTree {
	func duplicate(_ source: UUID, id: UUID, parent destination: UUID, name: String, after: UUID?) throws -> NativeIdentityCopy {
		let original = try node(source)
		let owner = try node(destination)
		let all = Self.flatten([original])
		guard !name.isEmpty, parent(source) != nil, !nodes.contains(where: { $0.id == id }),
		      original.kind == .item ? owner.kind == .playlist : owner.kind == .group
		else {
			throw NativeSemanticError.invalidValue(path: branch, expected: "a fresh ID, a non-root source and compatible destination")
		}
		try requireLocal(owner)
		var copy = try NativeIdentityCopy(namespace: id)
		var bodies: [UUID: Value] = [:]
		for row in all {
			try requireLocal(row)
			let body = try Value(metadata(row).getDeepValue())
			try copy.collect(body, type: "rv.data.PlaylistNode")
			bodies[row.id] = body
		}
		try copy.assign(source, to: id)
		func append(_ row: Node, parent: TreeId, index: UInt32) throws {
			guard let body = bodies[row.id] else { throw NativeWriteError.invalidBatch }
			var fields = try copy.remap(body, type: "rv.data.PlaylistNode").object(at: branch)
			if row.id == source {
				fields["name"] = .string(name)
			}
			let next = try insert(.map(fields), parent: parent, at: index)
			for (position, child) in row.children.enumerated() {
				try append(child, parent: next, index: UInt32(position))
			}
		}
		try append(original, parent: NativeStructuralEditing.treeID(owner.nodeID), index: position(parent: owner, after: after))
		return copy
	}

	func setFolder(_ id: UUID, directory: String?, foreground: Bool) throws {
		let selected = try node(id)
		guard [2, 3].contains(type), selected.kind == .playlist, parent(id) != nil else {
			throw NativeSemanticError.invalidValue(path: branch, expected: "a Media or Audio playlist")
		}
		try requireLocal(selected, allowSmartFolder: true)
		let fields = try selected.attributes.object(at: branch)
		let previous = try fields.optional("LinkData")?.object(at: branch).optional("__tag")
		let link: Value
		if let directory {
			guard directory.hasPrefix("/"), !directory.utf8.contains(0), previous != nil || selected.children.isEmpty else {
				throw NativeSemanticError.invalidValue(path: "/directory", expected: "absolute folder path on an empty playlist or existing smart folder")
			}
			let url = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
			let rule: Value = .map(["smart_directory": NativeMediaAuthoring.absolute(url.absoluteString), "import_behavior": .integer(foreground ? 1 : 0)])
			link = Content.union("smart_directory", rule)
		} else {
			link = .map(["__tag": .null])
		}
		try NativeSubgraph().update(["LinkData": link], in: attributes(selected), type: "rv.data.PlaylistNode.Playlist")
	}

	func playlistLink(_ id: UUID) throws -> NativePlaylistLink {
		let selected = try node(id)
		guard selected.kind == .item else { throw NativeSemanticError.invalidValue(path: branch, expected: "playlist item") }
		let tag = try selected.attributes.object(at: branch).required("ItemType", at: branch).tagged(at: branch).tag
		if tag == "presentation" {
			try requireLocal(selected)
		}
		return try NativePlaylistLink(tag: tag, body: NativeContainerAccess.map(attributes(selected), keys: ["ItemType", tag]), branch: branch)
	}
}

private extension NativeObjectEditor {
	func templateLink(_ id: UUID) throws -> NativePlaylistLink {
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		var selected: NativeNode?
		try traversal.visit(Value(document.getDeepValue())) { node in
			guard node.message == "rv.data.PlaylistItem", node.id == id, node.readOnly == nil else { return }
			guard selected == nil else { throw NativeSemanticError.duplicateIdentity(path: node.path, identity: id.uuidString) }
			selected = node
		}
		guard let node = selected, let value = node.value, let map = try node.slot(in: document).map else {
			throw NativeSemanticError.missingReference(path: "/root/templates", identity: id.uuidString)
		}
		let tag = try value.object(at: node.path).required("ItemType", at: node.path).tagged(at: node.path).tag
		return try NativePlaylistLink(tag: tag, body: NativeContainerAccess.map(map, keys: ["ItemType", tag]), branch: node.path)
	}
}

/// Both the tree's Item node and a playlist template's list item carry
/// the same payload. Change only the local payload inside the wrapper.
struct NativePlaylistLink {
	typealias Value = NativeWorkspaceValue
	let tag: String
	let body: LoroMap
	let branch: String

	func setPresentation(to value: Value) throws {
		let map: LoroMap
		if tag == "presentation" {
			map = body
		} else if ["planning_center", "placeholder"].contains(tag) {
			map = try NativeContainerAccess.map(body, keys: ["linked_data", "ItemType", "presentation"])
		} else {
			throw NativeSemanticError.invalidValue(path: branch, expected: "existing presentation link")
		}
		var changes = try value.object(at: branch)
		changes.removeValue(forKey: "content_destination")
		try NativeSubgraph().update(changes, in: map, type: "rv.data.PlaylistItem.Presentation")
	}

	func setLink(to value: Value?) throws {
		guard ["placeholder", "planning_center"].contains(tag) else { throw NativeSemanticError.invalidValue(path: branch, expected: "placeholder or connected wrapper") }
		let previous = try Value(body.getDeepValue()).object(at: branch).optional("linked_data")
		if let value {
			let kind = try value.object(at: branch).required("ItemType", at: branch).tagged(at: branch).tag
			guard ["cue", "presentation", "header"].contains(kind) else { throw NativeSemanticError.invalidValue(path: branch, expected: "standard cue, header or presentation link") }
			if value == previous {
				return
			}
			guard previous == nil else { throw NativeSemanticError.invalidValue(path: branch, expected: "unlink the existing content first") }
			try NativeContainerAccess.write(value, to: body.insertContainer(key: "linked_data", child: LoroMap()), message: "rv.data.PlaylistItem")
		} else if previous != nil {
			try NativeSubgraph().update(["linked_data": .null], in: body, type: tag == "placeholder" ? "rv.data.PlaylistItem.Placeholder" : "rv.data.PlaylistItem.PlanningCenter")
		}
	}
}
