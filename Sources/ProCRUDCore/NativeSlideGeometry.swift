import Foundation
import Loro

extension NativeSlideEditor {
	private var canvas: CGRect {
		.init(x: 0, y: 0, width: slide.size.width, height: slide.size.height)
	}

	func frame(_ index: Int) -> CGRect {
		let bounds = slide.elements[index].element.bounds
		return .init(x: bounds.origin.x, y: bounds.origin.y, width: bounds.size.width, height: bounds.size.height)
	}

	func extent(_ selection: [Int]) -> CGRect {
		selection.reduce(CGRect.null) { $0.union(frame($1)) }
	}

	private func setFrame(_ frame: CGRect, at index: Int) throws {
		guard frame.size.width > 0, frame.size.height > 0, !frame.isInfinite, !frame.isNull,
		      [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
		else {
			throw NativeSemanticError.invalidValue(path: path + "/elements", expected: "finite bounds of positive size")
		}
		if self.frame(index) == frame {
			return
		}
		let bounds: Value = .map([
			"origin": .map(["x": .number(frame.minX), "y": .number(frame.minY)]),
			"size": .map(["width": .number(frame.width), "height": .number(frame.height)]),
		])
		let element = try graphics(index)
		try NativeSubgraph().update(["bounds": bounds], in: element, type: "rv.data.Graphics.Element")
		let shape = slide.elements[index].element.path.shape
		if frame.size != self.frame(index).size, shape.type == .roundedRectangle {
			let curve = try NativeShape.roundedRectangle.path(.object(["roundness": .number(shape.roundedRectangle.roundness)]), size: frame.size).object(at: path)
			let stored = try NativeContainerAccess.map(element, keys: ["path"])
			try NativeSubgraph().update(["points": curve.required("points", at: path)], in: stored, type: "rv.data.Graphics.Path")
		}
	}

	func resize(_ size: CGSize, scale: Bool) throws {
		guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
			throw NativeSemanticError.invalidValue(path: path, expected: "positive canvas size")
		}
		var changes: [String: Value] = ["size": .map(["width": .number(size.width), "height": .number(size.height)])]
		if scale {
			guard slide.size.width > 0, slide.size.height > 0 else {
				throw NativeSemanticError.invalidValue(path: path, expected: "an original canvas size for scaling")
			}
			let x = size.width / slide.size.width, y = size.height / slide.size.height
			try transform(Array(slide.elements.indices), around: .zero, dx: 0, dy: 0, sx: x, sy: y)
			if let guides = try value.optional("guidelines")?.array(at: path) {
				changes["guidelines"] = try .list(guides.enumerated().map { i, value in
					var item = try value.object(at: path)
					let guide = slide.guidelines[i]
					item["location"] = .number(guide.location * (guide.orientation == .horizontal ? y : x))
					return .map(item)
				})
			}
		}
		try NativeSubgraph().update(changes, in: native, type: "rv.data.Slide")
	}

	func transform(_ selection: [Int], around origin: CGPoint, dx: Double, dy: Double, sx: Double, sy: Double) throws {
		for index in selection {
			let old = frame(index)
			let x = origin.x + (old.minX - origin.x) * sx + dx
			let y = origin.y + (old.minY - origin.y) * sy + dy
			try setFrame(.init(x: x, y: y, width: old.width * sx, height: old.height * sy), at: index)
		}
	}

	func align(_ selection: [Int], _ alignment: NativeSlideEdit.Alignment, canvas: Bool) throws {
		let bounds = canvas ? self.canvas : extent(selection)
		guard bounds.width > 0, bounds.height > 0, canvas || selection.count > 1 else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a sized canvas or at least two selected elements")
		}
		if alignment == .distributeHorizontally || alignment == .distributeVertically {
			let horizontal = alignment == .distributeHorizontally
			guard selection.count >= 2 else { throw NativeSemanticError.invalidValue(path: path, expected: "at least two elements to distribute") }
			let order = selection.sorted { a, b in
				let left = frame(a), right = frame(b)
				return horizontal ? left.minX < right.minX : left.minY < right.minY
			}
			let used = order.map(frame).reduce(0) { $0 + (horizontal ? $1.width : $1.height) }
			let gap = ((horizontal ? bounds.width : bounds.height) - used) / Double(order.count - 1)
			var cursor = horizontal ? bounds.minX : bounds.minY
			for index in order {
				var item = frame(index)
				if horizontal {
					item.origin.x = cursor
				} else {
					item.origin.y = cursor
				}
				try setFrame(item, at: index)
				cursor += (horizontal ? item.width : item.height) + gap
			}
			return
		}
		for index in selection {
			var item = frame(index)
			switch alignment {
			case .left: item.origin.x = bounds.minX
			case .center: item.origin.x = bounds.midX - item.width / 2
			case .right: item.origin.x = bounds.maxX - item.width
			case .top: item.origin.y = bounds.minY
			case .middle: item.origin.y = bounds.midY - item.height / 2
			case .bottom: item.origin.y = bounds.maxY - item.height
			case .distributeHorizontally, .distributeVertically: break
			}
			try setFrame(item, at: index)
		}
	}
}
