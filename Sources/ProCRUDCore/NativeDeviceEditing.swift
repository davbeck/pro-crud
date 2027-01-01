import Foundation
import Loro

/// Protocol parsers offered by Settings → Devices on 22.2 for Mac.
/// DeviceType also contains parsers for other products. Preserve those
/// definitions without inventing a bundle or connection for them.
public enum NativeDeviceKind: String, CaseIterable, Codable, Sendable {
	case dmx, midi, amp, citp, globalCache, gvg100, rossTalk, sonyBVS, sonyBVW, vdcp
	typealias Input = NativeEditValue

	var parser: (code: Int64, name: String, role: NativeDeviceBehavior) {
		switch self {
		case .dmx: (0, "DMX", .device)
		case .midi: (1, "MIDI", .device)
		case .amp: (2, "AMP", .device)
		case .citp: (3, "CITP", .device)
		case .globalCache: (4, "GlobalCache", .controller)
		case .gvg100: (5, "GVG100", .controller)
		case .rossTalk: (6, "RossTalk", .device)
		case .sonyBVS: (7, "SonyBVS", .controller)
		case .sonyBVW: (8, "SonyBVW", .device)
		case .vdcp: (9, "VDCP", .device)
		}
	}

	var transports: [String] {
		switch self {
		case .dmx: ["artnet"]
		case .midi: ["midi"]
		case .amp: ["tcp_network", "udp_network", "serial"]
		case .citp, .globalCache, .rossTalk: ["tcp_network"]
		case .gvg100, .sonyBVW: ["serial"]
		case .sonyBVS: ["serial", "udp_network"]
		case .vdcp: ["tcp_network", "serial"]
		}
	}

	var defaults: Input {
		func network(_ port: Int64) -> Input {
			.object(["tcp_network": .object(["port": .integer(port), "mode": .integer(self == .globalCache ? 0 : 1)])])
		}
		switch self {
		case .amp: return network(3811)
		case .citp: return network(50000)
		case .globalCache: return network(49152)
		case .rossTalk: return network(7788)
		case .vdcp: return network(50103)
		case .gvg100, .sonyBVS, .sonyBVW: return .object(["serial": .object([:])])
		case .dmx: return .object(["artnet": .object([:])])
		case .midi: return .object(["midi": .object([:])])
		}
	}

	func binding(_ input: Input) throws -> NativeWorkspaceValue {
		let path = "/hardware"
		guard case let .object(wrapper) = input, wrapper.count == 1, let key = wrapper.keys.first, transports.contains(key), case var .object(data) = wrapper[key] else {
			throw NativeSemanticError.invalidValue(path: path, expected: "one of " + transports.joined(separator: ", "))
		}
		switch key {
		case "tcp_network", "udp_network":
			guard let port = data["port"]?.int, (1 ... 65535).contains(port) else { throw NativeSemanticError.invalidValue(path: path + "/port", expected: "TCP or UDP port from 1 through 65535") }
			let address = data["address"]?.string ?? ""
			// Settings shows the interface for a listener and the host for a connection.
			let endpoint = address.isEmpty ? data["interface_id"]?.string ?? "" : address
			let name = (endpoint.isEmpty ? "Any" : endpoint) + ":" + String(port)
			data.merge(["mode": .integer(self == .globalCache ? 0 : 1), "name": .string(name), "address": .string(""), "interface_id": .string("")]) { value, _ in value }
		case "serial":
			// Never copy this machine's first available serial interface.
			data.merge(["interface_id": .string(""), "name": .string(""), "speed": .integer(10), "data_bits": .integer(3), "parity": .integer(self == .sonyBVW ? 1 : 2), "stop_bits": .integer(0), "hfci": .integer(0), "hfco": .integer(0)]) { value, _ in value }
		default: break
		}
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		guard let type = try builder.schema.message(named: "rv.data.CommunicationDeviceLocal").fieldsByName[key]?.typeName else { throw NativeSemanticError.unsupportedNode(path: path, kind: key) }
		return try NativeContentFactory.union(key, builder.message(.object(data), type: type, path: path))
	}

	func local(_ id: UUID) throws -> [String: NativeWorkspaceValue] {
		try ["id": NativeContentFactory.id(id), "auto_reconnect": .boolean(false), "connected": .boolean(false),
		     "bundle_identifier": .string("com.renewedvision.propresenter"), "bundle_name": .string("RVProtocolParser" + parser.name),
		     "options": .list([]), "HardwareType": binding(defaults)]
	}
}

public enum NativeDeviceBehavior: String, CaseIterable, Codable, Sendable {
	case controller, device
	var code: NativeWorkspaceValue {
		.integer(self == .controller ? 0 : 1)
	}
}

public enum NativeDeviceEdit: Codable, Equatable, Sendable {
	case add(UUID, kind: NativeDeviceKind, name: String, behavior: NativeDeviceBehavior?)
	case update(UUID, name: String?, behavior: NativeDeviceBehavior?)
	case duplicate(UUID, id: UUID, name: String)
	case remove(UUID)
	case bind(UUID, hardware: NativeEditValue?, autoReconnect: Bool?)
	case unbind(UUID)
}

