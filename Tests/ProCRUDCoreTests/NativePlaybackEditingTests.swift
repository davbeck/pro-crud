import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native media inspector and playback markers")
struct NativePlaybackEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Operation = NativePresentationOperation

	func palette(_ name: String = "palette") throws -> NativeWorkspaceStream {
		let id = try #require(UUID(uuidString: "7AB0161C-0FA5-51EE-AA34-23FE0B2C3AAF"))
		return try Fixture.history(name + "-PlaylistMedia", kind: "PlaylistMedia", id: id)
	}

	func mediaPath() throws -> String {
		let batch = try Fixture.manifest("reel")
		guard case let .playback(.removeMarker(path, _)) = batch.operations.first?.edit else { throw NativeWriteError.invalidBatch }
		return path
	}

	func value(_ path: String, in stream: NativeWorkspaceStream) throws -> Value {
		let node = try NativeDocumentTraversal.resolve(path, in: stream.verifiedDocument(), identity: stream.identity)
		return try #require(node.value)
	}

	@Test func movingAMarkerPreservesItsActionAndMediaSettingsPreserveTheSource() throws {
		let original = try palette()
		let path = try mediaPath()
		let video = path + "/element/TypeProperties/video"
		try Fixture.withStore([original]) { store in
			let batch = try Fixture.manifest("reel")
			try #require(batch.issues.isEmpty)
			let receipts = try store.apply(batch)
			#expect(receipts.count == 1)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let updated = try #require(store.read().streams.first)
			let markers = try value(path + "/markers", in: updated).array(at: path).map { try $0.object(at: path) }
			#expect(markers.map { $0["time"] } == [.number(6.25), .number(15.5), .number(31.5)])
			#expect(markers.map { $0["name"] } == [.string("Warmup"), .string("Bridge"), .null])
			let actions = try markers[1].required("actions", at: path).array(at: path)
			try #require(actions.count == 1)
			#expect(actions.first?.nativeID == UUID(uuidString: "AB77D5AD-9F89-59C5-ACF1-EBAEF1355FEA"))
			#expect(try actions[0].object(at: path)["isEnabled"] == .boolean(false))
			for suffix in ["/source", "/file", "/drawing/natural_size", "/drawing/effects", "/drawing/selected_effect_preset_uuid", "/audio/audio_channels", "/transport/end_point", "/video/frame_rate"] {
				#expect(try value(video + suffix, in: updated) == value(video + suffix, in: original))
			}
			#expect(try value(video + "/transport/times_to_loop", in: updated) == .integer(3))
			#expect(try value(video + "/transport/playback_behavior", in: updated) == .integer(2))
			#expect(try value(video + "/audio/volume", in: updated) == .number(0.65))
			#expect(try value(video + "/video/soft_loop", in: updated) == .boolean(true))
			let crop = NativeEditValue.object(["drawing": .object(["crop_insets": .object(["right": .number(22)])])])
			let patch = Operation(documentID: original.identity.documentID, edit: .playback(.settings(path: path + "/element", changes: crop)))
			_ = try store.apply(.init(operations: [patch]))
			let final = try #require(store.read().streams.first)
			let edges = try value(video + "/drawing/crop_insets", in: final).object(at: path)
			#expect(edges == ["left": .number(12), "right": .number(22), "top": .number(9), "bottom": .number(7)])
			try final.protobufProjection().requireComplete()
		}
	}

	@Test func invalidBoundariesDoNotModifyTheDraft() throws {
		let stream = try palette()
		let path = try mediaPath()
		let changes: [NativeEditValue] = [
			.object(["drawing": .object(["effects": .array([])])]),
			.object(["source": .object([:])]),
			.object(["video": .object(["hardware_decoding": .integer(91)])]),
			.object(["transport": .object(["in_point": .integer(65)])]),
			.object(["drawing": .object(["alpha_inverted": .boolean(true)]), "audio": .object(["volume": .string("bad")])]),
		]
		var draft = NativeWorkspaceDraft(Fixture.snapshot([stream]))
		func attempt(_ edit: NativePlaybackEdit) throws {
			try draft.apply(.init(documentID: stream.identity.documentID, edit: .playback(edit)))
		}
		for settings in changes {
			#expect(throws: (any Error).self) { try attempt(.settings(path: path + "/element", changes: settings)) }
		}
		#expect(throws: (any Error).self) { try attempt(.removeMarker(path: path, id: UUID())) }
		#expect(throws: (any Error).self) { try attempt(.marker(path: path, id: UUID(), time: -2, color: .object([:]), name: nil)) }
		#expect(try draft.patches().isEmpty)
	}
}

extension NativePlaybackEditingTests {
	@Test func editsMatchTheNativeInspectorAfterFlipRotateAndContinue() throws {
		let original = try palette()
		let path = try mediaPath()
		let clip = path + "/element"
		let drawing = clip + "/TypeProperties/video/drawing"
		var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
		for script in ["reel", "replica"] {
			let batch = try Fixture.manifest(script)
			try #require(batch.issues.isEmpty)
			for op in batch.operations {
				try draft.apply(op)
			}
		}
		let key = original.identity.key
		func change(_ fields: [String: NativeEditValue]) throws {
			try draft.apply(.init(documentID: key.documentID, edit: .playback(.settings(path: clip, changes: .object(["drawing": .object(fields)])))))
		}
		let marker = path + "/markers/@8BDF3E70-B97B-5FEF-8D30-61EAED099A03/name"
		try draft.apply(.init(documentID: key.documentID, edit: .field(.set(path: marker, value: .string("Bridge Native")))))
		try change(["flipped_vertically": .boolean(true)])
		#expect(try draft.stream(key).decodedValue() == palette("reel-native").decodedValue())
		func check(_ top: Double, _ right: Double, _ bottom: Double, _ left: Double) throws {
			let bounds = try value(drawing + "/crop_insets", in: draft.stream(key))
			#expect(bounds == .map(["top": .number(top), "right": .number(right), "bottom": .number(bottom), "left": .number(left)]))
		}
		try change(["flipped_horizontally": .boolean(false)])
		try check(7, 12, 9, 14)
		try change(["native_rotation": .integer(90)])
		try check(12, 9, 14, 7)
		try change(["native_rotation": .integer(0), "flipped_vertically": .boolean(false)])
		try check(9, 12, 7, 14)
		try change(["native_rotation": .integer(90)])
		try check(14, 9, 12, 7)
		try change(["native_rotation": .integer(270)])
		try check(12, 7, 14, 9)
		try change(["flipped_horizontally": .boolean(true), "native_rotation": .integer(180)])
		try check(7, 12, 9, 14)
		#expect(try draft.stream(key).decodedValue() == palette("rotate-native").decodedValue())
		try change(["native_rotation": .integer(0), "crop_insets": .object(["right": .number(19)])])
		try check(9, 19, 7, 12)
	}
}
