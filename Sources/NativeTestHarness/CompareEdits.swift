import ArgumentParser
import Foundation
import ProCRUDCore

/// Compare frozen diagnostics without opening a workspace or writing any
/// values from user documents to the output. All paths are request-relative.
struct CompareEdits: Decodable {
	let name: String
	let before: String
	let applied: String
	let saved: String
	let targets: Set<NativeStreamKey>
	let created: Set<NativeStreamKey>?

	static func run(_ request: URL, output: URL) throws {
		let decoder = JSONDecoder()
		let base = request.deletingLastPathComponent()
		let entries = try decoder.decode([Self].self, from: Data(contentsOf: request))
		let analyzer = try NativeEditingTrial()
		var results = [String: NativeEditingTrial.Report]()
		guard !entries.isEmpty else { throw ValidationError("Specify at least one comparison.") }
		for entry in entries {
			guard !entry.name.isEmpty, results[entry.name] == nil else { throw ValidationError("Use a unique trial name.") }
			func read(_ path: String) throws -> [NativeEditingTrial.Stream] {
				let url = URL(fileURLWithPath: path, relativeTo: base)
				let data = try Data(contentsOf: url, options: .mappedIfSafe)
				return try decoder.decode([NativeEditingTrial.Stream].self, from: data).filter { entry.targets.contains($0.identity.key) }
			}
			do {
				results[entry.name] = try analyzer.compare(before: read(entry.before), applied: read(entry.applied), saved: read(entry.saved), targets: entry.targets, created: entry.created ?? [])
			} catch {
				throw ValidationError("Failed to compare \(entry.name). \(error)")
			}
		}
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
		try encoder.encode(results).write(to: output, options: .atomic)
	}
}
