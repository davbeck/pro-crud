import Foundation
import Loro

public enum NativeCatalogEdit: Codable, Sendable, Equatable {
	public enum References: String, Codable, Sendable { case restrict, remap }

	case addLibrary(path: String, folder: Bool, after: String?)
	case moveLibrary(path: String, to: String, after: String?, references: References)
	case reorderLibrary(path: String, after: String?)
	case removeLibrary(path: String)
	case createPresentation(path: String, width: Int, height: Int, text: String, ids: NativeSlideIdentities, after: UUID?)
	case createTheme(path: String, width: Int, height: Int, name: String, text: String, slide: UUID, element: UUID)
	case duplicate(source: UUID, path: String, after: UUID?)
	case move(path: String, after: UUID?, references: References)
	case repairLinks(previousPath: String)
	case reorder(after: UUID?)
	case remove
	case restore(receipt: UUID, path: String?, after: UUID?)
}

extension NativeWorkspaceDraft {
	typealias Path = NativeCatalogPath
	typealias Content = NativeContentFactory

	mutating func catalog(_ edit: NativeCatalogEdit, key: NativeStreamKey) throws {
		switch edit {
		case let .addLibrary(raw, folder, after):
			let path = try Path.normalized(raw, kind: "LibraryData")
			try mutateCatalog(key) { try $0.add(path, folder: folder, after: after) }
		case let .reorderLibrary(path, after):
			try mutateCatalog(key) { tree in try tree.reorder(tree.library(path), after: after.map(tree.library)) }
		case let .removeLibrary(path):
			try mutateCatalog(key) { tree in try tree.remove(tree.library(path)) }
		case let .moveLibrary(path, to, after, policy):
			try moveLibrary(key, path: path, to: Path.normalized(to, kind: "LibraryData"), after: after, policy: policy)
		case let .createPresentation(raw, width, height, text, ids, after):
			let path = try Path.normalized(raw, kind: "Presentation")
			let all = [key.documentID, ids.group, ids.cue, ids.action, ids.slide, ids.element]
			guard Set(all).count == all.count else { throw NativeSemanticError.invalidValue(path: path, expected: "distinct document and owned UUIDs") }
			let document = LoroDoc()
			let root = document.getMap(id: "root")
			let value = try Content.presentation(key.documentID, size: CGSize(width: width, height: height), text: text, ids: ids)
			try NativeContainerAccess.write(value, to: root, message: "rv.data.Presentation")
			guard let tree = root.get(key: "cue_group_placements")?.asLoroTree() else { throw NativeSemanticError.invalidValue(path: path, expected: "presentation placement tree") }
			let group = try tree.createAt(parent: .root, index: 0)
			try NativeContainerAccess.write(Content.placement(ids.group, group: Content.group("")), to: tree.getMeta(target: group), message: "rv.data.Presentation.CueGroupPlacementNode")
			let cue = try tree.createAt(parent: .node(id: group), index: 0)
			try NativeContainerAccess.write(Content.placement(ids.cue), to: tree.getMeta(target: cue), message: "rv.data.Presentation.CueGroupPlacementNode")
			assigned = ["group": ids.group, "cue": ids.cue, "action": ids.action, "slide": ids.slide, "element": ids.element]
			try insert(.authored(document, id: key.documentID, kind: "Presentation", path: path), after: after)
		case let .createTheme(raw, width, height, name, text, slide, element):
			let path = try Path.normalized(raw, kind: "Theme")
			guard !name.isEmpty, Set([key.documentID, slide, element]).count == 3 else { throw NativeSemanticError.invalidValue(path: path, expected: "template name and distinct UUIDs") }
			let document = LoroDoc()
			let base = try Content.slide(slide, size: CGSize(width: width, height: height), text: text, elementID: element)
			let template = NativeWorkspaceValue.map(["base_slide": base, "name": .string(name), "actions": .list([])])
			try NativeContainerAccess.write(.map(["slides": .list([template]), "value_array_migration_version": .string("1")]), to: document.getMap(id: "root"), message: "rv.data.Template.Document")
			assigned = ["slide": slide, "element": element]
			try insert(.authored(document, id: key.documentID, kind: "Theme", path: path), after: nil)
		case let .duplicate(source, raw, after):
			let original = try collection(.init(documentID: source))
			try duplicate(original, id: key.documentID, path: raw, after: after)
		case let .move(raw, after, policy):
			let original = try collection(key)
			let path = try Path.normalized(raw, kind: original.identity.kind)
			guard let old = original.identity.corePath else { throw NativeSemanticError.invalidValue(path: raw, expected: "a collection path") }
			try checkLocation(path, kind: original.identity.kind, except: key)
			if original.identity.kind == "Presentation" {
				let anchor = try memberPath(after)
				try mutateCatalog { try $0.moveMember(old, to: path, after: anchor) }
			} else if after != nil {
				throw NativeSemanticError.invalidValue(path: raw, expected: "after only for Presentation membership")
			}
			try relocate(original, path: path)
			if NativePreset(kind: original.identity.kind) != nil {
				try renamePreset(key, to: path)
			} else if policy == .remap, old != path {
				try remapLinks([old: path], kind: original.identity.kind)
			}
		case let .repairLinks(previous):
			try repairPresentationLinks(key, previous: previous)
		case let .reorder(after):
			guard let path = try memberPath(key.documentID) else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "a Presentation") }
			let anchor = try memberPath(after)
			try mutateCatalog { tree in try tree.reorder(tree.member(path), after: anchor.map(tree.member)) }
		case .remove:
			let original = try collection(key)
			_ = try original.verifiedDocument()
			if original.identity.kind == "Presentation", let path = original.identity.corePath {
				try mutateCatalog { tree in try tree.remove(tree.member(path)) }
			}
			put(key, nil)
		case let .restore(receipt, path, after):
			let saved = try NativeDocumentRecovery.read(receipt: receipt, in: original.root, workspaceID: original.workspaceID)
			guard saved.identity.key == key else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "deleted document ID from recovery receipt") }
			let restored = try NativeWorkspaceStream.authored(saved.verifiedDocument(), id: key.documentID, kind: saved.identity.kind,
			                                                  path: Path.normalized(path ?? saved.identity.corePath ?? "", kind: saved.identity.kind))
			try insert(restored, after: after)
			if NativePreset(kind: saved.identity.kind) != nil, let name = restored.identity.corePath, name != saved.identity.corePath {
				try renamePreset(key, to: name)
			}
		}
	}

	func collection(_ key: NativeStreamKey) throws -> NativeWorkspaceStream {
		let result = try stream(key)
		guard key.scope == .shared, result.identity.corePath != nil, NativeDocumentTransfer.Kind(rawValue: result.identity.kind) != nil else {
			throw NativeSemanticError.invalidValue(path: "/streams/\(key.documentID)", expected: "a shared Presentation, Theme, Effect or Transition")
		}
		guard result.identity.availability == .available else { throw NativeWorkspaceError.unavailableStream(key.documentID.uuidString) }
		return result
	}

	func checkLocation(_ path: String, kind: String, except key: NativeStreamKey? = nil) throws {
		guard !current.streams.contains(where: { $0.identity.key != key && $0.identity.kind == kind && $0.identity.corePath.map(Path.key) == Path.key(path) }) else {
			throw NativeSemanticError.duplicateIdentity(path: path, identity: "case-folded \(kind) catalog path")
		}
	}

	func memberPath(_ id: UUID?) throws -> String? {
		guard let id else { return nil }
		let stream = try collection(.init(documentID: id))
		guard stream.identity.kind == "Presentation" else { throw NativeSemanticError.invalidValue(path: "/after", expected: "a Presentation UUID") }
		return stream.identity.corePath
	}

	mutating func mutateCatalog(_ key: NativeStreamKey? = nil, _ edit: (NativeLibraryTree) throws -> Void) throws {
		let candidates = current.streams.filter { $0.identity.kind == "LibraryData" && $0.identity.scope == .shared }
		guard candidates.count == 1, let id = candidates.first?.identity.key, key == nil || key == id else {
			throw NativeSemanticError.missingReference(path: "/streams", identity: "matching shared LibraryData stream")
		}
		try mutate(id) { try edit(NativeLibraryTree(document: $0)) }
	}

	mutating func insert(_ stream: NativeWorkspaceStream, after: UUID?) throws {
		let identity = stream.identity
		guard let path = identity.corePath else { throw NativeSemanticError.invalidValue(path: "/path", expected: "collection path") }
		guard !current.streams.contains(where: { $0.identity.documentID == identity.documentID }),
		      !original.streams.contains(where: { $0.identity.documentID == identity.documentID })
		else {
			throw NativeSemanticError.duplicateIdentity(path: path, identity: identity.documentID.uuidString)
		}
		try checkLocation(path, kind: identity.kind)
		if identity.kind == "Presentation" {
			guard try stream.presentationLayout().id == identity.documentID else { throw NativeSemanticError.invalidValue(path: path, expected: "matching Presentation UUID") }
			let anchor = try memberPath(after)
			try mutateCatalog { try $0.insert(path, after: anchor) }
		} else if after != nil {
			throw NativeSemanticError.invalidValue(path: path, expected: "after only for Presentation membership")
		}
		put(identity.key, stream)
	}

	mutating func duplicate(_ original: NativeWorkspaceStream, id: UUID, path raw: String, after: UUID?) throws {
		let path = try Path.normalized(raw, kind: original.identity.kind)
		guard let type = original.identity.nativeMessage else { throw NativeSemanticError.unsupportedNode(path: path, kind: original.identity.kind) }
		let fields = try original.decodedValue().object(at: "/")
		guard fields.keys.count == 1 else { throw NativeSemanticError.unsupportedNode(path: path, kind: "unknown root in document copy") }
		let root = try fields.required("root", at: "/")
		var copy = try NativeIdentityCopy(namespace: id)
		try copy.collect(root, type: type)
		if original.identity.kind == "Presentation" {
			try copy.assign(original.identity.documentID, to: id)
		}
		var value = try copy.remap(root, type: type)
		if let preset = NativePreset(kind: original.identity.kind) {
			value = try preset.named(value, name: path)
		}
		remapped = copy.identities
		remapped[original.identity.documentID] = id
		let document = LoroDoc()
		try NativeContainerAccess.write(value, to: document.getMap(id: "root"), message: type)
		try insert(.authored(document, id: id, kind: original.identity.kind, path: path), after: after)
	}

	mutating func relocate(_ source: NativeWorkspaceStream, path: String) throws {
		if source.identity.corePath == path {
			return
		}
		_ = try source.verifiedDocument()
		var identity = source.identity
		identity.corePath = path
		put(identity.key, .init(identity: identity, snapshot: source.snapshot, versionVector: source.versionVector, lastSharedVersionVector: source.lastSharedVersionVector))
	}

	/// Native rename can update the collection path and just the visible
	/// playlist. A caller must identify both sides of the stale relationship.
	private mutating func repairPresentationLinks(_ key: NativeStreamKey, previous: String) throws {
		let document = try collection(key)
		guard document.identity.kind == "Presentation", let current = document.identity.corePath else {
			throw NativeSemanticError.invalidValue(path: "/stream", expected: "a shared Presentation")
		}
		let old = try Path.normalized(previous, kind: "Presentation")
		guard old != current else { throw NativeSemanticError.invalidValue(path: "/previousPath", expected: "the former Presentation path") }
		try checkLocation(old, kind: "Presentation", except: key)
		try mutateCatalog { tree in
			if let entry = tree.members[Path.key(old)], entry.path == old {
				guard tree.members[Path.key(current)] == nil || Path.key(current) == Path.key(old) else {
					throw NativeEditIssue(.conflict, "The previous and current paths both have LibraryData entries.", path: "/previousPath")
				}
				try tree.moveMember(old, to: current, after: nil)
			} else {
				_ = try tree.member(current)
			}
		}
		try remapLinks([old: current], kind: "Presentation")
	}

	mutating func remapLinks(_ paths: [String: String], kind: String) throws {
		guard !paths.isEmpty else { return }
		for source in current.streams where source.identity.kind != "LibraryData" {
			try Task.checkCancellation()
			let document = try source.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: source.identity, document: document)
			var links: [(NativeNode, NativeWorkspaceValue)] = []
			try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
				guard node.message == "rv.data.URL", let value = node.value, let ref = value.catalogResource(kind: source.identity.kind),
				      ref.kind == kind, let result = paths[ref.path] else { return }
				guard node.readOnly != "provider-owned data" else { throw NativeSemanticError.unsupportedNode(path: node.path, kind: "provider-owned link") }
				try links.append((node, value.replacingLocalPath(with: Path.location(result, kind: kind))))
			}
			guard traversal.unknown.isEmpty else { throw NativeProjectionError(issues: traversal.unknown) }
			for (node, url) in links {
				guard let field = node.field else { throw NativeSemanticError.invalidValue(path: node.path, expected: "typed document URL") }
				try NativeFieldEditing.assign(url, field: field, slot: node.slot(in: document), path: node.path, schema: traversal.schema)
			}
			if !links.isEmpty, let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
				put(source.identity.key, patch.stream(replacing: source))
			}
		}
	}
}

