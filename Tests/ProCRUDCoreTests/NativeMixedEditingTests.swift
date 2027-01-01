import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native library, playlist, media and arrangement transactions")
struct NativeMixedEditingTests {
	typealias Fixture = NativeEditingFixture
	let path = "Studio Collection/Studio Trials/Studio Orbit"
	let id = "B99C026B-C03F-5167-B5EB-02C60D0061C7"

	@Test func moveAndRelinkInTheSameBatchThenConsolidateTwoChartConsumers() throws {
		let batch = try Fixture.manifest("orbit")
		let seed = try Fixture.catalog()
		let catalog = try Fixture.stream(seed.verifiedDocument(), kind: "LibraryData", id: #require(batch.operations.first?.documentID))
		let tree = try Fixture.history("plays-PlaylistLibrary", kind: "PlaylistLibrary", id: #require(UUID(uuidString: "F1D34FE9-54BC-5CCE-AA9B-975968DEAEAE")))
		try Fixture.withStore([catalog, tree]) { store in
			let before = try store.read()
			let result = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
			#expect(result.issues.isEmpty)
			#expect(result.patches.count == 4)
			#expect(result.outcomes.count == 31)
			#expect(try store.read().streams.map(\.identity) == before.streams.map(\.identity))
			for name in ["orbit", "charts", "clean-charts", "return-chart"] {
				let commands = try Fixture.manifest(name)
				let applied = try store.apply(commands)
				#expect(!applied.isEmpty)
				#expect(applied.map(\.alreadyApplied) == Array(repeating: false, count: applied.count))
				let replay = try store.apply(commands)
				#expect(replay.map(\.alreadyApplied) == Array(repeating: true, count: applied.count))
			}
			let saved = try store.read()
			let graph = try NativeWorkspaceReferences(snapshot: saved)
			let presentation = try #require(saved.streams.first { $0.identity.corePath == path })
			let layout = try presentation.presentationLayout()
			#expect(layout.arrangements.map(\.name) == ["Short", "Full Set", "Spare"])
			#expect(layout.groups.map(\.name) == ["Intro", "Middle"])
			let ids = try layout.orderedCueIDs()
			#expect(ids.count == 4)
			let arrangement = try #require(layout.selectedArrangementID)
			#expect(try layout.orderedCueIDs(arrangement: arrangement) == ids + ids.prefix(1))
			#expect(try presentation.protobufProjection().presentation().notes == "Operator copy · first and last section match")
			#expect(graph.links.contains { $0.source.stream == tree.identity.key && $0.targetPath == path && $0.resolution == .resolved })
			let chart = "Media/Charts/Studio Orbit.pdf"
			let links = graph.links.filter { $0.targetPath == chart }
			#expect(links.count == 2)
			#expect(links.allSatisfy { $0.source.stream == presentation.identity.key })
			for file in [chart, "Media/Charts/Archived.pdf"] {
				#expect(try Data(contentsOf: store.root.appendingPathComponent(file)) == Fixture.read("Studio Orbit.pdf"))
			}
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent("Media/Charts/Sample.pdf").path))
		}
	}

	@Test func continuedNativeEditsRetainNotesPlacementHistoryAndChartReferences() throws {
		let linked = try Fixture.presentation("orbit-linked")
		let native = try Fixture.presentation("orbit-native")
		let continued = try Fixture.presentation("orbit-continued")
		let one = try linked.verifiedDocument(), two = try native.verifiedDocument()
		#expect(two.oplogVv().includesVv(other: one.oplogVv()))
		let changes = try NativeEditChange.compare(linked.decodedValue(), native.decodedValue())
		let label = "/root/cues/672B913F-C283-5225-8A06-BA5DBB12324C/actions/@B3FE7DAA-5D38-512B-9747-3DE6BD026368/label/text"
		#expect(Set(changes.map(\.path)) == ["/root/notes", "/root/background", label])
		#expect(changes.first { $0.path == label }?.after == .string("Sky cue"))
		let removal = try Fixture.manifest("orbit-remove")
		let operations = removal.operations.filter { $0.documentID.uuidString == id }
		#expect(operations.count == 4)
		let draft = try NativeBatchPreparation(batch: .init(operations: operations), snapshot: Fixture.snapshot([native]), collectIssues: true)
		#expect(draft.issues.isEmpty)
		let result = try #require(draft.patches.first?.stream(replacing: native))
		let before = try result.presentationLayout(), after = try continued.presentationLayout()
		#expect(after.arrangements.map(\.name) == ["Short", "Full Set"])
		#expect(try after.orderedCueIDs(arrangement: after.selectedArrangementID) == before.orderedCueIDs(arrangement: before.selectedArrangementID))
		#expect(try continued.verifiedDocument().oplogVv().includesVv(other: two.oplogVv()))
		let final = try NativeEditChange.compare(result.decodedValue(), continued.decodedValue())
		#expect(final.count == 1)
		#expect(final.first?.path.hasSuffix("/label/text") == true)
		#expect(try continued.protobufProjection().presentation().notes == "Operator copy · continued in ProPresenter")
	}
}
