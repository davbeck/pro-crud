import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native field acceptance evidence")
struct NativeEditingTrialTests {
	typealias Trial = NativeEditingTrial
	typealias Fixture = NativeEditingFixture

	func stream(_ name: String) throws -> Trial.Stream {
		let source = try Fixture.presentation(name)
		return try .init(identity: source.identity, value: source.decodedValue())
	}

	@Test func typedChangesCountOnlyOnAnExactNativeReadback() throws {
		let before = try stream("canvas-native")
		let applied = try stream("wide-studio")
		let saved = try stream("wide-native")
		let analyzer = try Trial()
		let report = try analyzer.compare(before: [before], applied: [applied], saved: [saved], targets: [before.identity.key])
		let unchanged = try analyzer.compare(before: [applied], applied: [applied], saved: [saved], targets: [before.identity.key])
		#expect(unchanged.retained.isEmpty)
		#expect(unchanged.unchangedStreams == ["Presentation"])
		let verified = try #require(report.retained["Presentation"])
		let changed = try #require(report.changedAgain["Presentation"])
		#expect(verified.contains("/root/ccli/artwork"))
		#expect(verified.contains("/root/ccli/display"))
		#expect(!verified.contains("/root/ccli/publisher"))
		#expect(changed.contains("/root/ccli/publisher"))
		#expect(!verified.contains("/root/ccli"))
		#expect(!verified.contains("/root/cues"))
		#expect(!verified.contains("/root/cues/*/actions"))
		let data = try JSONEncoder().encode(report)
		let output = String(decoding: data, as: UTF8.self)
		#expect(!output.contains("Cedar") && !output.contains(before.identity.documentID.uuidString))
	}

	@Test func missingOrRepeatedScopesNeverMasqueradeAsNewContent() throws {
		let source = try stream("canvas-before")
		let key = source.identity.key
		let analyzer = try Trial()
		for (old, applied, saved) in [([], [source], [source]), ([source], [source, source], [source]), ([source], [source], [])] {
			#expect(throws: NativeEditIssue.self) { try analyzer.compare(before: old, applied: applied, saved: saved, targets: [key]) }
		}
		let report = try analyzer.compare(before: [], applied: [source], saved: [source], targets: [key], created: [key])
		let fields = try #require(report.retained["Presentation"])
		#expect(fields.contains("/root/ccli/song_title"))
		#expect(!fields.contains("/root/ccli/artwork"))
		#expect(!fields.contains("/root/uuid"))
		#expect(!fields.contains("/root/background/Fill/gradient"))
		#expect(!fields.contains("/root/timeline/timecode_offset"))
	}

	@Test func movingAnonymousRowsDoesNotCertifyTheirProperties() throws {
		let id = UUID()
		func labels(_ items: [String]) throws -> Trial.Stream {
			let values = items.map { NativeWorkspaceValue.map(["text": .string($0), "color": .null]) }
			let source = try Fixture.intrinsic("Labels", id: id, ["labels": .list(values)])
			return try .init(identity: source.identity, value: source.decodedValue())
		}
		let first = try labels(["One", "Two"]), next = try labels(["Two", "One"])
		let report = try Trial().compare(before: [first], applied: [next], saved: [next], targets: [first.identity.key])
		#expect(report.retained["Labels"] == ["/root/labels"])
		let repeated = try labels(["One", "One", "Two"]), replaced = try labels(["One", "Two", "Two"])
		let replacement = try Trial().compare(before: [repeated], applied: [replaced], saved: [replaced], targets: [repeated.identity.key])
		#expect(replacement.retained.isEmpty)
	}
}
