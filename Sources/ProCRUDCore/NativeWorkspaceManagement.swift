import CryptoKit
import Foundation

public struct NativeRegistryState: Encodable, Sendable {
	public let active: UUID?
	public let entries: [WorkspaceRegistryEntry]
	public let revision: String

	public static func read(from url: URL) throws -> Self {
		let database = try WorkspaceDatabase(snapshotOf: url)
		guard try database.integer("PRAGMA user_version") == 1, try database.integer("PRAGMA application_id") == 0 else {
			throw NativeWorkspaceError.database("Expected a version-1 native registry.")
		}
		let active = try database.query("SELECT value FROM meta WHERE key='active_local_uuid'") { row in
			guard let raw = WorkspaceDatabase.text(row, 0), let id = UUID(uuidString: raw) else { throw NativeWriteError.notRegisteredLocalWorkspace }
			return id
		}
		return try .init(active: active.first, entries: WorkspaceRegistry.entries(in: database))
	}

	init(active: UUID?, entries: [WorkspaceRegistryEntry]) throws {
		self.active = active
		self.entries = entries.sorted { $0.localID < $1.localID }
		// File presence can change independently of registry membership.
		let rows = self.entries.map { [$0.localID, $0.root, $0.displayName, $0.cloudID, $0.schemaVersion, $0.availability] }
		revision = try NativeWorkspaceManagement.digest([[active?.uuidString]] + rows)
	}
}

/// The registry and the document stores have different transaction boundaries.
/// The registry command can prepare several roots and switch the active pointer
/// in one transaction. It never changes Cloud memberships or erases a store.
public struct NativeWorkspaceManagement: Sendable, Codable {
	public enum Command: String, CaseIterable, Codable, Sendable {
		case create = "create-workspace"
		case register = "register-workspace"
		case duplicate = "duplicate-workspace"
		case rename = "rename-workspace"
		case select = "select-workspace"
		case remove = "remove-workspace"
		case restore = "restore-workspace"

		public var required: [String] {
			switch self {
			case .create, .rename: ["name"]
			case .register, .restore: ["root", "name"]
			case .duplicate: ["source", "name"]
			case .select, .remove: []
			}
		}
	}

	public struct Operation: Codable, Sendable {
		public let op: Command
		public let workspaceID: UUID
		public let name: String?
		public let root: String?
		public let source: UUID?

		public init(_ op: Command, workspaceID: UUID, name: String? = nil, root: String? = nil, source: UUID? = nil) {
			self.op = op
			self.workspaceID = workspaceID
			self.name = name
			self.root = root
			self.source = source
		}

		func validate() throws {
			let present = [name.map { _ in "name" }, root.map { _ in "root" }, source.map { _ in "source" }].compactMap(\.self)
			guard Set(op.required) == Set(present), root?.hasPrefix("/") != false,
			      name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true,
			      name?.rangeOfCharacter(from: .controlCharacters) == nil
			else {
				throw NativeEditIssue(.manifest, "\(op.rawValue) requires workspaceID and exactly \(op.required). Use absolute roots and nonempty names.")
			}
		}
	}

	public struct Result: Encodable, Sendable {
		public let batchID: UUID
		public let before: String
		public let after: NativeRegistryState
		public let replayed: Bool
		public let changes: [Change]
	}

	public struct Change: Codable, Sendable {
		public let operation: Operation
		public let root: String
		public let streams: Int?
		public let files: Int?
	}

	public let version: Int
	public let batchID: UUID
	public let revision: String?
	public let operations: [Operation]

	public init(batchID: UUID, revision: String? = nil, operations: [Operation]) {
		version = 1
		self.batchID = batchID
		self.revision = revision
		self.operations = operations
	}

