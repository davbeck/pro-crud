import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native cross-owner slide editing")
struct NativeRelayEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue

	func id(_ value: String) throws -> UUID {
		try #require(UUID(uuidString: value))
	}

	func initial(extra: [NativeWorkspaceStream] = []) throws -> NativeWorkspaceDraft {
		let catalog = try Fixture.catalog()
		let workspace = try id("2301E198-02CB-567A-9B93-4473E97EF0C2")
		let screen = try NativeScreenConfiguration(screen: id("76DF51A3-11ED-5E71-ABB9-23DDFBD54B09"), name: "Screen", role: .audience, size: .init(width: 1920, height: 1080))
		let shared = try Fixture.intrinsic("Workspace", id: workspace, [
			"cloud_output_screens": .list([screen.shared]), "audience_looks": .list([]), "masks": .list([]),
			"cloud_video_inputs": .list([]), "cloud_audio_inputs": .list([]), "record_settings": .map(["presets": .list([])]),
		])
		let client = try Fixture.intrinsic("Workspace", id: workspace, scope: .client, [
			"video_inputs": .list([]), "audio_inputs": .list([]), "pro_screens": .list([]), "stage_layout_mappings": .list([]),
			"record_settings": .map(["presets": .list([])]),
		])
		let stage = try Fixture.intrinsic("Stage", id: id("2BE86066-5D58-543A-BD94-7230FD03F6AA"), ["layouts": .list([])])
		let props = try Fixture.intrinsic("Props", id: id("5FF6B679-445B-5BA8-A6E2-E4CDE809A7A2"), ["prop_collections": .list([])])
		let ccli = try Fixture.history("copyright-before", kind: "Ccli", id: id("AC633368-C2DD-5B08-97D8-AAB51A62275E"))
		let timerID = try id("A2C63259-C4FB-5887-81D0-01C1147479F1")
		let timers = try Fixture.intrinsic("Timers", id: timerID, ["timers": .list([])])
		let settings = try Fixture.intrinsic("Timers", id: timerID, scope: .client, ["timers": .list([])])
		var draft = try NativeWorkspaceDraft(Fixture.snapshot([catalog, shared, client, stage, props, ccli, timers, settings, Fixture.presentation("atlas-next"), Fixture.presentation("relay-studio")] + extra))
		try draft.apply(.init(documentID: catalog.identity.documentID, edit: .catalog(.addLibrary(path: "Default", folder: false, after: nil))))
		for operation in try Fixture.manifest("atlas-verse").operations.prefix(4) {
			try draft.apply(operation)
		}
		return draft
	}

	func relay(extra: [NativeWorkspaceStream] = []) throws -> NativeWorkspaceDraft {
		var draft = try initial(extra: extra)
		for name in ["inputs", "data", "graphics", "media", "stage", "theme", "props", "mask", "ccli"] {
			let batch = try Fixture.manifest("relay-" + name)
			try #require(batch.issues.isEmpty)
			for (index, operation) in batch.operations.enumerated() {
				do {
					try draft.apply(operation)
				} catch {
					Issue.record(error, "relay-\(name) operation \(index)")
					throw error
				}
			}
		}
		return draft
	}

	@Test func copiedObjectsKeepAllLinkKindsAndRebindTheirMedia() throws {
		let draft = try relay()
		let control = try Fixture.presentation("relay-saved")
		let target = try draft.stream(control.identity.key)
		try compareNativeSave(target, control)
		let owners = draft.current.streams.filter { stream in
			stream.identity.scope == .shared && (stream.identity.kind != "Presentation" || stream.identity.key == target.identity.key)
				&& ["Presentation", "Theme", "Props", "Workspace", "Stage", "Ccli"].contains(stream.identity.kind)
		}
		#expect(owners.count == 6)
		var identities = Set<UUID>()
		for stream in owners {
			let kind = stream.identity.kind
			let previousCount = identities.count
			let document = try stream.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document)
			var linkKinds = Set<String>()
			var count = 0
			try traversal.visit(stream.decodedValue()) { node in
				guard let value = node.value, !node.collection else { return }
				switch node.message {
				case NativeDataLinkCatalog.type:
					if case let .map(fields) = value {
						for field in fields.values {
							if case let .map(members) = field, case let .string(tag) = members["__tag"] {
								linkKinds.insert(tag)
							}
						}
					}
				case "rv.data.Slide.Element": count += 1
				case "rv.data.Media":
					let occurrence = try #require(value.nativeID)
					#expect(identities.insert(occurrence).inserted)
				default: break
				}
			}
			#expect(traversal.unknown.isEmpty)
			let hasActions = ["Presentation", "Theme", "Ccli"].contains(kind)
			#expect(identities.count - previousCount == (hasActions ? 23 : 17), "\(kind)")
			#expect(try linkKinds == Set(NativeDataLinkCatalog().entries.map(\.kind.rawValue)), "\(kind)")
			#expect(count == (["Theme", "Ccli"].contains(kind) ? 78 : 77), "\(kind)")
		}
		#expect(identities.count == 120)
	}

	func compareNativeSave(_ target: NativeWorkspaceStream, _ control: NativeWorkspaceStream) throws {
		func cues(_ stream: NativeWorkspaceStream) throws -> Value {
			try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root").required("cues", at: "/root")
		}
		let changes = try NativeEditChange.compare(cues(target).ignoringRTFWriterVersion, cues(control).ignoringRTFWriterVersion)
		let changed = changes.map { $0.path.split(separator: "/").suffix(2).joined(separator: "/") }
		#expect(changed.count == 19, "\(changed.prefix(25))")
		#expect(changed.filter { $0 == "element/text" }.count == 15)
		func check(_ path: String, _ before: NativeEditValue, _ after: NativeEditValue) throws {
			let matches = changes.filter { $0.path.hasSuffix("/" + path) }
			let change = try #require(matches.first)
			#expect(matches.count == 1)
			#expect(change.before == before)
			#expect(change.after == after)
		}
		try check("origin/x", .number(1316), .number(1317))
		try check("metadata/artist", .string("Studio"), .null)
		try check("metadata/color_format", .integer(2), .integer(1))
		try check("metadata/format", .string("mp4"), .string("h264"))
	}
}
