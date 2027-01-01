import CryptoKit
import Foundation
import Loro

extension NativeWorkspaceStream.Identity {
	var nativeMessage: String? {
		NativeRoot.message(kind: kind, scope: scope)
	}
}

enum NativeRoot {
	static let kinds = ["Calendar", "Ccli", "ClearGroups", "CommunicationDevices", "Effect", "Groups", "KeyMappings", "Labels", "LibraryData", "Macros", "Messages", "PlaylistAudio", "PlaylistLibrary", "PlaylistMedia", "PlaylistTemplates", "Presentation", "Props", "Stage", "TestPatterns", "Theme", "Timers", "Transition", "Workspace"]

	static func message(kind: String, scope: NativeWorkspaceStream.Scope) -> String? {
		switch (kind, scope) {
		case ("Presentation", .shared): "rv.data.Presentation"
		case ("Theme", .shared): "rv.data.Template.Document"
		case ("PlaylistLibrary", .shared), ("PlaylistMedia", .shared), ("PlaylistAudio", .shared): "rv.data.PlaylistDocument"
		default: NativeConfigurationAdapter.message(kind: kind, scope: scope)
		}
	}
}

/// Physical steps are private to the verified snapshot. Public selectors use
/// UUIDs, native keyed-map keys and Loro occurrence identities.
enum NativeStorageStep {
	case key(String)
	case index(UInt32)
	case node(String)
}

enum NativeStorageSlot {
	case root(LoroMap)
	case field(LoroMap, String)
	case item(LoroMovableList, UInt32)
	case packed(LoroMap, String, [NativeStorageStep])
	case packedItem(LoroMovableList, UInt32, [NativeStorageStep])

	var stored: ValueOrContainer? {
		switch self {
		case let .field(map, key): map.get(key: key)
		case let .item(list, index): list.get(index: index)
		default: nil
		}
	}

	var map: LoroMap? {
		if case let .root(map) = self {
			return map
		}
		return stored?.asLoroMap()
	}

	static func resolve(_ steps: [NativeStorageStep], in doc: LoroDoc, path: String) throws -> Self {
		var slot: Self = .root(doc.getMap(id: "root"))
		for (index, step) in steps.enumerated() {
			let packed: Bool
			switch slot.stored?.asValue() {
			case .map?, .list?: packed = true
			default: packed = false
			}
			if packed {
				let rest = Array(steps[index...])
				switch slot {
				case let .field(owner, key): return .packed(owner, key, rest)
				case let .item(owner, index): return .packedItem(owner, index, rest)
				default: break
				}
			}
			switch step {
			case let .key(key):
				guard let map = slot.map else { throw NativeSemanticError.invalidValue(path: path, expected: "native \(key) owner map") }
				slot = .field(map, key)
			case let .index(offset):
				guard let list = slot.stored?.asLoroMovableList(), offset < list.len() else { throw NativeSemanticError.invalidValue(path: path, expected: "existing movable-list occurrence") }
				slot = .item(list, offset)
			case let .node(raw):
				guard let tree = slot.stored?.asLoroTree() else { throw NativeSemanticError.invalidValue(path: path, expected: "native placement tree") }
				slot = try .root(tree.getMeta(target: NativeStructuralEditing.treeID(raw)))
			}
		}
		return slot
	}
}

struct NativeNode {
	typealias Field = ProtobufSchema.FieldDescriptor

	let path: String
	let route: [NativeStorageStep]
	let parent: String?
	let owner: String
	let field: Field?
	let message: String?
	let oneof: Int?
	let collection: Bool
	let index: Int?
	let mapKey: String?
	let value: NativeWorkspaceValue?
	let readOnly: String?

	var id: UUID? {
		value?.nativeID
	}

	var name: String? {
		guard case let .map(fields) = value else { return nil }
		for key in ["name", "title", "text", "user_description"] {
			if case let .string(name) = fields[key] {
				return name
			}
		}
		if case let .map(kind) = fields["Kind"], case let .map(group) = kind["group"], case let .string(name) = group["name"] {
			return name
		}
		if case let .map(element) = fields["element"], case let .string(name) = element["name"] {
			return name
		}
		return nil
	}

	var type: String {
		if let message {
			return message
		}
		if let oneof {
			return "\(owner).oneof[\(oneof)]"
		}
		if let field {
			return field.typeName ?? String(describing: field.type)
		}
		return owner
	}

	func slot(in document: LoroDoc) throws -> NativeStorageSlot {
		try .resolve(route, in: document, path: path)
	}
}

