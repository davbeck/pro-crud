import Foundation
import Loro

public enum NativeTemplateEdit: Codable, Sendable, Equatable {
	case rename(UUID, String)
	case move(UUID, after: UUID?)
	case text(slide: UUID, element: UUID, content: NativeSlideTextContent)
}

enum NativeTemplateEditing {
	static func apply(_ edit: NativeTemplateEdit, document: LoroDoc, identity: NativeWorkspaceStream.Identity) throws {
		guard identity.kind == "Theme", identity.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/theme", expected: "shared Theme stream") }
		func path(_ id: UUID) -> String {
			"/root/slides/@\(id)"
		}
		switch edit {
		case let .rename(id, name):
			guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: path(id) + "/name", expected: "nonempty template name") }
			try NativeFieldEditing.apply(.set(path: path(id) + "/name", value: .string(name)), document: document, identity: identity)
		case let .move(id, after):
			try NativeFieldEditing.apply(.move(path: path(id), after: after.map(path)), document: document, identity: identity)
		case let .text(id, element, content):
			let target = try NativeSlideEditor(editor: .init(document: document, identity: identity), path: path(id) + "/base_slide")
			try NativeTextEditing.replace(content, elementID: element, slide: target.slide, native: target.native)
		}
	}
}

/// Messages store fallback names and an index in addition to the two UUIDs.
/// Compare only the addressing metadata. Editing a font in the Theme must
/// never rewrite an older name, index or unrelated field in a consumer.
private struct NativeTemplateDirectory: Equatable {
	struct Entry: Equatable {
		let name: String
		let index: Int
	}

	let name: String
	var slides: [UUID: Entry] = [:]

	init(_ stream: NativeWorkspaceStream) throws {
		name = String((stream.identity.corePath ?? "").dropLast("/Theme".count))
		let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		let list = try root.required("slides", at: "/root").array(at: "/root/slides")
		for (index, value) in list.enumerated() {
			guard let id = value.nativeID, slides[id] == nil else {
				throw NativeSemanticError.invalidValue(path: "/root/slides", expected: "distinct template UUIDs")
			}
			let name = try value.object(at: "/root/slides").optional("name")?.text(at: "/name") ?? ""
			slides[id] = Entry(name: name, index: index)
		}
	}
}

extension NativeWorkspaceDraft {
	mutating func refreshTemplateLinks(from before: NativeWorkspaceStream, to after: NativeWorkspaceStream) throws {
		guard before.identity.corePath != after.identity.corePath || before.versionVector != after.versionVector,
		      let messages = current.streams.first(where: { $0.identity.kind == "Messages" && $0.identity.scope == .shared }) else { return }
		let old = try NativeTemplateDirectory(before)
		let new = try NativeTemplateDirectory(after)
		guard old != new else { return }
		try mutate(messages.identity.key) { document in
			let graph = try NativeSubgraph()
			var traversal = try NativeDocumentTraversal(identity: messages.identity, document: document)
			try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
				guard node.message == "rv.data.TemplateIdentification", case let .map(fields) = node.value,
				      let slide = try fields.optional("slide_uuid")?.uuid(at: node.path), let entry = new.slides[slide],
				      let original = old.slides[slide] else { return }
				let owner = try fields.optional("uuid")?.uuid(at: node.path)
				guard owner.map({ $0 == before.identity.documentID }) ?? (fields["name"] == .string(old.name)) else { return }
				var changes: [String: NativeWorkspaceValue] = [:]
				if old.name != new.name {
					changes["name"] = .string(new.name)
				}
				if entry.name != original.name {
					changes["slide_name"] = .string(entry.name)
				}
				if entry.index != original.index {
					changes["slide_index"] = .integer(Int64(entry.index))
				}
				guard !changes.isEmpty else { return }
				guard let map = try node.slot(in: document).map else { throw NativeSemanticError.invalidValue(path: node.path, expected: "template reference map") }
				try graph.update(changes, in: map, type: "rv.data.TemplateIdentification")
			}
		}
	}
}
