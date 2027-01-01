import Foundation
import Loro

/// Inputs are definitions with stable identities. Their consumers use array
/// offsets, including inside nested actions, media and visibility conditions.
public enum NativeInputKind: String, Codable, Sendable, CaseIterable {
	case audio, video
	var local: String {
		rawValue + "_inputs"
	}

	var shared: String {
		"cloud_" + local
	}

	var definition: String {
		self == .audio ? "CloudAudioInput" : "CloudVideoInput"
	}

	func path(_ scope: NativeWorkspaceStream.Scope) -> String {
		"/root/" + (scope == .shared ? shared : local)
	}

	static func reference(_ node: NativeNode) -> Self? {
		switch (node.owner, node.field?.protoName) {
		case ("rv.data.Action.AudioInputType", "index"): .audio
		case ("rv.data.Media.LiveVideoProperties", "live_video_index"),
		     ("rv.data.Slide.Element.DataLink.VisibilityLink.Condition.VideoInputVisibility", "video_input_index"),
		     ("rv.data.AudioInput.BehaviorMode.AutoOn", "linked_video_inputs"): .video
		default: nil
		}
	}
}

struct NativeInputOrder {
	typealias Value = NativeWorkspaceValue
	let kind: NativeInputKind
	let ids: [UUID]

	init(kind: NativeInputKind, stream: NativeWorkspaceStream) throws {
		self.kind = kind
		let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		let rows = try root.optional(kind.shared)?.array(at: kind.path(.shared)) ?? []
		ids = try rows.map {
			guard let id = $0.nativeID else { throw NativeSemanticError.invalidValue(path: kind.path(.shared), expected: "identified input") }
			return id
		}
		guard Set(ids).count == ids.count else { throw NativeSemanticError.invalidValue(path: kind.path(.shared), expected: "unique input identities") }
	}

	func index(_ id: UUID) throws -> Int {
		guard let offset = ids.firstIndex(of: id) else { throw NativeSemanticError.missingReference(path: kind.path(.shared), identity: id.uuidString) }
		return offset
	}

	func remap(document: LoroDoc, identity: NativeWorkspaceStream.Identity, to desired: [UUID], replacement: UUID?, policy: NativeCatalogEdit.References, bindings: [UUID: UUID] = [:]) throws {
		let offsets = Dictionary(uniqueKeysWithValues: desired.enumerated().map { ($0.element, $0.offset) })
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		let editor = NativeObjectEditor(document: document, identity: identity)
		var changes: [(NativeNode, Value)] = []
		try traversal.visit(Value(document.getDeepValue())) { node in
			guard NativeInputKind.reference(node) == kind, let value = node.value, value != .null, node.index == nil else { return }
			func remap(_ value: Value) throws -> Value {
				let offset = try value.int(at: node.path)
				guard ids.indices.contains(offset) else {
					throw NativeEditIssue(.invalidReference, "Resolve the missing \(kind.rawValue) input at index \(offset) before changing its order.", path: node.path)
				}
				let previous = bindings[ids[offset]] ?? ids[offset]
				guard let new = offsets[previous] ?? replacement.flatMap({ offsets[$0] }) else {
					throw NativeEditIssue(.invalidReference, "Input \(previous) is still in use. Specify a replacement or update the consumer first.", path: node.path)
				}
				guard offset == new && offsets[previous] != nil || policy == .remap else {
					throw NativeEditIssue(.invalidReference, "Changing the position of \(previous) requires references remap.", path: node.path)
				}
				return .integer(Int64(new))
			}
			let updated: Value
			if node.collection {
				var seen = Set<Int64>()
				let offsets = try value.array(at: node.path).map(remap)
				updated = .list(offsets.filter {
					if case let .integer(index) = $0 {
						return seen.insert(index).inserted
					}; return false
				})
			} else {
				updated = try remap(value)
			}
			if updated != value {
				guard node.readOnly == nil else { throw NativeSemanticError.unsupportedNode(path: node.path, kind: node.readOnly ?? node.type) }
				changes.append((node, updated))
			}
		}
		if let gap = traversal.unknown.first {
			throw NativeSemanticError.unsupportedNode(path: gap.path, kind: "unknown input dependencies in " + identity.kind)
		}
		for (node, value) in changes {
			if node.collection, let field = node.field {
				try NativeFieldEditing.assign(value, field: field, slot: node.slot(in: document), path: node.path, schema: traversal.schema)
			} else {
				try editor.assign(value, to: node)
			}
		}
	}
}

extension NativeWorkspaceDraft {
	mutating func reorderInputs(_ order: NativeInputOrder, workspace: UUID, desired: [UUID], replacement: UUID?, policy: NativeCatalogEdit.References) throws {
		guard order.ids != desired else { return }
		if let replacement {
			guard desired.contains(replacement), policy == .remap else { throw NativeSemanticError.invalidValue(path: "/replacement", expected: "another existing input with references remap") }
		}
		// Rewrite the saved positions while the original order is still
		// available. Do not manufacture changes in unrelated streams.
		for source in current.streams {
			let doc = try source.verifiedDocument()
			try order.remap(document: doc, identity: source.identity, to: desired, replacement: replacement, policy: policy)
			if source.identity.documentID == workspace {
				let editor = NativeObjectEditor(document: doc, identity: source.identity)
				try editor.orderInputs(order, desired: desired)
			}
			if let patch = try NativeLocalPatch.finish(doc, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
				put(source.identity.key, patch.stream(replacing: source))
			}
		}
	}
}

extension NativeObjectEditor {
	func orderInputs(_ order: NativeInputOrder, desired: [UUID]) throws {
		let path = order.kind.path(identity.scope)
		let node = try resolve(path)
		guard let data = node.value else { return }
		let values = try data.array(at: path)
		var ids = values.compactMap(\.nativeID)
		guard ids.count == values.count, Set(ids).count == ids.count, Set(ids).isSubset(of: order.ids), let list = try node.slot(in: document).stored?.asLoroMovableList() else { throw NativeSemanticError.invalidValue(path: path, expected: "a list of uniquely identified inputs") }
		for index in ids.indices.reversed() where !desired.contains(ids[index]) {
			let row = try resolve(path + "/@" + ids[index].uuidString)
			try checkReplacement(row)
			try list.delete(pos: UInt32(index), len: 1)
			ids.remove(at: index)
		}
		for (index, id) in desired.filter({ ids.contains($0) }).enumerated() where ids[index] != id {
			guard let offset = ids.firstIndex(of: id) else { throw NativeSemanticError.missingReference(path: path, identity: id.uuidString) }
			try list.mov(from: UInt32(offset), to: UInt32(index))
			ids.insert(ids.remove(at: offset), at: index)
		}
	}
}
