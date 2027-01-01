import Foundation
import Loro

/// Pin the selected workspace across preparation and the final process check.
/// A document ID can occur in several different workspaces.
struct NativeWriteRegistration {
	let workspaceID: UUID
	let cloud: NativeCloudWorkspace?

	init(root: URL, registry: URL) throws {
		let inspection = try WorkspaceInspector.detectStorage(root)
		let entries = try WorkspaceRegistry.read(from: registry).filter { URL(fileURLWithPath: $0.root).resolvingSymlinksInPath() == root }
		guard inspection.storage == .nativeLoro, inspection.storageMarker == "sqlite-v1",
		      let workspaceID = inspection.workspaceID.flatMap(UUID.init(uuidString:)),
		      entries.count == 1, let entry = entries.first, entry.availability == "local",
		      UUID(uuidString: entry.localID) == workspaceID
		else { throw NativeWriteError.notRegisteredLocalWorkspace }
		self.workspaceID = workspaceID
		let imprint = root.appendingPathComponent("imprint.cloud")
		if let registeredID = entry.cloudID {
			guard let cloudID = UUID(uuidString: registeredID) else { throw NativeWriteError.cloudRegistrationMismatch }
			cloud = try NativeCloudWorkspace(id: cloudID, imprint: imprint)
		} else {
			guard !FileManager.default.fileExists(atPath: imprint.path) else { throw NativeWriteError.cloudRegistrationMismatch }
			cloud = nil
		}
	}

	func requireLocal() throws {
		guard cloud == nil else { throw NativeWriteError.localWorkspaceRequired }
	}

	func revalidate(root: URL, registry: URL) throws {
		let current = try Self(root: root, registry: registry)
		guard current.workspaceID == workspaceID else { throw NativeWriteError.notRegisteredLocalWorkspace }
		guard current.cloud?.id == cloud?.id else { throw NativeWriteError.cloudRegistrationMismatch }
		guard current.cloud?.imprintData == cloud?.imprintData else { throw NativeWriteError.invalidCloudImprint }
	}
}

struct NativeCloudWorkspace {
	private struct Imprint: Decodable {
		struct Entry: Decodable {
			let uploaded: Bool
			let path: String
		}

		struct Documents: Decodable {
			let presentations: [String: Entry]
			let themes: [String: Entry]
			let effects: [String: Entry]?
			let transitions: [String: Entry]?

			func catalog(for kind: String) -> [String: Entry]? {
				switch kind {
				case "Presentation": presentations
				case "Theme": themes
				case "Effect": effects
				case "Transition": transitions
				default: nil
				}
			}
		}

		let timestamp: Int64
		let documents: Documents
	}

	let id: UUID
	// Include unrecognized catalog fields in the pre-commit comparison.
	fileprivate let imprintData: Data
	private let imprint: Imprint

	init(id: UUID, imprint url: URL) throws {
		guard let data = try? Data(contentsOf: url),
		      let imprint = try? JSONDecoder().decode(Imprint.self, from: data), imprint.timestamp > 0
		else { throw NativeWriteError.invalidCloudImprint }
		self.id = id
		imprintData = data
		self.imprint = imprint
	}

	func verifyNew(_ identity: NativeWorkspaceStream.Identity) throws {
		let key = identity.documentID.uuidString.lowercased()
		guard identity.scope == .shared, let path = identity.corePath,
		      let entries = imprint.documents.catalog(for: identity.kind) else { throw NativeWriteError.invalidCloudImprint }
		guard entries[key] == nil, !entries.values.contains(where: { NativeCatalogPath.key($0.path) == NativeCatalogPath.key(path) }) else {
			throw NativeWriteError.unconfirmedCloudDocument(identity.documentID)
		}
	}

