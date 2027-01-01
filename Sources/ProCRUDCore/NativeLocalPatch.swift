import AppKit
import CryptoKit
import Foundation
import Loro
import ProPresenterProto

public enum NativePresentationEdit: Codable, Sendable, Equatable {
	case catalog(NativeCatalogEdit)
	case field(NativeFieldEdit)
	case presentationName(String)
	case notes(String)
	case copyrightTitle(String)
	case slideNotes(actionID: UUID, content: NativeSlideNotesContent)
	case slideText(actionID: UUID, elementID: UUID, content: NativeSlideTextContent)
	case moveCue(UUID, after: UUID)
	case transferCue(UUID, to: UUID, after: UUID?)
	case splitCueGroup(startingAt: UUID, newID: UUID, template: UUID, name: String)
	case cueGroupName(UUID, String)
	case arrangementGroups(UUID, [UUID])
	case arrangementName(UUID, String)
	case selectedArrangement(UUID?)
	case createArrangement(id: UUID, name: String, groups: [UUID], select: Bool)
	case duplicateArrangement(UUID, newID: UUID, name: String, select: Bool)
	case removeArrangement(UUID)
	case clearDocumentActionArrangement(UUID)
	case removeMediaAction(UUID)
	case playlist(NativePlaylistEdit)
	case playlistExpanded(UUID, Bool)
	case template(NativeTemplateEdit)
}

extension NativePresentationEdit {
	var needsReferenceGraph: Bool {
		if case .catalog = self {
			return true
		}
		if case .field = self {
			return true
		}
		return false
	}
}

public enum NativeSlideNotesContent: Codable, Sendable, Equatable {
	case text(String)
	case rtf(Data)

