import CryptoKit
import CSQLite
import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native local SQLite transactions")
struct NativeLocalTransactionTests {
	private let home = URL(fileURLWithPath: "/Users/Test User")
	private let service = "  501 63308     1 /Users/Test User/Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces/ProPresenter Helper (Workspaces)"
	private let child = "  501 63313 63308 ProPresenter Helper (Snapshots)"
	private let app = "  501 69627     1 /Applications/ProPresenter.app/Contents/MacOS/ProPresenter"

	@Test func backgroundWorkspaceServiceAndItsSnapshotsChildCanStayRunning() throws {
		let fullPathChild = "501 63313 63308 /Users/Test User/Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces/ProPresenter Helper (Snapshots)"
		for processes in ["501 42 1 /bin/zsh", service, "\(child)\n\(service)", "\(service)\n\(fullPathChild)"] {
			try NativeLocalWorkspaceWriter.requireStoppedWriters(in: processes, userID: 501, homeDirectory: home)
		}
	}

	@Test func reportsOnlyBlockingProcessesAlongsideBackgroundHelpers() {
		let network = "501 69744 69627 /Applications/ProPresenter.app/Contents/MacOS/ProPresenter Helper (Network)"
		let processes = [service, app, child, network].joined(separator: "\n")
		#expect(throws: NativeWriteError.activeWriters([app, network])) {
			try NativeLocalWorkspaceWriter.requireStoppedWriters(in: processes, userID: 501, homeDirectory: home)
		}
	}

	@Test func helperNamesAloneCannotExemptOtherWriters() {
		let directory = "/Users/Test User/Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces"
		for unexpected in [
			"501 12 1 ProPresenter Helper (Workspaces)",
			"501 12 1 /other/Helpers/Workspaces/ProPresenter Helper (Workspaces)",
			"502 12 1 \(directory)/ProPresenter Helper (Workspaces)",
			"501 12 42 \(directory)/ProPresenter Helper (Workspaces)",
			"501 12 1 \(directory)/Unknown",
			"501 12 42 ProPresenter Helper (Snapshots)",
			"502 12 63308 ProPresenter Helper (Snapshots)",
			"501 12 63308 /other/ProPresenter Helper (Snapshots)",
		] {
			#expect(throws: NativeWriteError.activeWriters([unexpected])) {
				try NativeLocalWorkspaceWriter.requireStoppedWriters(in: "\(service)\n\(unexpected)", userID: 501, homeDirectory: home)
			}
		}
		#expect(throws: NativeWriteError.activeWriters([child])) {
			try NativeLocalWorkspaceWriter.requireStoppedWriters(in: child, userID: 501, homeDirectory: home)
		}
	}

	@Test func commitRetainsLocationAndSharedBookkeepingAndRetryIsIdempotent() throws {
		try withDatabase { url, database, streams in
			let source = try #require(streams.first)
			let patch = try #require(try NativeLocalPatch.prepare(stream: source, edit: .copyrightTitle("Committed")))
			let receipt = try NativeLocalWorkspaceWriter.commitPrepared([patch], database: url)
			#expect(receipt.first?.alreadyApplied == false)
			let current = try snapshot(database, id: source.identity.documentID)
			#expect(current == patch.snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_streams WHERE core_path='MISC/ProCRUDTarget22Acceptance' AND last_shared_version_vector IS NULL AND last_shared_version_vector_absence_reason=2 AND scope=0") == 1)
			let retry = try NativeLocalWorkspaceWriter.commitPrepared([patch], database: url)
			#expect(retry.first?.alreadyApplied == true)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 1)
			#expect(try snapshot(database, id: source.identity.documentID) == current)
		}
	}

	@Test func externalEditAfterPreparationCausesConflict() throws {
		try withDatabase { url, database, streams in
			let source = try #require(streams.first)
			let first = try #require(try NativeLocalPatch.prepare(stream: source, edit: .copyrightTitle("External")))
			let stale = try #require(try NativeLocalPatch.prepare(stream: source, edit: .copyrightTitle("Stale")))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([first], database: url)
			#expect(throws: NativeWriteError.conflict(source.identity.documentID)) { try NativeLocalWorkspaceWriter.commitPrepared([stale], database: url) }
			#expect(try snapshot(database, id: source.identity.documentID) == first.snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 1)
		}
	}

	@Test func laterConflictRollsBackAllEarlierStreamsAndReceipts() throws {
		try withDatabase { url, database, streams in
			let first = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .copyrightTitle("First")))
			let second = try #require(try NativeLocalPatch.prepare(stream: streams[1], edit: .copyrightTitle("Second")))
			let external = try #require(try NativeLocalPatch.prepare(stream: streams[1], edit: .copyrightTitle("External")))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([external], database: url)
			#expect(throws: NativeWriteError.conflict(streams[1].identity.documentID)) { try NativeLocalWorkspaceWriter.commitPrepared([first, second], database: url) }
			#expect(try snapshot(database, id: streams[0].identity.documentID) == streams[0].snapshot)
			#expect(try snapshot(database, id: streams[1].identity.documentID) == external.snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 1)
		}
	}

	@Test func batchPreparationGroupsDocumentsAndFailsBeforeAnyPublication() throws {
		try withDatabase { url, database, streams in
			let workspace = NativeWorkspaceSnapshot(root: url.deletingLastPathComponent(), workspaceID: UUID(), metadata: [:], streams: streams)
			let operations: [NativePresentationOperation] = [
				.init(documentID: streams[0].identity.documentID, edit: .notes("First notes")),
				.init(documentID: streams[1].identity.documentID, edit: .copyrightTitle("Second title")),
				.init(documentID: streams[0].identity.documentID, edit: .copyrightTitle("First title")),
			]
			let invalid = operations + [.init(documentID: UUID(), edit: .notes("Missing"))]
			#expect(throws: NativeSemanticError.self) { try NativeLocalWorkspaceWriter.prepare(invalid, in: workspace) }
			#expect(try snapshot(database, id: streams[0].identity.documentID) == streams[0].snapshot)
			#expect(try snapshot(database, id: streams[1].identity.documentID) == streams[1].snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
			let patches = try NativeLocalWorkspaceWriter.prepare(operations, in: workspace)
			#expect(patches.map(\.identity.documentID) == streams.map(\.identity.documentID))
			let receipts = try NativeLocalWorkspaceWriter.commitPrepared(patches, database: url)
			#expect(receipts.count == 2)
			let first = NativeWorkspaceStream(identity: streams[0].identity, snapshot: patches[0].snapshot, versionVector: patches[0].versionVector, lastSharedVersionVector: nil)
			#expect(try first.protobufProjection().presentation().notes == "First notes")
			#expect(try first.protobufProjection().presentation().ccli.songTitle == "First title")
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 2)
		}
	}

	@Test func appLaunchDetectedBeforeCommitRollsBackTheWholeTransaction() throws {
		try withDatabase { url, database, streams in
			let patch = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .notes("Changed")))
			#expect(throws: NativeWriteError.activeWriters([app])) {
				try NativeLocalWorkspaceWriter.commitPrepared([patch], database: url) {
					try NativeLocalWorkspaceWriter.requireStoppedWriters(in: "\(service)\n\(child)\n\(app)", userID: 501, homeDirectory: home)
				}
			}
			#expect(try snapshot(database, id: streams[0].identity.documentID) == streams[0].snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
		}
	}

	@Test func operationIdentityCannotBeReusedForDifferentContent() throws {
		try withDatabase { url, database, streams in
			let operation = UUID()
			let first = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .notes("First"), operationID: operation))
			let second = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .notes("Second"), operationID: operation))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([first], database: url)
			#expect(throws: NativeWriteError.operationCollision(operation)) { try NativeLocalWorkspaceWriter.commitPrepared([second], database: url) }
			#expect(try snapshot(database, id: streams[0].identity.documentID) == first.snapshot)
		}
	}

	@Test func aChangedReferenceStreamRejectsTheTransactionBeforePublishingItsPatch() throws {
		try withDatabase { url, database, streams in
			let pending = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .notes("Pending deletion transaction")))
			let external = try #require(try NativeLocalPatch.prepare(stream: streams[1], edit: .notes("Reference source changed")))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([external], database: url)
			#expect(throws: NativeWriteError.conflict(streams[1].identity.documentID)) {
				try NativeLocalWorkspaceWriter.commitPrepared([pending], expectedReferenceStreams: streams, database: url)
			}
			#expect(try snapshot(database, id: streams[0].identity.documentID) == streams[0].snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 1)
		}
	}

	@Test func anAddedReferenceStreamRejectsTheTransactionBeforePublishingItsPatch() throws {
		try withDatabase { url, database, streams in
			let pending = try #require(try NativeLocalPatch.prepare(stream: streams[0], edit: .notes("Pending deletion transaction")))
			let added = UUID(), original = streams[1].identity.documentID.uuidString.replacingOccurrences(of: "-", with: "")
			try execute("""
			INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector,last_shared_version_vector_absence_reason,core_path_key)
			SELECT X'\(added.uuidString.replacingOccurrences(of: "-", with: ""))',scope,location_type,kind,'MISC/Added',availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector,last_shared_version_vector_absence_reason,'misc/added'
			FROM workspace_streams WHERE document_id=X'\(original)'
			""", database)
			#expect(throws: NativeWriteError.conflict(added)) {
				try NativeLocalWorkspaceWriter.commitPrepared([pending], expectedReferenceStreams: streams, database: url)
			}
			#expect(try snapshot(database, id: streams[0].identity.documentID) == streams[0].snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
		}
	}

	@Test func anAppliedDeletionReceiptRetriesWithoutRecheckingUnrelatedFutureContent() throws {
		try withDatabase { url, _, streams in
			let source = streams[0], id = UUID()
			let create = try #require(try NativeLocalPatch.prepare(stream: source, edit: .createArrangement(id: id, name: "Owned retry control", groups: [], select: true)))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([create], database: url)
			let created = NativeWorkspaceStream(identity: source.identity, snapshot: create.snapshot, versionVector: create.versionVector, lastSharedVersionVector: nil)
			let remove = try #require(try NativeLocalPatch.prepare(stream: created, edit: .removeArrangement(id)))
			_ = try NativeLocalWorkspaceWriter.commitPrepared([remove], database: url)
			let deleted = NativeWorkspaceStream(identity: source.identity, snapshot: remove.snapshot, versionVector: remove.versionVector, lastSharedVersionVector: nil)
			var unknownID = source.identity; unknownID.documentID = UUID(); unknownID.kind = "FutureRoot"
			let unknown = NativeWorkspaceStream(identity: unknownID, snapshot: source.snapshot, versionVector: source.versionVector, lastSharedVersionVector: nil)
			let current = NativeWorkspaceSnapshot(root: url.deletingLastPathComponent(), workspaceID: UUID(), metadata: [:], streams: [deleted, streams[1], unknown])
			let receipts = try NativeLocalWorkspaceWriter.commitPrepared([remove], arrangementReferenceSnapshot: current, database: url)
			#expect(receipts.count == 1 && receipts.first?.alreadyApplied == true)
		}
	}

	private func withDatabase(_ body: (URL, OpaquePointer, [NativeWorkspaceStream]) throws -> Void) throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let directory = root.appendingPathComponent("DocumentStore")
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: root) }
		let url = directory.appendingPathComponent("workspace-v1.sqlite3")
		var pointer: OpaquePointer?
		#expect(sqlite3_open(url.path, &pointer) == SQLITE_OK)
		let database = try #require(pointer)
		defer { sqlite3_close(database) }
		try execute(String(contentsOf: fixtures.appendingPathComponent("schema-9.sql"), encoding: .utf8), database)
		let data = try Data(contentsOf: fixtures.appendingPathComponent("Persistence/before.loro"))
		var streams: [NativeWorkspaceStream] = []
		for index in 0 ..< 2 {
			let document = LoroDoc()
			_ = try document.import(bytes: data)
			let id = index == 0 ? try #require(UUID(uuidString: "4eb485bd-667d-56db-9525-779a88cfce0f")) : UUID()
			if index == 1 {
				try document.getMap(id: "root").insert(key: "uuid", v: id.uuidString)
			}
			let snapshot = try document.exportSnapshot()
			let vector = document.oplogVv().encode()
			let hash = Data(SHA256.hash(data: snapshot))
			let path = index == 0 ? "MISC/ProCRUDTarget22Acceptance" : "MISC/Second"
			try execute("""
			INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector,last_shared_version_vector_absence_reason,core_path_key)
			VALUES(X'\(id.uuidString.replacingOccurrences(of: "-", with: ""))',0,1,'Presentation','\(path)',0,X'\(hex(snapshot))',X'\(hex(vector))',X'\(hex(hash))',\(snapshot.count),0,NULL,2,'\(path.lowercased())')
			""", database)
			streams.append(.init(identity: .init(documentID: id, scope: .shared, kind: "Presentation", corePath: path, availability: .available, byteCount: Int64(snapshot.count), sha256: hex(hash), updatedAtMilliseconds: 0), snapshot: snapshot, versionVector: vector, lastSharedVersionVector: nil))
		}
		try body(url, database, streams)
	}

	private func execute(_ sql: String, _ database: OpaquePointer) throws {
		let result = sqlite3_exec(database, sql, nil, nil, nil)
		guard result == SQLITE_OK else { throw NativeWriteError.database(code: result, message: String(cString: sqlite3_errmsg(database))) }
	}

	private func scalar(_ database: OpaquePointer, _ sql: String) throws -> Int64 {
		var pointer: OpaquePointer?
		#expect(sqlite3_prepare_v2(database, sql, -1, &pointer, nil) == SQLITE_OK)
		let statement = try #require(pointer)
		defer { sqlite3_finalize(statement) }
		#expect(sqlite3_step(statement) == SQLITE_ROW)
		return sqlite3_column_int64(statement, 0)
	}

	private func snapshot(_ database: OpaquePointer, id: UUID) throws -> Data {
		var pointer: OpaquePointer?
		let sql = "SELECT snapshot FROM workspace_streams WHERE document_id=X'\(id.uuidString.replacingOccurrences(of: "-", with: ""))' AND scope=0"
		#expect(sqlite3_prepare_v2(database, sql, -1, &pointer, nil) == SQLITE_OK)
		let statement = try #require(pointer)
		defer { sqlite3_finalize(statement) }
		#expect(sqlite3_step(statement) == SQLITE_ROW)
		return try #require(WorkspaceDatabase.data(statement, 0))
	}

	private func hex(_ data: Data) -> String {
		data.map { String(format: "%02x", $0) }.joined()
	}

	private var fixtures: URL {
		URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/ProPresenter22/Native")
	}
}

