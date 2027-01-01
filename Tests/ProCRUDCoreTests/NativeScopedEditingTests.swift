import CryptoKit
import Foundation
import Loro
import Testing
@testable import ProCRUDCore

enum NativeEditingFixture {
	static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
	static let root = repo.appendingPathComponent("Fixtures/ProPresenter22/Native/Editing22.2")

	static func read(_ name: String) throws -> Data {
		try Data(contentsOf: root.appendingPathComponent(name))
	}

	static func presentation(_ name: String = "blank") throws -> NativeWorkspaceStream {
		let document = LoroDoc()
		_ = try document.import(bytes: read("\(name).loro"))
		let id = try NativeWorkspaceValue(document.getDeepValue()).object(at: "/").required("root", at: "/").object(at: "/root").required("uuid", at: "/root").uuid(at: "/root/uuid")
		return try stream(document, kind: "Presentation", id: id, path: "ProCRUD Parity Lab/Native Control E\u{301} 01")
	}

	static func stream(_ document: LoroDoc, kind: String, id: UUID = UUID(), scope: NativeWorkspaceStream.Scope = .shared, path: String? = nil) throws -> NativeWorkspaceStream {
		let snapshot = try document.exportSnapshot()
		let sha = SHA256.hash(data: snapshot).map { String(format: "%02x", $0) }.joined()
		return .init(identity: .init(documentID: id, scope: scope, kind: kind, corePath: path, availability: .available,
		                             byteCount: Int64(snapshot.count), sha256: sha, updatedAtMilliseconds: 0),
		             snapshot: snapshot, versionVector: document.oplogVv().encode(), lastSharedVersionVector: nil)
	}

	static func intrinsic(_ kind: String, id: UUID = UUID(), scope: NativeWorkspaceStream.Scope = .shared, _ value: [String: NativeWorkspaceValue]) throws -> NativeWorkspaceStream {
		let type = try #require(NativeRoot.message(kind: kind, scope: scope))
		let document = LoroDoc()
		try NativeContainerAccess.write(.map(value), to: document.getMap(id: "root"), message: type)
		return try stream(document, kind: kind, id: id, scope: scope)
	}

	static func snapshot(_ streams: [NativeWorkspaceStream]) -> NativeWorkspaceSnapshot {
		.init(root: root, workspaceID: UUID(), metadata: [:], streams: streams)
	}

	static func mixed() throws -> (NativeWorkspaceSnapshot, NativeEditBatch) {
		let batch = try NativeEditBatch(data: read("mixed.json"), relativeTo: root)
		let timer = try #require(batch.operations.first?.documentID)
		let macro = try #require(batch.operations.first { $0.documentID != timer }?.documentID)
		let macros = try intrinsic("Macros", id: macro, ["macro_collections": .list([.map([
			"uuid": .string("32A493ED-E455-58BF-BB4C-80EFB872C528"), "name": .string("Fixture"),
			"macros": .list([.map(["uuid": .string("AF6A230E-34D5-44B4-B297-F3E720C88CCC"), "name": .string("Parity Macro Control"), "actions": .list([])])]),
		])])])
		let streams = try [presentation(), intrinsic("Timers", id: timer, ["timers": .list([])]),
		                   intrinsic("Timers", id: timer, scope: .client, ["timers": .list([])]), macros]
		return (snapshot(streams), batch)
	}
}

@Suite("Scoped native editing")
struct NativeScopedEditingTests {
	typealias Fixture = NativeEditingFixture

	@Test func descriptorMatchesPinnedBuildAndIncludesTheClientOverlay() throws {
		let name = "schema-22.2.pb"
		let source = try Data(contentsOf: Fixture.repo.appendingPathComponent("Vendor/ProPresenter22Proto/" + name))
		let resource = try Data(contentsOf: Fixture.repo.appendingPathComponent("Sources/ProCRUDCore/Resources/Protobuf22/" + name))
		#expect(source == resource)
		#expect(SHA256.hash(data: source).map { String(format: "%02x", $0) }.joined() == "6d15fe316ba4570d339e027834283cb40ddb3cc8f7f00aa879e45ee84c794f19")
		let schema = try ProtobufSchema.nativeWorkspace()
		#expect(try schema.message(named: "rv.data.PlaylistNodeLocal").fieldsByName["shell_items"]?.typeName == "rv.data.PlaylistItem")
		for kind in NativeRoot.kinds {
			let shared = try #require(NativeRoot.message(kind: kind, scope: .shared))
			#expect(schema.messages[shared] != nil)
		}
		#expect(NativeRoot.kinds.compactMap { NativeRoot.message(kind: $0, scope: .client) }.count == 8)
	}

