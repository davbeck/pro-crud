import Foundation
import Loro
import ProPresenterProto

/// The resolver supplies assignments, text styling and sizes. Template and
/// destination storage remain native throughout. In particular, the resolver's
/// interchange media, action and UUID copies never replace native occurrences.
struct NativeTemplateContent {
	typealias Value = NativeWorkspaceValue
	static let type = "rv.data.Template.Slide"
	let document: UUID
	let path: String
	let id: UUID
	let index: Int
	let raw: [String: Value]
	let template: Rv_Data_Template.Slide

	init(stream: NativeWorkspaceStream, template id: UUID) throws {
		let editor = try NativeObjectEditor(document: stream.verifiedDocument(), identity: stream.identity)
		let node = try editor.resolve("/root/slides/@\(id)", as: Self.type)
		guard stream.identity.kind == "Theme", stream.identity.scope == .shared, let value = node.value,
		      let path = stream.identity.corePath, let index = node.index
		else {
			throw NativeSemanticError.invalidValue(path: node.path, expected: "one catalogued template")
		}
		document = stream.identity.documentID
		self.path = path
		self.id = id
		self.index = index
		raw = try value.object(at: node.path)
		var encoder = try NativeProtobufEncoder(schema: .nativeWorkspace())
		template = try Rv_Data_Template.Slide(serializedBytes: encoder.encode(value, message: Self.type, path: node.path))
		guard encoder.issues.isEmpty else { throw NativeProjectionError(issues: encoder.issues) }
	}

	static func copy(_ value: Value, id: UUID) throws -> (value: Value, copy: NativeIdentityCopy) {
		var copy = try NativeIdentityCopy(namespace: id)
		guard let original = value.nativeID else { throw NativeSemanticError.invalidValue(path: "/base_slide", expected: "identified slide") }
		try copy.collect(value, type: type)
		try copy.assign(original, to: id)
		return try (copy.remap(value, type: type), copy)
	}

	struct Result {
		let copy: NativeIdentityCopy
		let application: NativeTemplateApplication
		var media: Set<UUID> {
			Set(copy.occurrences.compactMap { copy.identities[$0] })
		}
	}

