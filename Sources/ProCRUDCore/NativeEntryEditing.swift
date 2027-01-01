import Foundation
import Loro

public enum NativeEntryEdit: Codable, Equatable, Sendable {
	public enum Transfer: Codable, Equatable, Sendable {
		case copy(id: UUID, bindings: [String: UUID])
		case move(references: NativeCatalogEdit.References)
	}

	case transfer(Transfer, source: UUID?, path: String, to: String, after: String?)
	case restore(path: String, checkpoint: Data, after: String?)
	case replace(path: String, value: NativeEditValue)
}

extension NativeObjectEditor {
	func entry(_ path: String, operation: NativeEditCommand) throws -> NativeNode {
		let node = try resolve(path)
		guard NativeEditPolicy.operations(for: node).contains(operation.rawValue) else {
			throw NativeSemanticError.unsupportedNode(path: path, kind: operation.rawValue + " on " + node.type)
		}
		return node
	}

	/// Append by default. The generic insert-entry operation uses first
	/// position, and recovery uses the saved index when no anchor is given.
	func insertEntry(_ value: Value, in target: NativeNode, after: String?, position: Int? = nil) throws {
		guard target.collection, let field = target.field,!field.isNativeTree else { throw NativeSemanticError.invalidValue(path: target.path, expected: "a native list or map") }
		if let key = field.nativeMapKey, let type = field.typeName {
			let slot = try target.slot(in: document)
			let schema = try ProtobufSchema.nativeWorkspace()
			guard after == nil else { throw NativeSemanticError.invalidValue(path: target.path, expected: "no anchor on a keyed map") }
			let name = try NativeValueBuilder.key(value, key: key, path: target.path)
			let map: LoroMap
			if let existing = slot.map {
				map = existing
			} else if target.value == nil, case let .field(parent, key) = slot {
				map = try parent.insertContainer(key: key, child: LoroMap())
			} else {
				throw NativeSemanticError.invalidValue(path: target.path, expected: "native keyed map")
			}
			guard map.get(key: name) == nil else { throw NativeSemanticError.duplicateIdentity(path: target.path, identity: name) }
			if try schema.message(named: type).isNativeAtomic {
				try map.insert(key: name, v: NativeContainerAccess.atomic(value))
			} else {
				try NativeContainerAccess.write(value, to: map.insertContainer(key: name, child: LoroMap()), message: type)
			}
			return
		}
		try insertEntries([value], in: target, after: after, position: position)
	}

	func insertEntries(_ additions: [Value], in target: NativeNode, after: String?, position: Int? = nil) throws {
		guard target.collection, let field = target.field, !field.isNativeTree, field.nativeMapKey == nil else { throw NativeSemanticError.invalidValue(path: target.path, expected: "native list") }
		let slot = try target.slot(in: document)
		let schema = try ProtobufSchema.nativeWorkspace()
		let values = try target.value?.array(at: target.path) ?? []
		let index: Int
		if let after {
			let sibling = try resolve(after)
			guard sibling.parent == target.path, let offset = sibling.index, values.indices.contains(offset) else {
				throw NativeSemanticError.invalidValue(path: after, expected: "sibling occurrence in the destination collection")
			}
			index = offset + 1
		} else {
			index = min(position ?? values.count, values.count)
		}
		if index < values.count, identity.kind == "Workspace", NativeInputKind.allCases.contains(where: { $0.path(identity.scope) == target.path }) {
			throw NativeEditIssue(.invalidReference, "Append an input, then use move-input with a reference policy to change its position.", path: target.path)
		}
		if field.isAtomicList(in: schema) {
			var changed = values
			changed.insert(contentsOf: additions, at: index)
			try NativeFieldEditing.assign(.list(changed), field: field, slot: slot, path: target.path, schema: schema)
			return
		}
		let list: LoroMovableList
		if let existing = slot.stored?.asLoroMovableList() {
			list = existing
		} else if target.value == nil, case let .field(parent, key) = slot {
			list = try parent.insertContainer(key: key, child: LoroMovableList())
		} else {
			throw NativeSemanticError.invalidValue(path: target.path, expected: "native movable list")
		}
		try NativeFieldEditing.insert(contentsOf: additions, in: list, at: UInt32(index), field: field, path: target.path, schema: schema)
	}

	func replaceEntry(_ path: String, input: NativeEditValue) throws {
		let node = try entry(path, operation: .replaceEntry)
		guard let old = node.value, let field = node.field else { throw NativeWriteError.invalidBatch }
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		let desired = try builder.value(input, field: field, path: path, repeatedItem: true)
		guard old != desired else { return }
		guard old.nativeID == desired.nativeID else { throw NativeSemanticError.invalidValue(path: path, expected: "the original entry identity") }
		if let key = field.nativeMapKey, try NativeValueBuilder.key(desired, key: key, path: path) != node.mapKey {
			throw NativeSemanticError.invalidValue(path: path, expected: "the original map key")
		}
		try checkReplacement(node)
		let slot = try node.slot(in: document)
		if let type = node.message, let map = slot.map {
			try NativeSubgraph().replace(desired, in: map, type: type)
		} else if node.mapKey != nil, case let .field(map, key) = slot {
			try map.insert(key: key, v: NativeContainerAccess.atomic(desired))
		} else {
			try NativeFieldEditing.assign(desired, field: field, slot: slot, path: path, schema: builder.schema)
		}
	}
}

