import Foundation
import Loro

extension NativeWorkspaceDraft {
	/// Resolve the source graph before copying content so cycles and repeated
	/// references share a single destination identity. A matching, unchanged
	/// collection member can be reused. Other copies get independent IDs.
	mutating func importDependencies(of source: NativeWorkspaceStream, in snapshot: NativeWorkspaceSnapshot, transfer: NativeDocumentTransfer,
	                                 key: NativeStreamKey, bindings: inout [String: UUID]) throws -> NativeWorkspaceValue
	{
		let graph = try NativeWorkspaceReferences(snapshot: snapshot)
		let target = try NativeWorkspaceReferences(snapshot: current)
		let byKey = Dictionary(uniqueKeysWithValues: snapshot.streams.map { ($0.identity.key, $0) })
		let links = Dictionary(grouping: graph.links, by: \.source.stream)
		let primary = source.identity.key
		var queue = [primary]
		var targets = [primary: key.documentID]
		var locations: [Path.Key: String] = [:]
		var reserved = Set(current.streams.compactMap { stream in stream.identity.corePath.map { Path.Key(stream.identity.kind, $0) } })
		let path = try transfer.path ?? collection(key).identity.corePath ?? ""
		reserved.insert(Path.Key(source.identity.kind, path))
		if let original = source.identity.corePath {
			locations[Path.Key(source.identity.kind, original)] = path
		}
		var index = 0
		while index < queue.count {
			let owner = queue[index]
			index += 1
			if let gap = graph.uninspected.first(where: { $0.source.stream == owner }) {
				throw NativeEditIssue(.unclassified, gap.reason, path: gap.source.path)
			}
			for link in links[owner] ?? [] {
				if link.resolution == .resource {
					continue
				}
				if let dependency = link.targetID, let rebound = transfer.bindings[dependency.uuidString] {
					guard target.definitions.contains(where: { $0.id == rebound && (link.targetType == nil || link.targetType == $0.type) }) else {
						throw NativeEditIssue(.unavailableDependency, "No matching destination for \(dependency).", path: link.source.path)
					}
					resourcesReused.insert(rebound)
					continue
				}
				guard link.resolution == .resolved, let address = link.destinations.first, let stream = byKey[address.stream] else {
					throw NativeEditIssue(.unavailableDependency, "Unresolved source dependency \(link.relation).", path: link.source.path)
				}
				guard targets[address.stream] == nil else { continue }
				let id = address.stream.documentID
				guard let old = stream.identity.corePath else {
					if let definition = graph.definitions.first(where: { $0.address == address }),
					   target.definitions.contains(where: { $0.id == definition.id && $0.type == definition.type && $0.address.stream.scope == .shared })
					{
						resourcesReused.insert(definition.id)
						continue
					}
					throw NativeEditIssue(.unavailableDependency, "Create or bind the \(link.targetType ?? link.relation) definition in the destination.", path: link.source.path)
				}
				if let existing = current.streams.first(where: { $0.identity.key == address.stream }), existing.identity.kind == stream.identity.kind,
				   existing.versionVector == stream.versionVector, let existingPath = existing.identity.corePath
				{
					targets[address.stream] = id
					locations[Path.Key(stream.identity.kind, old)] = existingPath
					resourcesReused.insert(id)
					continue
				}
				guard let type = stream.identity.nativeMessage else { throw NativeWriteError.invalidBatch }
				let newID = NativeIdentityCopy.derived(transfer.namespace ?? key.documentID, "dependency/" + id.uuidString)
				var copy = try NativeIdentityCopy(namespace: newID)
				let root = try stream.decodedValue().object(at: "/").required("root", at: "/")
				try copy.collect(root, type: type)
				if stream.identity.kind == "Presentation" {
					try copy.assign(id, to: newID)
				}
				for (from, to) in copy.identities {
					bindings[from.uuidString] = to
				}
				bindings[id.uuidString] = newID
				targets[address.stream] = newID
				queue.append(address.stream)
				let theme = stream.identity.kind == "Theme"
				let name = theme ? Path.parent(old) : Path.name(old)
				let parent = source.identity.kind == "Presentation" ? Path.parent(path) : "Default"
				func location(_ suffix: String) -> String {
					if NativePreset(kind: stream.identity.kind) != nil {
						return name + suffix
					}
					return theme ? "\(name)\(suffix)/Theme" : "\(parent)/\(name)\(suffix)"
				}
				var result = location(""), counter = 2
				while reserved.contains(Path.Key(stream.identity.kind, result)) {
					result = location(" \(counter)")
					counter += 1
				}
				locations[Path.Key(stream.identity.kind, old)] = result
				reserved.insert(Path.Key(stream.identity.kind, result))
			}
		}
		// References back to the primary document also need its complete map.
		var primaryBindings: [String: UUID] = [:]
		if queue.count > 1, let message = source.identity.nativeMessage {
			var copy = try NativeIdentityCopy(namespace: transfer.namespace ?? key.documentID)
			try copy.collect(source.decodedValue().object(at: "/").required("root", at: "/"), type: message)
			for (from, to) in copy.identities {
				primaryBindings[from.uuidString] = to
			}
			primaryBindings[primary.documentID.uuidString] = key.documentID
		}
		for dependency in queue.dropFirst() {
			guard let stream = byKey[dependency], let id = targets[dependency],
			      let old = stream.identity.corePath, let path = locations[Path.Key(stream.identity.kind, old)] else { throw NativeWriteError.invalidBatch }
			let root = try transferredContent(stream, from: snapshot, locations: locations)
			let edit = NativeDocumentTransfer(source: transfer.source, mode: .create, path: path)
			let mappings = bindings.merging(primaryBindings) { value, _ in value }
			try incorporate(root, kind: stream.identity.kind, sourceID: dependency.documentID, edit: edit, key: .init(documentID: id), bindings: mappings)
		}
		return try transferredContent(source, from: snapshot, locations: locations)
	}

	private mutating func transferredContent(_ source: NativeWorkspaceStream, from snapshot: NativeWorkspaceSnapshot, locations: [Path.Key: String]) throws -> NativeWorkspaceValue {
		try transferredContent(document: source.verifiedDocument(), identity: source.identity, sourceRoot: snapshot.root, locations: locations)
	}
}
