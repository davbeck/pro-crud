import Foundation
import Loro

public enum NativeScreenRole: String, Codable, Sendable {
	case audience, stage

	var code: NativeWorkspaceValue {
		.integer(self == .audience ? 1 : 2)
	}
}

public enum NativeOutputRoute: Codable, Equatable, Sendable {
	public enum Kind: String, Codable, Sendable { case placeholder, syphon, ndi }
	case virtual(Kind, id: UUID, name: String, refreshRate: Double)
	case display(NativeEditValue)
	case unassigned
}

struct NativeScreenConfiguration {
	typealias Value = NativeWorkspaceValue
	typealias Factory = NativeContentFactory
	let screen: UUID
	let name: String
	let role: NativeScreenRole
	let size: CGSize

	init(screen: UUID, name: String, role: NativeScreenRole, size: CGSize) throws {
		guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
		      let w = UInt32(exactly: size.width), let h = UInt32(exactly: size.height), w > 0, h > 0
		else {
			throw NativeSemanticError.invalidValue(path: "/screen", expected: "nonempty screen name and positive pixel dimensions")
		}
		self.screen = screen
		self.name = name
		self.role = role
		self.size = size
	}

	init(_ node: NativeNode) throws {
		guard let screen = node.id, let name = node.name, let fields = try node.value?.object(at: node.path),
		      let dimensions = try fields.optional("size")?.object(at: node.path), case let .number(width) = dimensions["width"], case let .number(height) = dimensions["height"],
		      fields["screen_type"] == NativeScreenRole.audience.code || fields["screen_type"] == NativeScreenRole.stage.code
		else {
			throw NativeSemanticError.invalidValue(path: node.path, expected: "shared screen with its dimensions and kind")
		}
		try self.init(screen: screen, name: name, role: fields["screen_type"] == NativeScreenRole.audience.code ? .audience : .stage, size: .init(width: width, height: height))
	}

	static func dimensions(_ size: CGSize) -> Value {
		.map(["width": .number(size.width), "height": .number(size.height)])
	}

	static let origin = Value.map(["x": .number(0), "y": .number(0)])
	static func rect(_ size: CGSize) -> Value {
		.map(["origin": origin, "size": dimensions(size)])
	}

	var shared: Value {
		.map(["uuid": Factory.id(screen), "name": .string(name), "screen_type": role.code, "size": Self.dimensions(size)])
	}

	func outputPart(_ part: UUID, output: NativeOutputRoute) throws -> [String: Value] {
		let zero = Value.number(0)
		var details: [String: Value] = [
			"uuid": Factory.id(part), "name": .string(""), "bounds": Self.rect(size),
			"aspect_ratio_locked": .boolean(false), "output_bounds_aspect_ratio_locked": .boolean(false),
			"color": Factory.color(0.6667, 0.6667, 0.6667), "corner_pinning_enabled": .boolean(false),
			"subscreen_unit_rect": Self.rect(.init(width: 1, height: 1)), "rotation": zero, "blended_edges": .integer(0),
			"corner_values": .map(["bottom_left": Self.origin, "bottom_right": Self.origin, "top_left": Self.origin, "top_right": Self.origin]),
			"color_adjustment": .map(["red_level": zero, "blue_level": zero, "green_level": zero, "gamma": zero, "black_level": zero]),
			"blend_compensation": .map(["black_level": zero]), "alpha_settings": .map(["mode": .integer(1)]),
		]
		details["output_display"] = try Self.display(output, size: size)
		return details
	}

	func local(part: UUID, output: NativeOutputRoute, enabled: Bool) throws -> Value {
		let details = try outputPart(part, output: output)
		return .map([
			"uuid": Factory.id(screen), "name": .string(name), "screen_type": role.code, "background_color": Factory.color(0, 0, 0),
			"background_color_enabled": .boolean(false), "RenderingEnabledOptional": Factory.union("rendering_enabled", .boolean(enabled)),
			"Arrangement": Factory.union("arrangement_single", .map(["screens": .list([.map(details)])])),
		])
	}

