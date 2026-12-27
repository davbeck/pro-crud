import CryptoKit
import CSQLite
import CustomDump
import Foundation
import Testing
@testable import ProCRUDCLI
@testable import ProCRUDCore

@Suite("Native document commands")
struct NativeRenderCommandTests {
	@Test func nativeDumpIdentifiesTextForDirectEditingAndReadsBackTheCommit() throws {
		try withWorkspace(prefix: "Text/native-after", id: "bfa7b647-93ab-5ee6-b397-ec61b08bcfee") { root, id in
			let database = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let before = try Data(contentsOf: database)
			let report = try WorkspaceInspector.inspect(root)
			#expect(report.schemaVersion == 9)
			#expect(report.supportedOperations.contains("native-document-read"))
			#expect(report.supportedOperations.contains("native-document-write-offline"))
			#expect(report.nativeStoreError == nil)
			let arguments = [root.path, "--native-stream", id, "--format", "json"]
			let command = try Dump.parse(arguments)
			let result = try JSONDecoder().decode(DocumentDumpReport.self, from: Data(command.output().utf8))
			#expect(result.source.type == "native-loro-sqlite")
			let streamID = try #require(result.source.streamID)
			#expect(streamID == UUID(uuidString: id))
			let actions = try #require(result.presentation).cues.flatMap(\.actions)
			let action = try #require(actions.first { $0.slide?.elements.first?.text?.plainText.hasPrefix("Native text acceptance") == true })
			let element = try #require(action.slide?.elements.first)
			#expect(try Data(contentsOf: database) == before)

			let manifest = """
			{"version":1,"operations":[{"op":"set-text","stream":"\(id)","action":"\(action.uuid)","element":"\(element.uuid)","text":"Welcome"}]}
			"""
			let operations = try NativeEditManifest.decode(Data(manifest.utf8), relativeTo: root)
			let patches = try NativeLocalWorkspaceWriter.prepare(operations, in: NativeWorkspaceSnapshot.read(from: root))
			let receipts = try NativeLocalWorkspaceWriter.commitPrepared(patches, database: database)
			#expect(receipts.map(\.documentID) == [streamID])
			let selected = try Dump.parse(arguments + ["--path", element.path])
			let updated = try JSONDecoder().decode(ComponentDumpReport.self, from: Data(selected.output().utf8))
			#expect(updated.text == ["Welcome"])
			#expect(try NativeLocalWorkspaceWriter.prepare(operations, in: NativeWorkspaceSnapshot.read(from: root)).isEmpty)
		}
	}

	@Test func nativeDumpReportsSharedThemeAndPlaylistTargets() throws {
		try withWorkspace(prefix: "TemplateEditing/native-before", id: "3bd14ee4-bdd4-541a-ae01-f9e4ed9e35be", kind: "Theme") { root, id in
			let output = try Dump.parse([root.path, "--native-stream", id, "--format", "json"]).output()
			let result = try JSONDecoder().decode(DocumentDumpReport.self, from: Data(output.utf8))
			let slide = try #require(result.theme?.documents.first?.templates.first?.slide)
			#expect(UUID(uuidString: slide.uuid) != nil)
			#expect(slide.elements.first?.text != nil)
		}
		try withWorkspace(prefix: "Playlist/shared", id: "f1d34fe9-54bc-5cce-aa9b-975968deaeae", kind: "PlaylistLibrary") { root, id in
			let output = try Dump.parse([root.path, "--native-stream", id, "--format", "json"]).output()
			let result = try JSONDecoder().decode(DocumentDumpReport.self, from: Data(output.utf8))
			let playlist = try #require(result.playlist?.root)
			#expect(UUID(uuidString: playlist.uuid) != result.source.streamID)
			#expect(!playlist.children.isEmpty)
		}
	}

