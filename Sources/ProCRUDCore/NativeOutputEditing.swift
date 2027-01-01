import Foundation
import Loro

public enum NativeOutputEdit: Codable, Equatable, Sendable {
	case pattern(NativeTestPatternEdit)
	case add(screen: UUID, name: String, role: NativeScreenRole, size: CGSize, part: UUID, output: NativeOutputRoute, enabled: Bool)
	case duplicate(screen: UUID, id: UUID, name: String)
	case rename(screen: UUID, name: String)
	case resize(screen: UUID, size: CGSize)
	case remove(screen: UUID, references: NativeCatalogEdit.References)
	case bind(screen: UUID, part: UUID, output: NativeOutputRoute, enabled: Bool)
	case route(screen: UUID, part: UUID, output: NativeOutputRoute)
	case rendering(screen: UUID, enabled: Bool?)
	case arrangement(screen: UUID, value: NativeEditValue)
	case arrange(screen: UUID, mode: NativeScreenArrangement, parts: [UUID], size: CGSize, rows: Int?, overlap: Int?)
	case stage(screen: UUID, layout: UUID?)
	case look(id: UUID, name: String, duration: Double)
	case layers(look: UUID, screen: UUID, settings: NativeEditValue)
	case layout(id: UUID, name: String, slide: UUID, size: CGSize)
	case mask(id: UUID, name: String, size: CGSize)
	case prop(id: UUID, collection: UUID, name: String, action: UUID, slide: UUID, size: CGSize)
}

