import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceDeviceMappings: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "device-mappings", abstract: "Inspect or edit ProPresenter's MIDI Map and DMX base address for this Mac user across workspaces.", discussion: """
	Read the current notes and revision without arguments. Close ProPresenter before applying a version-1 file with batchID, revision and operations. MIDI notes are 0 through 127. A DMX base address is 1 through 495. This does not send any device commands.

	\(NativeDeviceMappings.Command.allCases.map { ([$0.rawValue] + $0.required).joined(separator: " ") }.joined(separator: "\n"))
	""")
	@Option(help: "Mac device mappings batch manifest.") var file: String?
	@Flag(help: "Preview each mapping change without writing preferences or receipts.") var dryRun = false

	func run() throws {
		if let file {
			let batch = try NativeDeviceMappings(data: Data(contentsOf: URL(fileURLWithPath: file)))
			try print(prettyJSON(batch.run(dryRun: dryRun)))
		} else {
			guard !dryRun else { throw ValidationError("Provide a mappings file with --dry-run.") }
			try print(prettyJSON(NativeDeviceMappings.inspect()))
		}
	}
}
