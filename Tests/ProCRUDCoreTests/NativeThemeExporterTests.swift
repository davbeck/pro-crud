import Foundation
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native Theme archives")
struct NativeThemeExporterTests {
	@Test func exportedFillResolvesAndMaterializesFromTheNamedThemeDirectory() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let workspace = root.appendingPathComponent("Workspace")
		let source = workspace.appendingPathComponent("Media/Assets/Blank.png")
		try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
		let bytes = Data("test image content".utf8)
		try bytes.write(to: source)
		let snapshot = NativeWorkspaceSnapshot(root: workspace, workspaceID: UUID(), metadata: [:], streams: [])
		let projection = try theme()
		let original = try #require(MediaReference.collect(protobuf: projection.protobuf, messageType: projection.messageType).first)
		#expect(try !DocumentCompatibility.analyze(.init(payload: projection.payload(), origin: .raw(root))).canWrite)
		let output = root.appendingPathComponent("Renamed.proTheme")
		let result = try NativeThemeExporter.bundle(projection, from: snapshot, to: output)
		#expect(result.compatibility.canWrite)
		let saved = try Data(contentsOf: output)
		#expect(throws: DocumentArchiveError.self) { try NativeThemeExporter.bundle(projection, from: snapshot, to: output) }
		#expect(throws: DocumentCompatibilityError.self) { try NativeThemeExporter.bundle(projection, from: snapshot, to: output, replace: true, targetVersion: .v21) }
		try FileManager.default.removeItem(at: source)
		#expect(throws: DocumentCompatibilityError.self) { try NativeThemeExporter.bundle(projection, from: snapshot, to: output, replace: true) }
		#expect(try Data(contentsOf: output) == saved)

		let loaded = try DocumentLoader.load(from: output)
		#expect(loaded.themeEntries.map(\.relativePath) == ["Series/Theme"])
		let path = try #require(original.assetID).lowercased()
		#expect(loaded.embeddedAssetPaths == ["Series/Media/\(path)/Blank.png"])
		let preview = try #require(PresentationLoader.loadPresentations(from: output).first).document
		let fill = preview.presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		#expect(try Data(contentsOf: NativeMediaRendering.resolvedFile(fill, contextRoot: preview.mediaDirectory, resourceRoot: preview.themeResourceDirectory)) == bytes)

