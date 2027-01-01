import Foundation
import Testing
@testable import ProCRUDCore

@Suite("ProPresenter MIDI Map and DMX Base Address for this Mac")
struct NativeDeviceMappingTests {
	typealias Fixture = NativeEditingFixture
	typealias Batch = NativeDeviceMappings
	typealias State = Batch.State
	typealias Step = Batch.Operation
	let timer = "selectByIndex._resetTimer"

	func control() throws -> State {
		try .init(midiMapping: JSONDecoder().decode([String: Int].self, from: Fixture.read("midi-sections.json")), dmxBaseAddress: 21)
	}

	@Test func sectionFillMatchesNativeIncludingOverlappingFormsAndLogoSlot() throws {
		let before = State()
		let global = try Batch(batchID: UUID(), revision: before.revision, operations: [.init(.fill, note: 1)]).prepare(before).0
		#expect(global.notes.count == 33)
		#expect(global.notes[timer] == 28)
		#expect(global.notes["clearCommands._announcements"] == 31)
		let batch = try Batch(batchID: UUID(), revision: global.revision, operations: [.init(.sections), .init(.dmx, address: 21)])
		let (result, changes) = try batch.prepare(global)
		#expect(try result == control())
		#expect(changes.count == 2)
		#expect(result.notes["clearCommands._bailToLogo"] == 8)
		#expect(result.notes["clearCommands._audio"] == result.notes["videoControls._goToBeginning"])
		let reset = try Batch(batchID: UUID(), revision: result.revision, operations: [.init(.clear), .init(.resetDMX)])
		#expect(try reset.prepare(result).0 == before)
	}

	@Test func validatesNativeRangesStrictFieldsAndUnrecognizedMappings() throws {
		let original = State(midiMapping: ["future._other": 99])
		let revision = try original.revision
		let operations: [Step] = [.init(.fill, note: 96), .init(.note, command: "unknown", note: 2), .init(.dmx, address: 0), .init(.dmx, address: 496), .init(.note, command: timer, note: 128), .init(.note, command: timer, note: -1), .init(.clear), .init(.sections), .init(.resetDMX, address: 3)]
		for op in operations {
			let batch = Batch(batchID: UUID(), revision: revision, operations: [op])
			#expect(throws: (any Error).self) { try batch.prepare(original) }
		}
		let valid = Batch(batchID: UUID(), revision: revision, operations: [.init(.fill, note: 95), .init(.dmx, address: 495)])
		let outcome = try valid.prepare(original).0
		#expect(outcome.notes["future._other"] == 99)
		#expect(outcome.notes["selectByIndex._selectPropCollection"] == 127)
		let input = try String(decoding: Fixture.read("mapping-check.json"), as: UTF8.self)
		for malformed in [input.replacingOccurrences(of: "\"op\":", with: "\"other\":1,\"op\":"), input.replacingOccurrences(of: "\"version\": 1", with: "\"version\": 2"), input.replacingOccurrences(of: "\"address\": 39", with: "\"address\": true")] {
			#expect(throws: (any Error).self) { try Batch(data: Data(malformed.utf8)) }
		}
	}

	@Test func publicationResumesAfterInterruptAndReceiptsSurviveFurtherChanges() throws {
		enum Stop: Error { case interrupted }
		let seed = try control()
		let batch = try Batch(data: Fixture.read("mapping-check.json"))
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { fixture in
			var state = seed, writes = 0
			let store = NativeDeviceMappingStore(support: fixture.root.resolvingSymlinksInPath(), read: { state }, write: { before, result in
				#expect(state == before)
				state = result
				writes += 1
				throw Stop.interrupted
			}, requireClosed: {})
			let dry = try batch.run(store: store, dryRun: true)
			#expect(dry.dryRun && dry.changed && !dry.replayed)
			#expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("pro-crud").path))
			#expect(state == seed)
			#expect(dry.after.notes[timer] == 71)
			#expect(throws: Stop.self) { try batch.run(store: store) }
			#expect(state.baseAddress == 39)
			#expect(state.notes[timer] == 71)
			let restored = try batch.run(store: store)
			#expect(restored.replayed && !restored.changed)
			state.dmxBaseAddress = 81
			#expect(try batch.run(store: store).replayed)
			#expect(writes == 1 && state.baseAddress == 81)
			let reuse = Batch(batchID: batch.batchID, revision: batch.revision, operations: [.init(.resetDMX)])
			#expect(throws: NativeWriteError.operationCollision(batch.batchID)) { try reuse.run(store: store) }
			let stale = Batch(batchID: UUID(), revision: batch.revision, operations: batch.operations)
			#expect(throws: NativeEditIssue.self) { try stale.run(store: store) }
		}
	}

	@Test func detectsChangesAndRunningWritersDuringPublication() throws {
		let batch = try Batch(data: Fixture.read("mapping-check.json"))
		let original = try control()
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { fixture in
			var state = original, checks = 0
			var store = NativeDeviceMappingStore(support: fixture.root.resolvingSymlinksInPath(), read: { state }, write: { _, _ in Issue.record("Unexpected preference write") }, requireClosed: {
				checks += 1
				if checks == 2 {
					state.dmxBaseAddress = 4
				}
			})
			#expect(throws: NativeEditIssue.self) { try batch.run(store: store) }
			#expect(throws: NativeEditIssue.self) { try batch.run(store: store) }
			state = original
			store.requireClosed = { throw NativeWriteError.activeWriters(["ProPresenter"]) }
			#expect(throws: NativeWriteError.self) { try batch.run(store: store) }
			#expect(state == original)
		}
	}
}
