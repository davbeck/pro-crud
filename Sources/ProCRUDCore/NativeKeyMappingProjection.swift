import Foundation

/// The shortcut editor indexes menu commands by their localization key.
/// Other shortcuts use both UUID and display name. After a native
/// rename, an earlier entry can survive alongside the active one.
public enum NativeShortcutTarget: Codable, Hashable, Sendable {
	case menu(String)
	case macro(UUID)
	case clearGroup(UUID)
	case prop(UUID)

	var tag: String {
		switch self {
		case .menu: "menu_item"
		case .macro: "macro_identifier"
		case .clearGroup: "clear_group_identifier"
		case .prop: "prop_identifier"
		}
	}

	var id: UUID? {
		switch self {
		case .menu: nil
		case let .macro(id), let .clearGroup(id), let .prop(id): id
		}
	}

	var category: String {
		let suffix = switch self {
		case .menu: "MENU_SUFFIX"
		case .macro: "MACRO"
		case .clearGroup: "CLEAR_GROUP"
		case .prop: "PROP"
		}
		return "KEYMAPPING_PREFERENCES_SECTION_HEADER_" + suffix + "_title"
	}

	func name(in snapshot: NativeWorkspaceSnapshot) throws -> String {
		let kind: String
		switch self {
		case let .menu(name):
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/menu", expected: "menu command identifier") }
			return name
		case .macro: kind = "Macros"
		case .clearGroup: kind = "ClearGroups"
		case .prop: kind = "Props"
		}
		guard let id, let source = snapshot.streams.first(where: { $0.identity.kind == kind && $0.identity.scope == .shared }) else {
			throw NativeSemanticError.missingReference(path: "/shortcut", identity: kind)
		}
		let type = switch self {
		case .macro: "rv.data.MacrosDocument.Macro"
		case .clearGroup: "rv.data.ClearGroupsDocument.ClearGroup"
		case .prop: "rv.data.Cue"
		case .menu: ""
		}
		let document = try source.verifiedDocument()
		var traversal = try NativeDocumentTraversal(identity: source.identity, document: document)
		var names: [String] = []
		try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
			guard node.message == type, node.id == id, case let .map(object) = node.value, case let .string(name) = object["name"] else { return }
			names.append(name)
		}
		guard names.count == 1, let name = names.first else { throw NativeSemanticError.missingReference(path: "/shortcut", identity: id.uuidString) }
		return name
	}

	func identification(name: String) -> NativeWorkspaceValue {
		let content: NativeWorkspaceValue = id.map { .map(["parameter_uuid": .string($0.uuidString), "parameter_name": .string(name)]) } ?? .string(name)
		return NativeContentFactory.union(tag, content)
	}
}

struct NativeKeyMappingProjection: Hashable {
	typealias Value = NativeWorkspaceValue
	let target: NativeShortcutTarget
	let name: String

	init(target: NativeShortcutTarget, name: String) {
		self.target = target
		self.name = name
	}

	init(_ value: Value, path: String) throws {
		let entry = try value.object(at: path)
		let selected = try entry.required("TargetIdentifier", at: path).tagged(at: path)
		if selected.tag == "menu_item" {
			name = try selected.value.text(at: path)
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: path, expected: "nonempty menu command") }
			target = .menu(name)
			return
		}
		let identifier = try selected.value.object(at: path)
		let id = try identifier.required("parameter_uuid", at: path).uuid(at: path)
		name = try identifier.required("parameter_name", at: path).text(at: path)
		switch selected.tag {
		case "macro_identifier": target = .macro(id)
		case "clear_group_identifier": target = .clearGroup(id)
		case "prop_identifier": target = .prop(id)
		default: throw NativeSemanticError.unsupportedNode(path: path, kind: "unmapped shortcut category " + selected.tag)
		}
	}

	private var identity: [String: String] {
		var key = ["category": target.category, "name": name]
		key["uuid"] = target.id?.uuidString
		return key
	}

	func key() throws -> String {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
		return try String(decoding: encoder.encode(identity), as: UTF8.self)
	}

	static func indexed(_ entries: [String: Value], path: String) throws -> [Self: String] {
		var index: [Self: String] = [:]
		for key in entries.keys.sorted() {
			let selected = try Self(entries.required(key, at: path), path: path + "/" + key)
			guard let actual = try? JSONDecoder().decode([String: String].self, from: Data(key.utf8)), actual == selected.identity else {
				throw NativeSemanticError.invalidValue(path: path + "/" + key, expected: "shortcut map key matching its TargetIdentifier")
			}
			guard index.updateValue(key, forKey: selected) == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: key) }
		}
		return index
	}

	static func entries(_ entries: [String: Value], path: String) throws -> [Value] {
		try indexed(entries, path: path).values.sorted().map { try entries.required($0, at: path) }
	}
}

extension NativeKeyMappingProjection {
	static func validateBindings(_ values: [String: Value]) throws {
		if let keyboard = values["keyboard"] {
			let fields = try keyboard.object(at: "/keyboard")
			let key = try fields.required("key_equivalent", at: "/keyboard").text(at: "/keyboard/key_equivalent")
			let flags = try fields.required("key_equivalent_modifier_flags", at: "/keyboard").array(at: "/keyboard").map { try $0.int(at: "/keyboard") }
			guard key.count <= 1, Set(flags).count == flags.count, key.isEmpty ? flags.isEmpty : true else {
				throw NativeSemanticError.invalidValue(path: "/keyboard", expected: "a single key and distinct modifier flags, or null to clear")
			}
		}
		if let midi = values["midi"] {
			let fields = try midi.object(at: "/midi")
			for (field, limit) in [("channel", 16), ("pitch", 127), ("velocity", 127)] {
				let n = try fields.required(field, at: "/midi").int(at: "/midi/" + field)
				guard (0 ... limit).contains(n) else { throw NativeSemanticError.invalidValue(path: "/midi/" + field, expected: "an integer in 0...\(limit)") }
			}
		}
	}
}