extension NativeLocalTransactionTests {
	private struct CloudFixture {
		let root: URL
		let registry: URL
		let id: UUID
		let streams: [NativeWorkspaceStream]

		var imprint: URL {
			root.appendingPathComponent("imprint.cloud")
		}

		var database: URL {
			root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
		}

		func registration() throws -> NativeWriteRegistration {
			try NativeWriteRegistration(root: root, registry: registry)
		}
	}

	private func withCloudWorkspace(_ body: (CloudFixture, OpaquePointer) throws -> Void) throws {
		try withDatabase { url, database, streams in
			let store = url.deletingLastPathComponent()
			let root = store.deletingLastPathComponent().resolvingSymlinksInPath()
			let registry = root.appendingPathComponent("registry-v1.sqlite3")
			let workspaceID = UUID(), cloudID = UUID()
			try Data(workspaceID.uuidString.utf8).write(to: store.appendingPathComponent("workspace-id"))
			try Data("sqlite-v1".utf8).write(to: store.appendingPathComponent("workspace-storage-v1"))
			let entries = Dictionary(uniqueKeysWithValues: streams.map {
				($0.identity.documentID.uuidString.lowercased(), ["uploaded": true, "path": $0.identity.corePath ?? ""] as [String: Any])
			})
			let data = try JSONSerialization.data(withJSONObject: ["timestamp": 1, "documents": ["presentations": entries, "themes": [:]]])
			try data.write(to: root.appendingPathComponent("imprint.cloud"))
			try execute("""
			ATTACH DATABASE '\(registry.path)' AS registry;
			CREATE TABLE registry.workspaces(local_uuid,root_path,display_name,cloud_uuid,schema_version,availability);
			INSERT INTO registry.workspaces VALUES ('\(workspaceID)','\(root.path)','Sample','\(cloudID)','22.9.0','local');
			UPDATE workspace_streams SET last_shared_version_vector=version_vector,last_shared_version_vector_absence_reason=NULL;
			""", database)
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			try body(.init(root: root, registry: registry, id: cloudID, streams: snapshot.streams), database)
		}
	}

