import CSQLite
import Foundation

public enum NativeWriteError: Error, CustomStringConvertible, Sendable, Equatable {
	case activeWriters([String])
	case notRegisteredLocalWorkspace
	case localWorkspaceRequired
	case cloudRegistrationMismatch
	case invalidCloudImprint
	case unconfirmedCloudDocument(UUID)
	case conflict(UUID)
	case operationCollision(UUID)
	case database(code: Int32, message: String)
	case invalidBatch

	public var description: String {
		switch self {
		case let .activeWriters(writers): "Quit ProPresenter and wait for these processes to exit before retrying the local edit.\n\(writers.joined(separator: "\n"))"
		case .notRegisteredLocalWorkspace: "Native writes require one matching, locally available native workspace registration."
		case .localWorkspaceRequired: "This operation requires a local workspace without Cloud sync."
		case .cloudRegistrationMismatch: "The Cloud registration changed or is inconsistent with the workspace."
		case .invalidCloudImprint: "Missing, changed or inconsistent Cloud catalog. Open the workspace in ProPresenter and verify sync before retrying."
		case let .unconfirmedCloudDocument(id): "Cloud document \(id) has no matching confirmed history. Open this workspace in ProPresenter, let it sync, then quit before retrying."
		case let .conflict(id): "Native document \(id) changed after preparation. Reload before applying the edit."
		case let .operationCollision(id): "Native operation ID \(id) already has a different receipt."
		case let .database(code, message): "Cannot commit native workspace transaction (SQLite \(code)): \(message)"
		case .invalidBatch: "A native transaction requires distinct document and operation identities."
		}
	}
}

public struct NativeLocalCommitReceipt: Codable, Sendable, Equatable {
	public let operationID: UUID
	public let documentID: UUID
	public let scope: NativeWorkspaceStream.Scope
	public let workspaceID: UUID?
	public let versionVector: Data
	public let alreadyApplied: Bool
	public let unchanged: Bool
	public let operationKind: String
	/// A new Cloud edit is durable locally. Only ProPresenter can confirm sync.
	public let cloudID: UUID?
	public let cloudSync: NativeCloudSyncStatus.Status?

	init(patch: NativeLocalPatch, alreadyApplied: Bool, cloudID: UUID?) {
		self.init(member: .init(patch), alreadyApplied: alreadyApplied, workspaceID: patch.workspaceID, cloudID: cloudID)
	}

	init(member: NativeBatchRequest.Member, alreadyApplied: Bool, workspaceID: UUID?, cloudID: UUID?) {
		operationID = member.operationID
		documentID = member.key.documentID
		scope = member.key.scope
		self.workspaceID = workspaceID
		versionVector = member.vector
		unchanged = member.unchanged
		operationKind = member.kind
		self.alreadyApplied = alreadyApplied
		self.cloudID = cloudID
		cloudSync = cloudID == nil || scope == .client || unchanged ? nil : (alreadyApplied ? .unverified : .pending)
	}
}

public struct NativePresentationOperation: Codable, Sendable, Equatable {
	public let documentID: UUID
	public let scope: NativeWorkspaceStream.Scope
	public var key: NativeStreamKey {
		.init(documentID: documentID, scope: scope)
	}

	public let edit: NativePresentationEdit

	public init(documentID: UUID, scope: NativeWorkspaceStream.Scope = .shared, edit: NativePresentationEdit) {
		self.scope = scope
		self.documentID = documentID
		self.edit = edit
	}
}

public enum NativeLocalWorkspaceWriter {
	struct PreparedWrite {
		let patches: [NativeLocalPatch]
		var referenceReadSet: [NativeWorkspaceStream]?
		var deletionContext: NativeWorkspaceSnapshot?
	}

	public static func applyPlanningCenterSequence(in root: URL, registry: URL, playlistStreamID: UUID, itemID: UUID, presentationID: UUID, arrangementID: UUID, name: String, linkedItemID: UUID) throws -> [NativeLocalCommitReceipt] {
		try write(to: root, registry: registry) { snapshot in
			let sequence = try NativePlanningCenterSequence(snapshot: snapshot, playlistStreamID: playlistStreamID, itemID: itemID, presentationID: presentationID, arrangementID: arrangementID, name: name, linkedItemID: linkedItemID)
			var prepared = try prepareTransaction(sequence.operations, in: snapshot)
			prepared.referenceReadSet = snapshot.streams
			return prepared
		}
	}

