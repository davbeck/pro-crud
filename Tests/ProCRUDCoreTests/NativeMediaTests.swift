import CryptoKit
import Foundation
import Loro
import ProPresenterProto
import SwiftProtobuf
import Testing
@testable import ProCRUDCore

@Suite("Native media identities and file locators")
struct NativeMediaTests {
	@Test func sourceInfoOverridesStaleFileAndRootLocatorsWithoutDiscardingThem() throws {
		func field(_ number: Int, _ data: Data) -> Data {
			ProtobufJSONPatcher.WireField.lengthDelimited(number: number, payload: data).raw
		}
		func url(_ path: String) throws -> Data {
			var url = Rv_Data_URL(); url.relativePath = path; return try url.serializedData()
		}
		let root = try url("Missing/root.png")
		let oldFile = try field(1, url("Missing/old.png"))
		let selected = try field(1, field(1, url("Media/Assets/SharedRectangle.png")))
		let mediaBytes = try field(1, Rv_Data_UUID.with { $0.string = UUID().uuidString }.serializedData()) + field(2, root) + field(5, field(2, oldFile) + field(3, selected)) + field(10, Rv_Data_UUID.with { $0.string = UUID().uuidString }.serializedData()) + field(11, Data("1".utf8))
		let reference = try MediaReference(media: Rv_Data_Media(serializedBytes: mediaBytes))
		#expect(reference.locators.map(\.field) == ["url", "image/file/local_url", "image/source/file/url"])
		#expect(reference.activeLocators.map(\.field) == ["image/source/file/url"])
		#expect(reference.dependencyKind == .file)
		func nativeURL(_ path: String) -> NativeWorkspaceValue {
			.map(["Storage": .map(["__tag": .string("relative_path"), "relative_path": .string(path)])])
		}
		let source: NativeWorkspaceValue = .map(["SourceType": .map([
			"__tag": .string("file"), "file": .map(["url": nativeURL("Media/Assets/SharedRectangle.png")]),
		])])
		let image: NativeWorkspaceValue = .map([
			"file": .map(["local_url": nativeURL("Missing/old.png")]), "source": source,
		])
		let media: NativeWorkspaceValue = try .map([
			"uuid": .string(reference.referenceID), "asset_id": .string(#require(reference.assetID)),
			"identity_schema_version": .string("1"), "url": nativeURL("Missing/root.png"),
			"TypeProperties": .map(["__tag": .string("image"), "image": image]),
		])
		let action: NativeWorkspaceValue = .map([
			"uuid": .string(UUID().uuidString), "type": .integer(13),
			"ActionTypeData": .map(["__tag": .string("media"), "media": .map(["element": media])]),
		])
		let document = LoroDoc()
		try document.getMap(id: "root").insert(key: "macros", v: loro(.list([.map(["actions": .list([action])])])))
		let stream = try documentStream(document, kind: "Macros", scope: .shared)
		let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]), hashFiles: true)
		#expect(inventory.occurrences.first?.localFilesAvailable == true)
		#expect(inventory.occurrences.first?.diagnostics.isEmpty == true)
	}

	@Test func explicitlySelectedEmptySourceAndLegacyFileDoNotFallBackToRootURL() throws {
		func field(_ number: Int, _ data: Data) -> Data {
			ProtobufJSONPatcher.WireField.lengthDelimited(number: number, payload: data).raw
		}
		var root = Rv_Data_URL(); root.absoluteString = "file:///stale.png"
		for properties in [field(2, Data()), field(3, field(1, Data()))] {
			let reference = try MediaReference(media: Rv_Data_Media(serializedBytes: field(2, root.serializedData()) + field(5, properties)))
			#expect(reference.locators.count == 1)
			#expect(reference.activeLocators.isEmpty)
		}
		let stream = try MediaReference(media: Rv_Data_Media(serializedBytes: field(2, root.serializedData()) + field(6, field(6, field(2, Data())))))
		#expect(stream.dependencyKind == .remoteStream)
		#expect(stream.activeLocators.isEmpty)
	}

	@Test func legacyFileOverridesRootWhenSourceHasNoSelectedType() throws {
		func field(_ number: Int, _ data: Data) -> Data {
			ProtobufJSONPatcher.WireField.lengthDelimited(number: number, payload: data).raw
		}
		var root = Rv_Data_URL(); root.absoluteString = "https://example.invalid/stale.png"
		var file = Rv_Data_URL(); file.relativePath = "Media/current.png"
		for source in [Data(), field(3, Data())] {
			let properties = try field(2, field(1, file.serializedData())) + source
			let reference = try MediaReference(media: Rv_Data_Media(serializedBytes: field(2, root.serializedData()) + field(5, properties)))
			#expect(reference.locators.count == 2)
			#expect(reference.activeLocators.map(\.relative) == ["Media/current.png"])
			#expect(reference.dependencyKind == .file)
		}
	}

	@Test func configurationPropsMacrosStageAndTemplatesTraverseOwnedMediaAndRejectUnknownDependencies() throws {
		let source = try #require(snapshot(root: interchange).streams.first)
		let cues = try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root").required("cues", at: "/root").object(at: "/cues")
		let cue = try #require(cues.values.first)
		let actions = try cue.object(at: "/cue").required("actions", at: "/cue").array(at: "/actions")
		let action = try #require(actions.first { try $0.object(at: "/action")["type"] == .integer(13) })
		let media = try action.object(at: "/action").required("ActionTypeData", at: "/action").tagged(at: "/action/ActionTypeData").value.object(at: "/media").required("element", at: "/media")
		let fill: NativeWorkspaceValue = .map(["enable": .boolean(true), "FillType": .map(["__tag": .string("media"), "media": media])])
		let slide: NativeWorkspaceValue = .map(["elements": .list([.map(["element": .map(["fill": fill])])])])
		let roots: [(String, NativeWorkspaceValue)] = [
			("Workspace", .map(["masks": .list([.map(["name": .string("Owned mask"), "base_slide": slide])]), "bundled_theme_rollout_sequence": .integer(0), "bundled_theme_rollout_sequence__version_3": .integer(3)])),
			("Stage", .map(["layouts": .list([.map(["slide": slide])])])),
			("Macros", .map(["macros": .list([.map(["actions": .list([action])])])])),
			("Macros", .map(["macro_collections": .list([.map(["uuid": .string(UUID().uuidString), "name": .string("Owned collection"), "macros": .list([.map(["actions": .list([action])])])])])])),
			("Props", .map(["cues": .list([cue])])),
			("Props", .map(["prop_collections": .list([.map(["uuid": .string(UUID().uuidString), "name": .string("Owned props"), "cues": .list([cue])])])])),
			("PlaylistTemplates", .map(["templates": .list([.map(["name": .string("Owned template"), "playlist_items": .list([itemValue(action: action)])])])])),
		]
		for (kind, value) in roots {
			let document = LoroDoc()
			let root = document.getMap(id: "root")
			for (key, field) in try value.object(at: "/root") {
				try root.insert(key: key, v: loro(field))
			}
			let stream = try documentStream(document, kind: kind, scope: .shared)
			let references = try stream.mediaReferences()
			#expect(references.count == 1)
			#expect(references.first?.assetID == "322e4d08-cba2-4b08-bd43-842ae317f6df")
			let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]))
			#expect(inventory.uninspected.isEmpty)
			#expect(inventory.occurrences.first?.localFilesAvailable == true)
			#expect(inventory.occurrences.first?.scope == .shared)
			try root.insert(key: "future_media", v: loro(media))
			#expect(throws: NativeProjectionError.self) { try documentStream(document, kind: kind, scope: .shared).mediaReferences() }
		}
	}

	@Test func localWorkspaceAndMessagesAreInspectedIndependentlyOfSharedContent() throws {
		for (kind, scope): (String, NativeWorkspaceStream.Scope) in [("Workspace", .client), ("Messages", .shared), ("Messages", .client)] {
			let document = LoroDoc()
			let root = document.getMap(id: "root")
			try root.insert(key: kind == "Workspace" ? "pro_screens" : "messages", v: LoroValue.list(value: []))
			let stream = try documentStream(document, kind: kind, scope: scope)
			#expect(try stream.mediaReferences().isEmpty)
			let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]))
			#expect(inventory.uninspected.isEmpty)
			try root.insert(key: "future_media", v: "unmapped")
			#expect(throws: NativeProjectionError.self) { try documentStream(document, kind: kind, scope: scope).mediaReferences() }
		}
	}

	@Test func workspaceRolloutProjectionUsesTheDocumentedMaximumAndRetainsUnknownFields() throws {
		let value: NativeWorkspaceValue = .map(["bundled_theme_rollout_sequence": .integer(0), "bundled_theme_rollout_sequence__version_3": .integer(3), "bundled_theme_rollout_sequence__version_1": .integer(1), "future_media": .string("unmapped")])
		#expect(try NativeConfigurationAdapter.workspace(value) == .map(["bundled_theme_rollout_sequence": .integer(3), "future_media": .string("unmapped")]))
		for invalid: NativeWorkspaceValue in [.integer(-1), .integer(Int64(UInt32.max) + 1), .string("3"), .null] {
			#expect(throws: NativeSemanticError.self) { try NativeConfigurationAdapter.workspace(.map(["bundled_theme_rollout_sequence__version_3": invalid])) }
		}
		let future: NativeWorkspaceValue = .map(["bundled_theme_rollout_sequence__version_unknown": .integer(1)])
		#expect(try NativeConfigurationAdapter.workspace(future) == future)
	}

	@Test func liveDeviceAndRemoteSourcesDoNotRequireFileAssetsOrReportMissingFiles() throws {
		let sources: [(String, NativeWorkspaceValue, NativeMediaInventory.Occurrence.State)] = [
			("live_video", .map([:]), .liveDevice),
			("hls_stream", .map(["url": .string("https://example.invalid/live.m3u8")]), .remoteSource),
			("web_content", .map(["url": .map(["Storage": .map(["__tag": .string("absolute_string"), "absolute_string": .string("https://example.invalid/page")])])]), .webContent),
		]
		for (kind, properties, state) in sources {
			let media: NativeWorkspaceValue = .map(["uuid": .string(UUID().uuidString), "identity_schema_version": .string("1"), "TypeProperties": .map(["__tag": .string(kind), kind: properties])])
			let action: NativeWorkspaceValue = .map(["uuid": .string(UUID().uuidString), "type": .integer(13), "ActionTypeData": .map(["__tag": .string("media"), "media": .map(["element": media])])])
			let document = LoroDoc()
			let root = document.getMap(id: "root")
			try root.insert(key: "type", v: 2)
			let tree = try root.insertContainer(key: "playlists", child: LoroTree())
			let node = try tree.create(parent: .root)
			try metadata(tree.getMeta(target: node), kind: "item", value: itemValue(action: action))
			_ = try root.insertContainer(key: "live_video_playlist_nodes", child: LoroTree())
			let stream = try playlistStream(document, scope: .shared)
			let result = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]), hashFiles: true)
			let occurrence = try #require(result.occurrences.first)
			#expect(occurrence.state == state)
			#expect(occurrence.diagnostics.isEmpty)
			#expect(occurrence.files.isEmpty)
			#expect(occurrence.reference.assetID == nil)
			#expect(!occurrence.localFilesAvailable)
			if kind != "live_video" {
				#expect(occurrence.reference.locators.count == 1)
			}
		}
	}

	@Test func playlistTreesInspectNestedItemsAndLiveVideoNodesInResolvedOrder() throws {
		let source = try #require(snapshot(root: interchange).streams.first)
		let nativeRoot = try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		let cues = try nativeRoot.required("cues", at: "/root").object(at: "/root/cues")
		let actions = try cues.keys.sorted().map { key in
			try #require(cues.required(key, at: "/cues").object(at: "/cue").required("actions", at: "/cue").array(at: "/actions").first { action in
				try action.object(at: "/action")["type"] == .integer(13)
			})
		}
		#expect(actions.count == 2)
		let document = LoroDoc()
		let root = document.getMap(id: "root")
		try root.insert(key: "type", v: 2)
		let tree = try root.insertContainer(key: "playlists", child: LoroTree())
		let group = try tree.create(parent: .root)
		try metadata(tree.getMeta(target: group), kind: "group", value: .map([:]))
		let playlist = try tree.create(parent: .node(id: group))
		try metadata(tree.getMeta(target: playlist), kind: "playlist", value: .map([:]))
		let item = try tree.create(parent: .node(id: playlist))
		try metadata(tree.getMeta(target: item), kind: "item", value: itemValue(action: actions[0]))
		let live = try root.insertContainer(key: "live_video_playlist_nodes", child: LoroTree())
		let liveItem = try live.create(parent: .root)
		try metadata(live.getMeta(target: liveItem), kind: "item", value: itemValue(action: actions[1]))
		let stream = try playlistStream(document, scope: .shared)
		let references = try stream.mediaReferences()
		#expect(references.count == 2)
		#expect(references[0].path.hasPrefix("/root/playlists[node_id="))
		#expect(references[1].path.hasPrefix("/root/live_video_playlist_nodes[node_id="))
		#expect(Set(references.compactMap(\.assetID)) == ["322e4d08-cba2-4b08-bd43-842ae317f6df"])
		#expect(Set(references.map(\.referenceID)).count == 2)
		let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]))
		#expect(inventory.occurrences.map(\.localFilesAvailable) == [true, true])
		#expect(inventory.uninspected.isEmpty)
		// A future node field can carry a dependency. It must invalidate this
		// stream's complete enumeration rather than silently returning a subset.
		try tree.getMeta(target: item).insert(key: "future_media", v: "unmapped")
		#expect(throws: NativeProjectionError.self) { try playlistStream(document, scope: .shared).mediaReferences() }
	}

	@Test func clientPlaylistStateIsInspectedSeparatelyWithoutSharedTreeFallback() throws {
		let document = LoroDoc()
		let root = document.getMap(id: "root")
		try root.insert(key: "type", v: 2)
		let id = UUID().uuidString
		try root.insert(key: "node_states", v: LoroValue.map(value: [id: .map(value: ["uuid": .string(value: id), "expanded": .bool(value: true)])]))
		let stream = try playlistStream(document, scope: .client)
		#expect(try stream.mediaReferences().isEmpty)
		let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: [stream]))
		#expect(inventory.occurrences.isEmpty)
		#expect(inventory.uninspected.isEmpty)
		try root.insert(key: "future_media", v: "unmapped")
		#expect(throws: NativeProjectionError.self) { try playlistStream(document, scope: .client).mediaReferences() }
	}

	@Test func nativeBundlePreservesSharedAssetAndDistinctOccurrences() throws {
		let payload = try Data(contentsOf: interchange.appendingPathComponent("NativeBundle.pro"))
		let references = try MediaReference.collect(protobuf: payload, messageType: Rv_Data_Presentation.protoMessageName)
		#expect(references.count == 2)
		#expect(Set(references.map(\.referenceID)) == ["80eb4ec7-9507-5bb1-be56-1b42ab4f077a", "a334238d-6c81-5441-85f6-3c61ffaf9004"])
		#expect(Set(references.compactMap(\.assetID)) == ["322e4d08-cba2-4b08-bd43-842ae317f6df"])
		#expect(references.allSatisfy { $0.identitySchemaVersion == "1" && $0.kind == "image" && $0.containerID == nil && !$0.hasProvider })
		#expect(references.allSatisfy { $0.locators.map(\.field) == ["url", "image/file/local_url"] })
		#expect(references.allSatisfy { $0.locators.allSatisfy { $0.localRoot == 10 && $0.localPath == "Media/Assets/SharedRectangle.png" } })
		let decoded = try Rv_Data_Presentation(serializedBytes: payload)
		#expect(try MediaReference.collect(protobuf: decoded.serializedData(), messageType: Rv_Data_Presentation.protoMessageName) == references)
	}

	@Test func extractedPresentationRecommendsEditingTheOriginalBundle() throws {
		let document = try DocumentLoader.load(from: interchange.appendingPathComponent("NativeBundle.pro"))
		let report = try DocumentCompatibility.analyze(document)
		#expect(!report.canWrite)
		for feature in ["media-asset-identity", "media-identity-schema"] {
			let issue = try #require(report.issues.first { $0.feature == feature })
			#expect(issue.message.contains("edit the original single-presentation .probundle directly"))
		}
	}

	@Test(arguments: [true, false])
	func validatesNativeBundleMediaAtItsExactExportedPath(includesImage: Bool) throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
		defer { try? FileManager.default.removeItem(at: directory) }

		let archive = directory.appendingPathComponent("NativeBundle.probundle")
		let mediaPath = "Media/Assets/SharedRectangle.png"
		let entries = includesImage ? ["NativeBundle.pro", mediaPath] : ["NativeBundle.pro"]
		try ZIPArchive.create(from: interchange, entries: entries, to: archive)
		let document = try DocumentLoader.loadForValidation(from: archive)
		let compatibility = try DocumentCompatibility.analyze(document)

		if includesImage {
			#expect(compatibility.issues.isEmpty)
			#expect(DocumentValidator.validate(document).diagnostics.isEmpty)
			#expect(compatibility.canWrite)
			let session = try DocumentEditSession.open(archive)
			try DocumentEditor.rename(&session.document, at: ComponentPath("/cues[index=0]"), to: "Edited")
			let output = directory.appendingPathComponent("Edited.probundle")
			try session.write(to: output)
			#expect(try DocumentValidator.validate(DocumentLoader.load(from: output)).diagnostics.isEmpty)
			let downgrade = try DocumentCompatibility.analyze(document, target: .v21)
			#expect(!downgrade.canWrite)
			#expect(!downgrade.issues.contains { $0.message.contains(".probundle") })
			#expect(downgrade.issues.contains { $0.feature == "media-asset-identity" && $0.severity == .error })
		} else {
			#expect(!DocumentValidator.validate(document).valid)
			#expect(compatibility.issues.contains { $0.feature == "media-asset-identity" && $0.severity == .error })
		}
	}

	@Test func rootRenameKeepsNativeMediaAndUpdatesTheManifest() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let (archive, fixture, _) = try nativeBundle(in: directory)
		let source = try Data(contentsOf: archive)
		let session = try DocumentEditSession.open(archive)
		let name = "Sermon – Noël"
		try DocumentEditor.rename(&session.document, at: ComponentPath("/"), to: name)
		let output = directory.appendingPathComponent("Candidate.probundle")
		try session.write(to: output)

		// Opening a second edit verifies the manifest points to the renamed payload.
		let edited = try DocumentEditSession.open(output).document
		var expected = fixture
		expected.name = name
		#expect(try edited.payload.serializedData() == expected.serializedData())
		#expect(edited.archiveEntries.filter { $0.hasSuffix(".pro") } == [name + ".pro"])
		let extracted = try #require(edited.resourceDirectory)
		let asset = "Media/Assets/SharedRectangle.png"
		#expect(try Data(contentsOf: extracted.appendingPathComponent(asset)) == Data(contentsOf: interchange.appendingPathComponent(asset)))
		#expect(try Data(contentsOf: archive) == source)
	}

	@Test func invalidBundleNamesLeaveThePresentationUnchanged() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let (archive, fixture, _) = try nativeBundle(in: directory)
		let session = try DocumentEditSession.open(archive)
		for name in [" ", "../Other", "A/B", "A\\B", ".hidden", "Deck.pro", "A:B", "A\nB"] {
			#expect(throws: (any Error).self) {
				try DocumentEditor.rename(&session.document, at: ComponentPath("/"), to: name)
			}
		}
		#expect(try session.document.payload.serializedData() == fixture.serializedData())
		#expect(session.document.renamedPresentationEntry == nil)
	}

	@Test func editedNativeBundleRefreshesItsManifestAndPreservesTheRemainingMedia() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let (archive, fixture, references) = try nativeBundle(in: directory)
		var presentation = fixture
		let presentationPath = "NativeBundle.pro"
		let mediaPath = "Media/Assets/SharedRectangle.png"
		let manifestPath = PresentationBundleEdit.manifestPath
		let asset = try Data(contentsOf: interchange.appendingPathComponent(mediaPath))
		let sourceBytes = try Data(contentsOf: archive)
		let session = try DocumentEditSession.open(archive)
		let output = directory.appendingPathComponent("Edited.probundle")

		let survivingCue = presentation.cues[1].uuid.string
		try DocumentEditor.removeAction(in: &presentation, at: ComponentPath("/cues[uuid=\"\(survivingCue)\"]/actions[index=1]"))
		try DocumentEditor.removeCue(in: &presentation, at: ComponentPath("/cues[uuid=\"\(presentation.cues[0].uuid.string)\"]"))
		session.document.payload = .presentation(presentation)
		try session.write(to: output)

		let edited = try DocumentLoader.load(from: output)
		let extracted = try #require(edited.resourceDirectory)
		let written = try Data(contentsOf: extracted.appendingPathComponent(presentationPath))
		let manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: extracted.appendingPathComponent(manifestPath))) as? [String: Any])
		let documentRecord = try #require((manifest["documents"] as? [[String: Any]])?.first)
		let remaining = try #require(manifest["media_references"] as? [[String: Any]])
		#expect(documentRecord["byte_count"] as? Int == written.count)
		#expect(documentRecord["blake3"] as? String == "8522f053f70ab25da67b90bf6b93b49ad7ec524196cfcb30ecfad8c21fb16aeb")
		#expect(manifest["future_field"] as? String == "retained")
		#expect(remaining.count == 1)
		#expect(remaining.first?["reference_id"] as? String == references[1].referenceID)
		#expect(remaining.first?["asset_id"] as? String == references[1].assetID)
		#expect(remaining.first?["occurrence_path"] as? String == "/root/cues/\(survivingCue)/actions/1/ActionTypeData/media/element")
		#expect(try Data(contentsOf: extracted.appendingPathComponent(mediaPath)) == asset)
		#expect(try Data(contentsOf: archive) == sourceBytes)
	}

	@Test func nativeBundleCopiesOccurrencesAndPackagesReplacementFiles() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: directory) }
		let (archive, presentation, original) = try nativeBundle(in: directory)
		let session = try DocumentEditSession.open(archive)
		let duplicate = directory.appendingPathComponent("Copied.probundle")
		let cue = presentation.cues[0].uuid.string
		let path = try ComponentPath("/cues[uuid=\"\(cue)\"]")
		_ = try DocumentEditor.duplicate(&session.document, at: path)
		try session.write(to: duplicate)
		let copied = try DocumentLoader.load(from: duplicate)
		let copiedReferences = try MediaReference.collect(protobuf: copied.payload.serializedData(), messageType: Rv_Data_Presentation.protoMessageName)
		let copiedIDs = Set(copiedReferences.map(\.referenceID))
		#expect(copiedIDs.count == 3)
		#expect(Set(original.map(\.referenceID)).isSubset(of: copiedIDs))
		#expect(Set(copiedReferences.map(\.assetID)) == Set(original.map(\.assetID)))
		#expect(copied.archiveEntries == session.document.archiveEntries)

		let replacement = try DocumentEditSession.open(duplicate)
		let source = directory.appendingPathComponent("SharedRectangle.png")
		try FileManager.default.copyItem(at: fixtures.deletingLastPathComponent().appendingPathComponent("ProPresenter/Media/LogoTransparent.png"), to: source)
		let media = try ComponentPath("\(path)/actions[index=1]/media/element")
		let output = directory.appendingPathComponent("Replaced.probundle")
		try DocumentEditor.setMedia(&replacement.document, at: media, sourceURL: source, preserveUUID: true)
		#expect(throws: DocumentEditError.self) { try replacement.write(to: output) }
		#expect(!FileManager.default.fileExists(atPath: output.path))
		try DocumentEditor.setMedia(&replacement.document, at: media, sourceURL: source)
		_ = try DocumentEditor.duplicate(&replacement.document, at: path)
		try replacement.write(to: output)

		let result = try DocumentLoader.load(from: output)
		let root = try #require(result.resourceDirectory)
		let manifestData = try Data(contentsOf: root.appendingPathComponent(PresentationBundleEdit.manifestPath))
		let manifest = try #require(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
		let references = try #require(manifest["media_references"] as? [[String: Any]])
		let replacementPath = "Media/Assets/SharedRectangle-1.png"
		let newReferences = references.filter { $0["output_path"] as? String == replacementPath }
		let newReference = try #require(newReferences.first {
			$0["occurrence_path"] as? String == "/root/cues/\(cue)/actions/1/ActionTypeData/media/element"
		})
		let assets = try #require(manifest["media"] as? [[String: Any]])
		let newAsset = try #require(assets.first { $0["output_path"] as? String == replacementPath })
		#expect(references.count == 4 && assets.count == 2)
		#expect(newReferences.count == 2)
		#expect(Set(newReferences.compactMap { $0["reference_id"] as? String }).count == 2)
		#expect(Set(newReferences.compactMap { $0["asset_id"] as? String }).count == 1)
		#expect(newReference["reference_id"] as? String != original[0].referenceID)
		#expect(newReference["asset_id"] as? String != original[0].assetID)
		#expect(newAsset["byte_count"] as? Int == 32916)
		#expect(newAsset["blake3"] as? String == "b4b59cc2405f18703d755343b4903d8c7efc07b14c14cbbf09a73ed16deeaa03")
		#expect(try Data(contentsOf: root.appendingPathComponent(replacementPath)) == Data(contentsOf: source))
		#expect(DocumentValidator.validate(result).diagnostics.isEmpty)
	}

	private func nativeBundle(in directory: URL) throws -> (URL, Rv_Data_Presentation, [MediaReference]) {
		let source = directory.appendingPathComponent("source")
		let presentationPath = "NativeBundle.pro"
		let mediaPath = "Media/Assets/SharedRectangle.png"
		let manifestPath = PresentationBundleEdit.manifestPath
		for path in [mediaPath, manifestPath] {
			try FileManager.default.createDirectory(at: source.appendingPathComponent(path).deletingLastPathComponent(), withIntermediateDirectories: true)
		}
		let fixture = try Data(contentsOf: interchange.appendingPathComponent(presentationPath))
		var presentation = try Rv_Data_Presentation(serializedBytes: fixture)
		// Insert a removable action to exercise rebasing an existing reference.
		presentation.cues[1].actions.insert(.with { $0.uuid.string = "22EDFA68-015E-4FB0-B2BA-D9CC607984DA" }, at: 1)
		let original = try presentation.serializedData()
		try original.write(to: source.appendingPathComponent(presentationPath))
		try FileManager.default.copyItem(at: interchange.appendingPathComponent(mediaPath), to: source.appendingPathComponent(mediaPath))
		let references = try MediaReference.collect(protobuf: original, messageType: Rv_Data_Presentation.protoMessageName)
		try writeBundleManifest(presentation: presentation, byteCount: original.count, references: references, to: source.appendingPathComponent(manifestPath))
		let archive = directory.appendingPathComponent("Source.probundle")
		try ZIPArchive.create(from: source, entries: [presentationPath, mediaPath, manifestPath], to: archive)
		return (archive, presentation, references)
	}

	private func writeBundleManifest(presentation: Rv_Data_Presentation, byteCount: Int, references: [MediaReference], to url: URL) throws {
		let document: [String: Any] = [
			"output_path": "NativeBundle.pro",
			"document_id": presentation.uuid.string,
			"byte_count": byteCount,
			"blake3": "03f800d52455a7a03ba062f7d74519a9d176d5aaef78db40e6b92c7e022418ff",
		]
		let rows = try references.enumerated().map { index, reference -> [String: Any] in
			let action = index + 1
			return try [
				"document_id": presentation.uuid.string,
				"reference_id": reference.referenceID,
				"asset_id": #require(reference.assetID),
				"occurrence_path": "/root/cues/\(presentation.cues[index].uuid.string)/actions/\(action)/ActionTypeData/media/element",
				"output_path": "Media/Assets/SharedRectangle.png",
			]
		}
		let asset: [String: Any] = [
			"output_path": "Media/Assets/SharedRectangle.png",
			"byte_count": 8051,
			"blake3": "9bcbc2c03e7e46d077e6854fa9c79fd6f30f4c69a38109db067a571fd42301de",
		]
		let manifest: [String: Any] = [
			"version": 1, "target_contract": "presentation_bundle", "documents": [document], "media": [asset], "media_references": rows, "future_field": "retained",
		]
		try JSONSerialization.data(withJSONObject: manifest).write(to: url)
	}

	@Test func standaloneNativeExportActuallyOmitsMediaActions() throws {
		let presentation = try Rv_Data_Presentation(serializedBytes: Data(contentsOf: interchange.appendingPathComponent("NativeStandalone.pro")))
		#expect(presentation.cues.count == 2)
		#expect(presentation.cues.allSatisfy { $0.actions.count == 2 && $0.actions[0].type == .presentationSlide && $0.actions[1].actionTypeData == nil })
		#expect(try MediaReference.collect(protobuf: presentation.serializedData(), messageType: Rv_Data_Presentation.protoMessageName).isEmpty)
	}

	@Test func storedNativeSnapshotMatchesIndependentBundleIdentityAndLocalFiles() throws {
		let snapshot = try snapshot(root: interchange)
		let projection = try #require(snapshot.streams.first).protobufProjection()
		try projection.requireComplete()
		let references = try MediaReference.collect(protobuf: projection.protobuf, messageType: projection.messageType)
		#expect(references.count == 2)
		#expect(references.allSatisfy { $0.locators.map(\.field) == ["image/file/local_url"] })
		let inventory = try NativeMediaInventory(snapshot: snapshot, hashFiles: true)
		#expect(inventory.occurrences.count == 2)
		#expect(inventory.occurrences.map(\.localFilesAvailable) == [true, true])
		#expect(inventory.uninspected.isEmpty)
		let expectedHash = try Data(SHA256.hash(data: Data(contentsOf: interchange.appendingPathComponent("Media/Assets/SharedRectangle.png"))))
		#expect(Set(inventory.occurrences.flatMap(\.files).compactMap(\.sha256)) == [hex(expectedHash)])
		#expect(inventory.assetStoreMembership == "unverified")
	}

	@Test func movedRootUsesExactRelativePathAndNeverBasenameOrStaleCache() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		try FileManager.default.createDirectory(at: root.appendingPathComponent("Media/Other"), withIntermediateDirectories: true)
		try Data("wrong file".utf8).write(to: root.appendingPathComponent("Media/Other/SharedRectangle.png"))
		// A stale projection with an old ID/path cannot supply a missing file.
		try Data("stale derived cache".utf8).write(to: root.appendingPathComponent("projection-v6.json"))
		let missing = try NativeMediaInventory(snapshot: snapshot(root: root))
		#expect(missing.occurrences.allSatisfy { !$0.localFilesAvailable && $0.files.isEmpty })
		try FileManager.default.createDirectory(at: root.appendingPathComponent("Media/Assets"), withIntermediateDirectories: true)
		try FileManager.default.copyItem(at: interchange.appendingPathComponent("Media/Assets/SharedRectangle.png"), to: root.appendingPathComponent("Media/Assets/SharedRectangle.png"))
		#expect(try NativeMediaInventory(snapshot: snapshot(root: root)).occurrences.map(\.localFilesAvailable) == [true, true])
	}

	@Test func unknownAndUnavailableStreamsCannotLookLikeCompleteValidation() throws {
		let source = try #require(snapshot(root: interchange).streams.first)
		var missing = source.identity
		missing.documentID = UUID()
		missing.availability = .unavailable
		var client = source.identity
		client.scope = .client
		let streams = [source, NativeWorkspaceStream(identity: missing, snapshot: nil, versionVector: nil, lastSharedVersionVector: nil),
		               NativeWorkspaceStream(identity: client, snapshot: source.snapshot, versionVector: source.versionVector, lastSharedVersionVector: nil)]
		let inventory = try NativeMediaInventory(snapshot: .init(root: interchange, workspaceID: UUID(), metadata: [:], streams: streams))
		#expect(inventory.occurrences.count == 2)
		#expect(inventory.uninspected.count == 2)
		#expect(inventory.uninspected.contains { $0.reason.contains("unavailable locally") })
	}

	@Test func sourceHLSRemainsRemoteAndUnknownSchemaIsNotQualified() throws {
		var encoder = try NativeProtobufEncoder(schema: .bundled(version: .v22))
		let media = try encoder.encode(.map([
			"uuid": .string(UUID().uuidString), "asset_id": .string(UUID().uuidString), "identity_schema_version": .string("2"),
			"TypeProperties": .map(["__tag": .string("video"), "video": .map([
				"source": .map(["SourceType": .map(["__tag": .string("hls"), "hls": .map(["url": .string("https://example.invalid/live.m3u8")])])]),
			])]),
		]), message: "rv.data.Media", path: "/media")
		let reference = try MediaReference(media: Rv_Data_Media(serializedBytes: media))
		#expect(reference.identitySchemaVersion == "2")
		#expect(reference.kind == "video")
		#expect(reference.dependencyKind == .remoteStream)
		let locator = try #require(reference.locators.first)
		#expect(locator.remote == "https://example.invalid/live.m3u8")
		#expect(throws: NativeSemanticError.self) { try NativeMediaInventory.resolve(locator, workspaceRoot: interchange) }
	}

	@Test func splitSingularMediaMessagesMerge() throws {
		let reference = try Data(contentsOf: interchange.appendingPathComponent("NativeBundle.pro"))
		let original = try Rv_Data_Presentation(serializedBytes: reference).cues[0].actions[1].media.element
		let fields = try ProtobufJSONPatcher.WireField.parse(original.serializedData())
		let first = fields.filter { $0.number < 9 }.reduce(into: Data()) { $0.append($1.raw) }
		let second = fields.filter { $0.number >= 9 }.reduce(into: Data()) { $0.append($1.raw) }
		let wire = ProtobufJSONPatcher.WireField.lengthDelimited(number: 5, payload: first).raw + ProtobufJSONPatcher.WireField.lengthDelimited(number: 5, payload: second).raw
		let found = try MediaReference.collect(protobuf: wire, messageType: "rv.data.Action.MediaType")
		#expect(found.count == 1)
		#expect(found.first?.referenceID == original.uuid.string)
		#expect(found.first?.assetID == "322e4d08-cba2-4b08-bd43-842ae317f6df")
	}

	@Test func switchingSourceOneofClearsThePreviousFileLocator() throws {
		func field(_ number: Int, _ data: Data) -> Data {
			ProtobufJSONPatcher.WireField.lengthDelimited(number: number, payload: data).raw
		}
		var url = Rv_Data_URL()
		url.absoluteString = "file:///old.png"
		let source = try field(1, field(1, url.serializedData())) + field(2, field(1, Data("https://example.invalid/live.m3u8".utf8))) + field(1, Data())
		let media = try Rv_Data_Media(serializedBytes: field(5, field(3, source)))
		#expect(try MediaReference(media: media).locators.isEmpty)
	}

	private func snapshot(root: URL) throws -> NativeWorkspaceSnapshot {
		let snapshot = try Data(contentsOf: native.appendingPathComponent("Presentation.loro"))
		let vector = try Data(contentsOf: native.appendingPathComponent("Presentation.vector"))
		return try .init(root: root, workspaceID: UUID(), metadata: [:], streams: [
			.init(identity: .init(documentID: #require(UUID(uuidString: "12080506-ffda-5a60-9e6d-4c99a9a8f82f")), scope: .shared, kind: "Presentation", corePath: "Default/NativeMediaIdentity", availability: .available, byteCount: Int64(snapshot.count), sha256: hex(Data(SHA256.hash(data: snapshot))), updatedAtMilliseconds: 0), snapshot: snapshot, versionVector: vector, lastSharedVersionVector: nil),
		])
	}

	private func playlistStream(_ document: LoroDoc, scope: NativeWorkspaceStream.Scope) throws -> NativeWorkspaceStream {
		try documentStream(document, kind: "PlaylistMedia", scope: scope)
	}

	private func documentStream(_ document: LoroDoc, kind: String, scope: NativeWorkspaceStream.Scope) throws -> NativeWorkspaceStream {
		document.commit()
		let data = try document.exportSnapshot()
		return .init(identity: .init(documentID: UUID(), scope: scope, kind: kind, corePath: nil, availability: .available, byteCount: Int64(data.count), sha256: hex(Data(SHA256.hash(data: data))), updatedAtMilliseconds: 0), snapshot: data, versionVector: document.oplogVv().encode(), lastSharedVersionVector: nil)
	}

	private func metadata(_ map: LoroMap, kind: String, value: NativeWorkspaceValue) throws {
		try map.insert(key: "uuid", v: UUID().uuidString)
		try map.insert(key: "name", v: "Owned test node")
		try map.insert(key: "Kind", v: loro(.map(["__tag": .string(kind), kind: value])))
	}

	private func itemValue(action: NativeWorkspaceValue) -> NativeWorkspaceValue {
		.map(["is_hidden": .boolean(false), "ItemType": .map(["__tag": .string("cue"), "cue": .map(["uuid": .string(UUID().uuidString), "name": .string("Owned media cue"), "actions": .list([action])])])])
	}

	private func loro(_ value: NativeWorkspaceValue) -> LoroValue {
		switch value {
		case .null: .null
		case let .boolean(value): .bool(value: value)
		case let .number(value): .double(value: value)
		case let .integer(value): .i64(value: value)
		case let .binary(value): .binary(value: value)
		case let .string(value): .string(value: value)
		case let .list(value): .list(value: value.map(loro))
		case let .map(value): .map(value: value.mapValues(loro))
		}
	}

	private func hex(_ data: Data) -> String {
		data.map { String(format: "%02x", $0) }.joined()
	}

	private var fixtures: URL {
		URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/ProPresenter22")
	}

	private var interchange: URL {
		fixtures.appendingPathComponent("Interchange/MediaIdentity")
	}

	private var native: URL {
		fixtures.appendingPathComponent("Native/MediaIdentity")
	}
}
