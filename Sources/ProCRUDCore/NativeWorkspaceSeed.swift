import CryptoKit
import Foundation
import Loro

/// A new local identity gets an independent schema-9 database. The registered
/// root is published only after its markers, histories, and assets agree.
struct NativeWorkspaceSeed {
	let id: UUID
	let root: URL
	let source: NativeWorkspaceSnapshot?
	let files: [String: String]

	init(id: UUID, root: URL, source: NativeWorkspaceSnapshot?) throws {
		self.id = id
		self.root = root
		self.source = source
		if let source, !source.store.canDuplicate {
			throw NativeEditFailure(issues: [.init(.unknownSchema, "Duplicating this store into a schema-9 workspace may lose newer data. Use ProPresenter to duplicate it.")])
		}
		files = try source.map { try Self.assets(in: $0.root) } ?? [:]
		if let source {
			try Self.validate(source)
		}
	}

	static func validate(_ snapshot: NativeWorkspaceSnapshot) throws {
		guard snapshot.metadata["catalog_published"] == "1", snapshot.metadata["presentation_placement_cutover"] == "1",
		      !FileManager.default.fileExists(atPath: snapshot.root.appendingPathComponent("imprint.cloud").path)
		else {
			throw NativeWriteError.localWorkspaceRequired
		}
		for stream in snapshot.streams {
			try Task.checkCancellation()
			_ = try stream.verifiedDocument()
			guard stream.lastSharedVersionVector == nil else { throw NativeWriteError.localWorkspaceRequired }
		}
	}

	/// Ignore caches, thumbnails, operation receipts and previous recovery
	/// images. Materialized MediaStore rows contain absolute source paths.
	/// ProPresenter rebuilds them from these files and native occurrences.
	static func assets(in root: URL) throws -> [String: String] {
		let manager = FileManager.default
		var files: [String: String] = [:]
		let deadline = ArchiveDeadline(timeout: .seconds(3600))
		func collect(_ relative: String) throws {
			try Task.checkCancellation()
			let item = root.appendingPathComponent(relative)
			let type = try manager.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType
			switch type {
			case .typeDirectory:
				files[relative] = "directory"
				for name in try manager.contentsOfDirectory(atPath: item.path).sorted() {
					try collect(relative + "/" + name)
				}
			case .typeRegular:
				files[relative] = try ArchiveFileIO.sha256(of: item, deadline: deadline)
			default:
				throw NativeSemanticError.invalidValue(path: relative, expected: "regular files and directories in the local workspace")
			}
		}
		for name in ["Media", "Themes", "Libraries"] where manager.fileExists(atPath: root.appendingPathComponent(name).path) {
			try collect(name)
		}
		return files
	}

	func recheck() throws {
		guard let source else { return }
		let latest = try NativeWorkspaceSnapshot.read(from: source.root)
		guard try latest.revision == source.revision, try Self.assets(in: source.root) == files else { throw NativeWriteError.conflict(source.workspaceID) }
	}

	/// LibraryData has the same intrinsic ID in independently initialized
	/// workspaces. ProPresenter adds the remaining defaults on first open.
	static func initialLibrary() throws -> NativeWorkspaceStream {
		guard let libraryID = UUID(uuidString: "304CA2D5-41C6-505D-930D-74D5F4CC4E04") else { throw NativeWriteError.invalidBatch }
		let document = LoroDoc()
		let item: NativeWorkspaceValue = .map([
			"url": NativeContentFactory.url("Libraries/Default", platform: 0),
			"ChildType": NativeContentFactory.union("libraryItems", .map(["items": .list([])])),
		])
		let root: NativeWorkspaceValue = .map([
			"url": NativeContentFactory.url("Libraries", platform: 0),
			"ChildType": NativeContentFactory.union("libraryChildren", .map(["libraries": .list([item])])),
		])
		try NativeContainerAccess.write(.map(["rootLibrary": root]), to: document.getMap(id: "root"), message: "rv.data.LibraryTreeDocument")
		return try .authored(document, id: libraryID, kind: "LibraryData", path: nil)
	}

	func stage(at staging: URL) throws {
		let manager = FileManager.default
		let store = staging.appendingPathComponent("DocumentStore", isDirectory: true)
		try manager.createDirectory(at: store, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
		try NativeFilePublication.publish(Data("sqlite-v1\n".utf8), to: store.appendingPathComponent("workspace-storage-v1"))
		try NativeFilePublication.publish(Data(id.uuidString.lowercased().utf8), to: store.appendingPathComponent("workspace-id"))
		let streams = try source?.streams ?? [Self.initialLibrary()]
		try populate(at: store.appendingPathComponent("workspace-v1.sqlite3"), streams: streams)
		if let source {
			for (name, digest) in files.sorted(by: { $0.key < $1.key }) {
				try Task.checkCancellation()
				let destination = staging.appendingPathComponent(name)
				if digest == "directory" {
					try manager.createDirectory(at: destination, withIntermediateDirectories: false)
				} else {
					try manager.copyItem(at: source.root.appendingPathComponent(name), to: destination)
					let handle = try FileHandle(forReadingFrom: destination)
					try handle.synchronize()
					try handle.close()
				}
			}
		}
		let copy = try NativeWorkspaceSnapshot.read(from: staging)
		guard copy.workspaceID == id, copy.streams.map(\.identity) == streams.map(\.identity),
		      try Self.assets(in: staging) == files else { throw NativeWriteError.conflict(id) }
		try Self.validate(copy)
	}

	private func populate(at url: URL, streams: [NativeWorkspaceStream]) throws {
		let database = try NativeTransactionDatabase(url: url, create: true)
		try database.initializeWorkspace()
		try database.execute("BEGIN IMMEDIATE")
		let metadata = source?.metadata ?? ["catalog_published": "1", "presentation_placement_cutover": "1"]
		for (key, value) in metadata {
			try database.execute("INSERT INTO workspace_metadata(key,value) VALUES(?,?)", [.text(key), .text(value)])
		}
		for stream in streams {
			let identity = stream.identity
			guard let data = stream.snapshot, let vector = stream.versionVector else { throw NativeWorkspaceError.unavailableStream(identity.documentID.uuidString) }
			let document = withUnsafeBytes(of: identity.documentID.uuid) { Data($0) }
			let path = identity.corePath
			let pathKey = stream.storage?.pathKey ?? path.map(NativeCatalogPath.key)
			try database.execute("""
			INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,core_path_key,
			 availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector_absence_reason)
			VALUES(?,?,?,?,?,?,0,?,?,?,?,?,?)
			""", [
				.blob(document), .integer(Int64(identity.scope.rawValue)), .integer(path == nil ? 0 : 1), .text(identity.kind),
				path.map(NativeTransactionDatabase.Binding.text) ?? .null, pathKey.map(NativeTransactionDatabase.Binding.text) ?? .null,
				.blob(data), .blob(vector), .blob(Data(SHA256.hash(data: data))), .integer(identity.byteCount),
				.integer(identity.updatedAtMilliseconds), .integer(stream.storage?.absence ?? 2),
			])
		}
		try database.execute("COMMIT")
	}
}
