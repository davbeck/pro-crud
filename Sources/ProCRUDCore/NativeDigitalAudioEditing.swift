import Foundation

public enum NativeAudioOutput: String, CaseIterable, Codable, Sendable {
	case main, monitor, sdiNDI
	var field: String {
		switch self {
		case .main: "main_output_device"
		case .monitor: "monitor_device"
		case .sdiNDI: "sdi_ndi_device"
		}
	}
}

public enum NativeDigitalAudioEdit: Codable, Equatable, Sendable {
	case count(Int)
	case bus(index: Int, settings: NativeEditValue)
	case output(NativeAudioOutput, device: NativeEditValue?, enabled: Bool?)
	case route(NativeAudioOutput, channels: NativeChannelMap?)
	case channel(NativeAudioOutput, index: Int?, settings: NativeEditValue)
}

extension NativeWorkspaceDraft {
	mutating func digitalAudio(_ edit: NativeDigitalAudioEdit, key: NativeStreamKey) throws {
		let shared = try stream(.init(documentID: key.documentID, scope: .shared))
		let client = try stream(.init(documentID: key.documentID, scope: .client))
		guard shared.identity.kind == "Workspace", client.identity.kind == "Workspace" else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "Workspace") }
		func fields(_ source: NativeWorkspaceStream) throws -> [String: NativeWorkspaceValue] {
			try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		}
		let path = "/root/digital_audio_setup"
		let before = try fields(client).optional("digital_audio_setup")?.object(at: path) ?? [:]
		var setup = NativeDigitalAudioSetup(data: before)
		if case let .count(count) = edit {
			guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared") }
			try setup.resize(count)
			try mutate(shared.identity.key) { document in
				let editor = NativeObjectEditor(document: document, identity: shared.identity)
				try editor.update(["audio_channel_count": .integer(Int64(count))], at: editor.resolve("/root"))
			}
		} else {
			guard key.scope == .client else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "client") }
			let count = try fields(shared).required("audio_channel_count", at: "/root").int(at: "/audio_channel_count")
			try setup.local(edit, count: count)
			switch edit {
			case .output(.main, .none, false) where before.optional("main_output_device") != nil:
				warnings.append(.init(code: .unbindMainAudio, path: path + "/main_output_device", message: "Disabling Main removes its device assignment and custom routes. ProPresenter re-enables Main if the device stays assigned."))
			case let .bus(_, .object(values)) where values["test_tone"] == .boolean(true),
			     let .channel(_, _, .object(values)) where values["tone_enable"] == .boolean(true):
				warnings.append(.init(code: .audioTestTone, path: "/settings", message: NativeEditPolicy.testTone))
			default: break
			}
		}
		guard before != setup.data else { return }
		try mutate(client.identity.key) { document in
			let editor = NativeObjectEditor(document: document, identity: client.identity)
			try editor.update(["digital_audio_setup": .map(setup.data)], at: editor.resolve("/root"))
		}
	}
}

private struct NativeDigitalAudioSetup {
	typealias Value = NativeWorkspaceValue
	typealias Row = [String: Value]
	var data: Row
	let path = "/root/digital_audio_setup"

	private static func bus(_ index: Int) -> Value {
		.map(["name": .string("Pro Channel \(index + 1)"), "muted": .boolean(false), "solo": .boolean(false), "test_tone": .boolean(false), "master_level": .number(0)])
	}

	private static let channel: Row = ["mute_enable": .boolean(false), "solo_enable": .boolean(false), "tone_enable": .boolean(false), "audio_delay": .number(0), "level": .number(0)]

	private func buses(_ count: Int) throws -> [Value] {
		guard count > 0, UInt16(exactly: count) != nil else { throw NativeSemanticError.invalidValue(path: "/count", expected: "a positive audio channel count up to 65535") }
		let stored = try data.optional("buses")?.array(at: path + "/buses") ?? []
		return (0 ..< count).map { stored.indices.contains($0) ? stored[$0] : Self.bus($0) }
	}

	mutating func resize(_ count: Int) throws {
		data["buses"] = try .list(buses(count))
		for output in NativeAudioOutput.allCases where data.optional(output.field) != nil {
			try updateRouting(output) { routing in
				if routing["is_custom_map"] == .boolean(true) {
					let rows = try routing.required("map", at: "/routing").array(at: "/routing/map")
					// The map is indexed by physical output. Preserve row order,
					// empty channels and assignments to all surviving buses.
					routing["map"] = try .list(rows.map { row in
						var original = try row.object(at: "/map")
						let buses = try original.required("mapped_indices", at: "/map").array(at: "/map")
						original["mapped_indices"] = try .list(buses.filter { try $0.int(at: "/bus") < count })
						return .map(original)
					})
				} else {
					try Self.route(nil, count: count, in: &routing)
				}
			}
		}
	}