	public init(data: Data) throws {
		let decoder = JSONDecoder()
		let input = try decoder.decode([String: NativeEditValue].self, from: data)
		guard Set(input.keys).isSubset(of: ["version", "batchID", "revision", "operations"]),
		      case let .array(operations) = input["operations"] else { throw NativeWriteError.invalidBatch }
		self = try decoder.decode(Self.self, from: data)
		for (row, operation) in zip(operations, self.operations) {
			guard case let .object(fields) = row, Set(fields.keys) == Set(operation.op.required + ["op", "workspaceID"]) else {
				throw NativeEditIssue(.manifest, "Expected op, workspaceID and \(operation.op.required) for \(operation.op.rawValue).")
			}
		}
		try validate()
	}

	func validate() throws {
		guard version == 1, !operations.isEmpty else { throw NativeWriteError.invalidBatch }
		for operation in operations {
			try operation.validate()
		}
	}

	static func digest(_ value: some Encodable) throws -> String {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys]
		return try SHA256.hash(data: encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
	}

	public func run(registry: URL, dryRun: Bool = false) throws -> Result {
		try run(registry: registry, dryRun: dryRun, checkWriters: NativeLocalWorkspaceWriter.requireStoppedWriters)
	}

	func run(registry: URL, dryRun: Bool = false, checkWriters: () throws -> Void, beforeCommit: () throws -> Void = {}) throws -> Result {
		try validate()
		try checkWriters()
		let registry = registry.resolvingSymlinksInPath()
		let base = registry.deletingLastPathComponent()
		let journal = base.appendingPathComponent(".pro-crud/registry-v1", isDirectory: true)
		let file = journal.appendingPathComponent(batchID.uuidString + ".json")
		let completion = journal.appendingPathComponent(batchID.uuidString + ".committed")
		let manager = FileManager.default
		let initial = try NativeRegistryState.read(from: registry)
		let fingerprint = try Self.digest(self)
		let pending: Intent?
		if manager.fileExists(atPath: file.path) {
			let intent = try JSONDecoder().decode(Intent.self, from: Data(contentsOf: file))
			guard intent.fingerprint == fingerprint else { throw NativeWriteError.operationCollision(batchID) }
			if initial.revision == intent.after || manager.fileExists(atPath: completion.path) {
				if manager.fileExists(atPath: completion.path) {
					guard try Data(contentsOf: completion) == Data(fingerprint.utf8) else { throw NativeWriteError.operationCollision(batchID) }
				} else if !dryRun {
					try NativeFilePublication.publish(Data(fingerprint.utf8), to: completion)
				}
				return Result(batchID: batchID, before: intent.before, after: initial, replayed: true, changes: intent.changes)
			}
			guard initial.revision == intent.before else { throw NativeWriteError.conflict(batchID) }
			pending = intent
		} else {
			pending = nil
		}
		guard revision == nil || initial.revision == revision else { throw NativeWriteError.conflict(batchID) }
		var plan = try Plan(initial: initial, base: base)
		for operation in operations {
			try plan.append(operation, resuming: pending != nil)
		}
		let after = try NativeRegistryState(active: plan.active, entries: Array(plan.entries.values))
		let result = Result(batchID: batchID, before: initial.revision, after: after, replayed: false, changes: plan.changes)
		if dryRun {
			return result
		}
		let database = try NativeTransactionDatabase(url: registry)
		try database.execute("BEGIN IMMEDIATE")
		var committed = false
		defer {
			if !committed {
				try? database.execute("ROLLBACK")
			}
		}
		guard try NativeRegistryState.read(from: registry).revision == initial.revision else { throw NativeWriteError.conflict(batchID) }
		try checkWriters()
		try NativeFilePublication.makeDirectory(journal, under: base)
		try plan.publish(pending: pending, intentURL: file, fingerprint: fingerprint, result: result)
		try plan.update(database, initial: initial)
		try beforeCommit()
		try plan.recheck()
		try Task.checkCancellation()
		try checkWriters()
		try database.execute("COMMIT")
		committed = true
		try NativeFilePublication.publish(Data(fingerprint.utf8), to: completion)
		return result
	}
}

