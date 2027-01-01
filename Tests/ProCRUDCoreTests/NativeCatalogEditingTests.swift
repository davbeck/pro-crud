import CryptoKit
import CSQLite
import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

extension NativeEditingFixture {
	static func catalog() throws -> NativeWorkspaceStream {
		try intrinsic("LibraryData", ["rootLibrary": .map([
			"url": NativeContentFactory.url("Libraries", platform: 0),
			"ChildType": NativeContentFactory.union("libraryChildren", .map(["libraries": .list([])])),
		])])
	}

	struct Store {
		let root: URL
		let registry: URL
		let url: URL
		let database: OpaquePointer

		func read() throws -> NativeWorkspaceSnapshot {
			try .read(from: root)
		}

		func apply(_ batch: NativeEditBatch, beforeCommit: () throws -> Void = {}) throws -> [NativeLocalCommitReceipt] {
			try Self.apply(batch, in: root, beforeCommit: beforeCommit)
		}

		static func apply(_ batch: NativeEditBatch, in root: URL, beforeCommit: () throws -> Void = {}) throws -> [NativeLocalCommitReceipt] {
			let url = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			let request = try NativeBatchRequest(batch, snapshot: snapshot, cloudID: nil)
			if let replay = try request?.replay(in: snapshot) {
				return replay.receipts
			}
			let plan = try NativeBatchPreparation(batch: batch, snapshot: snapshot, collectIssues: false)
			var patches = plan.patches
			if let request {
				for index in patches.indices {
					patches[index].operationID = request.operationID(for: patches[index].identity.key, first: index == 0)
				}
			}
			return try NativeLocalWorkspaceWriter.commitPrepared(patches, expectedReferenceStreams: snapshot.streams, database: url, request: request, expectedStore: snapshot.store, expectedMetadata: snapshot.metadata, files: plan.files, assetReadSet: plan.assetReadSet, beforeCommit: beforeCommit)
		}

		func execute(_ sql: String) throws {
			let status = sqlite3_exec(database, sql, nil, nil, nil)
			guard status == SQLITE_OK else { throw NativeWriteError.database(code: status, message: String(cString: sqlite3_errmsg(database))) }
		}

		func count(_ table: String) throws -> Int64 {
			try WorkspaceDatabase(snapshotOf: url).integer("SELECT count(*) FROM \(table)")
		}
	}

	static func withStore(_ streams: [NativeWorkspaceStream], body: (Store) throws -> Void) throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let id = UUID(), root = directory.appendingPathComponent(id.uuidString, isDirectory: true).resolvingSymlinksInPath()
		let store = root.appendingPathComponent("DocumentStore", isDirectory: true)
		try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
		try Data(id.uuidString.utf8).write(to: store.appendingPathComponent("workspace-id"))
		try Data("sqlite-v1".utf8).write(to: store.appendingPathComponent("workspace-storage-v1"))
		let url = store.appendingPathComponent("workspace-v1.sqlite3")
		var pointer: OpaquePointer?
		#expect(sqlite3_open(url.path, &pointer) == SQLITE_OK)
		let database = try #require(pointer)
		defer { sqlite3_close(database) }
		let registry = directory.appendingPathComponent("registry-v1.sqlite3")
		let fixture = Store(root: root, registry: registry, url: url, database: database)
		try fixture.execute(String(contentsOf: self.root.deletingLastPathComponent().appendingPathComponent("schema-9.sql"), encoding: .utf8))
		try fixture.execute("""
		ATTACH DATABASE '\(registry.path)' AS registry;
		CREATE TABLE registry.workspaces(local_uuid,root_path,display_name,cloud_uuid,schema_version,availability);
		INSERT INTO registry.workspaces VALUES ('\(id)','\(root.path)','Test',NULL,'22.2.0','local');
		INSERT INTO workspace_metadata VALUES ('catalog_published','1'),('presentation_placement_cutover','1');
		""")
		func blob(_ data: Data?) -> String {
			guard let data else { return "NULL" }
			return "X'" + data.map { String(format: "%02x", $0) }.joined() + "'"
		}
		func string(_ value: String?) -> String {
			value.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" } ?? "NULL"
		}
		for stream in streams {
			let path = stream.identity.corePath
			let hex = stream.identity.documentID.uuidString.replacingOccurrences(of: "-", with: "")
			try fixture.execute("""
			INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector_absence_reason,core_path_key)
			VALUES(X'\(hex)',\(stream.identity.scope.rawValue),\(path == nil ? 0 : 1),'\(stream.identity.kind)',\(string(path)),0,
			\(blob(stream.snapshot)),\(blob(stream.versionVector)),X'\(stream.identity.sha256 ?? "")',\(stream.identity.byteCount),0,2,\(string(path.map(NativeCatalogPath.key))));
			""")
		}
		try body(fixture)
	}
}

