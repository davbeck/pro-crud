import Darwin
import Foundation

public struct NativeFileInput: Equatable, Codable, Sendable {
	public let url: URL
	public let sha256: String
	public let byteCount: UInt64

	public init(url: URL) throws {
		self.url = url.standardizedFileURL
		let before = try ArchiveFileIO.snapshot(of: self.url)
		sha256 = try ArchiveFileIO.sha256(of: self.url, deadline: .init(timeout: .seconds(3600)))
		guard try ArchiveFileIO.snapshot(of: self.url) == before else { throw NativeEditIssue(.conflict, "File changed during capture.", path: url.path) }
		byteCount = before.size
	}

	func check() throws {
		guard try NativeFileInput(url: url) == self else { throw NativeEditIssue(.conflict, "File changed since preparation.", path: url.path) }
	}
}

public struct NativeFileChange: Codable, Equatable, Sendable {
	public enum Disposition: String, Codable, Sendable { case copy, reuse, retire }
	public let path: String
	public let disposition: Disposition
	public let bytes: UInt64
	public let sha256: String
}

struct NativeFilePlan: Sendable {
	let source: NativeFileInput
	let change: NativeFileChange
	var archive: TemporaryDirectoryOwner?

	static func resolve(_ path: String, in root: URL) throws -> URL {
		let parts = path.split(separator: "/", omittingEmptySubsequences: false)
		guard parts.count > 1, !path.contains("\\"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") && !$0.contains(":") && $0.utf8.count <= 255 && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a relative workspace resource path")
		}
		var url = root.resolvingSymlinksInPath()
		// Foundation may return an unresolved URL when the leaf does not exist.
		for part in parts {
			url.appendPathComponent(String(part))
			var info = stat()
			if lstat(url.path, &info) == 0 {
				guard info.st_mode & S_IFMT != S_IFLNK else { throw NativeEditIssue(.invalidTarget, "Resource paths cannot traverse symbolic links.", path: path) }
			} else if errno != ENOENT {
				throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
			}
		}
		return url
	}

	init(_ input: NativeFileInput, path: String, root: URL, retire: Bool = false) throws {
		guard path.hasPrefix("Media/"), input.byteCount > 0 else { throw NativeEditIssue(.invalidTarget, "Expected a nonempty file managed under Media/.", path: path) }
		let file = try Self.resolve(path, in: root)
		let action: NativeFileChange.Disposition
		if FileManager.default.fileExists(atPath: file.path) {
			guard try NativeFileInput(url: file).sha256 == input.sha256 else { throw NativeEditIssue(.conflict, "A different resource already occupies this path.", path: path) }
			action = retire ? .retire : .reuse
		} else {
			guard !retire else { throw NativeEditIssue(.unavailableDependency, "Resource to retire is missing.", path: path) }
			action = .copy
		}
		source = input
		change = .init(path: path, disposition: action, bytes: input.byteCount, sha256: input.sha256)
	}
}

extension NativeWorkspaceDraft {
	mutating func stageFile(_ input: NativeFileInput, path: String, retire: Bool = false, archive: TemporaryDirectoryOwner? = nil) throws -> String {
		var plan = try NativeFilePlan(input, path: path, root: current.root, retire: retire)
		plan.archive = archive
		if let prior = files.first(where: { NativeCatalogPath.key($0.change.path) == NativeCatalogPath.key(path) }) {
			guard prior.change.sha256 == plan.change.sha256, prior.change.disposition != .retire, !retire else {
				throw NativeEditIssue(.conflict, "Conflicting resource operations in batch.", path: path)
			}
			return prior.change.path
		}
		files.append(plan)
		resourceChanges.append(plan.change)
		return path
	}
}

/// The journal owns a hard link to each new file. A committed SQLite receipt
/// is the decision record. Without that receipt, recovery removes only links
/// to the exact staged inodes. A retained link also backs up a retired file.
struct NativeFileTransaction {
	struct Journal: Codable {
		let workspaceID: UUID
		let operationID: UUID
		let fingerprint: Data
		let changes: [NativeFileChange]
	}

