import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Typed native actions")
struct NativeActionEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Op = NativePresentationOperation
	typealias Value = NativeWorkspaceValue
	let path = "/root/cues/@5835565E-8F02-5F53-9DAD-D7F684C64EE9/actions"

	func sources() throws -> NativeWorkspaceSnapshot {
		let workspace = try Fixture.intrinsic("Workspace", [
			"audience_looks": .list([.map(["name": .string("Studio Preview"), "uuid": .string("51BE9B25-AD9E-59DB-AAF3-57EC13FBD538")])]),
			"cloud_video_inputs": .list([.map(["user_description": .string("Studio Input"), "uuid": .string(UUID().uuidString)])]),
		])
		let audio = try Fixture.history("natives-PlaylistAudio", kind: "PlaylistAudio", id: UUID())
		let mediaSeed = try Fixture.history("plays-PlaylistMedia", kind: "PlaylistMedia", id: UUID())
		let doc = try mediaSeed.verifiedDocument()
		let parent = try NativePlaylistLayout(root: Value(doc.getMap(id: "root").getDeepValue())).playlists[0].id
		let id = try #require(UUID(uuidString: "D65C1A94-D054-53E2-91FC-B6439DE04C9C"))
		try NativePlaylistEditing.apply(.create(id: id, parent: parent, name: "Photo Bin", kind: .playlist, after: nil), document: doc, identity: mediaSeed.identity, context: nil)
		let media = try Fixture.stream(doc, kind: "PlaylistMedia", id: mediaSeed.identity.documentID)
		return try Fixture.snapshot([
			Fixture.presentation("verse-joined"), workspace, audio, media,
			Fixture.control("Macros", "controls-native"), Fixture.control("ClearGroups"), Fixture.control("Props", "controls-native"),
			Fixture.control("CommunicationDevices", "controls-native"), Fixture.control("Timers"), Fixture.control("Timers", scope: .client),
			Fixture.history("natives-Messages", kind: "Messages", id: UUID()),
		])
	}

	func selected(_ stream: NativeWorkspaceStream, _ path: String) throws -> Value {
		let node = try NativeDocumentTraversal.resolve(path, in: stream.verifiedDocument(), identity: stream.identity)
		return try #require(node.value)
	}

	@Test func reproducesAllThirteenNativeSlideActionsAndHotKey() throws {
		let expected = try Fixture.presentation("native-actions")
		let original = try sources()
		let manifest = try Fixture.manifest("native-actions")
		let result = try NativeBatchPreparation(batch: manifest, snapshot: original, collectIssues: true)
		try #require(result.issues.isEmpty, "\(result.issues)")
		#expect(result.outcomes.count == 14)
		let staged = try #require(result.patches.first?.stream(replacing: original.streams[0]))
		let actions = try selected(staged, path).array(at: path)
		let controls = try selected(expected, path).array(at: path)
		try #require(controls.count == 14 && actions.count == controls.count)
		for index in controls.indices {
			#expect(actions[index] == controls[index], "Action \(index)")
		}
		let key = String(path.dropLast(8)) + "/hot_key"
		#expect(try selected(staged, key) == selected(expected, key))
		try staged.protobufProjection().requireComplete()
	}

	@Test func replaceRetainsActionIdentityAndTimingAndRefusesWrongTargets() throws {
		let snapshot = try sources()
		let key = snapshot.streams[0].identity.documentID
		let id = UUID()
		let target = try #require(UUID(uuidString: "166E4565-8335-524C-93FB-53FE7A8747C9"))
		let spec = NativeActionSpec(kind: .macro, target: target, label: .object(["text": .string("Delayed")]), enabled: false, delay: 2.5, duration: 6)
		let location = path + "/@" + id.uuidString
		var draft = NativeWorkspaceDraft(snapshot)
		try draft.apply(.init(documentID: key, edit: .action(.add(path: path, action: id, spec: spec, after: nil))))
		let change = Op(documentID: key, edit: .action(.replace(path: location, spec: .init(kind: .capture, payload: .object(["start": .object([:])])))))
		try draft.apply(change)
		let before = draft.current.streams[0]
		let value = try selected(before, location)
		let fields = try value.object(at: location)
		#expect(value.nativeID == id)
		#expect(fields["delay_time"] == .number(2.5))
		#expect(fields["isEnabled"] == .boolean(false))
		#expect(fields["duration"] == .number(6))
		#expect(try fields.required("label", at: location).object(at: location)["text"] == .string("Delayed"))
		let payload = try fields.required("ActionTypeData", at: location).object(at: location)
		#expect(payload["macro"] == nil && payload["__tag"] == .string("capture"))
		try draft.apply(change)
		#expect(before.versionVector == draft.current.streams[0].versionVector)
		for invalid in [
			NativeActionSpec(kind: .prop, target: target),
			.init(kind: .message, target: target),
			.init(kind: .timer),
			.init(kind: .mediaPlaylist, target: target),
			.init(kind: .audioPlaylist, target: UUID(), item: target),
			.init(kind: .stage, screen: target),
			.init(kind: .clear, delay: -1),
			.init(kind: .clear, target: target),
			.init(kind: .macro, target: target, payload: .object(["identification": .object([:])])),
			.init(kind: .capture, payload: .object(["stop": .object([:]), "start": .object([:])])),
		] {
			#expect(throws: (any Error).self) { try draft.apply(.init(documentID: key, edit: .action(.replace(path: location, spec: invalid)))) }
		}
		#expect(before.versionVector == draft.current.streams[0].versionVector)
	}

	@Test func orderedCopiesOfBothSourcesMatchTheNativeCalendarSave() throws {
		let control = try Fixture.control("Calendar", "copies")
		let key = control.identity.key
		let relay = try Fixture.presentation("booth-relay")
		let panel = try Fixture.presentation("booth-conductor")
		let event = try Fixture.intrinsic("Calendar", id: key.documentID, ["events": .list([]), "active": .boolean(true)])
		var draft = NativeWorkspaceDraft(Fixture.snapshot([event, relay, panel]))
		for name in ["booth-desk", "booth-copies"] {
			let batch = try Fixture.manifest(name)
			try #require(batch.issues.isEmpty)
			for operation in batch.operations where operation.key == key {
				try draft.apply(operation)
			}
		}
		let result = try draft.stream(key)
		#expect(try result.decodedValue() == control.decodedValue())
		#expect(try draft.stream(relay.identity.key).versionVector == relay.versionVector)
		#expect(try draft.stream(panel.identity.key).versionVector == panel.versionVector)
		let media = try NativeMediaInventory(snapshot: draft.current)
		let originals = media.occurrences.filter { $0.documentID != key.documentID }
		let copies = media.occurrences.filter { $0.documentID == key.documentID }
		#expect(!copies.isEmpty)
		#expect(Set(originals.map(\.reference.assetID)) == Set(copies.map(\.reference.assetID)))
		#expect(Set(originals.map(\.reference.referenceID)).isDisjoint(with: copies.map(\.reference.referenceID)))
	}

	@Test func selectedActionsCopyInOrderWithinTheSameListAndReplay() throws {
		let source = try Fixture.presentation("native-actions")
		let original = try selected(source, path).array(at: path)
		let anchor = try #require(original.first?.nativeID)
		let selectedIDs = try [13, 3, 6].map { index in try #require(original[index].nativeID) }
		let namespace = UUID()
		func copy(_ selection: [UUID]?, _ after: String? = nil) -> Op {
			.init(documentID: source.identity.documentID, edit: .action(.copy(path: path, source: source.identity.documentID, sourcePath: path, actions: selection, namespace: namespace, bindings: [:], after: after)))
		}
		let batch = NativeEditBatch(operations: [copy(selectedIDs, path + "/@" + anchor.uuidString)], batchID: UUID())
		try Fixture.withStore([source]) { store in
			let before = try store.read()
			for invalid in [copy([]), copy([anchor, anchor]), copy([UUID()]), copy(selectedIDs, path)] {
				#expect(throws: (any Error).self) { try store.apply(.init(operations: [invalid])) }
			}
			#expect(try store.read().revision == before.revision)
			let preview = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
			try #require(preview.issues.isEmpty, "\(preview.issues)")
			let remap = try #require(preview.outcomes.first?.remapped)
			_ = try store.apply(batch)
			let after = try #require(try store.read().streams.first)
			let rows = try selected(after, path).array(at: path)
			try #require(rows.count == original.count + 3)
			#expect([rows[0]] + rows.dropFirst(4) == original)
			for (offset, old) in selectedIDs.enumerated() {
				let row = try #require(original.first { $0.nativeID == old })
				var expected = try row.object(at: path)
				let fresh = try #require(remap[old.uuidString])
				#expect(fresh != old)
				expected["uuid"] = NativeContentFactory.id(fresh)
				#expect(rows[offset + 1] == .map(expected))
			}
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			#expect(throws: (any Error).self) { try store.apply(.init(operations: batch.operations, batchID: UUID())) }
			#expect(try store.read().streams.first?.versionVector == after.versionVector)
		}
	}

	@Test func timelineInvocationKeepsDefinitionIndependentAndProtectsDeletion() throws {
		let snapshot = try sources()
		let timer = try #require(UUID(uuidString: "134A0479-0A4B-5A42-86DE-126A1D578EA8"))
		let stream = try #require(snapshot.streams.first(where: { $0.identity.kind == "Timers" && $0.identity.scope == .shared }))
		let action = UUID()
		let timeline = Op(documentID: snapshot.streams[0].identity.documentID, edit: .action(.timeline(action: action, at: 40.5, name: "Start", spec: .init(kind: .timer, target: timer), after: nil)))
		let patches = try NativeLocalWorkspaceWriter.prepare([timeline], in: snapshot)
		#expect(patches.count == 1)
		let updated = patches.reduce(snapshot) { $0.replacing($1) }
		let cues = try selected(updated.streams[0], "/root/timeline/cues_v2").array(at: "/timeline")
		let cue = try #require(cues.first).object(at: "/timeline")
		#expect(cue["trigger_time"] == .number(40.5))
		#expect(try cue.required("trigger_info", at: path).tagged(at: path).value.nativeID == action)
		let index = try NativeWorkspaceReferences(snapshot: updated)
		#expect(index.links.contains(where: { $0.source.path.hasPrefix("/root/timeline/") && $0.targetID == timer && $0.resolution == .resolved }))
		let deletion = Op(documentID: stream.identity.documentID, edit: .field(.remove(path: "/root/timers/@" + timer.uuidString)))
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([deletion], in: updated) }
	}

	@Test func catalogCoversEveryActiveActionUnionAndDiscriminant() throws {
		let catalog = try NativeActionCatalog()
		let schema = try ProtobufSchema.nativeWorkspace()
		let members = try schema.message(named: "rv.data.Action").fields.filter { $0.oneof != nil && !$0.isExcludedFromNativeStorage }
		#expect(Set(catalog.entries.map(\.member)) == Set(members.map(\.protoName)))
		let values = try #require(schema.enums["rv.data.Action.ActionType"])
		let unsupported: Set = ["ACTION_TYPE_UNKNOWN", "ACTION_TYPE_SOCIAL_MEDIA"]
		let codes = Set(values.filter { !unsupported.contains($0.key) }.values.map(Int.init))
		#expect(Set(catalog.entries.map(\.code)) == codes)
		#expect(catalog.entries.count == codes.count)
		#expect(catalog.owners.contains("rv.data.Action.MediaType.PlaybackMarker.actions"))
	}
}

