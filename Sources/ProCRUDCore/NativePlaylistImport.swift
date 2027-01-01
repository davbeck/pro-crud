import Foundation
import Loro

/// Playlist archives contain nested playlists and items. A workspace stores a
/// tree of placements instead. The export root represents the destination
/// group, and is never inserted as an extra level in the user's library.
private struct NativePlaylistArchive {
	typealias Value = NativeWorkspaceValue
	typealias Content = NativeContentFactory
	let base: URL
	let archive: TemporaryDirectoryOwner?
	let document: LoroDoc

	init(_ input: NativeFileInput) throws {
		try input.check()
		let bytes: Data
		if input.url.pathExtension.lowercased() == "proplaylist" {
			let loaded = try DocumentLoader.loadForValidation(from: input.url)
			guard let directory = loaded.resourceDirectory, let owner = loaded.temporaryResourceOwner else { throw NativeWriteError.invalidBatch }
			base = directory
			archive = owner
			bytes = try Data(contentsOf: directory.appendingPathComponent("data"))
		} else {
			base = input.url.deletingLastPathComponent()
			archive = nil
			bytes = try Data(contentsOf: input.url)
		}
		let message = "rv.data.PlaylistDocument"
		let decoded = try NativeWireDecoder().decode(bytes, message: message).object(at: "/root")
		var root: [String: Value] = try ["type": decoded.required("type", at: "/root")]
		for (name, field) in [("root_node", "playlists"), ("live_video_playlist", "live_video_playlist_nodes")] {
			let branch = try decoded.optional(name).map { try Self.placement($0, parent: nil, index: 0, item: false) }
			root[field] = .list(branch.map { [$0] } ?? [])
		}
		_ = try NativePlaylistLayout(root: .map(root))
		document = LoroDoc()
		try NativeContainerAccess.write(.map(root), to: document.getMap(id: "root"), message: message)
	}

	private static func placement(_ value: Value, parent: String?, index: Int, item: Bool) throws -> Value {
		var fields = try value.object(at: "/playlist")
		let id = try fields.required("uuid", at: "/playlist").uuid(at: "/playlist").uuidString
		let name = try fields.required("name", at: "/playlist")
		fields.removeValue(forKey: "uuid")
		fields.removeValue(forKey: "name")
		let content: Value
		var children: [Value] = []
		if item {
			content = Content.union("item", .map(fields))
		} else {
			let selected = try fields.required("ChildrenType", at: "/playlist").tagged(at: "/playlist")
			let rows = try selected.value.object(at: "/playlist").required(selected.tag, at: "/playlist").array(at: "/playlist")
			let leaf = selected.tag == "items"
			let link = try fields.required("LinkData", at: "/playlist")
			guard leaf || link == .map(["__tag": .null]) else { throw NativeSemanticError.unsupportedNode(path: id, kind: "linked group") }
			content = leaf ? Content.union("playlist", .map(["LinkData": link])) : Content.union("group", .map([:]))
			children = try rows.enumerated().map { try placement($1, parent: id, index: $0, item: leaf) }
		}
		let metadata: Value = .map(["name": name, "uuid": .string(id), "Kind": content])
		return .map(["id": .string(id), "index": .integer(Int64(index)), "parent": parent.map(Value.string) ?? .null, "fractional_index": .string(""), "meta": metadata, "children": .list(children)])
	}
}

extension NativeWorkspaceDraft {
	mutating func importPlaylist(_ input: NativeFileInput, editor: NativeObjectEditor, parent: UUID, after: UUID?, namespace: UUID, library: String?, reuse: Bool, bindings: [String: UUID]) throws {
		let archive = try NativePlaylistArchive(input)
		let destination = try NativePlaylistTree(editor.document, identity: editor.identity, selecting: parent)
		let group = try destination.node(parent)
		try destination.requireLocal(group)
		guard group.kind == .group else { throw NativeSemanticError.invalidValue(path: "/parent", expected: "playlist group") }
		try adoptPresentations(archive, identity: editor.identity, namespace: namespace, library: library, reuse: reuse, bindings: bindings)
		let value = try transferredContent(document: archive.document, identity: editor.identity, sourceRoot: archive.base, locations: [:], archive: archive.archive)
		let source = try NativePlaylistLayout(root: value)
		guard source.type == destination.type, let root = source.playlists.first else {
			throw NativeSemanticError.invalidValue(path: "/file", expected: "playlist of matching type with an export root")
		}
		let entries = root.kind == .group ? root.children : [root]
		let inputs = source.liveVideoPlaylists.first?.children ?? []
		let nodes = NativePlaylistTree.flatten(entries + inputs)
		var copy = try NativeIdentityCopy(namespace: namespace, importingProviderSnapshot: true)
		for node in nodes {
			try copy.collect(node.metadata, type: "rv.data.PlaylistNode")
		}
		try copy.bind(bindings)
		try copy.bind(Dictionary(uniqueKeysWithValues: remapped.map { ($0.key.uuidString, $0.value) }))
		if root.kind == .group {
			try copy.bind([root.id.uuidString: parent])
		}
		func append(_ branch: NativePlaylistTree, _ rows: [NativePlaylistTree.Node], to owner: TreeId, at start: UInt32) throws {
			for (offset, row) in rows.enumerated() {
				let meta = try copy.remap(row.metadata, type: "rv.data.PlaylistNode")
				let created = try branch.insert(meta, parent: owner, at: start + UInt32(offset))
				try append(branch, row.children, to: created, at: 0)
			}
		}
		if !inputs.isEmpty {
			let layout = try NativePlaylistLayout(root: NativeWorkspaceValue(editor.document.getMap(id: "root").getDeepValue()))
			guard let live = layout.liveVideoPlaylists.first, let original = source.liveVideoPlaylists.first, live.kind == .playlist, original.kind == .playlist else {
				throw NativeSemanticError.invalidValue(path: "/live_video_playlist", expected: "a matching live input playlist")
			}
			try copy.bind([original.id.uuidString: live.id])
			let branch = try NativePlaylistTree(editor.document, identity: editor.identity, selecting: live.id)
			try append(branch, inputs, to: NativeStructuralEditing.treeID(live.nodeID), at: UInt32(live.children.count))
		}
		try append(destination, entries, to: NativeStructuralEditing.treeID(group.nodeID), at: destination.position(parent: group, after: after))
		_ = try NativePlaylistLayout(root: NativeWorkspaceValue(editor.document.getMap(id: "root").getDeepValue()))
		remapped.merge(copy.identities) { _, new in new }
		mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
	}

