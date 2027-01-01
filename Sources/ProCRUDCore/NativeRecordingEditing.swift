import Foundation
import Loro

public enum NativeRecordingEdit: Codable, Equatable, Sendable {
	case add(UUID, name: String, streams: [NativeRecordingStream])
	case update(UUID, name: String?, streams: [NativeRecordingStream]?)
	case duplicate(UUID, id: UUID, name: String)
	case remove(UUID)
	case select(UUID?, activeIDs: [UUID]?)
	case output(UUID, recording: UUID, folder: String?, destination: Int?, channels: NativeChannelMap?, location: NativeEditValue? = nil)

	var scope: NativeWorkspaceStream.Scope {
		switch self {
		case .output, .select:.client
		default:.shared
		}
	}
}

extension NativeWorkspaceDraft {
	mutating func recording(_ edit: NativeRecordingEdit, key: NativeStreamKey) throws {
		let workspace = try stream(.init(documentID: key.documentID, scope: .shared))
		let computer = try stream(.init(documentID: key.documentID, scope: .client))
		guard workspace.identity.kind == "Workspace", computer.identity.kind == "Workspace", key.scope == edit.scope else {
			throw NativeSemanticError.invalidValue(path: "/stream", expected: "Workspace in \(edit.scope) scope")
		}
		var table = try NativeRecordingTable(author: .init(snapshot: current), workspace: workspace, computer: computer)
		try table.apply(edit)
		assigned = table.assigned
		remapped = table.remapped
		for source in [workspace, computer] {
			let changes = table.changes(source.identity.scope)
			guard !changes.isEmpty else { continue }
			try mutate(source.identity.key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: source.identity)
				let node = try editor.resolve("/root/record_settings")
				if node.value == nil || node.value == .null {
					try editor.assign(.map(changes), to: node)
				} else {
					try editor.update(changes, at: node)
				}
			}
		}
	}
}

/// A saved stream and its local destination row have the same ID. The
/// active pair instead has new stream IDs under the selected preset ID.
private struct NativeRecordingTable {
	typealias Value = NativeWorkspaceValue
	typealias Row = [String: Value]
	let author: NativeActionAuthor
	let sharedBefore: Row
	let clientBefore: Row
	var shared: Row
	var local: Row
	var assigned: [String: UUID] = [:]
	var remapped: [UUID: UUID] = [:]

	init(author: NativeActionAuthor, workspace: NativeWorkspaceStream, computer: NativeWorkspaceStream) throws {
		self.author = author
		func settings(_ source: NativeWorkspaceStream) throws -> Row {
			let root = try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/")
			return try root.optional("record_settings")?.object(at: "/record_settings") ?? [:]
		}
		sharedBefore = try settings(workspace)
		clientBefore = try settings(computer)
		shared = sharedBefore
		local = clientBefore
	}

	func changes(_ scope: NativeWorkspaceStream.Scope) -> Row {
		switch scope {
		case .client: local.filter { clientBefore[$0.key] != $0.value }
		case .shared: shared.filter { sharedBefore[$0.key] != $0.value }
		}
	}

	private func rows(_ root: Row, _ name: String) throws -> [Value] {
		try root.optional(name)?.array(at: "/" + name) ?? []
	}

	private func preset(_ id: UUID, local: Bool = false) throws -> Row? {
		let candidates = try rows(local ? self.local : shared, "presets").filter { $0.nativeID == id }
		guard candidates.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/presets", identity: id.uuidString) }
		return try candidates.first?.object(at: "/presets")
	}

	private func existing(_ id: UUID) throws -> Row {
		guard let value = try preset(id) else { throw NativeSemanticError.missingReference(path: "/presets", identity: id.uuidString) }
		return value
	}

	private func replacing(_ id: UUID, in root: Row, with value: Row?) throws -> Value {
		var presets = try rows(root, "presets")
		if let index = presets.firstIndex(where: { $0.nativeID == id }) {
			if let value {
				presets[index] = .map(value)
			} else {
				presets.remove(at: index)
			}
		} else if let value {
			presets.append(.map(value))
		}
		return .list(presets)
	}

