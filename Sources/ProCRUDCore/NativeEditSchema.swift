import Foundation

/// A finite index even for cyclic messages such as a playback marker
/// containing an action with its own media. Keep a canonical path to
/// every reachable owner in each storage and editability context.
enum NativeEditSchema {
	struct Root: Hashable, Encodable, Sendable {
		let kind: String
		let scope: NativeWorkspaceStream.Scope
		let message: String
	}

	struct Route: Hashable, Sendable {
		let type: String
		let restriction: String?
		let mapKey: String?
	}

	struct Step: Sendable {
		let route: Route
		let path: String
	}

	static let roots: [Root] = NativeRoot.kinds.flatMap { kind in
		[NativeWorkspaceStream.Scope.shared, .client].compactMap { scope in
			NativeRoot.message(kind: kind, scope: scope).map { Root(kind: kind, scope: scope, message: $0) }
		}
	}

	private static let routes = Result {
		let schema = try ProtobufSchema.nativeWorkspace()
		return try Dictionary(uniqueKeysWithValues: roots.map { try ($0, paths($0.message, schema: schema)) })
	}

	static func paths(_ root: Root, targetVersion: NativeEditingTarget? = nil) throws -> [Step] {
		if let targetVersion, !targetVersion.supportsAllKnownFields {
			return try paths(root.message, schema: .nativeWorkspace(), targetVersion: targetVersion)
		}
		return try routes.get()[root] ?? []
	}

	static func restriction(_ step: Step, field: NativeNode.Field, in message: ProtobufSchema.MessageDescriptor) -> String? {
		if field.isExcludedFromNativeStorage {
			return "obsolete storage"
		}
		let type = step.route.type
		let name = field.protoName
		let oneof = field.oneof.map { message.oneofNames[$0] }
		return NativeEditPolicy.childRestriction(owner: type, name: name, mapKey: step.route.mapKey, field: field, value: nil,
		                                         parent: step.route.restriction ?? oneof.flatMap { NativeEditPolicy.restriction(owner: type, key: $0, value: nil) })
	}

	static func fieldPath(_ step: Step, field: NativeNode.Field, in message: ProtobufSchema.MessageDescriptor) -> String {
		let union = field.oneof.map { message.oneofNames[$0] + "/" } ?? ""
		return step.path + "/" + union + field.protoName
	}

	private static func paths(_ root: String, schema: ProtobufSchema, targetVersion: NativeEditingTarget? = nil) throws -> [Step] {
		let start = Route(type: root, restriction: nil, mapKey: nil)
		var seen = Set([start])
		var steps = [Step(route: start, path: "/root")]
		var index = 0
		while index < steps.count {
			let step = steps[index]
			index += 1
			let message = try schema.message(named: step.route.type)
			for field in message.fields where field.isMessage && !field.isExcludedFromNativeStorage {
				guard targetVersion?.supports(step.route.type, field.protoName) != false, let type = field.typeName, type != "rv.data.UUID" else { continue }
				let child = Route(type: type, restriction: restriction(step, field: field, in: message), mapKey: field.nativeMapKey)
				if seen.insert(child).inserted {
					let path = fieldPath(step, field: field, in: message) + (field.isRepeated ? "/*" : "")
					steps.append(.init(route: child, path: path))
				}
			}
		}
		return steps
	}

	/// Restrict the command contract to roots which can actually own that
	/// type. A client playlist's generated shell_items are never an authoring
	/// surface, even when their types include slides and actions.
	private static let writable: Result<[Root: Set<String>], any Error> = Result {
		try routes.get().mapValues { steps in Set(steps.compactMap { $0.route.restriction == nil ? $0.route.type : nil }) }
	}

	static func owners(_ names: Set<String>, in kinds: [String], scopes: [NativeWorkspaceStream.Scope]) -> [Root] {
		guard let types = try? writable.get() else { return [] }
		return roots.filter { root in
			kinds.contains(root.kind) && scopes.contains(root.scope) && types[root]?.isDisjoint(with: names) == false
		}
	}
}

extension NativeEditCommand {
	var targetMessages: Set<String> {
		switch self {
		case .applyPreset, .unlinkPreset: ["rv.data.Media.DrawingProperties", "rv.data.Transition", "rv.data.Transition.TextAnimation"]
		case .setTemplateLink, .clearTemplateLink: ["rv.data.Message", "rv.data.ProAudienceLook.ProScreenLook"]
		case .setTransition: ["rv.data.Transition", "rv.data.Transition.TextAnimation"]
		case .setMediaEffects: ["rv.data.Media.DrawingProperties", "rv.data.Effect.Preset"]
		case .setDataLink, .removeDataLink, .addTextElement, .addShape, .setShape, .setElementText, .setBackground, .resizeSlide, .transformElements, .alignElements,
		     .layerElements, .setElementProperties, .arrangeElements, .copyElements, .removeElements, .setTextDelivery, .setBuild, .removeBuild, .setBuildOrder, .formatText, .replaceTextRange, .setTextAttribute, .setTextMedia, .applyTemplate:
			["rv.data.Slide"]
		case .addMediaAction, .addAction, .replaceAction, .copyActions: ["rv.data.Action"]
		case .setMedia: ["rv.data.Media", "rv.data.Graphics.Fill"]
		case .setMediaProperties: ["rv.data.Media"]
		case .setPlaybackMarker, .removePlaybackMarker: ["rv.data.Action.MediaType"]
		case .setResourceUrl, .linkResource: ["rv.data.URL"]
		case .setActionNotes: ["rv.data.PresentationSlide"]
		case .setTimelineEvent: ["rv.data.Presentation.Timeline.Cue"]
		case .setCueCompletion: ["rv.data.Cue"]
		case .setHotKey: ["rv.data.Group", "rv.data.Cue", "rv.data.Presentation.CueGroupPlacementNode.GroupNode"]
		default: []
		}
	}
}
