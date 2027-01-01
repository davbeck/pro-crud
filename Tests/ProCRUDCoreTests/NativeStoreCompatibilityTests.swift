import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native store compatibility")
struct NativeStoreCompatibilityTests {
	typealias Fixture = NativeEditingFixture

	@Test(arguments: [9, 10, 99]) func additiveStoresKeepTheirVersionAndUnknownState(version: Int) throws {
		let stream = try Fixture.presentation()
		let batch = NativeEditBatch(operations: [.init(documentID: stream.identity.documentID, edit: .notes("Changed"))], batchID: UUID())
		try Fixture.withStore([stream]) { store in
			try store.execute("""
			PRAGMA user_version=\(version);
			UPDATE registry.workspaces SET schema_version='22.19.0';
			CREATE TABLE future_auxiliary(state BLOB);
			INSERT INTO future_auxiliary VALUES(X'00FA');
			ALTER TABLE workspace_streams ADD COLUMN future_note TEXT NOT NULL DEFAULT 'blank';
			UPDATE workspace_streams SET future_note='retain';
			""")
			let report = try WorkspaceInspector.inspect(store.root)
			#expect(report.schemaVersion == Int64(version))
			#expect(report.nativeStore?.access == .existingRows)
			#expect(try NativeWriteRegistration(root: store.root.resolvingSymlinksInPath(), registry: store.registry).workspaceID == store.read().workspaceID)
			#expect(report.supportedOperations.contains("native-document-write-offline"))
			let first = try store.apply(batch)
			#expect(first.count == 1)
			#expect(try store.apply(batch).count == 1)
			#expect(try store.count("workspace_operation_receipts") == 1)
			#expect(try store.count("future_auxiliary WHERE state=X'00FA'") == 1)
			#expect(try store.count("workspace_streams WHERE future_note='retain'") == 1)
			#expect(try WorkspaceDatabase(snapshotOf: store.url).integer("PRAGMA user_version") == Int64(version))
			#expect(try store.read().streams.first?.identity.sha256 != stream.identity.sha256)
		}
	}

	@Test(arguments: [
		"ALTER TABLE workspace_operation_receipts ADD COLUMN required BLOB NOT NULL",
		"DROP TABLE workspace_operation_receipts",
		"DROP INDEX workspace_collection_location",
		"CREATE TRIGGER altered AFTER UPDATE ON workspace_streams BEGIN DELETE FROM workspace_metadata; END",
	])
	func incompatibleWritersStillAllowInspection(change: String) throws {
		let stream = try Fixture.presentation()
		try Fixture.withStore([stream]) { store in
			try store.execute(change)
			let report = try WorkspaceInspector.inspect(store.root)
			#expect(report.nativeStoreError == nil)
			#expect(report.nativeStore?.access == .readOnly)
			#expect(report.nativeStore?.restriction != nil)
			#expect(report.supportedOperations.contains("native-document-read"))
			#expect(!report.supportedOperations.contains("native-document-write-offline"))
			let batch = NativeEditBatch(operations: [.init(documentID: stream.identity.documentID, edit: .notes("Blocked"))])
			let before = try store.read()
			let preview = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
			#expect(preview.issues.contains { $0.code == .unknownSchema })
			#expect(throws: NativeEditFailure.self) { try store.apply(batch) }
			#expect(try store.read().revision == before.revision)
		}
	}

	@Test func additionalColumnsAllowUpdatesButBlockInsertingRemovingOrCopyingRows() throws {
		let library = try Fixture.catalog(), id = UUID()
		let create = NativeEditBatch(operations: [
			.init(documentID: library.identity.documentID, edit: .catalog(.addLibrary(path: "Service", folder: false, after: nil))),
			.init(documentID: id, edit: .catalog(.createPresentation(path: "Service/New", width: 1280, height: 720, text: "New", ids: .init(namespace: id), after: nil))),
		])
		let remove = NativeEditBatch(operations: [.init(documentID: id, edit: .catalog(.remove))])
		try Fixture.withStore([library]) { store in
			try store.execute("ALTER TABLE workspace_streams ADD COLUMN opaque BLOB")
			let source = try store.read()
			#expect(source.store.access == .existingRows)
			#expect(throws: NativeEditFailure.self) { try store.apply(create) }
			#expect(throws: NativeEditFailure.self) { try NativeWorkspaceSeed(id: UUID(), root: store.root, source: source) }
			#expect(try store.read().revision == source.revision)
		}
		try Fixture.withStore([library]) { store in
			try store.execute("""
			PRAGMA user_version=10;
			CREATE TABLE additional_search_cache(id INTEGER);
			CREATE INDEX future_kind ON workspace_streams(kind);
			ALTER TABLE workspace_operation_receipts ADD COLUMN optional_note TEXT;
			""")
			#expect(try store.read().store.access == .readWrite)
			_ = try store.apply(create)
			let original = try store.read()
			let plan = try NativeBatchPreparation(batch: remove, snapshot: original, collectIssues: false)
			try store.execute("ALTER TABLE workspace_streams ADD COLUMN opaque BLOB; UPDATE workspace_streams SET opaque=X'FE'")
			let before = try store.read()
			#expect(try before.revision != original.revision)
			let preview = try NativeBatchPreparation(batch: remove, snapshot: before, collectIssues: true)
			#expect(preview.issues.contains { $0.code == .unknownSchema })
			#expect(throws: NativeEditFailure.self) { try store.apply(remove) }
			#expect(throws: NativeEditFailure.self) { try NativeLocalWorkspaceWriter.commitPrepared(plan.patches, database: store.url) }
			#expect(try store.count("workspace_streams WHERE opaque=X'FE'") == Int64(original.streams.count))
			#expect(try store.read().revision == before.revision)
		}
	}

