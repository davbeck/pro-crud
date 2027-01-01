import AppKit
import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native base Slide authoring")
struct NativeSlideEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Change = NativeSlideEdit.Change

	static let steps = "/root/cues/@29414465-81E5-57F0-B9B5-355EADD94F2C/actions/@5D1F8991-D465-5A63-8F93-AFAD0DF69A16/ActionTypeData/slide/Slide/presentation/base_slide"
	let poem = UUID(uuidString: "71344CF6-4A17-50BE-80DE-8C6E62525BDA")
	let panel = UUID(uuidString: "1EB8C113-14E0-5583-9188-8029642AB4F7")

	func editor(_ stream: NativeWorkspaceStream) throws -> NativeSlideEditor {
		try NativeSlideEditor(editor: .init(document: stream.verifiedDocument(), identity: stream.identity), path: Self.steps)
	}

	func edit(_ changes: [Change], in stream: NativeWorkspaceStream) throws -> NativeWorkspaceStream {
		let batch = NativeEditBatch(operations: changes.map { .init(documentID: stream.identity.documentID, edit: .slide(.init(Self.steps, $0))) })
		let result = try NativeBatchPreparation(batch: batch, snapshot: Fixture.snapshot([stream]), collectIssues: false)
		return result.patches.first?.stream(replacing: stream) ?? stream
	}

	@Test func designBatchRegeneratesTheNativeSlideAndItsBuilds() throws {
		let batch = try NativeEditBatch(data: Fixture.read("design.json"), relativeTo: Fixture.root)
		let source = try Fixture.snapshot([NativeWorkspaceSeed.initialLibrary()])
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: source, collectIssues: true)
		#expect(prepared.issues.isEmpty)
		#expect(prepared.outcomes.count == 34)
		#expect(prepared.outcomes.first { !$0.remapped.isEmpty }?.remapped.count == 3)
		let result = try #require(prepared.patches.first { $0.identity.kind == "Presentation" }?.stream(replacing: nil))
		let trial = try Fixture.presentation("atlas-drawn")
		// Original placement nodes have replica-local tree IDs. Compare the
		// full native cue subgraphs and effective placement order.
		#expect(try result.presentationLayout().cues.mapValues(\.ignoringRTFWriterVersion) == trial.presentationLayout().cues.mapValues(\.ignoringRTFWriterVersion))
		#expect(try result.presentationLayout().orderedCueIDs() == trial.presentationLayout().orderedCueIDs())
		let slides = try result.protobufProjection().presentation().cues.map { $0.actions[0].slide.presentation.baseSlide }
		let board = try #require(slides.first)
		#expect(board.elements.count == 12)
		#expect(board.elements.prefix(11).map(\.element.path.shape.type.rawValue).sorted() == Array(1 ... 11))
		#expect(board.elements.prefix(11).allSatisfy { !$0.element.hasText })
		#expect(board.elements.map(\.element.path.points.count) == [4, 8, 4, 3, 3, 4, 12, 6, 7, 10, 4, 4])
		#expect(board.elements[10].element.path.points[0].curved)
		let steps = try #require(slides.last)
		#expect(steps.elements.map(\.element.name) == ["panel", "ellipse", "diamond", "star", "Poem"])
		#expect(steps.elements[1].element.path.points.count == 8)
		#expect(steps.elements[1 ... 3].map { Int($0.element.bounds.origin.x.rounded()) } == [1320, 1320, 1320])
		#expect(steps.elements[1 ... 3].map { Int(($0.element.bounds.origin.y * 2).rounded()) } == [270, 875, 1480])
		let text = try #require(steps.elements.last)
		#expect(steps.elementBuildOrder == [steps.elements[0].buildIn.uuid, text.buildIn.uuid] + text.childBuilds.map(\.uuid) + [text.buildOut.uuid])
		#expect(text.buildOut.delayTime == 0.75)
		#expect(try TextDelivery.issue(in: steps, elementIndex: 4) == nil)
	}

	@Test func roundedCornersFollowTheShorterAxisForEachSelectedObject() throws {
		let stream = try Fixture.presentation("atlas-drawn")
		let initial = try editor(stream).slide
		let first = try #require(panel)
		let second = try #require(UUID(uuidString: initial.elements[1].element.uuid.string))
		let assigned = try edit([.shape(elements: [first, second], shape: .roundedRectangle, options: .object(["roundness": .number(0.32)]))], in: stream)
		let changed = try edit([.transform(elements: [first, second], dx: 0, dy: 0, scaleX: 2, scaleY: 0.4)], in: assigned)
		for (selection, radius) in try [(initial.elements.prefix(1), 0.2), (editor(assigned).slide.elements.prefix(2), 0.32), (editor(changed).slide.elements.prefix(2), 0.32)] {
			for entry in selection {
				let element = entry.element, size = element.bounds.size
				let expected = radius * min(size.width, size.height)
				let curve = element.path.points
				#expect(element.path.shape.roundedRectangle.roundness == radius)
				try #require(curve.count == 8)
				#expect(abs(curve[0].point.x * size.width - expected) < 1e-10)
				#expect(abs(curve[2].point.y * size.height - expected) < 1e-10)
			}
		}
	}

	@Test func retainsNativeContainersAndExistingInterleavedTimings() throws {
		let stream = try Fixture.presentation("design")
		let id = try #require(poem)
		let before = try editor(stream)
		let text = before.slide.elements[4]
		let builds = try before.slide.elementBuildOrder.map { try #require(UUID(uuidString: $0.string)) }
		let interleaved = [builds[1], builds[0]] + Array(builds.dropFirst(2))
		let after = try editor(edit([
			.order(interleaved), .text(element: id, content: .text("One\nTwo\nThree\nFour")),
			.delivery(element: id, initiallyVisible: 1),
		], in: stream))
		let updated = after.slide.elements[4]
		#expect(updated.buildIn == text.buildIn)
		#expect(updated.buildOut == text.buildOut)
		#expect(updated.childBuilds.prefix(2).elementsEqual(text.childBuilds))
		#expect(after.slide.elementBuildOrder == [before.slide.elements[0].buildIn.uuid] + updated.childBuilds.map(\.uuid) + [text.buildOut.uuid])
		for key in ["childBuilds", "build_in", "build_out", "element"] {
			let a = try before.elementMap(4).get(key: key)
			let b = try after.elementMap(4).get(key: key)
			#expect(a?.asLoroMap()?.id() == b?.asLoroMap()?.id())
			#expect(a?.asLoroMovableList()?.id() == b?.asLoroMovableList()?.id())
		}
		let shortened = try editor(edit([.text(element: id, content: .text("Only"))], in: stream))
		#expect(shortened.slide.elementBuildOrder == [before.slide.elements[0].buildIn.uuid, text.buildIn.uuid, text.buildOut.uuid])
		let cleared = try editor(edit([.delivery(element: id, initiallyVisible: nil), .removeBuild(element: id, side: .exit)], in: stream))
		#expect(cleared.slide.elementBuildOrder == [before.slide.elements[0].buildIn.uuid])
		#expect(cleared.slide.elements[4].childBuilds.isEmpty)
		#expect(cleared.slide.elements[4].revealType == .none)
	}

	@Test func copiesOwnedBuildGraphAndRemovesOnlyTheSelectedOriginals() throws {
		let stream = try Fixture.presentation("design")
		let ids = try [#require(poem), #require(panel)]
		let source = try editor(stream).slide
		let copied = try editor(edit([.copy(source: stream.identity.key, path: Self.steps, elements: ids, namespace: UUID(), after: nil), .remove(elements: ids)], in: stream)).slide
		#expect(copied.elements.count == 5)
		#expect(copied.elementBuildOrder.count == 5)
		#expect(Set(copied.elementBuildOrder).isDisjoint(with: Set(source.elementBuildOrder)))
		#expect(copied.elements[4].buildIn.elementUuid == copied.elements[4].element.uuid)
		#expect(try TextDelivery.issue(in: copied, elementIndex: 4) == nil)
	}

	@Test func rejectsInvalidGeometrySelectionsAndBuildSchedules() throws {
		let stream = try Fixture.presentation("design")
		let id = try #require(poem)
		let builds = try editor(stream).slide.elementBuildOrder.map { try #require(UUID(uuidString: $0.string)) }
		let invalid: [Change] = [
			.order(Array(builds.reversed())), .order(Array(builds.dropLast())), .delivery(element: id, initiallyVisible: 4),
			.remove(elements: [id, id]), .layer(elements: [id], after: id), .align(elements: [id], alignment: .left, canvas: false),
			.shape(elements: [id], shape: .polygon, options: .object(["count": .integer(1)])),
			.shape(elements: [id], shape: .custom, options: .object(["points": .array([])])),
			.transform(elements: [id], dx: 0, dy: 0, scaleX: -1, scaleY: 1),
			.addShape(id: id, name: "Duplicate", bounds: .init(x: 0, y: 0, width: 2, height: 2), shape: .rectangle, options: nil, color: nil, after: nil),
		]
		for change in invalid {
			#expect(throws: (any Error).self) { try edit([change], in: stream) }
		}
	}
}

extension NativeSlideEditingTests {
	@Test func typographyAndRangeEditsPreserveBuildsAndNeighboringRuns() throws {
		let source = try Fixture.presentation("design")
		let original = try editor(source).slide
		let batch = try NativeEditBatch(data: Fixture.read("style.json"), relativeTo: Fixture.root)
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: Fixture.snapshot([source]), collectIssues: false)
		let styled = try #require(prepared.patches.first?.stream(replacing: source))
		#expect(try styled.decodedValue().ignoringRTFWriterVersion == Fixture.presentation("style").decodedValue().ignoringRTFWriterVersion)
		let slide = try editor(styled).slide
		let element = slide.elements[4]
		#expect(original.elementBuildOrder == slide.elementBuildOrder)
		#expect(element.childBuilds[0].delayTime == 0.5)
		#expect(element.childBuilds[0].uuid == original.elements[4].childBuilds[0].uuid)
		let text = element.element.text
		#expect(text.attributes.font.name == "AvenirNext-Regular")
		#expect(text.attributes.font.size == 76)
		#expect(text.attributes.paragraphStyle.lineSpacing == 12)
		#expect(text.attributes.customAttributes.first?.range.start == 17)
		let run = try NativeRichText.read(text.rtfData)
		#expect(run.string == "Morning\nDaybreak\nTwilight")
		let fonts = [0, 8, 11, 17].map { (run.attribute(.font, at: $0, effectiveRange: nil) as? NSFont)?.fontName }
		#expect(fonts == ["AvenirNext-Bold", "AvenirNext-Italic", "AvenirNext-Italic", "AvenirNext-Regular"])
		#expect(run.attribute(.underlineStyle, at: 11, effectiveRange: nil) as? Int == 1)
	}

	@Test func utf16BoundariesAndAttributeSplitting() throws {
		let source = try Fixture.presentation("design")
		let id = try #require(poem)
		let stream = try edit([
			.text(element: id, content: .text("🌐 one two")),
			.attribute(element: id, range: 3 ..< 10, key: "capitalization", value: .integer(1)),
			.attribute(element: id, range: 6 ..< 7, key: "capitalization", value: .null),
			.replaceText(element: id, range: 0 ..< 2, content: .text("hello")),
		], in: source)
		let text = try editor(stream).slide.elements[4].element.text
		#expect(try NativeRichText.read(text.rtfData).string == "hello one two")
		#expect(text.attributes.customAttributes.map(\.range.start) == [6, 10])
		#expect(text.attributes.customAttributes.map(\.range.end) == [9, 13])
		#expect(throws: (any Error).self) {
			try edit([.text(element: id, content: .text("🌐")), .replaceText(element: id, range: 1 ..< 2, content: .text("!"))], in: source)
		}
		#expect(throws: (any Error).self) {
			try edit([.format(element: id, range: 0 ..< 1, style: .object(["font": .object(["name": .string("MissingTypeface-ParityTrial")])]))], in: source)
		}
	}
}