	/// Called with the SQLite write lock held, only for new patches. The local
	/// commit must leave the last confirmed vector behind for native sync.
	func verify(_ stream: NativeWorkspaceStream) throws {
		let identity = stream.identity
		if identity.scope == .client {
			guard stream.lastSharedVersionVector == nil, stream.identity.corePath == nil else { throw NativeWriteError.invalidCloudImprint }
			return
		}
		let key = identity.documentID.uuidString.lowercased()
		guard identity.scope == .shared, identity.availability == .available,
		      let current = stream.versionVector, let shared = stream.lastSharedVersionVector,
		      let currentVector = try? VersionVector.decode(bytes: current),
		      let sharedVector = try? VersionVector.decode(bytes: shared),
		      currentVector.eq(other: sharedVector)
		else { throw NativeWriteError.unconfirmedCloudDocument(identity.documentID) }

		guard let entries = imprint.documents.catalog(for: identity.kind) else {
			guard stream.supportsProtobufProjection, identity.corePath == nil else { throw NativeWriteError.invalidCloudImprint }
			// Intrinsic shared streams have no entry in the collection catalog.
			return
		}
		guard let entry = entries[key], entry.uploaded, entry.path == identity.corePath else { throw NativeWriteError.invalidCloudImprint }
	}
}

/// A later merge can advance both vectors past the durable edit. Compare
/// histories by inclusion, never by byte equality or a catalog timestamp.
public struct NativeCloudSyncStatus: Encodable, Sendable {
	public enum Status: String, Codable, Sendable { case pending, confirmed, unverified }

	public let workspaceID: UUID
	public let documentID: UUID
	public let operationID: UUID
	public let operationKind: String
	public let cloudSync: Status

	public static func read(operationID: UUID, in root: URL) throws -> Self {
		let (workspaceID, database, _) = try NativeWorkspaceSnapshot.openStore(at: root)
		let hex = operationID.uuidString.replacingOccurrences(of: "-", with: "")
		let rows = try database.query("""
		SELECT r.document_id, r.scope, s.kind, s.core_path, s.availability, s.snapshot,
		       s.version_vector, s.sha256, s.byte_count, s.updated_at_ms,
		       CASE WHEN s.last_shared_version_vector_absence_reason IS NULL THEN s.last_shared_version_vector END,
		       s.location_type, r.durable_version_vector, r.operation_kind
		FROM workspace_operation_receipts r LEFT JOIN workspace_streams s USING (document_id, scope)
		WHERE r.operation_id=X'\(hex)' AND r.operation_kind IN ('patch','publish-ready-document','move-document','remove-document')
		      AND r.scope=0 AND r.disposition=0
		""") { row -> Self in
			guard let id = WorkspaceDatabase.data(row, 0), id.count == 16, let kind = WorkspaceDatabase.text(row, 13),
			      let bytes = WorkspaceDatabase.data(row, 12)
			else {
				throw NativeWorkspaceError.invalidStream("Invalid shared edit receipt for operation \(operationID).")
			}
			let documentID = UUID(uuid: id.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
			var status = Status.unverified
			// A path-only move can leave the vector unchanged. A removal
			// deletes the stream entirely. Neither can be confirmed by
			// the document history, even if the ID is later restored.
			if kind == "patch" || kind == "publish-ready-document", WorkspaceDatabase.text(row, 2) != nil {
				status = try historyStatus(NativeWorkspaceSnapshot.readStream(row), vector: bytes)
			}
			return .init(workspaceID: workspaceID, documentID: documentID, operationID: operationID, operationKind: kind, cloudSync: status)
		}
		guard let result = rows.first else {
			throw NativeWorkspaceError.invalidStream("No shared edit receipt for operation \(operationID) in this workspace.")
		}
		return result
	}

	private static func historyStatus(_ stream: NativeWorkspaceStream, vector: Data) throws -> Status {
		guard stream.identity.availability == .available else { return .unverified }
		let current = try stream.verifiedDocument().oplogVv()
		let edit = try VersionVector.decode(bytes: vector)
		guard let shared = stream.lastSharedVersionVector, let confirmed = try? VersionVector.decode(bytes: shared),
		      current.includesVv(other: confirmed), current.includesVv(other: edit) else { return .unverified }
		return confirmed.includesVv(other: edit) ? .confirmed : .pending
	}
}
