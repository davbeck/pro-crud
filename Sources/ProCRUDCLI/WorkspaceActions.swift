import ArgumentParser
import ProCRUDCore

struct WorkspaceActions: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "actions", abstract: "List typed action payloads, owner fields, target definitions and authoring commands.")
	func run() throws {
		try print(prettyJSON(NativeActionCatalog()))
	}
}