	/// Local-only offline setup for the contributor harness. SQLite may initialize
	/// WAL sidecars. Ordinary read-only inspection never takes this path.
	public static func withOfflineWriteAccess<T>(to root: URL, registry: URL, body: (NativeWorkspaceSnapshot) throws -> T) throws -> T {
		try withOfflineWorkspace(to: root, registry: registry, localOnly: true) { snapshot, _, _ in try body(snapshot) }
	}

	/// Resolve any interrupted publication without applying a new batch.
	public static func recover(in root: URL, registry: URL) throws -> [UUID] {
		try withOfflineWorkspace(to: root, registry: registry, localOnly: false) { _, _, recovered in recovered }
	}

	private static func withOfflineWorkspace<T>(to root: URL, registry: URL, localOnly: Bool, body: (NativeWorkspaceSnapshot, NativeWriteRegistration, [UUID]) throws -> T) throws -> T {
		try requireStoppedWriters()
		let root = root.resolvingSymlinksInPath()
		let inspection = try WorkspaceInspector.detectStorage(root)
		guard inspection.storage == .nativeLoro, inspection.storageMarker == "sqlite-v1" else { throw NativeWriteError.notRegisteredLocalWorkspace }
		let registryContext = try NativeTransactionDatabase(url: registry)
		_ = try registryContext.query("PRAGMA user_version") { sqlite3_column_int64($0, 0) }
		let registration = try NativeWriteRegistration(root: root, registry: registry)
		if localOnly {
			try registration.requireLocal()
		}
		let workspaceContext = try NativeTransactionDatabase(url: root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3"))
		_ = try workspaceContext.query("PRAGMA user_version") { sqlite3_column_int64($0, 0) }
		return try withExtendedLifetime((registryContext, workspaceContext)) {
			var recovered: [UUID] = []
			if FileManager.default.fileExists(atPath: root.appendingPathComponent(".pro-crud/files-v1").path) {
				guard try NativeWorkspaceSnapshot.openStore(at: root).0 == registration.workspaceID else { throw NativeWriteError.notRegisteredLocalWorkspace }
				try workspaceContext.execute("BEGIN IMMEDIATE")
				defer { try? workspaceContext.execute("ROLLBACK") }
				try registration.revalidate(root: root, registry: registry)
				try requireStoppedWriters()
				try NativeStoreLayout.inspect(workspaceContext).requireWrite()
				recovered = try NativeFileTransaction.recover(root: root, workspaceID: registration.workspaceID, database: workspaceContext)
			}
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			guard snapshot.workspaceID == registration.workspaceID else { throw NativeWriteError.notRegisteredLocalWorkspace }
			try snapshot.store.requireWrite()
			return try body(snapshot, registration, recovered)
		}
	}

	/// Offline Presentation operations retain existing history.
	/// Media files, library locations, client streams and shared-version
	/// bookkeeping are not replaced.
	public static func edit(_ edit: NativePresentationEdit, documentID: UUID, in root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try apply([.init(documentID: documentID, edit: edit)], in: root, registry: registry)
	}

	/// The contributor harness must remain local-only even if the registration
	/// changed after its preflight.
	package static func editLocal(_ edit: NativePresentationEdit, documentID: UUID, in root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try write(to: root, registry: registry, localOnly: true) { snapshot in
			try prepareTransaction([.init(documentID: documentID, edit: edit)], in: snapshot)
		}
	}

	/// Prepare every operation against one consistent snapshot, then publish all
	/// changed documents and their receipts in one transaction.
	public static func apply(_ operations: [NativePresentationOperation], in root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try apply(NativeEditBatch(operations: operations), in: root, registry: registry)
	}

	public static func apply(_ batch: NativeEditBatch, in root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try applyReporting(batch, in: root, registry: registry).receipts
	}

	public static func applyReporting(_ batch: NativeEditBatch, in root: URL, registry: URL) throws -> NativeEditResult {
		_ = try batch.validated()
		return try withOfflineWorkspace(to: root, registry: registry, localOnly: false) { snapshot, registration, _ in
			try batch.recheckInputs(registry: registry, checkRevision: false)
			let request = try NativeBatchRequest(batch, snapshot: snapshot, cloudID: registration.cloud?.id)
			if let replay = try request?.replay(in: snapshot) {
				return replay
			}
			let plan = try NativeBatchPreparation(batch: batch.forLocalEditing, snapshot: snapshot, collectIssues: false, cloud: registration.cloud, reportChanges: true)
			var patches = plan.patches
			if let request {
				if patches.isEmpty, let first = batch.operations.first, let stream = snapshot.streams.first(where: { $0.identity.key == first.key }) {
					try patches.append(.unchanged(stream: stream, workspaceID: snapshot.workspaceID, operationID: request.batchID))
				}
				for index in patches.indices {
					patches[index].operationID = request.operationID(for: patches[index].identity.key, first: index == 0)
				}
			}
			let database = snapshot.root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let receipts = try commitPrepared(patches, expectedReferenceStreams: snapshot.streams, database: database, cloud: registration.cloud, request: request, expectedStore: snapshot.store, expectedMetadata: snapshot.metadata, files: plan.files, assetReadSet: plan.assetReadSet) {
				try Task.checkCancellation()
				try batch.recheckInputs(registry: registry)
				try registration.revalidate(root: snapshot.root, registry: registry)
				try requireStoppedWriters()
			}
			return .init(snapshot: snapshot, batch: batch, outcomes: plan.outcomes, receipts: receipts)
		}
	}

	static func prepare(_ operations: [NativePresentationOperation], in snapshot: NativeWorkspaceSnapshot) throws -> [NativeLocalPatch] {
		try prepareTransaction(operations, in: snapshot).patches
	}

	static func prepareTransaction(_ operations: [NativePresentationOperation], in snapshot: NativeWorkspaceSnapshot) throws -> PreparedWrite {
		let result = try NativeBatchPreparation(batch: .init(operations: operations), snapshot: snapshot, collectIssues: false)
		return .init(patches: result.patches, referenceReadSet: snapshot.streams)
	}

	public static func commit(_ patches: [NativeLocalPatch], to root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try write(to: root, registry: registry) { snapshot in
			guard patches.allSatisfy({ $0.workspaceID == nil || $0.workspaceID == snapshot.workspaceID }) else { throw NativeWriteError.notRegisteredLocalWorkspace }
			return PreparedWrite(patches: patches, deletionContext: snapshot)
		}
	}

	private static func write(to root: URL, registry: URL, localOnly: Bool = false, verifyInputs: () throws -> Void = {}, prepare: (NativeWorkspaceSnapshot) throws -> PreparedWrite) throws -> [NativeLocalCommitReceipt] {
		try withOfflineWorkspace(to: root, registry: registry, localOnly: localOnly) { snapshot, registration, _ in
			let batch = try prepare(snapshot)
			let database = snapshot.root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			return try commitPrepared(batch.patches, expectedReferenceStreams: batch.referenceReadSet, arrangementReferenceSnapshot: batch.deletionContext, database: database, cloud: registration.cloud, expectedStore: snapshot.store, expectedMetadata: snapshot.metadata) {
				try Task.checkCancellation()
				try verifyInputs()
				try registration.revalidate(root: snapshot.root, registry: registry)
				try requireStoppedWriters()
			}
		}
	}

	static func requireStoppedWriters() throws {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: "/bin/ps")
		process.arguments = ["-axww", "-o", "uid=,pid=,ppid=,comm="]
		let pipe = Pipe()
		process.standardOutput = pipe
		try process.run()
		let data = pipe.fileHandleForReading.readDataToEndOfFile()
		process.waitUntilExit()
		guard process.terminationStatus == 0 else { throw NativeWriteError.database(code: process.terminationStatus, message: "Cannot inspect workspace writers.") }
		try requireStoppedWriters(in: String(decoding: data, as: UTF8.self), userID: getuid(), homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
	}

	static func requireStoppedWriters(in processes: String, userID: uid_t, homeDirectory: URL) throws {
		let directory = homeDirectory.appendingPathComponent("Library/Application Support/RenewedVision/ProPresenter/Helpers/Workspaces").path
		let snapshots = "ProPresenter Helper (Snapshots)"
		var servicePIDs = Set<Substring>()
		var snapshotProcesses: [(parent: Substring, line: Substring)] = []
		var writers: [String] = []
		for line in processes.split(separator: "\n") {
			let columns = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
			guard columns.count == 4 else { continue }
			let path = columns[3]
			guard let name = path.split(separator: "/").last,
			      name == "ProPresenter" || name.hasPrefix("ProPresenter Helper (") || path.contains("/Helpers/Workspaces/")
			else { continue }
			let currentUser = columns[0] == String(userID)
			let pid = columns[1], parent = columns[2]
			if currentUser, parent == "1", path == "\(directory)/ProPresenter Helper (Workspaces)" {
				servicePIDs.insert(pid)
			} else if currentUser, path == snapshots || path == "\(directory)/\(snapshots)" {
				// macOS can report only the child's name. Match its parent regardless of ps row order.
				snapshotProcesses.append((parent, line))
			} else {
				writers.append(String(line))
			}
		}
		for child in snapshotProcesses where !servicePIDs.contains(child.parent) {
			writers.append(String(child.line))
		}
		guard writers.isEmpty else { throw NativeWriteError.activeWriters(writers) }
	}

	private static func verifyReferenceReadSet(_ expected: [NativeWorkspaceStream], database: NativeTransactionDatabase) throws {
		let current = try database.query("""
		SELECT document_id, scope, kind, core_path, availability, snapshot,
		       version_vector, sha256, byte_count, updated_at_ms, last_shared_version_vector, location_type, core_path_key, last_shared_version_vector_absence_reason
		FROM workspace_streams
		""", row: NativeWorkspaceSnapshot.readStoredStream)
		func key(_ stream: NativeWorkspaceStream) -> String {
			"\(stream.identity.documentID):\(stream.identity.scope.rawValue)"
		}
		let byID = Dictionary(uniqueKeysWithValues: current.map { (key($0), $0) })
		let expectedIDs = Set(expected.map(key))
		if let added = current.first(where: { !expectedIDs.contains(key($0)) }) {
			throw NativeWriteError.conflict(added.identity.documentID)
		}
		for original in expected {
			guard let actual = byID[key(original)], actual.snapshot == original.snapshot, actual.versionVector == original.versionVector,
			      actual.lastSharedVersionVector == original.lastSharedVersionVector,
			      original.storage == nil || original.storage == actual.storage,
			      actual.identity.updatedAtMilliseconds == original.identity.updatedAtMilliseconds,
			      actual.identity.kind == original.identity.kind, actual.identity.corePath == original.identity.corePath,
			      actual.identity.availability == original.identity.availability
			else { throw NativeWriteError.conflict(original.identity.documentID) }
		}
	}

	/// An ordered draft collapses intermediate names into one patch per
	/// document. Release the outgoing unique keys inside the transaction
	/// so a move can reuse another document's name, including in a cycle.
	/// Keep the paths themselves for the conflict checks below.
	private static func releaseCatalogKeys(_ patches: [NativeLocalPatch], database: NativeTransactionDatabase) throws {
		for patch in patches {
			switch patch.mutation {
			case .relocate, .remove:
				try database.execute("""
				UPDATE workspace_streams SET core_path_key=NULL
				WHERE document_id=? AND scope=? AND location_type=1
				  AND NOT EXISTS (SELECT 1 FROM workspace_operation_receipts WHERE operation_id=?)
				""", [.blob(uuidBytes(patch.identity.documentID)), .integer(Int64(patch.identity.scope.rawValue)), .blob(uuidBytes(patch.operationID))])
			case .insert, .update, .unchanged: continue
			}
		}
	}

	/// Internal transaction primitive also used with isolated schema-9 fixtures.
	/// The public entry point always checks live writers and the selected registration.
	static func commitPrepared(_ patches: [NativeLocalPatch], expectedReferenceStreams: [NativeWorkspaceStream]? = nil, arrangementReferenceSnapshot: NativeWorkspaceSnapshot? = nil, database url: URL, cloud: NativeCloudWorkspace? = nil, request: NativeBatchRequest? = nil, expectedStore: NativeStoreLayout? = nil, expectedMetadata: [String: String]? = nil, files: [NativeFilePlan] = [], assetReadSet: NativeAssetReadSet? = nil, beforeCommit: () throws -> Void = {}) throws -> [NativeLocalCommitReceipt] {
		guard !patches.isEmpty else { try beforeCommit(); return [] }
		guard Set(patches.map(\.operationID)).count == patches.count, Set(patches.map(\.identity.key)).count == patches.count else { throw NativeWriteError.invalidBatch }
		let database = try NativeTransactionDatabase(url: url)
		try database.execute("BEGIN IMMEDIATE")
		defer { try? database.execute("ROLLBACK") }
		let store = try NativeStoreLayout.inspect(database)
		if let expectedStore, expectedStore != store, let patch = patches.first {
			throw NativeWriteError.conflict(patch.identity.documentID)
		}
		try store.requireWrite(for: patches)
		if let expectedMetadata {
			let current = try database.query("SELECT key,value FROM workspace_metadata") { (WorkspaceDatabase.text($0, 0) ?? "", WorkspaceDatabase.text($0, 1) ?? "") }
			if Dictionary(uniqueKeysWithValues: current) != expectedMetadata, let patch = patches.first {
				throw NativeWriteError.conflict(patch.identity.documentID)
			}
		}
		if let expectedReferenceStreams {
			try verifyReferenceReadSet(expectedReferenceStreams, database: database)
		}
		if let arrangementReferenceSnapshot {
			// Receipt retries do not repeat deletion or apply an old snapshot over
			// later edits. Check graph dependencies only for pending operations.
			let pending = try patches.filter { patch in
				try database.query("SELECT 1 FROM workspace_operation_receipts WHERE operation_id=?", [.blob(uuidBytes(patch.operationID))]) { _ in true }.isEmpty
			}
			if pending.contains(where: \.needsReferenceGraph) {
				let after = pending.reduce(arrangementReferenceSnapshot) { $0.replacing($1) }
				try NativeWorkspaceReferences.validate(before: arrangementReferenceSnapshot, after: after, changed: Set(pending.map(\.identity.key)))
				try verifyReferenceReadSet(arrangementReferenceSnapshot.streams, database: database)
			}
			if let readSet = try NativeArrangementDeletion.validate(pending, in: arrangementReferenceSnapshot) {
				try verifyReferenceReadSet(readSet, database: database)
			}
			if let readSet = try NativePlaylistDeletion.validate(pending, in: arrangementReferenceSnapshot) {
				try verifyReferenceReadSet(readSet, database: database)
			}
		}
		for patch in patches where expectedReferenceStreams == nil && patch.referenceReadSet != nil {
			let pending = try database.query("SELECT 1 FROM workspace_operation_receipts WHERE operation_id=?", [.blob(uuidBytes(patch.operationID))]) { _ in true }.isEmpty
			if pending, let expected = patch.referenceReadSet {
				try verifyReferenceReadSet(expected, database: database)
			}
		}

		try releaseCatalogKeys(patches, database: database)
		let context = try request?.context(patches.map(NativeBatchRequest.Member.init), resources: files.map(\.change)) ?? Data(repeating: 0, count: 32)
		var receipts: [NativeLocalCommitReceipt] = []
		let root = url.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
		var staged: [URL] = []
		var committed = false
		defer {
			if !committed {
				for file in staged {
					try? FileManager.default.removeItem(at: file)
				}
			}
		}
		for patch in patches {
			try Task.checkCancellation()
			let operation = uuidBytes(patch.operationID)
			let id = uuidBytes(patch.identity.documentID)
			let scope = Int64(patch.identity.scope.rawValue)
			let existing = try database.query("SELECT document_id, scope, operation_kind, payload_fingerprint, durable_version_vector, operation_context_fingerprint, disposition FROM workspace_operation_receipts WHERE operation_id=?", [.blob(operation)]) { row in
				(WorkspaceDatabase.data(row, 0), sqlite3_column_int(row, 1), WorkspaceDatabase.text(row, 2), WorkspaceDatabase.data(row, 3), WorkspaceDatabase.data(row, 4), WorkspaceDatabase.data(row, 5), sqlite3_column_int(row, 6))
			}.first
			if let existing {
				guard existing.0 == id, existing.1 == scope, existing.2 == patch.mutation.operationKind, existing.3 == patch.payloadFingerprint, existing.4 == patch.versionVector, existing.5 == context, existing.6 == (patch.mutation == .unchanged ? 1 : 0) else { throw NativeWriteError.operationCollision(patch.operationID) }
				receipts.append(.init(patch: patch, alreadyApplied: true, cloudID: cloud?.id))
				continue
			}
			let current = try database.query("""
			SELECT document_id, scope, kind, core_path, availability, snapshot,
			       version_vector, sha256, byte_count, updated_at_ms,
			       CASE WHEN last_shared_version_vector_absence_reason IS NULL THEN last_shared_version_vector END, location_type
			FROM workspace_streams WHERE document_id=? AND scope=?
			""", [.blob(id), .integer(scope)], row: NativeWorkspaceSnapshot.readStream).first
			if patch.mutation == .insert {
				guard current == nil else { throw NativeWriteError.conflict(patch.identity.documentID) }
				try cloud?.verifyNew(patch.identity)
			} else {
				guard let current, current.snapshot == patch.originalSnapshot, current.versionVector == patch.originalVersionVector,
				      current.identity.corePath == patch.identity.corePath, current.identity.kind == patch.identity.kind, current.identity.availability == .available
				else { throw NativeWriteError.conflict(patch.identity.documentID) }
				if patch.mutation != .unchanged {
					try cloud?.verify(current)
				}
			}
			let content: [NativeTransactionDatabase.Binding] = [
				.blob(patch.snapshot), .blob(patch.versionVector), .blob(patch.sha256), .integer(Int64(patch.snapshot.count)), .integer(patch.timestampMilliseconds),
			]
			let key: [NativeTransactionDatabase.Binding] = [.blob(id), .integer(scope)]
			switch patch.mutation {
			case .insert:
				guard let path = patch.identity.corePath, scope == 0 else { throw NativeWriteError.invalidBatch }
				try database.execute("""
				INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,core_path_key,availability,
				snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector_absence_reason)
				VALUES(?,?,1,?,?,?,0,?,?,?,?,?,2)
				""", key + [.text(patch.identity.kind), .text(path), .text(NativeCatalogPath.key(path))] + content)
			case .remove:
				if let file = try NativeDocumentRecovery.stage(patch, in: root) {
					staged.append(file)
				}
				try database.execute("DELETE FROM workspace_streams WHERE document_id=? AND scope=?", key)
			case let .relocate(path):
				try database.execute("""
				UPDATE workspace_streams SET core_path=?, core_path_key=?, snapshot=?, version_vector=?, sha256=?, byte_count=?, updated_at_ms=?
				WHERE document_id=? AND scope=?
				""", [.text(path), .text(NativeCatalogPath.key(path))] + content + key)
			case .update:
				try database.execute("""
				UPDATE workspace_streams SET snapshot=?, version_vector=?, sha256=?, byte_count=?, updated_at_ms=?
				WHERE document_id=? AND scope=?
				""", content + key)
			case .unchanged: break
			}
			// Generation zero belongs to this offline writer, not a fabricated live
			// helper session. Its acceptance is recorded by the local restart/edit test.
			try database.execute("""
			INSERT INTO workspace_operation_receipts(operation_id,operation_kind,workspace_generation,document_id,scope,
			payload_fingerprint,disposition,durable_version_vector,created_at_ms,operation_context_fingerprint)
			VALUES(?,?,0,?,?,?,?,?,?,?)
			""", [.blob(operation), .text(patch.mutation.operationKind), .blob(id), .integer(scope), .blob(patch.payloadFingerprint), .integer(patch.mutation == .unchanged ? 1 : 0), .blob(patch.versionVector), .integer(patch.timestampMilliseconds), .blob(context)])
			receipts.append(.init(patch: patch, alreadyApplied: false, cloudID: cloud?.id))
		}
		var publication: NativeFileTransaction?
		defer {
			if !committed {
				try? publication?.finish(committed: false)
			}
		}
		if !files.isEmpty, let patch = patches.first, !receipts.allSatisfy(\.alreadyApplied) {
			let transaction = try NativeFileTransaction(root: root, patch: patch, files: files)
			try transaction.prepare()
			publication = transaction
			try transaction.publish(files)
		}
		try beforeCommit()
		for plan in files {
			try plan.source.check()
		}
		try publication?.verify()
		try assetReadSet?.verify(in: root)
		try database.execute("COMMIT")
		committed = true
		try publication?.finish(committed: true)
		return receipts
	}

	private static func uuidBytes(_ value: UUID) -> Data {
		var bytes = value.uuid
		return withUnsafeBytes(of: &bytes) { Data($0) }
	}
}

final class NativeTransactionDatabase {
	enum Binding { case blob(Data), integer(Int64), text(String), null }
	private let handle: OpaquePointer

