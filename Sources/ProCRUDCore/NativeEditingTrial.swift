import Foundation

/// Three-way comparison for the contributor harness. A candidate must be a
/// change from the original, in an explicitly selected stream, that has the
/// same typed value at the same occurrence after continued native editing.
/// This report contains schema paths only. Sign-off still requires a review
/// of the purpose of the edit and of the native control for the affected UI.
package struct NativeEditingTrial {
	package struct Stream: Codable {
		package let identity: NativeWorkspaceStream.Identity
		package let value: NativeWorkspaceValue?

		package init(identity: NativeWorkspaceStream.Identity, value: NativeWorkspaceValue?) {
			self.identity = identity
			self.value = value
		}
	}

	package struct Report: Codable {
		package var retained: [String: [String]] = [:]
		package var changedAgain: [String: [String]] = [:]
		package var unchangedStreams: [String] = []
	}

	private typealias Field = NativeEditingCoverage.Field
	private typealias Value = NativeWorkspaceValue
	private struct Signature: Hashable {
		let message: String
		let field: String
		let restriction: String?
	}

	private struct Sample {
		let path: String
		let value: Value
		let oneof: Bool
		let collection: Bool
	}

	private let fields: [String: [Signature: [Field]]]

	package init() throws {
		let inventory = try NativeEditingCoverage(fields: true)
		fields = Dictionary(uniqueKeysWithValues: inventory.roots.map { root in
			let editable = (root.fields ?? []).filter { $0.status.edit != .inapplicable }
			return (Self.key(root.kind, root.scope), Dictionary(grouping: editable) { Signature(message: $0.message, field: $0.field, restriction: $0.restriction) })
		})
	}

	private static func key(_ kind: String, _ scope: NativeWorkspaceStream.Scope) -> String {
		scope == .shared ? kind : kind + ".client"
	}

	private static func index(_ streams: [Stream]) throws -> [NativeStreamKey: Stream] {
		var index: [NativeStreamKey: Stream] = [:]
		for stream in streams {
			guard index.updateValue(stream, forKey: stream.identity.key) == nil else { throw NativeEditIssue(.invalidTarget, "Repeated stream in trial dump.") }
		}
		return index
	}

	private func samples(_ stream: Stream, kind: String) throws -> [String: Sample] {
		guard let value = stream.value, stream.identity.availability == .available, let fields = fields[kind] else {
			throw NativeEditIssue(.unavailableDependency, "Missing data for \(kind) in trial dump.")
		}
		var traversal = try NativeDocumentTraversal(identity: stream.identity, comparingDumps: true)
		var result = [String: Sample]()
		try traversal.visit(value) { node in
			guard node.index == nil, node.mapKey == nil, let field = node.field, let raw = node.value,
			      let options = fields[.init(message: node.owner, field: field.protoName, restriction: node.readOnly)] else { return }
			// A few declarations occur both in a keyed map and in an
			// unkeyed context, with different schema paths.
			let canonical: Field?
			if options.count == 1 {
				canonical = options.first
			} else {
				let segments = node.path.split(separator: "/")
				canonical = options.first { field in
					let pattern = field.path.split(separator: "/")
					return pattern.count == segments.count && zip(pattern, segments).allSatisfy { $0 == "*" || $0 == $1 }
				}
			}
			guard let canonical else { return }
			guard result[node.path] == nil else { throw NativeEditIssue(.invalidTarget, "Ambiguous field in \(kind) dump.") }
			result[node.path] = Sample(path: canonical.path, value: raw, oneof: field.oneof != nil, collection: node.collection)
		}
		guard traversal.unknown.isEmpty else { throw NativeProjectionError(issues: traversal.unknown) }
		return result
	}

	private static func populated(_ value: Value) -> Bool {
		switch value {
		case .null: return false
		case let .string(s): return !s.isEmpty
		case let .number(n): return n != 0
		case let .integer(n): return n != 0
		case let .boolean(b): return b
		case let .binary(data): return !data.isEmpty
		case let .list(entries): return !entries.isEmpty
		case let .map(fields): return fields.values.contains(where: populated)
		}
	}

	/// A typed list owns membership and ordering. For a named row,
	/// changes inside the row are counted on the row's own fields.
	private static func sameMembers(_ old: Value?, _ new: Value) -> Bool {
		switch (old, new) {
		case let (.map(a)?, .map(b)): return a.keys == b.keys
		case let (.list(a)?, .list(b)):
			guard a.count == b.count else { return false }
			let left = a.compactMap(\.nativeID), right = b.compactMap(\.nativeID)
			if left.count == a.count, right.count == b.count {
				return left == right
			}
			if a.allSatisfy({
				if case .map = $0 {
					return true
				}; return false })
			{
				// Anonymous rows can only establish a move when the same
				// values appear in a different order.
				var unmatched = b
				for row in a {
					guard let index = unmatched.firstIndex(of: row) else { return true }
					unmatched.swapAt(index, unmatched.count - 1)
					unmatched.removeLast()
				}
				return false
			}
			return false
		default: return false
		}
	}

	package func compare(before: [Stream], applied: [Stream], saved: [Stream], targets: Set<NativeStreamKey>, created: Set<NativeStreamKey> = []) throws -> Report {
		let original = try Self.index(before), cli = try Self.index(applied), native = try Self.index(saved)
		guard !targets.isEmpty, created.isSubset(of: targets) else { throw NativeEditIssue(.invalidTarget, "Provide the edited streams, including every new stream.") }
		var retained = [String: Set<String>](), changed = [String: Set<String>](), unchanged = Set<String>()
		for id in targets {
			guard let after = cli[id], let final = native[id], final.identity.kind == after.identity.kind, created.contains(id) ? original[id] == nil : original[id]?.identity.kind == after.identity.kind else {
				throw NativeEditIssue(.unavailableDependency, "Trial needs the same edited stream in all dumps, or an explicit creation.")
			}
			let kind = Self.key(after.identity.kind, id.scope)
			let previous = try original[id].map { try samples($0, kind: kind) } ?? [:]
			let published = try samples(after, kind: kind)
			let saved = try samples(final, kind: kind)
			let priorByField = Dictionary(grouping: previous.values, by: \.path)
			var found = false
			for (selector, edit) in published {
				let prior = previous[selector]?.value
				guard prior != edit.value else { continue }
				if edit.collection, Self.sameMembers(prior, edit.value) {
					continue
				}
				// A changed descendant is not a separate edit to each
				// enclosing map. Omit defaults on freshly authored rows.
				if prior == nil || prior == .null {
					guard edit.oneof || Self.populated(edit.value) else { continue }
				} else if !edit.collection, case .map = edit.value, case .map = prior {
					continue
				}
				// Anonymous array entries are compared by offset. Moving or
				// inserting a row cannot certify fields of shifted siblings.
				if selector.contains("/#"), priorByField[edit.path]?.contains(where: { $0.value == edit.value }) == true {
					continue
				}
				found = true
				if let output = saved[selector], output.path == edit.path, output.value == edit.value {
					retained[kind, default: []].insert(edit.path)
				} else {
					changed[kind, default: []].insert(edit.path)
				}
			}
			if !found {
				unchanged.insert(kind)
			}
		}
		return Report(retained: retained.mapValues { $0.sorted() }, changedAgain: changed.mapValues { $0.sorted() }, unchangedStreams: unchanged.subtracting(retained.keys).subtracting(changed.keys).sorted())
	}
}