	let root: URL
	let directory: URL
	let journal: Journal
	private var manager: FileManager {
		.default
	}

	private var marker: URL {
		directory.appendingPathComponent("intent.json")
	}

	private func staged(_ index: Int) -> URL {
		directory.appendingPathComponent(String(index))
	}

	init(root: URL, patch: NativeLocalPatch, files: [NativeFilePlan]) throws {
		guard let id = patch.workspaceID else { throw NativeWriteError.invalidBatch }
		self.root = root.resolvingSymlinksInPath()
		directory = Self.location(root: self.root, id: patch.operationID)
		journal = .init(workspaceID: id, operationID: patch.operationID, fingerprint: patch.payloadFingerprint, changes: files.map(\.change))
	}

	static func location(root: URL, id: UUID) -> URL {
		root.appendingPathComponent(".pro-crud/files-v1/\(id.uuidString)", isDirectory: true)
	}

	private init(root: URL, directory: URL, journal: Journal) {
		self.root = root
		self.directory = directory
		self.journal = journal
	}

	static func archive(root: URL, id: UUID) -> URL {
		root.appendingPathComponent(".pro-crud/resources-v1/\(id.uuidString)", isDirectory: true)
	}

	static func completed(root: URL, workspaceID: UUID, operationID: UUID) throws -> Journal? {
		let directory = archive(root: root, id: operationID)
		let marker = directory.appendingPathComponent("intent.json")
		guard FileManager.default.fileExists(atPath: marker.path) else { return nil }
		guard marker.resolvingSymlinksInPath().path == marker.path else { throw NativeWriteError.invalidBatch }
		let journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: marker))
		guard journal.operationID == operationID, journal.workspaceID == workspaceID else { throw NativeWriteError.operationCollision(operationID) }
		return journal
	}

	func prepare() throws {
		guard !manager.fileExists(atPath: directory.path), !manager.fileExists(atPath: Self.archive(root: root, id: journal.operationID).path) else {
			throw NativeEditIssue(.conflict, "Recover the previous file transaction first.", path: directory.path)
		}
		let parent = directory.deletingLastPathComponent()
		let temporary = parent.appendingPathComponent(".\(UUID()).preparing", isDirectory: true)
		try NativeFilePublication.makeDirectory(temporary, under: root)
		do {
			try NativeFilePublication.publish(JSONEncoder().encode(journal), to: temporary.appendingPathComponent("intent.json"))
			try manager.moveItem(at: temporary, to: directory)
			try NativeFilePublication.flush(parent)
		} catch {
			try? manager.removeItem(at: temporary)
			throw error
		}
	}

	func publish(_ plans: [NativeFilePlan]) throws {
		for (index, plan) in plans.enumerated() {
			try Task.checkCancellation()
			try plan.source.check()
			let staged = staged(index)
			let destination = try NativeFilePlan.resolve(plan.change.path, in: root)
			switch plan.change.disposition {
			case .copy:
				try manager.copyItem(at: plan.source.url, to: staged)
				let handle = try FileHandle(forReadingFrom: staged)
				try handle.synchronize()
				try handle.close()
			case .reuse: continue
			case .retire: try manager.linkItem(at: destination, to: staged)
			}
			guard try NativeFileInput(url: staged).sha256 == plan.change.sha256 else { throw NativeWriteError.conflict(journal.operationID) }
		}
		try NativeFilePublication.flush(directory)
		for (index, change) in journal.changes.enumerated() where change.disposition == .copy {
			let destination = try NativeFilePlan.resolve(change.path, in: root)
			let parent = destination.deletingLastPathComponent()
			try NativeFilePublication.makeDirectory(parent, under: root)
			try manager.linkItem(at: staged(index), to: destination)
			try NativeFilePublication.flush(parent)
		}
		try verify()
	}

	func verify() throws {
		for change in journal.changes {
			let file = try NativeFilePlan.resolve(change.path, in: root)
			guard try NativeFileInput(url: file).sha256 == change.sha256 else { throw NativeWriteError.conflict(journal.operationID) }
		}
	}

	func finish(committed: Bool) throws {
		guard manager.fileExists(atPath: marker.path) else { throw NativeWriteError.invalidBatch }
		for (index, change) in journal.changes.enumerated() where change.disposition != .reuse {
			guard change.path.hasPrefix("Media/") else { throw NativeWriteError.invalidBatch }
			let destination = try NativeFilePlan.resolve(change.path, in: root)
			let source = staged(index)
			let keep = committed == (change.disposition == .copy)
			let staged = manager.fileExists(atPath: source.path)
			if !committed, !staged {
				continue
			}
			if !manager.fileExists(atPath: destination.path) {
				if keep {
					guard try NativeFileInput(url: source).sha256 == change.sha256 else { throw NativeWriteError.conflict(journal.operationID) }
					try manager.linkItem(at: source, to: destination)
					try NativeFilePublication.flush(destination.deletingLastPathComponent())
				}
				continue
			}
			if keep {
				if committed, try NativeFileInput(url: destination).sha256 != change.sha256 {
					throw NativeWriteError.conflict(journal.operationID)
				}
				continue
			}
			let original = try ArchiveFileIO.snapshot(of: source)
			let current = try ArchiveFileIO.snapshot(of: destination)
			guard original.device == current.device, original.inode == current.inode else {
				// A failed link or an intervening replacement never makes the
				// unrelated destination ours to delete.
				if !committed {
					continue
				}
				throw NativeEditIssue(.conflict, "Resource replaced during recovery. Retaining both versions.", path: destination.path)
			}
			guard try NativeFileInput(url: destination).sha256 == change.sha256 else {
				throw NativeEditIssue(.conflict, "Resource changed during recovery.", path: destination.path)
			}
			try manager.removeItem(at: destination)
			try NativeFilePublication.flush(destination.deletingLastPathComponent())
		}
		if committed {
			let archive = Self.archive(root: root, id: journal.operationID)
			try NativeFilePublication.makeDirectory(archive.deletingLastPathComponent(), under: root)
			for (index, change) in journal.changes.enumerated() where change.disposition == .copy && manager.fileExists(atPath: staged(index).path) {
				try manager.removeItem(at: staged(index))
			}
			try manager.moveItem(at: directory, to: archive)
			try NativeFilePublication.flush(archive.deletingLastPathComponent())
		} else {
			try manager.removeItem(at: directory)
		}
		try NativeFilePublication.flush(directory.deletingLastPathComponent())
	}

	static func recover(root: URL, workspaceID: UUID, database: NativeTransactionDatabase) throws -> [UUID] {
		let manager = FileManager.default
		let base = root.appendingPathComponent(".pro-crud/files-v1", isDirectory: true)
		guard manager.fileExists(atPath: base.path) else { return [] }
		guard base.resolvingSymlinksInPath().path == base.path else { throw NativeWriteError.notRegisteredLocalWorkspace }
		var recovered: [UUID] = []
		for name in try manager.contentsOfDirectory(atPath: base.path).sorted() {
			guard let id = UUID(uuidString: name), name == id.uuidString else { continue }
			let directory = location(root: root, id: id)
			let marker = directory.appendingPathComponent("intent.json")
			guard marker.resolvingSymlinksInPath().path == marker.path else { throw NativeWriteError.invalidBatch }
			guard manager.fileExists(atPath: marker.path) else { continue }
			let journal = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: marker))
			guard journal.workspaceID == workspaceID, journal.operationID == id else { throw NativeWriteError.operationCollision(id) }
			let bytes = withUnsafeBytes(of: id.uuid) { Data($0) }
			let rows = try database.query("SELECT payload_fingerprint FROM workspace_operation_receipts WHERE operation_id=?", [.blob(bytes)]) { WorkspaceDatabase.data($0, 0) }
			guard rows.isEmpty || rows.first == journal.fingerprint else { throw NativeWriteError.operationCollision(id) }
			try Self(root: root, directory: directory, journal: journal).finish(committed: !rows.isEmpty)
			recovered.append(id)
		}
		return recovered
	}
}
