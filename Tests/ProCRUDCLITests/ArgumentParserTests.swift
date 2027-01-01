import ProCRUDCore
import Testing
@testable import ProCRUDCLI

@Suite("Argument parser")
struct ArgumentParserTests {
	@Test func reportsBuildVersion() {
		#if DEBUG
			let prefix = "DEBUG "
		#else
			let prefix = ""
		#endif
		#expect(ProCRUD.configuration.version == "\(prefix)\(proCRUDVersion) (\(proCRUDGitCommit))")
	}
}

extension ArgumentParserTests {
	@Test func dottedReleasesSelectInterchangeAndNativeCapabilities() throws {
		for version in ["21.0", "21.4.1", "22.0.1", "22.1", "22.12.4"] {
			let target = try CompatibilityCommand.parse(["Document.pro", "--target-version", version])
			#expect(target.target.targetVersion.rawValue == String(version.prefix(2)))
			let base = ["Workspace", "--file", "edits.json", "--registry", "registry-v1.sqlite3", "--target-version", version]
			if version.hasPrefix("21") {
				#expect(throws: (any Error).self) { try WorkspaceApply.parse(base) }
			} else {
				#expect(try WorkspaceApply.parse(base).arguments.target.targetVersion?.rawValue == version)
				#expect(try WorkspacePreflight.parse(base).arguments.target.targetVersion?.rawValue == version)
				#expect(try WorkspaceCoverage.parse(["--target-version", version]).target.targetVersion?.rawValue == version)
				#expect(try WorkspaceTargets.parse(["Workspace", "--target-version", version]).target.targetVersion?.rawValue == version)
			}
		}
	}
}