	@Test func nativeMediaInterchangeRestrictionsDoNotRequireAnExportForWorkspaceEdits() throws {
		try withWorkspace(media: true) { root, id in
			let arguments = [root.path, "--native-stream", id]
			let text = try Dump.parse(arguments).output()
			#expect(text.contains("Shared stream: \(id.uppercased())"))
			#expect(text.contains("file interchange diagnostics"))
			let json = try Dump.parse(arguments + ["--format", "json"]).output()
			let report = try JSONDecoder().decode(DocumentDumpReport.self, from: Data(json.utf8))
			let issue = try #require(report.compatibility.issues.first { $0.feature == "media-asset-identity" })
			#expect(issue.severity == .error)
			#expect(issue.message.contains("Direct workspace edits"))
			let operation = try NativePresentationOperation(documentID: #require(report.source.streamID), edit: .notes("Stand by"))
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			#expect(try NativeLocalWorkspaceWriter.prepare([operation], in: snapshot).count == 1)
		}
	}

	@Test func nativeRenderingAgreesWithIndependentNativeExportAndPreservesSource() throws {
		try withWorkspace(media: false) { root, id in
			let database = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let before = try Data(contentsOf: database)
			let output = root.deletingLastPathComponent().appendingPathComponent("native.json")
			try Render.parse([root.path, "--native-stream", id, "--format", "json", "--output", output.path]).run()
			let actual = try JSONDecoder().decode(EffectiveRendering.self, from: Data(contentsOf: output))
			let exported = try PresentationLoader.load(from: fixtures.appendingPathComponent("Interchange/NativePresentation.pro"))
			var expected = try PresentationRenderer.effectiveRendering(documents: [exported])
			let actualPresentation = try #require(actual.presentations.first)
			let expectedPresentation = try #require(expected.presentations.first)
			let actualID = try #require(UUID(uuidString: actualPresentation.uuid))
			#expect(actualID == UUID(uuidString: expectedPresentation.uuid))
			// Native root UUID strings are lowercase; the independent export uses
			// uppercase. Compare identity before ignoring that spelling difference.
			expected.presentations[0].uuid = actualPresentation.uuid
			#expect(diff(actual, expected) == nil)
			#expect(try Data(contentsOf: database) == before)
		}
	}

	@Test func missingNativeMediaDoesNotReplaceExistingOutput() throws {
		try withWorkspace(media: true) { root, id in
			let output = root.deletingLastPathComponent().appendingPathComponent("existing.json")
			let sentinel = Data("existing output".utf8)
			try sentinel.write(to: output)
			#expect(throws: RenderError.self) {
				try Render.parse([root.path, "--native-stream", id, "--format", "json", "--output", output.path, "--replace"]).run()
			}
			#expect(try Data(contentsOf: output) == sentinel)
		}
	}

	@Test func nativeFileMediaRendersAllFormatsWhenTheExactSelectedRootContainsTheAsset() throws {
		try withWorkspace(media: true) { root, id in
			let database = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let before = try Data(contentsOf: database)
			let assets = root.appendingPathComponent("Media/Assets")
			try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
			try FileManager.default.copyItem(at: fixtures.appendingPathComponent("Interchange/MediaIdentity/Media/Assets/SharedRectangle.png"), to: assets.appendingPathComponent("SharedRectangle.png"))
			let output = root.deletingLastPathComponent().appendingPathComponent("rendered")
			try Render.parse([root.path, "--native-stream", id, "--format", "png,pdf,json", "--output", output.path]).run()
			let files = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
			#expect(files.count(where: { $0.pathExtension == "png" }) == 2)
			#expect(files.count(where: { $0.pathExtension == "pdf" }) == 1)
			let json = try #require(files.first { $0.pathExtension == "json" })
			let report = try JSONDecoder().decode(EffectiveRendering.self, from: Data(contentsOf: json))
			#expect(report.presentations.first?.slides.count == 2)
			#expect(try Data(contentsOf: database) == before)
		}
	}

