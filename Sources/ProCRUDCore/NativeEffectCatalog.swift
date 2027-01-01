import Foundation

/// Media effects and transitions use stable renderer identifiers and ordered variables.
/// The UUID on each use of an effect is independent of its renderer.
public struct NativeEffectCatalog: Encodable, Sendable {
	public struct Variable: Codable, Sendable {
		public let name: String
		public let description: String
		public let kind: String
		public let value: NativeEditValue

		func input(_ override: NativeEditValue?) -> NativeEditValue {
			.object(["name": .string(name), "description": .string(description), kind: .object([["float", "int", "double"].contains(kind) ? "value" : kind: override ?? value])])
		}
	}

	public struct Effect: Codable, Sendable {
		public let name: String
		public let renderID: String
		public let category: String
		public let description: String
		public let variables: [Variable]

		public func input(id: UUID, enabled: Bool, values: [String: NativeEditValue] = [:]) throws -> NativeEditValue {
			let names = Set(variables.map(\.name))
			if let field = values.keys.sorted().first(where: { !names.contains($0) }) {
				throw NativeSemanticError.invalidValue(path: "/effects/\(name)/values/\(field)", expected: "a parameter of \(name)")
			}
			return .object(["uuid": .string(id.uuidString), "render_id": .string(renderID), "name": .string(name), "enabled": .boolean(enabled), "category": .string(category), "behavior_description": .string(description), "variables": .array(variables.map { $0.input(values[$0.name]) })])
		}
	}

	public struct Example: Encodable, Sendable {
		public let name: String
		public let renderID: String
		public let stream: NativeStreamKey
		public let path: String
		public let type: String
	}

	private struct Definitions: Decodable, Sendable {
		let media: [Effect]
		let transitionRenderers: [Effect]
	}

	public let media: [Effect]
	public let transitionRenderers: [Effect]
	public let variableChoices: [String: [String: Int32]]
	public let presets: [NativeWorkspaceReferences.Definition]?
	public let transitions: [Example]?
	public let uninspected: [NativeWorkspaceReferences.Gap]?
	public let usage = "For set-media-effects and create-preset pass effects in order. Each can use effect (menu name), uuid, optional enabled and a values object keyed by parameter name. In transitions, builds and text_animation use an effect object with renderer, uuid, optional enabled and values. The default enabled flag is true for media filters and false for transition renderers, as stored by the presentation picker. variableChoices lists enum names by variable kind. Full native effects also work. With a workspace, use preset definition IDs in apply-preset or capture a transition sample's stream and path in save-preset."

	private static let definitions = Result {
		guard let url = Bundle.module.url(forResource: "effects-22.2", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
		return try JSONDecoder().decode(Definitions.self, from: Data(contentsOf: url))
	}

	public init(snapshot: NativeWorkspaceSnapshot? = nil) throws {
		let catalog = try Self.definitions.get()
		media = catalog.media
		transitionRenderers = catalog.transitionRenderers
		let schema = try ProtobufSchema.nativeWorkspace()
		let variables = try schema.message(named: "rv.data.Effect.EffectVariable")
		var choices = [String: [String: Int32]]()
		for variable in variables.fields {
			guard let payload = variable.typeName, let selector = schema.messages[payload]?.fieldsByName[variable.protoName]?.typeName,
			      let values = schema.enums[selector] else { continue }
			choices[variable.protoName] = values
		}
		variableChoices = choices
		guard let snapshot else { presets = nil; transitions = nil; uninspected = nil; return }
		let refs = try NativeWorkspaceReferences(snapshot: snapshot)
		presets = refs.definitions.filter { $0.type == "Effect.Preset" || $0.type == "Transition.Preset" }
		uninspected = refs.uninspected
		var observed = [Example]()
		var seen = Set<String>()
		for stream in snapshot.streams where stream.identity.scope == .shared && stream.identity.availability == .available && stream.identity.nativeMessage != nil {
			try Task.checkCancellation()
			let document = try stream.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document)
			try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
				guard let type = node.message, type == "rv.data.Transition" || type == "rv.data.Transition.TextAnimation",
				      !node.collection, node.readOnly == nil, case let .map(fields) = node.value, case let .map(effect) = fields["effect"],
				      case let .string(name) = effect["name"], case let .string(id) = effect["render_id"], seen.insert(type + "/" + id).inserted else { return }
				observed.append(.init(name: name, renderID: id, stream: stream.identity.key, path: node.path, type: type))
			}
		}
		transitions = observed.sorted { ($0.name, $0.type, $0.renderID) < ($1.name, $1.type, $1.renderID) }
	}

	static func expand(_ item: NativeEditValue) throws -> NativeEditValue {
		try expand(item, key: "effect", effects: definitions.get().media, path: "/effects")
	}

	static func expandTransition(_ item: NativeEditValue, path: String) throws -> NativeEditValue {
		try expand(item, key: "renderer", effects: definitions.get().transitionRenderers, path: path)
	}

	private static func expand(_ item: NativeEditValue, key: String, effects: [Effect], path: String) throws -> NativeEditValue {
		guard case let .object(fields) = item, fields[key] != nil else { return item }
		guard Set(fields.keys).isSubset(of: [key, "uuid", "enabled", "values"]), let name = fields[key]?.string,
		      let id = fields["uuid"]?.uuid, case let .boolean(enabled) = fields["enabled"] ?? .boolean(key == "effect"),
		      case let .object(values) = fields["values"] ?? .object([:]),
		      let effect = effects.first(where: { $0.name == name })
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "\(key) name from workspace effects, UUID, optional enabled and values")
		}
		return try effect.input(id: id, enabled: enabled, values: values)
	}
}
