import Foundation
import Loro

/// Shared native storage operations for authoring commands. Resolve every
/// selector against the current draft, including objects added earlier.
struct NativeObjectEditor {
	typealias Value = NativeWorkspaceValue
	let document: LoroDoc
	let identity: NativeWorkspaceStream.Identity

	func resolve(_ path: String, as types: String...) throws -> NativeNode {
		let node = try NativeDocumentTraversal.resolve(path, in: document, identity: identity)
		guard types.isEmpty || node.message.map(types.contains) == true else {
			throw NativeSemanticError.invalidValue(path: path, expected: types.joined(separator: " or "))
		}
		guard node.readOnly == nil else { throw NativeSemanticError.unsupportedNode(path: path, kind: node.readOnly ?? node.type) }
		return node
	}

	func checkReplacement(_ node: NativeNode) throws {
		guard node.value != nil, node.value != .null else { return }
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { _ in }
		let issues = traversal.unknown.filter { $0.path == node.path || $0.path.hasPrefix(node.path + "/") }
		guard issues.isEmpty else { throw NativeProjectionError(issues: issues) }
	}

	func assign(_ value: Value, to node: NativeNode) throws {
		guard let field = node.field, !node.collection else { throw NativeSemanticError.invalidValue(path: node.path, expected: "one native field") }
		guard value != node.value else { return }
		if field.isMessage {
			try checkReplacement(node)
		}
		try NativeFieldEditing.assign(value, field: field, slot: node.slot(in: document), path: node.path, schema: .nativeWorkspace())
	}

	func insert(_ value: Value, in node: NativeNode, after: String?) throws {
		guard node.field?.nativeMapKey == nil else { throw NativeSemanticError.invalidValue(path: node.path, expected: "ordered collection") }
		try insertEntry(value, in: node, after: after)
	}
}

extension NativeObjectEditor {
	/// Rows such as Look layers and stage assignments are identified by
	/// their consumer, even though they have no UUID of their own.
	func row(_ path: String, matching: ([String: Value]) throws -> Bool) throws -> NativeNode? {
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		var result: NativeNode?
		try traversal.visit(Value(document.getDeepValue())) { node in
			guard node.parent == path, node.index != nil, case let .map(fields) = node.value, try matching(fields) else { return }
			guard result == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: "matching native entry") }
			result = node
		}
		return result
	}

	func update(_ changes: [String: Value], at node: NativeNode) throws {
		guard let type = node.message, let map = try node.slot(in: document).map else { throw NativeSemanticError.invalidValue(path: node.path, expected: "typed native map") }
		try NativeSubgraph().update(changes, in: map, type: type)
	}

	func updateRow(_ path: String, matching: ([String: Value]) throws -> Bool, changes: [String: Value]?, allowLiveLookMembership: Bool = false) throws {
		let target = try NativeDocumentTraversal.resolve(path, in: document, identity: identity)
		guard target.readOnly == nil || allowLiveLookMembership && path == "/root/live_audience_look/screen_looks" else {
			throw NativeSemanticError.unsupportedNode(path: path, kind: target.readOnly ?? target.type)
		}
		if let node = try row(path, matching: matching) {
			if let changes {
				try update(changes, at: node)
			} else {
				try checkReplacement(node)
				guard case let .item(list, index) = try node.slot(in: document) else { throw NativeSemanticError.invalidValue(path: path, expected: "movable list row") }
				try list.delete(pos: index, len: 1)
			}
		} else if let changes {
			try insert(.map(changes), in: target, after: nil)
		}
	}
}
