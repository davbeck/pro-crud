import Foundation

/// Some native messages are reused for editors with different controls.
/// Keep this distinction out of the decoder. A populated, unexpected branch
/// in a real workspace must still be readable and show up in coverage.
struct NativeEditorControls {
	struct Exception {
		let owner: NativeEditingCoverage.Owner
		let reason: String
		let section: String
	}

	private let filters: Set<String>
	private let transitions: Set<String>
	private let mediaRenderers: [String: NativeEffectCatalog.Effect]
	private let transitionRenderers: [String: NativeEffectCatalog.Effect]
	private let parameterTypes: [String: String]
	private static let picker = "presentation-and-text-transition-pickers"
	private static let variable = "rv.data.Effect.EffectVariable"

	init(schema: ProtobufSchema) throws {
		let catalog = try NativeEffectCatalog()
		filters = Set(catalog.media.flatMap(\.variables).map(\.kind))
		transitions = Set(catalog.transitionRenderers.flatMap(\.variables).map(\.kind))
		mediaRenderers = Dictionary(uniqueKeysWithValues: catalog.media.map { ($0.renderID, $0) })
		transitionRenderers = Dictionary(uniqueKeysWithValues: catalog.transitionRenderers.map { ($0.renderID, $0) })
		let parameters = try schema.message(named: Self.variable).fields
		parameterTypes = Dictionary(uniqueKeysWithValues: parameters.compactMap { field in
			guard field.oneof != nil, let type = field.typeName else { return nil }
			return (type, field.protoName)
		})
	}

	func exception(kind: String, message: String, field: String) -> Exception? {
		if message == "rv.data.Effect", kind == "Effect", field == "category" {
			return .init(owner: .constant, reason: "The 22.2 media filter catalog uses an empty category.", section: Self.picker)
		}
		if message.hasPrefix(Self.variable) {
			let member = message == Self.variable ? field : parameterTypes[message]
			guard let member, parameterTypes.values.contains(member) else { return nil }
			let filter = kind != "Transition" && filters.contains(member)
			let transition = kind != "Effect" && transitions.contains(member)
			guard !filter, !transition else { return nil }
			return .init(owner: .inactive, reason: "No 22.2 renderer available in \(kind) uses a \(member) parameter. See workspace effects for the ordered parameters of each renderer.", section: Self.picker)
		}
		guard kind.hasPrefix("Playlist") else { return nil }
		let reason: String
		switch (message, field) {
		case ("rv.data.PlaylistDocument", "live_video_playlist_nodes") where kind != "PlaylistMedia":
			reason = "The Video Inputs tree is in the Media bin."
		case ("rv.data.PlaylistNode.Playlist", "smart_directory") where kind == "PlaylistLibrary",
		     ("rv.data.Playlist.FolderDirectory", _) where kind == "PlaylistLibrary":
			reason = "Folder-backed playlists belong to the Media and Audio bins."
		case ("rv.data.PlaylistItem.PlanningCenter", "linked_data") where kind != "PlaylistLibrary":
			reason = "Planning Center plans and their local overrides belong to the Library playlist."
		case ("rv.data.PlaylistItem", "placeholder") where kind != "PlaylistTemplates":
			reason = "A playlist row can be a placeholder. Its linked content must be a Presentation, header or cue."
		default: return nil
		}
		return .init(owner: .inactive, reason: reason, section: "playlist-controls-by-owner")
	}

	/// Report a different renderer or parameter layout even when the schema
	/// can decode it. Keep these observations separate from reference validation.
	func observation(_ node: NativeNode, kind: String) -> String? {
		guard let value = node.value, value != .null else { return nil }
		if node.message == "rv.data.Effect", case let .map(effect) = value {
			let renderers = node.owner.hasPrefix("rv.data.Transition") ? transitionRenderers : mediaRenderers
			guard case let .string(id) = effect["render_id"], let known = renderers[id] else {
				return "Renderer outside the 22.2 catalog."
			}
			func matches(_ stored: NativeWorkspaceValue, _ expected: NativeEffectCatalog.Variable) -> Bool {
				guard case let .map(variable) = stored, case let .map(type) = variable["Type"] else { return false }
				return variable["name"] == .string(expected.name) && type["__tag"] == .string(expected.kind)
			}
			guard case let .list(variables) = effect["variables"], variables.count == known.variables.count,
			      zip(variables, known.variables).allSatisfy(matches)
			else { return "Parameter layout differs from the 22.2 \(known.name) control." }
		}
		if node.readOnly == NativeEditPolicy.catalogURL, node.owner == "rv.data.URL" {
			return NativeEditPolicy.catalogURL
		}
		guard node.readOnly == nil, let field = node.field,
		      let rule = exception(kind: kind, message: node.owner, field: field.protoName) else { return nil }
		if field.isRepeated, !node.collection || value == .list([]) {
			return nil
		}
		if rule.owner == .constant, value == .string("") {
			return nil
		}
		return rule.reason
	}
}
