import Foundation
import Loro

/// Pattern UUIDs identify built-ins, including patterns with no overridable
/// properties. The client stream contains only saved overrides.
public enum NativeTestPattern: String, Codable, Sendable, CaseIterable {
	case audioVideoSync, blendGrid, colorBars, focus, grayscale, lines, logoBounce, radar, solidColor, text

	public struct Definition: Encodable, Sendable {
		public let pattern: NativeTestPattern
		public let id: String
		public let properties: [Property]
	}

	public struct Property: Encodable, Sendable {
		public let name: String
		public let member: String
		public let localizationKey: String
		public var parent: String? {
			name == "gridSpacing" ? "showGrid" : nil
		}
	}

	public var definition: Definition {
		func property(_ name: String, _ member: String, _ key: String) -> Property {
			.init(name: name, member: member + "_property", localizationKey: key + "_label")
		}
		func grid(_ prefix: String) -> [Property] {
			[property("showGrid", "bool", prefix + "_TEST_PATTERN_SHOW_GRID"), property("gridSpacing", "int", prefix + "_TEST_PATTERN_GRID_SPACING")]
		}
		let id: String
		let properties: [Property]
		switch self {
		case .audioVideoSync:
			id = "8C5454BF-F172-442E-9E75-7A4B987B4F56"
			properties = []
		case .blendGrid:
			id = "14101144-6137-4D46-AA9B-60EE5C8C7C44"
			properties = grid("BLEND_GRID") + [
				property("centerCircle", "bool", "BLEND_GRID_TEST_PATTERN_SHOW_CENTER_CIRCLE"),
				property("centerLines", "bool", "BLEND_GRID_TEST_PATTERN_SHOW_CENTER_LINES"),
				property("invert", "bool", "BLEND_GRID_TEST_PATTERN_INVERT_COLORS"),
			]
		case .colorBars:
			id = "47B7533A-4561-444C-896A-952BA32F32AC"
			properties = []
		case .focus:
			id = "89E1B5CB-AA25-44E1-B3CD-F713547AEF1C"
			properties = grid("FOCUS")
		case .grayscale:
			id = "280CB75A-7D02-4D2B-AD54-2696C4B2B391"
			properties = []
		case .lines:
			id = "FAE0EA45-C99E-4351-BEF6-B6140BC7E6CB"
			properties = [
				property("lineColor", "color", "LINES_TEST_PATTERN_COLOR"),
				property("backgroundColor", "color", "LINES_TEST_PATTERN_BACKGROUND_COLOR"),
				property("speed", "double", "LINES_TEST_PATTERN_SPEED"),
			]
		case .logoBounce:
			id = "E823F7A0-FAEA-43AD-9C3B-2B2C8AC7BAF0"
			properties = [property("speed", "double", "LOGO_BOUNCE_TEST_PATTERN_SPEED")]
		case .radar:
			id = "2A012A27-D42E-4A4D-B505-740E88AE40B3"
			properties = [
				property("radarColor", "color", "RADAR_TEST_PATTERN_RADAR_COLOR"),
				property("backgroundColor", "color", "RADAR_TEST_PATTERN_BACKGROUND_COLOR"),
			] + grid("RADAR") + [property("speed", "double", "RADAR_TEST_PATTERN_SPEED")]
		case .solidColor:
			id = "0F80D3DC-3915-4567-8A68-8BF815215C3A"
			// The stored key in 22.2 uses three consecutive Ts.
			properties = [property("color", "color", "SOLID_COLOR_TEST_PATTTERN_COLOR")]
		case .text:
			id = "2E877B73-EE0F-4B0D-80E3-23804D14FF26"
			properties = [property("text", "string", "TEXT_TEST_PATTERN_TEXT"), property("font", "font", "TEXT_TEST_PATTERN_FONT")]
		}
		return .init(pattern: self, id: id, properties: properties)
	}

	public static let catalog = allCases.map(\.definition)
}

public enum NativeTestPatternEdit: Codable, Equatable, Sendable {
	public enum Location: Codable, Equatable, Sendable {
		case all, audience, stage, screen(UUID)
	}

	public enum Logo: String, Codable, Sendable {
		case none, proPresenter, user
	}

	case configure(NativeTestPattern, properties: [String: NativeEditValue], location: Location?, logo: Logo?, identify: Bool?)
	case reset(NativeTestPattern)
}

