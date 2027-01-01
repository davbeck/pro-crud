import CryptoKit
import CSQLite
import Foundation
import Loro

public struct NativeEditResult: Encodable, Sendable {
	public let root: String
	public let workspaceID: UUID
	public let batchID: UUID?
	public let operations: [NativeOperationOutcome]
	public let receipts: [NativeLocalCommitReceipt]
	public let operationCount: Int
	public let changed: Bool

	init(snapshot: NativeWorkspaceSnapshot, batch: NativeEditBatch, outcomes: [NativeOperationOutcome], receipts: [NativeLocalCommitReceipt]) {
		root = snapshot.root.path
		workspaceID = snapshot.workspaceID
		batchID = batch.batchID
		operations = outcomes.sorted { $0.index < $1.index }
		operationCount = batch.operations.count
		self.receipts = receipts
		changed = receipts.contains { !$0.alreadyApplied && !$0.unchanged } || outcomes.contains {
			$0.status == .changed && $0.resources.contains { $0.disposition != .reuse }
		}
	}
}

/// Use the native receipt table. Its primary key protects a caller-supplied
/// batch ID from concurrent reuse. The shared context authenticates membership
/// and the exact resolved inputs, including bytes read from external files.
struct NativeBatchRequest: Encodable {
	let batchID: UUID
	let workspaceID: UUID
	let cloudID: UUID?
	let revision: String?
	let targetVersion: NativeEditingTarget?
	let operations: [NativePresentationOperation]

	init?(_ batch: NativeEditBatch, snapshot: NativeWorkspaceSnapshot, cloudID: UUID?) throws {
		guard let batchID = batch.batchID else { return nil }
		if let id = batch.workspaceID, id != snapshot.workspaceID {
			throw NativeWriteError.notRegisteredLocalWorkspace
		}
		self.batchID = batchID
		workspaceID = snapshot.workspaceID
		self.cloudID = cloudID
		revision = batch.revision
		targetVersion = batch.targetVersion
		operations = batch.operations
	}

	struct Member: Encodable {
		let operationID: UUID
		let key: NativeStreamKey
		let kind: String
		let fingerprint: Data
		let vector: Data
		let unchanged: Bool

		init(_ patch: NativeLocalPatch) {
			operationID = patch.operationID
			key = patch.identity.key
			kind = patch.mutation.operationKind
			fingerprint = patch.payloadFingerprint
			vector = patch.versionVector
			unchanged = patch.mutation == .unchanged
		}

		init(row: OpaquePointer, batchID: UUID) throws {
			func uuid(_ index: Int32) throws -> UUID {
				guard let bytes = WorkspaceDatabase.data(row, index), bytes.count == 16 else { throw NativeWriteError.operationCollision(batchID) }
				return UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
			}
			operationID = try uuid(0)
			guard let scope = NativeWorkspaceStream.Scope(rawValue: Int(sqlite3_column_int(row, 2))),
			      let kind = WorkspaceDatabase.text(row, 3), let fingerprint = WorkspaceDatabase.data(row, 4),
			      let vector = WorkspaceDatabase.data(row, 5), sqlite3_column_int64(row, 7) == 0
			else { throw NativeWriteError.operationCollision(batchID) }
			key = try .init(documentID: uuid(1), scope: scope)
			self.kind = kind
			self.fingerprint = fingerprint
			self.vector = vector
			unchanged = sqlite3_column_int(row, 6) == 1
		}
	}

	private var prefix: Data {
		Data(SHA256.hash(data: Data("pro-crud/native-batch/v1/\(batchID)".utf8)).prefix(16))
	}

	func operationID(for key: NativeStreamKey, first: Bool) -> UUID {
		first ? batchID : NativeIdentityCopy.derived(batchID, "\(key.documentID)/\(key.scope.rawValue)")
	}

	func context(_ members: [Member], resources: [NativeFileChange] = []) throws -> Data {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
		var hash = SHA256()
		try hash.update(data: encoder.encode(self))
		if !resources.isEmpty {
			try hash.update(data: encoder.encode(resources))
		}
		try hash.update(data: encoder.encode(members.sorted { $0.operationID.uuidString < $1.operationID.uuidString }))
		return prefix + hash.finalize().suffix(16)
	}

	func replay(in snapshot: NativeWorkspaceSnapshot) throws -> NativeEditResult? {
		let database = try WorkspaceDatabase(snapshotOf: snapshot.root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3"))
		let batchHex = batchID.uuidString.replacingOccurrences(of: "-", with: "")
		let prefixHex = prefix.map { String(format: "%02x", $0) }.joined()
		let rows = try database.query("""
		SELECT operation_id, document_id, scope, operation_kind, payload_fingerprint, durable_version_vector,
		       disposition, workspace_generation, operation_context_fingerprint
		FROM workspace_operation_receipts
		WHERE operation_id = X'\(batchHex)' OR substr(operation_context_fingerprint,1,16) = X'\(prefixHex)'
		ORDER BY CASE WHEN operation_id = X'\(batchHex)' THEN 0 ELSE 1 END, operation_id
		""") { row in
			try (Member(row: row, batchID: batchID), WorkspaceDatabase.data(row, 8))
		}
		if rows.isEmpty {
			return nil
		}
		let members = rows.map(\.0)
		let journal = try NativeFileTransaction.completed(root: snapshot.root, workspaceID: workspaceID, operationID: batchID)
		let expected = try context(members, resources: journal?.changes ?? [])
		guard members.first?.operationID == batchID, rows.allSatisfy({ $0.1 == expected }) else { throw NativeWriteError.operationCollision(batchID) }
		if let journal {
			guard journal.fingerprint == members.first?.fingerprint else { throw NativeWriteError.operationCollision(batchID) }
			for change in journal.changes {
				let url = try NativeFilePlan.resolve(change.path, in: snapshot.root)
				if change.disposition == .retire {
					guard !FileManager.default.fileExists(atPath: url.path) else { throw NativeWriteError.conflict(batchID) }
				} else {
					guard try NativeFileInput(url: url).sha256 == change.sha256 else { throw NativeWriteError.conflict(batchID) }
				}
			}
		}
		let streams = Dictionary(uniqueKeysWithValues: snapshot.streams.map { ($0.identity.key, $0) })
		let receipts = try members.map { member in
			if member.kind == NativeLocalPatch.Mutation.remove.operationKind {
				guard streams[member.key] == nil else { throw NativeWriteError.conflict(member.key.documentID) }
			} else {
				guard let stream = streams[member.key],
				      try stream.verifiedDocument().oplogVv().includesVv(other: VersionVector.decode(bytes: member.vector))
				else { throw NativeWriteError.conflict(member.key.documentID) }
			}
			return NativeLocalCommitReceipt(member: member, alreadyApplied: true, workspaceID: workspaceID, cloudID: cloudID)
		}
		let outcomes = operations.enumerated().map { NativeOperationOutcome(index: $0.offset, target: $0.element.key, status: .replayed, changes: []) }
		let batch = NativeEditBatch(operations: operations, workspaceID: workspaceID, batchID: batchID, revision: revision, targetVersion: targetVersion)
		return .init(snapshot: snapshot, batch: batch, outcomes: outcomes, receipts: receipts)
	}
}
