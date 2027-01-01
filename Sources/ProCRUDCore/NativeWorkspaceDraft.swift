import CryptoKit
import Foundation
import Loro

/// An ordered batch can change catalog membership between instructions.
/// Keep an immutable source and a copy-on-write draft. A failed instruction
/// cannot expose any of its dependent changes to later diagnostics.
struct NativeWorkspaceDraft {
	let original: NativeWorkspaceSnapshot
	let targetVersion: NativeEditingTarget?
	private(set) var current: NativeWorkspaceSnapshot
	private(set) var touched: [NativeStreamKey] = []
	var assigned: [String: UUID] = [:]
	var remapped: [UUID: UUID] = [:]
	var resourcesReused = Set<UUID>()
	var templates: [NativeTemplateApplication] = []
	var warnings: [NativeEditWarning] = []
	var files: [NativeFilePlan] = []
	var mediaOccurrences = Set<UUID>()
	var resourceChanges: [NativeFileChange] = []

	init(_ snapshot: NativeWorkspaceSnapshot, targetVersion: NativeEditingTarget? = nil) {
		self.targetVersion = targetVersion
		original = snapshot
		current = snapshot
	}

	func stream(_ key: NativeStreamKey) throws -> NativeWorkspaceStream {
		guard let stream = current.streams.first(where: { $0.identity.key == key }) else {
			throw NativeSemanticError.missingReference(path: "/streams/\(key.scope)", identity: key.documentID.uuidString)
		}
		return stream
	}

	mutating func put(_ key: NativeStreamKey, _ value: NativeWorkspaceStream?) {
		var streams = current.streams
		if let index = streams.firstIndex(where: { $0.identity.key == key }) {
			if let value {
				streams[index] = value
			} else {
				streams.remove(at: index)
			}
		} else if let value {
			streams.append(value)
		}
		if !touched.contains(key) {
			touched.append(key)
		}
		current = .init(root: current.root, workspaceID: current.workspaceID, metadata: current.metadata, streams: streams, store: current.store)
	}