	mutating func apply(_ edit: NativeRecordingEdit) throws {
		switch edit {
		case let .add(id, name, streams):
			let definition = try make(id, name: name, streams: streams)
			try save(id, definition: definition, localPreset: nil, creating: true)
		case let .update(id, name, streams):
			let before = try existing(id)
			guard name != nil || streams != nil else { throw NativeEditIssue(.manifest, "Specify a recording name or streams.") }
			var definition = before
			if let streams {
				let replacement = try make(id, name: name ?? before.required("name", at: "/preset").text(at: "/preset"), streams: streams)
				definition["streams"] = replacement["streams"]
			}
			if let name {
				definition["name"] = .string(name)
			}
			try save(id, definition: definition, localPreset: preset(id, local: true), creating: false)
		case let .duplicate(source, id, name):
			let original = try existing(source)
			var copy = try NativeIdentityCopy(namespace: id)
			try copy.collect(.map(original), type: "rv.data.Recording.Preset")
			try copy.assign(source, to: id)
			var definition = try copy.remap(.map(original), type: "rv.data.Recording.Preset").object(at: "/preset")
			definition["name"] = .string(name)
			let binding = try preset(source, local: true).map { try copy.remap(.map($0), type: "rv.data.Recording.LocalPreset").object(at: "/preset") }
			try save(id, definition: definition, localPreset: binding, creating: true)
			remapped = copy.identities
		case let .remove(id):
			_ = try existing(id)
			_ = try preset(id, local: true)
			if local["active_preset"]?.nativeID == id {
				try detach()
			}
			shared["presets"] = try replacing(id, in: shared, with: nil)
			if local["presets"] != nil {
				local["presets"] = try replacing(id, in: local, with: nil)
			}
		case let .select(id, activeIDs):
			if let id {
				try select(id, ids: activeIDs)
			} else {
				guard activeIDs == nil else { throw NativeEditIssue(.manifest, "Active stream IDs require a saved preset.") }
				try detach()
			}
		case let .output(id, recording, folder, destination, channels, location):
			guard folder == nil || location == nil else { throw NativeEditIssue(.manifest, "Choose either folder or location for the disk destination.") }
			let directory = try folder.map(NativeRecordingStream.directory) ?? location.map(NativeRecordingStream.diskLocation)
			guard directory != nil || (channels != nil && destination == nil) else { throw NativeEditIssue(.manifest, "Provide channels or a disk location. A destination index requires a folder or location.") }
			let definition = try existing(id)
			var binding = try localDefinition(definition, keeping: preset(id, local: true))
			var streams = try rows(binding, "streams")
			guard let index = streams.firstIndex(where: { $0.nativeID == recording }) else { throw NativeSemanticError.missingReference(path: "/recording", identity: recording.uuidString) }
			var stream = try streams[index].object(at: "/recording")
			if let channels {
				stream["audio_map"] = channels.value
				stream["isAudioCustomMapped"] = .boolean(true)
			}
			if let directory {
				var targets = try rows(stream, "destinations")
				let target = destination ?? 0
				guard targets.indices.contains(target) else { throw NativeSemanticError.invalidValue(path: "/destination", expected: "an existing disk destination") }
				var row = try targets[target].object(at: "/destination")
				let kind = try row.required("Destination", at: "/destination").tagged(at: "/destination")
				guard kind.tag == "disk" else { throw NativeSemanticError.invalidValue(path: "/destination", expected: "a disk destination") }
				var disk = try kind.value.object(at: "/destination/disk")
				disk["location"] = directory
				row["Destination"] = NativeContentFactory.union("disk", .map(disk))
				targets[target] = .map(row)
				stream["destinations"] = .list(targets)
			}
			streams[index] = .map(stream)
			binding["streams"] = .list(streams)
			local["presets"] = try replacing(id, in: local, with: binding)
			if local["active_preset"]?.nativeID == id {
				try select(id, ids: nil)
			}
		}
	}

	private func make(_ id: UUID, name: String, streams: [NativeRecordingStream]) throws -> Row {
		guard !streams.isEmpty, Set(streams.map(\.id)).count == streams.count else { throw NativeSemanticError.invalidValue(path: "/streams", expected: "one or more streams with distinct UUIDs") }
		return try ["id": NativeContentFactory.id(id), "name": .string(name), "streams": .list(streams.map { try $0.value(author: author) })]
	}

