import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native selector discovery")
struct NativeWorkspaceTargetTests {
	typealias Fixture = NativeEditingFixture
	typealias Targets = NativeWorkspaceTargets

	@Test func operationFiltersIncludeTypedTargetsAndPreserveOccurrencePaths() throws {
		let snapshot = try Fixture.snapshot(Fixture.favorites())
		let listing = try Targets(snapshot: snapshot)
		let all = listing.documents.flatMap(\.targets)
		#expect(all.contains { $0.type == "rv.data.Action.MediaType" && $0.operations.contains("set-playback-marker") })
		#expect(all.contains { $0.type == "rv.data.Media.DrawingProperties" && $0.operations.contains("save-preset") })
		let filtered = try Targets(snapshot: snapshot, operation: .setPlaybackMarker, message: "Action.MediaType")
		#expect(filtered.revision == listing.revision)
		#expect(filtered.documents.count == 2)
		let markers = filtered.documents.flatMap(\.targets)
		#expect(markers.allSatisfy { $0.type == "rv.data.Action.MediaType" && !$0.collection })
		#expect(markers.map(\.path) == all.filter { $0.operations.contains("set-playback-marker") }.map(\.path))
		let notes = try Targets(snapshot: snapshot, operation: .setActionNotes)
		#expect(notes.documents.flatMap(\.targets).map(\.type) == ["rv.data.Action"])
		let unlinks = try Targets(snapshot: snapshot, operation: .unlinkPreset)
		#expect(unlinks.documents.flatMap(\.targets).count == 2)
		#expect(!unlinks.documents.contains { $0.identity.kind == "Transition" })
		let chains = try Targets(snapshot: snapshot, operation: .setMediaEffects, message: "rv.data.Effect.Preset")
		#expect(chains.documents.flatMap(\.targets).map(\.path) == ["/root"])
		#expect(throws: (any Error).self) { try Targets(snapshot: snapshot, message: "NotAPresenterType") }
	}

	@Test func absentOptionalAndProtectedChildrenHaveDistinctOperations() throws {
		let initial = try Fixture.snapshot([Fixture.motion("pre-fx")])
		let options = try Targets(snapshot: initial, operation: .setTransition)
		let transitions = options.documents.flatMap(\.targets)
		#expect(transitions.contains { $0.path == "/root/transition" && $0.operations.contains("apply-preset") && !$0.operations.contains("unlink-preset") })
		let all = try Targets(snapshot: initial, fields: true).documents.flatMap(\.targets)
		let source = try #require(all.first { $0.path.hasSuffix("/TypeProperties/video/file/local_url") })
		#expect(source.restriction != nil)
		#expect(source.operations.isEmpty)
		let links = try Targets(snapshot: initial, operation: .setResourceUrl)
		#expect(links.documents.flatMap(\.targets).contains { $0.path == "/root/chord_chart" })
		#expect(!links.documents.flatMap(\.targets).contains { $0.path == source.path })
	}
}
