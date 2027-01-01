import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Shared communication devices and local hardware")
struct NativeDeviceEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Input = NativeEditValue
	typealias Op = NativePresentationOperation
	typealias Scope = NativeWorkspaceStream.Scope

	func sources() throws -> [NativeWorkspaceStream] {
		let stream = try #require(UUID(uuidString: "60F5D89E-41ED-5F1B-AB60-B5BCF364DA65"))
		return try [Fixture.intrinsic("CommunicationDevices", id: stream, ["devices": .list([])]), Fixture.intrinsic("CommunicationDevices", id: stream, scope: .client, ["devices": .list([])]), Fixture.presentation("verse-joined")]
	}

	func devices(_ snapshot: NativeWorkspaceSnapshot, scope: Scope) throws -> [Value] {
		let source = try #require(snapshot.streams.first { $0.identity.kind == "CommunicationDevices" && $0.identity.scope == scope })
		return try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").required("devices", at: "/").array(at: "/")
	}

	@Test func parserDefaultsMatchAllTenNativeControls() throws {
		let expected = try JSONDecoder().decode([String: [Value]].self, from: Fixture.read("device-result.json"))
		let before = try Fixture.snapshot(sources().filter { $0.identity.kind == "CommunicationDevices" })
		let changes = try NativeLocalWorkspaceWriter.prepare(Fixture.manifest("device-control").operations, in: before)
		let after = changes.reduce(before) { $0.replacing($1) }
		#expect(try devices(after, scope: .shared) == expected["shared"])
		#expect(try devices(after, scope: .client) == expected["local"])
		let refs = try NativeWorkspaceReferences(snapshot: after)
		#expect(refs.uninspected.isEmpty)
		#expect(refs.links.count == NativeDeviceKind.allCases.count)
		#expect(refs.links.allSatisfy { $0.resolution == .resolved && $0.relation == "CommunicationDeviceLocal" })
	}

	@Test func createsDisconnectsAndRenamesWithAConsumerInAnotherStream() throws {
		let batch = try Fixture.manifest("devices")
		let keys = try #require(batch.operations.first?.documentID)
		let edit = NativeEditBatch(operations: batch.operations, batchID: UUID())
		try Fixture.withStore(sources()) { store in
			let receipts = try store.apply(edit)
			#expect(receipts.count == 3)
			let after = try store.read()
			let local = try devices(after, scope: .client)
			let shared = try devices(after, scope: .shared)
			#expect(local.compactMap(\.nativeID) == shared.compactMap(\.nativeID))
			#expect(local.count == 3)
			for assignment in local {
				let row = try assignment.object(at: "/devices")
				#expect(row["connected"] == .boolean(false))
				#expect(row["auto_reconnect"] == .boolean(false))
			}
			let target = try #require(shared.first?.nativeID)
			let graph = try NativeWorkspaceReferences(snapshot: after)
			let action = try #require(graph.links.first { $0.source.path.hasSuffix("/device_identification") })
			#expect(action.targetID == target)
			#expect(action.targetName == "Studio Keyboard")
			#expect(action.resolution == .resolved)
			let remove = Op(documentID: keys, edit: .device(.remove(target)))
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([remove], in: after) }
			#expect(try store.apply(edit).allSatisfy(\.alreadyApplied))
			let removeCopy = try Fixture.manifest("device-remove")
			_ = try store.apply(.init(operations: removeCopy.operations, batchID: UUID()))
			let cleaned = try store.read()
			let result = try devices(cleaned, scope: .client)
			#expect(result.count == 2)
			#expect(try result.last?.object(at: "/")["HardwareType"] == NativeDeviceKind.rossTalk.binding(NativeDeviceKind.rossTalk.defaults))
		}
	}

	@Test func networkListenersUseTheInterfaceNameAndReportNativeUDPResets() throws {
		let before = try Fixture.snapshot(sources())
		let stream = try #require(before.streams.first?.identity.documentID)
		let id = UUID()
		let insert = Op(documentID: stream, edit: .device(.add(id, kind: .amp, name: "Studio", behavior: nil)))
		for transport in ["udp_network", "tcp_network"] {
			let hardware: Input = .object([transport: .object(["port": .integer(36755), "mode": .integer(1), "interface_id": .string("en0")])])
			let bind = Op(documentID: stream, scope: .client, edit: .device(.bind(id, hardware: hardware, autoReconnect: false)))
			let plan = try NativeBatchPreparation(batch: .init(operations: [insert, bind]), snapshot: before, collectIssues: true)
			try #require(plan.issues.isEmpty)
			let expected: [NativeEditWarning.Code] = transport == "udp_network" ? [.udpInterface] : []
			#expect(plan.outcomes[1].warnings.map(\.code) == expected)
			let saved = plan.patches.reduce(before) { $0.replacing($1) }
			let row = try #require(devices(saved, scope: .client).first).object(at: "/")
			let settings = try row.required("HardwareType", at: "/").tagged(at: "/").value.object(at: "/")
			#expect(settings["name"] == .string("en0:36755"))
			#expect(settings["interface_id"] == .string("en0"))
			#expect(row["auto_reconnect"] == .boolean(false))
			#expect(row["connected"] == .boolean(false))
		}
	}

	@Test func rejectsUnsupportedOrInvalidHardwareAndLeavesSharedStateAlone() throws {
		let before = try Fixture.snapshot(sources())
		let stream = try #require(before.streams.first?.identity.documentID)
		let id = UUID()
		let insert = Op(documentID: stream, edit: .device(.add(id, kind: .amp, name: "Cue", behavior: nil)))
		let seed = try NativeLocalWorkspaceWriter.prepare([insert], in: before).reduce(before) { $0.replacing($1) }
		func bind(_ hardware: Input) -> Op {
			.init(documentID: stream, scope: .client, edit: .device(.bind(id, hardware: hardware, autoReconnect: nil)))
		}
		for hardware: Input in [.object(["midi": .object([:])]), .object(["tcp_network": .object(["port": .integer(65536)])]), .object(["udp_network": .object(["port": .integer(0)])]), .object(["serial": .object(["parity": .integer(7)])]), .object(["connected": .boolean(true)])] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([bind(hardware)], in: seed) }
		}
		let udp = bind(.object(["udp_network": .object(["port": .integer(8934), "mode": .string("MODE_LISTEN")])]))
		let result = try NativeLocalWorkspaceWriter.prepare([udp], in: seed)
		#expect(result.count == 1 && result[0].identity.scope == .client)
		let rebound = result.reduce(seed) { $0.replacing($1) }
		let row = try #require(devices(rebound, scope: .client).first).object(at: "/")
		#expect(try row.required("HardwareType", at: "/").tagged(at: "/").tag == "udp_network")
		#expect(try NativeLocalWorkspaceWriter.prepare([udp], in: rebound).isEmpty)
		let local = Op(documentID: stream, scope: .client, edit: .device(.unbind(id)))
		let unbound = try NativeLocalWorkspaceWriter.prepare([local], in: rebound).reduce(rebound) { $0.replacing($1) }
		#expect(try devices(unbound, scope: .client).isEmpty)
		#expect(try devices(unbound, scope: .shared) == devices(seed, scope: .shared))
	}
}