	private mutating func save(_ id: UUID, definition: Row, localPreset: Row?, creating: Bool) throws {
		guard try !definition.required("name", at: "/preset").text(at: "/preset").isEmpty else { throw NativeSemanticError.invalidValue(path: "/name", expected: "a preset name") }
		if creating {
			guard try preset(id) == nil, try preset(id, local: true) == nil else { throw NativeSemanticError.duplicateIdentity(path: "/presets", identity: id.uuidString) }
			assigned["preset"] = id
		}
		shared["presets"] = try replacing(id, in: shared, with: definition)
		let binding = try localDefinition(definition, keeping: localPreset)
		local["presets"] = try replacing(id, in: local, with: binding)
		if local["active_preset"]?.nativeID == id {
			try select(id, ids: nil)
		}
	}

	private func localDefinition(_ definition: Row, keeping existing: Row?) throws -> Row {
		var local = existing ?? [:]
		local["id"] = definition["id"]
		let stored = try rows(local, "streams")
		let streams = try rows(definition, "streams").map { source -> Value in
			guard let id = source.nativeID else { throw NativeSemanticError.invalidValue(path: "/streams", expected: "an identified recording stream") }
			let candidates = stored.filter { $0.nativeID == id }
			guard candidates.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/streams", identity: id.uuidString) }
			var stream = try candidates.first?.object(at: "/streams") ?? ["id": NativeContentFactory.id(id), "audio_map": NativeChannelMap(channels: [[0], [1]]).value, "isAudioCustomMapped": .boolean(true)]
			let current = try rows(stream, "destinations")
			let destinations = try rows(source.object(at: "/streams"), "destinations")
			// Local destinations contain only disk locations, in disk order.
			var locations = current.makeIterator()
			stream["destinations"] = try .list(destinations.compactMap { item -> Value? in
				let tag = try item.object(at: "/destinations").required("Destination", at: "/destinations").tagged(at: "/destinations").tag
				guard tag == "disk" else { return nil }
				if let existing = locations.next() {
					return existing
				}
				return try NativeRecordingStream.disk("Movies")
			})
			return .map(stream)
		}
		local["streams"] = .list(streams)
		return local
	}

	private mutating func select(_ id: UUID, ids requested: [UUID]?) throws {
		let definition = try existing(id)
		let binding = try localDefinition(definition, keeping: preset(id, local: true))
		let streams = try rows(definition, "streams")
		let old = try local.optional("active_preset")?.object(at: "/active_preset") ?? [:]
		let origin = try rows(old, "streams").compactMap(\.nativeID)
		let previous = old["id"] == NativeContentFactory.id(id) ? origin : []
		let activation = origin.map(\.uuidString).joined(separator: "/")
		let ids = requested ?? streams.enumerated().map { index, item in
			previous.indices.contains(index) ? previous[index] : NativeIdentityCopy.derived(id, "active/" + activation + "/" + (item.nativeID?.uuidString ?? String(index)))
		}
		guard ids.count == streams.count, Set(ids).count == ids.count, Set(ids).isDisjoint(with: streams.compactMap(\.nativeID)) else { throw NativeSemanticError.invalidValue(path: "/activeIDs", expected: "one independent UUID for each active stream") }
		func activate(_ value: Row) throws -> Value {
			var result = value
			result["streams"] = try .list(rows(value, "streams").enumerated().map { index, entry in
				var stream = try entry.object(at: "/streams")
				stream["id"] = NativeContentFactory.id(ids[index])
				return .map(stream)
			})
			return .map(result)
		}
		local["active_preset"] = try activate(definition)
		local["active_local_preset"] = try activate(binding)
		for (index, item) in ids.enumerated() {
			assigned["active.\(index)"] = item
		}
	}

	private mutating func detach() throws {
		guard let id = local["active_preset"]?.nativeID, try preset(id) != nil else { return }
		let original = try local.required("active_preset", at: "/").object(at: "/")
		let active = try rows(original, "streams").compactMap(\.nativeID)
		let next = NativeIdentityCopy.derived(id, "detached/" + active.map(\.uuidString).joined(separator: "/"))
		for key in ["active_preset", "active_local_preset"] {
			guard var value = try local.optional(key)?.object(at: key) else { continue }
			value["id"] = NativeContentFactory.id(next)
			if key == "active_preset" {
				value["name"] = .string("")
			}
			value["streams"] = try .list(rows(value, "streams").enumerated().map { index, item in
				var entry = try item.object(at: key)
				let fresh = NativeIdentityCopy.derived(next, "stream/\(index)")
				entry["id"] = NativeContentFactory.id(fresh)
				assigned["active.\(index)"] = fresh
				return .map(entry)
			})
			local[key] = .map(value)
		}
		assigned["activePreset"] = next
	}
}
