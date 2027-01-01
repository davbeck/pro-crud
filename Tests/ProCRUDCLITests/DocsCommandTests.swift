import Foundation
import Testing
@testable import ProCRUDCLI

@Suite("Documentation command")
struct DocsCommandTests {
	@Test
	func formatIncludesThemeDocumentationAndRelations() throws {
		try withDocumentationTemporaryDirectory { directory in
			let markdownURL = directory.appendingPathComponent("format.md")
			try DocsFormat.parse([
				"--output", markdownURL.path,
			]).run()

			let output = try String(contentsOf: markdownURL, encoding: .utf8)
			let themeMarkdown = try #require(CLIResources.formatDocumentation["ThemeDocuments.md"])
			#expect(output.contains(themeMarkdown))

			let jsonURL = directory.appendingPathComponent("format.json")
			try DocsFormat.parse([
				"--format", "json",
				"--output", jsonURL.path,
			]).run()
			let index = try JSONDecoder().decode(
				DocumentationIndex.self,
				from: Data(contentsOf: jsonURL),
			)
			let guides = CLIResources.formatDocumentation.keys.filter { $0 != "README.md" }
			#expect(index.documents.map(\.source.path).sorted() == guides.map { "Docs/Format/" + $0 }.sorted())
			for document in index.documents {
				for identifier in document.relatedDocuments {
					let related = try #require(index.documents.first { $0.identifier == identifier })
					#expect(related.relatedDocuments.contains(document.identifier))
				}
			}
			let theme = try #require(index.documents.first { $0.identifier == "theme-documents" })
			#expect(theme.source.path == "Docs/Format/ThemeDocuments.md")
			#expect(Set(theme.relatedDocuments) == [
				"top-level-file-formats",
				"presentation-documents",
				"rendering-behavior",
				"native-editing",
			])
		}
	}

	@Test func agentCanReadTheNativeEditingGuideByItself() throws {
		try withDocumentationTemporaryDirectory { directory in
			let file = directory.appendingPathComponent("native.md")
			let args = ["--document", "native-editing", "--output", file.path]
			try DocsFormat.parse(args).run()
			let guide = try #require(CLIResources.formatDocumentation["NativeEditing.md"])
			let output = try String(contentsOf: file, encoding: .utf8)
			#expect(output == guide)
			#expect(output.contains("workspace preflight"))
			#expect(output.contains("workspace targets"))
			#expect(throws: (any Error).self) { try DocsFormat.parse(["--document", "unknown"]).run() }
		}
	}

	@Test
	func protobufSourceExportIncludesLicenseNotices() throws {
		try withDocumentationTemporaryDirectory { directory in
			let outputURL = directory.appendingPathComponent("proto", isDirectory: true)
			try DocsProtobuf.parse([
				"export",
				"--format", "proto",
				"--output", outputURL.path,
			]).run()

			for (filename, contents) in CLIResources.protobufNotices {
				#expect(try String(
					contentsOf: outputURL.appendingPathComponent(filename),
					encoding: .utf8,
				) == contents)
			}
		}
	}
}

private struct DocumentationIndex: Decodable {
	var documents: [DocumentationDocument]
}

private struct DocumentationDocument: Decodable {
	struct Source: Decodable {
		var path: String
	}

	var identifier: String
	var relatedDocuments: [String]
	var source: Source
}

private func withDocumentationTemporaryDirectory<Result>(
	_ operation: (URL) throws -> Result,
) throws -> Result {
	let directory = FileManager.default.temporaryDirectory
		.appendingPathComponent("pro-crud-documentation-command-tests-\(UUID().uuidString)", isDirectory: true)
	try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
	defer { try? FileManager.default.removeItem(at: directory) }
	return try operation(directory)
}
