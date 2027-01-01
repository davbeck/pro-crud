import Foundation

/// Decode new interchange content using the installed build's descriptors.
/// This is deliberately one-way. An existing native document is never
/// serialized to protobuf and re-imported to perform an edit.
struct NativeWireDecoder {
	typealias Field = ProtobufSchema.FieldDescriptor
	typealias Value = NativeWorkspaceValue
	typealias Wire = ProtobufJSONPatcher.WireField
	let schema: ProtobufSchema
	let theme: Bool

	init(theme: Bool = false) throws {
		schema = try .nativeWorkspace()
		self.theme = theme
	}

	func decode(_ bytes: Data, message: String, path: String = "/root", depth: Int = 0) throws -> Value {
		guard depth < 128 else { throw NativeSemanticError.unsupportedNode(path: path, kind: "excessive protobuf recursion") }
		let wire = try Wire.parse(bytes)
		if message == "rv.data.UUID" {
			guard wire.count == 1, let first = wire.first, first.number == 1, let bytes = first.payload,
			      let raw = String(data: bytes, encoding: .utf8), let uuid = UUID(uuidString: raw)
			else {
				throw NativeSemanticError.invalidValue(path: path, expected: "one UUID string")
			}
			return .string(uuid.uuidString)
		}
		let type = try schema.message(named: message)
		let fields = Dictionary(grouping: wire, by: \.number)
		let unknown = Set(fields.keys).subtracting(type.fields.map(\.number))
		if let number = unknown.min() {
			throw NativeSemanticError.unsupportedNode(path: path, kind: "unknown field \(number) of \(message)")
		}
		var output: [String: Value] = [:]
		for field in type.fields {
			let name = field.protoName, path = "\(path)/\(name)"
			let occurrences = fields[field.number] ?? []
			if field.isExcludedFromNativeStorage {
				guard !occurrences.isEmpty else { continue }
				let action = try migration(owner: message, name: name, path: path)
				if !action {
					continue
				}
			}
			if field.isNativeTree {
				guard occurrences.isEmpty else { throw NativeSemanticError.unsupportedNode(path: path, kind: "wire tree without parent identities") }
				continue
			}
			if field.isRepeated {
				let children = try occurrences.flatMap { item in
					try values(item, field: field, path: path, depth: depth)
				}
				if let key = field.nativeMapKey {
					var entries: [String: Value] = [:]
					for item in children {
						let id = try NativeValueBuilder.key(item, key: key, path: path)
						guard entries.updateValue(item, forKey: id) == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: id) }
					}
					output[name] = .map(entries)
				} else {
					output[name] = .list(children)
				}
				continue
			}
			guard occurrences.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: path, identity: "singular field") }
			if let occurrence = occurrences.first {
				let child = try value(occurrence, field: field, path: path, depth: depth)
				if let index = field.oneof {
					let wrapper = type.oneofNames[index]
					guard output[wrapper] == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: wrapper) }
					output[wrapper] = NativeContentFactory.union(name, child)
				} else {
					output[name] = child
				}
			} else if field.oneof == nil {
				output[name] = defaultValue(field)
			}
		}
		for group in type.oneofNames where output[group] == nil {
			output[group] = type.isNativeAtomic ? .null : .map(["__tag": .null])
		}
		try adapt(&output, message: message, path: path)
		return .map(output)
	}

	private func defaultValue(_ field: Field) -> Value? {
		if field.isNativeOptional {
			if !field.isMessage || field.typeName == "rv.data.UUID" || field.typeName.flatMap({ schema.messages[$0] })?.isNativeAtomic == true {
				return .null
			}
			return nil
		}
		switch field.type {
		case .message, .group: return nil
		case .string: return .string("")
		case .bool: return .boolean(false)
		case .bytes: return .binary(Data())
		case .float, .double: return .number(0)
		default: return .integer(0)
		}
	}

	private func values(_ item: Wire, field: Field, path: String, depth: Int) throws -> [Value] {
		guard let packed = item.payload, field.type != .message, field.type != .string, field.type != .bytes else {
			return try [value(item, field: field, path: path, depth: depth)]
		}
		// Numeric repeated fields can be packed or appear once per element.
		let size: Int
		switch field.type {
		case .float, .fixed32, .sfixed32: size = 4
		case .double, .fixed64, .sfixed64: size = 8
		default: size = 0
		}
		var result: [Value] = []
		var offset = 0
		while offset < packed.count {
			let start = offset
			if size != 0 {
				guard size <= packed.count - offset else { throw NativeSemanticError.invalidValue(path: path, expected: "complete packed numbers") }
				offset += size
			} else {
				_ = try Wire.readVarint(packed, offset: &offset)
			}
			// A temporary field-one key lets packed values use exactly the same
			// width and sign validation as a standalone encoded value.
			let key: UInt8 = size == 0 ? 8 : (size == 4 ? 13 : 9)
			let wire = Wire(number: 1, payload: nil, raw: Data([key]) + packed[start ..< offset])
			try result.append(value(wire, field: field, path: path, depth: depth))
		}
		return result
	}

	private func value(_ item: Wire, field: Field, path: String, depth: Int) throws -> Value {
		let error = NativeSemanticError.invalidValue(path: path, expected: field.typeName ?? String(describing: field.type))
		func bits(_ count: Int) throws -> UInt64 {
			guard let first = item.raw.first, first & 7 == (count == 8 ? 1 : 5) else { throw error }
			return item.raw.suffix(count).reversed().reduce(0) { $0 << 8 | UInt64($1) }
		}
		switch field.type {
		case .message:
			guard let type = field.typeName, let data = item.payload else { throw error }
			return try decode(data, message: type, path: path, depth: depth + 1)
		case .string:
			guard let data = item.payload, let text = String(data: data, encoding: .utf8) else { throw error }
			return .string(text)
		case .bytes:
			guard let data = item.payload else { throw error }
			return .binary(data)
		case .double, .float:
			let number = try field.type == .double ? Double(bitPattern: bits(8)) : Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits(4))))
			guard number.isFinite else { throw error }
			return .number(number)
		case .sfixed32: return try .integer(Int64(Int32(bitPattern: UInt32(truncatingIfNeeded: bits(4)))))
		case .sfixed64: return try .integer(Int64(bitPattern: bits(8)))
		case .fixed32: return try .integer(Int64(bits(4)))
		case .fixed64:
			guard let number = try Int64(exactly: bits(8)) else { throw error }
			return .integer(number)
		default:
			guard let raw = item.varint else { throw error }
			switch field.type {
			case .bool:
				guard raw <= 1 else { throw error }
				return .boolean(raw == 1)
			case .int32, .int64, .enum:
				let number = Int64(bitPattern: raw)
				guard field.type == .int64 || Int32(exactly: number) != nil else { throw error }
				if field.type == .enum, let type = field.typeName, schema.enums[type]?.values.contains(Int32(truncatingIfNeeded: number)) != true {
					throw error
				}
				return .integer(number)
			case .uint32, .uint64:
				guard let number = Int64(exactly: raw), field.type == .uint64 || UInt32(exactly: raw) != nil else { throw error }
				return .integer(number)
			case .sint32, .sint64:
				let number = Int64(raw >> 1) ^ -Int64(raw & 1)
				guard field.type == .sint64 || Int32(exactly: number) != nil else { throw error }
				return .integer(number)
			default: throw error
			}
		}
	}
}

