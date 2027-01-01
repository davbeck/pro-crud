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
