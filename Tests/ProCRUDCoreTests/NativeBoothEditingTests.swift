import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native media locations and production controls")
struct NativeBoothEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue

	func booth() throws -> NativeWorkspaceDraft {
		let messages = try #require(UUID(uuidString: "E03F32FA-2768-57A0-B38D-F92F98CBE392"))
		let lists = NativePlaylistContentTests()
		let sources = try [
			Fixture.history("natives-Messages", kind: "Messages", id: messages),
			Fixture.history("natives-Messages-client", kind: "Messages", id: messages, scope: .client),
			Fixture.control("Macros", "controls-before"), Fixture.control("ClearGroups", "controls-before"),
			Fixture.control("Calendar", "controls-before"), Fixture.control("CommunicationDevices", "controls-before"),
			Fixture.control("CommunicationDevices", "controls-before", scope: .client),
			lists.sample("before-plays", "Library"), lists.sample("before-plays", "Audio"),
			lists.sample("before-plays", "Media"), lists.sample("before-plays", "Templates"),
		]
		var draft = try NativeRelayEditingTests().relay(extra: sources)
		for name in ["tour", "tour-shared", "booth-doors", "booth-desk", "booth-devices", "booth-stage", "booth-lists", "booth-record", "booth-actions"] {
			let batch = try Fixture.manifest(name)
			try #require(batch.issues.isEmpty)
			for (index, operation) in batch.operations.enumerated() {
				do { try draft.apply(operation) }
				catch {
					Issue.record(error, "\(name) operation \(index)")
					throw error
				}
			}
		}
		return draft
	}

	@Test func disconnectedDevicesAndDisabledActionsMatchTheNativeSave() throws {
		let draft = try booth()
		let control = try Fixture.presentation("booth-conductor")
		let target = try draft.stream(control.identity.key)
		let diff = try NativeEditChange.compare(target.decodedValue().ignoringRTFWriterVersion, control.decodedValue().ignoringRTFWriterVersion)
		// The control has its own Loro tree peer. The copied prop also went
		// through the first Relay save before it was copied into this cue.
		let placements = diff.filter { $0.path.hasPrefix("/root/cue_group_placements/") }
		#expect(placements.count == 3)
		#expect(placements.allSatisfy { $0.path.hasSuffix("/id") || $0.path.hasSuffix("/parent") })
		let prop = diff.filter { $0.path.contains("/Slide/prop/") }
		#expect(prop.count == 8)
		#expect(prop.filter { $0.path.hasSuffix("/element/text") }.count == 5)
		#expect(prop.first { $0.path.hasSuffix("/metadata/color_format") }?.after == .integer(1))
		#expect(prop.first { $0.path.hasSuffix("/metadata/artist") }?.after == .null)
		#expect(prop.first { $0.path.hasSuffix("/metadata/format") }?.after == .string("h264"))
		#expect(diff.count == placements.count + prop.count + 2)
		#expect(diff.first?.path == "/root/background")
		let nudge = try #require(diff.first { $0.path.hasSuffix("/origin/y") })
		#expect(nudge.before == .number(130))
		#expect(nudge.after == .number(131))
		let start = try #require(try Fixture.manifest("booth-actions").operations.first)
		guard case let .catalog(.createPresentation(_, _, _, _, content, _)) = start.edit else { Issue.record("Expected a new Presentation"); return }
		let path = "/root/cues/@\(content.cue.uuidString)/actions"
		let actions = try NativeDocumentTraversal.resolve(path, in: target.verifiedDocument(), identity: target.identity)
		let entries = try #require(actions.value).array(at: path)
		#expect(entries.count == 28)
		#expect(try entries.dropFirst().allSatisfy { try $0.object(at: path)["isEnabled"] == .boolean(false) })
	}
}