private extension NativeWireDecoder {
	/// Only explicitly mapped legacy orders and file-only export metadata
	/// may cross the boundary. Unknown fields are never silently discarded.
	func migration(owner: String, name: String, path: String) throws -> Bool {
		switch (owner, name) {
		case ("rv.data.PlaylistDocument", "root_node"), ("rv.data.PlaylistDocument", "live_video_playlist"),
		     ("rv.data.Media", "url"),
		     ("rv.data.Presentation", "cue_groups"),
		     ("rv.data.Presentation.CueGroup", "cue_identifiers"),
		     ("rv.data.Presentation.CueGroup", "cue_identifiers_v2"),
		     ("rv.data.Presentation.Arrangement", "group_identifiers"),
		     ("rv.data.Presentation.Timeline", "cues"),
		     ("rv.data.Slide", "element_build_order"): true
		case ("rv.data.PlaylistDocument", "application_info"), ("rv.data.Playlist", "expanded"), ("rv.data.Playlist", "type"),
		     ("rv.data.PlanningCenterPlan", "last_update_check_date"), ("rv.data.PlanningCenterPlan", "created_date"),
		     ("rv.data.Presentation", "application_info"),
		     ("rv.data.Template.Document", "application_info"),
		     ("rv.data.Presentation", "last_date_used"),
		     ("rv.data.Presentation", "last_modified_date"),
		     ("rv.data.Graphics.Text", "is_superscript_standardized"): false
		default: throw NativeSemanticError.unsupportedNode(path: path, kind: "legacy field without a native mapping in \(owner)")
		}
	}