extension NativeActionEditingTests {
	@Test func nativeContinuedEditSetsLoopOnFirstAndChangesOnlyTheSelectedDestination() throws {
		let before = try Fixture.presentation("second-actions")
		let control = try Fixture.presentation("continued-actions")
		let snapshot = Fixture.snapshot([before])
		let cue = "/root/cues/@3F098782-12FC-585D-A8EA-9BB18AAA04B9"
		let actions = try selected(before, cue + "/actions").array(at: path)
		let id = try #require(actions[3].nativeID)
		let destination = Op(documentID: before.identity.documentID, edit: .action(.replace(path: cue + "/actions/@" + id.uuidString, spec: .init(kind: .slideDestination, payload: .object(["slide_target": .integer(1)])))))
		let loop = Op(documentID: before.identity.documentID, edit: .automation(.completion(path: cue, destination: .first, cue: nil, trigger: .time, action: nil, time: 8.55)))
		let updated = try NativeLocalWorkspaceWriter.prepare([destination, loop], in: snapshot).reduce(snapshot) { $0.replacing($1) }
		#expect(try updated.streams[0].decodedValue() == control.decodedValue())
		#expect(try NativeLocalWorkspaceWriter.prepare([destination, loop], in: updated).isEmpty)
		let invalid = Op(documentID: before.identity.documentID, edit: .automation(.completion(path: cue, destination: .next, cue: nil, trigger: .action, action: UUID(), time: nil)))
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([invalid], in: updated) }
	}
}