extension NativeWorkspaceDraft {
	mutating func device(_ edit: NativeDeviceEdit, key: NativeStreamKey) throws {
		let shared = try stream(.init(documentID: key.documentID, scope: .shared))
		let local = try stream(.init(documentID: key.documentID, scope: .client))
		let target: NativeWorkspaceStream.Scope = switch edit { case .bind, .unbind:.client;default:.shared }
		guard shared.identity.kind == "CommunicationDevices", local.identity.kind == "CommunicationDevices", key.scope == target else {
			throw NativeSemanticError.invalidValue(path: "/stream", expected: "CommunicationDevices in \(target) scope")
		}
		var table = try NativeDeviceTable(shared: shared, local: local)
		try table.apply(edit)
		switch edit {
		case let .bind(_, .object(wrappers)?, _):
			if case let .object(fields) = wrappers["udp_network"], let interface = fields["interface_id"]?.string, !interface.isEmpty {
				warnings.append(.init(code: .udpInterface, path: "/hardware/udp_network/interface_id", message: NativeEditPolicy.discardedUDPInterface))
			}
		case let .add(id, _, _, _): assigned["device"] = id
		case let .duplicate(source, id, _): assigned["device"] = id; remapped[source] = id
		case let .update(id, name?, _):
			try renameDeviceReferences(id, name: name)
		default: break
		}
		for (source, items) in [(shared, table.devices), (local, table.bindings)] {
			guard try items != NativeDeviceTable.items(source) else { continue }
			try mutate(source.identity.key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: source.identity)
				try editor.update(["devices": .list(items)], at: editor.resolve("/root"))
			}
		}
	}

	private mutating func renameDeviceReferences(_ id: UUID, name: String) throws {
		let graph = try NativeWorkspaceReferences(snapshot: current)
		guard let target = graph.definitions.first(where: { $0.id == id && $0.type == "CommunicationDeviceCloud" }) else { return }
		for edge in graph.inbound(to: target.address) where edge.relation == "collection" && edge.resolution == .resolved && edge.targetName != name {
			let source = try stream(edge.source.stream)
			try mutate(edge.source.stream) { doc in
				let editor = NativeObjectEditor(document: doc, identity: source.identity)
				try editor.update(["parameter_name": .string(name)], at: editor.resolve(edge.source.path, as: "rv.data.CollectionElementType"))
			}
		}
	}
}

private struct NativeDeviceTable {
	typealias Value = NativeWorkspaceValue
	typealias Row = [String: Value]
	var devices: [Value]
	var bindings: [Value]

	static func items(_ source: NativeWorkspaceStream) throws -> [Value] {
		try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root").optional("devices")?.array(at: "/devices") ?? []
	}

	init(shared: NativeWorkspaceStream, local: NativeWorkspaceStream) throws {
		devices = try Self.items(shared)
		bindings = try Self.items(local)
	}

	private func position(_ id: UUID, in rows: [Value]) throws -> Int? {
		let matches = rows.indices.filter { rows[$0].nativeID == id }
		guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/devices", identity: id.uuidString) }
		return matches.first
	}

	private func index(_ id: UUID) throws -> Int {
		guard let index = try position(id, in: devices) else { throw NativeSemanticError.missingReference(path: "/devices", identity: id.uuidString) }
		return index
	}

	private mutating func add(_ id: UUID, name: String, definition: Row, local: Row?) throws {
		guard try position(id, in: devices) == nil, try position(id, in: bindings) == nil else { throw NativeSemanticError.duplicateIdentity(path: "/devices", identity: id.uuidString) }
		var row = definition
		row["id"] = NativeContentFactory.id(id)
		row["name"] = .string(name)
		devices.append(.map(row))
		if var local {
			local["id"] = row["id"]
			local["connected"] = .boolean(false)
			local["auto_reconnect"] = .boolean(false)
			bindings.append(.map(local))
		}
	}

	mutating func apply(_ edit: NativeDeviceEdit) throws {
		switch edit {
		case let .add(id, kind, name, behavior):
			let shared: Row = ["device_type": .integer(kind.parser.code), "behavior": (behavior ?? kind.parser.role).code]
			try add(id, name: name, definition: shared, local: kind.local(id))
		case let .update(id, name, behavior):
			guard name != nil || behavior != nil else { throw NativeEditIssue(.manifest, "Specify name or behavior.") }
			let i = try index(id)
			var row = try devices[i].object(at: "/devices")
			if let name {
				row["name"] = .string(name)
			}
			if let behavior {
				row["behavior"] = behavior.code
			}
			devices[i] = .map(row)
		case let .duplicate(source, id, name):
			let row = try devices[index(source)].object(at: "/devices")
			let local = try position(source, in: bindings).map { try bindings[$0].object(at: "/devices") }
			try add(id, name: name, definition: row, local: local)
		case let .remove(id), let .unbind(id):
			let i = try index(id)
			if case .remove = edit {
				devices.remove(at: i)
			}
			if let local = try position(id, in: bindings) {
				bindings.remove(at: local)
			}
		case let .bind(id, hardware, reconnect):
			guard hardware != nil || reconnect != nil else { throw NativeEditIssue(.manifest, "Specify hardware or autoReconnect.") }
			let shared = try devices[index(id)].object(at: "/devices")
			guard let kind = NativeDeviceKind.allCases.first(where: { .integer($0.parser.code) == shared["device_type"] }) else { throw NativeSemanticError.unsupportedNode(path: "/device_type", kind: "protocol absent from Settings → Devices") }
			let i = try position(id, in: bindings)
			var row = try i.map { try bindings[$0].object(at: "/devices") } ?? kind.local(id)
			if let hardware {
				row["HardwareType"] = try kind.binding(hardware == .null ? kind.defaults : hardware)
			}
			if let reconnect {
				row["auto_reconnect"] = .boolean(reconnect)
			}
			if let i {
				bindings[i] = .map(row)
			} else {
				bindings.append(.map(row))
			}
		}
	}
}
