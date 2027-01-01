import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceCommand: ParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "workspace", abstract: "Inspect workspaces and edit native ProPresenter 22.2 documents and settings.",
		discussion: """
		Use workspace inspect ROOT to identify storage. For native storage, match ROOT and its local ID with workspace discover --registry PATH. Use workspace inventory ROOT for shared and client streams, workspace targets ROOT for selectors and workspace operations for the JSON contract. Preview with workspace preflight, then commit with workspace apply. See docs format --document native-editing for examples. For legacy storage, use edit on individual document files.

		Keep ProPresenter closed during edits. Your background Workspaces service and its Snapshots child can stay running. The registry identifies Cloud workspaces automatically. Open the edited Cloud workspace in ProPresenter afterward to sync.
		""",
		subcommands: [
			WorkspaceDiscover.self, WorkspaceManage.self, WorkspaceDeviceMappings.self, WorkspaceRecover.self, WorkspaceInspect.self, WorkspaceInventory.self, WorkspaceContents.self,
			WorkspaceDump.self, WorkspaceConfiguration.self, WorkspaceMedia.self, WorkspaceArrangementReferences.self,
			WorkspaceTargets.self, WorkspaceReferences.self, WorkspaceOperations.self, WorkspaceCoverage.self, WorkspaceActions.self, WorkspaceDataLinks.self, WorkspaceEffects.self, WorkspaceTestPatterns.self, WorkspacePreflight.self, WorkspaceApply.self, WorkspaceSetText.self, WorkspaceSetSlideNotes.self, WorkspaceSetCopyrightTitle.self,
			WorkspaceMoveCue.self, WorkspaceTransferCue.self, WorkspaceRenameCueGroup.self, WorkspaceSetArrangementGroups.self,
			WorkspacePlanningCenterSequence.self, WorkspacePlaylistOverrides.self, WorkspaceSchedule.self, WorkspaceSyncStatus.self,
			WorkspaceExport.self, WorkspaceExportPlaylist.self, WorkspaceExportDependencies.self,
		],
	)
}

struct WorkspaceMoveCue: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "move-cue", abstract: "Move an existing native cue after another cue in the same group. Keep ProPresenter closed during the write.")
	@Argument(help: "Exact registered native workspace root.") var input: String
	@Option(help: "Shared Presentation stream UUID.") var stream: String
	@Option(help: "Cue UUID from workspace contents.") var cue: String
	@Option(help: "Anchor cue UUID in the same group.") var after: String
	@Option(help: "Exact local registry-v1.sqlite3 path.") var registry: String

	func validate() throws {
		guard [stream, cue, after].allSatisfy({ UUID(uuidString: $0) != nil }) else { throw ValidationError("--stream, --cue and --after require UUIDs.") }
	}

	func run() throws {
		guard let streamID = UUID(uuidString: stream), let cueID = UUID(uuidString: cue), let anchorID = UUID(uuidString: after) else { throw ValidationError("--stream, --cue and --after require UUIDs.") }
		let receipts = try NativeLocalWorkspaceWriter.edit(.moveCue(cueID, after: anchorID), documentID: streamID, in: URL(fileURLWithPath: input), registry: URL(fileURLWithPath: registry))
		try print(prettyJSON(Result(documentID: streamID, cueID: cueID, afterCueID: anchorID, changed: !receipts.isEmpty, receipts: receipts)))
	}

	private struct Result: Encodable {
		let documentID: UUID
		let cueID: UUID
		let afterCueID: UUID
		let changed: Bool
		let receipts: [NativeLocalCommitReceipt]
	}
}

