import Foundation
import ProPresenterProto

/// Materializes media for a single save. Existing archive files are immutable.
final class PresentationBundleMedia {
	struct Asset {
		let path: String
		let source: URL
		let size: UInt64
		let blake3: String

		var manifestRecord: [String: Any] {
			["output_path": path, "byte_count": size, "blake3": blake3]
		}
	}

	private let directory: URL
	private let budget: ArchiveCopyBudget
	private(set) var embeddedPaths: Set<String>
	private(set) var addedAssets: [String: Asset] = [:]
	private var pathsByAsset: [UUID: Set<String>]

	init(directory: URL, budget: ArchiveCopyBudget, embeddedPaths: Set<String>, pathsByAsset: [UUID: Set<String>]) {
		self.directory = directory
		self.budget = budget
		self.embeddedPaths = embeddedPaths
		self.pathsByAsset = pathsByAsset
	}

	func discardStagedFiles() {
		for path in addedAssets.keys {
			try? FileManager.default.removeItem(at: directory.appendingPathComponent(path))
		}
	}

	func prepare(_ bytes: Data, reference: MediaReference, id: UUID, original: MediaReference?) throws -> Data {
		try budget.deadline.check()
		if let asset = reference.assetID.flatMap(UUID.init(uuidString:)),
		   let path = try NativePortableMedia.bundledExportPath(for: reference, embeddedPaths: embeddedPaths),
		   pathsByAsset[asset]?.contains(path) == true
		{
			var media = try Rv_Data_Media(serializedBytes: bytes)
			media.uuid.string = id.uuidString
			return try media.serializedData()
		}
		guard reference.dependencyKind == .file, !reference.hasProvider, reference.containerID == nil,
		      reference.identitySchemaVersion == nil || reference.identitySchemaVersion == "1",
		      reference.activeLocators.count == 1, let locator = reference.activeLocators.first
		else {
			throw DocumentEditError.unsupportedPatchValue("Expected one local file source for bundle media at \(reference.path).")
		}
		let source = try sourceFile(locator)
		let preservedAsset = original?.assetID.flatMap(UUID.init(uuidString:))
		let legacyAsset = UUID(uuidString: reference.referenceID)
		let assetID = reference.assetID.flatMap(UUID.init(uuidString:)) ?? preservedAsset ?? legacyAsset ?? id
		let path = try package(source, as: assetID)
		let occurrenceID = id == assetID ? UUID() : id
		return try Self.portableMedia(bytes, reference: reference, occurrenceID: occurrenceID, assetID: assetID, path: path)
	}

	private func sourceFile(_ locator: MediaReference.Locator) throws -> URL {
		if let path = locator.localPath ?? locator.relative, embeddedPaths.contains(path) {
			return try NativeMediaInventory.resolve(locator, workspaceRoot: directory, resourceRoot: directory)
		}
		if let absolute = locator.absolute,
		   let file = URL(string: absolute), file.isFileURL
		{
			return file.standardizedFileURL
		}
		return try NativeMediaInventory.resolve(locator, workspaceRoot: directory, resourceRoot: directory)
	}

	private func package(_ source: URL, as id: UUID) throws -> String {
		if let paths = pathsByAsset[id], !paths.isEmpty {
			for path in paths.sorted() {
				let existing = directory.appendingPathComponent(path)
				if try ArchiveFileIO.contentsEqual(source, existing, deadline: budget.deadline) {
					return path
				}
			}
			throw DocumentEditError.unsupportedPatchValue("The file at \(source.path) differs from the existing bundle asset \(id). A replacement file requires a fresh asset UUID.")
		}

		var suffix = 0
		while true {
			try budget.deadline.check()
			let path = "Media/Assets/\(ArchiveFileIO.path(source.lastPathComponent, addingNumericSuffix: suffix))"
			try DocumentArchive.validateWorkspacePath(path, limits: budget.limits)
			let destination = directory.appendingPathComponent(path)
			if !FileManager.default.fileExists(atPath: destination.path) {
				let size = try budget.copy(from: source, to: destination, entry: path)
				do {
					let checksum = try ArchiveFileIO.blake3(of: destination, deadline: budget.deadline)
					addedAssets[path] = Asset(path: path, source: source, size: size, blake3: checksum)
				} catch {
					try? FileManager.default.removeItem(at: destination)
					throw error
				}
				embeddedPaths.insert(path)
				pathsByAsset[id] = [path]
				return path
			}
			suffix += 1
		}
	}

	private static func portableMedia(
		_ bytes: Data,
		reference: MediaReference,
		occurrenceID: UUID,
		assetID: UUID,
		path: String,
	) throws -> Data {
		let local = Rv_Data_URL.with {
			$0.local.root = .show
			$0.local.path = path
		}
		let sourceFields = Set(reference.locators.map(\.field))
		let rewritten = try NativeDependencyWire.rewrite(bytes, message: Rv_Data_Media.protoMessageName, path: "") { data, message, path in
			guard message == "rv.data.URL", sourceFields.contains(String(path.dropFirst())) else { return nil }
			var url = try Rv_Data_URL(serializedBytes: data)
			url.storage = nil
			url.local = local.local
			return try url.serializedData()
		}
		var media = try Rv_Data_Media(serializedBytes: rewritten)
		media.uuid.string = occurrenceID.uuidString
		media.url.storage = nil
		media.url.local = local.local
		var output = try media.serializedData()

		if reference.assetID == nil {
			try output.append(field(10, Rv_Data_UUID.with { $0.string = assetID.uuidString }.serializedData()))
			output.append(field(11, Data("1".utf8)))
		}
		if sourceFields.isSubset(of: ["url"]), let kind = reference.kind {
			// Match the native bundle's FileProperties locator for a newly
			// authored media message, whose legacy representation had only a URL.
			let schema = try ProtobufSchema.bundled(version: .v22)
			let type = try schema.message(named: Rv_Data_Media.protoMessageName).fieldsByName[kind]
			if let type, let name = type.typeName, let file = try schema.message(named: name).fieldsByName["file"] {
				try output.append(field(type.number, field(file.number, field(1, local.serializedData()))))
			}
		}
		return output
	}

	private static func field(_ number: Int, _ data: Data) -> Data {
		ProtobufJSONPatcher.WireField.lengthDelimited(number: number, payload: data).raw
	}
}
