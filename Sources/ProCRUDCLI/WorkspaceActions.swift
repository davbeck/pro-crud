import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceActions: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "actions", abstract: "List typed action payloads, owner fields, target definitions and authoring commands.")
	func run() throws {
		try print(prettyJSON(NativeActionCatalog()))
	}
}

struct WorkspaceDataLinks: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "data-links", abstract: "List data sources and visibility conditions available on native slide elements.")
	func run() throws {
		try print(prettyJSON(NativeDataLinkCatalog()))
	}
}

struct WorkspaceEffects: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "effects", abstract: "List media effects, transition renderers, text animations and parameters. Pass a workspace for presets and examples in use.")
	@Argument(help: "Optional local workspace root.") var input: String?

	func run() throws {
		let snapshot = try input.map { try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: $0)) }
		try print(prettyJSON(NativeEffectCatalog(snapshot: snapshot)))
	}
}
