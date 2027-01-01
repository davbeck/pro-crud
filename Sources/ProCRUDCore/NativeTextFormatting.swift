import AppKit
import Foundation
import ProPresenterProto

extension NativeRichText {
	/// Style names are the native Attributes field names. Only specified
	/// fields are changed. Run-local fonts and paragraph settings are the
	/// starting point, even when the selection spans several different runs.
	func format(_ input: NativeEditValue) throws -> Set<UUID> {
		guard case let .object(style) = input, !style.isEmpty, all || selection.length > 0 else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a style and a nonempty selection or the entire text")
		}
		let keys: [String: NSAttributedString.Key] = [
			"kerning": .kern, "superscript": .superscript, "stroke_width": .strokeWidth, "stroke_color": .strokeColor,
			"underline_style": .underlineStyle, "underline_color": .underlineColor, "strikethrough_style": .strikethroughStyle,
			"strikethrough_color": .strikethroughColor, "background_color": .backgroundColor, "text_solid_fill": .foregroundColor,
		]
		let fills = Self.textFills.subtracting(["media_fill"])
		let allowed = Set(keys.keys).union(["font", "paragraph_style", "capitalization", "ligature_style"]).union(fills)
		let requested = Set(style.keys).intersection(fills.union(["text_solid_fill"]))
		guard requested.count <= 1 else { throw NativeSemanticError.invalidValue(path: path, expected: "at most one text fill") }
		guard Set(style.keys).isSubset(of: allowed) else {
			throw NativeSemanticError.invalidValue(path: path, expected: "style fields \(allowed.sorted())")
		}
		let type = "rv.data.Graphics.Text.Attributes"
		let descriptor = try owner.builder.schema.message(named: type)
		var metadata = attributes, patch: [String: Value] = [:]
		let paragraph: [String: NativeEditValue]
		if case let .object(options) = style["paragraph_style"] {
			paragraph = options
		} else {
			paragraph = [:]
		}
		for (key, value) in style where key != "font" {
			guard let field = descriptor.fieldsByName[key] else { throw NativeSemanticError.unsupportedNode(path: path, kind: key) }
			let item: Value
			if key == "text_solid_fill" || key.hasSuffix("_color") && value != .null {
				item = try owner.color(value)
			} else if key == "paragraph_style" || key.hasSuffix("_style") && key != "ligature_style" {
				guard case let .object(options) = value, !options.isEmpty, let nested = field.typeName else {
					throw NativeSemanticError.invalidValue(path: path, expected: "nonempty \(key) settings")
				}
				let child = try owner.builder.schema.message(named: nested)
				var fields = try attributes.optional(key)?.object(at: path) ?? [:]
				for (name, input) in options {
					guard let member = child.fieldsByName[name], member.protoName == name, !member.isExcludedFromNativeStorage else {
						throw NativeSemanticError.unsupportedNode(path: path, kind: name)
					}
					fields[name] = try owner.builder.value(input, field: member, path: path + "/" + key + "/" + name)
				}
				if key == "paragraph_style" {
					// ProPresenter stores both the active list and its hierarchy.
					// Editing either representation must also update the other.
					if options["text_lists"] != nil, case let .list(lists) = fields["text_lists"] {
						fields["text_list"] = lists.last ?? .null
					} else if options["text_list"] != nil, let list = fields["text_list"] {
						fields["text_lists"] = .list(list == .null ? [] : [list])
					}
				}
				item = .map(fields)
			} else {
				item = try owner.builder.value(value, field: field, path: path + "/" + key)
			}
			if let group = field.oneof {
				patch[descriptor.oneofNames[group]] = NativeContentFactory.union(key, item)
			} else {
				patch[key] = item
			}
		}
		if all {
			metadata.merge(patch) { _, value in value }
		}
		var encoder = NativeProtobufEncoder(schema: owner.builder.schema)
		let record = try Attributes(serializedBytes: encoder.encode(.map(patch), message: type, path: path))
		guard encoder.issues.isEmpty else { throw NativeProjectionError(issues: encoder.issues) }
		let settings = TemplateResolver.appKitAttributes(from: record)
		let updated = NSMutableAttributedString(attributedString: original)
		var clearing = Set<String>()
		if let font = style["font"] {
			let fallback = TemplateResolver.appKitAttributes(from: owner.slide.elements[index].element.text.attributes)[.font] as? NSFont
			var offset = selection.location
			repeat {
				var run = NSRange()
				let existing = offset < original.length ? original.attribute(.font, at: offset, longestEffectiveRange: &run, in: selection) as? NSFont : nil
				let next = try changeFont(font, from: existing ?? fallback ?? .systemFont(ofSize: 42))
				if run.length > 0 {
					updated.addAttribute(.font, value: next, range: run)
				}
				if all, offset == 0 {
					metadata["font"] = try fontValue(next)
				}
				offset = NSMaxRange(run)
			} while offset < NSMaxRange(selection)
			clearing.formUnion(["original_font", "original_font_size", "font_scale_factor"])
		}
		for (key, name) in keys where style[key] != nil {
			if let value = settings[name] {
				updated.addAttribute(name, value: value, range: selection)
			} else {
				updated.removeAttribute(name, range: selection)
			}
		}
		if style["ligature_style"] != nil {
			updated.addAttribute(.ligature, value: record.ligatureStyle.rawValue == 1 ? 0 : 1, range: selection)
		}
		if !requested.isEmpty {
			clearing.formUnion(Self.textFills)
		}
		if let paragraphStyle = settings[.paragraphStyle] as? NSParagraphStyle {
			let affected = (original.string as NSString).paragraphRange(for: selection)
			var offset = affected.location
			while offset < NSMaxRange(affected) {
				var run = NSRange()
				let current = original.attribute(.paragraphStyle, at: offset, longestEffectiveRange: &run, in: affected) as? NSParagraphStyle
				let mutable = current?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
				Self.changeParagraph(mutable, using: paragraphStyle, keys: Set(paragraph.keys))
				updated.addAttribute(.paragraphStyle, value: mutable, range: run)
				offset = NSMaxRange(run)
			}
		}
		if style["capitalization"] != nil {
			clearing.insert("capitalization")
		}
		var copies = Set<UUID>()
		if !clearing.isEmpty {
			var custom = try ranges(removing: clearing, replacementLength: selection.length) { copies.insert($0) }
			if selection.length > 0, let name = requested.first, fills.contains(name), let fill = patch["fill"] {
				updated.removeAttribute(.foregroundColor, range: selection)
				try custom.append(customRange(fill))
			}
			if selection.length > 0, let capitalization = patch["capitalization"], capitalization != .integer(0) {
				try custom.append(customRange(NativeContentFactory.union("capitalization", capitalization)))
			}
			metadata["custom_attributes"] = .list(custom)
		}
		if paragraph["text_lists"] != nil || paragraph["text_list"] != nil {
			try resetLists(updated, in: (original.string as NSString).paragraphRange(for: selection), metadata: &metadata)
		}
		try save(updated, metadata: metadata)
		return copies
	}

	private func changeFont(_ input: NativeEditValue, from original: NSFont) throws -> NSFont {
		guard case let .object(changes) = input, !changes.isEmpty, Set(changes.keys).isSubset(of: ["name", "family", "size", "bold", "italic"]),
		      changes["name"] == nil || changes["family"] == nil,
		      let size = (changes["size"] ?? .number(original.pointSize)).double, size > 0
		else {
			throw NativeSemanticError.invalidValue(path: path, expected: "font name or family, positive size, bold and/or italic")
		}
		let manager = NSFontManager.shared
		var font = manager.convert(original, toSize: size)
		if let requested = changes["name"] ?? changes["family"] {
			guard let name = requested.string, let match = NSFont(name: name, size: size) else {
				throw NativeEditIssue(.unavailableDependency, "Install the requested font before using it.", path: path)
			}
			font = match
		}
		for (key, mask) in [("bold", NSFontTraitMask.boldFontMask), ("italic", .italicFontMask)] {
			if let toggle = changes[key] {
				guard case let .boolean(on) = toggle else { throw NativeSemanticError.invalidValue(path: path, expected: "boolean \(key) setting") }
				font = on ? manager.convert(font, toHaveTrait: mask) : manager.convert(font, toNotHaveTrait: mask)
				guard manager.traits(of: font).contains(mask) == on else {
					throw NativeEditIssue(.unavailableDependency, "The selected font does not provide the requested \(key) variant.", path: path)
				}
			}
		}
		return font
	}

	private static func changeParagraph(_ result: NSMutableParagraphStyle, using style: NSParagraphStyle, keys: Set<String>) {
		if keys.contains("alignment") {
			result.alignment = style.alignment
		}
		if keys.contains("first_line_head_indent") {
			result.firstLineHeadIndent = style.firstLineHeadIndent
		}
		if keys.contains("head_indent") {
			result.headIndent = style.headIndent
		}
		if keys.contains("tail_indent") {
			result.tailIndent = style.tailIndent
		}
		if keys.contains("line_height_multiple") {
			result.lineHeightMultiple = style.lineHeightMultiple
		}
		if keys.contains("maximum_line_height") {
			result.maximumLineHeight = style.maximumLineHeight
		}
		if keys.contains("minimum_line_height") {
			result.minimumLineHeight = style.minimumLineHeight
		}
		if keys.contains("line_spacing") {
			result.lineSpacing = style.lineSpacing
		}
		if keys.contains("paragraph_spacing") {
			result.paragraphSpacing = style.paragraphSpacing
		}
		if keys.contains("paragraph_spacing_before") {
			result.paragraphSpacingBefore = style.paragraphSpacingBefore
		}
		if keys.contains("tab_stops") {
			result.tabStops = style.tabStops
		}
		if keys.contains("default_tab_interval") {
			result.defaultTabInterval = style.defaultTabInterval
		}
		if keys.contains("text_list") || keys.contains("text_lists") {
			result.textLists = style.textLists
		}
	}
}