	func apply(to target: NativeSlideEditor, policy: TemplateActionPolicy, discardOverflow: Bool) throws -> Result {
		let path = target.path
		let node = try target.editor.resolve(path, as: "rv.data.Slide")
		try target.editor.checkReplacement(node)
		guard let destination = node.id, destination != id else {
			throw NativeSemanticError.invalidValue(path: path, expected: "a destination slide distinct from the template")
		}
		let source = target.slide
		let size = CGSize(width: source.size.width, height: source.size.height)
		let resolved = try TemplateResolver.resolve(template: template, source: source, destinationSize: size, mode: .applyExisting, rebuildsNativeDelivery: true)
		for removed in resolved.report.removedSourceElements where !discardOverflow {
			let text = source.elements[removed.index].element.text
			if try !NativeRichText.read(text.rtfData).string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
				throw NativeEditIssue(.invalidTarget, "No slot for text element \(removed.uuid). Choose a larger template or explicitly discard overflow.", path: path)
			}
		}
		var body = raw
		if policy == .preserve {
			body["actions"] = .list([])
		}
		var copy = try NativeIdentityCopy(namespace: NativeIdentityCopy.derived(destination, "template/\(id)"))
		try copy.collect(.map(body), type: Self.type)
		try copy.assign(id, to: destination)
		var matches: [Int: Int] = [:]
		for pair in resolved.report.assignments {
			guard let old = UUID(uuidString: pair.template.uuid), let new = UUID(uuidString: pair.source.uuid) else {
				throw NativeSemanticError.invalidValue(path: path, expected: "identified source and template elements")
			}
			try copy.assign(old, to: new)
			matches[pair.template.index] = pair.source.index
		}
		let assigned = try copy.remap(.map(body), type: Self.type).object(at: path)
		var base = try assigned.required("base_slide", at: path).object(at: path)
		let elements = try base.required("elements", at: path).array(at: path)
		let originals = try target.value.required("elements", at: path).array(at: path)
		base["elements"] = try .list(elements.enumerated().map { index, value in
			let original = matches[index].map { originals[$0] }
			return try materialize(value, using: resolved.slide.elements[index], original: original)
		})
		base["size"] = target.value["size"]
		if let guides = try base.optional("guidelines")?.array(at: path) {
			base["guidelines"] = try .list(guides.enumerated().map { index, value in
				var guide = try value.object(at: path)
				let input = template.baseSlide.guidelines[index]
				let scale = input.orientation == .horizontal ? resolved.report.transform.yScale : resolved.report.transform.xScale
				guide["location"] = .number(input.location * scale)
				return .map(guide)
			})
		}
		try synchronizeDelivery(in: &base)
		let graph = try NativeSubgraph()
		try graph.update(base, in: target.native, type: "rv.data.Slide")
		if policy != .preserve {
			let adjacent = try target.adjacentActions()
			let additions = try assigned.required("actions", at: path).array(at: path)
			let actions: [Value]
			if policy == .replace {
				actions = adjacent.slides + additions
			} else {
				let current = try Value(adjacent.owner.getDeepValue()).object(at: path).optional("actions")?.array(at: path) ?? []
				let ids = Set(current.compactMap(\.nativeID))
				actions = current + additions.filter { item in !ids.contains(where: { $0 == item.nativeID }) }
			}
			try graph.update(["actions": .list(actions)], in: adjacent.owner, type: adjacent.type)
		}
		let mapping = Dictionary(uniqueKeysWithValues: copy.identities.map { ($0.key.uuidString, $0.value) })
		return .init(copy: copy, application: .init(path: path, report: resolved.report, remapped: mapping))
	}

	/// Resolve delivery before making any Loro changes. Writing the example
	/// schedule first would delete and recreate children on each reapplication.
	private func synchronizeDelivery(in base: inout [String: Value]) throws {
		guard template.baseSlide.elements.contains(where: { $0.revealType != .none }) else { return }
		var encoder = try NativeProtobufEncoder(schema: .nativeWorkspace())
		var slide = try Rv_Data_Slide(serializedBytes: encoder.encode(.map(base), message: "rv.data.Slide", path: path))
		guard encoder.issues.isEmpty else { throw NativeProjectionError(issues: encoder.issues) }
		var elements = try base.required("elements", at: path).array(at: path)
		for index in slide.elements.indices where slide.elements[index].revealType != .none {
			let mode = try NativeDeliveryMode(slide.elements[index].revealType)
			let fields = try elements[index].object(at: path)
			let delta = try NativeBuildEditing.deliveryChanges(in: &slide, index: index, fields: fields, initiallyVisible: nil, mode: mode)
			elements[index] = .map(fields.merging(delta) { _, next in next })
		}
		base["elements"] = .list(elements)
		base["element_build_order_v2"] = .list(slide.elementBuildOrder.map { .string($0.string) })
	}

	private func materialize(_ value: Value, using result: Rv_Data_Slide.Element, original: Value?) throws -> Value {
		var item = try value.object(at: path)
		var graphic = try item.required("element", at: path).object(at: path)
		let bounds = result.element.bounds
		graphic["bounds"] = .map([
			"origin": .map(["x": .number(bounds.origin.x), "y": .number(bounds.origin.y)]),
			"size": .map(["width": .number(bounds.size.width), "height": .number(bounds.size.height)]),
		])
		let output = result.element.text
		var text: [String: Value]
		if let native = graphic.optional("text"), case let .map(fields) = native, fields.optional("attributes") != nil {
			text = fields
		} else {
			text = try NativeWireDecoder().decode(output.serializedData(), message: "rv.data.Graphics.Text").object(at: path)
		}
		var attributes = try text.optional("attributes")?.object(at: path) ?? [:]
		if let value = attributes.optional("font") {
			var font = try value.object(at: path)
			font["size"] = .number(output.attributes.font.size)
			attributes["font"] = .map(font)
		}
		let sourceText = try original?.object(at: path).optional("element")?.object(at: path).optional("text")?.object(at: path)
		let sourceAttributes = try sourceText?.optional("attributes")?.object(at: path)
		attributes["custom_attributes"] = sourceAttributes?.optional("custom_attributes") ?? .list([])
		text["attributes"] = .map(attributes)
		text["rtf_data"] = .binary(output.rtfData)
		graphic["text"] = .map(text)
		item["element"] = .map(graphic)
		item["info"] = .integer(Int64(result.info) | 1)
		return .map(item)
	}
}