@Suite("Native catalog lifecycle")
struct NativeCatalogEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation

	@Test func newWorkspaceLibraryMatchesIndependentNativeFirstLaunch() throws {
		let seed = try NativeWorkspaceSeed.initialLibrary()
		let native = try Fixture.history("default-LibraryData", kind: "LibraryData", id: seed.identity.documentID)
		#expect(try seed.decodedValue() == native.decodedValue())
	}

	@Test func repairingNativeLibraryMatchesSavedCatalogAndKeepsMembershipIdentity() throws {
		let id = try NativeWorkspaceSeed.initialLibrary().identity.documentID
		let before = try Fixture.history("before-catalog-repair", kind: "LibraryData", id: id)
		let saved = try Fixture.history("after-catalog-repair", kind: "LibraryData", id: id)
		let doc = try before.verifiedDocument()
		let tree = try NativeLibraryTree(document: doc)
		let old = "Venue/Concert/Doors", new = old + " Open"
		let identity = try tree.member(old).container.id()
		try tree.moveMember(old, to: new, after: nil)
		#expect(try NativeWorkspaceValue(doc.getDeepValue()) == saved.decodedValue())
		#expect(try NativeLibraryTree(document: saved.verifiedDocument()).member(new).container.id() == identity)
	}

	@Test func repairAfterNativeRenameUpdatesOnlyStaleReferencesAndPreservesHistory() throws {
		let seed = try NativeWorkspaceSeed.initialLibrary()
		let playlists = try ["Library", "Media", "Audio", "Templates"].map { try NativePlaylistContentTests().sample("before-plays", $0) }
		let repair = try Fixture.manifest("shelves-repair")
		let operation = try #require(repair.operations.first)
		let key = operation.key
		var draft = NativeWorkspaceDraft(Fixture.snapshot([seed] + playlists))
		for name in ["shelves", "shelves-move"] {
			for edit in try Fixture.manifest(name).operations {
				try draft.apply(edit)
			}
		}
		let path = "Venue/Concert/Doors Open"
		let original = try draft.stream(key)
		// Native rename moved the document but left LibraryData and other
		// consumers at the previous path. Simulate just the location change.
		try draft.relocate(original, path: path)
		let before = draft.current
		let stale = try NativeWorkspaceReferences(snapshot: before).links.filter { $0.targetPath == "Venue/Concert/Doors" }
		#expect(stale.count == 5)
		#expect(stale.allSatisfy { $0.resolution == .unresolved })
		let request = try NativeBatchPreparation(batch: repair, snapshot: before, collectIssues: true)
		try #require(request.issues.isEmpty, "\(request.issues)")
		#expect(Set(request.patches.map(\.identity.kind)) == Set(([seed] + playlists).map(\.identity.kind)))
		try Fixture.withStore(before.streams) { store in
			let revision = try store.read().revision
			#expect(throws: CancellationError.self) { try store.apply(repair) { throw CancellationError() } }
			#expect(try store.read().revision == revision)
			#expect(try store.apply(repair).count == 5)
			#expect(try store.apply(repair).allSatisfy(\.alreadyApplied))
			let saved = try store.read()
			let links = try NativeWorkspaceReferences(snapshot: saved).links.filter { $0.targetPath == path }
			#expect(links.count == 5)
			#expect(links.allSatisfy { $0.resolution == .resolved && $0.destinations.map(\.stream) == [key] })
			#expect(saved.streams.first { $0.identity.key == key }?.snapshot == original.snapshot)
			#expect(try NativeLocalWorkspaceWriter.prepare([operation], in: saved).isEmpty)
			let again = Operation(documentID: UUID(), edit: .catalog(.duplicate(source: key.documentID, path: "Venue/Concert/DOORS", after: nil)))
			let occupied = try NativeLocalWorkspaceWriter.prepare([again], in: saved).reduce(saved) { $0.replacing($1) }
			#expect(throws: NativeSemanticError.self) { try NativeLocalWorkspaceWriter.prepare([operation], in: occupied) }
		}
	}

	@Test func newPresentationDefaultsMatchNativeControlAndDuplicateChangesOwnedIdentities() throws {
		let initial = try Fixture.catalog()
		let source = try Fixture.presentation()
		let id = source.identity.documentID
		let path = try #require(source.identity.corePath)
		let layout = try source.presentationLayout()
		let group = try #require(layout.groups.first?.id), cue = try #require(layout.cues.keys.first)
		let action = try #require(UUID(uuidString: "3C8F36BC-196E-4C4F-805D-635F6920E1A6"))
		let slide = try #require(UUID(uuidString: "87772B5E-4552-41EF-88A4-D71D86D4FAB0"))
		let element = try #require(UUID(uuidString: "46E25770-94F7-45D2-8F80-EDAB53CB8BC2"))
		let ids = NativeSlideIdentities(namespace: id, group: group, cue: cue, action: action, slide: slide, element: element)
		let copyID = UUID()
		var draft = NativeWorkspaceDraft(Fixture.snapshot([initial]))
		try draft.apply(.init(documentID: initial.identity.documentID, edit: .catalog(.addLibrary(path: "ProCRUD Parity Lab", folder: false, after: nil))))
		try draft.apply(.init(documentID: id, edit: .catalog(.createPresentation(path: path, width: 1920, height: 1080, text: "", ids: ids, after: nil))))
		let created = try draft.stream(.init(documentID: id))
		let diff = try NativeEditChange.compare(source.decodedValue(), created.decodedValue())
		let fields = diff.map(\.path).filter { !$0.hasSuffix("/rtf_data") && !$0.hasPrefix("/root/cue_group_placements/") }
		#expect(fields.isEmpty)
		#expect(try created.presentationLayout().orderedCueIDs() == [ids.cue])
		#expect(try created.presentationLayout().groups.first?.attributes == layout.groups.first?.attributes)
		try draft.apply(.init(documentID: copyID, edit: .catalog(.duplicate(source: id, path: "ProCRUD Parity Lab/New", after: id))))
		let copied = try draft.stream(.init(documentID: copyID))
		#expect(draft.remapped.count == 6)
		#expect(draft.remapped[id] == copyID)
		#expect(try copied.presentationLayout().groups.first?.id == draft.remapped[ids.group])
		#expect(try copied.presentationLayout().orderedCueIDs() == [draft.remapped[ids.cue]].compactMap(\.self))
		let control = try Fixture.presentation("duplicate")
		let controlIndex = try NativeWorkspaceReferences(snapshot: Fixture.snapshot([control]))
		let sourceIndex = try NativeWorkspaceReferences(snapshot: Fixture.snapshot([source]))
		#expect(controlIndex.definitions.count == draft.remapped.count)
		#expect(Set(sourceIndex.definitions.map(\.id)).isDisjoint(with: controlIndex.definitions.map(\.id)))
	}

	@Test func reopenedCatalogHistoriesRetainTheLinkedArrangementAndIsolateTheNativeContinuation() throws {
		let original = try Fixture.presentation("authored")
		let reopened = try Fixture.presentation("relocated")
		let copy = try Fixture.presentation("copied")
		let continued = try Fixture.presentation("copied-continued")
		#expect(try original.decodedValue() == reopened.decodedValue())
		#expect(try reopened.verifiedDocument().oplogVv().includesVv(other: original.verifiedDocument().oplogVv()))
		#expect(try continued.verifiedDocument().oplogVv().includesVv(other: copy.verifiedDocument().oplogVv()))
		let layout = try original.presentationLayout()
		let arrangement = try #require(layout.arrangements.first)
		#expect(arrangement.name == "Repeat")
		#expect(arrangement.groupIDs == layout.groups.map(\.id) + layout.groups.map(\.id))
		#expect(try layout.orderedCueIDs(arrangement: arrangement.id).count == 2)
		#expect(try reopened.protobufProjection().presentation().ccli.songTitle == "Created in a batch")
		#expect(try continued.protobufProjection().presentation().ccli.songTitle == "Native continued duplicate")
		#expect(try copy.presentationLayout().groups.first?.id != layout.groups.first?.id)
		let manifest = try NativeEditBatch(data: Fixture.read("catalog.json"), relativeTo: Fixture.root)
		#expect(try manifest.validated().count == 13)
		let theme = LoroDoc()
		_ = try theme.import(bytes: Fixture.read("theme.loro"))
		let stream = try Fixture.stream(theme, kind: "Theme", path: "ProCRUD Parity Theme/Theme")
		guard case let .theme(payload) = try stream.protobufProjection().payload() else { Issue.record("Expected a Theme"); return }
		#expect(payload.slides.first?.name == "Headline")
		let exported = try Rv_Data_Template.Document(serializedBytes: Fixture.read("reexported-Theme"))
		let interchange = try NativeWorkspaceInterchange.document(payload.serializedData(), message: Rv_Data_Template.Document.protoMessageName)
		#expect(try Rv_Data_Template.Document(serializedBytes: interchange).slides == exported.slides)
	}

	@Test func createsMovesAndRestoresWithOriginalHistoryAndConsistentMembership() throws {
		let library = try Fixture.catalog(), id = UUID(), theme = UUID(), ids = NativeSlideIdentities(namespace: id)
		func edit(_ change: NativeCatalogEdit) -> Operation {
			.init(documentID: library.identity.documentID, edit: .catalog(change))
		}
		let create = NativeEditBatch(operations: [
			edit(.addLibrary(path: "Folder", folder: true, after: nil)),
			edit(.addLibrary(path: "Folder/First", folder: false, after: nil)),
			edit(.addLibrary(path: "Second", folder: false, after: "Folder")),
			.init(documentID: id, edit: .catalog(.createPresentation(path: "Folder/First/Straße", width: 1280, height: 720, text: "Test", ids: ids, after: nil))),
			.init(documentID: id, edit: .notes("Persist through moves")),
			.init(documentID: theme, edit: .catalog(.createTheme(path: "Test/Theme", width: 1280, height: 720, name: "Sample", text: "Slot", slide: UUID(), element: UUID()))),
		], batchID: UUID())
		try Fixture.withStore([library]) { store in
			let initial = try store.read()
			#expect(throws: CancellationError.self) { try store.apply(create) { throw CancellationError() } }
			#expect(try store.read().revision == initial.revision)
			#expect(try store.count("workspace_operation_receipts") == 0)
			let receipts = try store.apply(create)
			#expect(receipts.count == 3)
			#expect(try store.apply(create).allSatisfy(\.alreadyApplied))
			#expect(try store.count("workspace_operation_receipts") == 3)
			let created = try store.read()
			let original = try #require(created.streams.first { $0.identity.documentID == id })
			#expect(original.storage?.pathKey == "folder/first/strasse")
			#expect(original.storage?.absence == 2)
			#expect(try original.protobufProjection().presentation().notes == "Persist through moves")
			let collision = NativeEditBatch(operations: [.init(documentID: UUID(), edit: .catalog(.duplicate(source: id, path: "Folder/First/STRASSE", after: nil)))])
			#expect(throws: NativeSemanticError.self) { try store.apply(collision) }
			_ = try store.apply(.init(operations: [
				edit(.moveLibrary(path: "Folder", to: "Renamed", after: nil, references: .remap)),
				.init(documentID: id, edit: .catalog(.move(path: "Second/É", after: nil, references: .remap))),
				edit(.removeLibrary(path: "Renamed/First")), edit(.removeLibrary(path: "Renamed")),
			]))
			let moved = try #require(store.read().streams.first { $0.identity.documentID == id })
			#expect(moved.snapshot == original.snapshot)
			#expect(moved.storage?.pathKey == "second/é")
			#expect(moved.identity.corePath?.unicodeScalars.count == "Second/E\u{301}".unicodeScalars.count)
			let removal = NativeEditBatch(operations: [.init(documentID: id, edit: .catalog(.remove))], batchID: UUID())
			#expect(throws: CancellationError.self) { try store.apply(removal) { throw CancellationError() } }
			#expect(try store.read().streams.contains { $0.identity.documentID == id })
			let removed = try store.apply(removal)
			let receipt = try #require(removed.first { $0.documentID == id }?.operationID)
			#expect(try !store.read().streams.contains { $0.identity.documentID == id })
			#expect(try store.apply(removal).allSatisfy(\.alreadyApplied))
			_ = try store.apply(.init(operations: [.init(documentID: id, edit: .catalog(.restore(receipt: receipt, path: nil, after: nil)))]))
			let restored = try #require(store.read().streams.first { $0.identity.documentID == id })
			#expect(try restored.decodedValue() == moved.decodedValue())
			#expect(try restored.verifiedDocument().oplogVv().eq(other: moved.verifiedDocument().oplogVv()))
			#expect(throws: NativeWriteError.self) { try store.apply(removal) }
		}
	}

	@Test(arguments: [false, true]) func reusedCatalogPathsCommitAtomically(removePreviousOccupant: Bool) throws {
		let library = try Fixture.catalog(), left = UUID(), right = UUID()
		func create(_ id: UUID, _ name: String) -> Operation {
			.init(documentID: id, edit: .catalog(.createPresentation(path: "Service/" + name, width: 1280, height: 720, text: name, ids: .init(namespace: id), after: nil)))
		}
		func move(_ id: UUID, _ name: String) -> Operation {
			.init(documentID: id, edit: .catalog(.move(path: "Service/" + name, after: nil, references: .remap)))
		}
		try Fixture.withStore([library]) { store in
			_ = try store.apply(.init(operations: [
				.init(documentID: library.identity.documentID, edit: .catalog(.addLibrary(path: "Service", folder: false, after: nil))),
				create(left, "First"), create(right, "Last"),
			]))
			let original = try store.read()
			let batch = NativeEditBatch(operations: [
				move(left, "Spare"),
				removePreviousOccupant ? .init(documentID: right, edit: .catalog(.remove)) : move(right, "First"),
				move(left, "Last"),
			], batchID: UUID())
			let preview = try NativeBatchPreparation(batch: batch, snapshot: original, collectIssues: true)
			#expect(preview.issues.isEmpty)
			#expect(throws: CancellationError.self) { try store.apply(batch) { throw CancellationError() } }
			#expect(try store.read().revision == original.revision)
			_ = try store.apply(batch)
			let after = try store.read()
			for (id, key) in [(left, "service/last"), (right, "service/first")] {
				if id == right, removePreviousOccupant {
					#expect(!after.streams.contains { $0.identity.documentID == right })
					continue
				}
				let stream = try #require(after.streams.first { $0.identity.documentID == id })
				#expect(stream.storage?.pathKey == key)
				#expect(stream.snapshot == original.streams.first { $0.identity.documentID == id }?.snapshot)
			}
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			#expect(try store.read().revision == after.revision)
		}
	}

	@Test func batchReceiptsDetectReusedIDChangedPayloadPartialHistoryAndMetadataRaces() throws {
		let (sample, batch) = try Fixture.mixed()
		try Fixture.withStore(sample.streams) { store in
			let initial = try store.read()
			let patches = try NativeLocalWorkspaceWriter.prepare(batch.operations, in: initial)
			try store.execute("UPDATE workspace_metadata SET value='0' WHERE key='catalog_published'")
			#expect(throws: NativeWriteError.self) {
				try NativeLocalWorkspaceWriter.commitPrepared(patches, expectedReferenceStreams: initial.streams, database: store.url, expectedMetadata: initial.metadata)
			}
			try store.execute("UPDATE workspace_metadata SET value='1' WHERE key='catalog_published'")
			#expect(try store.apply(batch).count == 4)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let changed = NativeEditBatch(operations: Array(batch.operations.dropLast()), batchID: batch.batchID)
			#expect(throws: NativeWriteError.self) { try store.apply(changed) }
			try store.execute("DELETE FROM workspace_operation_receipts WHERE scope=1")
			#expect(throws: NativeWriteError.self) { try store.apply(batch) }
		}
	}
}

