import Foundation

/// Validate the JSON contract against native (including atomic and oneof)
/// types before any values are handed to Loro.
struct NativeValueBuilder {
	let schema: ProtobufSchema
	typealias Field = ProtobufSchema.FieldDescriptor
	typealias Value = NativeWorkspaceValue

	func value(_ input: NativeEditValue, field: Field, path: String, repeatedItem: Bool = false) throws -> Value {
		if field.isRepeated && !repeatedItem {
			guard !field.isNativeTree else { throw NativeSemanticError.unsupportedNode(path: path, kind: "placement tree requires a structural operation") }
			if let key = field.nativeMapKey {
				guard case let .object(entries) = input else { throw NativeSemanticError.invalidValue(path: path, expected: "keyed native collection") }
				var map: [String: Value] = [:]
				for (name, entry) in entries {
					let child = try value(entry, field: field, path: path + "/" + name, repeatedItem: true)
					guard try Self.key(child, key: key, path: path) == name else { throw NativeSemanticError.invalidValue(path: path, expected: "matching entry \(key)") }
					map[name] = child
				}
				return .map(map)
			}
			guard case let .array(array) = input else { throw NativeSemanticError.invalidValue(path: path, expected: "array") }
			return try .list(array.enumerated().map { try value($0.element, field: field, path: "\(path)/\($0.offset)", repeatedItem: true) })
		}
		if input == .null, field.isNativeOptional && !repeatedItem {
			return .null
		}
		let error = NativeSemanticError.invalidValue(path: path, expected: field.typeName ?? String(describing: field.type))
		switch field.type {
		case .string:
			guard case let .string(text) = input else { throw error }
			return .string(text)
		case .bytes:
			guard let text = input.string, let data = Data(base64Encoded: text) else { throw error }
			return .binary(data)
		case .bool:
			guard case let .boolean(value) = input else { throw error }
			return .boolean(value)
		case .float, .double:
			let number: Double
			switch input {
			case let .number(value): number = value
			case let .integer(value): number = Double(value)
			default: throw error
			}
			guard number.isFinite, field.type != .float || Float(number).isFinite else { throw error }
			if ["red", "green", "blue", "alpha", "opacity"].contains(field.protoName), !(0 ... 1).contains(number) {
				throw NativeSemanticError.invalidValue(path: path, expected: "number between zero and one")
			}
			if ["duration", "delay_time", "delayTime", "transition_duration", "time_to_remove", "completion_time", "width", "height"].contains(field.protoName), number < 0 {
				throw NativeSemanticError.invalidValue(path: path, expected: "nonnegative value")
			}
			return .number(field.type == .float ? Double(Float(number)) : number)
		case .enum:
			guard let type = field.typeName, let options = schema.enums[type] else { throw error }
			if case let .string(name) = input, let value = options[name] {
				return .integer(Int64(value))
			}
			guard case let .integer(number) = input, let value = Int32(exactly: number), options.values.contains(value) else { throw error }
			return .integer(number)
		case .message:
			guard let type = field.typeName else { throw error }
			if type == "rv.data.UUID" {
				guard let id = input.uuid else { throw error }
				return .string(id.uuidString)
			}
			return try message(input, type: type, path: path)
		case .group: throw error
		default:
			guard case let .integer(integer) = input else { throw error }
			switch field.type {
			case .uint32, .fixed32: guard UInt32(exactly: integer) != nil else { throw error }
			case .uint64, .fixed64: guard integer >= 0 else { throw error }
			case .int32, .sint32, .sfixed32: guard Int32(exactly: integer) != nil else { throw error }
			default: break
			}
			return .integer(integer)
		}
	}

	func color(_ input: NativeEditValue, path: String) throws -> Value {
		guard case var .object(fields) = input, fields["red"] != nil, fields["green"] != nil, fields["blue"] != nil else {
			throw NativeSemanticError.invalidValue(path: path, expected: "red, green, blue and optional alpha in 0...1")
		}
		if fields["alpha"] == nil {
			fields["alpha"] = .integer(1)
		}
		return try message(.object(fields), type: "rv.data.Color", path: path)
	}

