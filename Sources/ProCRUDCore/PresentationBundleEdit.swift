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
			      Self.uuid(records[0]["document_id"]) == id, object["media_references"] is [[String: Any]],
			      object["media"] == nil || object["media"] is [[String: Any]]
			else {
				throw EditError("The export manifest does not describe this single-presentation bundle.")
			}
			manifest = object
		} else {
			manifest = nil
		}
	}

	func stagingMedia(in directory: URL, budget: ArchiveCopyBudget) throws -> PresentationBundleMedia {
		var pathsByAsset: [UUID: Set<String>] = [:]
		for occurrence in originalOccurrences.values {
			if let id = occurrence.media.assetID.flatMap(UUID.init(uuidString:)),
			   let path = try NativePortableMedia.bundledExportPath(for: occurrence.media, embeddedPaths: embeddedPaths)
			{
				pathsByAsset[id, default: []].insert(path)
			}
		}
		return PresentationBundleMedia(directory: directory, budget: budget, embeddedPaths: embeddedPaths, pathsByAsset: pathsByAsset)
	}

	func prepare(_ payload: DocumentPayload, with staged: PresentationBundleMedia) throws -> Data {
		guard case let .presentation(presentation) = payload, UUID(uuidString: presentation.uuid.string) == presentationID else {
			throw EditError("The edit changes the presentation identity in the bundle.")
		}
		let bytes = try presentation.serializedData()
		let references = try Self.references(in: bytes)
		let paths = try Dictionary(uniqueKeysWithValues: references.map {
			try ($0.path, Occurrence($0, in: presentation))
		})
		let preferredPaths = Dictionary(grouping: references, by: { UUID(uuidString: $0.referenceID) }).mapValues { group in
			group.first { reference in
				guard let id = UUID(uuidString: reference.referenceID),
				      let original = originalOccurrences[id],
				      let occurrence = paths[reference.path]
				else { return false }
				return occurrence.actionID == original.actionID && occurrence.mediaPath == original.mediaPath
			}?.path ?? group[0].path
		}
		return try NativeDependencyWire.rewrite(bytes, message: Rv_Data_Presentation.protoMessageName, path: "") { bytes, message, path in
			guard message == Rv_Data_Media.protoMessageName, let occurrence = paths[path] else { return nil }
			guard let id = UUID(uuidString: occurrence.media.referenceID) else {
				throw EditError("Expected a media reference UUID at \(path).")
			}
			let original = originalOccurrences[id]
			if preferredPaths[id] == path, let original, occurrence.preservesMedia(from: original) {
				return bytes
			}
			let occurrenceID = preferredPaths[id] == path ? id : UUID()
			return try staged.prepare(bytes, reference: occurrence.media, id: occurrenceID, original: original?.media)
		}
	}

	func updatedManifest(for presentation: Rv_Data_Presentation, bytes: Data, staged: PresentationBundleMedia, outputPath: String) throws -> Data? {
		let current = try Self.occurrences(Self.references(in: bytes), in: presentation)
		guard var manifest else { return nil }
		guard var records = manifest["documents"] as? [[String: Any]],
		      let references = manifest["media_references"] as? [[String: Any]]
		else { throw EditError("The export manifest is missing document or media-reference records.") }

		var seen = Set<UUID>()
		var handled = Set<UUID>()
		var previousByPath: [String: [String: Any]] = [:]
		var output: [[String: Any]] = []
		for row in references {
			guard Self.uuid(row["document_id"]) == presentationID,
			      let id = Self.uuid(row["reference_id"]), seen.insert(id).inserted,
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
			if let assetPath = row["output_path"] as? String, previousByPath[assetPath] == nil {
				previousByPath[assetPath] = row
			}
			guard let edited = current[id] else { continue }
			if edited.preservesMedia(from: original) {
				var updated = row
				updated["occurrence_path"] = try edited.manifestPath(path, from: original)
				output.append(updated)
				handled.insert(id)
			}
		}
		for (id, original) in originalOccurrences where !seen.contains(id) {
			if try NativePortableMedia.bundledExportPath(for: original.media, embeddedPaths: embeddedPaths) != nil {
				throw EditError("The export manifest is missing media reference \(id).")
			}
		}
		for id in current.keys.sorted(by: { $0.uuidString < $1.uuidString }) where !handled.contains(id) {
			guard let occurrence = current[id] else { continue }
			guard let path = try NativePortableMedia.bundledExportPath(for: occurrence.media, embeddedPaths: staged.embeddedPaths),
			      let asset = occurrence.media.assetID
			else {
				// An unchanged runtime source need not have a file reference row.
				if let original = originalOccurrences[id], occurrence.preservesMedia(from: original) {
					continue
				}
				throw EditError("Cannot create an export manifest record for media at \(occurrence.media.path).")
			}
			let previous = previousByPath[path]
			var row: [String: Any] = try [
				"document_id": records[0]["document_id"] ?? presentationID.uuidString,
				"scope": "shared",
				"reference_id": occurrence.media.referenceID,
				"asset_id": asset,
				"occurrence_path": occurrence.newManifestPath(in: presentation),
				"output_path": path,
				"locator_rewritten": staged.addedAssets[path] != nil,
			]
			row["source_path"] = staged.addedAssets[path]?.source.path ?? previous?["source_path"] as? String ?? path
			output.append(row)
		}
		var assets = manifest["media"] as? [[String: Any]] ?? []
		let oldAssetPaths = Set(assets.compactMap { $0["output_path"] as? String })
		for path in staged.addedAssets.keys.sorted() {
			if let asset = staged.addedAssets[path] {
				guard !oldAssetPaths.contains(path) else {
					throw EditError("The export manifest already lists the new file path \(path).")
				}
				assets.append(asset.manifestRecord)
			}
		}
		if !staged.addedAssets.isEmpty {
			manifest["media"] = assets
		}
		manifest["media_references"] = output
		records[0]["output_path"] = outputPath
		records[0]["byte_count"] = bytes.count
		var digest = ArchiveBLAKE3()
		digest.update(bytes)
		records[0]["blake3"] = digest.hexadecimal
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

	private struct Occurrence {
		let media: MediaReference
		let actionPath: String?
		let actionID: String?
		let mediaPath: ArraySlice<ComponentPath.Segment>

		init(_ media: MediaReference, in presentation: Rv_Data_Presentation) throws {
			self.media = media
			let segments = try ComponentPath(media.path).segments
			if segments.count >= 2, segments[0].field == "cues", segments[1].field == "actions",
			   case let .index(cue)? = segments[0].selector, case let .index(action)? = segments[1].selector
			{
				actionPath = "/root/cues/\(presentation.cues[cue].uuid.string)/actions/\(action)"
				actionID = presentation.cues[cue].actions[action].uuid.string
				mediaPath = segments.dropFirst(2)
			} else {
				actionPath = nil
				actionID = nil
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

		func newManifestPath(in presentation: Rv_Data_Presentation) throws -> String {
			let schema = try ProtobufSchema.bundled(version: .v22)
			var message = Rv_Data_Presentation.protoMessageName
			var components = ["", "root"]
			for segment in try ComponentPath(media.path).segments {
				let descriptor = try schema.message(named: message)
				guard let field = descriptor.fieldsByName[segment.field], let nested = field.typeName else {
					throw EditError("Cannot encode the export manifest path at \(media.path).")
				}
				if let oneof = field.oneof {
					components.append(descriptor.oneofNames[oneof])
				}
				components.append(field.protoName)
				if case let .index(index)? = segment.selector {
					if message == Rv_Data_Presentation.protoMessageName, field.protoName == "cues" {
						components.append(presentation.cues[index].uuid.string)
					} else {
						guard field.nativeMapKey == nil else {
							throw EditError("Cannot encode a keyed export manifest path at \(media.path).")
						}
						components.append(String(index))
					}
				}
				message = nested
			}
			return components.joined(separator: "/")
		}
	}

	private struct EditError: Error, CustomStringConvertible {
		let description: String

		init(_ reason: String) {
			description = "Cannot edit the Presentation Bundle. \(reason)"
		}
	}
}
