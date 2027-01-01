import Foundation
import Loro

extension ProtobufSchema.FieldDescriptor {
	func isAtomicList(in schema: ProtobufSchema) -> Bool {
		guard isRepeated, nativeMapKey == nil, !isNativeTree, !isNativeContainer else { return false }
		return !isMessage || typeName == "rv.data.UUID" || typeName.flatMap { schema.messages[$0] }?.isNativeAtomic == true
	}
}

/// Creates new native subgraphs from the pinned CRDT annotations. Existing
/// document histories and containers are always edited in place.
enum NativeContainerAccess {
	static func map(_ parent: LoroMap, keys: [String]) throws -> LoroMap {
		var result = parent
		for key in keys {
			guard let child = result.get(key: key)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: keys.joined(separator: "/"), expected: "native \(key) map") }
			result = child
		}
		return result
	}

	static func atomic(_ value: NativeWorkspaceValue) throws -> LoroValue {
		switch value {
		case .null: return .null
		case let .boolean(value): return .bool(value: value)
		case let .integer(value): return .i64(value: value)
		case let .number(value): return .double(value: value)
		case let .string(value): return .string(value: value)
		case let .binary(value): return .binary(value: value)
		case let .map(value): return try .map(value: value.mapValues(atomic))
		case let .list(value): return try .list(value: value.map(atomic))
		}
	}

	static func write(_ value: NativeWorkspaceValue, to map: LoroMap, message: String) throws {
		let schema = try ProtobufSchema.nativeWorkspace()
		let descriptor = try schema.message(named: message)
		let fields = try value.object(at: "/new/\(message)")
		var encoder = NativeProtobufEncoder(schema: schema)
		let trees = Set(descriptor.fields.filter(\.isNativeTree).map(\.protoName))
		_ = try encoder.encode(.map(fields.filter { !trees.contains($0.key) }), message: message, path: "/new/\(message)")
		guard encoder.issues.isEmpty else { throw NativeProjectionError(issues: encoder.issues) }
		for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
			if key == "value_array_migration_version" {
				try map.insert(key: key, v: atomic(value))
				continue
			}
			if let index = descriptor.oneofNames.firstIndex(of: key) {
				if value == .null {
					try map.insert(key: key, v: LoroValue.null); continue
				}
				let wrapper = try value.object(at: key)
				let child = try map.insertContainer(key: key, child: LoroMap())
				try child.insert(key: "__tag", v: atomic(wrapper["__tag"] ?? .null))
				if let tag = wrapper.optional("__tag") {
					let name = try tag.text(at: key)
					guard let field = descriptor.fields.first(where: { $0.oneof == index && $0.protoName == name }) else { throw NativeSemanticError.unsupportedNode(path: key, kind: "unknown oneof tag") }
					try insert(wrapper.required(name, at: key), key: name, field: field, in: child, schema: schema)
				}
			} else if let field = descriptor.fieldsByName[key] {
				try insert(value, key: key, field: field, in: map, schema: schema)
			} else {
				throw NativeSemanticError.unsupportedNode(path: key, kind: "unmapped native subgraph field")
			}
		}
	}

	static func insert(_ value: NativeWorkspaceValue, key: String, field: ProtobufSchema.FieldDescriptor, in parent: LoroMap, schema: ProtobufSchema) throws {
		if value == .null {
			try parent.insert(key: key, v: LoroValue.null); return
		}
		if field.isNativeTree {
			guard let type = field.typeName else { throw NativeSemanticError.invalidValue(path: key, expected: "typed placement tree") }
			let tree = try parent.insertContainer(key: key, child: LoroTree())
			tree.enableFractionalIndex(jitter: 0)
			func append(_ nodes: [NativePlacementNode], parent: TreeId?) throws {
				for node in nodes {
					let id = try tree.createAt(parent: parent.map { .node(id: $0) } ?? .root, index: UInt32(node.index))
					try write(node.metadata, to: tree.getMeta(target: id), message: type)
					try append(node.children, parent: id)
				}
			}
			try append(NativePlacementNode.read(value, path: key), parent: nil)
			return
		}
		if field.isRepeated {
			if field.isAtomicList(in: schema) {
				try parent.insert(key: key, v: atomic(value))
			} else if field.nativeMapKey != nil {
				let map = try parent.insertContainer(key: key, child: LoroMap())
				for (id, child) in try value.object(at: key).sorted(by: { $0.key < $1.key }) {
					if let message = field.typeName, field.isMessage, try !schema.message(named: message).isNativeAtomic {
						try write(child, to: map.insertContainer(key: id, child: LoroMap()), message: message)
					} else {
						try map.insert(key: id, v: atomic(child))
					}
				}
			} else {
				let list = try parent.insertContainer(key: key, child: LoroMovableList())
				for child in try value.array(at: key) {
					if let message = field.typeName, field.isMessage, message != "rv.data.UUID", try !schema.message(named: message).isNativeAtomic {
						try write(child, to: list.pushContainer(child: LoroMap()), message: message)
					} else {
						try list.push(v: atomic(child))
					}
				}
			}
		} else if let message = field.typeName, field.isMessage, message != "rv.data.UUID", try !schema.message(named: message).isNativeAtomic {
			try write(value, to: parent.insertContainer(key: key, child: LoroMap()), message: message)
		} else {
			try parent.insert(key: key, v: atomic(value))
		}
	}
}
