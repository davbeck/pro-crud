import Foundation
import Loro

public struct NativeActionSpec: Codable, Equatable, Sendable {
	public let kind: NativeActionKind
	public let target: UUID?
	public let item: UUID?
	public let screen: UUID?
	public let values: NativeMessageTokenValues?
	public let payload: NativeEditValue
	public let name: String?
	public let label: NativeEditValue?
	public let enabled: Bool?
	public let delay: Double?
	public let duration: Double?

	public init(kind: NativeActionKind, target: UUID? = nil, item: UUID? = nil, screen: UUID? = nil, values: [UUID: NativeEditValue]? = nil, payload: NativeEditValue = .object([:]), name: String? = nil, label: NativeEditValue? = nil, enabled: Bool? = nil, delay: Double? = nil, duration: Double? = nil) {
		self.kind = kind
		self.target = target
		self.item = item
		self.screen = screen
		self.values = values.map(NativeMessageTokenValues.init)
		self.payload = payload
		self.name = name
		self.label = label
		self.enabled = enabled
		self.delay = delay
		self.duration = duration
	}
}

public enum NativeActionEdit: Codable, Equatable, Sendable {
	case copy(path: String, source: UUID, sourcePath: String, actions: [UUID]?, namespace: UUID, bindings: [String: UUID], after: String?)
	case add(path: String, action: UUID, spec: NativeActionSpec, after: String?)
	case replace(path: String, spec: NativeActionSpec)
	case notes(path: String, content: NativeSlideNotesContent)
	case timeline(action: UUID, at: Double, name: String, spec: NativeActionSpec, after: String?)
}

extension NativeWorkspaceDraft {
	mutating func action(_ edit: NativeActionEdit, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared action owner") }
		let author = try NativeActionAuthor(snapshot: current)
		let id: UUID
		switch edit {
		case let .copy(path, source, sourcePath, selection, namespace, bindings, after):
			try copyActions(from: source, sourcePath: sourcePath, actions: selection, to: key, path: path, namespace: namespace, bindings: bindings, after: after)
			return
		case let .add(path, action, spec, after):
			id = action
			let value = try author.make(id, spec: spec)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.insert(value, in: editor.resolve(path, as: "rv.data.Action"), after: after)
			}
		case let .replace(path, spec):
			let source = try stream(key)
			let document = try source.verifiedDocument()
			let editor = NativeObjectEditor(document: document, identity: identity)
			let action = try editor.resolve(path, as: "rv.data.Action")
			guard let old = action.value, let actionID = old.nativeID, let map = try action.slot(in: document).map else {
				throw NativeSemanticError.invalidValue(path: path, expected: "one action")
			}
			id = actionID
			let replacement = try author.make(id, spec: spec, previous: old.object(at: path))
			try NativeSubgraph().update(replacement.object(at: path), in: map, type: "rv.data.Action")
			if let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
				put(key, patch.stream(replacing: source))
			}
		case let .notes(path, content):
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let action = try editor.resolve(path, as: "rv.data.Action")
				guard case let .map(fields) = action.value, fields["type"] == .integer(11) else { throw NativeSemanticError.invalidValue(path: path, expected: "a Presentation slide action") }
				let node = try editor.resolve(path + "/ActionTypeData/slide/Slide/presentation", as: "rv.data.PresentationSlide")
				guard let slide = try node.slot(in: document).map else { throw NativeSemanticError.invalidValue(path: path, expected: "stored slide") }
				try content.apply(to: slide, path: path)
			}
			return
		case let .timeline(action, time, name, spec, after):
			id = action
			guard identity.kind == "Presentation" else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "Presentation") }
			let trigger = try NativeContentFactory.union("action", author.make(action, spec: spec))
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.addTimelineEvent(trigger, time: time, name: name, after: after)
			}
		}
		assigned["action"] = id
	}
}

struct NativeActionAuthor {
	typealias Value = NativeWorkspaceValue
	typealias Input = NativeEditValue
	let snapshot: NativeWorkspaceSnapshot
	let builder: NativeValueBuilder

	init(snapshot: NativeWorkspaceSnapshot) throws {
		self.snapshot = snapshot
		builder = try NativeValueBuilder(schema: .nativeWorkspace())
	}

