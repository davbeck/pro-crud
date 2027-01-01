import Foundation

/// Media effects use stable renderer identifiers and ordered variables.
/// The UUID on each use of an effect is independent of its renderer.
public struct NativeEffectCatalog: Encodable, Sendable {
	public struct Variable: Codable, Sendable {
		public let name: String
		public let description: String
		public let kind: String
		public let value: NativeEditValue

		func input(_ override: NativeEditValue?) -> NativeEditValue {
			.object(["name": .string(name), "description": .string(description), kind: .object([kind == "color" ? "color" : "value": override ?? value])])
		}
	}

	public struct Effect: Codable, Sendable {
		public let name: String
		public let renderID: String
		public let category: String
		public let description: String
		public let variables: [Variable]

		public func input(id: UUID, enabled: Bool = true, values: [String: NativeEditValue] = [:]) throws -> NativeEditValue {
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

	public let media: [Effect]
	public let presets: [NativeWorkspaceReferences.Definition]?
	public let transitions: [Example]?
	public let uninspected: [NativeWorkspaceReferences.Gap]?
	public let usage = "For set-media-effects and create-preset pass effects in order. Each can use effect (menu name), uuid, optional enabled and a values object keyed by parameter name. Native effect objects are also accepted. With a workspace, use preset definition IDs in apply-preset or capture a transition sample's stream and path in save-preset."

	private static let definitions = Result {
		guard let url = Bundle.module.url(forResource: "effects-22.2", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
		return try JSONDecoder().decode([Effect].self, from: Data(contentsOf: url))
	}

	public init(snapshot: NativeWorkspaceSnapshot? = nil) throws {
		media = try Self.definitions.get()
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
		guard case let .object(fields) = item, fields["effect"] != nil else { return item }
		guard Set(fields.keys).isSubset(of: ["effect", "uuid", "enabled", "values"]), let name = fields["effect"]?.string,
		      let id = fields["uuid"]?.uuid, case let .boolean(enabled) = fields["enabled"] ?? .boolean(true),
		      case let .object(values) = fields["values"] ?? .object([:]),
		      let effect = try definitions.get().first(where: { $0.name == name })
		else {
			throw NativeSemanticError.invalidValue(path: "/effects", expected: "effect name from workspace effects, UUID, optional enabled and values")
		}
		return try effect.input(id: id, enabled: enabled, values: values)
	}
}
