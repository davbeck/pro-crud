import Foundation
import ProPresenterProto

public enum NativeThemeExporter {
	public static func bundle(
		_ projection: NativeProtobufProjection,
		from snapshot: NativeWorkspaceSnapshot,
		to output: URL,
		replace: Bool = false,
		targetVersion: ProPresenterTargetVersion = .v22,
	) throws -> BundleResult {
		try projection.requireComplete()
		guard projection.messageType == Rv_Data_Template.Document.protoMessageName,
		      let path = projection.identity.corePath,
		      path.split(separator: "/").count == 2, path.hasSuffix("/Theme")
		else { throw NativeSemanticError.invalidValue(path: projection.identity.documentID.uuidString, expected: "named Theme stream with path <name>/Theme") }
		try DocumentArchive.validateWorkspacePath(path, limits: .default)
		guard output.pathExtension.lowercased() == "protheme" else {
			throw DocumentArchiveError.outputExtension(expected: "proTheme", actual: output.pathExtension)
		}
		try WorkspaceInspector.requireLegacyAccess(at: output)

		let staging = FileManager.default.temporaryDirectory.appendingPathComponent("ProCRUD-native-theme-\(UUID().uuidString)")
		let themeURL = staging.appendingPathComponent(path)
		let resources = themeURL.deletingLastPathComponent()
		try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: staging) }

		// ROOT_CURRENT_RESOURCE is relative to the named Theme directory.
		let exporter = NativeDependencyExport(snapshot: snapshot, target: targetVersion, directory: resources)
		let data = try exporter.rewrite(projection.protobuf, message: projection.messageType, path: path)
		try exporter.publishDocuments()
		try data.write(to: themeURL)
		return try DocumentArchive.bundleWithReport(staging, to: output, replace: replace, targetVersion: targetVersion)
	}
}
