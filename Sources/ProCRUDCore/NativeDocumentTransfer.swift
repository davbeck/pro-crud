import Foundation
import Loro

public struct NativeDocumentTransfer: Codable, Sendable, Equatable {
	public enum Mode: String, Codable, Sendable { case create, replace, merge }
	public enum Kind: String, Codable, CaseIterable, Sendable { case presentation = "Presentation", theme = "Theme", effect = "Effect", transition = "Transition" }
	public enum Source: Codable, Sendable, Equatable {
		case interchange(kind: Kind, data: Data)
		case file(kind: Kind, input: NativeFileInput, entry: String? = nil, resources: URL? = nil)
		case workspace(root: URL, workspaceID: UUID, revision: String, document: UUID)
	}

	public let source: Source
	public let mode: Mode
	public let path: String?
	public let after: UUID?
	public let namespace: UUID?
	public let bindings: [String: UUID]

	public init(source: Source, mode: Mode, path: String? = nil, after: UUID? = nil, namespace: UUID? = nil, bindings: [String: UUID] = [:]) {
		self.source = source
		self.mode = mode
		self.path = path
		self.after = after
		self.namespace = namespace
		self.bindings = bindings
	}

	func sourceSnapshot() throws -> NativeWorkspaceSnapshot? {
		guard case let .workspace(root, id, expected, _) = source else { return nil }
		let snapshot = try NativeWorkspaceSnapshot.read(from: root)
		guard snapshot.workspaceID == id, try snapshot.revision == expected else { throw NativeWriteError.conflict(id) }
		return snapshot
	}
}

extension NativeWorkspaceDraft {
	mutating func transfer(_ edit: NativeDocumentTransfer, key: NativeStreamKey) throws {
		guard key.scope == .shared, (edit.mode == .create) == (edit.path != nil), edit.mode == .create || edit.after == nil,
		      (edit.mode == .merge) == (edit.namespace != nil)
		else {
			throw NativeEditIssue(.manifest, "Use path and optional after only when creating. Supply a fresh namespace only when merging.")
		}
		let source: NativeWorkspaceValue
		let kind: String
		let sourceID: UUID?
		var bindings = edit.bindings
		switch edit.source {
		case let .file(type, input, entry, resources):
			kind = type.rawValue
			source = try importFile(input, kind: type, entry: entry, resources: resources)
			sourceID = NativePreset(kind: kind) == nil ? source.nativeID : nil
		case let .interchange(type, data):
			kind = type.rawValue
			source = try importData(data, kind: type, resources: nil, archive: nil)
			sourceID = NativePreset(kind: kind) == nil ? source.nativeID : nil
		case let .workspace(_, _, _, document):
			guard let snapshot = try edit.sourceSnapshot(), snapshot.workspaceID != current.workspaceID,
			      let stream = snapshot.streams.first(where: { $0.identity.key == .init(documentID: document) }),
			      stream.identity.corePath != nil, NativeDocumentTransfer.Kind(rawValue: stream.identity.kind) != nil
			else {
				throw NativeEditIssue(.invalidTarget, "Select a source document or preset in a different workspace.")
			}
			kind = stream.identity.kind
			sourceID = document
			source = try importDependencies(of: stream, in: snapshot, transfer: edit, key: key, bindings: &bindings)
		}
		try incorporate(source, kind: kind, sourceID: sourceID, edit: edit, key: key, bindings: bindings)
	}

