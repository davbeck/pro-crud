import Foundation

extension NativeActionAuthor {
	/// The client keeps existing prompt order and prepends a value for each
	/// inserted token. An action holds its own independent set of values.
	func messageValues(_ tokens: [Value], stored: [Value], options: [UUID: Input]) throws -> [Value] {
		var previous: [UUID: Value] = [:]
		var order: [UUID] = []
		for item in stored {
			let id = try item.object(at: "/token_values").required("token_id", at: "/token_values").uuid(at: "/token_id")
			guard previous.updateValue(item, forKey: id) == nil else { throw NativeSemanticError.duplicateIdentity(path: "/token_values", identity: id.uuidString) }
			order.append(id)
		}
		var values: [UUID: Value] = [:]
		var added: [UUID] = []
		for (index, token) in tokens.enumerated() {
			let path = "/tokens/\(index)"
			let fields = try token.object(at: path)
			let id = try fields.required("uuid", at: path).uuid(at: path)
			guard values[id] == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: id.uuidString) }
			let kind = try fields.required("TokenType", at: path).tagged(at: path)
			let info = try kind.value.object(at: path)
			let name = try kind.tag == "clock" ? "System Clock" : info.required("name", at: path).text(at: path)
			let old = try previous[id]?.object(at: path).required("TokenValueType", at: path).tagged(at: path)
			guard old == nil || old?.tag == kind.tag else { throw NativeSemanticError.invalidValue(path: path, expected: "a new token UUID when changing the prompt type") }
			if previous[id] == nil {
				added.append(id)
			}
			let input = options[id]
			let base = try input == .null ? nil : old?.value.object(at: path)
			let body: [String: Value]
			switch kind.tag {
			case "text":
				if let input, input != .null, input.string == nil {
					throw NativeSemanticError.invalidValue(path: "/values/\(id)", expected: "text")
				}
				body = ["value": input?.string.map(Value.string) ?? base?["value"] ?? .string("")]
			case "clock", "timer":
				var changes: [String: Input] = [:]
				if let input, input != .null {
					guard case let .object(overrides) = input, Set(overrides.keys).isSubset(of: kind.tag == "clock" ? ["format"] : ["configuration", "format"]) else { throw NativeSemanticError.invalidValue(path: "/values/\(id)", expected: "format or timer configuration") }
					changes = overrides
				}
				if kind.tag == "clock" {
					body = try ["format": format(changes["format"], type: "Clock", current: base?["format"])]
				} else {
					let timer = try info.required("timer_uuid", at: path).uuid(at: path)
					let configuration: Value
					if let value = changes["configuration"], value != .null {
						configuration = try builder.message(value, type: "rv.data.Timer.Configuration", path: "/values/\(id)/configuration")
						_ = try configuration.object(at: path).required("TimerType", at: path).tagged(at: path)
					} else if let existing = base?["configuration"], changes["configuration"] == nil {
						configuration = existing
					} else if let target = try timerConfiguration(timer) {
						configuration = target
					} else {
						throw NativeEditIssue(.unavailableDependency, "Supply a timer configuration for \(id) or set up the local timer first.")
					}
					body = try ["configuration": configuration, "format": format(changes["format"], type: "Timer", current: base?["format"])]
				}
			default: throw NativeSemanticError.unsupportedNode(path: path, kind: kind.tag)
			}
			values[id] = .map(["token_id": NativeContentFactory.id(id), "token_name": .string(name), "TokenValueType": NativeContentFactory.union(kind.tag, .map(body))])
		}
		for id in options.keys where values[id] == nil {
			throw NativeSemanticError.missingReference(path: "/values", identity: id.uuidString)
		}
		return (added.reversed() + order).compactMap { values[$0] }
	}

	private func format(_ input: Input?, type: String, current: Value?) throws -> Value {
		var fields: [String: Value] = type == "Timer" ? [
			"hour": .integer(3), "minute": .integer(3), "second": .integer(2), "millisecond": .integer(0),
			"is_24_hour_time": .boolean(false), "is_wall_clock_time": .boolean(false), "show_milliseconds_under_minute_only": .boolean(false),
		] : ["date_type": .integer(2), "time_format": .integer(2), "military_time_enabled": .boolean(false)]
		if input != .null, let current {
			fields = try current.object(at: "/format")
		}
		if let input, input != .null {
			let changes = try builder.message(input, type: "rv.data." + type + ".Format", path: "/format")
			try fields.merge(changes.object(at: "/format")) { _, new in new }
		}
		return .map(fields)
	}
}

extension NativeActionAuthor {
	func messageContentForAction(_ definition: NativeNode, options: [UUID: Input]) throws -> Value {
		guard let id = definition.id, let tokens = try definition.value?.object(at: definition.path).required("tokens", at: definition.path).array(at: definition.path) else {
			throw NativeSemanticError.invalidValue(path: definition.path, expected: "message definition with a token list")
		}
		var stored: [Value] = []
		if let local = snapshot.streams.first(where: { $0.identity.kind == "Messages" && $0.identity.scope == .client }) {
			let root = try local.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			let matches = try root.optional("messages")?.array(at: "/root/messages").filter { $0.nativeID == id } ?? []
			guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/root/messages", identity: id.uuidString) }
			stored = try matches.first?.object(at: definition.path).optional("token_values")?.array(at: definition.path) ?? []
		}
		let values = try messageValues(tokens, stored: stored, options: options)
		var lookup: [UUID: Value] = [:]
		for value in values {
			let id = try value.object(at: "/content").required("token_id", at: "/content").uuid(at: "/content")
			lookup[id] = value
		}
		return .list(tokens.compactMap { $0.nativeID.flatMap { lookup[$0] }})
	}
}