	mutating func mutate(_ key: NativeStreamKey, _ body: (LoroDoc) throws -> Void) throws {
		let source = try stream(key)
		let document = try source.verifiedDocument()
		try body(document)
		if let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
			put(key, patch.stream(replacing: source))
		}
	}

	mutating func apply(_ operation: NativePresentationOperation) throws {
		assigned.removeAll()
		templates.removeAll()
		warnings.removeAll()
		remapped.removeAll()
		resourcesReused.removeAll()
		resourceChanges.removeAll()
		let before = current.streams.first { $0.identity.key == operation.key }
		switch operation.edit {
		case let .reflow(edit): try reflow(edit, key: operation.key)
		case let .design(edit): try design(edit, key: operation.key)
		case let .playlistContent(edit): try playlistContent(edit, key: operation.key)
		case let .automation(edit): try automation(edit, key: operation.key)
		case let .action(edit): try action(edit, key: operation.key)
		case let .entry(edit): try entry(edit, key: operation.key)
		case let .field(.duplicate(path, id, after)):
			guard let separator = path.lastIndex(of: "/") else { throw NativeSemanticError.invalidValue(path: path, expected: "list entry path") }
			try entry(.transfer(.copy(id: id, bindings: [:]), source: nil, path: path, to: String(path[..<separator]), after: after), key: operation.key, duplicate: true)
		case let .output(edit): try output(edit, key: operation.key)
		case let .message(edit): try message(edit, key: operation.key)
		case let .input(edit): try input(edit, key: operation.key)
		case let .copyright(edit): try copyright(edit, key: operation.key)
		case let .recording(edit): try recording(edit, key: operation.key)
		case let .device(edit): try device(edit, key: operation.key)
		case let .digitalAudio(edit): try digitalAudio(edit, key: operation.key)
		case let .preset(edit): try preset(edit, key: operation.key)
		case let .playback(edit): try playback(edit, key: operation.key)
		case let .timeline(edit): try timeline(edit, key: operation.key)
		case let .presentationSettings(edit): try presentationSettings(edit, key: operation.key)
		case let .slide(edit):
			let source = try stream(operation.key)
			let context = current
			var result = NativeSlideEditor.Result()
			try mutate(operation.key) { document in
				let editor = try NativeSlideEditor(editor: .init(document: document, identity: source.identity), path: edit.path)
				result = try editor.apply(edit.change, context: context)
			}
			remapped = result.remapped
			assigned = result.assigned
			mediaOccurrences.formUnion(result.media)
		case let .resource(edit): try resource(edit, key: operation.key)
		case let .transfer(edit): try transfer(edit, key: operation.key)
		case let .structure(edit):
			let source = try stream(operation.key)
			let document = try source.verifiedDocument()
			var editor = try NativeCueEditing(document: document, identity: source.identity)
			try editor.apply(edit)
			remapped = editor.remapped
			assigned = editor.assigned
			if let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
				put(operation.key, patch.stream(replacing: source))
			}
		case let .catalog(edit):
			guard operation.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared collection or catalog") }
			try catalog(edit, key: operation.key)
		default:
			let context = current
			let source = try stream(operation.key)
			try mutate(operation.key) { [targetVersion] doc in try NativeLocalPatch.apply(operation.edit, to: doc, identity: source.identity, context: context, targetVersion: targetVersion) }
		}
		if let before, let after = current.streams.first(where: { $0.identity.key == operation.key }) {
			if before.identity.kind == "Theme" {
				try refreshTemplateLinks(from: before, to: after)
			} else if case let .field(.set(path, .string(name))) = operation.edit, path.hasSuffix("/name"), before.versionVector != after.versionVector {
				try refreshShortcut(from: before, path: path, name: name)
			} else if case let .entry(.replace(path, .object(fields))) = operation.edit, let name = fields["name"]?.string, before.versionVector != after.versionVector {
				try refreshShortcut(from: before, path: path + "/name", name: name)
			}
		}
	}

	func outcome(index: Int, target: NativeStreamKey, since previous: NativeWorkspaceSnapshot) throws -> NativeOperationOutcome {
		let before = Dictionary(uniqueKeysWithValues: previous.streams.map { ($0.identity.key, $0) })
		let after = Dictionary(uniqueKeysWithValues: current.streams.map { ($0.identity.key, $0) })
		var changes: [NativeEditChange] = []
		for key in touched {
			let old = before[key], new = after[key]
			let prefix = key == target ? "" : "/streams/\(key.documentID)/\(key.scope)"
			if old?.identity.corePath != new?.identity.corePath {
				changes.append(.init(path: prefix + "/corePath", before: old?.identity.corePath.map(NativeEditValue.string), after: new?.identity.corePath.map(NativeEditValue.string)))
			}
			if old?.versionVector != new?.versionVector {
				changes += try NativeEditChange.compare(old?.decodedValue(), new?.decodedValue(), path: prefix)
			}
		}
		return .init(index: index, target: target, status: changes.isEmpty && resourceChanges.allSatisfy { $0.disposition == .reuse } ? .unchanged : .changed, changes: changes, assigned: assigned, remapped: remapped, resources: resourceChanges, reused: resourcesReused.sorted { $0.uuidString < $1.uuidString }, templates: templates, warnings: warnings)
	}

	func patches() throws -> [NativeLocalPatch] {
		let before = Dictionary(uniqueKeysWithValues: original.streams.map { ($0.identity.key, $0) })
		let after = Dictionary(uniqueKeysWithValues: current.streams.map { ($0.identity.key, $0) })
		return try touched.compactMap { key in
			try NativeLocalPatch.transition(from: before[key], to: after[key], workspace: original)
		}
	}
}

extension NativeLocalPatch {
	func stream(replacing original: NativeWorkspaceStream?) -> NativeWorkspaceStream? {
		guard mutation != .remove else { return nil }
		var identity = identity
		if case let .relocate(path) = mutation {
			identity.corePath = path
		}
		identity.byteCount = Int64(snapshot.count)
		identity.sha256 = sha256.map { String(format: "%02x", $0) }.joined()
		identity.updatedAtMilliseconds = timestampMilliseconds
		return .init(identity: identity, snapshot: snapshot, versionVector: versionVector, lastSharedVersionVector: original?.lastSharedVersionVector)
	}

	static func transition(from before: NativeWorkspaceStream?, to after: NativeWorkspaceStream?, workspace: NativeWorkspaceSnapshot) throws -> Self? {
		guard let identity = (before ?? after)?.identity else { return nil }
		let mutation: Mutation
		switch (before, after) {
		case (nil, .some): mutation = .insert
		case (.some, nil): mutation = .remove
		case let (old?, new?):
			if let path = new.identity.corePath, path != old.identity.corePath {
				mutation = .relocate(to: path)
			} else if old.versionVector != new.versionVector {
				mutation = .update
			} else {
				return nil
			}
		default: return nil
		}
		guard let snapshot = (after ?? before)?.snapshot, let vector = (after ?? before)?.versionVector else {
			throw NativeWorkspaceError.unavailableStream(identity.documentID.uuidString)
		}
		let update: Data
		if let after {
			let document = try after.verifiedDocument()
			let original = try before?.verifiedDocument().oplogVv() ?? LoroDoc().oplogVv()
			guard document.oplogVv().includesVv(other: original) else { throw NativeWriteError.conflict(identity.documentID) }
			update = try document.exportUpdates(vv: original)
		} else {
			_ = try before?.verifiedDocument()
			update = Data()
		}
		var payload = update
		if mutation != .update {
			payload.append(Data(mutation.operationKind.utf8))
			payload.append(Data((after?.identity.corePath ?? before?.identity.corePath ?? "").utf8))
			payload.append(vector)
			payload.append(Data(identity.kind.utf8))
			payload.append(Data(SHA256.hash(data: snapshot)))
		}
		return .init(mutation: mutation, operationID: UUID(), workspaceID: workspace.workspaceID, identity: identity,
		             originalSnapshot: before?.snapshot ?? Data(), originalVersionVector: before?.versionVector ?? Data(),
		             snapshot: snapshot, versionVector: vector, update: update, payloadFingerprint: Data(SHA256.hash(data: payload)),
		             sha256: Data(SHA256.hash(data: snapshot)), timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000),
		             referenceReadSet: workspace.streams, needsReferenceGraph: true)
	}
}

