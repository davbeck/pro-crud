import Foundation
import Testing
@testable import ProCRUDCore

@Suite("ProPresenter timeline events")
struct NativeTimelineEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation
	let list = "/root/timeline/cues_v2"

	@Test func nativeVideoAndTimecodeHaveAnExactAuthoringRecipe() throws {
		let initial = try Fixture.motion("timeline-before")
		let control = try Fixture.motion("timeline-native")
		let recipe = try Fixture.manifest("timeline-control")
		try #require(recipe.issues.isEmpty)
		try Fixture.withStore([initial]) { store in
			let prepared = try NativeBatchPreparation(batch: recipe, snapshot: store.read(), collectIssues: true)
			try #require(prepared.issues.isEmpty, "\(prepared.issues)")
			#expect(prepared.files.count == 1)
			_ = try store.apply(recipe)
			#expect(try store.apply(recipe).allSatisfy(\.alreadyApplied))
			let snapshot = try store.read()
			let saved = try #require(snapshot.streams.first)
			let changes = try NativeEditChange.compare(saved.decodedValue(), control.decodedValue())
			#expect(changes.map(\.path) == [])
			let media = try NativeMediaInventory(snapshot: snapshot, hashFiles: true)
			#expect(media.occurrences.count == 2)
			#expect(media.occurrences.map(\.localFilesAvailable) == [true, true])
			// The native timeline uses uppercase UUIDs while the original slide uses lowercase.
			let assets = try media.occurrences.map { try #require($0.reference.assetID.flatMap(UUID.init(uuidString:))) }
			#expect(Set(assets).count == 1)
			#expect(Set(media.occurrences.map(\.reference.referenceID)).count == 2)
		}
	}

	@Test func reorderedSlideCaptionsAndSlideshowMatchNativeSave() throws {
		let original = try Fixture.motion("timing-next")
		let id = original.identity.documentID
		var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
		let reverse = try Fixture.manifest("reverse-time")
		try #require(reverse.issues.isEmpty)
		for op in reverse.operations {
			try draft.apply(op)
		}
		// Two follow-up edits in ProPresenter without changing the tracks.
		try draft.apply(.init(documentID: id, edit: .timeline(.settings(duration: 108, loop: nil, timecode: nil, offset: nil))))
		try draft.apply(.init(documentID: id, edit: .timeline(.slideShow(seconds: 10))))
		let expected = try Fixture.motion("reverse-native")
		let changes = try NativeEditChange.compare(draft.stream(original.identity.key).decodedValue(), expected.decodedValue())
		#expect(changes.map(\.path) == [])
		let interval = try Fixture.manifest("interval")
		try #require(interval.issues.isEmpty && interval.operations.count == 2)
		for (i, op) in interval.operations.enumerated() {
			try draft.apply(op)
			let updated = try draft.stream(original.identity.key)
			let field = try NativeDocumentTraversal.resolve("/root/SlideShow", in: updated.verifiedDocument(), identity: original.identity)
			let value = try #require(field.value).object(at: field.path)
			if i == 0 {
				#expect(value["__tag"] == .null)
			} else {
				#expect(value["slide_show_duration"] == .number(8.75))
			}
		}
		#expect(throws: (any Error).self) { try draft.apply(.init(documentID: id, edit: .timeline(.slideShow(seconds: 0)))) }
	}

	@Test func repeatedTriggersCanBeRetimedAndRetargetedByStableOccurrence() throws {
		let native = try Fixture.motion("timeline-native")
		let id = native.identity.documentID
		let batch = try Fixture.manifest("timing")
		try #require(batch.issues.isEmpty)
		try Fixture.withStore([native]) { store in
			_ = try store.apply(batch)
			let saved = try store.read()
			let stream = try #require(saved.streams.first)
			let index = try NativeWorkspaceTargets(snapshot: saved, operation: .setTimelineEvent)
			let events = index.documents.flatMap(\.targets)
			try #require(events.count == 6)
			let triggers = events.filter { $0.name == "Cue 1" }
			try #require(triggers.count == 2)
			let first = triggers[0].path, again = triggers[1].path
			let video = try #require(events.first { $0.name == "Frame Study" }?.path)
			#expect(first != again)
			#expect(first.hasPrefix(list + "/!") && again.hasPrefix(list + "/!"))
			#expect(video == list + "/@28637A6F-602E-43E0-ABB8-3AF0462FD3A0")
			try stream.protobufProjection().requireComplete()
			let cues = try stream.presentationLayout().orderedCueIDs()
			try #require(cues.count == 2)
			let links = try NativeWorkspaceReferences(snapshot: saved).links.filter { $0.relation == "cue_id" }
			#expect(links.count == 3)
			#expect(links.allSatisfy { $0.resolution == .resolved })
			let edit = Operation(documentID: id, edit: .timeline(.event(path: again, at: 33, name: nil, cue: cues[1])))
			let sort = Operation(documentID: id, edit: .field(.move(path: again, after: nil)))
			_ = try store.apply(.init(operations: [sort, edit], batchID: UUID()))
			let updated = try store.read()
			let changed = try #require(updated.streams.first)
			let doc = try changed.verifiedDocument()
			func field(_ path: String) throws -> NativeWorkspaceValue? {
				try NativeDocumentTraversal.resolve(path, in: doc, identity: changed.identity).value
			}
			#expect(try field(again + "/trigger_info/cue_id") == NativeContentFactory.id(cues[1]))
			#expect(try field(first + "/trigger_info/cue_id") == NativeContentFactory.id(cues[0]))
			#expect(try field(again + "/trigger_time") == .number(33))
			let replaceVideo = Operation(documentID: id, edit: .timeline(.event(path: video, at: nil, name: nil, cue: cues[0])))
			let broken = Operation(documentID: id, edit: .timeline(.cue(UUID(), at: 12, after: nil)))
			let named = Operation(documentID: id, edit: .timeline(.event(path: first, at: nil, name: "Custom", cue: nil)))
			let set = Operation(documentID: id, edit: .field(.set(path: first + "/name", value: .string("Custom"))))
			#expect(try field(again + "/name") == .string("Cue 2"))
			for bad in [replaceVideo, broken, named, set] {
				#expect(throws: (any Error).self) { try store.apply(.init(operations: [bad])) }
			}
			let remove = Operation(documentID: id, edit: .structure(.removeCue(id: cues[1], unlinkTimeline: false)))
			#expect(throws: (any Error).self) { try store.apply(.init(operations: [remove])) }
			#expect(try store.read().revision == updated.revision)
			let unlink = Operation(documentID: id, edit: .structure(.removeCue(id: cues[1], unlinkTimeline: true)))
			_ = try store.apply(.init(operations: [unlink]))
			let remaining = try NativeWorkspaceTargets(snapshot: store.read(), operation: .setTimelineEvent)
			#expect(remaining.documents.flatMap(\.targets).count == 4)
		}
	}
}