	mutating func incorporate(_ source: NativeWorkspaceValue, kind: String, sourceID: UUID?, edit: NativeDocumentTransfer, key: NativeStreamKey, bindings: [String: UUID]) throws {
		guard let message = NativeRoot.message(kind: kind, scope: .shared) else { throw NativeWriteError.invalidBatch }
		let existing: NativeWorkspaceStream? = try edit.mode == .create ? nil : collection(key)
		guard existing == nil || existing?.identity.kind == kind else { throw NativeEditIssue(.invalidTarget, "Source and destination kinds must agree.") }
		let target = key.documentID
		var copy = try NativeIdentityCopy(namespace: edit.namespace ?? target)
		try copy.collect(source, type: message)
		if let existing, edit.mode == .replace {
			// A round-trip of an existing document retains matching owned IDs.
			// Unrelated incoming content gets the destination's identity namespace.
			let stored = try existing.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: existing.identity, document: stored)
			let previous = try NativeWorkspaceValue(stored.getDeepValue())
			try traversal.visit(previous) { _ in }
			guard traversal.unknown.isEmpty else { throw NativeProjectionError(issues: traversal.unknown) }
			let old = try previous.object(at: "/").required("root", at: "/")
			var owned = try NativeIdentityCopy(namespace: target)
			try owned.collect(old, type: message)
			copy.keep(Set(owned.identities.keys))
		}
		if let preset = NativePreset(kind: kind) {
			guard let originalID = source.nativeID else { throw NativeEditIssue(.invalidTarget, "Missing preset identity.") }
			if let existing {
				guard let id = try existing.decodedValue().object(at: "/").required("root", at: "/").nativeID else { throw NativeWriteError.invalidBatch }
				if originalID == id {
					copy.keep([id])
				} else {
					try copy.assign(originalID, to: id)
				}
			}
			if preset == .transition, edit.mode == .merge {
				throw NativeEditIssue(.invalidTarget, "A transition holds one effect. Use replace or create.")
			}
		} else if kind == "Presentation" {
			guard let sourceID, source.nativeID == sourceID else { throw NativeEditIssue(.invalidTarget, "Missing source Presentation identity.") }
			if sourceID == target {
				copy.keep([target])
			} else {
				try copy.assign(sourceID, to: target)
			}
		}
		try copy.bind(bindings)
		var value = try copy.remap(source, type: message)
		if let preset = NativePreset(kind: kind), let name = existing?.identity.corePath ?? edit.path {
			value = try preset.named(value, name: Path.normalized(name, kind: kind))
		}
		remapped.merge(copy.identities) { _, new in new }
		mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
		if let sourceID {
			remapped[sourceID] = target
		}
		let document = try existing?.verifiedDocument() ?? LoroDoc()
		let root = document.getMap(id: "root")
		switch edit.mode {
		case .create:
			try NativeContainerAccess.write(value, to: root, message: message)
		case .replace:
			let original = try NativeWorkspaceValue(root.getDeepValue()).object(at: "/root")
			let incoming = try value.object(at: "/root")
			for name in original.keys where incoming[name] == nil {
				try root.delete(key: name)
			}
			let changed = incoming.filter { original[$0.key] != $0.value }
			try NativeContainerAccess.write(.map(changed), to: root, message: message)
		case .merge:
			try appendContents(value, kind: kind, to: root)
		}
		if kind == "Presentation" {
			let result = try NativePresentationLayout(root: NativeWorkspaceValue(root.getDeepValue()))
			guard result.id == target else { throw NativeWriteError.conflict(target) }
			if case .merge = edit.mode, let existing {
				try result.refreshTimelineCaptions(in: root, previous: existing.presentationLayout())
			}
		} else if kind == "Theme" {
			guard let slides = root.get(key: "slides")?.asLoroMovableList(), slides.len() > 0 else {
				throw NativeEditIssue(.invalidTarget, "The Theme contains no editable templates.")
			}
		}
		if let existing {
			if let patch = try NativeLocalPatch.finish(document, stream: existing, workspaceID: original.workspaceID, referenceReadSet: nil) {
				put(key, patch.stream(replacing: existing))
			}
		} else if let path = edit.path {
			let path = try Path.normalized(path, kind: kind)
			try insert(.authored(document, id: target, kind: kind, path: path), after: edit.after)
		}
	}

	private func appendContents(_ value: NativeWorkspaceValue, kind: String, to root: LoroMap) throws {
		let fields = try value.object(at: "/root")
		func append(_ name: String, _ type: String, fields: [String: NativeWorkspaceValue], map: LoroMap) throws {
			let values = try fields.optional(name)?.array(at: name) ?? []
			guard !values.isEmpty else { return }
			guard let list = map.get(key: name)?.asLoroMovableList() else { throw NativeSemanticError.invalidValue(path: name, expected: "native list") }
			for entry in values {
				try NativeContainerAccess.write(entry, to: list.pushContainer(child: LoroMap()), message: type)
			}
		}
		if kind == "Effect" {
			try append("effects", "rv.data.Effect", fields: fields, map: root)
			return
		}
		if kind == "Theme" {
			try append("slides", "rv.data.Template.Slide", fields: fields, map: root)
			return
		}
		try NativeStructuralEditing.requireNativePlacements(root)
		let cues = try NativeContainerAccess.map(root, keys: ["cues"])
		for (key, cue) in try fields.required("cues", at: "").object(at: "/cues").sorted(by: { $0.key < $1.key }) {
			guard cues.get(key: key) == nil else { throw NativeSemanticError.duplicateIdentity(path: "/cues", identity: key) }
			try NativeContainerAccess.write(cue, to: cues.insertContainer(key: key, child: LoroMap()), message: "rv.data.Cue")
		}
		try append("arrangements", "rv.data.Presentation.Arrangement", fields: fields, map: root)
		if let timeline = fields.optional("timeline") {
			let content = try timeline.object(at: "/timeline")
			if let current = root.get(key: "timeline")?.asLoroMap() {
				try append("cues_v2", "rv.data.Presentation.Timeline.Cue", fields: content, map: current)
			} else {
				try NativeContainerAccess.write(timeline, to: root.insertContainer(key: "timeline", child: LoroMap()), message: "rv.data.Presentation.Timeline")
			}
		}
		guard let tree = root.get(key: "cue_group_placements")?.asLoroTree() else {
			throw NativeSemanticError.invalidValue(path: "/cue_group_placements", expected: "native placement tree")
		}
		tree.enableFractionalIndex(jitter: 0)
		let layout = try NativePresentationLayout(root: value)
		for node in layout.placements {
			let id = try tree.create(parent: .root)
			try NativeContainerAccess.write(node.metadata, to: tree.getMeta(target: id), message: "rv.data.Presentation.CueGroupPlacementNode")
			for child in node.children {
				let sub = try tree.create(parent: .node(id: id))
				try NativeContainerAccess.write(child.metadata, to: tree.getMeta(target: sub), message: "rv.data.Presentation.CueGroupPlacementNode")
			}
		}
	}
}
