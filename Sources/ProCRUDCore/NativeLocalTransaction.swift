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
		case .cloudRegistrationMismatch: "The Cloud registration changed, is inconsistent with the workspace, or uses an unsupported schema."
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
	public let versionVector: Data
	public let alreadyApplied: Bool
	/// A new Cloud edit is durable locally. Only ProPresenter can confirm sync.
	public let cloudID: UUID?
	public let cloudSync: NativeCloudSyncStatus.Status?

	init(patch: NativeLocalPatch, alreadyApplied: Bool, cloudID: UUID?) {
		operationID = patch.operationID
		documentID = patch.identity.documentID
		versionVector = patch.versionVector
		self.alreadyApplied = alreadyApplied
		self.cloudID = cloudID
		cloudSync = cloudID == nil ? nil : (alreadyApplied ? .unverified : .pending)
	}
}

public struct NativePresentationOperation: Sendable, Equatable {
	public let documentID: UUID
	public let edit: NativePresentationEdit

	public init(documentID: UUID, edit: NativePresentationEdit) {
		self.documentID = documentID
		self.edit = edit
	}
}

public enum NativeLocalWorkspaceWriter {
	private struct PreparedWrite {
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
		try withOfflineWorkspace(to: root, registry: registry, localOnly: true) { snapshot, _ in try body(snapshot) }
	}

	private static func withOfflineWorkspace<T>(to root: URL, registry: URL, localOnly: Bool, body: (NativeWorkspaceSnapshot, NativeWriteRegistration) throws -> T) throws -> T {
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
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			guard snapshot.workspaceID == registration.workspaceID else { throw NativeWriteError.notRegisteredLocalWorkspace }
			return try body(snapshot, registration)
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
		try write(to: root, registry: registry) { snapshot in
			try prepareTransaction(operations, in: snapshot)
		}
	}

	static func prepare(_ operations: [NativePresentationOperation], in snapshot: NativeWorkspaceSnapshot) throws -> [NativeLocalPatch] {
		try prepareTransaction(operations, in: snapshot).patches
	}

	private static func prepareTransaction(_ operations: [NativePresentationOperation], in snapshot: NativeWorkspaceSnapshot) throws -> PreparedWrite {
		var order: [UUID] = []
		var grouped: [UUID: [NativePresentationEdit]] = [:]
		for operation in operations {
			if grouped[operation.documentID] == nil {
				order.append(operation.documentID)
			}
			grouped[operation.documentID, default: []].append(operation.edit)
		}
		var effective = snapshot
		var prepared: [UUID: NativeLocalPatch] = [:]
		// Local links may select arrangements created in this same transaction.
		let preparationOrder = order.filter { id in snapshot.streams.contains { $0.identity.documentID == id && $0.identity.kind == "Presentation" } } + order.filter { id in !snapshot.streams.contains { $0.identity.documentID == id && $0.identity.kind == "Presentation" } }
		for id in preparationOrder {
			guard let stream = snapshot.streams.first(where: { $0.identity.documentID == id && $0.identity.scope == .shared }) else { throw NativeSemanticError.missingReference(path: "/streams", identity: id.uuidString) }
			if let patch = try NativeLocalPatch.prepare(stream: stream, edits: grouped[id] ?? [], context: effective, referenceReadSet: snapshot.streams) {
				prepared[id] = patch
				effective = .init(root: snapshot.root, workspaceID: snapshot.workspaceID, metadata: snapshot.metadata, streams: effective.streams.map {
					$0.identity.documentID == id && $0.identity.scope == .shared ? .init(identity: $0.identity, snapshot: patch.snapshot, versionVector: patch.versionVector, lastSharedVersionVector: $0.lastSharedVersionVector) : $0
				})
			}
		}
		let patches = order.compactMap { prepared[$0] }
		let readSet = try NativeArrangementDeletion.validate(patches, in: snapshot)
		_ = try NativePlaylistDeletion.validate(patches, in: snapshot)
		return PreparedWrite(patches: patches, referenceReadSet: patches.contains { $0.identity.kind != "Presentation" } ? snapshot.streams : readSet)
	}

	public static func commit(_ patches: [NativeLocalPatch], to root: URL, registry: URL) throws -> [NativeLocalCommitReceipt] {
		try write(to: root, registry: registry) { snapshot in
			PreparedWrite(patches: patches, deletionContext: snapshot)
		}
	}

