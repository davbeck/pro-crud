import Foundation

/// The catalog document, preset and inline renderer effects each own
/// different identities. Consumers name the preset, never the stream.
enum NativePreset: String, Sendable {
	case effect = "Effect"
	case transition = "Transition"

	typealias Value = NativeWorkspaceValue

	init?(kind: String) {
		self.init(rawValue: kind)
	}

	/// The outer Transition in a favorite owns its definition ID. The
	/// animation inside it can use an independent favorite.
	static func canLink(in identity: NativeWorkspaceStream.Identity, path: String) -> Bool {
		NativePreset(kind: identity.kind) == nil || (identity.kind == "Transition" && path == "/root/transition/text_animation")
	}

	init?(consumer type: String?) {
		switch type {
		case "rv.data.Transition", "rv.data.Transition.TextAnimation": self = .transition
		case "rv.data.Media.DrawingProperties": self = .effect
		default: return nil
		}
	}

	init(selection: NativeNode) throws {
		guard let kind = Self(consumer: selection.message) else { throw NativeSemanticError.invalidValue(path: selection.path, expected: "a Transition or Media.DrawingProperties selector") }
		self = kind
		guard !selection.collection else { throw NativeSemanticError.invalidValue(path: selection.path, expected: "one preset consumer") }
	}

	var message: String {
		"rv.data." + rawValue + ".Preset"
	}

	var field: String {
		self == .transition ? "transition" : "effects"
	}

	var reference: String {
		self == .transition ? "favorite_uuid" : "selected_effect_preset_uuid"
	}

	func named(_ value: Value, name: String) throws -> Value {
		var fields = try value.object(at: "/root")
		let id = try fields.required("uuid", at: "/root").uuid(at: "/root/uuid")
		fields["name"] = .string(name)
		let data = try fields.required(field, at: "/root")
		switch self {
		case .transition:
			var transition = try data.object(at: "/root/transition")
			try Self.checkTransition(transition, path: "/root/transition")
			transition[reference] = .string(id.uuidString)
			fields[field] = .map(transition)
		case .effect:
			try Self.checkEffects(data, path: "/root/effects")
		}
		return .map(fields)
	}

	static func checkEffects(_ data: Value, path: String) throws {
		var ids = Set<UUID>()
		for effect in try data.array(at: path) {
			guard let id = effect.nativeID, ids.insert(id).inserted else { throw NativeSemanticError.invalidValue(path: path, expected: "distinct effect UUIDs") }
			try checkEffect(effect, path: path)
		}
	}

	private static func checkEffect(_ effect: Value, path: String) throws {
		let fields = try effect.object(at: path)
		guard effect.nativeID != nil, case let .string(renderID) = fields["render_id"], !renderID.isEmpty else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a native effect with uuid and render_id")
		}
		for variable in try fields.optional("variables")?.array(at: path) ?? [] {
			let payload = try variable.object(at: path)
			_ = try payload.required("Type", at: path).tagged(at: path)
		}
	}

	static func checkTransition(_ fields: [String: Value], path: String) throws {
		try checkEffect(fields.required("effect", at: path), path: path + "/effect")
		if let animation = fields.optional("text_animation") {
			let value = try animation.object(at: path)
			try checkEffect(value.required("effect", at: path), path: path + "/text_animation/effect")
		}
	}

	func payload(from node: NativeNode) throws -> Value {
		guard let value = node.value, value != .null else { throw NativeSemanticError.invalidValue(path: node.path, expected: "a configured effect or transition") }
		switch self {
		case .transition: return value
		case .effect: return try value.object(at: node.path).required(field, at: node.path)
		}
	}

	/// Copy only the inline payload. Preserve renderer identifiers, typed
	/// parameters and order. A favorite's reference remains its definition ID.
	func copy(_ data: Value, namespace: UUID) throws -> (value: Value, ids: [UUID: UUID]) {
		var copier = try NativeIdentityCopy(namespace: namespace)
		let value = Value.map([field: data])
		try copier.collect(value, type: message)
		let result = try copier.remap(value, type: message).object(at: "/root").required(field, at: "/root")
		return (result, copier.identities)
	}
}