extension NativeWorkspaceManagement {
	struct Intent: Codable {
		let fingerprint: String
		let before: String
		let after: String
		let changes: [Change]
		let roots: [String: String]
		let sources: [String: String]
		let stages: [String: UUID]
	}

	struct Plan {
		var active: UUID?
		var entries: [UUID: WorkspaceRegistryEntry] = [:]
		let base: URL
		var seeds: [NativeWorkspaceSeed] = []
		var changes: [Change] = []
		var inputs: [URL: String] = [:]
		var published: [URL: String] = [:]

		init(initial: NativeRegistryState, base: URL) throws {
			active = initial.active
			self.base = base
			for entry in initial.entries {
				guard let id = UUID(uuidString: entry.localID), entries.updateValue(entry, forKey: id) == nil else { throw NativeWriteError.notRegisteredLocalWorkspace }
			}
		}

		mutating func local(_ entry: WorkspaceRegistryEntry) throws -> NativeWorkspaceSnapshot {
			guard entry.cloudID == nil, entry.availability == "local" else { throw NativeWriteError.localWorkspaceRequired }
			let root = URL(fileURLWithPath: entry.root, isDirectory: true).resolvingSymlinksInPath()
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			guard snapshot.workspaceID == UUID(uuidString: entry.localID) else { throw NativeWriteError.notRegisteredLocalWorkspace }
			try NativeWorkspaceSeed.validate(snapshot)
			inputs[root] = try snapshot.revision
			return snapshot
		}

		mutating func append(_ operation: Operation, resuming: Bool) throws {
			let id = operation.workspaceID
			var counts: (Int?, Int?) = (nil, nil)
			let entry: WorkspaceRegistryEntry
			switch operation.op {
			case .create, .duplicate, .register, .restore:
				guard entries[id] == nil, let name = operation.name else { throw NativeWriteError.operationCollision(id) }
				let path = operation.root.map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath() } ?? base.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
				guard !entries.values.contains(where: { URL(fileURLWithPath: $0.root, isDirectory: true).resolvingSymlinksInPath().path == path.path }) else { throw NativeWriteError.operationCollision(id) }
				entry = .init(localID: id.uuidString.lowercased(), root: path.path, displayName: name, cloudID: nil, schemaVersion: "22.9.0", availability: "local", exists: true)
				if operation.root != nil {
					counts.0 = try local(entry).streams.count
				} else {
					guard resuming || !FileManager.default.fileExists(atPath: path.path) else { throw NativeWriteError.operationCollision(id) }
					let source = try operation.source.map { sourceID -> NativeWorkspaceSnapshot in
						guard let row = entries[sourceID] else { throw NativeWriteError.notRegisteredLocalWorkspace }
						return try local(row)
					}
					let seed = try NativeWorkspaceSeed(id: id, root: path, source: source)
					seeds.append(seed)
					counts = (source?.streams.count ?? 1, seed.files.values.count(where: { $0 != "directory" }))
				}
				entries[id] = entry
			case .rename, .select, .remove:
				guard var row = entries[id] else { throw NativeWriteError.notRegisteredLocalWorkspace }
				if !seeds.contains(where: { $0.id == id }) {
					_ = try local(row)
				}
				if let name = operation.name {
					row.displayName = name
					entries[id] = row
				} else if operation.op == .select {
					active = id
				} else {
					guard active != id, !seeds.contains(where: { $0.id == id }) else {
						throw NativeEditIssue(.invalidTarget, "Select a different workspace before detaching an existing registration.")
					}
					entries.removeValue(forKey: id)
				}
				entry = row
			}
			changes.append(.init(operation: operation, root: entry.root, streams: counts.0, files: counts.1))
		}