extension NativeWorkspaceStream {
	static func authored(_ document: LoroDoc, id: UUID, kind: String, path: String?, scope: Scope = .shared) throws -> Self {
		document.commitWith(options: .init(origin: "pro-crud", immediateRenew: true, timestamp: Int64(Date().timeIntervalSince1970), commitMsg: nil))
		let data = try document.exportSnapshot()
		let stored = LoroDoc()
		let status = try stored.import(bytes: data)
		guard status.pending?.isEmpty != false else { throw NativeWorkspaceError.incompleteLoroImport(id.uuidString) }
		let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
		return Self(identity: .init(documentID: id, scope: scope, kind: kind, corePath: path, availability: .available,
		                            byteCount: Int64(data.count), sha256: hash, updatedAtMilliseconds: Int64(Date().timeIntervalSince1970 * 1000)),
		            snapshot: data, versionVector: stored.stateVv().encode(), lastSharedVersionVector: nil)
	}
}

extension NativeBatchPreparation {
	mutating func prepareOrdered(batch: NativeEditBatch, snapshot: NativeWorkspaceSnapshot, collectIssues: Bool, cloud: NativeCloudWorkspace?, reportChanges: Bool) throws {
		var draft = NativeWorkspaceDraft(snapshot, targetVersion: batch.targetVersion)
		for (index, operation) in zip(batch.indices, batch.operations) {
			do {
				try Task.checkCancellation()
				var next = draft
				try next.apply(operation)
				if let target = batch.targetVersion, !target.supportsAllKnownFields {
					for key in next.touched {
						guard let result = next.current.streams.first(where: { $0.identity.key == key }) else { continue }
						try target.validate(result, replacing: draft.current.streams.first { $0.identity.key == key })
					}
				}
				if collectIssues || reportChanges {
					try outcomes.append(next.outcome(index: index, target: operation.key, since: draft.current))
				}
				draft = next
			} catch {
				guard collectIssues, !(error is CancellationError) else { throw error }
				issues.append(.init(error, operation: index))
				outcomes.append(.init(index: index, target: operation.key, status: .blocked, changes: []))
			}
		}
		patches = try draft.patches()
		if snapshot.store.access == .existingRows, let blocker = snapshot.store.blocker(for: patches) {
			guard collectIssues else { throw NativeEditFailure(issues: [blocker]) }
			issues.append(blocker)
		}
		files = draft.files
		if patches.isEmpty, files.contains(where: { $0.change.disposition != .reuse }), let key = batch.operations.first?.key {
			try patches.append(.unchanged(stream: draft.stream(key), workspaceID: snapshot.workspaceID, operationID: batch.batchID ?? UUID()))
		}
		for patch in patches {
			do {
				if let source = snapshot.streams.first(where: { $0.identity.key == patch.identity.key }) {
					try cloud?.verify(source)
				} else {
					try cloud?.verifyNew(patch.identity)
				}
			} catch {
				guard collectIssues else { throw error }
				issues.append(.init(error))
			}
		}
		for validate in [NativeArrangementDeletion.validate, NativePlaylistDeletion.validate] {
			do { _ = try validate(patches, snapshot) }
			catch {
				guard collectIssues, !(error is CancellationError) else { throw error }
				issues.append(.init(.invalidReference, String(describing: error)))
			}
		}
		do {
			try NativeWorkspaceReferences.validate(before: snapshot, after: draft.current, changed: Set(patches.map(\.identity.key)))
		} catch {
			guard collectIssues, !(error is CancellationError) else { throw error }
			issues.append(.init(.invalidReference, String(describing: error)))
		}
		do { assetReadSet = try draft.validateResources() }
		catch {
			guard collectIssues, !(error is CancellationError) else { throw error }
			issues.append(.init(error))
		}
	}
}
