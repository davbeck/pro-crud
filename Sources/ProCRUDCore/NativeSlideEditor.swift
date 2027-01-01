import Foundation
import Loro
import ProPresenterProto

public struct NativeSlideEdit: Codable, Sendable, Equatable {
	public let path: String
	public let change: Change

	public init(_ path: String, _ change: Change) {
		self.path = path
		self.change = change
	}

	public enum Alignment: String, Codable, Sendable {
		case left, center, right, top, middle, bottom, distributeHorizontally, distributeVertically
	}

	public enum Change: Codable, Sendable, Equatable {
		case addText(id: UUID, name: String, bounds: CGRect, content: NativeSlideTextContent, after: UUID?)
		case addShape(id: UUID, name: String, bounds: CGRect, shape: NativeShape, options: NativeEditValue?, color: NativeEditValue?, after: UUID?)
		case shape(elements: [UUID], shape: NativeShape, options: NativeEditValue?)
		case text(element: UUID, content: NativeSlideTextContent)
		case format(element: UUID, range: Range<Int>?, style: NativeEditValue)
		case replaceText(element: UUID, range: Range<Int>, content: NativeSlideTextContent)
		case attribute(element: UUID, range: Range<Int>, key: String, value: NativeEditValue)
		case background(color: NativeEditValue?)
		case resize(size: CGSize, scale: Bool)
		case resizeContent(size: CGSize)
		case properties(elements: [UUID]?, NativeElementProperties)
		case arrange(elements: [UUID], position: NativeLayerPosition)
		case transform(elements: [UUID], dx: Double, dy: Double, scaleX: Double, scaleY: Double)
		case align(elements: [UUID], alignment: Alignment, canvas: Bool)
		case layer(elements: [UUID], after: UUID?)
		case copy(source: NativeStreamKey, path: String, elements: [UUID], namespace: UUID, after: UUID?)
		case remove(elements: [UUID])
		case setDataLink(element: UUID, kind: NativeDataLinkKind, target: UUID? = nil, payload: NativeEditValue = .object([:]), occurrence: String? = nil)
		case removeDataLink(element: UUID, kind: NativeDataLinkKind, occurrence: String? = nil)
		case delivery(element: UUID, initiallyVisible: Int?, mode: NativeDeliveryMode = .bullet)
		case build(element: UUID, side: NativeBuildSide, build: UUID, start: NativeBuildStart, delay: Double, transition: NativeEditValue?)
		case removeBuild(element: UUID, side: NativeBuildSide)
		case order([UUID])
	}
}

/// A base Slide can occur under a Presentation, Theme, prop, stage layout,
/// mask or a nested action. Storage and identity rules are the same.
struct NativeSlideEditor {
	typealias Value = NativeWorkspaceValue
	typealias Content = NativeContentFactory
	struct Result {
		var assigned: [String: UUID] = [:]
		var remapped: [UUID: UUID] = [:]
		var media = Set<UUID>()
	}

	let editor: NativeObjectEditor
	let node: NativeNode
	let path: String
	let native: LoroMap
	let value: [String: Value]
	let slide: Rv_Data_Slide
	let builder: NativeValueBuilder

	init(editor: NativeObjectEditor, path: String) throws {
		try self.init(editor: editor, node: editor.resolve(path, as: "rv.data.Slide"))
	}

	init(editor: NativeObjectEditor, node: NativeNode) throws {
		let path = node.path
		guard let raw = node.value, let native = try node.slot(in: editor.document).map else {
			throw NativeSemanticError.invalidValue(path: path, expected: "an existing base Slide")
		}
		self.editor = editor
		self.node = node
		self.path = path
		self.native = native
		value = try raw.object(at: path)
		builder = try .init(schema: .nativeWorkspace())
		var encoder = NativeProtobufEncoder(schema: builder.schema)
		slide = try Rv_Data_Slide(serializedBytes: encoder.encode(raw, message: "rv.data.Slide", path: path))
	}

	func index(_ id: UUID) throws -> Int {
		let matches = slide.elements.indices.filter { UUID(uuidString: slide.elements[$0].element.uuid.string) == id }
		guard matches.count == 1, let index = matches.first else {
			throw NativeSemanticError.invalidValue(path: path + "/elements/@\(id)", expected: "one native element")
		}
		return index
	}

	func indices(_ ids: [UUID]) throws -> [Int] {
		guard !ids.isEmpty, Set(ids).count == ids.count else {
			throw NativeSemanticError.invalidValue(path: path + "/elements", expected: "one or more distinct element IDs")
		}
		return try ids.map(index)
	}

	func elementMap(_ index: Int) throws -> LoroMap {
		guard let map = native.get(key: "elements")?.asLoroMovableList()?.get(index: UInt32(index))?.asLoroMap() else {
			throw NativeSemanticError.invalidValue(path: path + "/elements", expected: "native element map")
		}
		return map
	}

	func graphics(_ index: Int) throws -> LoroMap {
		try NativeContainerAccess.map(elementMap(index), keys: ["element"])
	}

	func color(_ input: NativeEditValue) throws -> Value {
		try builder.color(input, path: path)
	}

