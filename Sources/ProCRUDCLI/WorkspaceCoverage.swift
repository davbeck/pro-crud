import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceCoverage: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "coverage", abstract: "Inspect native 22.x editing coverage by receiving release, kind, scope, operation and property. Optionally scan a workspace for unknown or unavailable sources.", discussion: "Use --fields for descriptor paths, storage, ownership and evidence. Each * is a collection entry. Resolve concrete paths with workspace targets --fields.")
	@Argument(help: "Optional exact workspace root to check for coverage gaps.") var input: String?
	@Option(help: "Filter by native kind, such as Presentation or Workspace.") var kind: String?
	@Option(help: "Filter by shared or client scope.") var scope: WorkspaceDump.Scope?
	@Option(help: "Show the fields declared by one message, such as Slide.Element.") var message: String?
	@Option(help: "Filter by operation from workspace operations.") var operation: String?
	@Option(help: "Filter by edit status. Use native-verified, implemented, untested, blocked or inapplicable.") var status: String?
	@OptionGroup var target: NativeTargetOptions
	@Flag(help: "Include field-level rows and enum values.") var fields = false

	func run() throws {
		let edit = operation.flatMap(NativeEditCommand.init(rawValue:))
		let match = status.flatMap(NativeEditingCoverage.Status.init(rawValue:))
		guard operation == nil || edit != nil else { throw ValidationError("Unknown native edit operation.") }
		guard status == nil || match != nil else { throw ValidationError("Unknown coverage status.") }
		let snapshot = try input.map { try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: $0)) }
		let matrix = try NativeEditingCoverage(snapshot: snapshot, kind: kind, scope: scope?.value, fields: fields, owner: message, command: edit, editStatus: match, targetVersion: target.targetVersion ?? (snapshot == nil ? nil : .installed))
		try print(prettyJSON(matrix))
	}
}
