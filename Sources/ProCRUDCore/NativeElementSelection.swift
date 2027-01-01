import Foundation

public struct NativeElementProperties: Codable, Sendable, Equatable {
	public enum Axis: String, Codable, Sendable { case horizontal, vertical, both }
	public let locked: Bool?
	public let aspectRatioLocked: Bool?
	public let hidden: Bool?
	public let opacity: Double?
	public let rotation: Double?
	public let flip: Axis?
	public init(locked: Bool? = nil, aspectRatioLocked: Bool? = nil, hidden: Bool? = nil, opacity: Double? = nil, rotation: Double? = nil, flip: Axis? = nil) {
		self.locked = locked
		self.aspectRatioLocked = aspectRatioLocked
		self.hidden = hidden
		self.opacity = opacity
		self.rotation = rotation
		self.flip = flip
	}
}

public enum NativeLayerPosition: String, Codable, Sendable {
	case forward, backward, front, back
}

extension NativeSlideEditor {
	func updateElements(_ ids: [UUID]?, properties: NativeElementProperties) throws {
		let selected = try ids.map(indices) ?? Array(slide.elements.indices)
		var changes = [String: Value]()
		changes["locked"] = properties.locked.map(Value.boolean)
		changes["aspect_ratio_locked"] = properties.aspectRatioLocked.map(Value.boolean)
		changes["hidden"] = properties.hidden.map(Value.boolean)
		if let opacity = properties.opacity {
			guard (0 ... 1).contains(opacity) else { throw NativeSemanticError.invalidValue(path: path + "/opacity", expected: "opacity between 0 and 1") }
			changes["opacity"] = .number(opacity)
		}
		if let rotation = properties.rotation {
			guard rotation.isFinite else { throw NativeSemanticError.invalidValue(path: path + "/rotation", expected: "finite rotation in degrees") }
			changes["rotation"] = .number(rotation)
		}
		guard !changes.isEmpty || properties.flip != nil else { throw NativeEditIssue(.manifest, "Choose at least one element property.") }
		let subgraph = try NativeSubgraph()
		for index in selected {
			if let flip = properties.flip {
				let mode = slide.elements[index].element.flipMode.rawValue
				guard (0 ... 3).contains(mode) else { throw NativeSemanticError.unsupportedNode(path: path, kind: "unknown flip mode") }
				let toggle = switch flip { case .vertical: 1;case .horizontal: 2;case .both: 3 }
				changes["flipMode"] = .integer(Int64(mode ^ toggle))
			}
			try subgraph.update(changes, in: graphics(index), type: "rv.data.Graphics.Element")
		}
	}

	func arrange(_ ids: [UUID], position: NativeLayerPosition) throws {
		let selected = try Set(indices(ids))
		let old = try value.required("elements", at: path).array(at: path)
		var order = Array(old.indices)
		switch position {
		case .front: order = order.filter(selected.contains) + order.filter { !selected.contains($0) }
		case .back: order = order.filter { !selected.contains($0) } + order.filter(selected.contains)
		case .forward:
			for i in order.indices.dropFirst() where selected.contains(order[i]) && !selected.contains(order[i - 1]) {
				order.swapAt(i, i - 1)
			}
		case .backward:
			for i in order.indices.dropLast().reversed() where selected.contains(order[i]) && !selected.contains(order[i + 1]) {
				order.swapAt(i, i + 1)
			}
		}
		try NativeSubgraph().update(["elements": .list(order.map { old[$0] })], in: native, type: "rv.data.Slide")
	}
}
