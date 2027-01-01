import Foundation
import Loro

public enum NativeCompletionDestination: String, Codable, Sendable, CaseIterable {
	case none, next, random, cue, first
	var code: Int64 {
		switch self {
		case .none: 0
		case .next: 1
		case .random: 2
		case .cue: 3
		case .first: 4
		}
	}
}

public enum NativeCompletionTrigger: String, Codable, Sendable, CaseIterable {
	case first, last, action, time
	var code: Int64 {
		switch self {
		case .first: 0
		case .last: 1
		case .action: 2
		case .time: 3
		}
	}
}

public enum NativeAutomationEdit: Codable, Sendable, Equatable {
	case completion(path: String, destination: NativeCompletionDestination, cue: UUID?, trigger: NativeCompletionTrigger, action: UUID?, time: Double?)
	case occurrence(event: UUID, seconds: Int64, timeZone: String, edit: NativeOccurrenceEdit)
	case shortcut(target: NativeShortcutTarget, keyboard: NativeEditValue?, midi: NativeEditValue?)
	case removeShortcut(NativeShortcutTarget)
	case hotKey(path: String, letter: String?)
}

extension NativeWorkspaceDraft {
	mutating func automation(_ edit: NativeAutomationEdit, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		let context = current
		guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared definition") }
		var copied: NativeIdentityCopy?
		try mutate(key) { document in
			let editor = NativeObjectEditor(document: document, identity: identity)
			switch edit {
			case let .completion(path, destination, cue, trigger, action, time):
				try editor.completion(path, destination: destination, cue: cue, trigger: trigger, action: action, time: time)
			case let .occurrence(event, seconds, zone, change): copied = try editor.calendar(event: event, at: seconds, timeZone: zone, edit: change)
			case let .shortcut(target, keyboard, midi):
				guard keyboard != nil || midi != nil else { throw NativeEditIssue(.manifest, "Provide keyboard or midi, or null to clear one binding.") }
				try editor.shortcut(target, context: context, keyboard: keyboard, midi: midi)
			case let .removeShortcut(target):
				try editor.shortcut(target, context: context, keyboard: nil, midi: nil)
			case let .hotKey(path, letter):
				try editor.hotKey(path, letter: letter)
			}
		}
		if let copied {
			remapped = copied.identities
			mediaOccurrences.formUnion(copied.occurrences.compactMap { copied.identities[$0] })
			assigned["event"] = copied.namespace
		}
	}
}