	private static func write(to root: URL, registry: URL, localOnly: Bool = false, prepare: (NativeWorkspaceSnapshot) throws -> PreparedWrite) throws -> [NativeLocalCommitReceipt] {
		try withOfflineWorkspace(to: root, registry: registry, localOnly: localOnly) { snapshot, registration in
			let batch = try prepare(snapshot)
			let database = snapshot.root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			return try commitPrepared(batch.patches, expectedReferenceStreams: batch.referenceReadSet, arrangementReferenceSnapshot: batch.deletionContext, database: database, cloud: registration.cloud) {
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
		       version_vector, sha256, byte_count, updated_at_ms, last_shared_version_vector, location_type
		FROM workspace_streams
		""", row: NativeWorkspaceSnapshot.readStream)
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
			      actual.identity.kind == original.identity.kind, actual.identity.corePath == original.identity.corePath,
			      actual.identity.availability == original.identity.availability
			else { throw NativeWriteError.conflict(original.identity.documentID) }
		}
	}

	/// Internal transaction primitive also used with isolated schema-9 fixtures.
	/// The public entry point always checks live writers and the selected registration.
	static func commitPrepared(_ patches: [NativeLocalPatch], expectedReferenceStreams: [NativeWorkspaceStream]? = nil, arrangementReferenceSnapshot: NativeWorkspaceSnapshot? = nil, database url: URL, cloud: NativeCloudWorkspace? = nil, beforeCommit: () throws -> Void = {}) throws -> [NativeLocalCommitReceipt] {
		guard !patches.isEmpty else { return [] }
		guard Set(patches.map(\.operationID)).count == patches.count, Set(patches.map(\.identity.documentID)).count == patches.count else { throw NativeWriteError.invalidBatch }
		let database = try NativeTransactionDatabase(url: url)
		try database.execute("BEGIN IMMEDIATE")
		defer { try? database.execute("ROLLBACK") }
		let schema = try database.query("SELECT (SELECT user_version FROM pragma_user_version), (SELECT application_id FROM pragma_application_id)") { (sqlite3_column_int64($0, 0), sqlite3_column_int64($0, 1)) }.first
		guard schema?.0 == NativeWorkspaceSnapshot.schemaVersion, schema?.1 == NativeWorkspaceSnapshot.applicationID else {
			throw NativeWorkspaceError.unsupportedSchema(applicationID: schema?.1 ?? -1, version: schema?.0 ?? -1)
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

		var receipts: [NativeLocalCommitReceipt] = []
		for patch in patches {
			let operation = uuidBytes(patch.operationID)
			let id = uuidBytes(patch.identity.documentID)
			let existing = try database.query("SELECT document_id, scope, operation_kind, payload_fingerprint, durable_version_vector FROM workspace_operation_receipts WHERE operation_id=?", [.blob(operation)]) { row in
				(WorkspaceDatabase.data(row, 0), sqlite3_column_int(row, 1), WorkspaceDatabase.text(row, 2), WorkspaceDatabase.data(row, 3), WorkspaceDatabase.data(row, 4))
			}.first
			if let existing {
				guard existing.0 == id, existing.1 == 0, existing.2 == "patch", existing.3 == patch.payloadFingerprint, existing.4 == patch.versionVector else { throw NativeWriteError.operationCollision(patch.operationID) }
				receipts.append(.init(patch: patch, alreadyApplied: true, cloudID: cloud?.id))
				continue
			}
			let current = try database.query("""
			SELECT document_id, scope, kind, core_path, availability, snapshot,
			       version_vector, sha256, byte_count, updated_at_ms,
			       CASE WHEN last_shared_version_vector_absence_reason IS NULL THEN last_shared_version_vector END, location_type
			FROM workspace_streams WHERE document_id=? AND scope=0
			""", [.blob(id)], row: NativeWorkspaceSnapshot.readStream).first
			guard let current, current.snapshot == patch.originalSnapshot, current.versionVector == patch.originalVersionVector,
			      current.identity.corePath == patch.identity.corePath, current.identity.kind == patch.identity.kind, current.identity.availability == .available
			else { throw NativeWriteError.conflict(patch.identity.documentID) }
			try cloud?.verify(current)
			try database.execute("""
			UPDATE workspace_streams SET snapshot=?, version_vector=?, sha256=?, byte_count=?, updated_at_ms=?
			WHERE document_id=? AND scope=0
			""", [.blob(patch.snapshot), .blob(patch.versionVector), .blob(patch.sha256), .integer(Int64(patch.snapshot.count)), .integer(patch.timestampMilliseconds), .blob(id)])
			// Generation zero belongs to this offline writer, not a fabricated live
			// helper session. Its acceptance is recorded by the local restart/edit test.
			try database.execute("""
			INSERT INTO workspace_operation_receipts(operation_id,operation_kind,workspace_generation,document_id,scope,
			payload_fingerprint,disposition,durable_version_vector,created_at_ms,operation_context_fingerprint)
			VALUES(?,'patch',0,?,0,?,0,?,?,zeroblob(32))
			""", [.blob(operation), .blob(id), .blob(patch.payloadFingerprint), .blob(patch.versionVector), .integer(patch.timestampMilliseconds)])
			receipts.append(.init(patch: patch, alreadyApplied: false, cloudID: cloud?.id))
		}
		try beforeCommit()
		try database.execute("COMMIT")
		return receipts
	}

	private static func uuidBytes(_ value: UUID) -> Data {
		var bytes = value.uuid
		return withUnsafeBytes(of: &bytes) { Data($0) }
	}
}

private final class NativeTransactionDatabase {
	enum Binding { case blob(Data), integer(Int64) }
	private let handle: OpaquePointer

	init(url: URL) throws {
		var pointer: OpaquePointer?
		let result = sqlite3_open_v2(url.path, &pointer, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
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
			case let .blob(data): status = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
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
