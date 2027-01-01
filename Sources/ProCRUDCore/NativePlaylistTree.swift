import Foundation
import Loro

/// Both the regular and the Video Inputs trees use this storage. Always
/// resolve the branch by native ID before asking Loro for its node handle.
/// Tree operation IDs in different branches need not be distinct.
struct NativePlaylistTree {
	typealias Node = NativePlaylistLayout.Node
	typealias Value = NativeWorkspaceValue
	typealias Content = NativeContentFactory

	let tree: LoroTree
	let branch: String
	let nodes: [Node]
	let parentIDs: [UUID: UUID]
	let type: Int

	init(_ document: LoroDoc, identity: NativeWorkspaceStream.Identity, selecting id: UUID) throws {
		let root = document.getMap(id: "root")
		let layout = try NativePlaylistLayout(root: Value(root.getDeepValue()))
		let kinds = [1: "PlaylistLibrary", 2: "PlaylistMedia", 3: "PlaylistAudio"]
		guard identity.scope == .shared, kinds[layout.type] == identity.kind else {
			throw NativeSemanticError.invalidValue(path: "/playlist", expected: "shared playlist of the matching type")
		}
		type = layout.type
		let live = Self.flatten(layout.liveVideoPlaylists)
		let isLive = live.contains { $0.id == id }
		branch = isLive ? "live_video_playlist_nodes" : "playlists"
		nodes = isLive ? live : Self.flatten(layout.playlists)
		guard nodes.contains(where: { $0.id == id }) else { throw NativeSemanticError.missingReference(path: "/root/playlists", identity: id.uuidString) }
		guard let stored = root.get(key: branch)?.asLoroTree() else { throw NativeSemanticError.invalidValue(path: branch, expected: "native playlist tree") }
		tree = stored
		parentIDs = Dictionary(uniqueKeysWithValues: nodes.flatMap { node in node.children.map { ($0.id, node.id) } })
	}

	static func flatten(_ nodes: [Node]) -> [Node] {
		nodes.flatMap { [$0] + flatten($0.children) }
	}

	func node(_ id: UUID) throws -> Node {
		guard let result = nodes.first(where: { $0.id == id }) else { throw NativeSemanticError.missingReference(path: branch, identity: id.uuidString) }
		return result
	}

	func parent(_ id: UUID) -> Node? {
		guard let parent = parentIDs[id] else { return nil }
		return nodes.first { $0.id == parent }
	}

	func metadata(_ node: Node) throws -> LoroMap {
		try tree.getMeta(target: NativeStructuralEditing.treeID(node.nodeID))
	}

	func attributes(_ node: Node) throws -> LoroMap {
		try NativeContainerAccess.map(metadata(node), keys: ["Kind", node.kind.rawValue])
	}

	func requireLocal(_ node: Node, allowSmartFolder: Bool = false) throws {
		var current: Node? = node
		while let selected = current {
			let fields = try selected.attributes.object(at: "/playlists/\(selected.id)")
			let link = try fields.optional("LinkData")?.object(at: "/LinkData")
			if let tag = link?.optional("__tag"), !(allowSmartFolder && node.id == selected.id && tag == .string("smart_directory")) {
				throw NativeSemanticError.unsupportedNode(path: "/playlists/\(selected.id)", kind: "managed playlist structure")
			}
			if selected.kind == .item, let type = fields.optional("ItemType"), try type.tagged(at: "/ItemType").tag == "planning_center" {
				throw NativeSemanticError.unsupportedNode(path: "/playlists/\(selected.id)", kind: "Planning Center-owned item")
			}
			current = parent(selected.id)
		}
	}

	func position(parent destination: Node, after: UUID?, excluding: UUID? = nil) throws -> UInt32 {
		let children = destination.children.filter { $0.id != excluding }
		guard let after else { return 0 }
		guard let index = children.firstIndex(where: { $0.id == after }) else { throw NativeSemanticError.missingReference(path: "/playlists/\(destination.id)/children", identity: after.uuidString) }
		return UInt32(index + 1)
	}

	@discardableResult
	func insert(_ value: Value, parent: TreeId, at index: UInt32) throws -> TreeId {
		tree.enableFractionalIndex(jitter: 0)
		let created = try tree.createAt(parent: .node(id: parent), index: index)
		try NativeContainerAccess.write(value, to: tree.getMeta(target: created), message: "rv.data.PlaylistNode")
		return created
	}
}

extension NativePlaylistLayout.Node {
	var metadata: NativeWorkspaceValue {
		.map(["uuid": NativeContentFactory.id(id), "name": .string(name), "Kind": NativeContentFactory.union(kind.rawValue, attributes)])
	}

	/// Template items are standalone PlaylistItems. Their UUID, name, and
	/// visibility live in separate parent and child maps on a native tree.
	func asItem() throws -> NativeWorkspaceValue {
		guard kind == .item else { throw NativeSemanticError.invalidValue(path: "/playlists/\(id)", expected: "playlist item") }
		var fields = try attributes.object(at: "/playlist")
		fields["uuid"] = NativeContentFactory.id(id)
		fields["name"] = .string(name)
		return .map(fields)
	}
}

extension NativePlaylistEdit {
	var branchSelector: UUID {
		switch self {
		case let .rename(id, _), let .hidden(id, _), let .move(id, _, _), let .remove(id), let .create(_, id, _, _, _),
		     let .link(id, _, _, _), let .unlink(id), let .arrangement(id, _): id
		}
	}
}

extension NativePlaylistTree {
	/// Native Rename updates the nested cue as well as the row. Of its
	/// media actions, only the first ordinary one can take the cue name.
	/// Live inputs keep their input label.
	func rename(_ row: Node, to name: String) throws {
		guard row.name != name else { return }
		try metadata(row).insert(key: "name", v: name)
		guard row.kind == .item, case let .map(fields) = row.attributes,
		      case let .map(item) = fields["ItemType"], item["__tag"] == .string("cue"),
		      case let .map(cue) = item["cue"] else { return }
		let stored = try NativeContainerAccess.map(attributes(row), keys: ["ItemType", "cue"])
		try stored.insert(key: "name", v: name)
		let path = "/root/\(branch)/@\(row.id)/Kind/item/ItemType/cue/actions"
		let actions = try cue.optional("actions")?.array(at: path) ?? []
		for (index, action) in actions.enumerated() {
			let fields = try action.object(at: path)
			guard fields["type"] == .integer(Int64(NativeActionKind.media.code)) else { continue }
			let content = try fields.required("ActionTypeData", at: path).tagged(at: path)
			let media = try content.value.object(at: path).required("element", at: path).object(at: path)
			if try media.required("TypeProperties", at: path).tagged(at: path).tag == "live_video" {
				return
			}
			guard let child = stored.get(key: "actions")?.asLoroMovableList()?.get(index: UInt32(index))?.asLoroMap() else {
				throw NativeSemanticError.invalidValue(path: path, expected: "stored media action")
			}
			try child.insert(key: "name", v: name)
			return
		}
	}
}
