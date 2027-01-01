import Foundation
import Loro
import ProPresenterProto

public enum NativeDesignEdit: Codable, Sendable, Equatable {
	case add(id: UUID, name: String, size: CGSize, text: String?, element: UUID, after: UUID?)
	case capture(id: UUID, name: String, source: NativeStreamKey, path: String, actions: Bool, replace: Bool, after: UUID?)
	case apply(theme: UUID, template: UUID, paths: [String], actions: TemplateActionPolicy, discardOverflow: Bool)
	case link(path: String, theme: UUID, template: UUID)
	case unlink(path: String)
}

/// A template can be applied to many destinations. Each target has its own
/// identity map, including retained text slots and newly created decorations.
public struct NativeTemplateApplication: Encodable, Sendable {
	public let path: String
	public let report: TemplateResolutionReport
	public let remapped: [String: UUID]
}

extension NativeWorkspaceDraft {
	mutating func design(_ edit: NativeDesignEdit, key: NativeStreamKey) throws {
		let destination = try stream(key)
		let document = try destination.verifiedDocument()
		let editor = NativeObjectEditor(document: document, identity: destination.identity)
		switch edit {
		case let .add(id, name, size, text, element, after):
			guard id != element else { throw NativeSemanticError.duplicateIdentity(path: "/template", identity: id.uuidString) }
			let base = try NativeContentFactory.slide(id, size: size, text: text, elementID: element)
			try editor.saveTemplate(.map(["base_slide": base, "name": .string(name), "actions": .list([])]), replace: false, after: after)
			assigned["template"] = id
			if text != nil {
				assigned["element"] = element
			}
		case let .capture(id, name, source, path, include, replace, after):
			let stream = try stream(source)
			let from = try NativeObjectEditor(document: stream.verifiedDocument(), identity: stream.identity)
			let slide = try NativeSlideEditor(editor: from, path: path)
			let actions = try include ? slide.adjacentActions().other : []
			let template: NativeWorkspaceValue = .map(["base_slide": .map(slide.value), "name": .string(name), "actions": .list(actions)])
			let captured = try NativeTemplateContent.copy(template, id: id)
			try editor.saveTemplate(captured.value, replace: replace, after: after)
			remapped = captured.copy.identities
			mediaOccurrences.formUnion(captured.copy.occurrences.compactMap { remapped[$0] })
			assigned["template"] = id
		case let .apply(theme, template, targets, actions, discard):
			guard !targets.isEmpty, Set(targets).count == targets.count else {
				throw NativeSemanticError.invalidValue(path: "/paths", expected: "distinct base Slide paths")
			}
			let source = try NativeTemplateContent(stream: stream(.init(documentID: theme)), template: template)
			for path in targets {
				let target = try NativeSlideEditor(editor: editor, path: path)
				let result = try source.apply(to: target, policy: actions, discardOverflow: discard)
				templates.append(result.application)
				mediaOccurrences.formUnion(result.media)
				if targets.count == 1 {
					remapped = result.copy.identities
				}
			}
		case let .link(path, theme, id):
			let source = try NativeTemplateContent(stream: stream(.init(documentID: theme)), template: id)
			try editor.linkTemplate(path, to: source)
		case let .unlink(path): try editor.linkTemplate(path, to: nil)
		}
		if let patch = try NativeLocalPatch.finish(document, stream: destination, workspaceID: original.workspaceID, referenceReadSet: nil) {
			put(key, patch.stream(replacing: destination))
		}
	}
}

private extension NativeObjectEditor {
	func saveTemplate(_ value: Value, replace: Bool, after: UUID?) throws {
		let fields = try value.object(at: "/template")
		guard identity.kind == "Theme", identity.scope == .shared, let id = value.nativeID,
		      case let .string(name) = fields["name"], !name.isEmpty
		else {
			throw NativeSemanticError.invalidValue(path: "/template", expected: "a named template in a shared Theme")
		}
		let path = "/root/slides"
		if replace {
			let node = try resolve("\(path)/@\(id)", as: "rv.data.Template.Slide")
			guard after == nil, let stored = try node.slot(in: document).map else {
				throw NativeSemanticError.invalidValue(path: node.path, expected: "existing template, without an insertion anchor")
			}
			try checkReplacement(node)
			try NativeSubgraph().update(fields, in: stored, type: "rv.data.Template.Slide")
		} else {
			try insert(value, in: resolve(path, as: "rv.data.Template.Slide"), after: after.map { "\(path)/@\($0)" })
		}
	}

	func linkTemplate(_ path: String, to source: NativeTemplateContent?) throws {
		let node = try resolve(path, as: "rv.data.Message", "rv.data.ProAudienceLook.ProScreenLook")
		guard let map = try node.slot(in: document).map, let type = node.message else {
			throw NativeSemanticError.invalidValue(path: path, expected: "message or screen Look map")
		}
		let changes: [String: Value]
		if type == "rv.data.Message" {
			changes = ["template": source.map {
				.map(["uuid": .string($0.document.uuidString), "name": .string(String($0.path.dropLast("/Theme".count))),
				      "slide_uuid": .string($0.id.uuidString), "slide_name": .string($0.template.name), "slide_index": .integer(Int64($0.index))])
			} ?? .null]
		} else {
			changes = [
				"template_document_file_path": source.map { NativeContentFactory.url("Themes/" + $0.path, root: 12) } ?? .null,
				"template_slide_uuid": source.map { NativeContentFactory.id($0.id) } ?? .null,
			]
		}
		try NativeSubgraph().update(changes, in: map, type: type)
	}
}

extension NativeSlideEditor {
	/// Template actions live beside the slide in a template or in its cue.
	/// Never replace the slide action itself, even on a cue with multiple slides.
	func adjacentActions() throws -> (owner: LoroMap, type: String, slides: [Value], other: [Value]) {
		let list: String
		if path.hasPrefix("/root/slides/@"), path.hasSuffix("/base_slide"), editor.identity.kind == "Theme" {
			list = String(path.dropLast("/base_slide".count)) + "/actions"
		} else if let part = path.range(of: "/actions/@", options: .backwards), path.hasSuffix("/base_slide") {
			list = String(path[..<part.lowerBound]) + "/actions"
		} else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a slide belonging to a cue or template for action editing")
		}
		let node = try editor.resolve(list, as: "rv.data.Action")
		guard ["rv.data.Template.Slide", "rv.data.Cue"].contains(node.owner),
		      case let .field(owner, _) = try node.slot(in: editor.document)
		else {
			throw NativeSemanticError.invalidValue(path: list, expected: "cue or template actions")
		}
		let all = try node.value?.array(at: list) ?? []
		var slides: [Value] = [], other: [Value] = []
		for item in all {
			let code = try item.object(at: list).required("type", at: list).int(at: list)
			if [11, 15].contains(code) {
				slides.append(item)
			} else {
				other.append(item)
			}
		}
		return (owner, node.owner, slides, other)
	}
}