	@Test func registrationInfersCloudIdentityAndRejectsInconsistentEvidence() throws {
		try withCloudWorkspace { fixture, database in
			let registration = try fixture.registration()
			#expect(registration.cloud?.id == fixture.id)
			#expect(throws: NativeWriteError.localWorkspaceRequired) { try registration.requireLocal() }
			try execute("UPDATE registry.workspaces SET availability='unavailable'", database)
			#expect(throws: NativeWriteError.notRegisteredLocalWorkspace) { try fixture.registration() }
			try execute("UPDATE registry.workspaces SET availability='local',cloud_uuid='invalid'", database)
			#expect(throws: NativeWriteError.cloudRegistrationMismatch) { try fixture.registration() }
			try execute("UPDATE registry.workspaces SET cloud_uuid=NULL", database)
			#expect(throws: NativeWriteError.cloudRegistrationMismatch) { try fixture.registration() }
			try FileManager.default.removeItem(at: fixture.imprint)
			let local = try fixture.registration()
			#expect(local.cloud == nil)
			try local.requireLocal()
			#expect(throws: NativeWriteError.cloudRegistrationMismatch) { try registration.revalidate(root: fixture.root, registry: fixture.registry) }
			try execute("UPDATE registry.workspaces SET cloud_uuid='\(fixture.id)'", database)
			#expect(throws: NativeWriteError.invalidCloudImprint) { try fixture.registration() }
			try Data("invalid".utf8).write(to: fixture.imprint)
			#expect(throws: NativeWriteError.invalidCloudImprint) { try fixture.registration() }
		}
	}

