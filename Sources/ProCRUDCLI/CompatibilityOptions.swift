import ArgumentParser
import Foundation
import ProCRUDCore

extension ProPresenterTargetVersion: ExpressibleByArgument {
	public init?(argument: String) {
		self.init(applicationVersion: argument)
	}
}

extension NativeEditingTarget: ExpressibleByArgument {}

struct NativeTargetOptions: ParsableArguments {
	@Option(help: "Receiving native editor release, such as 22.0, 22.1 or 22.3.1. Defaults to the local 22.x installation when available.")
	var targetVersion: NativeEditingTarget?
}

struct TargetVersionOptions: ParsableArguments {
	@Option(help: "Output family 21 or 22. Dotted releases such as 21.4 and 22.1 use their major family. New content and exports default to 22. Ordinary edits preserve their source.")
	var targetVersion: ProPresenterTargetVersion = .v22
}

struct CompatibilityCommand: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "compatibility", abstract: "Report unqualified target features before writing an interchange document.")
	@Argument(help: "Raw document, expanded single export, or archive.") var input: String
	@OptionGroup var target: TargetVersionOptions

	func run() throws {
		let document = try DocumentLoader.load(from: URL(fileURLWithPath: input))
		let report: DocumentCompatibilityReport
		if case .playlist = document.payload, let resources = document.resourceDirectory,
		   document.origin != .raw(URL(fileURLWithPath: input))
		{
			report = try DocumentCompatibility.analyzeExportContents(in: resources, target: target.targetVersion)
		} else {
			report = try DocumentCompatibility.analyze(document, target: target.targetVersion)
		}
		try print(prettyJSON(report))
		if !report.canWrite {
			throw ExitCode.failure
		}
	}
}