	static func display(_ route: NativeOutputRoute, size: CGSize) throws -> Value? {
		switch route {
		case .unassigned: return nil
		case let .display(input):
			let value = try NativeValueBuilder(schema: .nativeWorkspace()).message(input, type: "rv.data.OutputDisplay", path: "/output")
			let fields = try value.object(at: "/output")
			guard case let .integer(type) = fields["type"], type > 0, let name = try fields.optional("name")?.text(at: "/output"),!name.isEmpty else {
				throw NativeSemanticError.invalidValue(path: "/output", expected: "typed output display with a name")
			}
			return value
		case let .virtual(kind, id, name, rate):
			guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rate.isFinite, rate > 0,
			      let width = UInt32(exactly: size.width), let height = UInt32(exactly: size.height), width > 0, height > 0
			else {
				throw NativeSemanticError.invalidValue(path: "/output", expected: "virtual device name, positive dimensions and refresh rate")
			}
			let code: Int64 = switch kind { case .placeholder: 5;case .ndi: 3;case .syphon: 4 }
			let frameRate = String(rate).replacingOccurrences(of: ".0$", with: "", options: .regularExpression)
			let mode = Value.map(["name": .string("\(height)p\(frameRate)"), "width": .integer(Int64(width)), "height": .integer(Int64(height)), "refresh_rate": .number(rate), "interlaced": .boolean(false)])
			return .map([
				"type": .integer(code), "render_id": .string(kind.rawValue + ":" + id.uuidString), "name": .string(name), "deviceName": .string(name),
				"serial": .string(""), "vendor": .string(""), "model": .string(""), "modeIndex": .integer(0), "mode": mode, "bounds": rect(.zero),
				"HardwareOptions": .map(["__tag": .null]), "video_delay": .integer(0), "render_format": .integer(0), "hdr_max_nits_offset": .integer(1000),
			])
		}
	}

	static func layers(_ screen: UUID) -> [String: Value] {
		["pro_screen_uuid": Factory.id(screen), "props_layer_enabled": .boolean(true), "messages_layer_enabled": .boolean(true),
		 "presentation_foreground_enabled": .boolean(true), "presentation_background_enabled": .boolean(true), "live_video_enabled": .boolean(true),
		 "announcements_enabled": .boolean(true), "mask_uuid": .null, "template_document_file_path": .null, "template_slide_uuid": .null]
	}

	static func arrangement(_ input: NativeEditValue, screen: UUID, role: NativeScreenRole) throws -> Value {
		guard case let .object(fields) = input, fields.count == 1, let tag = fields.keys.first, tag.hasPrefix("arrangement_"), role == .audience || tag == "arrangement_single" else {
			throw NativeSemanticError.invalidValue(path: "/arrangement", expected: "one arrangement member, single for Stage")
		}
		var data = fields
		data["uuid"] = .string(screen.uuidString)
		let value = try NativeValueBuilder(schema: .nativeWorkspace()).message(.object(data), type: "rv.data.ProPresenterScreen", path: "/arrangement")
		let wrapper = try value.object(at: "/screen").required("Arrangement", at: "/screen")
		let body = try wrapper.tagged(at: "/arrangement").value.object(at: "/arrangement")
		let items = try body.required("screens", at: "/arrangement").array(at: "/screens")
		let count = items.count
		let ids = Set(items.compactMap(\.nativeID))
		guard count > 0, ids.count == count else { throw NativeSemanticError.invalidValue(path: "/screens", expected: "distinct identified output parts") }
		switch tag {
		case "arrangement_single":
			guard role == .audience || count == 1 else { throw NativeSemanticError.invalidValue(path: "/screens", expected: "one output for Stage") }
		case "arrangement_combined":
			let rows = try body.required("rows", at: "/arrangement").int(at: "/rows")
			let columns = try body.required("columns", at: "/arrangement").int(at: "/columns")
			guard rows > 0, columns > 0, count % rows == 0, count / rows == columns else { throw NativeSemanticError.invalidValue(path: "/screens", expected: "one output per row and column cell") }
		case "arrangement_edge_blend":
			guard count > 1, body["screen_count"] == .integer(Int64(count)) else { throw NativeSemanticError.invalidValue(path: "/screens", expected: "at least two outputs matching screen_count") }
		default: throw NativeSemanticError.invalidValue(path: "/arrangement", expected: "single, combined or edge blend")
		}
		return wrapper
	}
}

extension NativeScreenConfiguration {
	/// The user can bind a copied screen after inspecting its new parts.
	/// Do not assign the original hardware, alpha key or virtual device twice.
	func copy(_ node: NativeNode) throws -> (value: Value, mapping: [UUID: UUID]) {
		guard let value = node.value, let previous = node.id else { throw NativeSemanticError.invalidValue(path: node.path, expected: "a local screen binding") }
		let type = "rv.data.ProPresenterScreen"
		var copy = try NativeIdentityCopy(namespace: screen)
		try copy.collect(value, type: type)
		try copy.assign(previous, to: screen)
		var fields = try copy.remap(value, type: type).object(at: node.path)
		fields["name"] = .string(name)
		fields["RenderingEnabledOptional"] = Factory.union("rendering_enabled", .boolean(false))
		let choice = try fields.required("Arrangement", at: node.path).tagged(at: node.path)
		var body = try choice.value.object(at: node.path)
		let parts = try body.required("screens", at: node.path).array(at: node.path)
		body["screens"] = try .list(parts.map { item in
			var part = try item.object(at: node.path)
			part["output_display"] = nil
			if case var .map(alpha) = part["alpha_settings"] {
				alpha["alpha_device"] = nil
				alpha["mode"] = .integer(1)
				part["alpha_settings"] = .map(alpha)
			}
			return .map(part)
		})
		fields["Arrangement"] = Factory.union(choice.tag, .map(body))
		return (.map(fields), copy.identities)
	}
}

