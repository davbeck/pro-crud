import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native input positions, device bindings and copyright layout")
struct NativeInputEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Op = NativePresentationOperation

	func id(_ raw: String) throws -> UUID {
		try #require(UUID(uuidString: raw))
	}

	let workspace = "2301E198-02CB-567A-9B93-4473E97EF0C2"
	let ccli = "AC633368-C2DD-5B08-97D8-AAB51A62275E"
	let original = "7AA70404-6D4D-5885-864D-4EE4609C3C49"
	let aux = "44F744FA-070E-4754-AE9C-648BE81C8372"
	let rear = "827EF3A7-B160-5B40-A1FA-8619ECE7CC6A"
	let mixer = "FFF78240-B3D5-4E9F-888B-82E5978F9A21"
	let monitor = "72870BB9-F910-5508-ADFC-6A95EC2F1464"

	func initial() throws -> NativeWorkspaceSnapshot {
		let key = try id(workspace)
		let shared = try Fixture.intrinsic("Workspace", id: key, ["cloud_video_inputs": .list([]), "cloud_audio_inputs": .list([]), "audio_input_transition_time": .number(1)])
		let client = try Fixture.intrinsic("Workspace", id: key, scope: .client, ["video_inputs": .list([]), "audio_inputs": .list([])])
		let document = try Fixture.presentation("native-actions")
		let display = try Fixture.history("copyright-before", kind: "Ccli", id: id(ccli))
		let seed = try Fixture.manifest("video-input")
		let snapshot = Fixture.snapshot([shared, client, document, display])
		let result = try NativeLocalWorkspaceWriter.prepare(Array(seed.operations.prefix(2)), in: snapshot)
		return result.reduce(snapshot) { $0.replacing($1) }
	}

	func run(_ name: String, in snapshot: NativeWorkspaceSnapshot) throws -> NativeWorkspaceSnapshot {
		let preparation = try NativeBatchPreparation(batch: Fixture.manifest(name), snapshot: snapshot, collectIssues: true)
		try #require(preparation.issues.isEmpty, "\(preparation.issues)")
		return preparation.patches.reduce(snapshot) { $0.replacing($1) }
	}

	func value(_ snapshot: NativeWorkspaceSnapshot, scope: NativeWorkspaceStream.Scope, _ path: String) throws -> Value {
		let workspace = try #require(snapshot.streams.first { $0.identity.kind == "Workspace" && $0.identity.scope == scope })
		let editor = try NativeObjectEditor(document: workspace.verifiedDocument(), identity: workspace.identity)
		return try #require(try editor.resolve(path).value)
	}

	@Test func offlineInputsKeepTheirSourceAndAlternateAudioOnTheRightClientOnly() throws {
		let result = try run("vision-sources", in: initial())
		let audio = try value(result, scope: .client, "/root/audio_inputs").array(at: "/")
		let video = try value(result, scope: .client, "/root/video_inputs").array(at: "/")
		let shared = try value(result, scope: .shared, "/root/cloud_video_inputs").array(at: "/")
		#expect(audio.count == 2)
		#expect(video.count == 6)
		#expect(video.compactMap(\.nativeID) == shared.compactMap(\.nativeID))
		#expect(try audio.map { try $0.object(at: "/").required("Source", at: "/").tagged(at: "/").tag } == ["audio_device", "video_device"])
		for (index, tag) in ["audio_device", "video_device"].enumerated() {
			let local = try video[index + 1].object(at: "/")
			let common = try shared[index + 1].object(at: "/")
			#expect(local["audio_type"] == .integer(2))
			#expect(try local.required("AltAudioSource", at: "/").tagged(at: "/").tag == tag)
			#expect(try local.required("video_input_device", at: "/").object(at: "/")["format_index"] == .integer(2))
			#expect(local["thumbnail_path"] == nil)
			#expect(common["thumbnail_path"] != nil)
			#expect(common["video_input_device"] == nil && common["AltAudioSource"] == nil)
		}
	}

	@Test func recreatesNativeInputRowsAndMovableCopyrightTokens() throws {
		let before = try initial()
		let saved = try run("input-control", in: before)
		let control = try JSONDecoder().decode([String: Value].self, from: Fixture.read("input-result.json"))
		for (field, expected) in control {
			let scope: NativeWorkspaceStream.Scope = field.hasPrefix("cloud_") || field == "audio_input_transition_time" ? .shared : .client
			#expect(try value(saved, scope: scope, "/root/" + field) == expected)
		}
		let ccliStream = try #require(saved.streams.first { $0.identity.kind == "Ccli" })
		let expected = try Fixture.history("copyright", kind: "Ccli", id: id(ccli))
		#expect(try ccliStream.decodedValue() == expected.decodedValue())
		let list = try ccliStream.verifiedDocument().getMap(id: "root").get(key: "layout")?.asLoroMap()?.get(key: "tokens_v2")?.asLoroMovableList()
		#expect(list?.len() == 10)
		let repeated = try NativeLocalWorkspaceWriter.prepare([Op(documentID: id(ccli), edit: .copyright(.init(display: .all)))], in: saved)
		#expect(repeated.isEmpty)
	}

	@Test func reordersBothScopesAndRebindsLiveVideoAudioModeAndCueActions() throws {
		let snapshot = try run("input-control", in: initial())
		let originalRefs = try NativeWorkspaceReferences(snapshot: snapshot)
		let saved = try run("inputs", in: snapshot)
		let refs = try NativeWorkspaceReferences(snapshot: saved)
		let video = refs.links.filter { $0.relation == "live_video_index" }
		#expect(!video.isEmpty)
		#expect(video.allSatisfy { $0.targetIndex == 1 && $0.targetID?.uuidString == original && $0.resolution == .resolved })
		#expect(originalRefs.links.first { $0.relation == "live_video_index" }?.targetIndex == 0)
		let audio = try #require(refs.links.first { $0.targetType == "CloudAudioInput" && $0.relation == "index" })
		#expect(audio.targetID?.uuidString == monitor && audio.targetIndex == 0)
		let linked = refs.links.filter { $0.relation == "linked_video_inputs" }
		#expect(linked.count == 4)
		#expect(linked.filter { $0.targetIndex == 2 && $0.targetID?.uuidString == aux }.count == 2)
		for scope: NativeWorkspaceStream.Scope in [.shared, .client] {
			let path = NativeInputKind.video.path(scope)
			let inputs = try value(saved, scope: scope, path).array(at: path)
			#expect(inputs.count == 4)
			#expect(inputs.first?.nativeID?.uuidString == rear)
			#expect(try inputs[2].object(at: path)["user_description"] == .string("Studio Aux Left"))
			#expect(try inputs[3].object(at: path)["user_description"] == .string("Studio Aux Right"))
		}
		let removed = try run("input-remove", in: saved)
		let final = try NativeWorkspaceReferences(snapshot: removed)
		#expect(final.links.first { $0.relation == "index" }?.targetID?.uuidString == mixer)
		#expect(final.links.first { $0.relation == "live_video_index" }?.targetID?.uuidString == original)
		#expect(final.links.filter { $0.relation == "linked_video_inputs" }.allSatisfy { $0.targetID?.uuidString == aux })
		let display = try #require(saved.streams.first { $0.identity.kind == "Ccli" })
		try display.protobufProjection().requireComplete()
	}

	@Test func protectsExistingConsumersAndRejectsAmbiguousPositionChanges() throws {
		let snapshot = try run("input-control", in: initial())
		let video = try id(aux)
		let other = try id(original)
		let key = try id(workspace)
		let audio = try id(mixer)
		let row = "/root/cloud_video_inputs/@" + aux
		let invalid: [Op] = [
			.init(documentID: key, edit: .input(.move(.video, video, after: nil, references: .restrict))),
			.init(documentID: key, edit: .input(.remove(.video, video, replacement: nil, references: .remap))),
			.init(documentID: key, edit: .input(.remove(.video, video, replacement: audio, references: .remap))),
			.init(documentID: key, edit: .input(.remove(.video, video, replacement: other, references: .restrict))),
			.init(documentID: key, edit: .field(.move(path: row, after: nil))),
			.init(documentID: key, edit: .field(.remove(path: row))),
			.init(documentID: key, edit: .field(.insert(path: "/root/cloud_video_inputs", value: .object(["uuid": .string(UUID().uuidString)]), after: nil))),
			.init(documentID: key, scope: .client, edit: .input(.mode(audio, .on, linked: [video]))),
			.init(documentID: key, scope: .client, edit: .input(.mode(audio, .autoOn, linked: [other, other]))),
			.init(documentID: key, scope: .client, edit: .input(.bind(.video, video, source: .object(["audio_device": .object([:])])))),
			.init(documentID: key, scope: .client, edit: .input(.video(video, settings: .object(["audio_type": .integer(2)])))),
		]
		for op in invalid {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([op], in: snapshot) }
		}
	}

	@Test func localSourceAssignmentsStayLocalAndPreserveModeOnUnbind() throws {
		let snapshot = try run("input-control", in: initial())
		let key = try id(workspace)
		let video = try id(aux), audio = try id(mixer)
		func local(_ op: NativeInputEdit) -> Op {
			.init(documentID: key, scope: .client, edit: .input(op))
		}
		let source: NativeEditValue = .object(["video_device": .object(["name": .string("Auxiliary Source"), "type": .integer(0), "format_index": .integer(0), "unique_id": .string("A"), "model_id": .string("B")])])
		let bound = try NativeLocalWorkspaceWriter.prepare([local(.bind(.video, video, source: source)), local(.bind(.audio, audio, source: source))], in: snapshot)
		#expect(bound.count == 1)
		#expect(bound.first?.identity.scope == .client)
		let saved = bound.reduce(snapshot) { $0.replacing($1) }
		let path = "/root/video_inputs/@" + aux
		#expect(try value(saved, scope: .client, path + "/video_input_device/name") == .string("Auxiliary Source"))
		#expect(try value(saved, scope: .client, path + "/video_input_device/audio_routing") == Value.map(["channels": .list([]), "map": .list([]), "is_custom_map": .boolean(false)]))
		let mode = "/root/audio_inputs/@" + mixer + "/behavior_mode"
		let unbound = try NativeLocalWorkspaceWriter.prepare([local(.bind(.video, video, source: .null)), local(.bind(.audio, audio, source: .null))], in: saved)
		let final = unbound.reduce(saved) { $0.replacing($1) }
		#expect(try value(final, scope: .client, mode) == value(snapshot, scope: .client, mode))
		#expect(try value(final, scope: .client, path) == value(snapshot, scope: .client, path))
	}
}