	func encoded(replacing original: Data) throws -> Data? {
		switch self {
		case let .rtf(data):
			_ = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
			return data == original ? nil : data
		case let .text(text):
			let existing = original.isEmpty ? NSAttributedString(string: "") : try NSAttributedString(data: original, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
			guard existing.string != text else { return nil }
			let attributes = existing.length > 0 ? existing.attributes(at: 0, effectiveRange: nil) : [.font: NSFont(name: "HelveticaNeue", size: 24) ?? NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.white]
			let replacement = NSAttributedString(string: text, attributes: attributes)
			return try replacement.data(from: NSRange(location: 0, length: replacement.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
		}
	}
}

/// Prepared operations on an imported native history, not a rebuilt JSON map.
/// Preparing a patch never writes SQLite or requires a running application.
public struct NativeLocalPatch: Sendable {
	public enum Mutation: Sendable, Equatable {
		case update, unchanged, insert, relocate(to: String), remove

		var operationKind: String {
			switch self {
			case .update, .unchanged: "patch"
			case .insert: "publish-ready-document"
			case .relocate: "move-document"
			case .remove: "remove-document"
			}
		}
	}

	public internal(set) var mutation: Mutation = .update
	public internal(set) var operationID: UUID
	public let workspaceID: UUID?
	public let identity: NativeWorkspaceStream.Identity
	public let originalSnapshot: Data
	public let originalVersionVector: Data
	public let snapshot: Data
	public let versionVector: Data
	public let update: Data
	public let payloadFingerprint: Data
	public let sha256: Data
	public let timestampMilliseconds: Int64
	let referenceReadSet: [NativeWorkspaceStream]?
	var needsReferenceGraph = false

	static func unchanged(stream: NativeWorkspaceStream, workspaceID: UUID, operationID: UUID) throws -> Self {
		guard let snapshot = stream.snapshot, let vector = stream.versionVector else { throw NativeWorkspaceError.unavailableStream(stream.identity.documentID.uuidString) }
		return .init(mutation: .unchanged, operationID: operationID, workspaceID: workspaceID, identity: stream.identity,
		             originalSnapshot: snapshot, originalVersionVector: vector, snapshot: snapshot, versionVector: vector,
		             update: Data(), payloadFingerprint: Data(SHA256.hash(data: Data())), sha256: Data(SHA256.hash(data: snapshot)),
		             timestampMilliseconds: Int64(Date().timeIntervalSince1970 * 1000), referenceReadSet: nil)
	}

	public static func prepare(stream: NativeWorkspaceStream, edit: NativePresentationEdit, operationID: UUID = UUID(), date: Date = Date()) throws -> Self? {
		try prepare(stream: stream, edits: [edit], operationID: operationID, date: date)
	}

	public static func prepare(stream: NativeWorkspaceStream, edits: [NativePresentationEdit], operationID: UUID = UUID(), date: Date = Date(), context: NativeWorkspaceSnapshot? = nil) throws -> Self? {
		try prepare(stream: stream, edits: edits, operationID: operationID, date: date, context: context, referenceReadSet: context?.streams)
	}

	static func prepare(stream: NativeWorkspaceStream, edits: [NativePresentationEdit], operationID: UUID = UUID(), date: Date = Date(), context: NativeWorkspaceSnapshot?, referenceReadSet: [NativeWorkspaceStream]?) throws -> Self? {
		let document = try stream.verifiedDocument()
		for edit in edits {
			try apply(edit, to: document, identity: stream.identity, context: context)
		}
		var patch = try finish(document, stream: stream, operationID: operationID, date: date, workspaceID: context?.workspaceID, referenceReadSet: referenceReadSet)
		patch?.needsReferenceGraph = edits.contains(where: \.needsReferenceGraph)
		return patch
	}

	static func apply(_ edit: NativePresentationEdit, to document: LoroDoc, identity: NativeWorkspaceStream.Identity, context: NativeWorkspaceSnapshot?) throws {
		if case .catalog = edit {
			throw NativeSemanticError.invalidValue(path: "/operations", expected: "workspace-level preparation for catalog edits")
		}
		if case let .field(change) = edit {
			return try NativeFieldEditing.apply(change, document: document, identity: identity)
		}
		if case let .playlistExpanded(node, expanded) = edit {
			try NativePlaylistEditing.setExpanded(expanded, node: node, document: document, identity: identity, context: context)
			return
		}
		guard identity.scope == .shared else { throw NativeSemanticError.invalidValue(path: identity.documentID.uuidString, expected: "shared native document stream") }
		switch edit {
		case let .playlist(edit): try NativePlaylistEditing.apply(edit, document: document, identity: identity, context: context)
		case let .template(edit): try NativeTemplateEditing.apply(edit, document: document, identity: identity)
		default:
			guard identity.kind == "Presentation" else { throw NativeSemanticError.invalidValue(path: identity.documentID.uuidString, expected: "Presentation operation on a shared Presentation") }
			let value = try NativeWorkspaceValue(document.getDeepValue())
			let root = try value.object(at: "/").required("root", at: "/")
			let layout = try NativePresentationLayout(root: root)
			guard layout.id == identity.documentID else { throw NativeSemanticError.invalidValue(path: "/root/uuid", expected: "matching stream identity") }
			try apply(edit, document: document, identity: identity, value: value, layout: layout)
		}
	}

	static func finish(_ document: LoroDoc, stream: NativeWorkspaceStream, operationID: UUID = UUID(), date: Date = Date(), workspaceID: UUID?, referenceReadSet: [NativeWorkspaceStream]?) throws -> Self? {
		guard let original = stream.snapshot, let vector = stream.versionVector else { throw NativeWorkspaceError.unavailableStream(stream.identity.documentID.uuidString) }
		let originalVersion = try VersionVector.decode(bytes: vector)
		let timestamp = Int64(date.timeIntervalSince1970 * 1000)
		guard timestamp >= 0 else { throw NativeSemanticError.invalidValue(path: "/commit/timestamp", expected: "nonnegative timestamp") }
		document.commitWith(options: .init(origin: "pro-crud", immediateRenew: true, timestamp: timestamp / 1000, commitMsg: nil))
		guard !document.oplogVv().eq(other: originalVersion) else { return nil }
		let update = try document.exportUpdates(vv: originalVersion)
		let snapshot = try document.exportSnapshot()
		// ProPresenter validates the encoded state vector of a freshly imported
		// snapshot byte for byte. The equivalent oplog vector can use a different
		// map iteration order, so it is not a substitute for this stored value.
		let stored = LoroDoc()
		_ = try stored.import(bytes: snapshot)
		let version = stored.stateVv().encode()
		return .init(operationID: operationID, workspaceID: workspaceID, identity: stream.identity, originalSnapshot: original, originalVersionVector: vector,
		             snapshot: snapshot, versionVector: version, update: update, payloadFingerprint: Data(SHA256.hash(data: update)),
		             sha256: Data(SHA256.hash(data: snapshot)), timestampMilliseconds: timestamp,
		             referenceReadSet: referenceReadSet)
	}

	private static func apply(_ edit: NativePresentationEdit, document: LoroDoc, identity: NativeWorkspaceStream.Identity, value: NativeWorkspaceValue, layout: NativePresentationLayout) throws {
		let root = document.getMap(id: "root")
		switch edit {
		case .catalog, .field, .playlist, .playlistExpanded, .template: preconditionFailure("Document operations are dispatched before Presentation operations")
		case let .presentationName(name):
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/root/name", expected: "nonempty presentation name") }
			try root.insert(key: "name", v: name)
		case let .notes(notes): try root.insert(key: "notes", v: notes)
		case let .copyrightTitle(title):
			guard let ccli = root.get(key: "ccli")?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: "/root/ccli", expected: "existing native CCLI map") }
			try ccli.insert(key: "song_title", v: title)
		case let .slideNotes(actionID, content):
			let presentation = try NativeProtobufProjection.read(identity: identity, source: value).presentation()
			let matches = presentation.cues.flatMap { cue in cue.actions.enumerated().compactMap { index, action in UUID(uuidString: action.uuid.string) == actionID ? (cue.uuid.string, index, action) : nil } }
			guard matches.count == 1, let (cueID, index, action) = matches.first, action.type == .presentationSlide, case .presentation? = action.slide.slide else {
				throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)", expected: "one Presentation slide action")
			}
			guard let rtf = try content.encoded(replacing: action.slide.presentation.notes.rtfData) else { return }
			guard let cues = root.get(key: "cues")?.asLoroMap(), let cue = cues.get(key: cueID)?.asLoroMap(),
			      let actions = cue.get(key: "actions")?.asLoroMovableList(), let storedAction = actions.get(index: UInt32(index))?.asLoroMap()
			else { throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)", expected: "native cue map and movable action list") }
			var slide = storedAction
			for key in ["ActionTypeData", "slide", "Slide", "presentation"] {
				guard let child = slide.get(key: key)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)/\(key)", expected: "native map") }
				slide = child
			}
			let notes: LoroMap
			if let existing = slide.get(key: "notes") {
				guard let map = existing.asLoroMap() else { throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)/notes", expected: "native notes map") }
				notes = map
			} else {
				notes = try slide.insertContainer(key: "notes", child: LoroMap())
			}
			try notes.insert(key: "rtf_data", v: LoroValue.binary(value: rtf))
		case let .slideText(actionID, elementID, content):
			try NativeTextEditing.apply(content, actionID: actionID, elementID: elementID, root: root, identity: identity, value: value)
		case let .cueGroupName(groupID, name):
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/cue_group_placements/\(groupID)/name", expected: "nonempty group name") }
			guard let group = layout.groups.first(where: { $0.id == groupID }) else { throw NativeSemanticError.missingReference(path: "/cue_group_placements", identity: groupID.uuidString) }
			guard group.name != name else { return }
			try NativeStructuralEditing.rename(group: group, to: name, root: root)
		case let .splitCueGroup(cueID, newID, templateID, name):
			try NativeGroupCreation.split(startingAt: cueID, newID: newID, templateID: templateID, name: name, layout: layout, root: root)
		case let .arrangementGroups(arrangementID, groups):
			guard let index = layout.arrangements.firstIndex(where: { $0.id == arrangementID }) else { throw NativeSemanticError.missingReference(path: "/arrangements", identity: arrangementID.uuidString) }
			for id in groups where !layout.groups.contains(where: { $0.id == id }) {
				throw NativeSemanticError.missingReference(path: "/arrangements/\(arrangementID)", identity: id.uuidString)
			}
			let original = layout.arrangements[index].groupIDs
			guard original != groups else { return }
			try NativeStructuralEditing.setGroups(groups, replacing: original, at: index, root: root)
		case let .createArrangement(id, name, groups, select):
			try NativeStructuralEditing.createArrangement(id: id, name: name, groups: groups, select: select, layout: layout, root: root)
		case let .duplicateArrangement(sourceID, newID, name, select):
			guard sourceID != newID else { throw NativeSemanticError.duplicateIdentity(path: "/arrangements", identity: newID.uuidString) }
			guard let index = layout.arrangements.firstIndex(where: { $0.id == sourceID }) else { throw NativeSemanticError.missingReference(path: "/arrangements", identity: sourceID.uuidString) }
			let arrangement = try value.object(at: "/").required("root", at: "/").object(at: "/root").required("arrangements", at: "/root").array(at: "/root/arrangements")[index].object(at: "/arrangements/\(sourceID)")
			guard Set(arrangement.keys) == ["uuid", "name", "group_identifiers_v2"] else { throw NativeSemanticError.unsupportedNode(path: "/arrangements/\(sourceID)", kind: "unqualified arrangement fields in duplication") }
			let identifiers = try arrangement.required("group_identifiers_v2", at: "/arrangement").array(at: "/arrangement/group_identifiers_v2").map { try $0.text(at: "/arrangement/group_identifiers_v2") }
			try NativeStructuralEditing.createArrangement(id: newID, name: name, groups: layout.arrangements[index].groupIDs, identifiers: identifiers, select: select, layout: layout, root: root)
		case let .clearDocumentActionArrangement(actionID):
			let presentation = try NativeProtobufProjection.read(identity: identity, source: value).presentation()
			let matches = presentation.cues.flatMap { cue in cue.actions.enumerated().compactMap { index, action in UUID(uuidString: action.uuid.string) == actionID ? (cue.uuid.string, index, action) : nil } }
			guard matches.count == 1, let (cueID, index, action) = matches.first, action.type == .presentationDocument, case .presentationDocument? = action.actionTypeData else {
				throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)", expected: "one Presentation document action")
			}
			guard action.presentationDocument.hasSelectedArrangement, !action.presentationDocument.selectedArrangement.string.isEmpty else { return }
			guard let cues = root.get(key: "cues")?.asLoroMap(), let cue = cues.get(key: cueID)?.asLoroMap(),
			      let actions = cue.get(key: "actions")?.asLoroMovableList(), let stored = actions.get(index: UInt32(index))?.asLoroMap(),
			      let properties = stored.get(key: "ActionTypeData")?.asLoroMap()?.get(key: "presentation_document")?.asLoroMap()
			else { throw NativeSemanticError.invalidValue(path: "/actions/\(actionID)/presentation_document", expected: "native document-action maps") }
			try properties.insert(key: "selected_arrangement", v: LoroValue.null)
		case let .removeMediaAction(actionID):
			let presentation = try NativeProtobufProjection.read(identity: identity, source: value).presentation()
			try NativeMediaActionEditing.remove(actionID, presentation: presentation, root: root)
		case let .removeArrangement(arrangementID):
			guard let index = layout.arrangements.firstIndex(where: { $0.id == arrangementID }) else { throw NativeSemanticError.missingReference(path: "/arrangements", identity: arrangementID.uuidString) }
			_ = try NativeProtobufProjection.read(identity: identity, source: value).presentation()
			guard let arrangements = root.get(key: "arrangements")?.asLoroMovableList() else { throw NativeSemanticError.invalidValue(path: "/arrangements", expected: "native movable arrangement list") }
			try arrangements.delete(pos: UInt32(index), len: 1)
			if layout.selectedArrangementID == arrangementID {
				try root.insert(key: "selected_arrangement", v: LoroValue.null)
			}
		case let .arrangementName(arrangementID, name):
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/arrangements/\(arrangementID)/name", expected: "nonempty arrangement name") }
			guard let index = layout.arrangements.firstIndex(where: { $0.id == arrangementID }) else { throw NativeSemanticError.missingReference(path: "/arrangements", identity: arrangementID.uuidString) }
			guard layout.arrangements[index].name != name else { return }
			guard let arrangements = root.get(key: "arrangements")?.asLoroMovableList(), let arrangement = arrangements.get(index: UInt32(index))?.asLoroMap() else {
				throw NativeSemanticError.invalidValue(path: "/arrangements/\(arrangementID)", expected: "native movable arrangement list and map")
			}
			try arrangement.insert(key: "name", v: name)
		case let .selectedArrangement(arrangementID):
			let index = layout.arrangements.firstIndex { $0.id == arrangementID }
			if let arrangementID, index == nil {
				throw NativeSemanticError.missingReference(path: "/arrangements", identity: arrangementID.uuidString)
			}
			guard layout.selectedArrangementID != arrangementID else { return }
			let selected: LoroValue
			if let index {
				guard let arrangements = root.get(key: "arrangements")?.asLoroMovableList(),
				      let arrangement = arrangements.get(index: UInt32(index))?.asLoroMap(),
				      case let .string(uuid)? = arrangement.get(key: "uuid")?.asValue()
				else { throw NativeSemanticError.invalidValue(path: "/arrangements[\(index)]/uuid", expected: "native arrangement UUID string") }
				selected = .string(value: uuid)
			} else {
				selected = .null
			}
			try root.insert(key: "selected_arrangement", v: selected)
		case let .transferCue(cueID, to: groupID, after: anchorID):
			try NativeStructuralEditing.transfer(cue: cueID, to: groupID, after: anchorID, layout: layout, root: root) {
				// Removing an emptied group also removes its arrangement references.
				// Unknown native fields must be qualified before that deletion.
				_ = try NativeProtobufProjection.read(identity: identity, source: value).presentation()
			}
		case let .moveCue(cueID, after: anchorID):
			try NativeStructuralEditing.requireNativePlacements(root)
			let nodes = layout.placements.flatMap(\.children)
			func node(_ id: UUID) throws -> NativePlacementNode {
				guard let node = try nodes.first(where: { try $0.metadata.object(at: "/placement").required("uuid", at: "/placement").uuid(at: "/placement/uuid") == id }) else {
					throw NativeSemanticError.missingReference(path: "/cue_group_placements", identity: id.uuidString)
				}
				return node
			}
			let source = try node(cueID)
			let anchor = try node(anchorID)
			guard source.parentID == anchor.parentID else { throw NativeSemanticError.invalidValue(path: "/cue_group_placements", expected: "cue and anchor in the same group") }
			if cueID == anchorID || source.index == anchor.index + 1 {
				return
			}
			guard let tree = root.get(key: "cue_group_placements")?.asLoroTree() else { throw NativeSemanticError.invalidValue(path: "/cue_group_placements", expected: "native Loro tree") }
			tree.enableFractionalIndex(jitter: 0)
			try tree.movAfter(target: NativeStructuralEditing.treeID(source.nodeID), after: NativeStructuralEditing.treeID(anchor.nodeID))
		}
	}
}
