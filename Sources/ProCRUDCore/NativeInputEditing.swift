import Foundation
import Loro

public enum NativeAudioInputMode: String, Codable, Sendable {
	case off, on, autoOn, autoOff
	func value(linked: [UUID], workspace: NativeWorkspaceStream) throws -> NativeWorkspaceValue {
		guard self == .autoOn || linked.isEmpty, Set(linked).count == linked.count else { throw NativeSemanticError.invalidValue(path: "/linked", expected: "distinct video inputs with autoOn") }
		let mode: NativeWorkspaceValue
		switch self {
		case .on, .off: mode = NativeContentFactory.union(rawValue, .map([:]))
		case .autoOff: mode = NativeContentFactory.union("auto_off", .map([:]))
		case .autoOn:
			let videos = try NativeInputOrder(kind: .video, stream: workspace)
			let raw = try linked.map { try NativeWorkspaceValue.integer(Int64(videos.index($0))) }
			mode = NativeContentFactory.union("auto_on", .map(["linked_video_inputs": .list(raw)]))
		}
		return .map(["Mode": mode])
	}
}

public enum NativeInputEdit: Codable, Equatable, Sendable {
	case add(NativeInputKind, UUID, name: String)
	case rename(NativeInputKind, UUID, name: String)
	case duplicate(NativeInputKind, UUID, id: UUID, name: String)
	case move(NativeInputKind, UUID, after: UUID?, references: NativeCatalogEdit.References)
	case remove(NativeInputKind, UUID, replacement: UUID?, references: NativeCatalogEdit.References)
	case mode(UUID, NativeAudioInputMode, linked: [UUID])
	case video(UUID, settings: NativeEditValue)
	case bind(NativeInputKind, UUID, source: NativeEditValue)
}

extension NativeWorkspaceDraft {
	mutating func input(_ edit: NativeInputEdit, key: NativeStreamKey) throws {
		let shared = try stream(.init(documentID: key.documentID, scope: .shared))
		guard shared.identity.kind == "Workspace" else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "Workspace") }
		switch edit {
		case .mode, .video, .bind:
			guard key.scope == .client else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "client") }
		default: guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared") }
		}
		switch edit {
		case let .add(kind, id, name): try addInput(kind, id: id, name: name, workspace: shared)
		case let .duplicate(kind, id, copy, name):
			try addInput(kind, id: copy, name: name, workspace: shared, source: id)
			remapped[id] = copy
		case let .rename(kind, id, name):
			let order = try NativeInputOrder(kind: kind, stream: shared)
			_ = try order.index(id)
			for source in current.streams where source.identity.documentID == key.documentID {
				try mutate(source.identity.key) { doc in
					let editor = NativeObjectEditor(document: doc, identity: source.identity)
					if let node = try editor.row(kind.path(source.identity.scope), matching: { $0["uuid"] == NativeContentFactory.id(id) }) {
						try editor.update(["user_description": .string(name)], at: node)
					}
				}
			}
		case let .move(kind, id, after, policy):
			let order = try NativeInputOrder(kind: kind, stream: shared)
			var ids = order.ids
			try ids.remove(at: order.index(id))
			let index = try after.map { anchor in
				guard let offset = ids.firstIndex(of: anchor) else { throw NativeSemanticError.missingReference(path: "/after", identity: anchor.uuidString) }
				return offset + 1
			} ?? 0
			ids.insert(id, at: index)
			try reorderInputs(order, workspace: key.documentID, desired: ids, replacement: nil, policy: policy)
		case let .remove(kind, id, replacement, policy):
			let order = try NativeInputOrder(kind: kind, stream: shared)
			var ids = order.ids
			try ids.remove(at: order.index(id))
			try reorderInputs(order, workspace: key.documentID, desired: ids, replacement: replacement, policy: policy)
			remapped[id] = replacement
		case let .mode(id, mode, linked):
			let value = try mode.value(linked: linked, workspace: shared)
			try localInput(.audio, id: id, workspace: shared) { _, _ in ["behavior_mode": value] }
		case let .video(id, settings):
			try localInput(.video, id: id, workspace: shared) { _, row in try NativeInputKind.video.videoSettings(settings, current: row) }
		case let .bind(kind, id, source):
			try localInput(kind, id: id, workspace: shared) { _, _ in try kind.binding(source) }
		}
	}

	private mutating func addInput(_ kind: NativeInputKind, id: UUID, name: String, workspace: NativeWorkspaceStream, source: UUID? = nil) throws {
		typealias Value = NativeWorkspaceValue
		let order = try NativeInputOrder(kind: kind, stream: workspace)
		guard !order.ids.contains(id) else { throw NativeSemanticError.duplicateIdentity(path: kind.path(.shared), identity: id.uuidString) }
		if let source {
			_ = try order.index(source)
		}
		let local = try stream(.init(documentID: workspace.identity.documentID, scope: .client))
		for stream in [workspace, local] {
			let scope = stream.identity.scope
			let path = kind.path(scope)
			try mutate(stream.identity.key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: stream.identity)
				var fields: [String: Value] = ["uuid": NativeContentFactory.id(id), "user_description": .string(name)]
				if let source, let node = try editor.row(path, matching: { $0["uuid"] == NativeContentFactory.id(source) }), let value = node.value {
					try editor.checkReplacement(node)
					let old = try value.object(at: node.path)
					for key in ["behavior_mode", "display_color", "alpha_type", "thumbnail_path"] {
						fields[key] = old[key]
					}
				}
				if scope == .client {
					try fields.merge(kind.disconnected(workspace)) { old, _ in old }
				} else if kind == .video, fields["thumbnail_path"] == nil {
					fields["thumbnail_path"] = NativeContentFactory.url()
				}
				try editor.insert(.map(fields), in: editor.resolve(path), after: nil)
			}
		}
		assigned["input"] = id
	}

	private mutating func localInput(_ kind: NativeInputKind, id: UUID, workspace: NativeWorkspaceStream, changes: (NativeObjectEditor, [String: NativeWorkspaceValue]) throws -> [String: NativeWorkspaceValue]) throws {
		let order = try NativeInputOrder(kind: kind, stream: workspace)
		let index = try order.index(id)
		let local = try stream(.init(documentID: workspace.identity.documentID, scope: .client))
		let path = kind.path(.client)
		try mutate(local.identity.key) { doc in
			let editor = NativeObjectEditor(document: doc, identity: local.identity)
			if let row = try editor.row(path, matching: { $0["uuid"] == NativeContentFactory.id(id) }), let value = row.value {
				let fields = try value.object(at: row.path)
				try editor.update(changes(editor, fields), at: row)
			} else {
				let root = try workspace.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
				let shared = try root.required(kind.shared, at: "/").array(at: path)[index].object(at: path)
				var fields = try kind.disconnected(workspace)
				fields["uuid"] = NativeContentFactory.id(id)
				fields["user_description"] = shared["user_description"]
				try fields.merge(changes(editor, fields)) { _, new in new }
				let list = try editor.resolve(path)
				let ids = try list.value?.array(at: path).compactMap(\.nativeID) ?? []
				let location = order.ids.prefix(index).filter { ids.contains($0) }.count
				try editor.insertEntry(.map(fields), in: list, after: nil, position: location)
			}
		}
	}
}

