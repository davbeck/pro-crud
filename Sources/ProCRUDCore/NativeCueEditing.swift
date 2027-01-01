import Foundation
import Loro

public enum NativeCueEdit: Codable, Sendable, Equatable {
	case addGroup(id: UUID, name: String, after: UUID?)
	case addCue(id: UUID, group: UUID?, after: UUID?)
	case addSlide(cue: UUID, group: UUID?, after: UUID?, action: UUID, slide: UUID, element: UUID, width: Int, height: Int, text: String?)
	case copyCue(source: UUID, id: UUID, group: UUID?, after: UUID?)
	case copyGroup(source: UUID, id: UUID, name: String, after: UUID?, includeInArrangements: Bool)
	case placeCue(id: UUID, group: UUID?, after: UUID?)
	case moveGroup(id: UUID, after: UUID?)
	case removeCue(id: UUID, unlinkTimeline: Bool)
	case removeGroup(id: UUID, deleteCues: Bool, unlinkArrangements: Bool, unlinkTimeline: Bool)
}

/// The cue map owns content. The placement tree owns Master order, including
/// root-level cues. Repeated arrangement members have separate list identities.
struct NativeCueEditing {
	typealias Content = NativeContentFactory
	typealias Value = NativeWorkspaceValue
	typealias Node = NativePlacementNode
	typealias Structural = NativeStructuralEditing

	let root: LoroMap
	let cues: LoroMap
	let tree: LoroTree
	let layout: NativePresentationLayout
	var assigned: [String: UUID] = [:]
	var remapped: [UUID: UUID] = [:]

	init(document: LoroDoc, identity: NativeWorkspaceStream.Identity) throws {
		root = document.getMap(id: "root")
		try Structural.requireNativePlacements(root)
		guard identity.scope == .shared, identity.kind == "Presentation",
		      let cueMap = root.get(key: "cues")?.asLoroMap(),
		      let placements = root.get(key: "cue_group_placements")?.asLoroTree()
		else { throw NativeSemanticError.invalidValue(path: "/root", expected: "shared Presentation with native cue map and placement tree") }
		cues = cueMap
		tree = placements
		tree.enableFractionalIndex(jitter: 0)
		layout = try .init(root: NativeWorkspaceValue(root.getDeepValue()))
		guard layout.id == identity.documentID else { throw NativeWriteError.conflict(identity.documentID) }
	}

	mutating func apply(_ edit: NativeCueEdit) throws {
		switch edit {
		case let .addGroup(id, name, anchor):
			try requireNew(id)
			_ = try place(Content.placement(id, group: Content.group(name)), in: nil, after: anchor)
			assigned["group"] = id
		case let .addCue(id, group, anchor):
			let value = Content.cue(id, actions: [])
			try add(value, id: id, group: group, anchor: anchor)
		case let .addSlide(cue, group, anchor, action, slide, element, width, height, text):
			let ids = [cue, action, slide] + (text == nil ? [] : [element])
			guard Set(ids).count == ids.count else { throw NativeSemanticError.duplicateIdentity(path: "/root/cues", identity: "slide or content ID") }
			let base = try Content.slide(slide, size: CGSize(width: width, height: height), text: text, elementID: element)
			try add(Content.cue(cue, action: action, slide: base), id: cue, group: group, anchor: anchor)
			assigned["action"] = action
			assigned["slide"] = slide
			if text != nil {
				assigned["element"] = element
			}
		case let .copyCue(source, id, group, anchor):
			let value = try cue(source)
			var copy = try NativeIdentityCopy(namespace: id)
			try copy.collect(value, type: "rv.data.Cue")
			try copy.assign(source, to: id)
			try add(copy.remap(value, type: "rv.data.Cue"), id: id, group: group, anchor: anchor)
			remapped = copy.identities
		case let .copyGroup(source, id, name, anchor, include):
			try duplicate(source: source, id: id, name: name, anchor: anchor, include: include)
		case let .placeCue(id, group, after):
			_ = try cue(id)
			if let node = layout.placements.flatMap({ [$0] + $0.children }).first(where: { $0.metadata.nativeID == id }) {
				try move(node, group: group, after: after)
			} else {
				_ = try place(Content.placement(id), in: group, after: after)
			}
		case let .moveGroup(id, after): try move(group(id), group: nil, after: after)
		case let .removeCue(id, unlink):
			try removeCues([id], unlink: unlink)
			if let node = layout.placements.flatMap({ [$0] + $0.children }).first(where: { $0.metadata.nativeID == id }) {
				try tree.delete(target: Structural.treeID(node.nodeID))
			}
		case let .removeGroup(id, delete, unlink, timeline):
			let node = try group(id)
			try changeMembership(of: id, adding: nil, unlink: unlink)
			if delete {
				try removeCues(Set(node.children.compactMap(\.metadata.nativeID)), unlink: timeline)
			} else {
				for (offset, child) in node.children.enumerated() {
					try tree.movTo(target: Structural.treeID(child.nodeID), parent: .root, to: UInt32(node.index + offset))
				}
			}
			try tree.delete(target: Structural.treeID(node.nodeID))
		}
		try NativePresentationLayout(root: NativeWorkspaceValue(root.getDeepValue())).refreshTimelineCaptions(in: root, previous: layout)
	}

	private func requireNew(_ id: UUID) throws {
		guard id != layout.id, layout.cues[id] == nil, !layout.groups.contains(where: { $0.id == id }) else {
			throw NativeSemanticError.duplicateIdentity(path: "/root/cue_group_placements", identity: id.uuidString)
		}
	}

