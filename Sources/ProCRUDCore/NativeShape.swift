import Foundation

public enum NativeShape: String, CaseIterable, Codable, Sendable {
	case rectangle, ellipse, triangle, rightTriangle, diamond, star, polygon, custom, arrow, doubleArrow, roundedRectangle

	typealias Value = NativeWorkspaceValue

	/// ProPresenter stores both the shape's adjustable parameters and the
	/// normalized editable curve, including handles for straight segments.
	func path(_ options: NativeEditValue?, size: CGSize) throws -> Value {
		guard case let .object(fields) = options ?? .object([:]) else {
			throw NativeSemanticError.invalidValue(path: "/options", expected: "shape options")
		}
		var keys: Set<String> = []
		func number(_ key: String, default fallback: Double, range: ClosedRange<Double>) throws -> Double {
			keys.insert(key)
			guard let n = (fields[key] ?? .number(fallback)).double, range.contains(n) else {
				throw NativeSemanticError.invalidValue(path: "/options/" + key, expected: "value in \(range)")
			}
			return n
		}
		typealias Point = (Double, Double)
		func point(_ p: Point) -> Value {
			.map(["x": .number(p.0), "y": .number(p.1)])
		}
		func vertex(_ p: Point, _ before: Point? = nil, _ after: Point? = nil) -> Value {
			.map(["point": point(p), "q0": point(before ?? p), "q1": point(after ?? p), "curved": .boolean(before != nil || after != nil)])
		}
		var additional: Value = .null
		var points: [Value] = []
		var closed = true
		func polygon(_ values: [Point]) {
			points = values.map { vertex($0) }
		}
		let code: Int64
		let k = 4 * (sqrt(2.0) - 1) / 3
		switch self {
		case .rectangle:
			code = 1
			polygon([(0, 0), (1, 0), (1, 1), (0, 1)])
		case .ellipse:
			code = 2
			let a = 0.5 - k / 2, b = 0.5 + k / 2
			points = [vertex((0.5, 0), (a, 0), (b, 0)), vertex((1, 0.5), (1, a), (1, b)),
			          vertex((0.5, 1), (b, 1), (a, 1)), vertex((0, 0.5), (0, b), (0, a))]
		case .triangle:
			code = 3
			polygon([(0, 1), (0.5, 0), (1, 1)])
		case .rightTriangle:
			code = 4
			polygon([(0, 0), (1, 1), (0, 1)])
		case .diamond:
			code = 5
			polygon([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
		case .star, .polygon:
			code = self == .star ? 6 : 7
			keys.insert("count")
			guard let count = (fields["count"] ?? .integer(self == .star ? 5 : 6)).int, (3 ... 4096).contains(count) else {
				throw NativeSemanticError.invalidValue(path: "/options/count", expected: "3 to 4096 sides or points")
			}
			let radius: Double
			if self == .star {
				radius = try number("innerRadius", default: 0.5, range: 0 ... 1)
				additional = NativeContentFactory.union("star", .map(["number_points": .integer(Int64(count)), "inner_radius": .number(radius)]))
			} else {
				radius = 1
				additional = NativeContentFactory.union("polygon", .map(["number_sides": .integer(Int64(count))]))
			}
			let total = self == .star ? count * 2 : count
			for index in 0 ..< total {
				let angle = 2 * Double.pi * Double(index) / Double(total)
				let length = index.isMultiple(of: 2) ? 0.5 : radius / 2
				points.append(vertex((0.5 + sin(angle) * length, 0.5 - cos(angle) * length)))
			}
		case .custom:
			code = 8
			keys = ["closed", "points"]
			guard case let .boolean(close) = fields["closed"] ?? .boolean(true),
			      case let .array(input) = fields["points"], input.count >= 2
			else {
				throw NativeSemanticError.invalidValue(path: "/options", expected: "closed flag and at least two custom points")
			}
			closed = close
			for item in input {
				guard case let .object(values) = item, Set(values.keys).isSubset(of: ["x", "y", "q0", "q1"]),
				      let x = values["x"]?.double, let y = values["y"]?.double
				else {
					throw NativeSemanticError.invalidValue(path: "/options/points", expected: "x, y and optional q0 and q1 handles")
				}
				func handle(_ key: String) throws -> Point? {
					guard let value = values[key] else { return nil }
					guard case let .array(pair) = value, pair.count == 2, let x = pair[0].double, let y = pair[1].double else {
						throw NativeSemanticError.invalidValue(path: "/options/points/" + key, expected: "[x, y]")
					}
					return (x, y)
				}
				try points.append(vertex((x, y), handle("q0"), handle("q1")))
			}
		case .arrow, .doubleArrow:
			code = self == .arrow ? 9 : 10
			let x = try number("x", default: 0.75, range: (self == .arrow ? 0 : 0.5) ... 1)
			let y = try number("y", default: 0.25, range: 0 ... 0.5)
			additional = NativeContentFactory.union("arrow", .map(["corner": point((x, y))]))
			let right: [Point] = [(x, y), (x, 0), (1, 0.5), (x, 1), (x, 1 - y)]
			polygon(self == .arrow ? [(0, y)] + right + [(0, 1 - y)] : [(0, 0.5), (1 - x, 0), (1 - x, y)] + right + [(1 - x, 1 - y), (1 - x, 1)])
		case .roundedRectangle:
			code = 11
			let r = try number("roundness", default: 0.2, range: 0 ... 0.5)
			additional = NativeContentFactory.union("rounded_rectangle", .map(["roundness": .number(r)]))
			// The radius is relative to the shorter edge. A resize regenerates
			// the two normalized axes to retain a circular corner.
			guard size.width > 0, size.height > 0 else {
				throw NativeSemanticError.invalidValue(path: "/bounds", expected: "positive dimensions for a rounded rectangle")
			}
			let radius = r * min(size.width, size.height)
			let x = radius / size.width, y = radius / size.height
			let a = x * (1 - k), b = y * (1 - k)
			points = [vertex((x, 0), (a, 0)), vertex((1 - x, 0), nil, (1 - a, 0)), vertex((1, y), (1, b)), vertex((1, 1 - y), nil, (1, 1 - b)),
			          vertex((1 - x, 1), (1 - a, 1)), vertex((x, 1), nil, (a, 1)), vertex((0, 1 - y), (0, 1 - b)), vertex((0, y), nil, (0, b))]
		}
		guard Set(fields.keys).isSubset(of: keys) else { throw NativeSemanticError.invalidValue(path: "/options", expected: "only \(keys.sorted()) for \(rawValue)") }
		return .map(["closed": .boolean(closed), "points": .list(points), "shape": .map(["type": .integer(code), "AdditionalData": additional])])
	}
}
