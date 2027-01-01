import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native video streams and linked audio")
struct NativeStreamMediaTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue

	func value(_ path: String, in stream: NativeWorkspaceStream) throws -> Value {
		try #require(NativeDocumentTraversal.resolve(path, in: stream.verifiedDocument(), identity: stream.identity).value)
	}

	@Test func videoStreamMatchesTheNativeMediaBinWithoutOpeningTheNetwork() throws {
		let id = try #require(UUID(uuidString: "7AB0161C-0FA5-51EE-AA34-23FE0B2C3AAF"))
		let stream = try Fixture.history("stream-playlist", kind: "PlaylistMedia", id: id)
		let document = try stream.verifiedDocument()
		var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document)
		var actions: [NativeNode] = []
		try traversal.visit(stream.decodedValue()) { node in
			if node.message == "rv.data.Action", !node.collection {
				actions.append(node)
			}
		}
		let action = try #require(actions.first)
		let list = try #require(action.parent)
		let name = try #require(action.name)
		let actionID = try #require(action.id)
		let occurrence = try #require(UUID(uuidString: "FFD519AA-DE67-4219-86E7-26E97A9462AE"))
		let asset = try #require(UUID(uuidString: "F5E630C6-63E2-460F-A619-E6E41D47E202"))
		let element = action.path + "/ActionTypeData/media/element"
		var draft = NativeWorkspaceDraft(Fixture.snapshot([stream]))
		try draft.apply(.init(documentID: id, edit: .field(.remove(path: action.path))))
		let source = NativeMediaSource.hls("http://127.0.0.1:61541/native/stream.m3u8")
		try draft.apply(.init(documentID: id, edit: .resource(.addMediaAction(path: list, action: actionID, occurrence: occurrence, role: .media, name: name, source: source, asset: asset, after: nil))))
		let settings = NativeEditValue.object(["transport": .object(["end_point": .number(6)]), "video": .object(["frame_rate": .number(30)])])
		try draft.apply(.init(documentID: id, edit: .playback(.settings(path: element, changes: settings))))
		#expect(draft.files.isEmpty)
		let rebuilt = try value(action.path, in: draft.stream(stream.identity.key))
		#expect(NativeEditChange.compare(action.value, rebuilt).map(\.path).isEmpty)
	}

	@Test func audioFromTheNativeShapePickerReusesAManagedAsset() throws {
		let catalog = try Fixture.catalog()
		var draft = NativeWorkspaceDraft(Fixture.snapshot([catalog]))
		try draft.apply(.init(documentID: catalog.identity.documentID, edit: .catalog(.addLibrary(path: "Default", folder: false, after: nil))))
		let batch = try Fixture.manifest("stream")
		try #require(batch.issues.isEmpty)
		for operation in batch.operations {
			try draft.apply(operation)
		}
		let control = try Fixture.presentation("stream-saved")
		let id = control.identity.documentID
		let initial = try draft.stream(control.identity.key)
		let streamSources = try NativeMediaInventory(snapshot: draft.current).occurrences
		#expect(streamSources.count == 4)
		#expect(streamSources.allSatisfy { $0.state == .remoteSource })
		#expect(draft.files.isEmpty)
		guard case let .resource(.setMedia(fill, _, _, _, _)) = batch.operations[6].edit else { throw NativeWriteError.invalidBatch }
		let path = fill + "/FillType/media"
		let expected = try value(path, in: control)
		let occurrence = try #require(expected.nativeID)
		let asset = try expected.object(at: path).required("asset_id", at: path).uuid(at: path)
		let input = try NativeFileInput(url: Fixture.root.appendingPathComponent("Quiet Tone.m4a"))
		let source = NativeMediaSource.file(input, destination: "Media/Assets/Relay Recording.m4a")
		let edit = NativeResourceEdit.setMedia(path: fill, source: source, occurrence: occurrence, asset: asset, keepSettings: false)
		try draft.apply(.init(documentID: id, edit: .resource(edit)))
		let updated = try draft.stream(control.identity.key)
		#expect(draft.files.count == 1)
		#expect(try value(path, in: initial) != expected)
		let authored = try value(path, in: updated)
		#expect(NativeEditChange.compare(expected, authored).map(\.path).isEmpty)
		let changes = try NativeEditChange.compare(control.decodedValue().ignoringRTFWriterVersion, updated.decodedValue().ignoringRTFWriterVersion).map(\.path).filter { $0.hasPrefix("/root/cues/") }
		#expect(changes.count == 2 && changes.allSatisfy { $0.hasSuffix("/element/text") })
	}
}
