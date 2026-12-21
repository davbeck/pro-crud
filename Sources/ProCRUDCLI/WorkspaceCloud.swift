import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceCloudOptions: ParsableArguments {
	@Option(name: .customLong("cloud-id"), help: "Required for Cloud edits only. Pass the exact cloudID from workspace discover. Open the workspace in ProPresenter after editing to sync.", transform: { value in
		guard let id = UUID(uuidString: value) else { throw ValidationError("--cloud-id requires a UUID.") }
		return id
	}) var cloudID: UUID?
}

struct WorkspaceSyncStatus: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "sync-status", abstract: "Check whether ProPresenter's last shared version includes a local edit. Reads this Mac's store without contacting Cloud.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "Operation UUID from a Cloud edit receipt.") var operation: String

	func run() throws {
		guard let id = UUID(uuidString: operation) else { throw ValidationError("--operation requires a UUID.") }
		try print(prettyJSON(NativeCloudSyncStatus.read(operationID: id, in: URL(fileURLWithPath: input))))
	}
}
