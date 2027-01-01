import Foundation
import Loro

/// Apply a typed delta to native containers. Retain the Loro identities of
/// maps, matching list entries and references. Only authored fields are
/// compared at the top level. Nested replacements must be complete.
struct NativeSubgraph {
	typealias Value = NativeWorkspaceValue
	let schema: ProtobufSchema

	init() throws {
		schema = try .nativeWorkspace()
	}

	func update(_ changes: [String: Value], in map: LoroMap, type: String) throws {
		let original = try Value(map.getDeepValue()).object(at: type)
		try reconcile(original, original.merging(changes) { _, new in new }, in: map, type: type, path: type)
	}

	func replace(_ value: Value, in map: LoroMap, type: String) throws {
		let original = try Value(map.getDeepValue()).object(at: type)
		var fields = try value.object(at: type)
		fields["value_array_migration_version"] = original["value_array_migration_version"]
		try reconcile(original, fields, in: map, type: type, path: type)
	}

	private func check(_ value: Value, type: String, path: String) throws {
		guard value != .null else { return }
		var encoder = NativeProtobufEncoder(schema: schema)
		_ = try encoder.encode(value, message: type, path: path)
		guard encoder.issues.isEmpty else { throw NativeProjectionError(issues: encoder.issues) }
	}

	private func reconcile(_ old: [String: Value], _ new: [String: Value], in map: LoroMap, type: String, path: String) throws {
		let descriptor = try schema.message(named: type)
		for key in Set(old.keys).union(new.keys).sorted() where old[key] != new[key] {
			let location = path + "/" + key
			if descriptor.oneofNames.contains(key) {
				if let before = old[key] {
					try check(.map([key: before]), type: type, path: location)
				}
				if case let .map(first) = old[key], case let .map(second) = new[key], first["__tag"] == second["__tag"],
				   let wrapper = map.get(key: key)?.asLoroMap()
				{
					try reconcile(first, second, in: wrapper, type: type, path: location)
				} else if let value = new[key] {
					try NativeContainerAccess.write(.map([key: value]), to: map, message: type)
				} else {
					try map.delete(key: key)
				}
				continue
			}
			guard let field = descriptor.fieldsByName[key], !field.isExcludedFromNativeStorage, !field.isNativeTree else {
				throw NativeSemanticError.unsupportedNode(path: location, kind: "unclassified or structural field in replacement")
			}
			if let before = old[key], let after = new[key], before != .null, after != .null,
			   let nested = field.typeName, field.isMessage
			{
				if case let .list(original) = before, case let .list(desired) = after, let list = map.get(key: key)?.asLoroMovableList() {
					if nested == "rv.data.UUID" {
						try NativeStructuralEditing.reconcile(desired.map { try $0.uuid(at: location) }, replacing: original.map { try $0.uuid(at: location) }, in: list)
					} else {
						try reconcile(original, desired, in: list, field: field, type: nested, path: location)
					}
					continue
				}
				if !field.isRepeated, case let .map(original) = before, case let .map(desired) = after, let child = map.get(key: key)?.asLoroMap() {
					try reconcile(original, desired, in: child, type: nested, path: location)
					continue
				}
			}
			if let before = old[key], field.isMessage {
				try check(.map([key: before]), type: type, path: location)
			}
			if let value = new[key] {
				try NativeFieldEditing.assign(value, field: field, slot: .field(map, key), path: location, schema: schema)
			} else {
				try map.delete(key: key)
			}
		}
	}

	private func reconcile(_ old: [Value], _ new: [Value], in list: LoroMovableList, field: NativeNode.Field, type: String, path: String) throws {
		var current = old
		var ids = Set<UUID>()
		for (index, replacement) in new.enumerated() {
			let position = UInt32(index)
			let match: Int?
			if let id = replacement.nativeID {
				guard ids.insert(id).inserted else { throw NativeSemanticError.duplicateIdentity(path: path, identity: id.uuidString) }
				match = current.indices.dropFirst(index).first { current[$0].nativeID == id }
			} else {
				match = current.indices.dropFirst(index).first { current[$0] == replacement }
					?? (index < current.count && current[index].nativeID == nil && !new.dropFirst(index + 1).contains(current[index]) ? index : nil)
			}
			if let match {
				if index != match {
					try list.mov(from: UInt32(match), to: position)
					current.insert(current.remove(at: match), at: index)
				}
				guard current[index] != replacement else { continue }
				if try schema.message(named: type).isNativeAtomic {
					try check(current[index], type: type, path: path)
					try list.set(pos: position, v: NativeContainerAccess.atomic(replacement))
				} else {
					guard let map = list.get(index: position)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "typed native list item") }
					try reconcile(current[index].object(at: path), replacement.object(at: path), in: map, type: type, path: "\(path)/\(index)")
				}
				current[index] = replacement
			} else {
				try NativeFieldEditing.insert(replacement, in: list, at: position, field: field, path: path, schema: schema)
				current.insert(replacement, at: index)
			}
		}
		if current.count > new.count {
			for item in current.dropFirst(new.count) {
				try check(item, type: type, path: path)
			}
			try list.delete(pos: UInt32(new.count), len: UInt32(current.count - new.count))
		}
	}
}
