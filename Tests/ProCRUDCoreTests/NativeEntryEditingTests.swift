import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native collection entries")
struct NativeEntryEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Op = NativePresentationOperation
	typealias Value = NativeWorkspaceValue
	let original = "/root/macro_collections/@32A493ED-E455-58BF-BB4C-80EFB872C528/macros"
	let other = "/root/macro_collections/@AABDF70E-6006-5A1A-A4E1-C4B933C73409/macros"
	let clock = "166E4565-8335-524C-93FB-53FE7A8747C9"
	let reset = "B892A391-2025-510B-A96D-0EB93D350016"

	@Test func preservesMovedMacroRewritesBothConsumersAndRestoresOneAction() throws {
		let workspace = try Fixture.intrinsic("Workspace", [
			"audience_looks": .list([.map(["name": .string("Studio Preview"), "uuid": .string("51BE9B25-AD9E-59DB-AAF3-57EC13FBD538")])]),
		])
		let macros = try Fixture.control("Macros", "move-before")
		let streams = try [macros, Fixture.presentation("continued-actions"), workspace, Fixture.control("Timers"), Fixture.control("ClearGroups"), Fixture.control("CommunicationDevices", "controls-native"), Fixture.control("Props", "controls-native")]
		let batch = try Fixture.manifest("move-entries")
		try #require(batch.operations.count == 10)
		try Fixture.withStore(streams) { store in
			let before = try store.read()
			let move = Op(documentID: macros.identity.documentID, edit: .entry(.transfer(.move(references: .restrict), source: nil, path: original + "/@" + clock, to: other, after: nil)))
			let invalid = try NativeBatchPreparation(batch: .init(operations: [batch.operations[0], move]), snapshot: before, collectIssues: true)
			#expect(invalid.issues.contains { $0.code == .invalidReference })
			let result = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
			try #require(result.issues.isEmpty, "\(result.issues)")
			#expect(result.outcomes[2].remapped.count == 4)
			#expect(result.outcomes[6].assigned["id"]?.uuidString == "F6F2057C-F7B4-555B-946B-A8F7D5F7A2FE")
			#expect(result.outcomes[7].remapped.count == 1)
			let receipts = try store.apply(batch)
			#expect(receipts.count == 2)
			let after = try store.read()
			let actual = try #require(after.streams.first { $0.identity.kind == "Macros" })
			#expect(try actual.decodedValue() == Fixture.control("Macros", "move-after").decodedValue())
			let index = try NativeWorkspaceReferences(snapshot: after)
			let consumers = index.links.filter { $0.targetID?.uuidString == clock && $0.source.stream.documentID == streams[1].identity.documentID }
			#expect(consumers.count == 2)
			#expect(consumers.allSatisfy { $0.parentID?.uuidString == "AABDF70E-6006-5A1A-A4E1-C4B933C73409" && $0.resolution == .resolved })
			let replay = try store.apply(batch).allSatisfy(\.alreadyApplied)
			#expect(replay)
			#expect(try store.read().revision == after.revision)
		}
	}

	@Test func detectsForeignHistoryAndTypesAndDuplicateIdentities() throws {
		let stream = try Fixture.control("Macros", "move-before")
		let path = original + "/@" + clock
		let other = try Fixture.control("Timers")
		let checkpoint = try other.verifiedDocument().stateFrontiers().encode()
		let snapshot = try Fixture.snapshot([stream, other, Fixture.control("Props", "controls-native")])
		let id = stream.identity.documentID
		let input = NativeEditValue.object(["uuid": .string(UUID().uuidString), "name": .string("Wrong identity")])
		for edit in try [
			NativeEntryEdit.transfer(.copy(id: UUID(), bindings: [:]), source: nil, path: path, to: "/root/macro_collections", after: nil),
			.transfer(.move(references: .restrict), source: nil, path: path, to: path + "/actions", after: nil),
			.restore(path: path, checkpoint: checkpoint, after: nil),
			.restore(path: path, checkpoint: stream.verifiedDocument().stateFrontiers().encode(), after: nil),
			.replace(path: path, value: input),
		] {
			let invalid = Op(documentID: id, edit: .entry(edit))
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([invalid], in: snapshot) }
		}
		let copy = UUID()
		let duplicate = Op(documentID: id, edit: .field(.duplicate(path: path, id: copy, after: nil)))
		let preview = try NativeBatchPreparation(batch: .init(operations: [duplicate]), snapshot: snapshot, collectIssues: true)
		try #require(preview.issues.isEmpty, "\(preview.issues)")
		#expect(preview.outcomes[0].remapped[clock] == copy)
		#expect(preview.outcomes[0].remapped.count == 3)
		let updated = preview.patches.reduce(snapshot) { $0.replacing($1) }
		let newPath = original + "/@" + copy.uuidString
		let move = Op(documentID: id, edit: .entry(.transfer(.move(references: .restrict), source: nil, path: newPath, to: original, after: nil)))
		let reordered = try NativeLocalWorkspaceWriter.prepare([move], in: updated).reduce(updated) { $0.replacing($1) }
		let final = try NativeWorkspaceTargets(snapshot: reordered, streamID: id)
		#expect(final.documents.first?.targets.first { $0.path == newPath }?.index == 2)
		#expect(try NativeLocalWorkspaceWriter.prepare([move], in: reordered).isEmpty)
	}

	@Test func replacesAndRestoresAnonymousLabelsWithoutResettingSiblings() throws {
		let label = Value.map(["text": .string("A")])
		let stream = try Fixture.intrinsic("Labels", ["labels": .list([label, label])])
		let snapshot = Fixture.snapshot([stream])
		let doc = try #require(try NativeWorkspaceTargets(snapshot: snapshot).documents.first)
		let first = try #require(doc.targets.first { $0.index == 0 }?.path)
		let second = try #require(doc.targets.first { $0.index == 1 }?.path)
		let checkpoint = try #require(doc.checkpoint.flatMap { Data(base64Encoded: $0) })
		let ops: [NativePresentationEdit] = [
			.field(.remove(path: second)),
			.entry(.replace(path: first, value: .object(["text": .string("B")]))),
			.entry(.restore(path: second, checkpoint: checkpoint, after: nil)),
		]
		let edits = ops.map { Op(documentID: stream.identity.documentID, edit: $0) }
		let after = try NativeLocalWorkspaceWriter.prepare(edits, in: snapshot).reduce(snapshot) { $0.replacing($1) }
		let entries = try NativeWorkspaceTargets(snapshot: after).documents[0].targets.filter { $0.index != nil }
		#expect(entries.map(\.name) == ["B", "A"])
		#expect(entries[0].path == first)
	}

	@Test func replacingOneOfTwoIdenticalClearTargetsKeepsTheOtherOccurrence() throws {
		let first = try Fixture.manifest("panorama").operations[6]
		let replacement = try Fixture.manifest("panorama-pins").operations[1]
		func target(_ layer: Int64, _ destination: Int64) -> Value {
			.map(["target_layer": .integer(layer), "content_destination": .integer(destination)])
		}
		let initial = [target(2, 0), target(4, 0), target(5, 1), target(7, 1)]
		let group = Value.map(["uuid": .string("E9C7AD3D-91A2-5E69-ADDD-0BC86CE925C5"), "name": .string("Relay Reset"), "layer_targets": .list(initial)])
		let clear = try Fixture.intrinsic("ClearGroups", id: first.key.documentID, ["groups": .list([group])])
		let before = Fixture.snapshot([clear])
		let edits = try NativeLocalWorkspaceWriter.prepare([first, replacement], in: before)
		let after = edits.reduce(before) { $0.replacing($1) }
		let root = try after.streams[0].decodedValue().object(at: "/").required("root", at: "/").object(at: "/")
		let saved = try root.required("groups", at: "/").array(at: "/")[0].object(at: "/")
		#expect(saved["layer_targets"] == .list([target(6, 0)] + initial))
	}

	@Test func reordersRestoresAndCopiesAtomicOccurrences() throws {
		let event = UUID()
		let path = "/root/events/@" + event.uuidString + "/recurrence_days"
		let stream = try Fixture.intrinsic("Calendar", ["events": .list([.map(["uuid": .string(event.uuidString), "recurrence_days": .list([.integer(1), .integer(3), .integer(1)])])])])
		let snapshot = Fixture.snapshot([stream])
		let doc = try #require(try NativeWorkspaceTargets(snapshot: snapshot).documents.first)
		let days = doc.targets.filter { $0.parent == path }
		try #require(days.count == 3)
		#expect(days[0].path != days[2].path)
		let checkpoint = try #require(doc.checkpoint.flatMap { Data(base64Encoded: $0) })
		let edits: [NativePresentationEdit] = [
			.field(.remove(path: days[2].path)),
			.entry(.transfer(.move(references: .restrict), source: nil, path: days[0].path, to: path, after: nil)),
			.entry(.restore(path: days[2].path, checkpoint: checkpoint, after: nil)),
			.entry(.replace(path: days[0].path, value: .integer(4))),
			.entry(.transfer(.copy(id: UUID(), bindings: [:]), source: nil, path: days[1].path, to: path, after: nil)),
		]
		let operations = edits.map { Op(documentID: stream.identity.documentID, edit: $0) }
		let after = try NativeLocalWorkspaceWriter.prepare(operations, in: snapshot).reduce(snapshot) { $0.replacing($1) }
		let result = try NativeDocumentTraversal.resolve(path, in: after.streams[0].verifiedDocument(), identity: stream.identity)
		#expect(result.value == .list([.integer(3), .integer(4), .integer(1), .integer(3)]))
	}
}