extension NativeObjectEditor {
	func shortcut(_ target: NativeShortcutTarget, context: NativeWorkspaceSnapshot, keyboard: NativeEditValue?, midi: NativeEditValue?, renaming previous: String? = nil) throws {
		let path = "/root/keymappings"
		guard identity.kind == "KeyMappings" else { throw NativeSemanticError.invalidValue(path: path, expected: "shared KeyMappings") }
		let map = try NativeContainerAccess.map(document.getMap(id: "root"), keys: ["keymappings"])
		let entries = try Value(map.getDeepValue()).object(at: path)
		let keys = try NativeKeyMappingProjection.indexed(entries, path: path)
		let aliases = keys.filter { $0.key.target == target }
		func remove(_ key: String) throws {
			let address = path + "/=" + NativeSelector.escape(key)
			try checkReplacement(resolve(address, as: "rv.data.KeyMapping"))
			try map.delete(key: key)
		}
		if keyboard == nil, midi == nil, previous == nil {
			for key in aliases.values.sorted() {
				try remove(key)
			}
			return
		}
		let oldKey = previous.flatMap { aliases[.init(target: target, name: $0)] }
		if previous != nil && oldKey == nil {
			return
		}
		let name = try target.name(in: context)
		let active = NativeKeyMappingProjection(target: target, name: name)
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		var changes: [String: Value] = [:]
		if let keyboard {
			let empty: NativeEditValue = .object(["key_equivalent": .string("")])
			changes["keyboard"] = try builder.message(keyboard == .null ? empty : keyboard, type: "rv.data.KeyMapping.ComputerKeyboard", path: "/keyboard")
		}
		if let midi {
			let empty: NativeEditValue = .object(["channel": .integer(0), "pitch": .integer(0), "velocity": .integer(0)])
			changes["midi"] = try builder.message(midi == .null ? empty : midi, type: "rv.data.KeyMapping.MIDIKeyboard", path: "/midi")
		}
		try NativeKeyMappingProjection.validateBindings(changes)
		if let key = aliases[active] {
			if let oldKey, oldKey != key {
				throw NativeSemanticError.duplicateIdentity(path: path, identity: key)
			}
			guard let stored = map.get(key: key)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "shortcut container") }
			try NativeSubgraph().update(changes, in: stored, type: "rv.data.KeyMapping")
		} else {
			// On the next explicit assignment, a single stale binding can
			// be migrated without guessing between multiple former names.
			if let key = oldKey ?? (aliases.count == 1 ? aliases.values.first : nil) {
				let existing = try entries.required(key, at: path).object(at: path)
				try remove(key)
				changes = existing.merging(changes) { _, new in new }
			}
			changes["TargetIdentifier"] = target.identification(name: name)
			if changes["keyboard"] == nil {
				changes["keyboard"] = .map(["key_equivalent": .string(""), "key_equivalent_modifier_flags": .list([])])
			}
			if changes["midi"] == nil {
				changes["midi"] = .map(["channel": .integer(0), "pitch": .integer(0), "velocity": .integer(0)])
			}
			let entry = Value.map(changes)
			let key = try NativeKeyMappingProjection(entry, path: path).key()
			try NativeContainerAccess.write(entry, to: map.insertContainer(key: key, child: LoroMap()), message: "rv.data.KeyMapping")
		}
	}

	func completion(_ path: String, destination: NativeCompletionDestination, cue: UUID?, trigger: NativeCompletionTrigger, action: UUID?, time: Double?) throws {
		let target = try resolve(path, as: "rv.data.Cue")
		guard (destination == .cue) == (cue != nil), (trigger == .action) == (action != nil), (trigger == .time) == (time != nil),
		      time.map({ $0.isFinite && $0 >= 0 }) != false, let map = try target.slot(in: document).map, let fields = try target.value?.object(at: path)
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a single cue and matching completion parameters")
		}
		if let action {
			let actions = try fields.required("actions", at: path).array(at: path)
			guard actions.contains(where: { $0.nativeID == action }) else { throw NativeSemanticError.missingReference(path: path + "/actions", identity: action.uuidString) }
		}
		try NativeSubgraph().update(["completion_target_type": .integer(destination.code), "completion_action_type": .integer(trigger.code), "completion_target_uuid": cue.map(NativeContentFactory.id) ?? .null, "completion_action_uuid": action.map(NativeContentFactory.id) ?? .null, "completion_time": .number(time ?? 0)], in: map, type: "rv.data.Cue")
	}

	func hotKey(_ path: String, letter: String?) throws {
		let node = try resolve(path, as: "rv.data.Cue", "rv.data.Group", "rv.data.Presentation.CueGroupPlacementNode.GroupNode")
		guard !node.collection, let type = node.message, let map = try node.slot(in: document).map else { throw NativeSemanticError.invalidValue(path: path, expected: "cue or group") }
		let code: Int64
		if let letter {
			guard letter.utf8.count == 1, let byte = letter.uppercased().utf8.first, (65 ... 90).contains(byte) else { throw NativeSemanticError.invalidValue(path: "/letter", expected: "A through Z or null to clear") }
			code = Int64(byte) - 64
		} else {
			code = 0
		}
		let key = type == "rv.data.Group" ? "hotKey" : "hot_key"
		try NativeSubgraph().update([key: .map(["code": .integer(code)])], in: map, type: type)
	}
}

extension NativeWorkspaceDraft {
	mutating func refreshShortcut(from source: NativeWorkspaceStream, path: String, name: String) throws {
		guard ["Macros", "Props", "ClearGroups"].contains(source.identity.kind), let mappings = current.streams.first(where: { $0.identity.kind == "KeyMappings" && $0.identity.scope == .shared }) else { return }
		let definition = try NativeDocumentTraversal.resolve(String(path.dropLast("/name".count)), in: source.verifiedDocument(), identity: source.identity)
		guard let id = definition.id, let old = definition.name, old != name else { return }
		let target: NativeShortcutTarget
		switch definition.message {
		case "rv.data.MacrosDocument.Macro": target = .macro(id)
		case "rv.data.Cue": target = .prop(id)
		case "rv.data.ClearGroupsDocument.ClearGroup": target = .clearGroup(id)
		default: return
		}
		let snapshot = current
		try mutate(mappings.identity.key) { document in
			try NativeObjectEditor(document: document, identity: mappings.identity).shortcut(target, context: snapshot, keyboard: nil, midi: nil, renaming: old)
		}
	}
}