extension NativeObjectEditor {
	func pattern(_ edit: NativeTestPatternEdit) throws {
		switch edit {
		case let .reset(pattern):
			try updateRow("/root/patterns", matching: { $0["uuid"] == .string(pattern.definition.id) }, changes: nil)
		case let .configure(pattern, properties, location, logo, identify):
			let info = pattern.definition
			guard Set(properties.keys).isSubset(of: info.properties.map(\.name)) else {
				throw NativeSemanticError.invalidValue(path: "/properties", expected: "properties from workspace test-patterns for " + pattern.rawValue)
			}
			let state = try resolve("/root/state")
			var selection: [String: Value] = ["test_pattern_id": .string(info.id)]
			if state.value == nil || state.value == .null {
				selection["display_location"] = .integer(0)
				selection["specific_screen"] = .null
				selection["logo_type"] = .integer(0)
				selection["identify_screens"] = .boolean(false)
				selection["user_logo_location"] = .null
			}
			if let location {
				selection["specific_screen"] = .null
				switch location {
				case .all: selection["display_location"] = .integer(0)
				case .audience: selection["display_location"] = .integer(1)
				case .stage: selection["display_location"] = .integer(2)
				case let .screen(id):
					selection["display_location"] = .integer(3)
					selection["specific_screen"] = .string(id.uuidString)
				}
			}
			if let logo {
				if logo == .user, try state.value?.object(at: state.path).optional("user_logo_location") == nil {
					throw NativeEditIssue(.unavailableDependency, "Link a custom logo at /root/state/user_logo_location before selecting it.")
				}
				selection["logo_type"] = .integer(logo == .none ? 0 : logo == .proPresenter ? 1 : 2)
			}
			if let identify {
				selection["identify_screens"] = .boolean(identify)
			}
			if state.value == nil || state.value == .null {
				try assign(.map(selection), to: state)
			} else {
				try update(selection, at: state)
			}
			guard !properties.isEmpty else { return }
			let path = "/root/patterns/@" + info.id + "/properties"
			let collection = try resolve("/root/patterns")
			if try row(collection.path, matching: { $0["uuid"] == .string(info.id) }) == nil {
				guard properties.values.contains(where: { $0 != .null }) else { return }
				try insert(.map(["uuid": .string(info.id), "name_localization_key": .string(""), "properties": .list([])]), in: collection, after: nil)
			}
			for property in info.properties {
				guard let input = properties[property.name] else { continue }
				if let parent = property.parent, let definition = info.properties.first(where: { $0.name == parent }) {
					guard properties[parent] != .null || input == .null else {
						throw NativeSemanticError.invalidValue(path: "/properties/" + property.name, expected: "a grid override without resetting its parent")
					}
					var existing = try row(path, matching: { $0["name_localization_key"] == .string(definition.localizationKey) })
					if existing == nil, input != .null {
						try setPatternProperty(definition, .boolean(true), at: path)
						existing = try row(path, matching: { $0["name_localization_key"] == .string(definition.localizationKey) })
					}
					if let existing {
						try setPatternProperty(property, input, at: existing.path + "/PropertyType/" + definition.member + "/dependent_properties")
					}
				} else {
					try setPatternProperty(property, input, at: path)
				}
			}
		}
	}

	private func setPatternProperty(_ property: NativeTestPattern.Property, _ input: NativeEditValue, at path: String) throws {
		let matches: ([String: Value]) -> Bool = { $0["name_localization_key"] == .string(property.localizationKey) }
		if input == .null {
			try updateRow(path, matching: matches, changes: nil)
			return
		}
		if property.name == "speed", let speed = input.double, !(0 ... 100).contains(speed) {
			throw NativeSemanticError.invalidValue(path: "/properties/speed", expected: "speed 0 to 100")
		}
		if property.name == "gridSpacing", let value = input.double, value <= 0 {
			throw NativeSemanticError.invalidValue(path: "/properties/gridSpacing", expected: "positive spacing")
		}
		if let existing = try row(path, matching: matches) {
			let fieldPath = existing.path + "/PropertyType/" + property.member + "/value"
			let target = try resolve(fieldPath)
			guard let field = target.field else { throw NativeSemanticError.invalidValue(path: fieldPath, expected: property.member) }
			let builder = try NativeValueBuilder(schema: .nativeWorkspace())
			let replacement = try builder.value(input, field: field, path: fieldPath)
			// Color and font are atomic values. Patch only supplied members so a
			// size or opacity edit keeps the rest of the current override.
			if case let .object(members) = input, case let .map(update) = replacement, case let .map(current) = target.value {
				let changes = update.filter { members[$0.key] != nil }
				try assign(.map(current.merging(changes) { _, new in new }), to: target)
			} else {
				try assign(replacement, to: target)
			}
		} else {
			let data = NativeEditValue.object(["name_localization_key": .string(property.localizationKey), property.member: .object(["value": input])])
			let changes = try NativeValueBuilder(schema: .nativeWorkspace()).message(data, type: "rv.data.TestPatternDocument.TestPatternData.Property", path: path).object(at: path)
			try updateRow(path, matching: matches, changes: changes)
		}
	}
}
