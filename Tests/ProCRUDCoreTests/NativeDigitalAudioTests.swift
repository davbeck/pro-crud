import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native audio buses, device channels and routing")
struct NativeDigitalAudioTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Input = NativeEditValue
	typealias Row = [String: Value]
	typealias Op = NativePresentationOperation

	func sources(_ count: Int) throws -> [NativeWorkspaceStream] {
		let control = try JSONDecoder().decode([String: Row].self, from: Fixture.read("audio-control.json"))
		let id = try #require(UUID(uuidString: "2301E198-02CB-567A-9B93-4473E97EF0C2"))
		let setup = try #require(control[String(count)])
		return try [Fixture.intrinsic("Workspace", id: id, ["audio_channel_count": .integer(Int64(count))]), Fixture.intrinsic("Workspace", id: id, scope: .client, ["digital_audio_setup": .map(setup)])]
	}

	func sound(_ input: NativeWorkspaceSnapshot) throws -> Row {
		let local = try #require(input.streams.first { $0.identity.scope == .client })
		var result = try local.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").required("digital_audio_setup", at: "/").object(at: "/setup")
		// ProPresenter writes maps in dictionary order. Channel numbers
		// identify physical outputs independently of their position.
		for key in ["main_output_device", "monitor_device", "sdi_ndi_device"] {
			guard var device = try result.optional(key)?.object(at: "/") else { continue }
			var routing = try device.required("routing", at: "/").object(at: "/")
			let map = try routing.required("map", at: "/").array(at: "/")
			func index(_ row: Value) throws -> Int {
				try row.object(at: "/").required("channel_index", at: "/").int(at: "/")
			}
			routing["map"] = try .list(map.sorted { try index($0) < index($1) })
			device["routing"] = .map(routing)
			result[key] = .map(device)
		}
		return result
	}

	@Test func reproducesNativeGrowthMuteAndShrinkIncludingCustomMap() throws {
		var current = try Fixture.snapshot(sources(2))
		for (count, manifest) in [(4, "audio-four"), (6, "audio-six"), (1, "")] {
			let id = try #require(current.streams.first?.identity.documentID)
			let instructions = try manifest.isEmpty ? [Op(documentID: id, edit: .digitalAudio(.count(1)))] : Fixture.manifest(manifest).operations
			let patches = try NativeLocalWorkspaceWriter.prepare(instructions, in: current)
			#expect(patches.count == 2)
			current = patches.reduce(current) { $0.replacing($1) }
			let control = try Fixture.snapshot(sources(count))
			#expect(try sound(current) == sound(control))
			#expect(try NativeLocalWorkspaceWriter.prepare(instructions, in: current).isEmpty)
		}
	}

	@Test func coordinatedRoutesAndMasterChannelReplayAndReturnToAutomatic() throws {
		let batch = try Fixture.manifest("routing")
		let apply = NativeEditBatch(operations: batch.operations, batchID: UUID())
		try Fixture.withStore(sources(1)) { store in
			let receipts = try store.apply(apply)
			#expect(receipts.count == 2)
			let saved = try store.read()
			let state = try sound(saved)
			let main = try state.required("main_output_device", at: "/").object(at: "/").required("routing", at: "/").object(at: "/")
			let channels = try main.required("channels", at: "/").array(at: "/")
			#expect(try channels[2].object(at: "/")["mute_enable"] == .boolean(true))
			#expect(try channels[2].object(at: "/")["level"] == .number(-3))
			let rows = try main.required("map", at: "/").array(at: "/")
			#expect(rows.count == 16)
			#expect(try rows[1].object(at: "/")["mapped_indices"] == .list([.integer(0)]))
			let sdi = try state.required("sdi_ndi_device", at: "/").object(at: "/").required("routing", at: "/").object(at: "/")
			#expect(try sdi.required("master_channel", at: "/").object(at: "/")["audio_delay"] == .number(0.125))
			#expect(try store.apply(apply).allSatisfy(\.alreadyApplied))
			let remove = try Fixture.manifest("routing-remove")
			_ = try store.apply(.init(operations: remove.operations, batchID: UUID()))
			let cleaned = try sound(store.read())
			let expected = try sound(Fixture.snapshot(sources(2)))
			#expect(cleaned == expected)
		}
	}

	@Test func localMonitorBindingMuteAndUnbindCannotEditSharedCount() throws {
		let initial = try Fixture.snapshot(sources(2))
		let workspace = try #require(initial.streams.first?.identity.documentID)
		func op(_ edit: NativeDigitalAudioEdit) -> Op {
			Op(documentID: workspace, scope: .client, edit: .digitalAudio(edit))
		}
		let device: Input = .object(["name": .string("Studio"), "renderID": .string("test"), "routing": .object(["channels": .array([.object([:]), .object([:])])])])
		let binds = try [op(.output(.monitor, device: device, enabled: true)), op(.route(.monitor, channels: .init(channels: [[0, 1]]))), op(.channel(.monitor, index: 0, settings: .object(["mute_enable": .boolean(true)])))]
		let patches = try NativeLocalWorkspaceWriter.prepare(binds, in: initial)
		#expect(patches.count == 1 && patches[0].identity.scope == .client)
		let active = patches.reduce(initial) { $0.replacing($1) }
		#expect(try sound(active)["monitor_on_mains"] == .boolean(false))
		for bad in try [op(.count(4)), op(.bus(index: 2, settings: .object(["muted": .boolean(true)]))), op(.route(.main, channels: .init(channels: [[2]]))), op(.channel(.monitor, index: 2, settings: .object(["level": .number(0)]))), op(.output(.monitor, device: .null, enabled: true))] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([bad], in: active) }
		}
		let disable = op(.output(.monitor, device: .null, enabled: nil))
		let cleared = try NativeLocalWorkspaceWriter.prepare([disable], in: active).reduce(active) { $0.replacing($1) }
		#expect(try sound(cleared) == sound(initial))
		let count = Op(documentID: workspace, edit: .field(.set(path: "/root/audio_channel_count", value: .integer(5))))
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([count], in: initial) }
	}
}
