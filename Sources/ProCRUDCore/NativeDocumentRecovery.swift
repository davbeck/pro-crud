import CryptoKit
import Darwin
import Foundation
import Loro

/// An immutable before-image is durable before SQLite can publish a removal.
/// The corresponding committed removal receipt is the visibility boundary.
/// An interrupted preparation can safely reuse the same verified image.
struct NativeDocumentRecovery: Codable {
	let workspaceID: UUID
	let receipt: UUID
	let identity: NativeWorkspaceStream.Identity
	let snapshot: Data
	let versionVector: Data
	let sha256: Data

	static func url(receipt: UUID, in root: URL) -> URL {
		root.appendingPathComponent(".pro-crud/recovery-v1", isDirectory: true).appendingPathComponent(receipt.uuidString + ".json")
	}

	static func stage(_ patch: NativeLocalPatch, in root: URL) throws -> URL? {
		guard let workspaceID = patch.workspaceID, patch.mutation == .remove else { throw NativeWriteError.invalidBatch }
		let value = Self(workspaceID: workspaceID, receipt: patch.operationID, identity: patch.identity, snapshot: patch.originalSnapshot,
		                 versionVector: patch.originalVersionVector, sha256: patch.sha256)
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		let data = try encoder.encode(value)
		let destination = url(receipt: patch.operationID, in: root)
		let directory = destination.deletingLastPathComponent()
		let manager = FileManager.default
		try NativeFilePublication.makeDirectory(directory, under: root)
		if manager.fileExists(atPath: destination.path) {
			guard try Data(contentsOf: destination) == data else { throw NativeWriteError.operationCollision(patch.operationID) }
			return nil
		}
		try NativeFilePublication.publish(data, to: destination)
		return destination
	}

	static func read(receipt: UUID, in root: URL, workspaceID: UUID) throws -> NativeWorkspaceStream {
		let file = url(receipt: receipt, in: root)
		let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
		guard value.workspaceID == workspaceID, value.receipt == receipt, value.identity.scope == .shared, value.identity.availability == .available,
		      value.identity.kind == "Presentation" || value.identity.kind == "Theme",
		      value.identity.byteCount == value.snapshot.count, Data(SHA256.hash(data: value.snapshot)) == value.sha256
		else { throw NativeWriteError.operationCollision(receipt) }
		let saved = NativeWorkspaceStream(identity: value.identity, snapshot: value.snapshot, versionVector: value.versionVector, lastSharedVersionVector: nil)
		_ = try saved.verifiedDocument()
		let (actualID, database) = try NativeWorkspaceSnapshot.openStore(at: root)
		guard workspaceID == actualID else { throw NativeWriteError.notRegisteredLocalWorkspace }
		let operationHex = receipt.uuidString.replacingOccurrences(of: "-", with: "")
		let documentHex = value.identity.documentID.uuidString.replacingOccurrences(of: "-", with: "")
		let row = try database.query("""
		SELECT payload_fingerprint, durable_version_vector FROM workspace_operation_receipts
		WHERE operation_id=X'\(operationHex)' AND document_id=X'\(documentHex)' AND scope=0
		      AND operation_kind='remove-document' AND workspace_generation=0 AND disposition=0
		""") { (WorkspaceDatabase.data($0, 0), WorkspaceDatabase.data($0, 1)) }.first
		let temporary = NativeWorkspaceSnapshot(root: root, workspaceID: workspaceID, metadata: [:], streams: [saved])
		guard let row, let expected = try NativeLocalPatch.transition(from: saved, to: nil, workspace: temporary),
		      row.0 == expected.payloadFingerprint, row.1 == value.versionVector else { throw NativeWriteError.operationCollision(receipt) }
		return saved
	}
}

enum NativeFilePublication {
	static func makeDirectory(_ directory: URL, under root: URL) throws {
		let base = root.resolvingSymlinksInPath().path + "/"
		guard directory.path.hasPrefix(base) else { throw NativeWriteError.notRegisteredLocalWorkspace }
		var current = root
		for component in directory.path.dropFirst(base.count).split(separator: "/") {
			guard component != ".", component != ".." else { throw NativeWriteError.notRegisteredLocalWorkspace }
			let parent = current
			current = parent.appendingPathComponent(String(component), isDirectory: true)
			let manager = FileManager.default
			if !manager.fileExists(atPath: current.path) {
				try manager.createDirectory(at: current, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
				try flush(parent)
			}
			guard current.resolvingSymlinksInPath().path == current.path else { throw NativeWriteError.notRegisteredLocalWorkspace }
		}
	}

	/// Stage on the destination volume. A hard link publishes without ever
	/// replacing a concurrently created file, including after a crash.
	static func publish(_ data: Data, to destination: URL) throws {
		let directory = destination.deletingLastPathComponent()
		let temporary = directory.appendingPathComponent(".pro-crud-\(UUID()).staging")
		try data.write(to: temporary, options: .withoutOverwriting)
		defer { try? FileManager.default.removeItem(at: temporary) }
		let handle = try FileHandle(forWritingTo: temporary)
		try handle.synchronize()
		try handle.close()
		try FileManager.default.linkItem(at: temporary, to: destination)
		try flush(directory)
	}

	static func flush(_ directory: URL) throws {
		let dir = open(directory.path, O_RDONLY | O_DIRECTORY)
		guard dir >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
		defer { close(dir) }
		guard fsync(dir) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
	}
}