	convenience init(url: URL, create: Bool = false) throws {
		try self.init(path: url.path, create: create)
	}

	init(path: String, create: Bool) throws {
		var pointer: OpaquePointer?
		let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (create ? SQLITE_OPEN_CREATE : 0)
		let result = sqlite3_open_v2(path, &pointer, flags, nil)
		guard result == SQLITE_OK, let pointer else {
			let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "Database unavailable."
			if let pointer {
				sqlite3_close(pointer)
			}
			throw NativeWriteError.database(code: result, message: message)
		}
		handle = pointer
		sqlite3_busy_timeout(handle, 2000)
	}

	deinit { sqlite3_close(handle) }

	func initializeWorkspace() throws {
		guard let url = Bundle.module.url(forResource: "schema-9", withExtension: "sql") else {
			throw NativeWorkspaceError.database("Cannot find the bundled workspace schema.")
		}
		let schema = try String(contentsOf: url, encoding: .utf8)
		let status = sqlite3_exec(handle, schema, nil, nil, nil)
		guard status == SQLITE_OK else { throw error(status) }
	}

	func execute(_ sql: String, _ bindings: [Binding] = []) throws {
		let statement = try prepare(sql, bindings)
		defer { sqlite3_finalize(statement) }
		let result = sqlite3_step(statement)
		guard result == SQLITE_DONE else { throw error(result) }
	}