extension NativeInputKind {
	typealias Value = NativeWorkspaceValue
	func disconnected(_ workspace: NativeWorkspaceStream) throws -> [String: Value] {
		switch self {
		case .audio: return try ["Source": .map(["__tag": .null]), "behavior_mode": NativeAudioInputMode.off.value(linked: [], workspace: workspace)]
		case .video: return ["AltAudioSource": .map(["__tag": .null]), "alpha_type": .integer(1), "audio_type": .integer(1), "display_color": NativeContentFactory.color(0.1255, 0.0549, 0.2941)]
		}
	}

	func binding(_ input: NativeEditValue) throws -> [String: Value] {
		if input == .null {
			return self == .audio ? ["Source": .map(["__tag": .null])] : ["video_input_device": .null]
		}
		guard case let .object(object) = input, object.count == 1, let (kind, source) = object.first, kind == "video_device" || kind == "audio_device" && self == .audio else { throw NativeSemanticError.invalidValue(path: "/source", expected: "one video_device or audio_device") }
		var device = source
		if kind == "video_device", case var .object(parameters) = device, parameters["audio_routing"] == nil {
			parameters["audio_routing"] = .object(["is_custom_map": .boolean(false)])
			device = .object(parameters)
		}
		let value = try NativeValueBuilder(schema: .nativeWorkspace()).message(device, type: kind == "video_device" ? "rv.data.Media.VideoDevice" : "rv.data.DigitalAudio.Device", path: "/source")
		return self == .audio ? ["Source": NativeContentFactory.union(kind, value)] : ["video_input_device": value]
	}

	func videoSettings(_ input: NativeEditValue, current: [String: Value]) throws -> [String: Value] {
		guard case let .object(fields) = input,!fields.isEmpty, Set(fields.keys).isSubset(of: ["alpha_type", "display_color", "audio_type", "audio_device", "video_device"]) else { throw NativeSemanticError.invalidValue(path: "/settings", expected: "display_color, alpha_type, audio_type, audio_device or video_device") }
		let supplyingSource = fields["audio_device"] != nil || fields["video_device"] != nil
		var input = fields
		if supplyingSource, input["audio_type"] == nil {
			input["audio_type"] = .integer(2)
		}
		input["uuid"] = try .string(current.required("uuid", at: "/input").text(at: "/input"))
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		var changes = try builder.message(.object(input), type: "rv.data.VideoInput", path: "/settings").object(at: "/settings")
		changes["uuid"] = nil
		changes["user_description"] = nil
		if !supplyingSource {
			if changes["audio_type"] == .integer(2) {
				guard let source = current["AltAudioSource"], (try? source.tagged(at: "/settings")) != nil else { throw NativeSemanticError.invalidValue(path: "/settings", expected: "an alternate audio source") }
			}
			if changes["audio_type"] == nil || changes["audio_type"] == .integer(2) {
				changes["AltAudioSource"] = nil
			}
		} else if changes["audio_type"] != .integer(2) {
			throw NativeSemanticError.invalidValue(path: "/settings", expected: "audio type alternate")
		}
		return changes
	}
}