extension NativeWorkspaceDraft {
	private mutating func moveLibrary(_ key: NativeStreamKey, path: String, to destination: String, after: String?, policy: NativeCatalogEdit.References) throws {
		let from = try Path.normalized(path, kind: "LibraryData")
		guard !Path.key(destination).hasPrefix(Path.key(from) + "/") else { throw NativeSemanticError.invalidValue(path: destination, expected: "a destination outside the source subtree") }
		let documents = current.streams.filter { $0.identity.kind == "Presentation" && $0.identity.corePath?.hasPrefix(from + "/") == true }
		var transfers: [String: String] = [:]
		for source in documents {
			guard let old = source.identity.corePath else { continue }
			let new = destination + old.dropFirst(from.count)
			try checkLocation(new, kind: "Presentation", except: source.identity.key)
			transfers[old] = new
		}
		try mutateCatalog(key) { tree in
			let source = try tree.library(from)
			guard let siblings = source.siblings, let target = try tree.library(Path.parent(destination)).children else {
				throw NativeSemanticError.invalidValue(path: destination, expected: "a folder containing libraries")
			}
			if let existing = tree.libraries[Path.key(destination)], existing.container.id() != source.container.id() {
				throw NativeSemanticError.duplicateIdentity(path: destination, identity: "library or folder")
			}
			let members = tree.members.values.filter { $0.path.hasPrefix(from + "/") }
			guard Set(members.map(\.path)) == Set(transfers.keys) else { throw NativeSemanticError.invalidValue(path: from, expected: "catalog membership matching all document locations") }
			for entry in tree.libraries.values where entry.path == from || entry.path.hasPrefix(from + "/") {
				try NativeLibraryTree.replaceURL(of: entry, with: "Libraries/" + destination + entry.path.dropFirst(from.count))
			}
			for entry in members {
				try NativeLibraryTree.replaceURL(of: entry, with: "Libraries/" + destination + entry.path.dropFirst(from.count) + ".pro")
			}
			if target.id() == siblings.id() {
				if let after {
					try tree.reorder(source, after: tree.library(after))
				}
			} else {
				let value = try NativeWorkspaceValue(source.container.getDeepValue())
				let index = try NativeLibraryTree.position(after: after.map(tree.library), in: target)
				try NativeContainerAccess.write(value, to: target.insertContainer(pos: index, child: LoroMap()), message: "rv.data.Library")
				try siblings.delete(pos: source.index, len: 1)
			}
		}
		for document in documents {
			if let path = document.identity.corePath, let new = transfers[path] {
				try relocate(document, path: new)
			}
		}
		if policy == .remap {
			try remapLinks(transfers, kind: "Presentation")
		}
	}
}