	func make(_ id: UUID, spec: NativeActionSpec, previous: [String: Value] = [:]) throws -> Value {
		let kind = spec.kind
		guard kind.member != "media" else { throw NativeEditIssue(.manifest, "Use add-media-action or set-media to register and bind media.") }
		guard let type = try builder.schema.message(named: "rv.data.Action").fieldsByName[kind.member]?.typeName, case var .object(fields) = spec.payload else {
			throw NativeSemanticError.invalidValue(path: "/payload", expected: "native action payload object")
		}
		guard spec.item == nil || kind.member == "playlist_item" && spec.target != nil, spec.screen == nil || kind == .stage && spec.target != nil else {
			throw NativeEditIssue(.manifest, "Use item with a playlist target or screen with a stage layout target.")
		}
		var name = ""
		var defaults: [String: Input] = [:]
		var configuration: Value?
		var messageContent: Value?
		guard spec.values == nil || kind == .message && spec.target != nil && fields["content"] == nil else { throw NativeEditIssue(.manifest, "Token values require a Message target without explicit content.") }
		if let id = spec.target {
			guard let reference = kind.target else { throw NativeEditIssue(.manifest, "This action uses payload fields without a target UUID.") }
			let target = try definition(id, type: reference.type, in: reference.kind)
			guard fields[reference.field] == nil else { throw NativeEditIssue(.manifest, "Provide the target once. Omit \(reference.field) in payload.") }
			switch kind {
			case .audioInput:
				guard let index = target.index else { throw NativeSemanticError.invalidValue(path: target.path, expected: "audio input index") }
				fields["index"] = .integer(Int64(index))
			case .stage:
				guard let screenID = spec.screen, fields["stage_screen_assignments"] == nil else { throw NativeEditIssue(.manifest, "Provide a stage screen for the layout or supply the full list of assignments.") }
				let screen = try definition(screenID, type: "CloudProPresenterScreen", in: "Workspace")
				guard try screen.value?.object(at: screen.path)["screen_type"] == .integer(2) else { throw NativeEditIssue(.invalidTarget, "Expected a stage screen.") }
				fields["stage_screen_assignments"] = try .array([.object(["screen": identification(screen), "layout": identification(target)])])
			case .capture:
				guard fields["start"] == nil, fields["stop"] == nil else { throw NativeEditIssue(.manifest, "A recording preset selects the start action.") }
				fields["start"] = try .object(["preset_identification": identification(target)])
			case .audioPlaylist, .mediaPlaylist, .libraryPlaylist:
				guard fields["playlist_name"] == nil, fields["item_name"] == nil, fields["item_uuid"] == nil else { throw NativeEditIssue(.manifest, "The playlist and item UUIDs supply their names.") }
				try fields.merge(playlist(target, item: spec.item, kind: reference.kind)) { _, value in value }
			default:
				fields[reference.field] = try identification(target)
				if kind == .audienceLook {
					name = target.name ?? ""
				}
				if kind == .message, fields["content"] == nil {
					messageContent = try messageContentForAction(target, options: spec.values?.entries ?? [:])
				}
				if kind == .timer, fields["timer_configuration"] == nil {
					configuration = try timerConfiguration(id)
				}
			}
		}
		switch kind {
		case .timer:
			defaults = ["action_type": .integer(3), "increment_amount": .number(0)]
			if configuration == nil {
				defaults["timer_configuration"] = .object(["allows_overrun": .boolean(false)])
			}
		case .prop:
			if fields["clear"] == nil, fields["trigger"] == nil {
				defaults["trigger"] = .object(["auto_clear_enabled": .boolean(true), "auto_clear_duration": .number(0), "auto_clear_follows_prop_duration": .boolean(true)])
			}
		case .capture:
			if fields["start"] == nil {
				defaults["stop"] = .object(["shows_alert_before_stopping": .boolean(true)])
			}
		case .communication:
			defaults = ["format": .string(""), "description": .string("")]
			if case let .object(midi) = fields["midi_command"] {
				name = midi["state"] == .integer(1) || midi["state"] == .string("STATE_OFF") ? "MIDI Note Off" : "MIDI Note On"
			}
		case .audioPlaylist, .mediaPlaylist, .libraryPlaylist: defaults = ["always_retrigger": .boolean(false), "select_playlist": .boolean(false)]
		case .clear: defaults = ["target_layer": .integer(0), "content_destination": .integer(0)]
		case .stage:
			name = "Stage"
			defaults["slide_target"] = .integer(0)
			if fields["stage_screen_assignments"] == nil {
				let workspace = snapshot.streams.first { $0.identity.kind == "Workspace" && $0.identity.scope == .shared }
				let screens = try workspace?.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").optional("cloud_output_screens")?.array(at: "/screens") ?? []
				defaults["stage_screen_assignments"] = try .array(screens.compactMap { screen -> Input? in
					guard let id = screen.nativeID, try screen.object(at: "/screen")["screen_type"] == NativeScreenRole.stage.code else { return nil }
					let target = try definition(id, type: "CloudProPresenterScreen", in: "Workspace")
					return try .object(["screen": identification(target), "layout": .object([:])])
				})
			}
		case .slideDestination: defaults = ["slide_target": .integer(0)]
		case .presentationDocument: defaults = ["content_destination": .integer(0)]
		default: break
		}
		let input = Input.object(defaults.merging(fields) { _, value in value })
		var payload = try builder.message(input, type: type, path: "/payload").object(at: "/payload")
		if let messageContent {
			payload["content"] = messageContent
		}
		if let configuration {
			payload["timer_configuration"] = configuration
		}
		var action = previous
		action["type"] = .integer(Int64(kind.code))
		action["uuid"] = NativeContentFactory.id(id)
		action["ActionTypeData"] = NativeContentFactory.union(kind.member, .map(payload))
		action["name"] = .string(spec.name ?? name)
		action["label"] = try spec.label.map { try builder.message($0, type: "rv.data.Action.Label", path: "/label") } ?? previous["label"] ?? .map(["text": .null, "color": .null])
		action["isEnabled"] = spec.enabled.map(Value.boolean) ?? previous["isEnabled"] ?? .boolean(true)
		for (field, time) in [("delay_time", spec.delay), ("duration", spec.duration)] {
			guard time.map({ $0.isFinite && $0 >= 0 }) != false else { throw NativeSemanticError.invalidValue(path: "/" + field, expected: "nonnegative seconds") }
			action[field] = time.map(Value.number) ?? previous[field] ?? .number(0)
		}
		try NativeValueBuilder.validateAction(action, at: "/action")
		try validate(kind, payload: payload)
		return .map(action)
	}
}