	@Test func extraMetadataColumnsSurviveAndPreventLossyDuplication() throws {
		let stream = try Fixture.presentation()
		try Fixture.withStore([stream]) { store in
			try store.execute("ALTER TABLE workspace_metadata ADD COLUMN extra BLOB; UPDATE workspace_metadata SET extra=X'01'")
			let source = try store.read()
			#expect(source.store.access == .readWrite)
			#expect(!source.store.canDuplicate)
			#expect(throws: NativeEditFailure.self) { try NativeWorkspaceSeed(id: UUID(), root: store.root, source: source) }
			_ = try store.apply(.init(operations: [.init(documentID: stream.identity.documentID, edit: .notes("Updated"))]))
			#expect(try store.count("workspace_metadata WHERE extra=X'01'") == 2)
		}
	}

	@Test func validationRepeatsUnderTheWriteLock() throws {
		let stream = try Fixture.presentation()
		let batch = NativeEditBatch(operations: [.init(documentID: stream.identity.documentID, edit: .notes("Changed"))])
		try Fixture.withStore([stream]) { store in
			let snapshot = try store.read()
			let plan = try NativeBatchPreparation(batch: batch, snapshot: snapshot, collectIssues: false)
			try store.execute("PRAGMA user_version=10")
			#expect(throws: NativeWriteError.self) {
				try NativeLocalWorkspaceWriter.commitPrepared(plan.patches, database: store.url, expectedStore: snapshot.store)
			}
			#expect(try store.read().revision != snapshot.revision)
			try store.execute("PRAGMA application_id=0")
			#expect(throws: NativeWorkspaceError.self) { try store.read() }
			#expect(throws: NativeWorkspaceError.self) {
				try NativeLocalWorkspaceWriter.commitPrepared(plan.patches, database: store.url)
			}
			#expect(try store.count("workspace_operation_receipts") == 0)
		}
	}

	@Test(arguments: ["22", "22.0.1", "22.1", "22.2", "22.18.4"])
	func unknownFieldsAndDocumentKindsStayIntactAcrossRealTransactions(version: String) throws {
		let stream = try Fixture.presentation()
		let id = stream.identity.documentID
		let presentation = try stream.verifiedDocument()
		let opaque = Data([0xFF, 0x00, 0xFE])
		try presentation.getMap(id: "root").insert(key: "future", v: opaque)
		let augmented = try Fixture.stream(presentation, kind: "Presentation", id: id, path: stream.identity.corePath)
		let document = LoroDoc()
		try document.getMap(id: "root").insert(key: "future", v: opaque)
		let newer = try Fixture.stream(document, kind: "NewerDocument")
		let target = try #require(NativeEditingTarget(rawValue: version))
		try Fixture.withStore([augmented, newer]) { store in
			let before = try store.read()
			let targets = try NativeWorkspaceTargets(snapshot: before, fields: true, targetVersion: target)
			let known = try #require(targets.documents.first { $0.identity.documentID == id })
			#expect(known.issues.contains { $0.path == "/root/future" })
			#expect(known.targets.contains { $0.path == "/root/notes" })
			let unknown = try #require(targets.documents.first { $0.identity.documentID == newer.identity.documentID })
			#expect(unknown.targets.isEmpty && !unknown.issues.isEmpty)
			let batch = try NativeEditBatch(operations: [.init(documentID: id, edit: .notes("Updated"))], revision: before.revision, targetVersion: target)
			_ = try store.apply(batch)
			let after = try store.read()
			let result = try #require(after.streams.first { $0.identity.documentID == id })
			let root = try result.verifiedDocument().getMap(id: "root")
			#expect(root.get(key: "future")?.asValue() == .binary(value: opaque))
			#expect(root.get(key: "notes")?.asValue() == .string(value: "Updated"))
			#expect(after.streams.first { $0.identity.documentID == newer.identity.documentID }?.snapshot == newer.snapshot)
		}
	}
}