	@Test func cloudWritesIgnoreRegistrySchemaVersion() throws {
		try withCloudWorkspace { fixture, database in
			try execute("UPDATE registry.workspaces SET schema_version='22.6.0'", database)
			let registration = try fixture.registration()
			let patch = try #require(try NativeLocalPatch.prepare(stream: fixture.streams[0], edit: .copyrightTitle("New title")))
			try execute("UPDATE registry.workspaces SET schema_version='unknown'", database)
			let receipts = try NativeLocalWorkspaceWriter.commitPrepared([patch], database: fixture.database, cloud: registration.cloud) {
				try registration.revalidate(root: fixture.root, registry: fixture.registry)
			}
			let receipt = try #require(receipts.first)
			#expect(receipt.cloudID == fixture.id)
			#expect(receipt.cloudSync == .pending)
		}
	}

	@Test func conversionAppliesOnTheNextWriteAndCloudIdentityChangesRollBack() throws {
		try withCloudWorkspace { fixture, database in
			let imprint = try Data(contentsOf: fixture.imprint)
			try FileManager.default.removeItem(at: fixture.imprint)
			try execute("UPDATE registry.workspaces SET cloud_uuid=NULL", database)
			let local = try fixture.registration()
			#expect(local.cloud == nil)

			try execute("UPDATE registry.workspaces SET cloud_uuid='\(fixture.id)'", database)
			try imprint.write(to: fixture.imprint)
			#expect(throws: NativeWriteError.cloudRegistrationMismatch) { try local.revalidate(root: fixture.root, registry: fixture.registry) }
			let converted = try fixture.registration()
			#expect(converted.cloud?.id == fixture.id)
			let stream = fixture.streams[0]
			let patch = try #require(try NativeLocalPatch.prepare(stream: stream, edit: .copyrightTitle("After conversion")))
			let replacement = UUID()
			#expect(throws: NativeWriteError.cloudRegistrationMismatch) {
				try NativeLocalWorkspaceWriter.commitPrepared([patch], database: fixture.database, cloud: converted.cloud) {
					try execute("UPDATE registry.workspaces SET cloud_uuid='\(replacement)'", database)
					try converted.revalidate(root: fixture.root, registry: fixture.registry)
				}
			}
			#expect(try snapshot(database, id: stream.identity.documentID) == stream.snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
			#expect(try fixture.registration().cloud?.id == replacement)
		}
	}

	@Test func cloudCommitPreservesConfirmationAndReportsInclusionAfterLaterEdits() throws {
		try withCloudWorkspace { fixture, database in
			let cloud = try #require(try fixture.registration().cloud)
			let source = fixture.streams[0]
			let original = try #require(source.versionVector)
			let patch = try #require(try NativeLocalPatch.prepare(stream: source, edit: .copyrightTitle("First edit")))
			let receipt = try #require(try NativeLocalWorkspaceWriter.commitPrepared([patch], database: fixture.database, cloud: cloud).first)
			#expect(receipt.cloudID == fixture.id && receipt.cloudSync == .pending)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_streams WHERE last_shared_version_vector=X'\(hex(original))' AND last_shared_version_vector_absence_reason IS NULL AND version_vector!=last_shared_version_vector") == 1)
			let retry = try #require(try NativeLocalWorkspaceWriter.commitPrepared([patch], database: fixture.database, cloud: cloud).first)
			#expect(retry.alreadyApplied && retry.cloudSync == .unverified)
			let read = { try NativeCloudSyncStatus.read(operationID: receipt.operationID, in: fixture.root) }
			#expect(try read().cloudSync == .pending)
			let updated = try NativeWorkspaceSnapshot.read(from: fixture.root).streams[0]
			#expect(try NativeLocalPatch.prepare(stream: updated, edit: .copyrightTitle("First edit")) == nil)
			let next = try #require(try NativeLocalPatch.prepare(stream: updated, edit: .copyrightTitle("Second edit")))
			#expect(throws: NativeWriteError.unconfirmedCloudDocument(source.identity.documentID)) {
				try NativeLocalWorkspaceWriter.commitPrepared([next], database: fixture.database, cloud: cloud)
			}
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 1)

			// Simulate native acknowledgement, then advance past the original receipt.
			try execute("UPDATE workspace_streams SET last_shared_version_vector=version_vector", database)
			_ = try NativeLocalWorkspaceWriter.commitPrepared([next], database: fixture.database, cloud: cloud)
			#expect(try read().cloudSync == .confirmed)
			#expect(try NativeCloudSyncStatus.read(operationID: next.operationID, in: fixture.root).cloudSync == .pending)
			try execute("UPDATE workspace_streams SET last_shared_version_vector=version_vector", database)
			#expect(try read().cloudSync == .confirmed)
			try execute("UPDATE workspace_streams SET last_shared_version_vector=NULL,last_shared_version_vector_absence_reason=2", database)
			#expect(try read().cloudSync == .unverified)
			#expect(throws: NativeWorkspaceError.self) { try NativeCloudSyncStatus.read(operationID: UUID(), in: fixture.root) }
		}
	}

	@Test func sharedHistoryCannotConfirmCatalogMovesOrRemovals() throws {
		try withCloudWorkspace { fixture, _ in
			let cloud = try #require(try fixture.registration().cloud)
			let workspace = try NativeWorkspaceSnapshot.read(from: fixture.root)
			let original = fixture.streams[0]
			var moved = original.identity
			moved.corePath = "MISC/Moved"
			let relocated = NativeWorkspaceStream(identity: moved, snapshot: original.snapshot, versionVector: original.versionVector, lastSharedVersionVector: original.lastSharedVersionVector)
			let move = try #require(try NativeLocalPatch.transition(from: original, to: relocated, workspace: workspace))
			let remove = try #require(try NativeLocalPatch.transition(from: fixture.streams[1], to: nil, workspace: workspace))
			let receipts = try NativeLocalWorkspaceWriter.commitPrepared([move, remove], database: fixture.database, cloud: cloud)
			#expect(receipts.map(\.operationKind) == ["move-document", "remove-document"])
			for receipt in receipts {
				#expect(receipt.cloudSync == .pending)
				let status = try NativeCloudSyncStatus.read(operationID: receipt.operationID, in: fixture.root)
				#expect(status.documentID == receipt.documentID && status.workspaceID == workspace.workspaceID)
				#expect(status.operationKind == receipt.operationKind && status.cloudSync == .unverified)
			}
		}
	}

	@Test func cloudCatalogRequiresTheExactUploadedCollectionEntryButOmitsIntrinsicPlaylists() throws {
		try withCloudWorkspace { fixture, _ in
			let source = fixture.streams[0]
			let key = source.identity.documentID.uuidString.lowercased()
			let path = try #require(source.identity.corePath)
			for (uploaded, storedPath) in [(false, path), (true, "MISC/Other")] {
				let entry: [String: Any] = ["uploaded": uploaded, "path": storedPath]
				let data = try JSONSerialization.data(withJSONObject: ["timestamp": 1, "documents": ["presentations": [key: entry], "themes": [:]]])
				try data.write(to: fixture.imprint)
				let cloud = try #require(try fixture.registration().cloud)
				#expect(throws: NativeWriteError.invalidCloudImprint) { try cloud.verify(source) }
				var identity = source.identity
				identity.kind = "PlaylistLibrary"
				identity.corePath = nil
				try cloud.verify(.init(identity: identity, snapshot: source.snapshot, versionVector: source.versionVector, lastSharedVersionVector: source.versionVector))
			}
		}
	}

	@Test func cloudBatchRollsBackIfConfirmationOrImprintChanges() throws {
		try withCloudWorkspace { fixture, database in
			let registration = try fixture.registration()
			let cloud = try #require(registration.cloud)
			let first = fixture.streams[0], second = fixture.streams[1]
			let patches = try fixture.streams.map { try #require(try NativeLocalPatch.prepare(stream: $0, edit: .copyrightTitle("Atomic"))) }
			for assignment in ["last_shared_version_vector=NULL", "last_shared_version_vector=X'FF'", "last_shared_version_vector=version_vector,last_shared_version_vector_absence_reason=2"] {
				try execute("UPDATE workspace_streams SET \(assignment) WHERE core_path='MISC/Second'", database)
				#expect(throws: NativeWriteError.unconfirmedCloudDocument(second.identity.documentID)) {
					try NativeLocalWorkspaceWriter.commitPrepared(patches, database: fixture.database, cloud: cloud)
				}
				#expect(try snapshot(database, id: first.identity.documentID) == first.snapshot)
				#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
			}
			try execute("UPDATE workspace_streams SET last_shared_version_vector=version_vector,last_shared_version_vector_absence_reason=NULL", database)
			let original = try Data(contentsOf: fixture.imprint)
			#expect(throws: NativeWriteError.invalidCloudImprint) {
				try NativeLocalWorkspaceWriter.commitPrepared(patches, database: fixture.database, cloud: cloud) {
					// Even a change outside the decoded fields invalidates the pinned catalog.
					try (original + Data("\n".utf8)).write(to: fixture.imprint)
					try registration.revalidate(root: fixture.root, registry: fixture.registry)
				}
			}
			#expect(try snapshot(database, id: first.identity.documentID) == first.snapshot)
			#expect(try snapshot(database, id: second.identity.documentID) == second.snapshot)
			#expect(try scalar(database, "SELECT count(*) FROM workspace_operation_receipts") == 0)
			try Data(#"{"timestamp":2,"documents":{"presentations":{},"themes":{}}}"#.utf8).write(to: fixture.imprint)
			let missing = try #require(try fixture.registration().cloud)
			#expect(throws: NativeWriteError.invalidCloudImprint) { try missing.verify(first) }
		}
	}
}