extension NativeWorkspaceDraft {
	mutating func entry(_ edit: NativeEntryEdit, key: NativeStreamKey, duplicate: Bool = false) throws {
		let destination = try stream(key)
		switch edit {
		case let .replace(path, input):
			try mutate(key) { doc in
				try NativeObjectEditor(document: doc, identity: destination.identity).replaceEntry(path, input: input)
			}
		case let .restore(path, checkpoint, after):
			let history = try destination.verifiedDocument()
			let version = try Frontiers.decode(bytes: checkpoint)
			guard history.frontiersToVv(frontiers: version) != nil else { throw NativeEditIssue(.unavailableDependency, "This checkpoint is absent from the selected stream's history.") }
			try history.checkout(frontiers: version)
			let editor = NativeObjectEditor(document: history, identity: destination.identity)
			let node = try editor.entry(path, operation: .removeEntry)
			guard let value = node.value, let parent = node.parent else { throw NativeWriteError.invalidBatch }
			try editor.checkReplacement(node)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: destination.identity)
				let target = try editor.entry(parent, operation: .restoreEntry)
				guard target.field?.typeName == node.field?.typeName, target.field?.type == node.field?.type else { throw NativeSemanticError.invalidValue(path: parent, expected: "unchanged collection type") }
				try editor.insertEntry(value, in: target, after: after, position: node.index)
			}
			if let id = node.id {
				assigned["id"] = id
			}
			if let type = node.message {
				var copy = try NativeIdentityCopy(namespace: destination.identity.documentID)
				try copy.collect(value, type: type)
				mediaOccurrences.formUnion(copy.occurrences)
			}
		case let .transfer(method, source, path, to, after):
			let sourceKey = NativeStreamKey(documentID: source ?? key.documentID, scope: key.scope)
			let origin = try stream(sourceKey)
			let editor = try NativeObjectEditor(document: origin.verifiedDocument(), identity: origin.identity)
			let node = try editor.entry(path, operation: duplicate ? .duplicateEntry : .copyEntry)
			guard var value = node.value, let field = node.field else { throw NativeWriteError.invalidBatch }
			try editor.checkReplacement(node)
			switch method {
			case let .copy(id, bindings):
				if let type = node.message {
					var copy = try NativeIdentityCopy(namespace: id)
					try copy.collect(value, type: type)
					if let previous = node.id {
						try copy.assign(previous, to: id); assigned["id"] = id
					}
					try copy.bind(bindings)
					value = try copy.remap(value, type: type)
					remapped = copy.identities
					mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
				} else if !bindings.isEmpty {
					throw NativeEditIssue(.manifest, "Only typed messages can have UUID dependencies.")
				}
			case .move:
				if sourceKey == key {
					guard !to.hasPrefix(path + "/") && to != path else { throw NativeEditIssue(.invalidTarget, "An entry cannot move inside itself.", path: to) }
					if node.parent == to {
						try mutate(key) { doc in try NativeFieldEditing.apply(.move(path: path, after: after), document: doc, identity: origin.identity, moveToEnd: after == nil) }
						return
					}
				}
				try mutate(sourceKey) { doc in
					try NativeFieldEditing.apply(.remove(path: path), document: doc, identity: origin.identity)
				}
				if let id = node.id {
					assigned["id"] = id
				}
			}
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: destination.identity)
				let target = try editor.entry(to, operation: .insertEntry)
				guard field.type == target.field?.type, field.typeName == target.field?.typeName, target.collection, target.field?.nativeMapKey == nil else {
					throw NativeSemanticError.invalidValue(path: to, expected: "matching native list of " + node.type)
				}
				try editor.insertEntry(value, in: target, after: after, position: duplicate ? 0 : nil)
			}
			if case .move(.remap) = method, let id = node.id {
				try refreshParent(of: id, node: node, owner: destination.identity.kind)
			}
		}
	}
}

extension NativeWorkspaceDraft {
	private mutating func refreshParent(of id: UUID, node: NativeNode, owner: String) throws {
		let kind: NativeActionKind
		switch (owner, node.message) {
		case ("Macros", "rv.data.MacrosDocument.Macro"): kind = .macro
		case ("Props", "rv.data.Cue"): kind = .prop
		default: return
		}
		guard let target = kind.target else { throw NativeWriteError.invalidBatch }
		let author = try NativeActionAuthor(snapshot: current)
		let saved = try author.definition(id, type: target.type, in: owner)
		let newRef = try author.builder.message(author.identification(saved), type: "rv.data.CollectionElementType", path: saved.path)
		let collection = try newRef.object(at: saved.path).required("parent_collection", at: saved.path)
		let index = try NativeWorkspaceReferences(snapshot: current)
		guard index.uninspected.isEmpty else { throw NativeEditIssue(.invalidReference, "Incomplete reference index while moving the collection member.", path: saved.path) }
		let parentID = try collection.object(at: saved.path).required("parameter_uuid", at: saved.path).uuid(at: saved.path)
		let links = index.links.filter { $0.relation == "collection" && $0.targetID == id && $0.targetType == target.type && $0.parentID != nil && $0.parentID != parentID }
		for link in links {
			let key = link.source.stream
			let identity = try stream(key).identity
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let parent = try editor.resolve(link.source.path + "/parent_collection", as: "rv.data.CollectionElementType")
				guard let map = try parent.slot(in: doc).map else { throw NativeSemanticError.invalidValue(path: parent.path, expected: "collection reference") }
				try NativeSubgraph().update(collection.object(at: parent.path), in: map, type: "rv.data.CollectionElementType")
			}
		}
	}
}
