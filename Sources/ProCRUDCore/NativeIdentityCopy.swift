import CryptoKit
import Foundation

/// Build new native identities deterministically from an explicit destination
/// ID. A preview, publication and retry use the same child IDs. Only typed UUID
/// fields are remapped, so literal text resembling a UUID stays untouched.
struct NativeIdentityCopy {
	let schema: ProtobufSchema
	let namespace: UUID
	let importingProviderSnapshot: Bool
	private(set) var identities: [UUID: UUID] = [:]
	private(set) var occurrences = Set<UUID>()
	private var playlistItemIDs = Set<UUID>()

	init(namespace: UUID, importingProviderSnapshot: Bool = false) throws {
		self.importingProviderSnapshot = importingProviderSnapshot
		self.namespace = namespace
		schema = try .nativeWorkspace()
	}

	static func derived(_ namespace: UUID, _ label: String) -> UUID {
		let bytes = SHA256.hash(data: Data((namespace.uuidString + "/" + label).utf8))
		var value = Array(bytes.prefix(16))
		value[6] = (value[6] & 0x0F) | 0x80
		value[8] = (value[8] & 0x3F) | 0x80
		return UUID(uuid: (value[0], value[1], value[2], value[3], value[4], value[5], value[6], value[7],
		                   value[8], value[9], value[10], value[11], value[12], value[13], value[14], value[15]))
	}

	mutating func keep(_ ids: Set<UUID>) {
		for id in ids where identities[id] != nil {
			identities[id] = id
		}
	}

	mutating func bind(_ references: [String: UUID]) throws {
		for (key, target) in references {
			guard let source = UUID(uuidString: key), identities[source] == nil || identities[source] == target else {
				throw NativeSemanticError.invalidValue(path: "/bindings/" + key, expected: "external dependency UUID")
			}
			identities[source] = target
		}
	}

	mutating func assign(_ source: UUID, to destination: UUID) throws {
		guard identities[source] != nil, identities[destination] == nil, !identities.values.contains(destination) || identities[source] == destination else {
			throw NativeSemanticError.duplicateIdentity(path: "/copy", identity: destination.uuidString)
		}
		identities[source] = destination
	}

	mutating func collect(_ value: NativeWorkspaceValue, type: String) throws {
		_ = try transform(value, type: type, collecting: type)
	}

	mutating func remap(_ value: NativeWorkspaceValue, type: String) throws -> NativeWorkspaceValue {
		try transform(value, type: type, collecting: nil)
	}

	private mutating func transform(_ value: NativeWorkspaceValue, type: String, collecting root: String?) throws -> NativeWorkspaceValue {
		let collecting = root != nil
		if value == .null {
			return value
		}
		if type == "rv.data.UUID" {
			guard !collecting, let id = try? value.uuid(at: "/uuid"), let replacement = identities[id] else { return value }
			return .string(replacement.uuidString)
		}
		let descriptor = try schema.message(named: type)
		var object = try value.object(at: type)
		let fields = descriptor.fieldsByName
		if !collecting, type == "rv.data.Message", case let .string(body) = object["message_text"] {
			object["message_text"] = .string(NativeMessageBody.remap(body, using: identities))
		}
		if type == "rv.data.ProviderInfo" || type.hasPrefix("rv.data.PlanningCenter") {
			if importingProviderSnapshot {
				return value
			}
			throw NativeSemanticError.unsupportedNode(path: "/copy/\(type)", kind: "provider-owned identity")
		}
		for (key, child) in object {
			if key == "value_array_migration_version" || child == .null {
				continue
			}
			if let index = descriptor.oneofNames.firstIndex(of: key) {
				var wrapper = try child.object(at: key)
				if case let .string(tag) = wrapper["__tag"], let field = fields[tag], field.oneof == index,
				   let selected = wrapper[tag], Set(wrapper.keys) == ["__tag", tag]
				{
					if let nested = field.typeName, field.isMessage {
						wrapper[tag] = try transform(selected, type: nested, collecting: root)
						object[key] = .map(wrapper)
					}
				} else if wrapper != ["__tag": .null] {
					throw NativeSemanticError.unsupportedNode(path: key, kind: "unknown union in copy")
				}
				continue
			}
			guard let field = fields[key] else { throw NativeSemanticError.unsupportedNode(path: key, kind: "unknown field in copied \(type)") }
			guard field.isMessage, let nested = field.typeName else { continue }
			// A local copy owns a new occurrence. Its asset and provider
			// association still refer to the same source.
			if type == "rv.data.Recording.Stream.Destination.Resi" || (type == "rv.data.Media" && key == "provider") {
				continue
			}
			// A template row or embedded item can be copied from a playlist
			// node with the same UUID. Actions still address the real node.
			if type == "rv.data.Action.PlaylistItemType", key == "item_uuid", !collecting,
			   try playlistItemIDs.contains(child.uuid(at: key))
			{
				continue
			}
			if collecting, nested == "rv.data.UUID", ["id", "uuid"].contains(key),
			   !["rv.data.TemplateIdentification", "rv.data.EdgeBlend.Screen"].contains(type),
			   // Template capture and reflow retain build effects. Preset copies own fresh effects.
			   type != "rv.data.Effect" || root == "rv.data.Effect" || root == "rv.data.Effect.Preset" || root == "rv.data.Transition.Preset"
			{
				let old = try child.uuid(at: key)
				identities[old] = Self.derived(namespace, old.uuidString)
				if type == "rv.data.PlaylistItem" {
					playlistItemIDs.insert(old)
				}
				if type == "rv.data.Media" {
					occurrences.insert(old)
				}
			}
			if field.isNativeTree {
				object[key] = try tree(child, type: nested, collecting: root)
			} else if field.isRepeated, let mapKey = field.nativeMapKey, case let .map(values) = child {
				var result: [String: NativeWorkspaceValue] = [:]
				for (old, entry) in values {
					let transformed = try transform(entry, type: nested, collecting: root)
					let new = try NativeValueBuilder.key(transformed, key: mapKey, path: key)
					guard !collecting || old == new, result.updateValue(transformed, forKey: new) == nil else { throw NativeSemanticError.duplicateIdentity(path: key, identity: old) }
				}
				object[key] = .map(result)
			} else if field.isRepeated {
				object[key] = try .list(child.array(at: key).map { try transform($0, type: nested, collecting: root) })
			} else {
				object[key] = try transform(child, type: nested, collecting: root)
			}
		}
		return .map(object)
	}

	private mutating func tree(_ value: NativeWorkspaceValue, type: String, collecting root: String?) throws -> NativeWorkspaceValue {
		try .list(value.array(at: type).map { item in
			var node = try item.object(at: type)
			node["meta"] = try transform(node.required("meta", at: type), type: type, collecting: root)
			node["children"] = try tree(node.required("children", at: type), type: type, collecting: root)
			return .map(node)
		})
	}
}
