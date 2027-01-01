import Foundation
import Loro

public enum NativePresetEdit: Codable, Sendable, Equatable {
	case create(id: UUID, name: String, effects: NativeEditValue)
	case favorite(id: UUID, name: String, transition: NativeEditValue)
	case save(id: UUID, name: String, source: UUID, path: String)
	case apply(path: String, preset: UUID)
	case unlink(path: String)
	case reapply
	case transition(path: String, value: NativeEditValue)
	case effects(path: String, value: NativeEditValue)
}

extension NativeWorkspaceDraft {
	mutating func preset(_ edit: NativePresetEdit, key: NativeStreamKey) throws {
		guard key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/scope", expected: "a shared preset or consumer") }
		switch edit {
		case let .create(id, name, effects):
			try createPreset(.effect, document: key, id: id, name: name, payload: NativePreset.effect.input(effects))
		case let .favorite(id, name, transition):
			try createPreset(.transition, document: key, id: id, name: name, payload: NativePreset.transition.input(transition))
		case let .save(id, name, source, path):
			let target = try stream(.init(documentID: source))
			let editor = try NativeObjectEditor(document: target.verifiedDocument(), identity: target.identity)
			let node = try editor.resolve(path)
			let kind = try NativePreset(selection: node)
			let copy = try kind.copy(kind.payload(from: node), namespace: id)
			remapped = copy.ids
			try createPreset(kind, document: key, id: id, name: name, payload: copy.value)
		case let .apply(path, preset):
			let definition = try presetDefinition(preset)
			try applyPreset(definition, path: path, key: key)
		case let .unlink(path):
			let identity = try stream(key).identity
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let node = try editor.resolve(path)
				let kind = try NativePreset(selection: node)
				guard NativePreset.canLink(in: identity, path: path) else { throw NativeSemanticError.invalidValue(path: path, expected: "an inline consumer") }
				try editor.update([kind.reference: .null], at: node)
			}
		case .reapply:
			let definition = try collection(key)
			guard let kind = NativePreset(kind: definition.identity.kind), let id = try definition.decodedValue().object(at: "/").required("root", at: "/").nativeID else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "an Effect or Transition preset") }
			let graph = try NativeWorkspaceReferences(snapshot: current)
			guard graph.uninspected.isEmpty else { throw NativeEditIssue(.unclassified, "Resolve uninspected streams before reapplying to all consumers.") }
			for link in graph.links where link.targetID == id && link.source.stream != key && link.relation == kind.reference {
				try Task.checkCancellation()
				let owner = String(link.source.path.dropLast(kind.reference.count + 1))
				try applyPreset(definition, path: owner, key: link.source.stream)
			}
		case let .transition(path, value):
			let identity = try stream(key).identity
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let node = try editor.resolve(path, as: "rv.data.Transition", "rv.data.Transition.TextAnimation")
				if value == .null {
					try NativeFieldEditing.apply(.reset(path: path), document: document, identity: identity)
				} else {
					guard let type = node.message else { throw NativeWriteError.invalidBatch }
					let data = try NativeValueBuilder(schema: .nativeWorkspace()).message(value, type: type, path: path)
					var settings = try data.object(at: path)
					try NativePreset.checkTransition(settings, path: path)
					if identity.kind == "Transition", path == "/root/transition" {
						settings["favorite_uuid"] = try NativeWorkspaceValue(document.getMap(id: "root").getDeepValue()).object(at: "/root").required("uuid", at: "/root")
					}
					try editor.assign(.map(settings), to: node)
				}
			}
		case let .effects(path, value):
			let identity = try stream(key).identity
			let effects = try NativePreset.effect.input(value)
			try NativePreset.checkEffects(effects, path: path)
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let node = try editor.resolve(path, as: "rv.data.Media.DrawingProperties", "rv.data.Effect.Preset")
				var changes = ["effects": effects]
				if node.message == "rv.data.Media.DrawingProperties" {
					changes["selected_effect_preset_uuid"] = .null
				}
				try editor.update(changes, at: node)
			}
		}
	}

	mutating func renamePreset(_ key: NativeStreamKey, to name: String) throws {
		try mutate(key) { document in try document.getMap(id: "root").insert(key: "name", v: name) }
	}

	private mutating func createPreset(_ kind: NativePreset, document key: NativeStreamKey, id: UUID, name: String, payload: NativeWorkspaceValue) throws {
		guard id != key.documentID else { throw NativeSemanticError.invalidValue(path: "/preset", expected: "a preset UUID distinct from the document UUID") }
		let path = try Path.normalized(name, kind: kind.rawValue)
		let value = try kind.named(.map(["uuid": Content.id(id), kind.field: payload]), name: path)
		let doc = LoroDoc()
		try NativeContainerAccess.write(value, to: doc.getMap(id: "root"), message: kind.message)
		try insert(.authored(doc, id: key.documentID, kind: kind.rawValue, path: path), after: nil)
		assigned["preset"] = id
	}

	private func presetDefinition(_ id: UUID) throws -> NativeWorkspaceStream {
		let matches = try current.streams.filter { stream in
			guard NativePreset(kind: stream.identity.kind) != nil, stream.identity.scope == .shared else { return false }
			return try stream.decodedValue().object(at: "/").required("root", at: "/").nativeID == id
		}
		guard matches.count == 1, let match = matches.first else { throw NativeSemanticError.missingReference(path: "/preset", identity: id.uuidString) }
		return match
	}

	private mutating func applyPreset(_ source: NativeWorkspaceStream, path: String, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		guard let kind = NativePreset(kind: source.identity.kind), source.identity.key != key, NativePreset.canLink(in: identity, path: path) else { throw NativeSemanticError.invalidValue(path: path, expected: "an inline consumer") }
		let root = try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		let id = try root.required("uuid", at: "/root").uuid(at: "/root/uuid")
		let copy = try kind.copy(root.required(kind.field, at: "/root"), namespace: NativeIdentityCopy.derived(key.documentID, path))
		try mutate(key) { doc in
			let editor = NativeObjectEditor(document: doc, identity: identity)
			let node = try editor.resolve(path)
			guard try NativePreset(selection: node) == kind else { throw NativeSemanticError.invalidValue(path: path, expected: "a matching \(kind.rawValue) consumer") }
			switch kind {
			case .transition:
				var fields = try copy.value.object(at: path)
				fields[kind.reference] = Content.id(id)
				if node.message == "rv.data.Transition.TextAnimation", fields.optional("text_animation") != nil {
					throw NativeSemanticError.invalidValue(path: path, expected: "a single text animation")
				}
				try editor.assign(.map(fields), to: node)
			case .effect:
				try editor.update(["effects": copy.value, kind.reference: Content.id(id)], at: node)
			}
		}
		remapped.merge(copy.ids) { _, new in new }
		resourcesReused.insert(id)
	}
}

extension NativePreset {
	func input(_ value: NativeEditValue) throws -> Value {
		let schema = try ProtobufSchema.nativeWorkspace()
		guard let descriptor = try schema.message(named: message).fieldsByName[field] else { throw NativeWriteError.invalidBatch }
		var input = value
		if self == .effect, case let .array(items) = input {
			input = try .array(items.map(NativeEffectCatalog.expand))
		}
		return try NativeValueBuilder(schema: schema).value(input, field: descriptor, path: "/root/" + field)
	}
}
