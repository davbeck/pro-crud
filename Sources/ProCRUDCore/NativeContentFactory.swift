import AppKit
import Foundation

/// Authored native values carry the same explicit defaults, optional scalars,
/// atomic maps and movable collections as a new 22.2 slide.
enum NativeContentFactory {
	typealias Value = NativeWorkspaceValue

	static func id(_ id: UUID) -> Value {
		.string(id.uuidString)
	}

	static func union(_ tag: String, _ value: Value) -> Value {
		.map(["__tag": .string(tag), tag: value])
	}

	static func url(_ path: String? = nil, platform: Int64 = 1, root: Int64 = 10) -> Value {
		let relative = path.map { union("local", .map(["root": .integer(root), "path": .string($0)])) }
		return .map(["platform": .integer(platform), "Storage": .null, "RelativeFilePath": relative ?? .null])
	}

	static func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> Value {
		.map(["red": .number(red), "green": .number(green), "blue": .number(blue), "alpha": .number(alpha)])
	}

	static let white = color(1, 1, 1)
	static let shadow: Value = .map([
		"angle": .number(315), "color": color(0, 0, 0), "enable": .boolean(false), "offset": .number(5),
		"opacity": .number(0.75), "radius": .number(5), "style": .integer(0),
	])

	static func text(_ string: String, size: Double = 42) throws -> Value {
		let font = NSFont(name: "HelveticaNeue", size: size) ?? NSFont.systemFont(ofSize: size)
		let style = NSMutableParagraphStyle()
		style.alignment = .center
		style.lineHeightMultiple = 1
		style.defaultTabInterval = 2 * size
		style.tabStops = []
		let run = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style])
		let rtf = try run.data(from: NSRange(location: 0, length: run.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
		let decoration: Value = .map(["by_word": .boolean(false), "pattern": .integer(0), "style": .integer(0)])
		let paragraph: Value = .map([
			"alignment": .integer(2), "default_tab_interval": .number(2 * size), "first_line_head_indent": .number(0),
			"head_indent": .number(0), "line_height_multiple": .number(1), "line_spacing": .number(0), "maximum_line_height": .number(0),
			"minimum_line_height": .number(0), "paragraph_spacing": .number(0), "paragraph_spacing_before": .number(0),
			"tab_stops": .list([]), "tail_indent": .number(0), "text_lists": .list([]),
		])
		let attributes: Value = .map([
			"font": .map(["name": .string(font.fontName), "family": .string(font.familyName ?? font.fontName), "size": .number(size),
			              "bold": .boolean(false), "italic": .boolean(false), "face": .null]),
			"fill": union("text_solid_fill", white), "paragraph_style": paragraph, "background_color": .null, "capitalization": .integer(0),
			"custom_attributes": .list([]), "kerning": .number(0), "ligature_style": .integer(1), "strikethrough_color": .null,
			"strikethrough_style": decoration, "stroke_color": .null, "stroke_width": .number(0), "superscript": .integer(0),
			"underline_color": .null, "underline_style": decoration,
		])
		return .map([
			"attributes": attributes, "rtf_data": .binary(rtf), "alternate_texts": .map([:]), "vertical_alignment": .integer(1),
			"transform": .integer(0), "transformDelimiter": .string("  •  "), "scale_behavior": .integer(0), "shadow": shadow,
			"margins": .map(["top": .number(0), "left": .number(0), "bottom": .number(0), "right": .number(0)]),
			"chord_pro": .map(["color": color(Double(Float(0.993)), Double(Float(0.76)), Double(Float(0.032))), "enabled": .boolean(false), "notation": .integer(0)]),
		])
	}

	static func element(_ identifier: UUID, bounds: CGRect, name: String = "", text content: String?, info: Int64 = 2, fill: Value? = nil) throws -> Value {
		guard bounds.width > 0, bounds.height > 0, !bounds.isInfinite, !bounds.isNull else {
			throw NativeSemanticError.invalidValue(path: "/bounds", expected: "positive dimensions")
		}
		func point(_ x: Double, _ y: Double) -> Value {
			.map(["x": .number(x), "y": .number(y)])
		}
		let points = [point(0, 0), point(1, 0), point(1, 1), point(0, 1)].map { point in
			Value.map(["point": point, "q0": point, "q1": point, "curved": .boolean(false)])
		}
		var graphic: [String: Value] = [
			"uuid": id(identifier), "name": .string(name), "hidden": .boolean(false), "locked": .boolean(false),
			"bounds": .map(["origin": point(bounds.origin.x, bounds.origin.y), "size": .map(["width": .number(bounds.width), "height": .number(bounds.height)])]),
			"aspect_ratio_locked": .boolean(false), "rotation": .number(0), "opacity": .number(1), "flipMode": .integer(0),
			"path": .map(["closed": .boolean(true), "points": .list(points), "shape": .map(["type": .integer(1), "AdditionalData": .null])]),
			"fill": .map(["enable": .boolean(fill != nil), "FillType": union("color", fill ?? color(0.13, 0.59, 0.95))]),
			"stroke": .map(["width": .number(3), "color": white, "style": .integer(0), "enable": .boolean(false)]),
			"feather": .map(["enable": .boolean(false), "radius": .number(0.05), "style": .integer(0)]), "shadow": shadow,
			"Mask": union("text_line_mask", .map(["enabled": .boolean(false), "height_offset": .number(0), "horizontal_offset": .number(0),
			                                      "mask_style": .integer(0), "vertical_offset": .number(0), "width_offset": .number(0)])),
		]
		if let content {
			graphic["text"] = try text(content)
		}
		return .map([
			"element": .map(graphic), "childBuilds": .list([]), "data_links": .list([]), "info": .integer(info),
			"reveal_from_index": .integer(0), "reveal_type": .integer(0),
			"text_scroller": .map(["fade_left": .number(0), "fade_right": .number(0), "repeat_distance": .number(100), "scroll_rate": .number(0.5),
			                       "scrolling_direction": .integer(0), "should_repeat": .boolean(true), "should_scroll": .boolean(false), "starts_off_screen": .boolean(false)]),
		])
	}

	static func slide(_ identifier: UUID, size: CGSize, text: String?, elementID: UUID) throws -> Value {
		guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
			throw NativeSemanticError.invalidValue(path: "/size", expected: "positive, finite canvas dimensions")
		}
		let bounds = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 150 / 1920, dy: size.height * 100 / 1080)
		let elements = try text.map { try [element(elementID, bounds: bounds, text: $0)] } ?? []
		return .map(["background_color": .null, "draws_background_color": .boolean(false), "element_build_order_v2": .list([]),
		             "guidelines": .list([]), "elements": .list(elements), "uuid": id(identifier),
		             "size": .map(["width": .number(size.width), "height": .number(size.height)])])
	}

	static func cue(_ cueID: UUID, action: UUID, slide: Value) -> Value {
		let body: Value = .map(["base_slide": slide, "chord_chart": url(), "template_guidelines": .list([])])
		let slideAction: Value = .map([
			"uuid": id(action), "name": .string(""), "type": .integer(11), "isEnabled": .boolean(true),
			"delay_time": .number(0), "duration": .number(0), "label": .map(["text": .null, "color": .null]),
			"ActionTypeData": union("slide", .map(["Slide": union("presentation", body)])),
		])
		return cue(cueID, actions: [slideAction])
	}

	static func cue(_ cueID: UUID, actions: [Value]) -> Value {
		.map(["uuid": id(cueID), "name": .null, "actions": .list(actions), "isEnabled": .boolean(true),
		      "hot_key": .map(["code": .integer(0)]), "completion_action_type": .integer(1), "completion_action_uuid": .null,
		      "completion_target_type": .integer(0), "completion_target_uuid": .null, "completion_time": .number(0)])
	}

	static func group(_ name: String) -> Value {
		.map(["name": .string(name), "color": .null, "application_group_identifier": .null, "hot_key": .map(["code": .integer(0)])])
	}

	static func placement(_ identifier: UUID, group: Value? = nil) -> Value {
		.map(["uuid": id(identifier), "Kind": group.map { union("group", $0) } ?? union("cue", .map([:]))])
	}

	static func presentation(_ identifier: UUID, size: CGSize, text: String, ids: NativeSlideIdentities) throws -> Value {
		let base = try slide(ids.slide, size: size, text: text, elementID: ids.element)
		let first = cue(ids.cue, action: ids.action, slide: base)
		return .map([
			"uuid": id(identifier), "name": .string(""), "notes": .string(""), "content_destination": .integer(0), "chord_chart": url(),
			"ccli": .map(["song_title": .null, "song_number": .integer(0), "display": .boolean(false), "author": .null, "album": .null,
			              "artwork": .null, "artist_credits": .null, "copyright_year": .integer(0), "publisher": .null]),
			"timeline": .map(["cues_v2": .list([]), "duration": .number(300), "loop": .boolean(false), "timecode_enable": .boolean(false), "timecode_offset": .number(0)]),
			"SlideShow": .map(["__tag": .null]), "arrangements": .list([]), "selected_arrangement": .null,
			"cues": .map([ids.cue.uuidString: first]), "cue_group_placements": .list([]), "value_array_migration_version": .string("1"),
		])
	}
}

public struct NativeSlideIdentities: Codable, Equatable, Sendable {
	public let group: UUID
	public let cue: UUID
	public let action: UUID
	public let slide: UUID
	public let element: UUID

	public init(namespace: UUID, group: UUID? = nil, cue: UUID? = nil, action: UUID? = nil, slide: UUID? = nil, element: UUID? = nil) {
		self.group = group ?? NativeIdentityCopy.derived(namespace, "group")
		self.cue = cue ?? NativeIdentityCopy.derived(namespace, "cue")
		self.action = action ?? NativeIdentityCopy.derived(namespace, "action")
		self.slide = slide ?? NativeIdentityCopy.derived(namespace, "slide")
		self.element = element ?? NativeIdentityCopy.derived(namespace, "element")
	}
}
