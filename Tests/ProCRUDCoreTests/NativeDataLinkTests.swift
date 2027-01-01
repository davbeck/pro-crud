import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Slide content, fill and visibility sources")
struct NativeDataLinkTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Op = NativePresentationOperation
	let path = "/root/layouts/@074CFFDC-6542-5FE2-87F3-A3E645A0A9C4/slide"

	func base() throws -> (NativeWorkspaceSnapshot, UUID) {
		let stage = try #require(UUID(uuidString: "2BE86066-5D58-543A-BD94-7230FD03F6AA"))
		let screen = try NativeScreenConfiguration(screen: #require(UUID(uuidString: "76DF51A3-11ED-5E71-ABB9-23DDFBD54B09")), name: "Studio Audience", role: .audience, size: .init(width: 1440, height: 900))
		let shared = try Fixture.intrinsic("Workspace", ["cloud_output_screens": .list([screen.shared]), "cloud_video_inputs": .list([.map(["uuid": .string("7AA70404-6D4D-5885-864D-4EE4609C3C49"), "user_description": .string("Studio Input")])])])
		return try (Fixture.snapshot([Fixture.intrinsic("Stage", id: stage, ["layouts": .list([])]), shared, Fixture.control("Timers")]), stage)
	}

	func links(_ snapshot: NativeWorkspaceSnapshot) throws -> [Value] {
		let stream = try #require(snapshot.streams.first { $0.identity.kind == "Stage" })
		let layouts = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").required("layouts", at: "/").array(at: "/")
		return try layouts.flatMap { layout -> [Value] in
			let elements = try layout.object(at: "/").required("slide", at: "/").object(at: "/").required("elements", at: "/").array(at: "/")
			return try elements.map { try $0.object(at: "/").required("data_links", at: "/") }
		}
	}

	@Test func catalogIncludesEveryActiveMemberAndTheSavedValuesMatchTheNativeEditor() throws {
		let catalog = try NativeDataLinkCatalog()
		let message = try ProtobufSchema.nativeWorkspace().message(named: NativeDataLinkCatalog.type)
		let active = message.fields.filter { !$0.isExcludedFromNativeStorage }.map(\.protoName)
		#expect(Set(active) == Set(catalog.entries.map(\.kind.rawValue)))
		#expect(catalog.entries.count == 32)
		#expect(catalog.entries.filter { $0.target != nil }.count == 4)
		let (initial, id) = try base()
		let signals = try Fixture.manifest("signals")
		try #require(signals.issues.isEmpty)
		var draft = NativeWorkspaceDraft(initial)
		for operation in signals.operations where operation.documentID == id {
			if case .resource = operation.edit {
				continue
			}
			try draft.apply(operation)
		}
		let expected = try JSONDecoder().decode([Value].self, from: Fixture.read("signals-result.json"))
		let first = try links(draft.current)
		#expect(first == expected)
		let refs = try NativeWorkspaceReferences(snapshot: draft.current)
		#expect(refs.uninspected.isEmpty)
		let outgoing = refs.links.filter { $0.source.stream.documentID == id && $0.resolution != .resource }
		#expect(outgoing.count == 7)
		#expect(outgoing.allSatisfy { $0.resolution == .resolved })
		let changes = try Fixture.manifest("signals-next")
		try #require(changes.issues.isEmpty)
		for operation in changes.operations {
			try draft.apply(operation)
		}
		let second = try links(draft.current)
		#expect(second[1] == .list([]))
		#expect(first.indices.filter { first[$0] != second[$0] } == [1, 5, 7, 13])
		let expectedSecond = try JSONDecoder().decode([Value].self, from: Fixture.read("signals-continued-result.json"))
		#expect(second == expectedSecond)
	}

	@Test func linkSelectionRejectsAmbiguousOccurrencesForeignTargetsAndInvalidConditions() throws {
		let (snapshot, id) = try base()
		var draft = NativeWorkspaceDraft(snapshot)
		let operations = try Fixture.manifest("signals").operations
		for operation in operations.dropFirst().prefix(10) {
			try draft.apply(operation)
		}
		let first = try #require(UUID(uuidString: "DD4A13DA-1737-5FF8-9477-B36F8FFEA930"))
		let second = try #require(UUID(uuidString: "1FCA093B-41C2-599C-8878-8FF64B053241"))
		func link(_ change: NativeSlideEdit.Change) -> Op {
			.init(documentID: id, edit: .slide(.init(path, change)))
		}
		for change in [NativeSlideEdit.Change.setDataLink(element: first, kind: .alternateText, target: first),
		               .setDataLink(element: first, kind: .alternateFill, target: UUID()), .setDataLink(element: first, kind: .timerText, target: UUID()),
		               .setDataLink(element: first, kind: .outputScreen, target: UUID()), .setDataLink(element: first, kind: .visibilityLink),
		               .setDataLink(element: first, kind: .visibilityLink, payload: .object(["conditions": .array([.object(["video_input_visibility": .object(["video_input_index": .integer(-1)])])])])),
		               .setDataLink(element: first, kind: .clockText, target: second), .setDataLink(element: first, kind: .fileFeed),
		               .setDataLink(element: first, kind: .alternateText, target: second, payload: .object(["other_element_uuid": .string(UUID().uuidString)]))]
		{
			#expect(throws: (any Error).self) { try draft.apply(link(change)) }
		}
		let list = path + "/elements/@\(first)/data_links"
		try draft.apply(link(.setDataLink(element: first, kind: .alternateText, target: second)))
		try draft.apply(link(.setDataLink(element: first, kind: .clockText)))
		let index = try NativeWorkspaceReferences(snapshot: draft.current)
		let source = try #require(index.links.first { $0.relation == "other_element_uuid" }?.source.path)
		let occurrence = try #require(source.components(separatedBy: "/PropertyType/").first)
		try draft.apply(.init(documentID: id, edit: .field(.insert(path: list, value: .object(["alternate_text": .object(["other_element_name": .string("Slide Image")])]), after: nil))))
		#expect(throws: (any Error).self) { try draft.apply(link(.removeDataLink(element: first, kind: .alternateText))) }
		#expect(throws: (any Error).self) { try draft.apply(link(.removeDataLink(element: second, kind: .alternateText, occurrence: occurrence))) }
		#expect(throws: (any Error).self) { try draft.apply(link(.removeDataLink(element: first, kind: .clockText, occurrence: occurrence))) }
		try draft.apply(link(.removeDataLink(element: first, kind: .alternateText, occurrence: occurrence)))
		let updated = try NativeWorkspaceReferences(snapshot: draft.current)
		let byName = try #require(updated.links.first { $0.relation == "other_element_name" })
		#expect(byName.resolution == .resolved)
		#expect(byName.destinations.first?.path.hasPrefix(path + "/elements/@\(second)/") == true)
		try draft.apply(link(.removeDataLink(element: first, kind: .alternateText)))
		#expect(try links(draft.current)[0].array(at: list).count == 1)
	}
}