/// Walk the native schema directly. A tree is exposed by semantic node UUID
/// with its real parent and resolved order. No interchange projection is used.
struct NativeDocumentTraversal {
	let identity: NativeWorkspaceStream.Identity
	let schema: ProtobufSchema
	let document: LoroDoc?
	let only: String?
	let includeAbsent: Bool
	let targetVersion: NativeEditingTarget?
	var unknown: [NativeProjectionIssue] = []
	/// Only for offline comparison of complete dumps. A positional key is
	/// never exposed to a writer or returned by target discovery.
	private let comparingDumps: Bool

	init(identity: NativeWorkspaceStream.Identity, document: LoroDoc? = nil, only: String? = nil, includeAbsent: Bool = false, comparingDumps: Bool = false, targetVersion: NativeEditingTarget? = nil) throws {
		self.identity = identity
		schema = try .nativeWorkspace()
		self.document = document
		self.only = only
		self.includeAbsent = includeAbsent
		self.targetVersion = targetVersion
		self.comparingDumps = document == nil && comparingDumps
	}

	static func resolve(_ path: String, in document: LoroDoc, identity: NativeWorkspaceStream.Identity) throws -> NativeNode {
		var traversal = try Self(identity: identity, document: document, only: path, includeAbsent: true)
		var result: NativeNode?
		try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
			guard node.path == path else { return }
			guard result == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: "native selector") }
			result = node
		}
		guard let result else { throw NativeSemanticError.missingReference(path: path, identity: "native selector in \(identity.documentID) scope \(identity.scope.rawValue)") }
		return result
	}

	mutating func visit(_ source: NativeWorkspaceValue, _ body: (NativeNode) throws -> Void) throws {
		guard let message = identity.nativeMessage else { throw NativeSemanticError.unsupportedNode(path: "/streams", kind: "\(identity.kind) scope \(identity.scope.rawValue)") }
		let maps = try source.object(at: "/")
		for key in maps.keys.sorted() where key != "root" {
			unknown.append(.init(path: "/\(key)", message: "Unknown native root."))
		}
		let value = try maps.required("root", at: "/")
		let node = NativeNode(path: "/root", route: [], parent: nil, owner: message, field: nil, message: message, oneof: nil, collection: false, index: nil, mapKey: nil, value: value, readOnly: nil)
		try walk(node, body)
	}

	private func selected(_ path: String) -> Bool {
		guard let only else { return true }
		return only == path || only.hasPrefix(path + "/")
	}

	private mutating func walk(_ node: NativeNode, _ body: (NativeNode) throws -> Void) throws {
		try body(node)
		guard node.path != only, let value = node.value, value != .null else { return }
		if node.collection, let field = node.field {
			try entries(node, value: value, field: field, body)
			return
		}
		guard node.message != "rv.data.UUID", let type = node.message ?? (node.oneof == nil ? nil : node.owner) else { return }
		let descriptor = try schema.message(named: type)
		let fields = try value.object(at: node.path)
		var names = Set<String>()
		if let oneof = node.oneof {
			names.insert("__tag")
			if case let .string(tag) = fields["__tag"] {
				guard let member = descriptor.fieldsByName[tag], member.oneof == oneof, fields[tag] != nil else {
					unknown.append(.init(path: node.path, message: "Unknown or absent oneof member \(tag) in \(type)."))
					return
				}
				names.insert(tag)
				try child(node, name: tag, field: member, value: fields[tag], body)
			}
		} else {
			for field in descriptor.fields where field.oneof == nil {
				names.insert(field.protoName)
				let value = fields[field.protoName]
				if value != nil || (includeAbsent && !field.isExcludedFromNativeStorage) {
					try child(node, name: field.protoName, field: field, value: value, body)
				}
			}
			for (index, name) in descriptor.oneofNames.enumerated() {
				names.insert(name)
				let path = node.path + "/" + name
				guard selected(path), fields[name] != nil || includeAbsent else { continue }
				let reason = node.readOnly ?? NativeEditPolicy.restriction(owner: type, key: name, value: node.value)
				try walk(.init(path: path, route: node.route + [.key(name)], parent: node.path, owner: type, field: nil, message: nil, oneof: index, collection: false, index: nil, mapKey: nil, value: fields[name], readOnly: reason), body)
			}
		}
		for key in fields.keys.sorted() where !names.contains(key) {
			if key == "value_array_migration_version" {
				continue
			}
			if type == "rv.data.ProPresenterWorkspace", key.hasPrefix("bundled_theme_rollout_sequence__version_"), UInt32(key.dropFirst("bundled_theme_rollout_sequence__version_".count)) != nil {
				continue
			}
			unknown.append(.init(path: node.path + "/" + NativeSelector.escape(key), message: "Unmapped native field in \(type)."))
		}
	}

	private mutating func child(_ node: NativeNode, name: String, field: NativeNode.Field, value: NativeWorkspaceValue?, _ body: (NativeNode) throws -> Void) throws {
		let path = node.path + "/" + name
		guard selected(path) else { return }
		let owner = node.message ?? node.owner
		let unavailable = targetVersion.flatMap { target -> String? in
			guard !target.supports(owner, name) else { return nil }
			return "Unavailable in ProPresenter \(target.rawValue)."
		}
		guard unavailable == nil || value != nil else { return }
		// A connected item owns a local child. Its payload can be edited
		// independently, while the service record and wrapper remain protected.
		let restriction = unavailable ?? NativeEditPolicy.childRestriction(owner: owner, name: name, mapKey: node.mapKey == nil ? nil : node.field?.nativeMapKey, field: field, value: node.value, parent: node.readOnly)
		try walk(.init(path: path, route: node.route + [.key(name)], parent: node.path, owner: owner, field: field,
		               message: field.isMessage ? field.typeName : nil, oneof: nil, collection: field.isRepeated, index: nil, mapKey: nil, value: value, readOnly: restriction), body)
	}

	private mutating func entries(_ node: NativeNode, value: NativeWorkspaceValue, field: NativeNode.Field, _ body: (NativeNode) throws -> Void) throws {
		func entry(_ value: NativeWorkspaceValue, selector: String, step: NativeStorageStep, parent: String, index: Int?, key: String? = nil) -> NativeNode {
			let restriction = node.readOnly ?? NativeEditPolicy.entryRestriction(field.typeName, value: value)
			return .init(path: node.path + "/" + selector, route: node.route + [step], parent: parent, owner: node.owner, field: field, message: node.message, oneof: nil, collection: false, index: index, mapKey: key, value: value, readOnly: restriction)
		}
		if field.isNativeTree {
			var queue = try NativePlacementNode.read(value, path: node.path).reversed().map { ($0, node.path) }
			while let (placement, parent) = queue.popLast() {
				guard let id = placement.metadata.nativeID else { throw NativeSemanticError.invalidValue(path: node.path, expected: "tree metadata UUID") }
				let child = entry(placement.metadata, selector: "@\(id)", step: .node(placement.nodeID), parent: parent, index: placement.index)
				queue.append(contentsOf: placement.children.reversed().map { ($0, child.path) })
				if selected(child.path) {
					try walk(child, body)
				}
			}
		} else if case let .map(map) = value, field.nativeMapKey != nil {
			for key in map.keys.sorted() {
				guard let nested = map[key] else { continue }
				let selector = UUID(uuidString: key).map { "@\($0)" } ?? "=" + NativeSelector.escape(key)
				let child = entry(nested, selector: selector, step: .key(key), parent: node.path, index: nil, key: key)
				if selected(child.path) {
					try walk(child, body)
				}
			}
		} else {
			let array = try value.array(at: node.path)
			// A Look has one assignment per screen. Allow older occurrence
			// selectors as well as addressing a newly authored row by screen.
			let useScreen = node.message == "rv.data.ProAudienceLook.ProScreenLook" && only?.hasPrefix(node.path + "/!") != true
			// Repeated cue triggers use Loro occurrence selectors. Timed actions
			// also accept their own UUID, including within the creating batch.
			let timedAction = node.message == "rv.data.Presentation.Timeline.Cue" && only?.hasPrefix(node.path + "/!") != true
			func identifier(_ value: NativeWorkspaceValue) -> UUID? {
				if timedAction, case let .map(fields) = value, case let .map(trigger) = fields["trigger_info"] {
					return trigger["action"]?.nativeID
				}
				if useScreen, case let .map(fields) = value {
					return try? fields["pro_screen_uuid"]?.uuid(at: node.path)
				}
				return value.nativeID
			}
			let counts = Dictionary(grouping: array.compactMap(identifier), by: { $0 }).mapValues(\.count)
			let list = try document.flatMap { try node.slot(in: $0).stored?.asLoroMovableList() }
			var occurrences: [String: Int] = [:]
			for (index, value) in array.enumerated() {
				let selector: String
				if let id = identifier(value), counts[id] == 1 {
					selector = "@\(id)"
				} else if comparingDumps {
					selector = "#\(index)"
				} else if list == nil, field.isAtomicList(in: schema) {
					// Atomic arrays have no per-element Loro operation IDs. Identify
					// the typed value and its occurrence amongst equal values.
					let encoder = JSONEncoder()
					encoder.outputFormatting = [.sortedKeys]
					let digest = try SHA256.hash(data: encoder.encode(value)).map { String(format: "%02x", $0) }.joined()
					selector = "~\(digest).\(occurrences[digest, default: 0])"
					occurrences[digest, default: 0] += 1
				} else if let list, case let .normal(peer, counter, _)? = list.get(index: UInt32(index))?.asLoroMap()?.id() {
					selector = "!\(counter)@\(peer)"
				} else if let list, let document, let cursor = list.getCursor(pos: UInt32(index), side: .middle) {
					selector = try NativeSelector.occurrence(cursor, at: UInt32(index), document: document)
				} else {
					throw NativeSemanticError.invalidValue(path: node.path, expected: "stable native occurrence identity")
				}
				let child = entry(value, selector: selector, step: .index(UInt32(index)), parent: node.path, index: index)
				if selected(child.path) {
					try walk(child, body)
				}
			}
		}
	}
}

