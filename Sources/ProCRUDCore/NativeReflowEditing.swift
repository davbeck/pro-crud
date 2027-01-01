import AppKit
import Foundation
import Loro

public struct NativeTextSlot: Codable, Sendable, Equatable {
	public let cue: UUID
	public let action: UUID
	public let element: UUID
	public init(cue: UUID, action: UUID, element: UUID) {
		self.cue = cue
		self.action = action
		self.element = element
	}

	var slide: String {
		"/root/cues/@\(cue)/actions/@\(action)/ActionTypeData/slide/Slide/presentation/base_slide"
	}

	func richText(_ editor: NativeObjectEditor, range: Range<Int>? = nil) throws -> NativeRichText {
		try NativeRichText(owner: .init(editor: editor, path: slide), id: element, range: range)
	}
}

public enum NativeReflowEdit: Codable, Sendable, Equatable {
	case split(NativeTextSlot, breaks: [Int], nextCues: [UUID], trimBreaks: Bool, copyActions: Bool, copyNotes: Bool)
	case join(NativeTextSlot, additional: [NativeTextSlot], separator: String, removeCues: Bool, unlinkTimeline: Bool)
}

extension NativeWorkspaceDraft {
	mutating func reflow(_ edit: NativeReflowEdit, key: NativeStreamKey) throws {
		let source = try stream(key)
		let document = try source.verifiedDocument()
		let editor = NativeObjectEditor(document: document, identity: source.identity)
		let layout = try NativeCueEditing(document: document, identity: source.identity).layout
		switch edit {
		case let .split(slot, breaks, next, trim, copyActions, copyNotes):
			let original = try slot.richText(editor)
			let text = original.original.string as NSString
			guard !breaks.isEmpty, Set(breaks).count == breaks.count, breaks == breaks.sorted(),
			      breaks.allSatisfy({ $0 > 0 && $0 < text.length }), next.count == breaks.count,
			      Set(next).count == next.count, let raw = layout.cues[slot.cue],
			      layout.master.contains(where: { $0.id == slot.cue }) || layout.groups.contains(where: { $0.cueIDs.contains(slot.cue) })
			else {
				throw NativeSemanticError.invalidValue(path: "/breaks", expected: "ascending UTF-16 offsets within a placed cue and one fresh cue ID per break")
			}
			let group = layout.groups.first { $0.cueIDs.contains(slot.cue) }?.id
			let limits = [0] + breaks + [text.length]
			var previous = slot.cue
			for i in 0 ... breaks.count {
				let start = limits[i]
				var end = limits[i + 1]
				if trim, i < breaks.count, end > start, text.character(at: end - 1) == 10 || text.character(at: end - 1) == 13 {
					if text.character(at: end - 1) == 10, end - 2 >= start, text.character(at: end - 2) == 13 {
						end -= 1
					}
					end -= 1
				}
				let target: NativeTextSlot
				if i == 0 {
					target = slot
				} else {
					let cue = next[i - 1]
					var copy = try NativeIdentityCopy(namespace: cue)
					let content = try Self.continuation(raw, action: slot.action, copyActions: copyActions, copyNotes: copyNotes)
					try copy.collect(content, type: "rv.data.Cue")
					try copy.assign(slot.cue, to: cue)
					let clone = try copy.remap(content, type: "rv.data.Cue")
					guard let action = copy.identities[slot.action], let element = copy.identities[slot.element] else {
						throw NativeSemanticError.invalidValue(path: slot.slide, expected: "selected slide and text element")
					}
					var structure = try NativeCueEditing(document: document, identity: source.identity)
					try structure.add(clone, id: cue, group: group, anchor: previous)
					target = NativeTextSlot(cue: cue, action: action, element: element)
					previous = cue
					for (name, id) in [("cue", cue), ("action", action), ("element", element)] {
						assigned["\(name).\(i)"] = id
					}
					mediaOccurrences.formUnion(copy.occurrences.compactMap { copy.identities[$0] })
				}
				try target.richText(editor, range: start ..< end).retainSelection()
			}
			let root = document.getMap(id: "root")
			try NativePresentationLayout(root: NativeWorkspaceValue(root.getDeepValue())).refreshTimelineCaptions(in: root, previous: layout)
		case let .join(slot, additional, separator, remove, unlink):
			let ids = Set(additional.map(\.cue))
			guard !additional.isEmpty, ids.count == additional.count, !ids.contains(slot.cue), remove || !unlink else {
				throw NativeSemanticError.invalidValue(path: "/additional", expected: "distinct additional cues and unlinkTimeline only when removing them")
			}
			let target = try slot.richText(editor)
			let inputs = try additional.map { try $0.richText(editor) }
			let copies = try target.append(inputs, separator: separator, keepingSources:!remove)
			mediaOccurrences.formUnion(copies)
			if remove {
				for item in additional {
					var structure = try NativeCueEditing(document: document, identity: source.identity)
					try structure.apply(.removeCue(id: item.cue, unlinkTimeline: unlink))
				}
			}
		}
		if let patch = try NativeLocalPatch.finish(document, stream: source, workspaceID: original.workspaceID, referenceReadSet: nil) {
			put(key, patch.stream(replacing: source))
		}
	}