extension NativeCatalogEditingTests {
	@Test func reusingAPathCannotRedirectAnExistingPlaylistItem() throws {
		let playlist = try NativePlaylistContentTests().sample("before-plays", "Library")
		let setup = try Fixture.manifest("shelves").operations.prefix(5)
		let path = "Venue/Practice/Arrival"
		let id = setup[2].documentID
		let replacement = Operation(documentID: UUID(), edit: .catalog(.duplicate(source: id, path: "Venue/Practice/Spare", after: nil)))
		let reuse = Operation(documentID: replacement.documentID, edit: .catalog(.move(path: path, after: nil, references: .remap)))
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary(), playlist]) { store in
			_ = try store.apply(.init(operations: Array(setup) + [replacement]))
			let before = try store.read()
			let moved = "Venue/Practice/Doors"
			for edit in [NativeCatalogEdit.move(path: moved, after: nil, references: .restrict), .remove] {
				let batch = NativeEditBatch(operations: [.init(documentID: id, edit: .catalog(edit)), reuse])
				let preview = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
				#expect(preview.issues.first?.code == .invalidReference)
				#expect(throws: NativeEditIssue.self) { try store.apply(batch) }
				#expect(try store.read().revision == before.revision)
			}
			_ = try store.apply(.init(operations: [
				.init(documentID: id, edit: .catalog(.move(path: moved, after: nil, references: .remap))), reuse,
			]))
			let links = try NativeWorkspaceReferences(snapshot: store.read()).links.filter { $0.relation == "document_path" }
			#expect(links.map(\.targetPath) == [moved])
			#expect(links.first?.destinations.first?.stream.documentID == id)
		}
	}
}
