import AppKit
import Foundation
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native canvas sizes and Presentation settings")
struct NativeCanvasScalingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation
	func resize(_ source: NativeWorkspaceStream, to size: CGSize) throws -> NativeWorkspaceStream {
		var draft = NativeWorkspaceDraft(Fixture.snapshot([source]))
		try draft.apply(Operation(documentID: source.identity.documentID, edit: .presentationSettings(.resize(size))))
		return try draft.stream(source.identity.key)
	}

	@Test func narrowerCanvasMatchesNativeDocumentIncludingRTFAndTimeline() throws {
		let source = try Fixture.presentation("resize-before")
		let result = try resize(source, to: CGSize(width: 1024, height: 768))
		let control = try Fixture.presentation("resize-native")
		let changes = try NativeEditChange.compare(result.decodedValue().ignoringRTFWriterVersion, control.decodedValue().ignoringRTFWriterVersion)
		#expect(changes.map(\.path) == [])
		let same = try resize(result, to: CGSize(width: 1024, height: 768))
		#expect(same.snapshot == result.snapshot)
		#expect(throws: (any Error).self) { try resize(source, to: CGSize(width: 0, height: 100)) }
	}

	@Test func widerCanvasScalesAllRunsAndBothGuideCollections() throws {
		let source = try Fixture.presentation("canvas-before")
		let result = try resize(source, to: CGSize(width: 1280, height: 720))
		let control = try Fixture.presentation("canvas-native")
		let doc = try result.protobufProjection().presentation()
		let expected = try control.protobufProjection().presentation()
		let actualSlides = doc.cues.map { $0.actions[0].slide.presentation }
		try #require(actualSlides.count == 2)
		try #require(expected.cues.count == actualSlides.count)
		for (slide, cue) in zip(actualSlides, expected.cues) {
			let match = cue.actions[0].slide.presentation
			#expect(slide.baseSlide.size == match.baseSlide.size)
			#expect(slide.templateGuidelines == match.templateGuidelines)
			#expect(slide.baseSlide.guidelines == match.baseSlide.guidelines)
			#expect(slide.baseSlide.elementBuildOrder == match.baseSlide.elementBuildOrder)
			for (item, reference) in zip(slide.baseSlide.elements, match.baseSlide.elements) {
				let object = item.element, other = reference.element
				#expect(object.bounds == other.bounds)
				#expect(object.uuid == other.uuid)
				#expect(item.textScroller == reference.textScroller)
				#expect(object.fill == other.fill)
				#expect(object.stroke == other.stroke)
				if object.hasText {
					let actual = try NativeRichText.read(object.text.rtfData)
					let expected = try NativeRichText.read(other.text.rtfData)
					#expect(actual.string == expected.string)
					#expect(actual.length > 0)
					for offset in 0 ..< actual.length {
						let a = actual.attributes(at: offset, effectiveRange: nil)
						let b = expected.attributes(at: offset, effectiveRange: nil)
						#expect((a[.font] as? NSFont) == (b[.font] as? NSFont))
						#expect((a[.kern] as? NSNumber) == (b[.kern] as? NSNumber))
					}
					#expect(object.text.attributes.customAttributes == other.text.attributes.customAttributes)
					#expect(object.text.margins == other.text.margins)
				} else {
					// The editor materializes empty text defaults on shape-only layers.
					// Preserve the original absence of editable text on these layers.
					let points = object.path.points, expected = other.path.points
					#expect(points.count == expected.count)
					for (p, q) in zip(points, expected) {
						for (a, b) in zip([p.point, p.q0, p.q1], [q.point, q.q0, q.q1]) {
							#expect(abs(a.x - b.x) < 1e-14 && abs(a.y - b.y) < 1e-14)
						}
					}
				}
			}
		}
	}

	@Test func creditPatchAndArtworkArePartOfTheSameTransaction() throws {
		let initial = try Fixture.presentation("canvas-native")
		let batch = try Fixture.manifest("wide-studio")
		try #require(batch.issues.isEmpty)
		try Fixture.withStore([initial]) { store in
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let result = try #require(store.read().streams.first)
			let doc = try result.protobufProjection().presentation()
			#expect(doc.ccli.author == "A. Chen")
			#expect(doc.ccli.artistCredits == "The Cedars")
			#expect(doc.ccli.copyrightYear == 2025)
			#expect(try doc.ccli.artwork == Fixture.read("First Light-1.png"))
			#expect(doc.ccli.songNumber == 289_617)
			#expect(doc.ccli.songTitle == "Spring · Arbor")
			#expect(!doc.ccli.display)
			#expect(doc.background.isEnabled)
			#expect(doc.contentDestination.rawValue == 0)
			let id = initial.identity.documentID
			let bad = Operation(documentID: id, edit: .presentationSettings(.credits(["author": .string("Wrong")], artwork: .image(Data([1, 2, 3])))))
			#expect(throws: (any Error).self) { try store.apply(.init(operations: [bad])) }
			let clear = Operation(documentID: id, edit: .presentationSettings(.credits(["artist": .null], artwork: .clear)))
			_ = try store.apply(.init(operations: [clear]))
			let next = try #require(store.read().streams.first).protobufProjection().presentation().ccli
			#expect(next.artistCredits.isEmpty && next.artwork.isEmpty)
			#expect(next.author == doc.ccli.author && next.album == doc.ccli.album)
		}
	}
}