		func update(_ database: NativeTransactionDatabase, initial: NativeRegistryState) throws {
			for row in initial.entries {
				guard let id = UUID(uuidString: row.localID) else { throw NativeWriteError.invalidBatch }
				if let current = entries[id] {
					guard current.root == row.root else { throw NativeWriteError.operationCollision(id) }
					if current.displayName != row.displayName {
						try database.execute("UPDATE workspaces SET display_name=? WHERE local_uuid=? AND cloud_uuid IS NULL", [.text(current.displayName), .text(row.localID)])
					}
				} else {
					try database.execute("DELETE FROM workspaces WHERE local_uuid=? AND cloud_uuid IS NULL", [.text(row.localID)])
				}
			}
			let prior = Set(initial.entries.compactMap { UUID(uuidString: $0.localID) })
			for (id, row) in entries where !prior.contains(id) {
				try database.execute("INSERT INTO workspaces(local_uuid,root_path,display_name,schema_version,availability) VALUES(?,?,?,?,'local')", [.text(row.localID), .text(row.root), .text(row.displayName), .text(row.schemaVersion)])
			}
			if let active, active != initial.active, let current = entries[active] {
				try database.execute("INSERT INTO meta(key,value) VALUES('active_local_uuid',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(current.localID)])
			}
		}

		static func proof(_ url: URL) throws -> String {
			let snapshot = try NativeWorkspaceSnapshot.read(from: url)
			return try NativeWorkspaceManagement.digest([snapshot.revision, NativeWorkspaceManagement.digest(NativeWorkspaceSeed.assets(in: url))])
		}

		mutating func publish(pending: Intent?, intentURL: URL, fingerprint: String, result: Result) throws {
			let manager = FileManager.default
			let directory = intentURL.deletingLastPathComponent()
			var roots: [String: String] = [:], sources: [String: String] = [:]
			var staged: [(URL, URL)] = []
			var stages: [String: UUID] = [:]
			defer {
				if !manager.fileExists(atPath: intentURL.path) {
					for (stage, _) in staged {
						try? manager.removeItem(at: stage)
					}
				}
			}
			for seed in seeds {
				let stageID = pending?.stages[seed.id.uuidString] ?? UUID()
				stages[seed.id.uuidString] = stageID
				let stage = directory.appendingPathComponent(stageID.uuidString + ".ready", isDirectory: true)
				if let source = seed.source {
					sources[seed.id.uuidString] = try NativeWorkspaceManagement.digest([source.revision, NativeWorkspaceManagement.digest(seed.files)])
				}
				let location: URL
				if pending == nil {
					guard !manager.fileExists(atPath: stage.path) else { throw NativeWriteError.operationCollision(seed.id) }
					let work = directory.appendingPathComponent(UUID().uuidString + ".staging", isDirectory: true)
					defer { try? manager.removeItem(at: work) }
					try seed.stage(at: work)
					try manager.moveItem(at: work, to: stage)
					location = stage
				} else {
					location = manager.fileExists(atPath: seed.root.path) ? seed.root : stage
				}
				if location == stage {
					staged.append((location, seed.root))
				}
				roots[seed.id.uuidString] = try Self.proof(location)
				published[seed.root] = roots[seed.id.uuidString]
			}
			if let pending {
				guard pending.after == result.after.revision, pending.roots == roots, pending.sources == sources else { throw NativeWriteError.conflict(result.batchID) }
			} else {
				let intent = Intent(fingerprint: fingerprint, before: result.before, after: result.after.revision, changes: changes, roots: roots, sources: sources, stages: stages)
				try NativeFilePublication.publish(JSONEncoder().encode(intent), to: intentURL)
			}
			for (stage, destination) in staged {
				try manager.moveItem(at: stage, to: destination)
				try NativeFilePublication.flush(destination.deletingLastPathComponent())
			}
		}

		func recheck() throws {
			for (root, revision) in inputs {
				let snapshot = try NativeWorkspaceSnapshot.read(from: root)
				guard try snapshot.revision == revision else { throw NativeWriteError.conflict(snapshot.workspaceID) }
				try NativeWorkspaceSeed.validate(snapshot)
			}
			for seed in seeds {
				try seed.recheck()
				guard try Self.proof(seed.root) == published[seed.root] else { throw NativeWriteError.conflict(seed.id) }
			}
		}
	}
}
