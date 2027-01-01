import Foundation
import Loro

public enum NativeTimelineEdit: Codable, Sendable, Equatable {
	case settings(duration: Double?, loop: Bool?, timecode: Bool?, offset: Double?)
	case cue(_ id: UUID, at: Double, after: String?)
	case slideShow(seconds: Double?)
	case event(path: String, at: Double?, name: String?, cue: UUID?)
}

extension NativeWorkspaceDraft {
	mutating func timeline(_ edit: NativeTimelineEdit, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		guard identity.kind == "Presentation", key.scope == .shared else {
			throw NativeSemanticError.invalidValue(path: "/stream", expected: "shared Presentation")
		}
		try mutate(key) { document in
			let editor = NativeObjectEditor(document: document, identity: identity)
			let path = "/root/timeline"
			switch edit {
			case let .settings(duration, loop, timecode, offset):
				var changes: [String: NativeWorkspaceValue] = [:]
				if let duration {
					guard duration.isFinite, duration > 0 else { throw NativeSemanticError.invalidValue(path: path + "/duration", expected: "positive timeline duration") }
					changes["duration"] = .number(duration)
				}
				if let loop {
					changes["loop"] = .boolean(loop)
				}
				if let timecode {
					changes["timecode_enable"] = .boolean(timecode)
				}
				if let offset {
					changes["timecode_offset"] = try NativeObjectEditor.timelineTime(offset, at: path + "/timecode_offset")
				}
				guard !changes.isEmpty else { throw NativeEditIssue(.manifest, "Provide duration, loop, timecode or offset.") }
				try editor.update(changes, at: editor.resolve(path, as: "rv.data.Presentation.Timeline"))
			case let .slideShow(seconds):
				let field = "/root/SlideShow"
				let change: NativeFieldEdit
				if let seconds {
					guard seconds.isFinite, seconds > 0 else { throw NativeSemanticError.invalidValue(path: field, expected: "a positive duration or null") }
					change = .set(path: field, value: .object(["slide_show_duration": .number(seconds)]))
				} else {
					change = .reset(path: field)
				}
				try NativeFieldEditing.apply(change, document: document, identity: identity)
			case let .cue(id, time, after):
				try editor.addTimelineEvent(.unionCue(id), time: time, name: editor.cueCaption(id), after: after)
			case let .event(selector, time, name, cue):
				let node = try editor.resolve(selector, as: "rv.data.Presentation.Timeline.Cue")
				guard !node.collection, let item = try node.value?.object(at: selector) else { throw NativeSemanticError.invalidValue(path: selector, expected: "one timeline occurrence") }
				var changes: [String: NativeWorkspaceValue] = [:]
				if let time {
					changes["trigger_time"] = try NativeObjectEditor.timelineTime(time, at: selector)
				}
				let kind = try item.required("trigger_info", at: selector).tagged(at: selector).tag
				if let name {
					guard kind == "action" else { throw NativeSemanticError.invalidValue(path: selector, expected: "an action event to rename, as slide captions follow Master order") }
					changes["name"] = .string(name)
				}
				if let cue {
					guard kind == "cue_id" else {
						throw NativeSemanticError.invalidValue(path: selector, expected: "a cue event to retarget")
					}
					changes["trigger_info"] = .unionCue(cue)
					changes["name"] = try .string(editor.cueCaption(cue))
				}
				guard !changes.isEmpty else { throw NativeEditIssue(.manifest, "Provide time, name or cue.") }
				try editor.update(changes, at: node)
			}
		}
	}
}

private extension NativeWorkspaceValue {
	static func unionCue(_ id: UUID) -> Self {
		NativeContentFactory.union("cue_id", .string(id.uuidString))
	}
}

extension NativeObjectEditor {
	func cueCaption(_ cue: UUID) throws -> String {
		let layout = try NativePresentationLayout(root: Value(document.getMap(id: "root").getDeepValue()))
		guard let index = try layout.orderedCueIDs().firstIndex(of: cue) else {
			throw NativeSemanticError.missingReference(path: "/root/timeline/cues_v2", identity: cue.uuidString)
		}
		return "Cue \(index + 1)"
	}

	static func timelineTime(_ seconds: Double, at path: String) throws -> Value {
		guard seconds.isFinite, seconds >= 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "nonnegative seconds") }
		return .number(seconds)
	}

	func addTimelineEvent(_ trigger: Value, time: Double, name: String, after: String?) throws {
		let path = "/root/timeline/cues_v2"
		let row = try Value.map(["name": .string(name), "trigger_time": Self.timelineTime(time, at: path), "trigger_info": trigger])
		try insert(row, in: resolve(path, as: "rv.data.Presentation.Timeline.Cue"), after: after)
	}
}

extension NativePresentationLayout {
	/// The timeline stores one caption per trigger. Timed actions have their
	/// own names. Slide captions come from the referenced cue's Master index.
	func refreshTimelineCaptions(in root: LoroMap, previous: NativePresentationLayout) throws {
		guard let events = root.get(key: "timeline")?.asLoroMap()?.get(key: "cues_v2")?.asLoroMovableList(), events.len() > 0 else { return }
		let order = try orderedCueIDs()
		let before = try previous.orderedCueIDs()
		let names = Dictionary(uniqueKeysWithValues: order.enumerated().compactMap { index, id -> (UUID, String)? in
			if before.indices.contains(index), before[index] == id {
				return nil
			}
			return (id, "Cue \(index + 1)")
		})
		for index in 0 ..< events.len() {
			guard let event = events.get(index: index)?.asLoroMap(),
			      let trigger = event.get(key: "trigger_info")?.asLoroMap(),
			      case let .string(raw) = trigger.get(key: "cue_id")?.asValue(), let id = UUID(uuidString: raw), let caption = names[id],
			      event.get(key: "name")?.asValue() != .string(value: caption) else { continue }
			try event.insert(key: "name", v: caption)
		}
	}
}