	func query<T>(_ sql: String, _ bindings: [Binding] = [], row: (OpaquePointer) throws -> T) throws -> [T] {
		let statement = try prepare(sql, bindings)
		defer { sqlite3_finalize(statement) }
		var rows: [T] = []
		while true {
			let result = sqlite3_step(statement)
			if result == SQLITE_DONE {
				return rows
			}
			guard result == SQLITE_ROW else { throw error(result) }
			try rows.append(row(statement))
		}
	}

	private func prepare(_ sql: String, _ bindings: [Binding]) throws -> OpaquePointer {
		var statement: OpaquePointer?
		let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
		guard result == SQLITE_OK, let statement else { throw error(result) }
		for (offset, binding) in bindings.enumerated() {
			let index = Int32(offset + 1)
			let status: Int32
			switch binding {
			case .null: status = sqlite3_bind_null(statement, index)
			case let .blob(data): status = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
			case let .text(value): status = sqlite3_bind_text(statement, index, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
			case let .integer(value): status = sqlite3_bind_int64(statement, index, value)
			}
			if status != SQLITE_OK {
				sqlite3_finalize(statement); throw error(status)
			}
		}
		return statement
	}

	private func error(_ code: Int32) -> NativeWriteError {
		.database(code: code, message: String(cString: sqlite3_errmsg(handle)))
	}
}
