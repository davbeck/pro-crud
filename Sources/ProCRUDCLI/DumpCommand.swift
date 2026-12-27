import ArgumentParser
import Foundation
import ProCRUDCore
import SwiftProtobuf

struct Dump: ParsableCommand {
	enum Format: String, CaseIterable, ExpressibleByArgument {
		case text
		case json
		case protobufJSON = "protobuf-json"
	}

	static let configuration = CommandConfiguration(
		abstract: "Print semantic authoring details or known-schema protobuf JSON for a ProPresenter document.",
	)

	@Argument(help: "Path to a raw document, expanded archive, bundle, or native workspace root with --native-stream.") var input: String
	@Option(help: "Shared Presentation, Theme, or playlist stream UUID from workspace inventory. Read the document directly to identify targets for workspace edits.") var nativeStream: String?
	@Option(help: "Output format: text (default), json, or protobuf-json.") var format: Format = .text
	@Option(help: "Component path to inspect.") var path: String?

	func run() throws {
		try print(output())
	}

	func output() throws -> String {
		let url = URL(fileURLWithPath: input)
		guard let nativeStream else { return try output(document: DocumentLoader.load(from: url)) }
		guard let id = UUID(uuidString: nativeStream) else { throw ValidationError("--native-stream requires a UUID.") }
		let snapshot = try NativeWorkspaceSnapshot.read(from: url)
		guard let stream = snapshot.streams.first(where: { $0.identity.documentID == id && $0.identity.scope == .shared }) else {
			throw ValidationError("No shared native stream matches \(nativeStream).")
		}
		let payload: DocumentPayload
		switch stream.identity.kind {
		case "Presentation", "Theme":
			payload = try stream.protobufProjection().payload()
		case "PlaylistLibrary", "PlaylistMedia", "PlaylistAudio":
			payload = try .playlist(NativePlaylistProjection(shared: stream).document)
		default:
			throw ValidationError("Use workspace dump for native \(stream.identity.kind) streams.")
		}
		return try output(document: .init(payload: payload, origin: .nativeWorkspace(snapshot.root, streamID: id)))
	}

	func output(document: ProPresenterDocument) throws -> String {
		if let path {
			let selection = try ComponentResolver.resolve(ComponentPath(path), in: document)
			switch format {
			case .text:
				return DumpTextFormatter.format(ComponentDumpReport(selection: selection))
			case .json:
				return try prettyJSON(ComponentDumpReport(selection: selection))
			case .protobufJSON:
				return try String(decoding: selection.jsonUTF8Data(), as: UTF8.self)
			}
		}

		switch format {
		case .text:
			return try DumpTextFormatter.format(DocumentDumpReport.make(from: document))
		case .json:
			return try prettyJSON(DocumentDumpReport.make(from: document))
		case .protobufJSON:
			return try protobufJSON(document)
		}
	}

	private func protobufJSON(_ document: ProPresenterDocument) throws -> String {
		if document.themeEntries.count > 1 {
			let themes = try document.themeEntries.map { entry -> [String: Any] in
				var options = JSONEncodingOptions()
				options.useDeterministicOrdering = true
				return try [
					"path": entry.relativePath,
					"document": JSONSerialization.jsonObject(with: entry.document.jsonUTF8Data(options: options)),
				]
			}
			let data = try JSONSerialization.data(withJSONObject: themes, options: [.prettyPrinted, .sortedKeys])
			return String(decoding: data, as: UTF8.self)
		}
		return try prettyProtobufJSON(document.payload)
	}
}

func prettyJSON(_ value: some Encodable) throws -> String {
	let encoder = JSONEncoder()
	encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
	return try String(decoding: encoder.encode(value), as: UTF8.self)
}

func prettyProtobufJSON(_ payload: DocumentPayload) throws -> String {
	let object = try JSONSerialization.jsonObject(with: payload.jsonUTF8Data())
	let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
	return String(decoding: data, as: UTF8.self)
}
