import AppKit
import CryptoKit
import Foundation
import Loro

extension NativeWorkspaceSnapshot {
	/// Includes every scope and membership, even if a document is unavailable.
	public var revision: String {
		get throws {
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.sortedKeys]
			var hash = SHA256()
			try hash.update(data: encoder.encode(workspaceID))
			try hash.update(data: encoder.encode(metadata))
			if store != .baseline {
				try hash.update(data: encoder.encode(store))
			}
			for stream in streams {
				try hash.update(data: encoder.encode(stream.identity))
				try hash.update(data: encoder.encode(stream.storage))
				try hash.update(data: encoder.encode([stream.versionVector, stream.lastSharedVersionVector]))
			}
			return hash.finalize().map { String(format: "%02x", $0) }.joined()
		}
	}

	func replacing(_ patch: NativeLocalPatch) -> Self {
		var result = streams.compactMap { source in
			source.identity.key == patch.identity.key ? patch.stream(replacing: source) : source
		}
		if patch.mutation == .insert, let new = patch.stream(replacing: nil) {
			result.append(new)
		}
		return .init(root: root, workspaceID: workspaceID, metadata: metadata, streams: result, store: store)
	}
}

public struct NativeEditChange: Encodable, Sendable {
	public let path: String
	public let before: NativeEditValue?
	public let after: NativeEditValue?

	static func compare(_ before: NativeWorkspaceValue?, _ after: NativeWorkspaceValue?, path: String = "") -> [Self] {
		guard before != after else { return [] }
		switch (before, after) {
		case let (.map(old), .map(new)):
			let keys = Set(old.keys).union(new.keys).sorted()
			return keys.flatMap { compare(old[$0], new[$0], path: "\(path)/\(NativeSelector.escape($0))") }
		case let (.list(old), .list(new)):
			let left = old.compactMap(\.nativeID), right = new.compactMap(\.nativeID)
			if left.count == old.count, right.count == new.count, Set(left).count == left.count, Set(right).count == right.count {
				let previous = Dictionary(uniqueKeysWithValues: zip(left, old)), current = Dictionary(uniqueKeysWithValues: zip(right, new))
				var changes: [Self] = []
				if left != right {
					changes.append(.init(path: path + "/@order", before: .array(left.map { .string($0.uuidString) }), after: .array(right.map { .string($0.uuidString) })))
				}
				for id in left + right.filter({ previous[$0] == nil }) {
					changes += compare(previous[id], current[id], path: "\(path)/@\(id)")
				}
				return changes
			}
			return (0 ..< max(old.count, new.count)).flatMap { index in
				compare(index < old.count ? old[index] : nil, index < new.count ? new[index] : nil, path: "\(path)/#\(index)")
			}
		default: return [.init(path: path, before: before?.summary(at: path), after: after?.summary(at: path))]
		}
	}
}

enum NativeSelector {
	/// A Loro 1.13 cursor ends with a postcard-encoded fallback position.
	/// Normalize that hint to zero, leaving the container and operation ID
	/// intact. Verify the result through Loro before exposing the selector.
	static func occurrence(_ cursor: Cursor, at index: UInt32, document: LoroDoc) throws -> String {
		var value = index, hint = Data()
		repeat {
			let low = UInt8(value & 127)
			value >>= 7
			hint.append(value > 0 ? low | 128 : low)
		} while value > 0
		let bytes = cursor.encode()
		let stable = Data(bytes.dropLast(hint.count)) + Data([0])
		guard bytes.suffix(hint.count) == hint, let normalized = try? Cursor.decode(data: stable),
		      let position = try? document.getCursorPos(cursor: normalized), position.update == nil, position.current.pos == index
		else {
			throw NativeSemanticError.unsupportedNode(path: "/occurrences", kind: "unrecognized Loro cursor")
		}
		return "!" + stable.map { String(format: "%02x", $0) }.joined()
	}

	static func escape(_ string: String) -> String {
		string.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
	}
}