	func apply(_ change: NativeSlideEdit.Change, context: NativeWorkspaceSnapshot) throws -> Result {
		var result = Result()
		switch change {
		case let .addText(id, name, bounds, content, after):
			let string: String
			switch content {
			case let .text(text): string = text
			case .rtf: string = ""
			}
			let element = try Content.element(id, bounds: bounds, name: name, text: string)
			try add(element, after: after)
			if case .rtf = content {
				let updated = try Self(editor: editor, path: path)
				try NativeTextEditing.replace(content, elementID: id, slide: updated.slide, native: native)
			}
			result.assigned["element"] = id
		case let .addShape(id, name, bounds, shape, options, fill, after):
			var element = try Content.element(id, bounds: bounds, name: name, text: nil, info: 0, fill: fill.map(color) ?? Content.white).object(at: path)
			var graphic = try element.required("element", at: path).object(at: path)
			graphic["path"] = try shape.path(options, size: bounds.size)
			element["element"] = .map(graphic)
			try add(.map(element), after: after)
			result.assigned["element"] = id
		case let .shape(ids, shape, options):
			for i in try indices(ids) {
				let curve = try shape.path(options, size: frame(i).size)
				try NativeSubgraph().update(["path": curve], in: graphics(i), type: "rv.data.Graphics.Element")
			}
		case let .text(id, content): try NativeTextEditing.replace(content, elementID: id, slide: slide, native: native)
		case let .format(id, range, style): result.media = try NativeRichText(owner: self, id: id, range: range).format(style)
		case let .replaceText(id, range, content): try NativeRichText(owner: self, id: id, range: range).replace(content)
		case let .attribute(id, range, key, value): result.media = try NativeRichText(owner: self, id: id, range: range).attribute(key, value: value)
		case let .background(input):
			try NativeSubgraph().update(["draws_background_color": .boolean(input != nil), "background_color": input.map(color) ?? .null], in: native, type: "rv.data.Slide")
		case let .resize(size, scale): try resize(size, scale: scale)
		case let .resizeContent(size): try resizeContent(size)
		case let .transform(ids, dx, dy, sx, sy):
			let selection = try indices(ids)
			try transform(selection, around: extent(selection).origin, dx: dx, dy: dy, sx: sx, sy: sy)
		case let .align(ids, alignment, canvas): try align(indices(ids), alignment, canvas: canvas)
		case let .properties(ids, properties): try updateElements(ids, properties: properties)
		case let .arrange(ids, position): try arrange(ids, position: position)
		case let .layer(ids, after): try layer(ids, after: after)
		case let .copy(key, source, ids, namespace, after):
			guard let document = context.streams.first(where: { $0.identity.key == key }) else {
				throw NativeSemanticError.missingReference(path: "/source", identity: key.documentID.uuidString)
			}
			let other = try Self(editor: .init(document: document.verifiedDocument(), identity: document.identity), path: source)
			result = try copy(from: other, ids: ids, namespace: namespace, after: after)
		case let .remove(ids): try remove(ids)
		case let .setDataLink(id, kind, target, payload, occurrence): try dataLink(id, kind: kind, target: target, payload: payload, occurrence: occurrence, context: context)
		case let .removeDataLink(id, kind, occurrence): try dataLink(id, kind: kind, target: nil, payload: nil, occurrence: occurrence, context: context)
		case let .delivery(id, visible, mode): try NativeBuildEditing.delivery(slide: slide, index: index(id), initiallyVisible: visible, native: native, mode: visible == nil ? nil : mode)
		case let .build(id, side, build, start, delay, transition):
			try setBuild(element: id, side: side, build: build, start: start, delay: delay, transition: transition)
			result.assigned["build"] = build
		case let .removeBuild(id, side): try removeBuild(element: id, side: side)
		case let .order(builds): try setOrder(builds)
		}
		return result
	}

	private func add(_ element: Value, after: UUID?) throws {
		let collection = path + "/elements"
		try editor.insert(element, in: editor.resolve(collection, as: "rv.data.Slide.Element"), after: after.map { collection + "/@\($0)" })
	}

	private func layer(_ ids: [UUID], after: UUID?) throws {
		let selection = try indices(ids)
		let old = try value.required("elements", at: path).array(at: path)
		var order = old.indices.filter { !selection.contains($0) }
		var position = 0
		if let after {
			guard let anchor = try order.firstIndex(of: index(after)) else {
				throw NativeSemanticError.invalidValue(path: path, expected: "a sibling outside the selection")
			}
			position = anchor + 1
		}
		order.insert(contentsOf: selection, at: position)
		try NativeSubgraph().update(["elements": .list(order.map { old[$0] })], in: native, type: "rv.data.Slide")
	}

	private func remove(_ ids: [UUID]) throws {
		let selection = try Set(indices(ids))
		let dropped = Set(selection.flatMap { NativeBuildEditing.owned(slide.elements[$0]) })
		let old = try value.required("elements", at: path).array(at: path)
		try NativeSubgraph().update(["elements": .list(old.indices.filter { !selection.contains($0) }.map { old[$0] })], in: native, type: "rv.data.Slide")
		try NativeBuildEditing.order(slide.elementBuildOrder.map(\.string).filter { !dropped.contains($0) }, native: native)
	}

	private func copy(from other: Self, ids: [UUID], namespace: UUID, after: UUID?) throws -> Result {
		let selection = try other.indices(ids).sorted()
		let source = try other.value.required("elements", at: other.path).array(at: other.path)
		var copy = try NativeIdentityCopy(namespace: namespace)
		let type = "rv.data.Slide.Element"
		for index in selection {
			try copy.collect(source[index], type: type)
		}
		var anchor = after
		for index in selection {
			let element = try copy.remap(source[index], type: type)
			try add(element, after: anchor)
			anchor = element.nativeID
		}
		let order = slide.elementBuildOrder.map(\.string) + other.slide.elementBuildOrder.compactMap { step in
			UUID(uuidString: step.string).flatMap { copy.identities[$0]?.uuidString }
		}
		try NativeBuildEditing.order(order, native: native)
		return .init(remapped: copy.identities, media: Set(copy.occurrences.compactMap { copy.identities[$0] }))
	}
}