	private static func continuation(_ raw: NativeWorkspaceValue, action: UUID, copyActions: Bool, copyNotes: Bool) throws -> NativeWorkspaceValue {
		var cue = try raw.object(at: "/cue")
		let actions = try cue.required("actions", at: "/cue").array(at: "/actions")
		if !copyActions, let dependency = try cue.optional("completion_action_uuid")?.uuid(at: "/cue"), dependency != action {
			throw NativeSemanticError.invalidValue(path: "/cue/completion_action_uuid", expected: "copyActions when completion depends on another action")
		}
		cue["actions"] = try .list(actions.compactMap { current in
			guard current.nativeID == action else { return copyActions ? current : nil }
			if copyNotes {
				return current
			}
			var fields = try current.object(at: "/actions")
			let body = try fields.required("ActionTypeData", at: "/actions").tagged(at: "/actions")
			let selection = try body.value.object(at: "/actions").required("Slide", at: "/actions").tagged(at: "/actions")
			var slide = try selection.value.object(at: "/actions")
			slide.removeValue(forKey: "notes")
			fields["ActionTypeData"] = NativeContentFactory.union("slide", .map(["Slide": NativeContentFactory.union("presentation", .map(slide))]))
			return .map(fields)
		})
		return .map(cue)
	}
}

private extension NativeRichText {
	func fragments(offset: Int) throws -> [Value] {
		let input = try attributes.optional("custom_attributes")?.array(at: path) ?? []
		return try input.compactMap { item in
			var fields = try item.object(at: path)
			let range = try fields.required("range", at: path).object(at: path)
			let a = try range.required("start", at: path).int(at: path)
			let b = try range.required("end", at: path).int(at: path)
			guard a >= 0, a <= b, b <= original.length else { throw NativeSemanticError.invalidValue(path: path, expected: "valid native text range") }
			let first = max(a, selection.location), end = min(b, NSMaxRange(selection))
			guard first < end else { return nil }
			let shift = offset - selection.location
			fields["range"] = try rangeValue(first + shift, end + shift)
			return .map(fields)
		}
	}

	func retainSelection() throws {
		let run = original.attributedSubstring(from: selection)
		var metadata = attributes
		metadata["custom_attributes"] = try .list(fragments(offset: 0))
		if run.length > 0, let font = run.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
			metadata["font"] = try fontValue(font)
		}
		try save(run, metadata: metadata)
	}

	func append(_ inputs: [NativeRichText], separator: String, keepingSources: Bool) throws -> Set<UUID> {
		var copies = Set<UUID>()
		let run = NSMutableAttributedString(attributedString: original)
		var metadata = attributes
		var custom = try fragments(offset: 0)
		for input in inputs {
			let style = run.length == 0 ? TemplateResolver.appKitAttributes(from: owner.slide.elements[index].element.text.attributes) :
				run.attributes(at: run.length - 1, effectiveRange: nil)
			run.append(.init(string: separator, attributes: style))
			for fragment in try input.fragments(offset: run.length) {
				guard keepingSources, case var .map(fields) = fragment, case let .map(wrapper) = fields["Attribute"], wrapper["__tag"] == .string("media_fill") else {
					custom.append(fragment)
					continue
				}
				let destination = owner.slide.elements[index].element.uuid.string
				fields["Attribute"] = try Self.mediaCopy(.map(wrapper), suffix: "join/\(destination)/\(run.length)") { copies.insert($0) }
				custom.append(.map(fields))
			}
			run.append(input.original)
		}
		metadata["custom_attributes"] = .list(custom)
		try save(run, metadata: metadata)
		return copies
	}
}
