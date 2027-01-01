import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceSyncStatus: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "sync-status", abstract: "Check whether this Mac's last shared version includes an edit. Catalog moves and removals return unverified. This command does not contact Cloud.")
	@Argument(help: "Exact native workspace root.") var input: String
	@Option(help: "Operation UUID from a Cloud edit receipt.") var operation: String

	func run() throws {
		guard let id = UUID(uuidString: operation) else { throw ValidationError("--operation requires a UUID.") }
		try print(prettyJSON(NativeCloudSyncStatus.read(operationID: id, in: URL(fileURLWithPath: input))))
	}
}
