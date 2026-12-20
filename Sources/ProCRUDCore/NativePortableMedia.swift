import Foundation
import ProPresenterProto

enum NativePortableMedia {
	static func qualifies(_ data: Data, root: Int = 12) throws -> Bool {
		try resourcePath(for: MediaReference(media: Rv_Data_Media(serializedBytes: data)), root: root) != nil
	}

	static func resourcePath(for reference: MediaReference, root: Int = 12) throws -> String? {
		guard hasFileIdentity(reference),
		      let selected = reference.activeLocators.first, reference.activeLocators.count == 1, let path = selected.relative,
		      selected.localRoot == root, selected.localPath == path, path.hasPrefix("Media/")
		else { return nil }
		try DocumentArchive.validateWorkspacePath(path, limits: .default)
		guard reference.locators.allSatisfy({ $0.relative == path && $0.localPath == path && $0.localRoot == root }) else { return nil }
		return path
	}

	static func qualifiesBundledExport(_ data: Data, embeddedPaths: Set<String>) throws -> Bool {
		guard !embeddedPaths.isEmpty else { return false }
		let reference = try MediaReference(media: Rv_Data_Media(serializedBytes: data))
		return try bundledExportPath(for: reference, embeddedPaths: embeddedPaths) != nil
	}

	static func bundledExportPath(for reference: MediaReference, embeddedPaths: Set<String>) throws -> String? {
		let root = Rv_Data_URL.LocalRelativePath.Root.show.rawValue
		guard hasFileIdentity(reference), reference.activeLocators.count == 1,
		      let path = reference.activeLocators[0].localPath,
		      path.hasPrefix("Media/"), embeddedPaths.contains(path)
		else { return nil }
		try DocumentArchive.validateWorkspacePath(path, limits: .default)
		guard reference.locators.allSatisfy({ locator in
			locator.localRoot == root && locator.localPath == path
				&& locator.absolute == nil && (locator.relative == nil || locator.relative == path)
		}) else { return nil }
		return path
	}

	private static func hasFileIdentity(_ reference: MediaReference) -> Bool {
		reference.identitySchemaVersion == "1" && reference.dependencyKind == .file
			&& reference.containerID == nil && !reference.hasProvider
			&& UUID(uuidString: reference.referenceID) != nil && reference.assetID.flatMap(UUID.init(uuidString:)) != nil
	}
}
