import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceReferences: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "references", abstract: "Inspect native definitions, scoped links, resource paths and incomplete sources.")
	@Argument(help: "Exact native workspace root.") var input: String

	func run() throws {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		try print(prettyJSON(NativeWorkspaceReferences(snapshot: snapshot)))
	}
}

struct WorkspaceTargets: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "targets", abstract: "List native selectors, effective order, parent relationships and eligible operations.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "One exact native stream UUID.") var stream: String?
	@Option(help: "Filter by shared or client scope.") var scope: WorkspaceDump.Scope?
	@OptionGroup var target: NativeTargetOptions
	@Flag(help: "Include individual properties and absent fields.") var fields = false
	@Option(help: "Show direct path selectors for an operation, including absent optional fields. UUID-only and catalog commands use the document listing.") var operation: String?
	@Option(help: "Show selectors with this native message type, such as Action.MediaType or Slide.") var message: String?

	func run() throws {
		let edit = operation.flatMap(NativeEditCommand.init(rawValue:))
		guard operation == nil || edit != nil else { throw ValidationError("Unknown native edit operation.") }
		let id = stream.flatMap(UUID.init(uuidString:))
		if stream != nil, id == nil {
			throw ValidationError("--stream requires a UUID.")
		}
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		try print(prettyJSON(NativeWorkspaceTargets(snapshot: snapshot, streamID: id, scope: scope?.value, fields: fields, operation: edit, message: message, targetVersion: target.targetVersion ?? .installed)))
	}
}

struct WorkspaceOperations: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "operations", abstract: "List the native edit manifest contract, stream kinds, scopes and constraints as JSON.")
	@Option(help: "Show the contract for a single operation, such as add-slide or create-workspace.") var operation: String?

	func run() throws {
		try print(prettyJSON(Inventory(operation: operation)))
	}

	struct Inventory: Encodable {
		let version = NativeEditBatch.version
		let supportedSeries = "22.x"
		let schema = NativeWorkspaceSnapshot.schemaVersion
		let targetVersion = "Optional 22.x receiving editor version, for example 22.1. Defaults to the installed editor when available."
		let operations: [NativeEditCommand.Contract]
		let deviceMappings: [String: [String]]
		let management: [String: [String]]

		init(operation: String?) throws {
			func matches(_ name: String) -> Bool {
				operation == nil || operation == name
			}
			operations = NativeEditCommand.allCases.filter { matches($0.rawValue) }.map(\.contract)
			deviceMappings = Dictionary(uniqueKeysWithValues: NativeDeviceMappings.Command.allCases.filter { matches($0.rawValue) }.map { ($0.rawValue, ["op"] + $0.required) })
			management = Dictionary(uniqueKeysWithValues: NativeWorkspaceManagement.Command.allCases.filter { matches($0.rawValue) }.map { ($0.rawValue, ["op", "workspaceID"] + $0.required) })
			if let operation, operations.isEmpty, deviceMappings.isEmpty, management.isEmpty {
				throw ValidationError("Unknown native edit operation \(operation). Run workspace operations for the full list.")
			}
		}
	}
}

struct WorkspaceBatchArguments: ParsableArguments {
	@Argument(help: "Exact registered native workspace root.") var input: String
	@OptionGroup var target: NativeTargetOptions
	@Option(help: "Version-1 native edit manifest. All operations are prepared before any database write.") var file: String
	@Option(help: "Exact local registry-v1.sqlite3 path.") var registry: String

	var root: URL {
		URL(fileURLWithPath: input).resolvingSymlinksInPath()
	}

	var registryURL: URL {
		URL(fileURLWithPath: registry)
	}

	func read() throws -> NativeEditBatch {
		let manifest = URL(fileURLWithPath: file)
		return try NativeEditBatch(data: Data(contentsOf: manifest), relativeTo: manifest.deletingLastPathComponent(), targetVersion: target.targetVersion)
	}

	func preview() throws {
		let result = try NativeLocalWorkspaceWriter.preflight(read(), in: root, registry: registryURL)
		try print(prettyJSON(result))
		if !result.canApply {
			throw ExitCode.failure
		}
	}
}

struct WorkspacePreflight: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "preflight", abstract: "Preview an offline native edit batch and report independent blockers without modifying the workspace.")
	@OptionGroup var arguments: WorkspaceBatchArguments
	func run() throws {
		try arguments.preview()
	}
}

struct WorkspaceApply: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "apply", abstract: "Apply a JSON batch of native document edits atomically. Keep ProPresenter closed during the write.", discussion: """
	Use workspace operations for JSON constraints. Each operation requires stream and op. Scope defaults to shared. A question mark allows explicit null.

	\(NativeEditCommand.allCases.map(\.contract.usage).joined(separator: "\n"))
	""")
	@OptionGroup var arguments: WorkspaceBatchArguments
	@Flag(help: "Report semantic changes and blockers without opening a writable database.") var dryRun = false
	var registry: String {
		arguments.registry
	}

	func run() throws {
		if dryRun {
			return try arguments.preview()
		}
		let batch = try arguments.read()
		let result = try NativeLocalWorkspaceWriter.applyReporting(batch, in: arguments.root, registry: arguments.registryURL)
		try print(prettyJSON(result))
	}
}

enum NativeEditManifest {
	static func decode(_ data: Data, relativeTo directory: URL) throws -> [NativePresentationOperation] {
		do { return try NativeEditBatch(data: data, relativeTo: directory).validated() }
		catch { throw ValidationError("Invalid native edit manifest. \(error)") }
	}
}

struct WorkspaceManage: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "manage", abstract: "Prepare and register local workspaces, rename, select for next launch, detach or restore. Keep ProPresenter closed.", discussion: """
	Provide a version-1 registry manifest with batchID, optional revision and operations. Each operation requires op and workspaceID. New roots use the lowercase UUID beside the registry. Detaching retains the complete root.

	\(NativeWorkspaceManagement.Command.allCases.map { ([$0.rawValue] + $0.required).joined(separator: " ") }.joined(separator: "\n"))
	""")
	@Option(help: "Exact registry-v1.sqlite3 path.") var registry: String
	@Option(help: "Registry batch manifest.") var file: String
	@Flag(help: "Show the resulting registration and selection without writing files.") var dryRun = false

	func run() throws {
		let batch = try NativeWorkspaceManagement(data: Data(contentsOf: URL(fileURLWithPath: file)))
		try print(prettyJSON(batch.run(registry: URL(fileURLWithPath: registry), dryRun: dryRun)))
	}
}

struct WorkspaceRecover: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "recover", abstract: "Finish or roll back interrupted resource publication using the registered workspace's receipts. Keep ProPresenter closed.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "Exact local registry-v1.sqlite3 path.") var registry: String

	func run() throws {
		let recovered = try NativeLocalWorkspaceWriter.recover(in: URL(fileURLWithPath: input), registry: URL(fileURLWithPath: registry))
		try print(prettyJSON(["recovered": recovered]))
	}
}