	/// Resolve each logical dependency once, including repeated and nested
	/// links. Absolute paths from the exporting computer are never followed.
	private mutating func adoptPresentations(_ input: NativePlaylistArchive, identity: NativeWorkspaceStream.Identity, namespace: UUID, library: String?, reuse: Bool, bindings: [String: UUID]) throws {
		var traversal = try NativeDocumentTraversal(identity: identity, document: input.document)
		var references: [NativeNode] = []
		try traversal.visit(NativeWorkspaceValue(input.document.getDeepValue())) { node in
			if node.owner == "rv.data.PlaylistItem.Presentation", node.field?.protoName == "document_path", node.value != nil {
				references.append(node)
			}
		}
		guard traversal.unknown.isEmpty else { throw NativeProjectionError(issues: traversal.unknown) }
		var imported: [String: String] = [:]
		var adoptedFiles: [URL: String] = [:]
		var reused: [String: NativeWorkspaceStream] = [:]
		let originals = current.streams
		for node in references {
			guard let value = node.value, let location = value.localResource?.path, location.lowercased().hasSuffix(".pro"), let field = node.field else {
				throw NativeEditIssue(.unavailableDependency, "No workspace or archive relative presentation path.", path: node.path)
			}
			let name = Path.name(location)
			let original = value.catalogResource(kind: identity.kind)?.path
			let proposed = library.map { $0 + "/" + name.dropLast(4) } ?? original
			guard let proposed else { throw NativeEditIssue(.invalidTarget, "Choose a destination library for this playlist.", path: location) }
			let requested = try Path.normalized(proposed, kind: "Presentation")
			let target: String
			if let previous = imported[location] {
				target = previous
			} else if reuse, let match = originals.first(where: { $0.identity.kind == "Presentation" && $0.identity.corePath.map(Path.key) == Path.key(requested) }), let path = match.identity.corePath {
				_ = try match.verifiedDocument()
				target = path
				resourcesReused.insert(match.identity.documentID)
				reused[location] = match
			} else {
				guard let owner = input.archive else { throw NativeEditIssue(.unavailableDependency, "Import the referenced Presentation before using a raw playlist.", path: location) }
				let direct = try NativeFilePlan.resolve(location, in: input.base)
				let file = FileManager.default.fileExists(atPath: direct.path) ? direct : input.base.appendingPathComponent(name)
				guard FileManager.default.fileExists(atPath: file.path), adoptedFiles[file] == nil else {
					throw NativeEditIssue(.unavailableDependency, "Expected a distinct bundled Presentation or explicit reuse of a catalog member.", path: location)
				}
				adoptedFiles[file] = location
				let source = try importData(Data(contentsOf: file), kind: .presentation, resources: input.base, archive: owner)
				guard let sourceID = source.nativeID, remapped[sourceID] == nil else { throw NativeSemanticError.duplicateIdentity(path: location, identity: "Presentation") }
				let destination = NativeIdentityCopy.derived(namespace, "presentation/" + sourceID.uuidString)
				var path = requested, index = 1
				while current.streams.contains(where: { $0.identity.corePath.map(Path.key) == Path.key(path) }) {
					index += 1
					path = "\(requested) (\(index))"
				}
				target = path
				let transfer = try NativeDocumentTransfer(source: .file(kind: .presentation, input: NativeFileInput(url: file)), mode: .create, path: path)
				try incorporate(source, kind: "Presentation", sourceID: sourceID, edit: transfer, key: .init(documentID: destination), bindings: bindings)
			}
			if let match = reused[location], let parent = node.parent {
				// A prior import namespaces its arrangement IDs under the new
				// Presentation. Never choose between arrangements by title.
				let selected = try NativeDocumentTraversal.resolve(parent, in: input.document, identity: identity)
				if let old = try selected.value?.object(at: parent).optional("arrangement")?.uuid(at: parent), bindings[old.uuidString] == nil {
					let known = try match.presentationLayout().arrangements.map(\.id)
					let copied = NativeIdentityCopy.derived(match.identity.documentID, old.uuidString)
					if !known.contains(old), known.contains(copied) {
						remapped[old] = copied
					}
				}
			}
			imported[location] = target
			let updated = NativeContentFactory.url(Path.location(target, kind: "Presentation"))
			try NativeFieldEditing.assign(updated, field: field, slot: node.slot(in: input.document), path: node.path, schema: traversal.schema)
		}
	}
}