extension NativeActionAuthor {
	func definition(_ id: UUID, type: String, in kind: String, scope: NativeWorkspaceStream.Scope = .shared) throws -> NativeNode {
		let sources = snapshot.streams.filter { $0.identity.kind == kind && $0.identity.scope == scope }
		var matches: [NativeNode] = []
		for source in sources {
			let doc = try source.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: source.identity, document: doc)
			try traversal.visit(Value(doc.getDeepValue())) { node in
				if !node.collection, node.id == id, node.message == "rv.data." + type {
					matches.append(node)
				}
			}
		}
		guard matches.count < 2 else { throw NativeSemanticError.duplicateIdentity(path: "/target", identity: id.uuidString) }
		guard let match = matches.first else { throw NativeSemanticError.missingReference(path: "/target", identity: "\(kind) \(type) \(id)") }
		return match
	}

	func identification(_ target: NativeNode) throws -> Input {
		guard let id = target.id else { throw NativeSemanticError.invalidValue(path: target.path, expected: "identified target") }
		var fields = ["parameter_uuid": Input.string(id.uuidString)]
		fields["parameter_name"] = target.name.map(Input.string)
		if ["rv.data.MacrosDocument.Macro", "rv.data.Cue"].contains(target.message), let parent = target.parent,
		   let owner = snapshot.streams.first(where: { $0.identity.scope == .shared && $0.identity.kind == (target.message == "rv.data.Cue" ? "Props" : "Macros") })
		{
			guard let end = parent.lastIndex(of: "/") else { throw NativeSemanticError.invalidValue(path: parent, expected: "a collection path") }
			let path = String(parent[..<end])
			let collection = try NativeDocumentTraversal.resolve(path, in: owner.verifiedDocument(), identity: owner.identity)
			fields["parent_collection"] = try identification(collection)
		}
		return .object(fields)
	}

	private func playlist(_ target: NativeNode, item: UUID?, kind: String) throws -> [String: Input] {
		func pair(_ node: NativeNode, _ key: String) throws -> [String: Input] {
			guard let id = node.id, let name = node.name, try node.value?.object(at: node.path).required("Kind", at: node.path).tagged(at: node.path).tag == key else {
				throw NativeSemanticError.invalidValue(path: node.path, expected: "\(kind) \(key)")
			}
			return [key + "_uuid": .string(id.uuidString), key + "_name": .string(name)]
		}
		var fields = try pair(target, "playlist")
		if let item {
			let child = try definition(item, type: "PlaylistNode", in: kind)
			guard child.parent == target.path else { throw NativeSemanticError.invalidValue(path: "/item", expected: "a child of the selected playlist") }
			try fields.merge(pair(child, "item")) { _, new in new }
		}
		return fields
	}

	func timerConfiguration(_ id: UUID) throws -> Value? {
		guard let stream = snapshot.streams.first(where: { $0.identity.kind == "Timers" && $0.identity.scope == .client }) else { return nil }
		let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		let matches = try root.required("timers", at: "/root").array(at: "/root/timers").filter { $0.nativeID == id }
		guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/root/timers", identity: id.uuidString) }
		return try matches.first?.object(at: "/timer").optional("configuration")
	}

	private func validate(_ kind: NativeActionKind, payload: [String: Value]) throws {
		let path = "/payload"
		if let target = kind.target,!["index", "playlist_uuid", "preset_identification", "layout"].contains(target.field) {
			let fields = try payload.required(target.field, at: path).object(at: path)
			guard fields.optional("parameter_uuid") != nil || fields.optional("parameter_name") != nil else { throw NativeEditIssue(.invalidReference, "Specify a definition for the action.") }
		}
		switch kind {
		case .communication:
			if case let .map(command) = payload["CommandTypeData"], case let .map(midi) = command["midi_command"] {
				for (key, range) in [("channel", 1 ... 16), ("note", 0 ... 127), ("intensity", 0 ... 127)] where try !range.contains(midi.required(key, at: path).int(at: path)) {
					throw NativeSemanticError.invalidValue(path: path + "/midi_command/" + key, expected: "\(range)")
				}
			}
		case .audioInput:
			guard try payload.required("index", at: path).int(at: path) >= 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "audio input index") }
		case .multiScreen: _ = try payload.required("identification", at: path)
		case .mediaPlaylist, .audioPlaylist, .libraryPlaylist:
			guard payload.optional("playlist_uuid") != nil || payload.optional("playlist_name") != nil else { throw NativeEditIssue(.invalidReference, "Select a playlist.") }
		case .externalPresentation:
			let url = try payload.required("url", at: path).object(at: path)
			guard (try? url["Storage"]?.tagged(at: path)) != nil || (try? url["RelativeFilePath"]?.tagged(at: path)) != nil else { throw NativeSemanticError.invalidValue(path: path, expected: "an external Presentation URL") }
		case .propSlide, .presentationSlide:
			let selection = try payload.required("Slide", at: path).tagged(at: path)
			guard try selection.value.object(at: path).required("base_slide", at: path).nativeID != nil else { throw NativeSemanticError.invalidValue(path: path, expected: "identified base slide") }
		default: break
		}
	}
}