public struct NativeWorkspaceTargets: Encodable, Sendable {
	public struct Target: Encodable, Sendable {
		public let path: String
		public let parent: String?
		public let index: Int?
		public let id: UUID?
		public let name: String?
		public let type: String
		public let collection: Bool
		public let present: Bool
		public let value: NativeEditValue?
		public let operations: [String]
		public let restriction: String?
	}

	public struct Document: Encodable, Sendable {
		public let identity: NativeWorkspaceStream.Identity
		public let targets: [Target]
		public let checkpoint: String?
		public let issues: [NativeProjectionIssue]
	}

	public let workspaceID: UUID
	public let revision: String
	public let documents: [Document]
	public let targetVersion: NativeEditingTarget?

	public init(snapshot: NativeWorkspaceSnapshot, streamID: UUID? = nil, scope: NativeWorkspaceStream.Scope? = nil, fields: Bool = false, operation: NativeEditCommand? = nil, message: String? = nil, targetVersion: NativeEditingTarget? = nil) throws {
		self.targetVersion = targetVersion
		workspaceID = snapshot.workspaceID
		revision = try snapshot.revision
		let streams = snapshot.streams.filter { (streamID == nil || $0.identity.documentID == streamID) && (scope == nil || $0.identity.scope == scope) }
		if streams.isEmpty, let streamID {
			throw NativeSemanticError.missingReference(path: "/streams", identity: streamID.uuidString)
		}
		let selectedType = message.map { $0.hasPrefix("rv.data.") ? $0 : "rv.data." + $0 }
		if let selectedType {
			_ = try ProtobufSchema.nativeWorkspace().message(named: selectedType)
		}
		let filtered = operation != nil || selectedType != nil
		documents = streams.compactMap { stream in
			var targets: [Target] = []
			do {
				let document = try stream.verifiedDocument()
				var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document, includeAbsent: fields || filtered, targetVersion: targetVersion)
				try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
					if let selectedType, node.message != selectedType {
						return
					}
					let include = fields || filtered || node.path == "/root" || node.id != nil || node.index != nil || node.mapKey != nil || node.collection
					guard include || (node.message != nil && node.message != "rv.data.UUID") else { return }
					let operations = NativeTargetCommands.operations(node, in: stream.identity)
					if let operation, !operations.contains(operation.rawValue) {
						return
					}
					guard include || !operations.isEmpty else { return }
					targets.append(.init(path: node.path, parent: node.parent, index: node.index, id: node.id, name: node.name, type: node.type, collection: node.collection,
					                     present: node.value != nil, value: fields && !node.collection && node.message == nil && node.oneof == nil ? node.value?.summary(at: node.path) : nil,
					                     operations: operations, restriction: node.readOnly))
				}
				if filtered && targets.isEmpty && traversal.unknown.isEmpty {
					return nil
				}
				return Document(identity: stream.identity, targets: targets, checkpoint: document.stateFrontiers().encode().base64EncodedString(), issues: traversal.unknown)
			} catch {
				return Document(identity: stream.identity, targets: targets, checkpoint: nil, issues: [.init(path: "/root", message: String(describing: error))])
			}
		}
	}
}