	@Test func outputMustBeExplicitAndSeparateFromNativeStorage() throws {
		try withWorkspace(media: false) { root, id in
			let database = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3")
			let before = try Data(contentsOf: database)
			let arguments = [root.path, "--native-stream", id, "--replace"]
			#expect(throws: (any Error).self) { try Render.parse(arguments).run() }
			for path in [root.path, database.path, root.deletingLastPathComponent().path] {
				#expect(throws: (any Error).self) { try Render.parse(arguments + ["--output", path]).run() }
			}
			#expect(throws: (any Error).self) {
				try Render.parse(arguments + ["--output", root.deletingLastPathComponent().appendingPathComponent("out").path, "--template-report", database.path]).run()
			}
			#expect(try Data(contentsOf: database) == before)
		}
	}

	@Test func missingOrMalformedNativeStreamDoesNotFallBackToRawLeftovers() throws {
		try withWorkspace(media: false) { root, _ in
			try Data(contentsOf: fixtures.appendingPathComponent("Interchange/NativePresentation.pro")).write(to: root.appendingPathComponent("Leftover.pro"))
			let output = root.deletingLastPathComponent().appendingPathComponent("missing.json")
			for id in ["not-a-uuid", UUID().uuidString] {
				#expect(throws: (any Error).self) { try Dump.parse([root.path, "--native-stream", id]).output() }
				#expect(throws: (any Error).self) {
					try Render.parse([root.path, "--native-stream", id, "--format", "json", "--output", output.path]).run()
				}
			}
			#expect(!FileManager.default.fileExists(atPath: output.path))
		}
	}

	@Test func mediaCommandExplicitlyReadsTheNativeStoreWithoutChangingItsFilesOrDatabase() throws {
		try withWorkspace(media: true) { root, _ in
			let store = root.appendingPathComponent("MediaStore")
			try FileManager.default.copyItem(at: fixtures.appendingPathComponent("Native/MediaStoreSnapshot"), to: store)
			let database = root.appendingPathComponent("DocumentStore/workspace-v1.sqlite3"), before = try Data(contentsOf: database)
			let files = try FileManager.default.contentsOfDirectory(atPath: store.path)
			let hashes = try files.map { try Data(SHA256.hash(data: Data(contentsOf: store.appendingPathComponent($0)))) }
			let command = try WorkspaceMedia.parse([root.path, "--asset-store"])
			#expect(command.assetStore)
			let report = try command.report()
			#expect(report.assetStoreMembership == "inspected" && report.assetStore?.references.count == 90)
			#expect(report.assetAssociations?.count == 2 && report.assetAssociations?.allSatisfy { $0.status == .matched } == true)
			let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any]
			#expect(encoded?["assetStoreMembership"] as? String == "inspected")
			#expect((encoded?["assetStore"] as? [String: Any])?["rawModels"] == nil)
			let original = try WorkspaceMedia.parse([root.path]).report()
			#expect(original.assetStore == nil && original.assetStoreMembership == "unverified")
			#expect(try Data(contentsOf: database) == before)
			#expect(try files.map { try Data(SHA256.hash(data: Data(contentsOf: store.appendingPathComponent($0)))) } == hashes)
			#expect(try FileManager.default.contentsOfDirectory(atPath: store.path).sorted() == files.sorted())
		}
	}

	private func withWorkspace(media: Bool, _ body: (URL, String) throws -> Void) throws {
		let prefix = media ? "MediaIdentity/Presentation" : "Presentation"
		let id = media ? "12080506-ffda-5a60-9e6d-4c99a9a8f82f" : "48e32307-7a5a-56cc-8cca-0bc82d6079c1"
		try withWorkspace(prefix: prefix, id: id, body)
	}

	private func withWorkspace(prefix: String, id: String, kind: String = "Presentation", _ body: (URL, String) throws -> Void) throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		let root = directory.appendingPathComponent("Native")
		let store = root.appendingPathComponent("DocumentStore")
		try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		try Data("sqlite-v1".utf8).write(to: store.appendingPathComponent("workspace-storage-v1"))
		try Data(UUID().uuidString.utf8).write(to: store.appendingPathComponent("workspace-id"))
		let snapshot = try Data(contentsOf: fixtures.appendingPathComponent("Native/\(prefix).loro"))
		let vector = try Data(contentsOf: fixtures.appendingPathComponent("Native/\(prefix).\(prefix == "Presentation" ? "version-vector" : "vector")"))
		let location = kind == "PlaylistLibrary" ? "0,'PlaylistLibrary',NULL" : "1,'\(kind)','Owned/Probe'"
		var pointer: OpaquePointer?
		#expect(sqlite3_open(store.appendingPathComponent("workspace-v1.sqlite3").path, &pointer) == SQLITE_OK)
		let database = try #require(pointer)
		do {
			defer { sqlite3_close(database) }
			let sql = try String(contentsOf: fixtures.appendingPathComponent("Native/schema-9.sql"), encoding: .utf8) + """
			INSERT INTO workspace_streams(document_id,scope,location_type,kind,core_path,availability,snapshot,version_vector,sha256,byte_count,updated_at_ms,last_shared_version_vector_absence_reason,core_path_key)
			VALUES(X'\(id.replacingOccurrences(of: "-", with: ""))',0,\(location),0,X'\(hex(snapshot))',X'\(hex(vector))',X'\(hex(Data(SHA256.hash(data: snapshot))))',\(snapshot.count),0,2,'owned/probe');
			"""
			let result = sqlite3_exec(database, sql, nil, nil, nil)
			guard result == SQLITE_OK else { throw NativeWorkspaceError.database(String(cString: sqlite3_errmsg(database))) }
		}
		try body(root, id)
	}

	private func hex(_ data: Data) -> String {
		data.map { String(format: "%02x", $0) }.joined()
	}

	private var fixtures: URL {
		URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/ProPresenter22")
	}
}