struct WorkspaceSetSlideNotes: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "set-slide-notes", abstract: "Set native Slide Notes by exact slide-action UUID. Keep ProPresenter closed during the write.")
	@Argument(help: "Exact registered native workspace root.") var input: String
	@Option(help: "Shared Presentation stream UUID.") var stream: String
	@Option(help: "Presentation slide-action UUID from dump ROOT --native-stream UUID.") var action: String
	@Option(help: "Exact local registry-v1.sqlite3 path.") var registry: String
	@Option(help: "Replacement plain text; retains the first existing character's formatting. Empty text clears notes.") var text: String?
	@Option(help: "RTF file containing the complete replacement notes, including formatting.") var rtf: String?

	func validate() throws {
		guard UUID(uuidString: stream) != nil, UUID(uuidString: action) != nil else { throw ValidationError("--stream and --action require UUIDs.") }
		guard (text != nil) != (rtf != nil) else { throw ValidationError("Provide exactly one of --text or --rtf.") }
	}

	func run() throws {
		guard let streamID = UUID(uuidString: stream), let actionID = UUID(uuidString: action) else { throw ValidationError("--stream and --action require UUIDs.") }
		let content: NativeSlideNotesContent
		if let text {
			content = .text(text)
		} else if let rtf {
			content = try .rtf(Data(contentsOf: URL(fileURLWithPath: rtf)))
		} else {
			throw ValidationError("Provide --text or --rtf.")
		}
		let receipts = try NativeLocalWorkspaceWriter.edit(.slideNotes(actionID: actionID, content: content), documentID: streamID, in: URL(fileURLWithPath: input), registry: URL(fileURLWithPath: registry))
		try print(prettyJSON(Result(documentID: streamID, actionID: actionID, changed: !receipts.isEmpty, receipts: receipts)))
	}

	private struct Result: Encodable {
		let documentID: UUID
		let actionID: UUID
		let changed: Bool
		let receipts: [NativeLocalCommitReceipt]
	}
}

struct WorkspaceExportPlaylist: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "export-playlist", abstract: "Export a native playlist with its portable Presentation and file dependencies to a separate .proPlaylist archive.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "Exact playlist UUID from workspace contents; this is a tree node, not the PlaylistLibrary stream UUID.") var playlist: String
	@Option(help: "Separate .proPlaylist output path.") var output: String
	@OptionGroup var target: TargetVersionOptions
	@Flag(help: "Replace an existing archive atomically.") var replace = false

	func run() throws {
		guard let id = UUID(uuidString: playlist) else { throw ValidationError("--playlist requires a UUID.") }
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		let result = try NativePlaylistExporter.bundle(from: snapshot, playlistID: id, to: URL(fileURLWithPath: output), replace: replace, targetVersion: target.targetVersion)
		try print(prettyJSON(result))
	}
}

struct WorkspaceSetCopyrightTitle: ParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "set-copyright-title",
		abstract: "Set a native Presentation's CCLI song title atomically. Keep ProPresenter closed during the write.",
	)
	@Argument(help: "Exact registered native workspace root.") var input: String
	@Option(help: "Exact shared Presentation stream UUID from workspace inventory.") var stream: String
	@Option(help: "Exact local registry-v1.sqlite3 path.") var registry: String
	@Option(help: "CCLI song title; an empty string clears the title.") var title: String

	func validate() throws {
		guard UUID(uuidString: stream) != nil else { throw ValidationError("--stream requires a UUID.") }
	}

	func run() throws {
		guard let id = UUID(uuidString: stream) else { throw ValidationError("--stream requires a UUID.") }
		let root = URL(fileURLWithPath: input).resolvingSymlinksInPath()
		let receipts = try NativeLocalWorkspaceWriter.edit(.copyrightTitle(title), documentID: id, in: root, registry: URL(fileURLWithPath: registry))
		try print(prettyJSON(Result(root: root.path, documentID: id, changed: receipts.contains { !$0.alreadyApplied }, receipts: receipts)))
	}

	private struct Result: Encodable {
		let root: String
		let documentID: UUID
		let changed: Bool
		let receipts: [NativeLocalCommitReceipt]
	}
}

struct WorkspaceConfiguration: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "configuration", abstract: "Inspect native saved/live Looks and shared/client screen definitions without merging unrelated settings.")
	@Argument(help: "Exact native workspace root.") var input: String

	func run() throws {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		try print(prettyJSON(NativeWorkspaceConfiguration(snapshot: snapshot)))
	}
}