	func adapt(_ fields: inout [String: Value], message: String, path: String) throws {
		func order(_ name: String) throws {
			let target = name + "_v2"
			guard let original = fields.removeValue(forKey: name) else { return }
			if let existing = fields[target], existing != .list([]), existing != original {
				throw NativeSemanticError.conflictingOrder(path: "\(path)/\(name)")
			}
			fields[target] = original
		}
		switch message {
		case "rv.data.Media":
			if let from = fields.removeValue(forKey: "url"), case let .map(legacy) = from, legacy.optional("Storage") != nil || legacy.optional("RelativeFilePath") != nil {
				let selection = try fields.required("TypeProperties", at: path).tagged(at: path)
				var properties = try selection.value.object(at: path)
				guard ["video", "audio", "image"].contains(selection.tag) else { throw NativeSemanticError.unsupportedNode(path: path, kind: "legacy URL on non-file media") }
				var file = try properties.optional("file")?.object(at: path) ?? [:]
				if let existing = file.optional("local_url"), existing != from, existing.localResource?.path != from.localResource?.path || from.localResource == nil {
					throw NativeSemanticError.invalidValue(path: path, expected: "consistent media locators")
				}
				file["local_url"] = file.optional("local_url") ?? from
				properties["file"] = .map(file)
				fields["TypeProperties"] = NativeContentFactory.union(selection.tag, .map(properties))
			}
		case "rv.data.Presentation":
			let groups = try fields.removeValue(forKey: "cue_groups")?.array(at: path) ?? []
			fields["cue_group_placements"] = try placements(groups, path: path)
			fields["value_array_migration_version"] = .string("1")
			_ = try NativePresentationLayout(root: .map(fields))
		case "rv.data.Presentation.Arrangement": try order("group_identifiers")
		case "rv.data.Presentation.Timeline": try order("cues")
		case "rv.data.Presentation.CueGroup": try order("cue_identifiers")
		case "rv.data.Slide": try order("element_build_order")
		case "rv.data.Template.Document": fields["value_array_migration_version"] = .string("1")
		case "rv.data.Slide.Element" where theme:
			if case var .map(scroller)? = fields["text_scroller"], case let .number(fraction)? = scroller["repeat_distance"], fraction != 0 {
				guard scroller["scrolling_direction"] == .integer(0), scroller["should_scroll"] == .boolean(false),
				      case let .map(element)? = fields["element"], case let .map(bounds)? = element["bounds"],
				      case let .map(size)? = bounds["size"], case let .number(width)? = size["width"], width > 0, (width * fraction).isFinite
				else {
					throw NativeSemanticError.unsupportedNode(path: path, kind: "Theme scroller without a qualified distance conversion")
				}
				scroller["repeat_distance"] = .number(fraction * width)
				fields["text_scroller"] = .map(scroller)
			}
		default: break
		}
	}

	func placements(_ groups: [Value], path: String) throws -> Value {
		/// These are temporary topology labels for NativeContainerAccess. Loro
		/// assigns its own node IDs and fractional order on insertion.
		func node(_ name: String, parent: String?, index: Int, metadata: Value, children: [Value]) -> Value {
			.map(["id": .string(name), "parent": parent.map(Value.string) ?? .null, "index": .integer(Int64(index)),
			      "fractional_index": .string(""), "meta": metadata, "children": .list(children)])
		}
		return try .list(groups.enumerated().map { index, value in
			let path = "\(path)/cue_groups/\(index)"
			let group = try value.object(at: path)
			var attributes = try group.required("group", at: path).object(at: path)
			let id = try attributes.required("uuid", at: path).uuid(at: path)
			attributes.removeValue(forKey: "uuid")
			attributes["hot_key"] = attributes.removeValue(forKey: "hotKey") ?? .map(["code": .integer(0)])
			let ids = try group.optional("cue_identifiers_v2")?.array(at: path) ?? []
			let children = try ids.enumerated().map { offset, cue in
				let childID = try cue.uuid(at: path)
				return node(childID.uuidString, parent: id.uuidString, index: offset, metadata: NativeContentFactory.placement(childID), children: [])
			}
			return node(id.uuidString, parent: nil, index: index, metadata: NativeContentFactory.placement(id, group: .map(attributes)), children: children)
		})
	}
}