extension NativeSlideEditingTests {
	static let third = "/root/cues/@3F63C8AF-82B9-4A1B-BCDD-2DAD3882B805/actions/@08C675B0-3F35-4989-B0B2-E35B5BCC79F0/ActionTypeData/slide/Slide/presentation/base_slide"

	@Test func nativeContinuationRetainsContentAndSupportsFurtherLayerAndRangeEdits() throws {
		let styled = try Fixture.presentation("style")
		let continued = try Fixture.presentation("style-continued")
		#expect(try continued.verifiedDocument().oplogVv().includesVv(other: styled.verifiedDocument().oplogVv()))
		let saved = try continued.presentationLayout()
		for (id, cue) in try styled.presentationLayout().cues {
			let changed = NativeEditChange.compare(cue, saved.cues[id])
			// Saving in 22.2 adds an unpopulated default text container to
			// each graphic. Every authored field must remain identical.
			#expect(changed.count == (id.uuidString == "29414465-81E5-57F0-B9B5-355EADD94F2C" ? 4 : 11))
			#expect(changed.allSatisfy { $0.before == nil && $0.path.hasSuffix("/element/text") })
		}
		let original = try editor(continued).slide
		#expect(original.elements.prefix(4).allSatisfy { !$0.element.text.hasAttributes && $0.element.text.rtfData.isEmpty })
		#expect(saved.cues.count == 3)
		let batch = try NativeEditBatch(data: Fixture.read("front.json"), relativeTo: Fixture.root)
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: Fixture.snapshot([continued]), collectIssues: false)
		let front = try #require(prepared.patches.first?.stream(replacing: continued))
		let trial = try Fixture.presentation("front")
		let delta = try NativeEditChange.compare(front.decodedValue(), trial.decodedValue())
		// AppKit sometimes repeats the same \cf2 and \ulc2 color declarations
		// at each underline boundary. Compare every attribute on every run.
		let textPath = Self.third.replacingOccurrences(of: "/root/cues/@", with: "/root/cues/") + "/elements/@BA947F94-A3C2-435F-98D3-852C1F107129/element/text/rtf_data"
		#expect(delta.allSatisfy { $0.path == textPath })
		func runs(_ stream: NativeWorkspaceStream) throws -> NSAttributedString {
			let context = try NativeSlideEditor(editor: .init(document: stream.verifiedDocument(), identity: stream.identity), path: Self.third)
			return try NativeRichText.read(context.slide.elements[0].element.text.rtfData)
		}
		#expect(try runs(front).isEqual(to: runs(trial)))
		let native = try Rv_Data_Presentation(serializedBytes: Fixture.read("Studio.pro"))
		let exported = try #require(native.cues.first { $0.uuid.string == "29414465-81E5-57F0-B9B5-355EADD94F2C" }?.actions[0].slide.presentation.baseSlide)
		let slide = try editor(front).slide
		#expect(exported.elements.map(\.element.uuid) == slide.elements.map(\.element.uuid))
		#expect(exported.elementBuildOrder == slide.elementBuildOrder)
		#expect(try NativeRichText.read(exported.elements[0].element.text.rtfData).string == "Morning\nDaybreak\nTwilight")
	}

	@Test func underlineMatchesTheNativeSingleAndMultiRunBuildControls() throws {
		let source = try Fixture.presentation("front")
		let native = try Fixture.presentation("underline")
		let other = try #require(UUID(uuidString: "BA947F94-A3C2-435F-98D3-852C1F107129"))
		let id = try #require(poem)
		let batch = NativeEditBatch(operations: [
			.init(documentID: source.identity.documentID, edit: .slide(.init(Self.steps, .delivery(element: id, initiallyVisible: 0, mode: .underline)))),
			.init(documentID: source.identity.documentID, edit: .slide(.init(Self.third, .delivery(element: other, initiallyVisible: 2, mode: .underline)))),
		])
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: Fixture.snapshot([source]), collectIssues: false)
		let updated = try #require(prepared.patches.first?.stream(replacing: source))
		#expect(try editor(updated).value == editor(native).value)
		func third(_ stream: NativeWorkspaceStream) throws -> NativeSlideEditor {
			try NativeSlideEditor(editor: .init(document: stream.verifiedDocument(), identity: stream.identity), path: Self.third)
		}
		let expected = try third(native).slide
		var slide = try third(updated).slide
		#expect(slide.elements[0].childBuilds.count == 3)
		#expect(slide.elements[0].childBuilds.first == expected.elements[0].childBuilds.first)
		// Newly introduced units have independent IDs. The rest of the
		// build graph, timing and order must match the native control.
		for index in 1 ... 2 {
			let child = slide.elements[0].childBuilds[index]
			let replacement = expected.elements[0].childBuilds[index].uuid
			slide.elements[0].childBuilds[index].uuid = replacement
			slide.elementBuildOrder = slide.elementBuildOrder.map { $0 == child.uuid ? replacement : $0 }
		}
		#expect(slide == expected)
		let edited = try edit([.format(element: id, range: 0 ..< 7, style: .object(["underline_style": .object(["style": .integer(1)])]))], in: native)
		#expect(try editor(edited).slide.elements[0].childBuilds.count == 2)
		let single = try editor(edit([.delivery(element: id, initiallyVisible: 0, mode: .allAtOnce)], in: edited)).slide
		#expect(single.elements[0].childBuilds.isEmpty)
		#expect(single.elementBuildOrder.count == 3)
		#expect(try single.elements[0].buildIn == editor(native).slide.elements[0].buildIn)
	}
}
