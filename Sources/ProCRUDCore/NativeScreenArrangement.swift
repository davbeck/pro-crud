import Foundation

public enum NativeScreenArrangement: String, Codable, Sendable {
	case single, mirror, grouped, edgeBlend
}

extension NativeWorkspaceDraft {
	mutating func checkCornerPins(_ arrangement: NativeWorkspaceValue, screen: UUID) throws {
		let path = "/root/pro_screens/@" + screen.uuidString + "/Arrangement"
		let body = try arrangement.tagged(at: path).value.object(at: path)
		for item in try body.required("screens", at: path).array(at: path) {
			let part = try item.object(at: path)
			guard part["corner_pinning_enabled"] == .boolean(true),
			      case let .map(rect) = part["subscreen_unit_rect"], case let .map(size) = rect["size"],
			      case let .number(width) = size["width"], case let .number(height) = size["height"],
			      width < 1 || height < 1 else { continue }
			warnings.append(.init(code: .croppedCornerPins, path: path, message: "ProPresenter 22.2 can rescale corner pin offsets when inspecting a cropped output. Check the local canvas size and offsets in Screen Configuration."))
			return
		}
	}
}

extension NativeScreenConfiguration {
	func arrange(_ mode: NativeScreenArrangement, parts: [UUID], size: CGSize, rows: Int?, overlap: Int?, route: NativeNode) throws -> (Value, CGSize) {
		guard !parts.isEmpty, Set(parts).count == parts.count, (mode == .single) == (parts.count == 1), role == .audience || mode == .single,
		      (mode == .grouped) == (rows != nil), overlap == nil || mode == .edgeBlend
		else {
			throw NativeSemanticError.invalidValue(path: "/parts", expected: "one part for single, multiple distinct audience outputs otherwise, rows for grouped and overlap only for edgeBlend")
		}
		let device = try Self(screen: screen, name: name, role: role, size: size)
		guard let arrangement = try route.value?.object(at: route.path).required("Arrangement", at: route.path).tagged(at: route.path) else {
			throw NativeSemanticError.invalidValue(path: route.path, expected: "a local output arrangement")
		}
		let previous = try arrangement.value.object(at: route.path)
		let existing = try previous.required("screens", at: route.path).array(at: route.path)
		var selected: [UUID: [String: Value]] = [:]
		for item in existing {
			guard let id = item.nativeID, selected[id] == nil else { throw NativeSemanticError.invalidValue(path: route.path, expected: "distinct output identities") }
			selected[id] = try item.object(at: route.path)
		}
		let count = parts.count
		let rowCount = rows ?? 1
		guard rowCount > 0, count % rowCount == 0 else { throw NativeSemanticError.invalidValue(path: "/rows", expected: "a grid with one part per cell") }
		let columns = mode == .mirror ? 1 : count / rowCount
		let gap = mode == .edgeBlend ? CGFloat(overlap ?? Int(size.width / 10)) : 0
		guard gap >= 0, gap < size.width else { throw NativeSemanticError.invalidValue(path: "/overlap", expected: "overlap smaller than the part width") }
		let total = CGSize(width: size.width * CGFloat(columns) - gap * CGFloat(columns - 1), height: size.height * CGFloat(rowCount))
		_ = try Self(screen: screen, name: name, role: role, size: total)
		let outputs = try parts.enumerated().map { index, id -> Value in
			var part = try selected[id] ?? device.outputPart(id, output: .unassigned)
			let x = CGFloat(index % columns) * (size.width - gap)
			let y = mode == .mirror ? 0 : CGFloat(index / columns) * size.height
			part["bounds"] = .map(["size": Self.dimensions(size), "origin": .map(["x": .number(x), "y": .number(y)])])
			let flags: Int64 = mode == .edgeBlend ? (index > 0 ? 1 : 0) | (index < count - 1 ? 2 : 0) : 0
			part["blended_edges"] = .integer(flags)
			return .map(part)
		}
		var body = ["screens": Value.list(outputs)]
		let tag: String
		switch mode {
		case .single, .mirror: tag = "arrangement_single"
		case .grouped:
			tag = "arrangement_combined"
			body["rows"] = .integer(Int64(rowCount))
			body["columns"] = .integer(Int64(columns))
		case .edgeBlend:
			tag = "arrangement_edge_blend"
			let old = try previous.optional("edge_blends")?.array(at: route.path) ?? []
			body["screen_count"] = .integer(Int64(count))
			body["edge_blends"] = try .list(zip(parts, parts.dropFirst()).map { left, right in
				try edge(left: left, right: right, retaining: old)
			})
		}
		return (Factory.union(tag, .map(body)), total)
	}

	private func edge(left: UUID, right: UUID, retaining previous: [Value]) throws -> Value {
		for item in previous {
			let edge = try item.object(at: "/edge_blends")
			if edge.optional("left_screen")?.nativeID == left, edge.optional("right_screen")?.nativeID == right {
				return item
			}
		}
		let id = NativeIdentityCopy.derived(screen, "edge/\(left)/\(right)")
		func reference(_ id: UUID, active: Bool) -> Value {
			.map(["uuid": Factory.id(id), "mode": .integer(0), "gamma": .number(0), "intensity": .number(active ? 1 : 0), "radius": .number(active ? 1 : 0)])
		}
		return .map([
			"uuid": Factory.id(id), "left_screen": reference(left, active: true), "right_screen": reference(right, active: true),
			"top_screen": reference(NativeIdentityCopy.derived(id, "top"), active: false),
			"bottom_screen": reference(NativeIdentityCopy.derived(id, "bottom"), active: false),
		])
	}
}
