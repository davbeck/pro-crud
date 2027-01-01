import Foundation

/// A stable selector pattern identifies the declaring message in its
/// storage context. The same property can have a different owner under
/// a provider branch, a client projection or an adopted resource.
struct NativeFieldEvidence: Sendable {
	struct Observation: Sendable {
		let trial: String
		let edited: Bool
	}

	private struct Record: Decodable {
		typealias Paths = [String: [String: [String]]]
		let section: String
		let fixtures: [String]
		let edited: Paths?
		let retained: Paths?
	}

	static let index = Result {
		guard let url = Bundle.module.url(forResource: "edit-trials-22.2", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
		return try Self(data: Data(contentsOf: url))
	}

	private(set) var trials = [String: NativeEditingCoverage.Trial]()
	private(set) var observations = [String: [String: Observation]]()

	init(data: Data) throws {
		let records = try JSONDecoder().decode([String: Record].self, from: data)
		for (id, record) in records {
			trials[id] = .init(evidence: NativeEditingCoverage.notes + record.section, fixtures: record.fixtures.map { NativeEditingCoverage.fixtures + $0 })
			for (paths, edited) in [(record.edited, true), (record.retained, false)] {
				guard let paths else { continue }
				for (scope, parents) in paths {
					for (parent, fields) in parents {
						for name in fields {
							let path = parent + "/" + name
							let observation = Observation(trial: id, edited: edited)
							guard observations[scope, default: [:]].updateValue(observation, forKey: path) == nil else {
								throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Repeated field in native acceptance trials: \(scope) \(path)."))
							}
						}
					}
				}
			}
		}
	}
}

extension NativeEditSchema.Root {
	var evidenceKey: String {
		scope == .client ? kind + ".client" : kind
	}
}