extension NativeActionEditingTests {
	@Test func nestedActionNotesTargetOnlyOneSlideAndPreserveUnrelatedAttributes() throws {
		let first = UUID(), second = UUID(), slide = try NativeContentFactory.slide(UUID(), size: CGSize(width: 1920, height: 1080), text: "Intro", elementID: UUID())
		let collection = UUID(), macro = UUID()
		let actions = try [first, second].map { id in
			try NativeContentFactory.cue(UUID(), action: id, slide: slide).object(at: "/cue").required("actions", at: "/cue").array(at: "/cue/actions")[0]
		}
		let stream = try Fixture.intrinsic("Macros", ["macro_collections": .list([.map(["uuid": .string(collection.uuidString), "macros": .list([.map(["uuid": .string(macro.uuidString), "name": .string("Nested"), "actions": .list(actions)])])])])])
		let list = "/root/macro_collections/@\(collection)/macros/@\(macro)/actions"
		let slidePath = list + "/@\(second)/ActionTypeData/slide/Slide/presentation"
		var draft = NativeWorkspaceDraft(Fixture.snapshot([stream]))
		func edit(_ content: NativeSlideNotesContent) throws {
			try draft.apply(.init(documentID: stream.identity.documentID, edit: .action(.notes(path: list + "/@\(second)", content: content))))
		}
		func value(_ path: String) throws -> Value? {
			try NativeDocumentTraversal.resolve(path, in: draft.current.streams[0].verifiedDocument(), identity: stream.identity).value
		}
		try edit(.text("Sound check\n🎙"))
		#expect(try value(list + "/@\(first)") == actions[0])
		guard case let .binary(data) = try value(slidePath + "/notes/rtf_data") else { Issue.record("Missing notes"); return }
		let before = draft.current.streams[0].versionVector
		try edit(.rtf(data))
		try edit(.text("Sound check\n🎙"))
		#expect(before == draft.current.streams[0].versionVector)
		let style = slidePath + "/notes/attributes"
		try draft.apply(.init(documentID: stream.identity.documentID, edit: .field(.set(path: style, value: .object([:])))))
		let saved = try value(style)
		try edit(.text("On the hour"))
		#expect(try value(style) == saved)
		#expect(try value(slidePath + "/notes/rtf_data") != .binary(data))
		#expect(throws: (any Error).self) { try edit(.rtf(Data([0]))) }
	}
}