extension NativeWorkspaceValue {
	var nativeID: UUID? {
		guard case let .map(fields) = self else { return nil }
		if case let .string(raw)? = fields["uuid"] ?? fields["id"], let id = UUID(uuidString: raw) {
			return id
		}
		for name in ["meta", "element", "base_slide"] {
			if case let .map(nested)? = fields[name], case let .string(raw)? = nested["uuid"] {
				return UUID(uuidString: raw)
			}
		}
		return nil
	}

	func summary(at path: String) -> NativeEditValue {
		switch self {
		case .null: return .null
		case let .boolean(value): return .boolean(value)
		case let .integer(value): return .integer(value)
		case let .number(value): return .number(value)
		case let .string(value):
			if path.hasSuffix("/rtmp/key") || path.hasSuffix("/aircast/password") {
				return .object(["configured": .boolean(!value.isEmpty)])
			}
			return .string(value)
		case let .list(list): return .object(["count": .integer(Int64(list.count))])
		case let .map(map):
			var result: [String: NativeEditValue] = [:]
			if let id = nativeID {
				result["uuid"] = .string(id.uuidString)
			}
			if case let .string(name)? = map["name"] {
				result["name"] = .string(name)
			}
			result["fields"] = .array(map.keys.sorted().map(NativeEditValue.string))
			return .object(result)
		case let .binary(bytes):
			var result: [String: NativeEditValue] = ["bytes": .integer(Int64(bytes.count)), "sha256": .string(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())]
			if path.hasSuffix("/rtf_data"), let text = try? NativeRichText.read(bytes) {
				result["text"] = .string(text.string)
			}
			return .object(result)
		}
	}
}

public struct NativeEditWarning: Encodable, Sendable, Equatable {
	public enum Code: String, Encodable, Sendable { case messageTokenDisplay, gridSpacingRestore, croppedCornerPins, playlistTemplateActions, udpInterface, audioTestTone, unbindMainAudio }
	public let code: Code
	public let path: String
	public let message: String
}

public struct NativeOperationOutcome: Encodable, Sendable {
	public enum Status: String, Encodable, Sendable { case changed, unchanged, blocked, replayed }
	public let index: Int
	public let target: NativeStreamKey
	public let status: Status
	public let changes: [NativeEditChange]
	public let assigned: [String: UUID]
	public let remapped: [String: UUID]
	public let resources: [NativeFileChange]
	public let reused: [UUID]
	public let templates: [NativeTemplateApplication]
	public let warnings: [NativeEditWarning]

	init(index: Int, target: NativeStreamKey, status: Status, changes: [NativeEditChange], assigned: [String: UUID] = [:], remapped: [UUID: UUID] = [:], resources: [NativeFileChange] = [], reused: [UUID] = [], templates: [NativeTemplateApplication] = [], warnings: [NativeEditWarning] = []) {
		self.index = index
		self.target = target
		self.status = status
		self.changes = changes
		self.assigned = assigned
		self.resources = resources
		self.reused = reused
		self.templates = templates
		self.warnings = warnings
		self.remapped = Dictionary(uniqueKeysWithValues: remapped.map { ($0.key.uuidString, $0.value) })
	}
}

public struct NativeEditPreview: Encodable, Sendable {
	public let root: String
	public let workspaceID: UUID?
	public let cloudID: UUID?
	public let targetVersion: NativeEditingTarget?
	public let revision: String?
	public let canApply: Bool
	public let wouldChange: Bool
	public let operations: [NativeOperationOutcome]
	public let blockers: [NativeEditIssue]

	init(root: URL, workspaceID: UUID?, cloudID: UUID?, targetVersion: NativeEditingTarget?, revision: String?, operations: [NativeOperationOutcome], blockers: [NativeEditIssue]) {
		self.root = root.path
		self.workspaceID = workspaceID
		self.cloudID = cloudID
		self.targetVersion = targetVersion
		self.revision = revision
		self.operations = operations.sorted { $0.index < $1.index }
		self.blockers = blockers
		canApply = blockers.isEmpty
		wouldChange = operations.contains { $0.status == .changed }
	}
}

struct NativeBatchPreparation {
	var patches: [NativeLocalPatch] = []
	var files: [NativeFilePlan] = []
	var assetReadSet: NativeAssetReadSet?
	var outcomes: [NativeOperationOutcome] = []
	var issues: [NativeEditIssue] = []