extension NativeWorkspaceDraft {
	mutating func output(_ edit: NativeOutputEdit, key: NativeStreamKey) throws {
		typealias Screen = NativeScreenConfiguration
		typealias Value = NativeWorkspaceValue
		let source = try stream(key)
		let author = try NativeActionAuthor(snapshot: current)
		let identity = source.identity
		let clientKey = NativeStreamKey(documentID: key.documentID, scope: .client)
		func require(_ kind: String, _ scope: NativeWorkspaceStream.Scope = .shared) throws {
			guard identity.kind == kind, key.scope == scope else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "\(kind) \(scope)") }
		}
		func existing(_ id: UUID, role: NativeScreenRole? = nil) throws -> Screen {
			let screen = try Screen(author.definition(id, type: "CloudProPresenterScreen", in: "Workspace"))
			guard role == nil || screen.role == role else { throw NativeSemanticError.invalidValue(path: "/screen", expected: "screen with matching role") }
			return screen
		}
		switch edit {
		case let .pattern(pattern):
			try require("TestPatterns", .client)
			if case let .configure(_, properties, _, _, _) = pattern, let spacing = properties["gridSpacing"], spacing != .null {
				warnings.append(.init(code: .gridSpacingRestore, path: "/properties/gridSpacing", message: "ProPresenter 22.2 saves the spacing override but may reopen with the default of 40."))
			}
			try mutate(key) { doc in try NativeObjectEditor(document: doc, identity: identity).pattern(pattern) }
		case let .add(id, name, role, size, part, output, enabled):
			try require("Workspace")
			let configuration = try Screen(screen: id, name: name, role: role, size: size)
			try addScreen(configuration, local: configuration.local(part: part, output: output, enabled: enabled), key: key)
			assigned["part"] = part
		case let .duplicate(id, new, name):
			try require("Workspace")
			let old = try existing(id)
			let configuration = try Screen(screen: new, name: name, role: old.role, size: old.size)
			let route = try author.definition(id, type: "ProPresenterScreen", in: "Workspace", scope: .client)
			let local = try configuration.copy(route)
			remapped = local.mapping
			try addScreen(configuration, local: local.value, key: key, copying: id)
		case let .bind(id, part, output, enabled):
			try require("Workspace", .client)
			let screen = try existing(id)
			let local = try screen.local(part: part, output: output, enabled: enabled)
			// A newly discovered shared screen may precede existing bindings.
			// ProPresenter restores the client array to shared order on launch.
			let shared = try stream(.init(documentID: key.documentID)).decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			let screens = try shared.required("cloud_output_screens", at: "/root").array(at: "/root/cloud_output_screens")
			let previous = Set(screens.prefix(while: { $0.nativeID != id }).compactMap(\.nativeID))
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let list = try editor.resolve("/root/pro_screens")
				let bound = try list.value?.array(at: list.path).compactMap(\.nativeID) ?? []
				guard !bound.contains(id) else { throw NativeSemanticError.duplicateIdentity(path: list.path, identity: id.uuidString) }
				try editor.insertEntry(local, in: list, after: nil, position: bound.filter(previous.contains).count)
				if screen.role == .audience {
					try editor.addScreenToLooks(id)
				}
			}
			assigned["part"] = part
		case let .rename(id, name):
			try require("Workspace")
			let old = try existing(id)
			let screen = try Screen(screen: id, name: name, role: old.role, size: old.size)
			try updateScreen(screen, key: key, resize: false)
		case let .resize(id, size):
			try require("Workspace")
			let old = try existing(id)
			let screen = try Screen(screen: id, name: old.name, role: old.role, size: size)
			try updateScreen(screen, key: key, resize: true)
		case let .remove(id, policy):
			try require("Workspace")
			let screen = try existing(id)
			for target in [key, clientKey] where current.streams.contains(where: { $0.identity.key == target }) {
				let owner = try stream(target).identity
				try mutate(target) { doc in
					let editor = NativeObjectEditor(document: doc, identity: owner)
					if policy == .remap {
						if screen.role == .audience {
							try editor.removeScreenFromLooks(id)
						} else if target.scope == .client {
							try editor.stageAssignment(screen: id, changes: nil)
						}
					}
					let path = target.scope == .client ? "/root/pro_screens" : "/root/cloud_output_screens"
					try editor.updateRow(path, matching: { $0["uuid"] == .string(id.uuidString) }, changes: nil)
				}
			}
		case let .rendering(id, enabled):
			try require("Workspace", .client)
			let state = enabled.map { NativeContentFactory.union("rendering_enabled", .boolean($0)) } ?? .map(["__tag": .null])
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.update(["RenderingEnabledOptional": state], at: editor.resolve("/root/pro_screens/@\(id)"))
			}
		case let .route(id, part, output):
			try require("Workspace", .client)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let root = try editor.resolve("/root/pro_screens/@\(id)")
				let tag = try root.value?.object(at: root.path).required("Arrangement", at: root.path).tagged(at: root.path).tag
				guard let tag else { throw NativeSemanticError.invalidValue(path: root.path, expected: "screen arrangement") }
				let path = root.path + "/Arrangement/" + tag + "/screens/@" + part.uuidString
				let node = try editor.resolve(path, as: "rv.data.Screen")
				guard let dimensions = try node.value?.object(at: path).required("bounds", at: path).object(at: path).required("size", at: path).object(at: path),
				      case let .number(width) = dimensions["width"], case let .number(height) = dimensions["height"] else { throw NativeSemanticError.invalidValue(path: path, expected: "output dimensions") }
				let display = try Screen.display(output, size: .init(width: width, height: height))
				try editor.assign(display ?? .null, to: editor.resolve(path + "/output_display"))
			}
		case let .arrange(id, mode, parts, size, rows, overlap):
			try require("Workspace")
			let screen = try existing(id)
			let route = try author.definition(id, type: "ProPresenterScreen", in: "Workspace", scope: .client)
			let (arrangement, dimensions) = try screen.arrange(mode, parts: parts, size: size, rows: rows, overlap: overlap, route: route)
			try checkCornerPins(arrangement, screen: id)
			let client = try stream(clientKey).identity
			try mutate(clientKey) { doc in
				let editor = NativeObjectEditor(document: doc, identity: client)
				try editor.update(["Arrangement": arrangement], at: editor.resolve(route.path))
			}
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.update(["size": Screen.dimensions(dimensions)], at: editor.resolve("/root/cloud_output_screens/@\(id)"))
			}
			for (index, part) in parts.enumerated() {
				assigned["part.\(index)"] = part
			}
		case let .arrangement(id, value):
			try require("Workspace", .client)
			let screen = try existing(id)
			let arrangement = try Screen.arrangement(value, screen: id, role: screen.role)
			try checkCornerPins(arrangement, screen: id)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.update(["Arrangement": arrangement], at: editor.resolve("/root/pro_screens/@\(id)"))
			}
		case let .stage(id, layout):
			try require("Workspace", .client)
			let screen = try existing(id, role: .stage)
			let assignment = try layout.map { try author.stageAssignment(screen: screen, layout: $0) }
			try mutate(key) { doc in
				try NativeObjectEditor(document: doc, identity: identity).stageAssignment(screen: id, changes: assignment)
			}
		case let .look(id, name, duration):
			try require("Workspace")
			guard duration.isFinite, duration >= 0,!name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/duration", expected: "named Look and nonnegative duration") }
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let screens = try editor.resolve("/root/cloud_output_screens").value?.array(at: "/screens") ?? []
				let layers = try screens.compactMap { value -> Value? in
					guard try value.object(at: "/screens")["screen_type"] == NativeScreenRole.audience.code, let id = value.nativeID else { return nil }
					return .map(Screen.layers(id))
				}
				let look = Value.map(["uuid": .string(id.uuidString), "name": .string(name), "original_look_uuid": .null, "transition_duration": .number(duration), "screen_looks": .list(layers)])
				try editor.insert(look, in: editor.resolve("/root/audience_looks"), after: nil)
			}
			assigned["look"] = id
		case let .layers(look, id, settings):
			try require("Workspace")
			_ = try existing(id, role: .audience)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.layers(look: look, screen: id, settings: settings)
			}
		case let .layout(id, name, slide, size):
			try require("Stage")
			let base = try NativeContentFactory.slide(slide, size: size, text: nil, elementID: slide)
			try addCanvas(.map(["name": .string(name), "uuid": .string(id.uuidString), "slide": base]), at: "/root/layouts", identity: identity)
			assigned["layout"] = id
			assigned["slide"] = slide
		case let .mask(id, name, size):
			try require("Workspace")
			let base = try NativeContentFactory.slide(id, size: size, text: nil, elementID: id)
			try addCanvas(.map(["name": .string(name), "base_slide": base]), at: "/root/masks", identity: identity)
			assigned["mask"] = id
		case let .prop(cue, collection, name, action, slide, size):
			try require("Props")
			let base = try NativeContentFactory.slide(slide, size: size, text: nil, elementID: slide)
			let content = NativeContentFactory.union("prop", .map(["base_slide": base, "auto_clear_enabled": .boolean(false), "auto_clear_duration": .number(0)]))
			let payload = NativeContentFactory.union("slide", .map(["Slide": content]))
			let value = Value.map(["name": .string(name), "uuid": .string(action.uuidString), "type": .integer(15), "label": .map(["color": .null, "text": .null]), "isEnabled": .boolean(true), "delay_time": .number(0), "duration": .number(0), "ActionTypeData": payload])
			let item = NativeContentFactory.cue(cue, actions: [value], name: name)
			try addCanvas(item, at: "/root/prop_collections/@\(collection)/cues", identity: identity)
			assigned = ["cue": cue, "action": action, "slide": slide]
		}
	}

	private mutating func addCanvas(_ value: NativeWorkspaceValue, at path: String, identity: NativeWorkspaceStream.Identity) throws {
		try mutate(identity.key) { doc in
			let editor = NativeObjectEditor(document: doc, identity: identity)
			try editor.insert(value, in: editor.resolve(path), after: nil)
		}
	}

	private mutating func addScreen(_ screen: NativeScreenConfiguration, local: NativeWorkspaceValue, key: NativeStreamKey, copying source: UUID? = nil) throws {
		for target in [key, NativeStreamKey(documentID: key.documentID, scope: .client)] {
			let identity = try stream(target).identity
			try mutate(target) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let shared = target.scope == .shared
				try editor.insert(shared ? screen.shared : local, in: editor.resolve(shared ? "/root/cloud_output_screens" : "/root/pro_screens"), after: nil)
				if screen.role == .audience {
					try editor.addScreenToLooks(screen.screen, copying: source)
				} else if let source,!shared, let old = try editor.assignment(source)?.value {
					var assignment = try old.object(at: "/stage_layout_mappings")
					assignment["screen"] = .map(["parameter_uuid": .string(screen.screen.uuidString), "parameter_name": .string(screen.name)])
					try editor.stageAssignment(screen: screen.screen, changes: assignment)
				}
			}
		}
		assigned["screen"] = screen.screen
	}

	private mutating func updateScreen(_ screen: NativeScreenConfiguration, key: NativeStreamKey, resize: Bool) throws {
		let id = screen.screen
		for target in [key, NativeStreamKey(documentID: key.documentID, scope: .client)] where current.streams.contains(where: { $0.identity.key == target }) {
			let identity = try stream(target).identity
			try mutate(target) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				let path = target.scope == .shared ? "/root/cloud_output_screens" : "/root/pro_screens"
				guard let node = try editor.row(path, matching: { $0["uuid"] == .string(id.uuidString) }) else { return }
				if !resize {
					try editor.update(["name": .string(screen.name)], at: node)
				} else if target.scope == .shared {
					try editor.update(["size": NativeScreenConfiguration.dimensions(screen.size)], at: node)
				} else {
					let parts = try editor.resolve(node.path + "/Arrangement/arrangement_single/screens")
					let outputs = try parts.value?.array(at: parts.path) ?? []
					guard !outputs.isEmpty else { throw NativeSemanticError.invalidValue(path: parts.path, expected: "a single or mirrored output") }
					for output in outputs {
						guard let part = output.nativeID else { throw NativeSemanticError.invalidValue(path: parts.path, expected: "output identity") }
						let item = try editor.resolve(parts.path + "/@\(part)")
						try editor.update(["bounds": NativeScreenConfiguration.rect(screen.size)], at: item)
					}
				}
			}
		}
	}
}