	private mutating func updateRouting(_ output: NativeAudioOutput, _ edit: (inout Row) throws -> Void) throws {
		var device = try data.required(output.field, at: path).object(at: path)
		var routing = try device.required("routing", at: path).object(at: path)
		try edit(&routing)
		device["routing"] = .map(routing)
		data[output.field] = .map(device)
	}

	private static func route(_ map: NativeChannelMap?, count: Int, in routing: inout Row) throws {
		let channels = try routing.required("channels", at: "/routing").array(at: "/channels")
		let desired: [[Int]]
		if let map {
			guard map.channels.count <= channels.count, map.channels.joined().allSatisfy({ (0 ..< count).contains($0) }) else {
				throw NativeSemanticError.invalidValue(path: "/channels", expected: "one row per available output using configured bus indices")
			}
			desired = map.channels + Array(repeating: [], count: channels.count - map.channels.count)
		} else {
			desired = (0 ..< min(count, channels.count)).map { [$0] }
		}
		let original = try routing.optional("map")?.array(at: "/map") ?? []
		var seen = Set<Int>()
		var rows = [Value]()
		for row in original {
			var fields = try row.object(at: "/map")
			let index = try fields.required("channel_index", at: "/map").int(at: "/map")
			guard seen.insert(index).inserted else { throw NativeSemanticError.duplicateIdentity(path: "/map", identity: String(index)) }
			if desired.indices.contains(index) {
				fields["mapped_indices"] = .list(desired[index].map { .integer(Int64($0)) })
				rows.append(.map(fields))
			}
		}
		for i in desired.indices where !seen.contains(i) {
			rows.append(.map(["channel_index": .integer(Int64(i)), "mapped_indices": .list(desired[i].map { .integer(Int64($0)) })]))
		}
		routing["map"] = .list(rows)
		routing["is_custom_map"] = .boolean(map != nil)
	}

	mutating func local(_ edit: NativeDigitalAudioEdit, count: Int) throws {
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		func update(_ value: NativeEditValue, _ type: String, _ stored: Row) throws -> Row {
			guard case let .object(changes) = value,!changes.isEmpty else { throw NativeSemanticError.invalidValue(path: "/settings", expected: "one or more audio settings") }
			let delta = try builder.message(value, type: "rv.data.DigitalAudio." + type, path: "/settings").object(at: "/settings")
			return stored.merging(delta) { _, new in new }
		}
		switch edit {
		case .count: throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared")
		case let .bus(index, settings):
			var rows = try buses(count)
			guard rows.indices.contains(index) else { throw NativeSemanticError.invalidValue(path: "/bus", expected: "configured audio bus index") }
			rows[index] = try .map(update(settings, "Bus", rows[index].object(at: path)))
			data["buses"] = .list(rows)
		case let .output(output, device, enabled):
			guard device != nil || enabled != nil else { throw NativeEditIssue(.manifest, "Specify a device or enabled state.") }
			if output == .main, enabled == false {
				// Even an offline Main device re-enables that output on the next launch.
				guard device == nil || device == .null else {
					throw NativeSemanticError.invalidValue(path: "/device", expected: "omit the Main device or set it to null when disabling Main")
				}
				data[output.field] = nil
			} else if let device {
				if device == .null {
					data[output.field] = nil
				} else {
					let input = try builder.message(device, type: "rv.data.DigitalAudio.Device", path: "/device")
					let fields = try input.object(at: "/device")
					_ = try fields.required("renderID", at: "/device").text(at: "/device")
					_ = try fields.required("name", at: "/device").text(at: "/device")
					_ = try fields.required("routing", at: "/device").object(at: "/device").required("channels", at: "/routing").array(at: "/channels")
					data[output.field] = input
				}
			}
			let implicit = device.flatMap { $0 == .null ? false : (output == .main ? true : nil) }
			if let active = enabled ?? implicit {
				guard !active || data.optional(output.field) != nil else { throw NativeSemanticError.missingReference(path: "/device", identity: output.field) }
				switch output {
				case .main: data["disable_main_output_device"] = .boolean(!active)
				case .monitor: data["monitor_on_mains"] = .boolean(!active)
				case .sdiNDI: data["enable_sdi_ndi_device"] = .boolean(active)
				}
			}
		case let .route(output, map):
			try updateRouting(output) { try Self.route(map, count: count, in: &$0) }
		case let .channel(output, index, settings):
			try updateRouting(output) { routing in
				if let index {
					var rows = try routing.required("channels", at: "/routing").array(at: "/channels")
					guard rows.indices.contains(index) else { throw NativeSemanticError.invalidValue(path: "/channel", expected: "physical channel index") }
					rows[index] = try .map(update(settings, "Device.Channel", rows[index].object(at: "/channel")))
					routing["channels"] = .list(rows)
				} else {
					let master = try routing.optional("master_channel")?.object(at: "/channel") ?? Self.channel
					routing["master_channel"] = try .map(update(settings, "Device.Channel", master))
				}
			}
		}
	}
}