	init(batch: NativeEditBatch, snapshot: NativeWorkspaceSnapshot, collectIssues: Bool, cloud: NativeCloudWorkspace? = nil, reportChanges: Bool = false) throws {
		issues = batch.issues
		if let blocker = snapshot.store.blocker() {
			issues.append(blocker)
		}
		if let id = batch.workspaceID, id != snapshot.workspaceID {
			issues.append(.init(.registration, "The requested local workspace ID does not match this root."))
		}
		if let revision = batch.revision, try snapshot.revision != revision {
			issues.append(.init(.conflict, "The workspace revision changed. Preview the batch again."))
		}
		if !collectIssues, !issues.isEmpty {
			throw NativeEditFailure(issues: issues)
		}
		let linked = Set(snapshot.streams.filter { ["Theme", "Macros", "Props", "ClearGroups"].contains($0.identity.kind) }.map(\.identity.key))
		if batch.operations.contains(where: { $0.edit.needsOrderedDraft || linked.contains($0.key) }) {
			try prepareOrdered(batch: batch, snapshot: snapshot, collectIssues: collectIssues, cloud: cloud, reportChanges: reportChanges)
			return
		}
		var order: [NativeStreamKey] = []
		var groups: [NativeStreamKey: [(Int, NativePresentationEdit)]] = [:]
		for (index, operation) in zip(batch.indices, batch.operations) {
			if groups[operation.key] == nil {
				order.append(operation.key)
			}
			groups[operation.key, default: []].append((index, operation.edit))
		}
		let sources = Dictionary(uniqueKeysWithValues: snapshot.streams.map { ($0.identity.key, $0) })
		/// Definitions must be visible to links and shared nodes to local state.
		func priority(_ key: NativeStreamKey) -> Int {
			if key.scope == .client {
				return 2
			}
			return sources[key]?.identity.kind == "Presentation" ? 0 : 1
		}
		var effective = snapshot
		var changes: [NativeStreamKey: NativeLocalPatch] = [:]
		for key in order.sorted(by: { priority($0) < priority($1) }) {
			let entries = groups[key] ?? []
			do {
				guard let source = sources[key] else { throw NativeSemanticError.missingReference(path: "/streams/\(key.scope)", identity: key.documentID.uuidString) }
				var document = try source.verifiedDocument()
				var completed: [NativePresentationEdit] = []
				for (index, edit) in entries {
					do {
						try Task.checkCancellation()
						let before = collectIssues || reportChanges ? try NativeWorkspaceValue(document.getDeepValue()) : nil
						try NativeLocalPatch.apply(edit, to: document, identity: source.identity, context: effective, targetVersion: batch.targetVersion)
						completed.append(edit)
						if let before {
							let changes = try NativeEditChange.compare(before, NativeWorkspaceValue(document.getDeepValue()))
							outcomes.append(.init(index: index, target: key, status: changes.isEmpty ? .unchanged : .changed, changes: changes))
						}
					} catch {
						guard collectIssues, !(error is CancellationError) else { throw error }
						issues.append(.init(error, operation: index))
						outcomes.append(.init(index: index, target: key, status: .blocked, changes: []))
						// A failed edit may have issued several Loro mutations before
						// failing. Resume diagnostics from successful instructions only.
						document = try source.verifiedDocument()
						for prior in completed {
							try NativeLocalPatch.apply(prior, to: document, identity: source.identity, context: effective, targetVersion: batch.targetVersion)
						}
					}
				}
				if let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: snapshot.workspaceID, referenceReadSet: snapshot.streams) {
					if let result = patch.stream(replacing: source) {
						try batch.targetVersion?.validate(result, replacing: source)
					}
					changes[key] = patch
					effective = effective.replacing(patch)
					try cloud?.verify(source)
				}
			} catch {
				guard collectIssues, !(error is CancellationError) else { throw error }
				for (index, _) in entries {
					issues.append(.init(error, operation: index))
					if !outcomes.contains(where: { $0.index == index }) {
						outcomes.append(.init(index: index, target: key, status: .blocked, changes: []))
					}
				}
			}
		}
		patches = order.compactMap { changes[$0] }
		for validate in [NativeArrangementDeletion.validate, NativePlaylistDeletion.validate] {
			do { _ = try validate(patches, snapshot) }
			catch {
				guard collectIssues else { throw error }
				issues.append(.init(.invalidReference, String(describing: error)))
			}
		}
		if batch.operations.contains(where: \.edit.needsReferenceGraph) {
			do { try NativeWorkspaceReferences.validate(before: snapshot, after: effective, changed: Set(changes.keys)) }
			catch {
				guard collectIssues, !(error is CancellationError) else { throw error }
				issues.append(.init(.invalidReference, String(describing: error)))
			}
		}
	}
}