	@Test func coordinatesBothScopesActionsAndGeometryAndMatchesNativeContinuation() throws {
		let (initial, batch) = try Fixture.mixed()
		#expect(batch.issues.isEmpty)
		let result = try NativeBatchPreparation(batch: batch, snapshot: initial, collectIssues: true)
		#expect(result.issues.isEmpty)
		#expect(result.outcomes.count == 8)
		#expect(result.outcomes.allSatisfy { $0.status == .changed })
		#expect(result.patches.count == 4)
		let final = result.patches.reduce(initial) { $0.replacing($1) }
		let index = try NativeWorkspaceReferences(snapshot: final)
		#expect(index.uninspected.isEmpty)
		let timer = try #require(index.definitions.first { $0.type == "Timer" })
		let references = index.inbound(to: timer.address)
		#expect(references.count == 3)
		#expect(references.filter { $0.relation == "collection" }.count == 2)
		#expect(references.filter { $0.source.stream.scope == .client }.count == 1)
		#expect(Set(index.definitions.filter { $0.type == "Action" }.map(\.id)).count == 3)
		let edited = try #require(final.streams.first { $0.identity.kind == "Presentation" })
		let cli = try Fixture.presentation("cli")
		let continued = try Fixture.presentation("continued")
		#expect(try edited.decodedValue().ignoringRTFWriterVersion == cli.decodedValue().ignoringRTFWriterVersion)
		let cliDocument = try cli.verifiedDocument()
		let continuedDocument = try continued.verifiedDocument()
		#expect(continuedDocument.oplogVv().includesVv(other: cliDocument.oplogVv()))
		#expect(try continued.protobufProjection().presentation().ccli.songTitle == "Parity Native Follow-up")
		let diff = try NativeEditChange.compare(cli.decodedValue(), continued.decodedValue())
		#expect(diff.map(\.path) == ["/root/background", "/root/ccli/song_title"])
		#expect(try continued.protobufProjection().presentation().background.isEnabled == false)
		let removal = NativePresentationOperation(documentID: timer.address.stream.documentID, edit: .field(.remove(path: timer.address.path)))
		let invalid = try NativeBatchPreparation(batch: .init(operations: [removal]), snapshot: final, collectIssues: true)
		#expect(invalid.issues.contains { $0.code == .invalidReference })
		let clean: [NativePresentationOperation] = [
			removal,
			.init(documentID: removal.documentID, scope: .client, edit: .field(.remove(path: timer.address.path))),
		] + index.definitions.filter { $0.type == "MacrosDocument.Macro" }.map { .init(documentID: $0.address.stream.documentID, edit: .field(.remove(path: $0.address.path))) }
		#expect(try NativeLocalWorkspaceWriter.prepare(clean, in: final).count == 3)
	}

	@Test func invalidOperationsKeepIndependentDiagnosticsAndNeverBecomePartialWrites() throws {
		let stream = try Fixture.presentation()
		let id = stream.identity.documentID
		let manifest = """
		{"version":1,"operations":[
		 {"op":"not-real","stream":"\(id)"},
		 {"op":"set-field","stream":"\(id)","path":"/root/uuid","value":"\(UUID())"},
		 {"op":"set-field","stream":"\(id)","path":"/root/ccli/display","value":1},
		 {"op":"set-field","stream":"\(id)","path":"/root/ccli/display","value":true},
		 {"op":"reset-field","stream":"\(id)","path":"/root/name"},
		 {"op":"set-field","stream":"\(id)","scope":"client","path":"/root/name","value":"wrong"}
		]}
		"""
		let batch = try NativeEditBatch(data: Data(manifest.utf8), relativeTo: Fixture.root)
		let snapshot = Fixture.snapshot([stream])
		let result = try NativeBatchPreparation(batch: batch, snapshot: snapshot, collectIssues: true)
		#expect(result.issues.compactMap(\.operation).sorted() == [0, 1, 2, 4, 5])
		#expect(result.outcomes.filter { $0.status == .changed }.map(\.index) == [3])
		#expect(throws: NativeEditFailure.self) { try NativeBatchPreparation(batch: batch, snapshot: snapshot, collectIssues: false) }
		#expect(try stream.protobufProjection().presentation().ccli.display == false)
	}

	@Test func unknownStateSurvivesScalarChangesAndBlocksDroppingDefinitions() throws {
		let (snapshot, _) = try Fixture.mixed()
		let stream = try #require(snapshot.streams.last)
		let document = try stream.verifiedDocument()
		try document.getMap(id: "root").insert(key: "future", v: Data([42]))
		let future = try Fixture.stream(document, kind: "Macros", id: stream.identity.documentID)
		let modified = Fixture.snapshot([future])
		let targets = try NativeWorkspaceTargets(snapshot: modified, fields: true)
		let path = try #require(targets.documents.first?.targets.first { $0.name == "Parity Macro Control" }?.path)
		let set = NativePresentationOperation(documentID: stream.identity.documentID, edit: .field(.set(path: path + "/name", value: .string("Renamed"))))
		let patch = try #require(NativeLocalWorkspaceWriter.prepare([set], in: modified).first)
		let after = try #require(modified.replacing(patch).streams.first)
		#expect(try after.verifiedDocument().getMap(id: "root").get(key: "future")?.asValue() == .binary(value: Data([42])))
		let remove = NativePresentationOperation(documentID: stream.identity.documentID, edit: .field(.remove(path: path)))
		#expect(throws: NativeSemanticError.self) { try NativeLocalWorkspaceWriter.prepare([remove], in: modified) }
	}
}
