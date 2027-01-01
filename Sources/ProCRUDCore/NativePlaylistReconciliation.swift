import Foundation
import Loro

/// A bookmark into a shared stream's history. It contains no provider data
/// or copied playlist content. Reconciliation uses the local history even if
/// the service has replaced every outer row ID and changed the plan order.
public struct NativePlaylistCheckpoint: Encodable, Sendable {
	public let workspaceID: UUID
	public let batchID: UUID
	public let version = NativeEditBatch.version
	public let operations: [NativeEditValue]

	public init(snapshot: NativeWorkspaceSnapshot, stream: UUID, playlist: UUID, batchID: UUID = UUID()) throws {
		guard let source = snapshot.streams.first(where: { $0.identity.key == NativeStreamKey(documentID: stream) && $0.identity.kind == "PlaylistLibrary" }) else {
			throw NativeEditIssue(.invalidTarget, "Expected the shared PlaylistLibrary stream.")
		}
		let document = try source.verifiedDocument()
		let branch = try NativePlaylistTree(document, identity: source.identity, selecting: playlist)
		_ = try NativePlanOverrides(branch, playlist: playlist)
		self.batchID = batchID
		workspaceID = snapshot.workspaceID
		operations = [.object([
			"op": .string(NativeEditCommand.reconcilePlaylist.rawValue), "stream": .string(stream.uuidString),
			"playlist": .string(playlist.uuidString), "sourcePlaylist": .string(playlist.uuidString),
			"checkpoint": .string(document.stateFrontiers().encode().base64EncodedString()),
			"skipMissing": .boolean(false), "replaceExisting": .boolean(false),
		])]
	}
}

private struct NativePlanOverrides {
	typealias Value = NativeWorkspaceValue
	struct Key: Hashable {
		let id: String
		let service: String?
		let parent: String?
	}

	struct Entry {
		let node: UUID
		let hidden: Bool
		let linked: Value?
	}

	let plan: String
	let parent: String
	let entries: [Key: Entry]

	init(_ branch: NativePlaylistTree, playlist: UUID) throws {
		let node = try branch.node(playlist)
		let key = "/playlists/\(playlist)"
		let fields = try node.attributes.object(at: key)
		let provider = try fields.required("LinkData", at: key).tagged(at: key)
		guard node.kind == .playlist, provider.tag == "pco_plan" else { throw NativeSemanticError.invalidValue(path: key, expected: "Planning Center playlist") }
		let remote = try provider.value.object(at: key)
		func identifier(_ source: [String: Value], _ field: String) -> String? {
			if case let .string(id) = source[field + "_str"], !id.isEmpty {
				return id
			}
			if case let .integer(id) = source[field + "_num"], id > 0 {
				return String(id)
			}
			return nil
		}
		guard let plan = identifier(remote, "plan_id"), let parent = identifier(remote, "parent_id") else {
			throw NativeSemanticError.invalidValue(path: key, expected: "stored plan and service type IDs")
		}
		self.plan = plan
		self.parent = parent
		var rows: [Key: Entry] = [:]
		for row in node.children {
			let path = "/playlists/\(row.id)"
			let fields = try row.attributes.object(at: path)
			let selected = try fields.required("ItemType", at: path).tagged(at: path)
			guard selected.tag == "planning_center" else { continue }
			let wrapper = try selected.value.object(at: path)
			let item = try wrapper.required("item", at: path).object(at: path)
			guard let id = identifier(item, "pco_id"), case let .boolean(hidden) = fields["is_hidden"] ?? .boolean(false) else {
				throw NativeSemanticError.invalidValue(path: path, expected: "stored Planning Center item ID and visibility")
			}
			let key = Key(id: id, service: identifier(item, "service_id"), parent: identifier(item, "parent_id"))
			guard rows[key] == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: id) }
			rows[key] = Entry(node: row.id, hidden: hidden, linked: wrapper.optional("linked_data"))
		}
		entries = rows
	}
}

extension NativePlaylistTree {
	func reconcile(_ playlist: UUID, from source: NativeWorkspaceStream, checkpoint: Data, sourcePlaylist: UUID, skipMissing: Bool, replace: Bool) throws -> [UUID: UUID] {
		let history = try source.verifiedDocument()
		let version = try Frontiers.decode(bytes: checkpoint)
		guard source.identity.kind == "PlaylistLibrary", history.frontiersToVv(frontiers: version) != nil else {
			throw NativeEditIssue(.unavailableDependency, "The checkpoint is absent from this playlist's history.")
		}
		try history.checkout(frontiers: version)
		let previous = try NativePlaylistTree(history, identity: source.identity, selecting: sourcePlaylist)
		let old = try NativePlanOverrides(previous, playlist: sourcePlaylist)
		let current = try NativePlanOverrides(self, playlist: playlist)
		guard old.plan == current.plan, old.parent == current.parent else {
			throw NativeEditIssue(.conflict, "The playlist refers to a different plan or service type.")
		}
		var matched: [UUID: UUID] = [:]
		for (remote, entry) in old.entries.sorted(by: { $0.value.node.uuidString < $1.value.node.uuidString }) {
			guard let target = current.entries[remote] else {
				if skipMissing {
					continue
				}
				throw NativeSemanticError.missingReference(path: "/playlist/\(playlist)/items", identity: remote.id)
			}
			matched[entry.node] = target.node
			if target.linked != entry.linked {
				if target.linked != nil {
					guard replace else { throw NativeEditIssue(.conflict, "A different local link already exists.", path: "/playlists/\(target.node)") }
					try playlistLink(target.node).setLink(to: nil)
				}
				if let link = entry.linked {
					try playlistLink(target.node).setLink(to: link)
				}
			}
			if target.hidden != entry.hidden {
				guard !target.hidden || replace else { throw NativeEditIssue(.conflict, "The refreshed item is hidden. Use replaceExisting to restore visibility.", path: "/playlists/\(target.node)") }
				try attributes(node(target.node)).insert(key: "is_hidden", v: entry.hidden)
			}
		}
		return matched
	}
}