		let candidate = try #require(ThemeTemplateSource.candidates(from: output).first)
		#expect(candidate.mediaWarnings.isEmpty)
		var presentation = try DocumentFactory.applying(template: candidate.slide, to: DocumentFactory.presentation(name: "Test"))
		let destination = root.appendingPathComponent("Destination")
		#expect(throws: DocumentCompatibilityError.self) {
			try TemplateMediaMaterializer.materialize(in: &presentation, absoluteURLs: candidate.preferredAbsoluteMediaURLs, destinationDirectory: destination, targetVersion: .v21)
		}
		#expect(!FileManager.default.fileExists(atPath: destination.path))
		try TemplateMediaMaterializer.materialize(in: &presentation, absoluteURLs: candidate.preferredAbsoluteMediaURLs, destinationDirectory: destination)
		let copied = presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		let reference = try MediaReference(media: copied)
		#expect(reference.assetID == original.assetID)
		#expect(reference.referenceID == original.referenceID)
		#expect(reference.activeLocators.first?.field == "image/source/file/url")
		#expect(try NativePortableMedia.qualifies(copied.serializedData()))
		#expect(try Data(contentsOf: NativeMediaRendering.resolvedFile(copied, contextRoot: destination)) == bytes)
		let raw = destination.appendingPathComponent("Slide.pro")
		try DocumentWriter.writeRaw(.init(payload: .presentation(presentation), origin: .raw(raw)), to: raw)
		let bundle = try DocumentArchive.bundle(raw)
		let bundled = try PresentationLoader.load(from: bundle)
		let packaged = bundled.presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		#expect(try MediaReference(media: packaged) == reference)
		#expect(try Data(contentsOf: NativeMediaRendering.resolvedFile(packaged, contextRoot: bundled.mediaDirectory)) == bytes)
	}

	@Test func nativeShowMediaUsesTheArchiveRootForPreviewAndApplication() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let archive = root.appendingPathComponent("Native.proTheme")
		let bytes = Data("shared asset".utf8)
		let files = try [
			"Series/Theme": theme(matchingLocators: true).protobuf,
			"Media/Assets/Blank.png": bytes,
			"Series/Media/Assets/Blank.png": Data("wrong asset".utf8),
		]
		for (path, data) in files {
			let file = root.appendingPathComponent(path)
			try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
			try data.write(to: file)
		}
		try ZIPArchive.create(from: root, entries: files.keys.sorted(), to: archive)
		let preview = try #require(PresentationLoader.loadPresentations(from: archive).first).document
		let fill = preview.presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		let source = try NativeMediaRendering.resolvedFile(fill, contextRoot: preview.mediaDirectory, resourceRoot: preview.themeResourceDirectory)
		#expect(try Data(contentsOf: source) == bytes)

		let candidate = try #require(ThemeTemplateSource.candidates(from: archive).first)
		#expect(candidate.mediaWarnings.isEmpty)
		var presentation = try DocumentFactory.applying(template: candidate.slide, to: DocumentFactory.presentation(name: "Test"))
		let destination = root.appendingPathComponent("Destination")
		try withExtendedLifetime(candidate) {
			try TemplateMediaMaterializer.materialize(in: &presentation, absoluteURLs: candidate.preferredAbsoluteMediaURLs, destinationDirectory: destination)
		}
		let copied = presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		#expect(try Data(contentsOf: NativeMediaRendering.resolvedFile(copied, contextRoot: destination)) == bytes)
	}

	@Test func repeatedTemplateApplicationsShareOneAssetAcrossExtractions() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let archive = try exportTheme(in: root)
		let first = try #require(ThemeTemplateSource.candidates(from: archive).first)
		let second = try #require(ThemeTemplateSource.candidates(from: archive).first)
		var presentation = try DocumentFactory.applying(template: first.slide, to: DocumentFactory.presentation(name: "Batch"))
		try DocumentEditor.addBlankSlide(to: &presentation, groupPath: ComponentPath("/cue_groups[index=0]"), template: second.slide)
		let destination = root.appendingPathComponent("Batch")
		let urls = first.preferredAbsoluteMediaURLs.union(second.preferredAbsoluteMediaURLs)
		try withExtendedLifetime((first, second)) {
			try TemplateMediaMaterializer.materialize(in: &presentation, absoluteURLs: urls, destinationDirectory: destination)
		}
		let references = try MediaReference.collect(protobuf: presentation.serializedData(), messageType: Rv_Data_Presentation.protoMessageName)
		#expect(Set(references.map(\.referenceID)).count == 2)
		#expect(Set(references.compactMap(\.assetID)).count == 1)
		#expect(try DocumentLoader.recursiveFiles(in: destination).count == 1)

		// A later edit must preserve both existing occurrences, even when the
		// new slide is encountered first.
		try withExtendedLifetime(first) {
			try DocumentEditor.addBlankSlide(to: &presentation, groupPath: ComponentPath("/cue_groups[index=0]"), template: first.slide)
			presentation.cues.swapAt(0, 2)
			try TemplateMediaMaterializer.materialize(in: &presentation, absoluteURLs: first.preferredAbsoluteMediaURLs, destinationDirectory: destination)
		}
		let edited = try MediaReference.collect(protobuf: presentation.serializedData(), messageType: Rv_Data_Presentation.protoMessageName)
		#expect(Set(edited.map(\.referenceID)).count == 3)
		#expect(edited[2].referenceID == references[0].referenceID)
	}

	@Test func rebundlingRequiresTheNamedThemesOwnMedia() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: root) }
		let archive = try exportTheme(in: root)
		let saved = try Data(contentsOf: archive)
		let expanded = try DocumentArchive.expand(archive)
		try FileManager.default.moveItem(at: expanded.appendingPathComponent("Series/Media"), to: expanded.appendingPathComponent("Media"))
		#expect(throws: DocumentArchiveError.self) { try DocumentArchive.bundle(expanded, to: archive, replace: true) }
		#expect(try Data(contentsOf: archive) == saved)

		let candidate = try #require(ThemeTemplateSource.candidates(from: expanded).first)
		#expect(!candidate.mediaWarnings.isEmpty)
		let blank = DocumentFactory.presentation(name: "Blank")
		let presentation = try DocumentFactory.applying(template: candidate.slide, to: blank)
		let fill = presentation.cues[0].actions[0].slide.presentation.baseSlide.elements[0].element.fill.media
		#expect(fill.hasURL)
		#expect(fill.url.storage == nil && fill.url.relativeFilePath == nil)
		#expect(throws: RenderError.self) { try NativeMediaRendering.resolvedFile(fill, contextRoot: expanded) }
		var malformed = fill
		malformed.clearURL()
		#expect(throws: NativeSemanticError.self) { try NativeMediaRendering.resolvedFile(malformed, contextRoot: expanded) }

		let raw = root.appendingPathComponent("Slides.pro")
		try DocumentWriter.writeRaw(.init(payload: .presentation(blank), origin: .raw(raw)), to: raw)
		let bundle = try DocumentArchive.bundle(raw)
		let original = try Data(contentsOf: bundle)
		let session = try DocumentEditSession.open(bundle)
		session.document.payload = .presentation(presentation)
		#expect(throws: DocumentCompatibilityError.self) {
			try session.write(to: bundle, replace: true, materializingTemplateMediaURLs: candidate.preferredAbsoluteMediaURLs)
		}
		#expect(try Data(contentsOf: bundle) == original)
	}

	private func exportTheme(in root: URL) throws -> URL {
		let source = root.appendingPathComponent("Media/Assets/Blank.png")
		try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
		try Data("test image content".utf8).write(to: source)
		let snapshot = NativeWorkspaceSnapshot(root: root, workspaceID: UUID(), metadata: [:], streams: [])
		return try NativeThemeExporter.bundle(theme(), from: snapshot, to: root.appendingPathComponent("Test.proTheme")).archiveURL
	}

	@Test func rejectsUnsafeThemeDirectoryBeforeStaging() throws {
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let snapshot = NativeWorkspaceSnapshot(root: root, workspaceID: UUID(), metadata: [:], streams: [])
		let projection = try theme(path: "../Theme")
		#expect(throws: DocumentArchiveError.self) {
			try NativeThemeExporter.bundle(projection, from: snapshot, to: root.appendingPathComponent("Unsafe.proTheme"))
		}
		#expect(!FileManager.default.fileExists(atPath: root.path))
	}

	private func theme(path: String = "Series/Theme", matchingLocators: Bool = false) throws -> NativeProtobufProjection {
		let identity = NativeWorkspaceStream.Identity(documentID: UUID(), scope: .shared, kind: "Theme", corePath: path, availability: .available, byteCount: 0, sha256: nil, updatedAtMilliseconds: 0)
		let url: NativeWorkspaceValue = .map(["RelativeFilePath": .map(["__tag": .string("local"), "local": .map(["root": .integer(10), "path": .string("Media/Assets/Blank.png")])])])
		let image: NativeWorkspaceValue = .map([
			"file": .map(["local_url": matchingLocators ? url : .map([:])]),
			"source": .map(["SourceType": .map(["__tag": .string("file"), "file": .map(["url": url])])]),
		])
		let media: NativeWorkspaceValue = .map([
			"uuid": .string(UUID().uuidString), "asset_id": .string(UUID().uuidString), "identity_schema_version": .string("1"),
			"TypeProperties": .map(["__tag": .string("image"), "image": image]),
		])
		let element: NativeWorkspaceValue = .map([
			"uuid": .string(UUID().uuidString),
			"fill": .map(["FillType": .map(["__tag": .string("media"), "media": media])]),
		])
		let base: NativeWorkspaceValue = .map([
			"uuid": .string(UUID().uuidString), "size": .map(["width": .number(1920), "height": .number(1080)]),
			"elements": .list([.map(["element": element])]),
		])
		let slide: NativeWorkspaceValue = .map(["name": .string("Overlay"), "base_slide": base])
		return try NativeProtobufProjection.read(identity: identity, source: .map(["root": .map(["slides": .list([slide])])]))
	}
}
