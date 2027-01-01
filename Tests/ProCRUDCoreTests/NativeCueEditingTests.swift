import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native cue and Master placement lifecycle")
struct NativeCueEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation

	@Test func authorsTheExactNativeTrialSequenceAndRetainsOrdersAfterARealSave() throws {
		let batch = try NativeEditBatch(data: Fixture.read("structure.json"), relativeTo: Fixture.root)
		#expect(try batch.validated().count == 17)
		let source = try Fixture.snapshot([NativeWorkspaceSeed.initialLibrary()])
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: source, collectIssues: true)
		#expect(prepared.issues.isEmpty)
		#expect(prepared.patches.count == 3)
		#expect(prepared.outcomes[4].remapped.count == 9)
		#expect(prepared.outcomes[6].remapped.count == 4)
		let master = try Fixture.presentation("master")
		let reopened = try Fixture.presentation("master-continued")
		let created = try #require(prepared.patches.first(where: { $0.identity.kind == "Presentation" })?.stream(replacing: nil))
		let first = try created.presentationLayout(), original = try master.presentationLayout(), after = try reopened.presentationLayout()
		#expect(first.master == original.master)
		#expect(first.master.last?.kind == .cue)
		#expect(first.groups.map(\.name) == ["Verse", "Reprise", "Bridge"])
		#expect(first.groups.map(\.cueIDs) == original.groups.map(\.cueIDs))
		#expect(first.arrangements == original.arrangements)
		#expect(first.arrangements.first?.groupIDs == Array(first.groups.prefix(2)).map(\.id) + Array(first.groups.prefix(2)).map(\.id))
		#expect(after.groups.map(\.name) == ["Verse", "Reprise", "Bridge", "Recovered"])
		#expect(after.groups.last?.cueIDs.first == first.master.last?.id)
		#expect(try first.orderedCueIDs() == after.orderedCueIDs())
		#expect(try after.orderedCueIDs(arrangement: after.selectedArrangementID).count == 8)
		#expect(try reopened.verifiedDocument().oplogVv().includesVv(other: master.verifiedDocument().oplogVv()))
		let native = try Rv_Data_Presentation(serializedBytes: Fixture.read("First Light.pro"))
		let projection = try reopened.protobufProjection().presentation()
		#expect(native.ccli.songTitle == "First Light continued in 22.2")
		#expect(native.ccli == projection.ccli)
		// The exported cue array is unordered. cueGroups supplies Master order.
		#expect(native.cues.map(\.uuid.string).sorted() == projection.cues.map(\.uuid.string).sorted())
		#expect(try native.cueGroups.flatMap(\.cueIdentifiers).map(\.string) == after.orderedCueIDs().map(\.uuidString))
		#expect(native.cueGroups.map(\.cueIdentifiers) == projection.cueGroups.map(\.cueIdentifiers))
	}

	@Test func ungroupedNativeActionsCanReceiveTextAndNotesBeforeNativeRecovery() throws {
		let source = try Fixture.presentation("master")
		let layout = try source.presentationLayout()
		let cue = try #require(layout.master.last?.id)
		let ids = NativeSlideIdentities(namespace: cue)
		let edits: [NativePresentationEdit] = [
			.slideText(actionID: ids.action, elementID: ids.element, content: .text("Evening")),
			.slideNotes(actionID: ids.action, content: .text("Fade to black")),
		]
		let patch = try #require(try NativeLocalPatch.prepare(stream: source, edits: edits))
		let result = try #require(patch.stream(replacing: source))
		#expect(try NativeLocalPatch.prepare(stream: result, edits: edits) == nil)
		#expect(try result.presentationLayout().master == layout.master)
	}

	@Test func splitSupportsANativeBlankTemplateAndMovesWithoutChangingIdentity() throws {
		let source = try Fixture.presentation()
		let first = try #require(source.presentationLayout().groups.first)
		let initial = try #require(first.cueIDs.first)
		let second = UUID(), group = UUID()
		let patch = try #require(try NativeLocalPatch.prepare(stream: source, edits: [
			.structure(.copyCue(source: initial, id: second, group: first.id, after: initial)),
			.splitCueGroup(startingAt: second, newID: group, template: first.id, name: "Chorus"),
			.structure(.moveGroup(id: group, after: nil)),
		]))
		let moved = try #require(patch.stream(replacing: source))
		#expect(try moved.presentationLayout().groups.map(\.id) == [group, first.id])
		#expect(try moved.presentationLayout().orderedCueIDs() == [second, initial])
		#expect(try NativeLocalPatch.prepare(stream: moved, edit: .structure(.moveGroup(id: group, after: nil))) == nil)
		#expect(throws: NativeSemanticError.self) { try NativeLocalPatch.prepare(stream: moved, edit: .structure(.placeCue(id: initial, group: first.id, after: second))) }
	}

	@Test func removingGroupsAndCuesRequiresExplicitReferencePolicies() throws {
		let source = try Fixture.presentation("master-continued")
		let layout = try source.presentationLayout()
		let first = try #require(layout.groups.first), cue = try #require(first.cueIDs.first)
		let event = NativeEditValue.object(["trigger_time": .number(5), "name": .string("Trigger"), "cue_id": .string(cue.uuidString)])
		let patch = try #require(try NativeLocalPatch.prepare(stream: source, edit: .field(.insert(path: "/root/timeline/cues_v2", value: event, after: nil))))
		let linked = try #require(patch.stream(replacing: source))
		func remove(_ groups: Bool, _ timeline: Bool) -> NativePresentationEdit {
			.structure(.removeGroup(id: first.id, deleteCues: true, unlinkArrangements: groups, unlinkTimeline: timeline))
		}
		#expect(throws: NativeEditIssue.self) { try NativeLocalPatch.prepare(stream: linked, edit: remove(false, true)) }
		#expect(throws: NativeEditIssue.self) { try NativeLocalPatch.prepare(stream: linked, edit: remove(true, false)) }
		let removed = try #require(try NativeLocalPatch.prepare(stream: linked, edit: remove(true, true))?.stream(replacing: linked))
		let updated = try removed.presentationLayout()
		#expect(updated.cues.count == 4)
		#expect(updated.arrangements.first?.groupIDs == [layout.groups[1].id, layout.groups[1].id])
		func timeline(_ stream: NativeWorkspaceStream) throws -> [NativeWorkspaceValue] {
			let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			return try root.required("timeline", at: "").object(at: "").required("cues_v2", at: "").array(at: "")
		}
		#expect(try timeline(linked).count == 1)
		#expect(try timeline(removed).isEmpty)
		#expect(try linked.presentationLayout().groups.count == 4)
	}
}