	private func group(_ id: UUID) throws -> Node {
		guard let entry = layout.groups.first(where: { $0.id == id }), let node = layout.placements.first(where: { $0.nodeID == entry.nodeID }) else {
			throw NativeSemanticError.missingReference(path: "/root/cue_group_placements", identity: id.uuidString)
		}
		return node
	}

	private func cue(_ id: UUID) throws -> Value {
		guard let value = layout.cues[id] else { throw NativeSemanticError.missingReference(path: "/root/cues", identity: id.uuidString) }
		return value
	}

	private func position(group id: UUID?, after: UUID?) throws -> (parent: TreeParentId, parentID: String?, index: Int) {
		let owner = try id.map(group)
		let parent = try owner.map { try TreeParentId.node(id: Structural.treeID($0.nodeID)) } ?? .root
		guard let after else { return (parent, owner?.nodeID, 0) }
		guard let anchor = (owner?.children ?? layout.placements).first(where: { $0.metadata.nativeID == after }) else {
			throw NativeSemanticError.missingReference(path: "/after", identity: after.uuidString)
		}
		return (parent, owner?.nodeID, anchor.index + 1)
	}

	private func move(_ node: Node, group: UUID?, after: UUID?) throws {
		let location = try position(group: group, after: after)
		var index = location.index
		if node.parentID == location.parentID {
			if node.index < index {
				index -= 1
			}
			if node.index == index {
				return
			}
		}
		try tree.movTo(target: Structural.treeID(node.nodeID), parent: location.parent, to: UInt32(index))
	}

	private func place(_ metadata: Value, in group: UUID?, after: UUID?) throws -> TreeId {
		let position = try position(group: group, after: after)
		let node = try tree.createAt(parent: position.parent, index: UInt32(position.index))
		try write(metadata, to: node)
		return node
	}

	private func write(_ metadata: Value, to node: TreeId) throws {
		try NativeContainerAccess.write(metadata, to: tree.getMeta(target: node), message: "rv.data.Presentation.CueGroupPlacementNode")
	}

	private func insert(_ value: Value, id: UUID) throws {
		try requireNew(id)
		try NativeContainerAccess.write(value, to: cues.insertContainer(key: id.uuidString, child: LoroMap()), message: "rv.data.Cue")
	}

	mutating func add(_ value: Value, id: UUID, group: UUID?, anchor: UUID?) throws {
		try insert(value, id: id)
		_ = try place(Content.placement(id), in: group, after: anchor)
		assigned["cue"] = id
	}

	private mutating func duplicate(source: UUID, id: UUID, name: String, anchor: UUID?, include: Bool) throws {
		try requireNew(id)
		let original = try group(source)
		let placement = "rv.data.Presentation.CueGroupPlacementNode"
		var copy = try NativeIdentityCopy(namespace: id)
		try copy.collect(original.metadata, type: placement)
		let children = try original.children.map { node -> (UUID, Value) in
			guard let cueID = node.metadata.nativeID else { throw NativeWriteError.invalidBatch }
			let value = try cue(cueID)
			try copy.collect(value, type: "rv.data.Cue")
			return (cueID, value)
		}
		try copy.assign(source, to: id)
		let parent = try place(copy.remap(original.metadata, type: placement), in: nil, after: anchor)
		try NativeContainerAccess.map(tree.getMeta(target: parent), keys: ["Kind", "group"]).insert(key: "name", v: name)
		for (offset, pair) in children.enumerated() {
			guard let newID = copy.identities[pair.0] else { throw NativeWriteError.invalidBatch }
			try insert(copy.remap(pair.1, type: "rv.data.Cue"), id: newID)
			let child = try tree.createAt(parent: .node(id: parent), index: UInt32(offset))
			try write(copy.remap(original.children[offset].metadata, type: placement), to: child)
		}
		if include {
			try changeMembership(of: source, adding: id, unlink: false)
		}
		remapped = copy.identities
		assigned["group"] = id
	}

	private func changeMembership(of id: UUID, adding copy: UUID?, unlink: Bool) throws {
		for (index, arrangement) in layout.arrangements.enumerated() where arrangement.groupIDs.contains(id) {
			guard copy != nil || unlink else { throw NativeEditIssue(.invalidReference, "Group \(id) is used by arrangement \(arrangement.id). Unlink it explicitly.") }
			let ids = arrangement.groupIDs.flatMap { member -> [UUID] in
				guard member == id else { return [member] }
				return copy.map { [id, $0] } ?? []
			}
			try Structural.setGroups(ids, replacing: arrangement.groupIDs, at: index, root: root)
		}
	}

	private func removeCues(_ ids: Set<UUID>, unlink: Bool) throws {
		if let timeline = root.get(key: "timeline")?.asLoroMap()?.get(key: "cues_v2")?.asLoroMovableList() {
			let events = try Value(timeline.getDeepValue()).array(at: "/root/timeline/cues_v2")
			for (position, event) in events.enumerated().reversed() {
				let object = try event.object(at: "/timeline")
				guard let trigger = object.optional("trigger_info"), case let .map(info) = trigger,
				      let target = info["cue_id"], try ids.contains(target.uuid(at: "/cue_id")) else { continue }
				guard unlink else { throw NativeEditIssue(.invalidReference, "Timeline cue \(position) uses a removed cue. Unlink it explicitly.") }
				try timeline.delete(pos: UInt32(position), len: 1)
			}
		}
		for id in ids {
			_ = try cue(id)
			guard let key = cues.keys().first(where: { UUID(uuidString: $0) == id }) else { throw NativeWriteError.conflict(id) }
			try cues.delete(key: key)
		}
	}
}
