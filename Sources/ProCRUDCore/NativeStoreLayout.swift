import CSQLite
import Foundation

/// Capabilities of the SQLite tables used by the document reader and writer.
/// ProPresenter's app version and the registry's schema_version are independent.
public struct NativeStoreLayout: Codable, Equatable, Sendable {
	public enum Access: String, Codable, Sendable {
		case readWrite, existingRows, readOnly
	}

	public let version: Int64
	public let access: Access
	public let restriction: String?
	/// Whether the seed writer can copy the document and metadata rows into a fresh store.
	public let canDuplicate: Bool

	static let baseline = Self(version: NativeWorkspaceSnapshot.schemaVersion, access: .readWrite, restriction: nil, canDuplicate: true)

	func blocker(for patches: [NativeLocalPatch] = []) -> NativeEditIssue? {
		guard let restriction else { return nil }
		if access == .existingRows, !patches.contains(where: { $0.mutation == .insert || $0.mutation == .remove }) {
			return nil
		}
		return .init(.unknownSchema, restriction)
	}

	func requireWrite(for patches: [NativeLocalPatch] = []) throws {
		if let issue = blocker(for: patches) {
			throw NativeEditFailure(issues: [issue])
		}
	}

	/// Compare the same tables on the immutable read image and again under
	/// BEGIN IMMEDIATE. Ignore auxiliary tables and non-unique search indexes.
	static func inspect(_ database: some NativeStoreReader) throws -> Self {
		let header = try database.query("SELECT user_version, application_id FROM pragma_user_version, pragma_application_id") {
			(sqlite3_column_int64($0, 0), sqlite3_column_int64($0, 1))
		}.first
		let (version, application) = header ?? (-1, -1)
		let unsupported = NativeWorkspaceError.unsupportedSchema(applicationID: application, version: version)
		guard application == NativeWorkspaceSnapshot.applicationID, version >= NativeWorkspaceSnapshot.schemaVersion else { throw unsupported }
		let reference = try Self.reference.get()
		let layout = try Tables(database)
		guard layout.metadata.canRead(reference.metadata), layout.streams.canRead(reference.streams) else { throw unsupported }
		guard layout.streams.canWrite(reference.streams), layout.receipts.canWrite(reference.receipts, inserting: true),
		      layout.constraints == reference.constraints
		else {
			return .init(version: version, access: .readOnly, restriction: "Schema \(version) has incompatible document or receipt columns, keys or triggers. This store supports inspection only.", canDuplicate: false)
		}
		guard layout.streams == reference.streams else {
			return .init(version: version, access: .existingRows, restriction: "Schema \(version) has additional stream columns. Existing documents can be edited in place. Creating or removing rows would require interpreting those columns.", canDuplicate: false)
		}
		return .init(version: version, access: .readWrite, restriction: nil,
		             canDuplicate: version == NativeWorkspaceSnapshot.schemaVersion && layout.metadata == reference.metadata)
	}

	/// Derive the reference contract from the same SQL that creates a workspace.
	private static let reference = Result {
		let memory = try NativeTransactionDatabase(path: ":memory:", create: true)
		try memory.initializeWorkspace()
		return try Tables(memory)
	}

	private struct Tables: Sendable {
		let metadata, streams, receipts: Table
		let constraints: [String]

		init(_ database: some NativeStoreReader) throws {
			metadata = try Table("workspace_metadata", database)
			streams = try Table("workspace_streams", database)
			receipts = try Table("workspace_operation_receipts", database)
			constraints = try database.query("""
			SELECT sql FROM sqlite_schema
			WHERE tbl_name IN ('workspace_streams', 'workspace_operation_receipts')
			AND (type = 'trigger' OR (type = 'index' AND sql LIKE 'CREATE UNIQUE INDEX%'))
			ORDER BY name
			""") { (WorkspaceDatabase.text($0, 0) ?? "").split(whereSeparator: \.isWhitespace).joined().lowercased() }
		}
	}

	private struct Table: Sendable, Equatable {
		struct Column: Sendable, Equatable {
			let type: String
			let key: Int32
			let required: Bool
			let defaultValue: String?
			let hidden: Int32
		}

		let columns: [String: Column]
		let uniqueKeys: [String]
		let foreignKeys: Int

		init(_ name: String, _ database: some NativeStoreReader) throws {
			let rows = try database.query("PRAGMA table_xinfo(\(name))") { row in
				let column = Column(type: (WorkspaceDatabase.text(row, 2) ?? "").uppercased(), key: sqlite3_column_int(row, 5),
				                    required: sqlite3_column_int(row, 3) != 0, defaultValue: WorkspaceDatabase.text(row, 4), hidden: sqlite3_column_int(row, 6))
				return (WorkspaceDatabase.text(row, 1) ?? "", column)
			}
			columns = Dictionary(uniqueKeysWithValues: rows)
			uniqueKeys = try database.query("SELECT name FROM pragma_index_list('\(name)') WHERE \"unique\" ORDER BY name") {
				WorkspaceDatabase.text($0, 0) ?? ""
			}
			foreignKeys = try database.query("PRAGMA foreign_key_list(\(name))") { _ in 1 }.count
		}

		func canRead(_ reference: Self) -> Bool {
			columns.filter { $0.value.key > 0 }.count == reference.columns.filter { $0.value.key > 0 }.count &&
				reference.columns.allSatisfy { name, column in
					columns[name]?.type == column.type && columns[name]?.key == column.key && columns[name]?.hidden == column.hidden
				}
		}

		func canWrite(_ reference: Self, inserting: Bool = false) -> Bool {
			uniqueKeys == reference.uniqueKeys && foreignKeys == reference.foreignKeys &&
				reference.columns.allSatisfy { columns[$0.key] == $0.value } &&
				columns.allSatisfy { name, column in
					reference.columns[name] != nil || ((!inserting || !column.required) && column.key == 0 && column.hidden == 0)
				}
		}
	}
}

protocol NativeStoreReader {
	func query<T>(_ sql: String, row: (OpaquePointer) throws -> T) throws -> [T]
}

extension WorkspaceDatabase: NativeStoreReader {}

extension NativeTransactionDatabase: NativeStoreReader {
	func query<T>(_ sql: String, row: (OpaquePointer) throws -> T) throws -> [T] {
		try query(sql, [], row: row)
	}
}
