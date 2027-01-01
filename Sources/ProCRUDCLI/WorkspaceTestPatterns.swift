import ArgumentParser
import ProCRUDCore

struct WorkspaceTestPatterns: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "test-patterns", abstract: "List built-in pattern IDs, editable preferences and native value types.")
	func run() throws {
		try print(prettyJSON(NativeTestPattern.catalog))
	}
}