extension NativeEditIssue {
	init(_ error: any Error, operation: Int? = nil) {
		let code: Code
		if let issue = error as? NativeEditIssue {
			self.init(issue.code, issue.message, operation: operation ?? issue.operation, path: issue.path)
			return
		}
		switch error {
		case NativeWriteError.activeWriters: code = .activeWriter
		case NativeWriteError.notRegisteredLocalWorkspace, NativeWriteError.cloudRegistrationMismatch: code = .registration
		case NativeWriteError.unconfirmedCloudDocument, NativeWriteError.invalidCloudImprint: code = .pendingSync
		case NativeWriteError.conflict, NativeWriteError.operationCollision: code = .conflict
		case NativeWorkspaceError.unsupportedSchema, NativeWorkspaceError.unsupportedStorage: code = .unknownSchema
		case NativeWorkspaceError.unavailableStream: code = .unavailableDependency
		case is NativeWorkspaceError, NativeWriteError.database: code = .unavailableStore
		case is NativeProjectionError, NativeSemanticError.unsupportedNode: code = .unclassified
		default: code = .invalidTarget
		}
		self.init(code, String(describing: error), operation: operation)
	}
}

public extension NativeLocalWorkspaceWriter {
	/// No writable SQLite handles, WAL initialization or receipts.
	static func preflight(_ batch: NativeEditBatch, in root: URL, registry: URL) -> NativeEditPreview {
		let root = root.resolvingSymlinksInPath()
		let local = batch.forLocalEditing
		var blockers: [NativeEditIssue] = []
		var registration: NativeWriteRegistration?
		do { try requireStoppedWriters() } catch { blockers.append(.init(error)) }
		do { registration = try .init(root: root, registry: registry) }
		catch { blockers.append(.init(.registration, String(describing: error))) }
		do { try batch.recheckInputs(registry: registry, checkRevision: false) } catch { blockers.append(.init(error)) }
		do {
			let snapshot = try NativeWorkspaceSnapshot.read(from: root)
			if let registration, registration.workspaceID != snapshot.workspaceID {
				blockers.append(.init(.registration, "Workspace identity changed while reading the selected root."))
			}
			if snapshot.store.access != .readOnly, batch.issues.isEmpty, batch.batchID != nil, let registration {
				do {
					let request = try NativeBatchRequest(batch, snapshot: snapshot, cloudID: registration.cloud?.id)
					if let replay = try request?.replay(in: snapshot) {
						return try .init(root: root, workspaceID: snapshot.workspaceID, cloudID: registration.cloud?.id, targetVersion: local.targetVersion, revision: snapshot.revision, operations: replay.operations, blockers: blockers)
					}
				} catch { blockers.append(.init(error)) }
			}
			let prepared = try NativeBatchPreparation(batch: local, snapshot: snapshot, collectIssues: true, cloud: registration?.cloud)
			return try .init(root: root, workspaceID: snapshot.workspaceID, cloudID: registration?.cloud?.id, targetVersion: local.targetVersion, revision: snapshot.revision, operations: prepared.outcomes, blockers: blockers + prepared.issues)
		} catch {
			return .init(root: root, workspaceID: registration?.workspaceID, cloudID: registration?.cloud?.id, targetVersion: local.targetVersion, revision: nil, operations: [], blockers: blockers + batch.issues + [.init(error)])
		}
	}
}