extension NativeActionAuthor {
	func stageAssignment(screen: NativeScreenConfiguration, layout: UUID) throws -> [String: Value] {
		let node = try definition(layout, type: "Stage.Layout", in: "Stage")
		// The local assignment uses the nested slide ID. A native duplicate
		// gives the layout and its canvas distinct UUIDs.
		guard let slide = try node.value?.object(at: node.path).required("slide", at: node.path).nativeID else {
			throw NativeSemanticError.invalidValue(path: node.path, expected: "layout slide identity")
		}
		return [
			"screen": .map(["parameter_uuid": .string(screen.screen.uuidString), "parameter_name": .string(screen.name)]),
			"layout": .map(["parameter_uuid": .string(slide.uuidString), "parameter_name": .null]),
		]
	}
}

extension NativeObjectEditor {
	func assignment(_ screen: UUID) throws -> NativeNode? {
		try row("/root/stage_layout_mappings") { fields in
			try fields.optional("screen")?.object(at: "/screen")["parameter_uuid"] == .string(screen.uuidString)
		}
	}

	func stageAssignment(screen: UUID, changes: [String: Value]?) throws {
		try updateRow("/root/stage_layout_mappings", matching: { fields in
			try fields.optional("screen")?.object(at: "/screen")["parameter_uuid"] == .string(screen.uuidString)
		}, changes: changes)
	}

	private func looks() throws -> [String] {
		if identity.scope == .client {
			guard document.getMap(id: "root").get(key: "live_audience_look")?.asLoroMap() != nil else { return [] }
			return ["/root/live_audience_look/screen_looks"]
		}
		let list = try resolve("/root/audience_looks")
		return try list.value?.array(at: list.path).map { value in
			guard let id = value.nativeID else { throw NativeSemanticError.invalidValue(path: list.path, expected: "identified Look") }
			return list.path + "/@\(id)/screen_looks"
		} ?? []
	}

	func addScreenToLooks(_ screen: UUID, copying source: UUID? = nil) throws {
		for path in try looks() {
			var fields = NativeScreenConfiguration.layers(screen)
			if let source, let original = try row(path, matching: { $0["pro_screen_uuid"] == .string(source.uuidString) }), let value = original.value {
				try checkReplacement(original)
				fields = try value.object(at: path)
				fields["pro_screen_uuid"] = .string(screen.uuidString)
			}
			let target = try NativeDocumentTraversal.resolve(path, in: document, identity: identity)
			if try row(path, matching: { $0["pro_screen_uuid"] == .string(screen.uuidString) }) == nil {
				try insert(.map(fields), in: target, after: nil)
			}
		}
	}

	func removeScreenFromLooks(_ screen: UUID) throws {
		for path in try looks() {
			try updateRow(path, matching: { $0["pro_screen_uuid"] == .string(screen.uuidString) }, changes: nil, allowLiveLookMembership: true)
		}
	}

	func layers(look: UUID, screen: UUID, settings: NativeEditValue) throws {
		let path = "/root/audience_looks/@\(look)/screen_looks"
		let defaults = NativeScreenConfiguration.layers(screen)
		let allowed = Set(defaults.keys).subtracting(["pro_screen_uuid", "template_document_file_path", "template_slide_uuid"])
		guard case let .object(fields) = settings,!fields.isEmpty, Set(fields.keys).isSubset(of: allowed) else {
			throw NativeSemanticError.invalidValue(path: "/settings", expected: "layer enable switches or mask_uuid")
		}
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		let descriptor = try builder.schema.message(named: "rv.data.ProAudienceLook.ProScreenLook")
		let existing = try row(path, matching: { $0["pro_screen_uuid"] == .string(screen.uuidString) })
		var changes = existing == nil ? defaults : [:]
		for (key, value) in fields {
			guard let field = descriptor.fieldsByName[key] else { throw NativeSemanticError.invalidValue(path: path, expected: "known Look layer") }
			changes[key] = try builder.value(value, field: field, path: path + "/" + key)
		}
		if let existing {
			try update(changes, at: existing)
		} else {
			try insert(.map(changes), in: resolve(path), after: nil)
		}
	}
}
