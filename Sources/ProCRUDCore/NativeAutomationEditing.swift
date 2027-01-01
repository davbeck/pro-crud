import Foundation
import Loro

public enum NativeAutomationEdit: Codable, Sendable, Equatable {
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
	func shortcut(_ target: NativeShortcutTarget, context: NativeWorkspaceSnapshot, keyboard: NativeEditValue?, midi: NativeEditValue?) throws {
		let path = "/root/keymappings"
		guard identity.kind == "KeyMappings" else { throw NativeSemanticError.invalidValue(path: path, expected: "shared KeyMappings") }
		let map = try NativeContainerAccess.map(document.getMap(id: "root"), keys: ["keymappings"])
		let entries = try Value(map.getDeepValue()).object(at: path)
		let keys = try NativeKeyMappingProjection.indexed(entries, path: path)
		if keyboard == nil, midi == nil {
			guard let key = keys[target] else { return }
			let address = path + "/=" + NativeSelector.escape(key)
			try checkReplacement(resolve(address, as: "rv.data.KeyMapping"))
			try map.delete(key: key)
			return
		}
		let name = try target.name(in: context)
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
		if let key = keys[target] {
			// Update the original entry even if its fallback name has become
			// stale. A rename does not generate a second keyboard assignment.
			guard let stored = map.get(key: key)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "shortcut container") }
			try NativeSubgraph().update(changes, in: stored, type: "rv.data.KeyMapping")
		} else {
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
