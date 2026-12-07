import CBLAKE3
import Foundation
import ProPresenterProto

/// Maintains a native Presentation Bundle's file and reference records during an
/// offline edit. Retained media keeps its original identity and embedded file.
struct PresentationBundleEdit {
	static let manifestPath = ".procore/legacy-export-manifest.json"

	private let manifest: [String: Any]?
	private let presentationID: UUID
	private let originalOccurrences: [UUID: Occurrence]
	private let embeddedPaths: Set<String>

	var existingManifestPath: String? {
		manifest == nil ? nil : Self.manifestPath
	}

	init?(document: ProPresenterDocument, in directory: URL, presentationPath: String) throws {
		guard case let .presentation(presentation) = document.payload else { return nil }
		let manifestURL = directory.appendingPathComponent(Self.manifestPath)
		let hasManifest = FileManager.default.fileExists(atPath: manifestURL.path)
		let embeddedPaths = Set(document.embeddedAssetPaths)
		guard hasManifest || !embeddedPaths.isEmpty else { return nil }

		let references = try Self.references(in: presentation.serializedData())
		guard try hasManifest || references.contains(where: {
			try NativePortableMedia.bundledExportPath(for: $0, embeddedPaths: embeddedPaths) != nil
		}) else { return nil }
		guard let id = UUID(uuidString: presentation.uuid.string) else {
			throw EditError("The presentation has an invalid UUID.")
		}
		self.embeddedPaths = embeddedPaths
		presentationID = id
		originalOccurrences = try Self.occurrences(references, in: presentation)
		if hasManifest {
			guard let object = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL, options: .mappedIfSafe)) as? [String: Any],
			      object["version"] as? Int == 1, object["target_contract"] as? String == "presentation_bundle",
			      let records = object["documents"] as? [[String: Any]], records.count == 1,
			      records[0]["output_path"] as? String == presentationPath,
			      Self.uuid(records[0]["document_id"]) == id, object["media_references"] is [[String: Any]]
			else {
				throw EditError("The export manifest does not describe this single-presentation bundle.")
			}
			manifest = object
		} else {
			manifest = nil
		}
	}

	func updatedManifest(for payload: DocumentPayload, bytes: Data) throws -> Data? {
		guard case let .presentation(presentation) = payload, UUID(uuidString: presentation.uuid.string) == presentationID else {
			throw EditError("The edit changes the presentation identity in the bundle.")
		}
		let current = try Self.occurrences(Self.references(in: bytes), in: presentation)
		for (id, occurrence) in current {
			guard let original = originalOccurrences[id], occurrence.preservesMedia(from: original) else {
				throw EditError("The edit adds or changes the media reference at \(occurrence.media.path). Only existing media references can be retained, moved between cue actions, or removed.")
			}
		}
		guard var manifest else { return nil }
		guard var records = manifest["documents"] as? [[String: Any]],
		      let references = manifest["media_references"] as? [[String: Any]]
		else { throw EditError("The export manifest is missing document or media-reference records.") }

		var seenReferences = Set<UUID>()
		manifest["media_references"] = try references.compactMap { row -> [String: Any]? in
			guard Self.uuid(row["document_id"]) == presentationID,
			      let id = Self.uuid(row["reference_id"]), seenReferences.insert(id).inserted,
			      let original = originalOccurrences[id], let path = row["occurrence_path"] as? String,
			      Self.uuid(row["asset_id"]) == original.media.assetID.flatMap(UUID.init(uuidString:))
			else {
				throw EditError("A media reference in the export manifest disagrees with the original presentation.")
			}
			if let assetPath = try NativePortableMedia.bundledExportPath(for: original.media, embeddedPaths: embeddedPaths),
			   row["output_path"] as? String != assetPath
			{
				throw EditError("The manifest has a different file path for media reference \(id).")
			}
			guard let edited = current[id] else { return nil }
			var updated = row
			updated["occurrence_path"] = try edited.manifestPath(path, from: original)
			return updated
		}
		for (id, original) in originalOccurrences where !seenReferences.contains(id) {
			if try NativePortableMedia.bundledExportPath(for: original.media, embeddedPaths: embeddedPaths) != nil {
				throw EditError("The export manifest is missing media reference \(id).")
			}
		}
		records[0]["byte_count"] = bytes.count
		records[0]["blake3"] = Self.digest(bytes)
		manifest["documents"] = records
		return try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
	}

	private static func references(in bytes: Data) throws -> [MediaReference] {
		try MediaReference.collect(protobuf: bytes, messageType: Rv_Data_Presentation.protoMessageName)
	}

	private static func occurrences(_ references: [MediaReference], in presentation: Rv_Data_Presentation) throws -> [UUID: Occurrence] {
		var occurrences: [UUID: Occurrence] = [:]
		for reference in references {
			guard let id = UUID(uuidString: reference.referenceID), occurrences[id] == nil else {
				throw EditError("Expected a unique media reference UUID at \(reference.path).")
			}
			occurrences[id] = try Occurrence(reference, in: presentation)
		}
		return occurrences
	}

	private static func uuid(_ value: Any?) -> UUID? {
		(value as? String).flatMap(UUID.init(uuidString:))
	}

	private static func digest(_ bytes: Data) -> String {
		var hasher = blake3_hasher()
		blake3_hasher_init(&hasher)
		bytes.withUnsafeBytes { buffer in
			blake3_hasher_update(&hasher, buffer.baseAddress, buffer.count)
		}
		var output = [UInt8](repeating: 0, count: Int(BLAKE3_OUT_LEN))
		blake3_hasher_finalize(&hasher, &output, output.count)
		return output.map { String(format: "%02x", $0) }.joined()
	}

	private struct Occurrence {
		let media: MediaReference
		let actionPath: String?
		let mediaPath: ArraySlice<ComponentPath.Segment>

		init(_ media: MediaReference, in presentation: Rv_Data_Presentation) throws {
			self.media = media
			let segments = try ComponentPath(media.path).segments
			if segments.count >= 2, segments[0].field == "cues", segments[1].field == "actions",
			   case let .index(cue)? = segments[0].selector, case let .index(action)? = segments[1].selector
			{
				actionPath = "/root/cues/\(presentation.cues[cue].uuid.string)/actions/\(action)"
				mediaPath = segments.dropFirst(2)
			} else {
				actionPath = nil
				mediaPath = segments[...]
			}
		}

		func preservesMedia(from original: Self) -> Bool {
			mediaPath == original.mediaPath
				&& media.assetID == original.media.assetID && media.containerID == original.media.containerID
				&& media.identitySchemaVersion == original.media.identitySchemaVersion && media.kind == original.media.kind
				&& media.locators == original.media.locators && media.activeLocators == original.media.activeLocators
				&& media.hasProvider == original.media.hasProvider
		}

		func manifestPath(_ path: String, from original: Self) throws -> String {
			guard actionPath != original.actionPath else { return path }
			guard let actionPath, let oldPath = original.actionPath,
			      path.lowercased().hasPrefix(oldPath.lowercased() + "/")
			else {
				throw EditError("Cannot update the export manifest path for media at \(media.path).")
			}
			return actionPath + path.dropFirst(oldPath.count)
		}
	}

	private struct EditError: Error, CustomStringConvertible {
		let description: String

		init(_ reason: String) {
			description = "Cannot edit the Presentation Bundle. \(reason)"
		}
	}
}