struct WorkspaceMedia: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "media", abstract: "Inspect native document, playlist and Workspace media identities and local file availability; report uninspected streams explicitly.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Flag(help: "Hash regular files to check locator and shared-asset content agreement (30-second total hashing budget).") var hashFiles = false
	@Flag(help: "Also inspect checksum-verified native MediaStore asset/reference models and report materialized associations separately from file availability.") var assetStore = false

	func run() throws {
		try print(prettyJSON(report()))
	}

	func report() throws -> NativeMediaInventory {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		return try NativeMediaInventory(snapshot: snapshot, hashFiles: hashFiles, inspectAssetStore: assetStore)
	}
}

struct WorkspaceExport: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "export", abstract: "Export a supported native Presentation or Theme stream as protobuf interchange to a separate destination.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "Exact shared native document UUID.") var stream: String
	@Option(help: "Separate raw .pro or Theme path, or .proTheme archive with supported media. Native workspaces cannot be output destinations.") var output: String
	@OptionGroup var target: TargetVersionOptions
	@Flag(help: "Replace an existing output file atomically.") var replace = false

	func run() throws {
		guard let id = UUID(uuidString: stream) else { throw ValidationError("--stream requires a UUID.") }
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		guard let source = snapshot.streams.first(where: { $0.identity.documentID == id && $0.identity.scope == .shared }) else { throw ValidationError("No shared native stream matches \(stream).") }
		let projection = try source.protobufProjection()
		let url = URL(fileURLWithPath: output)
		let compatibility: DocumentCompatibilityReport
		if url.pathExtension.lowercased() == "protheme" {
			compatibility = try NativeThemeExporter.bundle(projection, from: snapshot, to: url, replace: replace, targetVersion: target.targetVersion).compatibility
		} else {
			let document = try ProPresenterDocument(payload: projection.payload(), origin: .raw(url))
			compatibility = try DocumentCompatibility.analyze(document, target: target.targetVersion)
			try DocumentWriter.writeRaw(document, to: url, replace: replace, targetVersion: target.targetVersion)
		}
		try print(prettyJSON(Result(path: url.path, sourceDocumentID: id, compatibility: compatibility, retainedNativeMetadata: projection.retainedMetadataPaths)))
	}

	private struct Result: Encodable {
		let path: String
		let sourceDocumentID: UUID
		let compatibility: DocumentCompatibilityReport
		let retainedNativeMetadata: [String]
	}
}

struct WorkspaceContents: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "contents", abstract: "Resolve native libraries, presentation/group/arrangement order, and playlist trees from one consistent snapshot.")
	@Argument(help: "Exact native workspace root.") var input: String

	func run() throws {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		try print(prettyJSON(NativeWorkspaceContents(snapshot: snapshot)))
	}
}

struct WorkspaceInventory: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "inventory", abstract: "Read a consistent native SQLite inventory and verify snapshot checksums.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Flag(help: "Also check mapped native document and configuration protobuf views and list unmapped fields. Projection does not enable configuration export or editing.") var projections = false

	func run() throws {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		try print(prettyJSON(NativeInventory(snapshot, includeProjections: projections)))
	}
}

private struct NativeInventory: Encodable {
	var root: String
	var workspaceID: UUID
	var storage = WorkspaceStorage.nativeLoro
	var schemaVersion = NativeWorkspaceSnapshot.schemaVersion
	var loroBindingVersion = NativeWorkspaceSnapshot.loroBindingVersion
	var streams: [NativeWorkspaceStream.Identity]
	var projections: [ProjectionStatus]?
	var unresolvedCapabilities = ["non-menu-key-mapping-identities", "configuration-export-and-editing", "remaining-native-edit-families", "native-media-store-transactions", "cloud-merge"]