extension NativeWorkspaceDraft {
	/// Resolve a selection before changing its owner. Collecting every child
	/// first preserves references between copied actions, including media
	/// markers, even when the selection comes from the destination list.
	mutating func copyActions(from source: UUID, sourcePath: String, actions: [UUID]?, to key: NativeStreamKey, path: String, namespace: UUID, bindings: [String: UUID], after: String?) throws {
		let origin = try stream(.init(documentID: source, scope: .shared))
		let reader = try NativeObjectEditor(document: origin.verifiedDocument(), identity: origin.identity)
		let list = try reader.entry(sourcePath, operation: .copyActions)
		let rows = try list.value?.array(at: sourcePath) ?? []
		var byID: [UUID: NativeWorkspaceValue] = [:]
		var order: [UUID] = []
		for row in rows {
			guard let id = row.nativeID else { throw NativeSemanticError.invalidValue(path: sourcePath, expected: "identified actions") }
			guard byID.updateValue(row, forKey: id) == nil else { throw NativeSemanticError.duplicateIdentity(path: sourcePath, identity: id.uuidString) }
			order.append(id)
		}
		let requested = actions ?? order
		guard !requested.isEmpty, Set(requested).count == requested.count else {
			throw NativeSemanticError.invalidValue(path: sourcePath, expected: "one or more distinct action IDs")
		}
		let selected = try requested.map { id in
			guard let value = byID[id] else { throw NativeSemanticError.missingReference(path: sourcePath, identity: id.uuidString) }
			return value
		}
		var copy = try NativeIdentityCopy(namespace: namespace)
		for action in selected {
			try copy.collect(action, type: "rv.data.Action")
		}
		try copy.bind(bindings)
		let output = try selected.map { try copy.remap($0, type: "rv.data.Action") }
		let destination = try stream(key).identity
		try mutate(key) { document in
			let writer = NativeObjectEditor(document: document, identity: destination)
			let target = try writer.entry(path, operation: .copyActions)
			try writer.insertEntries(output, in: target, after: after)
		}
		remapped = copy.identities
		mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
	}
}
