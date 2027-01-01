import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Capture presets and local destinations")
struct NativeRecordingEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Input = NativeEditValue
	typealias Op = NativePresentationOperation
	let workspace = "2301E198-02CB-567A-9B93-4473E97EF0C2"
	let channel = "BE207A07-FC62-5F9C-8EC4-A46A66CD919B"
	let selected = "5828F5E3-A344-43C7-B1B7-448F28670832"
	let stream = "62B5EAC7-3221-4694-8C28-F7D68AE3DF5E"
	let backup = "F1285A5F-6FB9-55E8-9FA6-18472ED1FCDD"
	let copy = "DE0E9074-3B2C-540E-B85A-44961A6ACDFC"
	func id(_ raw: String) throws -> UUID {
		try #require(UUID(uuidString: raw))
	}

	func sources(_ name: String = "record-result") throws -> [NativeWorkspaceStream] {
		let control = try JSONDecoder().decode([String: Value].self, from: Fixture.read(name + ".json"))
		let screen = try NativeScreenConfiguration(screen: id(channel), name: "Studio Program", role: .audience, size: .init(width: 1920, height: 1080))
		let shared = try Fixture.intrinsic("Workspace", id: id(workspace), ["record_settings": control.required("shared", at: "/"), "cloud_output_screens": .list([screen.shared])])
		let local = try Fixture.intrinsic("Workspace", id: id(workspace), scope: .client, ["record_settings": control.required("local", at: "/")])
		return try [shared, local, Fixture.presentation("verse-joined")]
	}

	func settings(_ snapshot: NativeWorkspaceSnapshot, _ scope: NativeWorkspaceStream.Scope) throws -> [String: Value] {
		let source = try #require(snapshot.streams.first { $0.identity.kind == "Workspace" && $0.identity.scope == scope })
		return try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").required("record_settings", at: "/").object(at: "/")
	}

	@Test func recreatesNativeSavedAndActiveStreamIdentities() throws {
		let before = try Fixture.snapshot(sources("record-seed"))
		let expected = try Fixture.snapshot(sources())
		let batch = try Fixture.manifest("record-control")
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
		try #require(prepared.issues.isEmpty, "\(prepared.issues)")
		let after = prepared.patches.reduce(before) { $0.replacing($1) }
		for scope: NativeWorkspaceStream.Scope in [.shared, .client] {
			#expect(try settings(after, scope) == settings(expected, scope))
		}
		let refs = try NativeWorkspaceReferences(snapshot: after)
		let mirrors = refs.links.filter { $0.relation.hasPrefix("Recording.Local") }
		#expect(mirrors.count == 4)
		#expect(mirrors.allSatisfy { $0.resolution == .resolved && $0.destinations.first?.stream.scope == ($0.source.path.contains("active_local_preset") ? .client : .shared) })
		#expect(try NativeLocalWorkspaceWriter.prepare([batch.operations[1]], in: after).isEmpty)
	}

	@Test func copyChannelsActivateAndAttachWithReplayAndDeletionGuards() throws {
		let instructions = try Fixture.manifest("record")
		let batch = NativeEditBatch(operations: instructions.operations, batchID: UUID())
		try Fixture.withStore(sources()) { store in
			let receipts = try store.apply(batch)
			#expect(receipts.count == 3)
			let saved = try store.read()
			let shared = try settings(saved, .shared)
			let client = try settings(saved, .client)
			let presets = try shared.required("presets", at: "/").array(at: "/")
			let bindings = try client.required("presets", at: "/").array(at: "/")
			#expect(presets.compactMap(\.nativeID) == bindings.compactMap(\.nativeID))
			#expect(presets.compactMap(\.nativeID).map(\.uuidString) == [selected, backup, copy])
			let swapped = try NativeChannelMap(channels: [[1], [0]]).value
			var ids = Set<UUID>()
			for index in 1 ... 2 {
				let source = try presets[index].object(at: "/").required("streams", at: "/").array(at: "/")[0]
				let binding = try bindings[index].object(at: "/").required("streams", at: "/").array(at: "/")[0]
				#expect(source.nativeID == binding.nativeID)
				#expect(try binding.object(at: "/")["audio_map"] == swapped)
				try ids.insert(#require(source.nativeID))
			}
			#expect(ids.count == 2)
			let target = try client.required("active_preset", at: "/").object(at: "/")
			#expect(target["name"] == .string("Studio Backup"))
			let key = try id(workspace)
			let remove = try Op(documentID: key, edit: .recording(.remove(id(backup))))
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([remove], in: saved) }
			let repeated = try store.apply(batch).allSatisfy(\.alreadyApplied)
			#expect(repeated)
			let cleanup = try Fixture.manifest("record-remove")
			_ = try store.apply(.init(operations: cleanup.operations, batchID: UUID()))
			let after = try store.read()
			#expect(try settings(after, .client)["active_local_preset"]?.nativeID?.uuidString == selected)
			#expect(try settings(after, .shared).required("presets", at: "/").array(at: "/").count == 2)
		}
	}

	@Test func localFolderAndRoutingDoNotTouchSharedHistoryOrCapture() throws {
		let snapshot = try Fixture.snapshot(sources())
		let document = try id(workspace), preset = try id(selected), recording = try id(stream)
		func local(_ edit: NativeRecordingEdit) -> Op {
			.init(documentID: document, scope: .client, edit: .recording(edit))
		}
		let output = try local(.output(preset, recording: recording, folder: "Movies/Services", destination: 0, channels: .init(channels: [[1], []])))
		let changes = try NativeLocalWorkspaceWriter.prepare([output], in: snapshot)
		#expect(changes.count == 1 && changes[0].identity.scope == .client)
		let after = changes.reduce(snapshot) { $0.replacing($1) }
		let active = try settings(after, .client).required("active_local_preset", at: "/").object(at: "/")
		let item = try active.required("streams", at: "/").array(at: "/")[0].object(at: "/")
		#expect(try item["destinations"] == .list([NativeRecordingStream.disk("Movies/Services")]))
		#expect(try NativeLocalWorkspaceWriter.prepare([output], in: after).isEmpty)
		for edit: NativeRecordingEdit in [.select(preset, activeIDs: [recording]), .select(preset, activeIDs: []), .output(preset, recording: UUID(), folder: "Movies", destination: nil, channels: nil), .output(preset, recording: recording, folder: "../elsewhere", destination: 0, channels: nil)] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([local(edit)], in: snapshot) }
		}
		let remove = Op(documentID: document, edit: .recording(.remove(preset)))
		let detached = try NativeLocalWorkspaceWriter.prepare([remove], in: after).reduce(after) { $0.replacing($1) }
		let current = try settings(detached, .client)
		#expect(current["active_preset"]?.nativeID != preset)
		#expect(current["active_preset"]?.nativeID == current["active_local_preset"]?.nativeID)
		#expect(try current.required("active_preset", at: "/").object(at: "/")["name"] == .string(""))
		func activeStream(_ key: String) throws -> Value {
			try current.required(key, at: "/").object(at: "/").required("streams", at: "/").array(at: "/")[0]
		}
		let detachedStream = try activeStream("active_local_preset")
		#expect(try detachedStream.nativeID == activeStream("active_preset").nativeID)
		#expect(try detachedStream.nativeID != active.required("streams", at: "/").array(at: "/")[0].nativeID)
		#expect(try detachedStream.object(at: "/")["destinations"] == item["destinations"])
		#expect(try NativeLocalWorkspaceWriter.prepare([local(.select(nil, activeIDs: nil))], in: detached).isEmpty)
	}

	@Test func disconnectedOutputFollowsTheSelectedPresetWithoutReidentifyingActiveStreams() throws {
		let before = try Fixture.snapshot(sources())
		let operation = """
		{"op":"set-recording-output","stream":"\(workspace)","scope":"client","preset":"\(selected)","recording":"\(stream)",
		 "location":{"external":{"path":"Services/AM","win32":{"volume_name":"Studio","drive_letter":"R","network_share":true}}}}
		"""
		let data = Data("{\"version\":1,\"operations\":[\(operation)]}".utf8)
		let batch = try NativeEditBatch(data: data, relativeTo: URL.currentDirectory())
		try #require(batch.issues.isEmpty, "\(batch.issues)")
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
		try #require(prepared.issues.isEmpty, "\(prepared.issues)")
		#expect(prepared.patches.map(\.identity.scope) == [.client])
		let after = prepared.patches.reduce(before) { $0.replacing($1) }
		let result = try settings(after, .client)
		let saved = try #require(try result.required("presets", at: "/").array(at: "/").first { $0.nativeID?.uuidString == selected })
		func firstStream(_ value: Value) throws -> Value {
			try value.object(at: "/").required("streams", at: "/").array(at: "/")[0]
		}
		let output = try firstStream(saved)
		let active = try firstStream(result.required("active_local_preset", at: "/"))
		#expect(output.nativeID?.uuidString == stream)
		#expect(active.nativeID != output.nativeID)
		#expect(try active.nativeID == firstStream(settings(before, .client).required("active_local_preset", at: "/")).nativeID)
		let destinations = try output.object(at: "/").required("destinations", at: "/")
		#expect(try active.object(at: "/")["destinations"] == destinations)
		let disk = try destinations.array(at: "/")[0].object(at: "/").required("Destination", at: "/").tagged(at: "/")
		let location = try disk.value.object(at: "/").required("location", at: "/").object(at: "/")
		#expect(location["platform"] == .integer(2))
		let external = try location.required("RelativeFilePath", at: "/").tagged(at: "/").value.object(at: "/")
		#expect(external["path"] == .string("Services/AM"))
		#expect(try external.required("win32", at: "/").object(at: "/")["network_share"] == .boolean(true))
		#expect(try NativeLocalWorkspaceWriter.prepare(batch.operations, in: after).isEmpty)
	}

	@Test func recordingDiskLocationsMustBeFileReferences() throws {
		let before = try Fixture.snapshot(sources())
		let preset = try id(selected), recording = try id(stream)
		func output(_ location: Input, folder: String? = nil) throws -> Op {
			try Op(documentID: id(workspace), scope: .client, edit: .recording(.output(preset, recording: recording, folder: folder, destination: 0, channels: nil, location: location)))
		}
		for invalid in try [output(.null), output(.object(["absolute_string": .string("https://example.invalid/")])), output(.object(["relative_path": .string("../Services")])), output(.object(["relative_path": .string("Services")]), folder: "Movies")] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([invalid], in: before) }
		}
	}

	@Test func resiDestinationsAreProviderReferencesEvenWhenTheirIDsMatchLocalDefinitions() throws {
		let snapshot = try Fixture.snapshot(sources())
		let preset = UUID(), screen = try id(channel)
		let destination = Input.object(["resi": .object(["encoder_profile_id": .string(preset.uuidString), "destination_group_id": .string(screen.uuidString)])])
		let encoder = Input.object(["video_width": .integer(1920), "video_height": .integer(1080), "frameRate": .integer(4), "codec": .integer(1)])
		let stream = NativeRecordingStream(id: UUID(), screen: screen, encoder: encoder, destinations: [destination])
		let op = try Op(documentID: id(workspace), edit: .recording(.add(preset, name: "Relay", streams: [stream])))
		let result = try NativeBatchPreparation(batch: .init(operations: [op]), snapshot: snapshot, collectIssues: true)
		try #require(result.issues.isEmpty, "\(result.issues)")
		let after = result.patches.reduce(snapshot) { $0.replacing($1) }
		let links = try NativeWorkspaceReferences(snapshot: after).links
		let remote = links.filter { $0.targetType?.hasPrefix("Resi.") == true }
		#expect(Set(remote.compactMap(\.targetID)) == [preset, screen])
		#expect(remote.allSatisfy { $0.resolution == .resource && $0.destinations.isEmpty })
		#expect(links.contains { $0.relation == "screen_id" && $0.targetID == screen && $0.resolution == .resolved })
		let value = try NativeValueBuilder(schema: .nativeWorkspace()).message(destination, type: "rv.data.Recording.Stream.Destination", path: "/stream")
		var copy = try NativeIdentityCopy(namespace: UUID())
		try copy.bind([preset.uuidString: UUID(), screen.uuidString: UUID()])
		#expect(try copy.remap(value, type: "rv.data.Recording.Stream.Destination") == value)
	}

	@Test func discoveryAndSemanticDiffOmitDestinationSecrets() throws {
		let snapshot = try Fixture.snapshot(sources())
		let id = UUID()
		let stream = NativeRecordingStream(id: UUID(), screen: nil, encoder: .object(["video_width": .integer(1920), "video_height": .integer(1080), "frameRate": .integer(4), "codec": .integer(1)]), destinations: [
			.object(["rtmp": .object(["address": .string("rtmps://example.invalid/live"), "key": .string("sample-only")])]),
			.object(["hls": .object(["address": .string("https://example.invalid/stream")])]),
		])
		let workspaceID = try self.id(workspace)
		let add = Op(documentID: workspaceID, edit: .recording(.add(id, name: "Other", streams: [stream])))
		let after = try NativeLocalWorkspaceWriter.prepare([add], in: snapshot).reduce(snapshot) { $0.replacing($1) }
		let targets = try NativeWorkspaceTargets(snapshot: after, streamID: workspaceID, scope: .shared, fields: true)
		let target = try #require(targets.documents[0].targets.first { $0.path.hasSuffix("/rtmp/key") })
		#expect(target.value == .object(["configured": .boolean(true)]))
		let encoded = try JSONEncoder().encode(targets)
		#expect(!String(decoding: encoded, as: UTF8.self).contains("sample-only"))
		let change = Op(documentID: workspaceID, edit: .field(.set(path: target.path, value: .string("changed-only"))))
		let result = try NativeBatchPreparation(batch: .init(operations: [change]), snapshot: after, collectIssues: true)
		#expect(result.issues.isEmpty)
		let json = try String(decoding: JSONEncoder().encode(result.outcomes), as: UTF8.self)
		#expect(!json.contains("sample-only") && !json.contains("changed-only"))
		#expect(Value.string("example").summary(at: "/video_device/aircast/password") == .object(["configured": .boolean(true)]))
	}
}