	init(_ snapshot: NativeWorkspaceSnapshot, includeProjections: Bool) throws {
		root = snapshot.root.path
		workspaceID = snapshot.workspaceID
		streams = snapshot.streams.map(\.identity)
		if includeProjections {
			projections = try snapshot.streams.filter(\.supportsProtobufProjection).map { stream in
				guard stream.identity.availability == .available else { return .init(documentID: stream.identity.documentID, scope: stream.identity.scope, issues: [], failure: "unavailable-local-content") }
				do {
					if stream.identity.scope == .shared, ["PlaylistLibrary", "PlaylistMedia", "PlaylistAudio"].contains(stream.identity.kind) {
						let client = snapshot.streams.first { $0.identity.documentID == stream.identity.documentID && $0.identity.scope == .client }
						let projection = try NativePlaylistProjection(shared: stream, client: client)
						let issues = projection.unappliedClientNodeIDs.map { id in
							NativeProjectionIssue(path: "/client/root/node_states/\(id.uuidString)", message: "Client expansion state has no matching shared playlist/group; retained in the native source.")
						}
						return .init(documentID: stream.identity.documentID, scope: stream.identity.scope, issues: issues, failure: nil)
					}
					let projection = try stream.protobufProjection()
					return .init(documentID: stream.identity.documentID, scope: stream.identity.scope, issues: projection.issues, failure: nil)
				} catch let error as NativeProjectionError {
					return .init(documentID: stream.identity.documentID, scope: stream.identity.scope, issues: error.issues, failure: nil)
				} catch let error as NativeSemanticError {
					return .init(documentID: stream.identity.documentID, scope: stream.identity.scope, issues: [], failure: error.description)
				}
			}
		}
	}

	struct ProjectionStatus: Encodable {
		let documentID: UUID
		let scope: NativeWorkspaceStream.Scope
		let issues: [NativeProjectionIssue]
		let failure: String?
	}
}

struct WorkspaceDump: ParsableCommand {
	enum Scope: String, ExpressibleByArgument {
		case shared, client
		var value: NativeWorkspaceStream.Scope {
			self == .shared ? .shared : .client
		}
	}

	static let configuration = CommandConfiguration(commandName: "dump", abstract: "Decode native Loro streams as typed diagnostic values; this is not an editable protobuf projection.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "One exact native stream UUID. Omit to dump all streams, including client state.") var stream: String?
	@Option(help: "Filter stream scope: shared or client.") var scope: Scope?

	func run() throws {
		let id: UUID?
		if let stream {
			guard let parsed = UUID(uuidString: stream) else { throw ValidationError("--stream requires a UUID.") }
			id = parsed
		} else {
			id = nil
		}
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		let selected = snapshot.streams.filter { value in
			(id == nil || value.identity.documentID == id) && (scope == nil || value.identity.scope == scope?.value)
		}
		guard !selected.isEmpty else { throw ValidationError("No native streams match the requested identity and scope.") }
		let content = try selected.map { value in
			try NativeStreamContent(identity: value.identity, value: value.snapshot == nil ? nil : value.decodedValue(),
			                        diagnostic: value.snapshot == nil ? "unavailable-local-content" : nil)
		}
		try print(prettyJSON(content))
	}
}

private struct NativeStreamContent: Encodable {
	var identity: NativeWorkspaceStream.Identity
	var value: NativeWorkspaceValue?
	var diagnostic: String?
}

struct WorkspaceDiscover: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "discover", abstract: "Read registered workspace identities without selecting an active workspace.")
	@Option(help: "Exact native registry-v1.sqlite3 path. Only workspace metadata is read.") var registry: String?
	@Flag(help: "Include the active local UUID and revision of a version-1 registry.") var state = false
	@Option(help: "Exact macOS ProPresenter preference plist path. Read legacy userWorkspaces hints; active/minimum-version hints do not establish current storage or source version.") var preferences: String?

	func validate() throws {
		guard !state || registry != nil, (registry != nil) != (preferences != nil) else { throw ValidationError("Provide exactly one of --registry or --preferences.") }
	}

	func run() throws {
		if let registry, state {
			try print(prettyJSON(NativeRegistryState.read(from: URL(fileURLWithPath: registry))))
		} else if let registry {
			try print(prettyJSON(WorkspaceRegistry.read(from: URL(fileURLWithPath: registry))))
		} else if let preferences {
			try print(prettyJSON(WorkspacePreferences.read(from: URL(fileURLWithPath: preferences))))
		}
	}
}

struct WorkspaceInspect: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "inspect", abstract: "Report storage evidence and supported operations without selecting or migrating a workspace.")

	@Argument(help: "Exact workspace root. Legacy storage can be in active use by an older ProPresenter version or awaiting migration.") var input: String

	func run() throws {
		let report = try WorkspaceInspector.inspect(URL(fileURLWithPath: input))
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
		try print(String(decoding: encoder.encode(report), as: UTF8.self))
	}
}