	func message(_ input: NativeEditValue, type: String, path: String) throws -> Value {
		guard case let .object(fields) = input else { throw NativeSemanticError.invalidValue(path: path, expected: type) }
		let descriptor = try schema.message(named: type)
		var result: [String: Value] = [:]
		for (name, item) in fields {
			guard let field = descriptor.fieldsByName[name], field.protoName == name, !field.isExcludedFromNativeStorage else {
				throw NativeSemanticError.unsupportedNode(path: "\(path)/\(name)", kind: "unknown or obsolete field in \(type)")
			}
			if let reason = NativeEditPolicy.protectedContent(owner: type, key: name), item != .null {
				throw NativeSemanticError.unsupportedNode(path: "\(path)/\(name)", kind: reason)
			}
			if type == "rv.data.TestPatternDocument.TestPatternData", name == "name_localization_key", item != .string("") {
				throw NativeSemanticError.unsupportedNode(path: "\(path)/\(name)", kind: NativeEditPolicy.builtInPatternName)
			}
			let childPath = "\(path)/\(name)"
			let renderer = name == "effect" && (type == "rv.data.Transition" || type == "rv.data.Transition.TextAnimation")
			let input = try renderer ? NativeEffectCatalog.expandTransition(item, path: childPath) : item
			let child = try value(input, field: field, path: childPath)
			if let group = field.oneof {
				let wrapper = descriptor.oneofNames[group]
				guard result[wrapper] == nil, child != .null else { throw NativeSemanticError.invalidValue(path: path, expected: "one active member of \(wrapper)") }
				result[wrapper] = .map(["__tag": .string(name), name: child])
			} else {
				result[name] = child
			}
		}
		for field in descriptor.fields where !field.isExcludedFromNativeStorage && field.oneof == nil && result[field.protoName] == nil {
			if field.isRepeated {
				result[field.protoName] = field.nativeMapKey == nil ? .list([]) : .map([:])
			} else if field.isNativeOptional {
				if !field.isMessage || field.typeName == "rv.data.UUID" || field.typeName.flatMap({ schema.messages[$0] })?.isNativeAtomic == true {
					result[field.protoName] = .null
				}
			} else if field.typeName == "rv.data.UUID" {
				throw NativeSemanticError.invalidValue(path: "\(path)/\(field.protoName)", expected: "explicit UUID")
			}
		}
		for name in descriptor.oneofNames where result[name] == nil {
			result[name] = .map(["__tag": .null])
		}
		if type == "rv.data.Action" {
			try Self.validateAction(result, at: path)
		}
		if type == "rv.data.Slide.Element", result["element"]?.nativeID == nil {
			throw NativeSemanticError.invalidValue(path: path, expected: "graphics element with an identity")
		}
		if type == "rv.data.Template.Slide", result["base_slide"]?.nativeID == nil {
			throw NativeSemanticError.invalidValue(path: path, expected: "template base_slide with an identity")
		}
		return .map(result)
	}

	static func validateAction(_ fields: [String: Value], at path: String) throws {
		let type = try fields.required("type", at: path).int(at: path)
		let selection = try fields.required("ActionTypeData", at: path).tagged(at: path)
		guard NativeActionKind.allCases.contains(where: { $0.code == type && $0.member == selection.tag }) else {
			throw NativeSemanticError.invalidValue(path: path, expected: "matching action type and \(selection.tag) payload")
		}
		if selection.tag == "slide" {
			let slide = try selection.value.object(at: path).required("Slide", at: path).tagged(at: path)
			guard slide.tag == (type == 11 ? "presentation" : "prop") else { throw NativeSemanticError.invalidValue(path: path, expected: "matching slide action") }
		}
	}

	static func key(_ value: Value, key: String, path: String) throws -> String {
		let fields = try value.object(at: path)
		if key == "TargetIdentifier" {
			return try NativeKeyMappingProjection(value, path: path).key()
		}
		switch try fields.required(key, at: path) {
		case let .string(name): return name
		case let .integer(number): return String(number)
		default: throw NativeSemanticError.invalidValue(path: path, expected: "native map key \(key)")
		}
	}
}
