import Foundation
import ProPresenterProto

/// Keep the selected SourceInfo, FileProperties and legacy URL in sync while
/// a template moves from its own resource directory to a presentation.
enum NativeTemplateMedia {
	static func rebase(_ media: inout Rv_Data_Media, in directory: URL, archiveRoot: URL, embeddedPaths: Set<String>) throws -> Bool {
		let reference = try MediaReference(media: media)
		guard try NativePortableMedia.resourcePath(for: reference) != nil
			|| NativePortableMedia.bundledExportPath(for: reference, embeddedPaths: embeddedPaths) != nil
		else { return false }
		do {
			let file = try NativeMediaRendering.resolvedFile(media, contextRoot: archiveRoot, resourceRoot: directory)
			media = try relocating(media, to: .with { $0.absoluteString = file.absoluteString })
			return true
		} catch {
			// A relative locator left on the transient slide would silently
			// select a different file under the presentation's resource root.
			media = try relocating(media, to: .init())
			throw error
		}
	}

	/// Prepare the final graph before copying so target checks (including
	/// downgrade failures) still run before any destination files are created.
	static func prepare(_ presentation: inout Rv_Data_Presentation, absoluteURLs: Set<String>, existingIDs: Set<UUID>, budget: ArchiveCopyBudget) throws -> [String: URL] {
		guard !absoluteURLs.isEmpty else { return [:] }
		var assets: [UUID: (path: String, source: URL)] = [:]
		var occurrenceIDs = existingIDs
		let data = try NativeDependencyWire.rewrite(presentation.serializedData(), message: Rv_Data_Presentation.protoMessageName, path: "") { bytes, message, _ in
			guard message == Rv_Data_Media.protoMessageName else { return nil }
			var media = try Rv_Data_Media(serializedBytes: bytes)
			guard case let .absoluteString(value)? = media.url.storage, absoluteURLs.contains(value),
			      let file = URL(string: value), file.isFileURL,
			      try NativeMediaRendering.requiresAdapter(media)
			else { return bytes }
			let reference = try MediaReference(media: media)
			guard let occurrence = UUID(uuidString: reference.referenceID),
			      let asset = reference.assetID.flatMap(UUID.init(uuidString:)),
			      reference.locators.allSatisfy({ $0.absolute == value && $0.localPath == nil })
			else { return bytes }
			if !occurrenceIDs.insert(occurrence).inserted {
				media.uuid.string = UUID().uuidString
			}
			// Each batch operation can extract the same Theme into a different directory.
			let path: String
			if let existing = assets[asset] {
				guard try ArchiveFileIO.contentsEqual(existing.source, file, deadline: budget.deadline) else {
					throw DocumentArchiveError.assetCollision(existing.path)
				}
				path = existing.path
			} else {
				path = "Media/\(asset.uuidString.lowercased())/\(file.lastPathComponent)"
				try DocumentArchive.validateWorkspacePath(path, limits: budget.limits)
				assets[asset] = (path, file)
			}
			return try relocating(media, to: .with {
				$0.relativePath = path
				$0.local.root = .currentResource
				$0.local.path = path
			}).serializedData()
		}
		if !assets.isEmpty {
			presentation = try Rv_Data_Presentation(serializedBytes: data)
		}
		return Dictionary(uniqueKeysWithValues: assets.values.map { ($0.path, $0.source) })
	}

	static func copy(_ files: [String: URL], to directory: URL, budget: ArchiveCopyBudget) throws {
		for (path, source) in files {
			var destination = directory
			for component in path.split(separator: "/") {
				destination.appendPathComponent(String(component))
				if (try? FileManager.default.destinationOfSymbolicLink(atPath: destination.path)) != nil {
					throw DocumentArchiveError.unsafeWorkspaceEntry(path)
				}
			}
			if FileManager.default.fileExists(atPath: destination.path) {
				guard try ArchiveFileIO.contentsEqual(source, destination, deadline: budget.deadline) else { throw DocumentArchiveError.assetCollision(path) }
			} else {
				try budget.copy(from: source, to: destination, entry: path)
			}
		}
	}

	private static func relocating(_ media: Rv_Data_Media, to location: Rv_Data_URL) throws -> Rv_Data_Media {
		let fields = try Set(MediaReference(media: media).locators.map(\.field))
		let data = try NativeDependencyWire.rewrite(media.serializedData(), message: Rv_Data_Media.protoMessageName, path: "") { bytes, message, path in
			guard message == Rv_Data_URL.protoMessageName, fields.contains(String(path.dropFirst())) else { return nil }
			var url = try Rv_Data_URL(serializedBytes: bytes)
			url.storage = location.storage
			url.relativeFilePath = location.relativeFilePath
			return try url.serializedData()
		}
		var result = try Rv_Data_Media(serializedBytes: data)
		if !result.hasURL {
			result.url = location
		}
		return result
	}
}