extension NativeCanvasScalingTests {
	@Test func nativeSelectionAndDestinationEditMatchesEveryField() throws {
		let initial = try Fixture.presentation("wide-studio")
		let expected = try Fixture.presentation("wide-native")
		var draft = NativeWorkspaceDraft(Fixture.snapshot([initial]))
		let recipe = try Fixture.manifest("canvas-control")
		for op in try recipe.validated() {
			try draft.apply(op)
		}
		let edited = try draft.stream(initial.identity.key)
		let changes = try NativeEditChange.compare(edited.decodedValue(), expected.decodedValue())
		#expect(changes.map(\.path) == [])
	}

	@Test func oneStepLayerMovesKeepRelativeOrderAndBuildIdentities() throws {
		let initial = try Fixture.presentation("wide-native")
		let key = initial.identity.key
		let batch = try Fixture.manifest("canvas-arrange")
		let operations = try batch.validated()
		try #require(operations.count == 9)
		var draft = NativeWorkspaceDraft(Fixture.snapshot([initial]))
		let original = ["Horizon", "Rail", "Spire"]
		let front = ["Rail", "Spire", "Horizon"]
		let final = ["Spire", "Horizon", "Rail"]
		let order = [original, original, original, front, original, front, original, final, final]
		func main(_ stream: NativeWorkspaceStream) throws -> Rv_Data_Slide {
			let slides = try stream.protobufProjection().presentation().cues.map { $0.actions[0].slide.presentation.baseSlide }
			return try #require(slides.first { $0.elements.count == 3 })
		}
		let source = try main(initial)
		for (op, names) in zip(operations, order) {
			try draft.apply(op)
			let slide = try main(draft.stream(key))
			#expect(slide.elements.map(\.element.name) == names)
			#expect(slide.elementBuildOrder == source.elementBuildOrder)
			#expect(Set(slide.elements.map(\.element.uuid)) == Set(source.elements.map(\.element.uuid)))
		}
		let slide = try main(draft.stream(key))
		#expect(slide.elements[0].element.locked)
		#expect(slide.elements[2].element.opacity == 0.875)
		#expect(!slide.elements[1].element.locked)
		#expect(!slide.elements[0].element.hidden)
		#expect(slide.elements[2].element.rotation == 4.5)
		#expect(slide.elements[2].element.flipMode.rawValue == 2)
		for operation in try Fixture.manifest("canvas-follow").validated() {
			try draft.apply(operation)
		}
		let native = try Fixture.presentation("canvas-next")
		let changes = try NativeEditChange.compare(draft.stream(key).decodedValue().ignoringRTFWriterVersion, native.decodedValue().ignoringRTFWriterVersion)
		#expect(changes.map(\.path) == [])
		let bad = NativeElementProperties(opacity: 1.1)
		guard case let .slide(first) = operations[0].edit else { Issue.record("Expected slide selection"); return }
		for change in [NativeSlideEdit.Change.properties(elements: nil, bad), .properties(elements: [], .init(hidden: true)), .properties(elements: nil, .init())] {
			#expect(throws: (any Error).self) {
				try draft.apply(Operation(documentID: key.documentID, edit: .slide(.init(first.path, change))))
			}
		}
	}
}

extension NativeCanvasScalingTests {
	@Test func discardedPresentationFillDoesNotDisableElementGradients() throws {
		let source = try Fixture.presentation("canvas-native")
		let selection = NativeEditValue.object(["gradient": .object(["angle": .number(37)])])
		let edit = Operation(documentID: source.identity.documentID, edit: .field(.set(path: "/root/background/Fill", value: selection)))
		var draft = NativeWorkspaceDraft(Fixture.snapshot([source]))
		#expect(throws: NativeSemanticError.unsupportedNode(path: "/root/background/Fill/gradient", kind: NativeEditPolicy.discardedGradient)) {
			try draft.apply(edit)
		}
		let inventory = try NativeEditingCoverage(kind: "Presentation", fields: true)
		let fields = try #require(inventory.roots.first?.fields)
		let unavailable = try #require(fields.first { $0.message == "rv.data.Background" && $0.field == "gradient" })
		#expect(unavailable.status.edit == .inapplicable)
		#expect(unavailable.operations.isEmpty)
		let supported = try #require(fields.first { $0.message == "rv.data.Graphics.Fill" && $0.field == "gradient" })
		#expect(supported.status.edit == .nativeVerified)
		#expect(supported.operations.contains(.setField))
	}
}
