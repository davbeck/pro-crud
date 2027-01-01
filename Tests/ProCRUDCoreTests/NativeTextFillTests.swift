import AppKit
import Foundation
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native text fill controls")
struct NativeTextFillTests {
	typealias Fixture = NativeEditingFixture
	typealias Text = Rv_Data_Graphics.Text

	func texts(_ stream: NativeWorkspaceStream) throws -> [Text] {
		try stream.protobufProjection().presentation().cues.map { cue in
			let action = try #require(cue.actions.first)
			return try #require(action.slide.presentation.baseSlide.elements.first).element.text
		}
	}

	@Test func createAListAndSplitMediaRangesInOneBatch() throws {
		let catalog = try Fixture.catalog()
		try Fixture.withStore([catalog]) { store in
			let library = NativePresentationOperation(documentID: catalog.identity.documentID, edit: .catalog(.addLibrary(path: "Default", folder: false, after: nil)))
			_ = try store.apply(.init(operations: [library]))
			let batch = try Fixture.manifest("atlas-layout")
			try #require(batch.issues.isEmpty)
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let snapshot = try store.read()
			let authored = try #require(snapshot.streams.first { $0.identity.kind == "Presentation" })
			let result = try texts(authored)
			#expect(result.count == 7)
			let words = try NativeRichText.read(result[0].rtfData)
			#expect(words.string == "\t(3)\tOn the river\n\t(4)\tA quiet path\n\t(5)\tThrough the firs")
			#expect(result[0].attributes.customAttributes.allSatisfy { $0.range.end <= words.length })
			let media = try NativeMediaInventory(snapshot: snapshot, hashFiles: true)
			#expect(media.occurrences.count == 6)
			#expect(Set(media.occurrences.map(\.reference.referenceID)).count == 6)
		}
	}

	@Test func wholeTextAuthorshipMatchesNativeControlsAndSurvivesFurtherEdits() throws {
		let source = try Fixture.presentation("atlas-control")
		let continued = try Fixture.presentation("atlas-continued")
		let batch = try Fixture.manifest("atlas-fills")
		try Fixture.withStore([source]) { store in
			#expect(batch.issues.isEmpty)
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let readback = try store.read()
			let edited = try #require(readback.streams.first)
			let initial = try texts(source), all = try texts(edited), final = try texts(continued)
			try #require(all.count == 14 && final.count == 14 && initial.count == 7)
			#expect(Array(all.prefix(7)) == initial)
			#expect(all[7 ... 11].map(\.ignoringRTFWriterVersion) == final[7 ... 11].map(\.ignoringRTFWriterVersion))
			#expect(all[7].attributes.customAttributes.first?.capitalization == .allCaps)
			#expect(all[8].attributes.textGradientFill.gradient.stops.count == 3)
			#expect(all[8].attributes.customAttributes.first?.textGradientFill == all[8].attributes.textGradientFill)
			#expect(all[9].attributes.customAttributes.first?.backgroundEffect == all[9].attributes.backgroundEffect)
			#expect(all[10].attributes.fill == initial[3].attributes.fill)
			#expect(all[11].attributes.fill == initial[4].attributes.fill)
			#expect(all[10].attributes.customAttributes.first?.attribute == initial[3].attributes.customAttributes.first?.attribute)
			#expect(all[11].attributes.customAttributes.first?.attribute == initial[4].attributes.customAttributes.first?.attribute)
			let matched = all[12]
			#expect(matched.rtfData.ignoringRTFWriterVersion == initial[6].rtfData.ignoringRTFWriterVersion)
			let whole = matched.attributes.mediaFill.media
			let visible = try #require(matched.attributes.customAttributes.first)
			#expect(visible.range.start == 0 && visible.range.end == 26)
			#expect(whole.uuid != visible.mediaFill.media.uuid)
			var control = initial[6].attributes.mediaFill.media
			control.uuid = whole.uuid
			#expect(whole == control)
			#expect(final[12].attributes.mediaFill.media == whole)
			#expect(final[12].attributes.customAttributes.first?.mediaFill.media.uuid == visible.mediaFill.media.uuid)
			#expect(final[12].attributes.paragraphStyle.alignment == .left)
			let runs = all[13].attributes.customAttributes.sorted { $0.range.start < $1.range.start }
			#expect(runs.map(\.range.start) == [0, 4, 5, 6, 7])
			#expect(runs.map(\.range.end) == [4, 5, 6, 7, 12])
			#expect(runs.first?.mediaFill.media.uuid != runs.last?.mediaFill.media.uuid)
			#expect(final[13].attributes.customAttributes.map(\.range) == all[13].attributes.customAttributes.map(\.range))
			let inventory = try NativeMediaInventory(snapshot: readback, hashFiles: true)
			let references = inventory.occurrences.map(\.reference)
			#expect(references.count == 11)
			#expect(Set(references.map(\.referenceID)).count == 11)
			#expect(Set(references.compactMap(\.assetID).map { $0.lowercased() }).count == 1)
			#expect(inventory.occurrences.allSatisfy { $0.localFilesAvailable && $0.files.count == 1 })
		}
	}

	func slot(_ source: NativeWorkspaceStream, _ index: Int) throws -> NativeTextSlot {
		let cue = try source.protobufProjection().presentation().cues[index]
		let action = try #require(cue.actions.first)
		let element = try #require(action.slide.presentation.baseSlide.elements.first)
		return try NativeTextSlot(cue: #require(UUID(uuidString: cue.uuid.string)), action: #require(UUID(uuidString: action.uuid.string)), element: #require(UUID(uuidString: element.element.uuid.string)))
	}

	@Test func nativeListMarkersCountTowardEditingOffsets() throws {
		let stream = try Fixture.presentation("atlas-continued")
		let old = try texts(stream)[0]
		let original = try NativeRichText.read(old.rtfData)
		let end = try #require(old.attributes.customAttributes.first?.range.end)
		#expect(original.length == end)
		var draft = NativeWorkspaceDraft(Fixture.snapshot([stream]))
		let item = try slot(stream, 0)
		let offset = original.length - 4
		try draft.apply(.init(documentID: stream.identity.documentID, edit: .slide(.init(item.slide, .replaceText(element: item.element, range: offset ..< original.length, content: .text("trees"))))))
		let edited = try texts(draft.stream(stream.identity.key))[0]
		#expect(try NativeRichText.read(edited.rtfData).string == original.string.dropLast(4) + "trees")
		#expect(edited.attributes.customAttributes.first?.range.end == end + 1)
	}

	@Test func addingChangingAndRemovingAListRetainsTheWordsAndAttachedRanges() throws {
		let stream = try Fixture.presentation("atlas-continued")
		var draft = NativeWorkspaceDraft(Fixture.snapshot([stream]))
		let target = try slot(stream, 12), id = stream.identity.documentID
		let original = try texts(stream)[12]
		let plain = try NativeRichText.read(original.rtfData).string
		try draft.apply(.init(documentID: id, edit: .slide(.init(target.slide, .attribute(element: target.element, range: 11 ..< 12, key: "chord", value: .string("G"))))))
		func applyList(_ paragraph: NativeEditValue) throws -> Text {
			let style: NativeEditValue = .object(["paragraph_style": paragraph])
			try draft.apply(.init(documentID: id, edit: .slide(.init(target.slide, .format(element: target.element, range: nil, style: style)))))
			return try texts(draft.stream(stream.identity.key))[12]
		}
		let list: NativeEditValue = .object(["number_type": .integer(7), "prefix": .string("("), "postfix": .string(")"), "is_enabled": .boolean(true), "starting_number": .integer(9)])
		let numbered = try applyList(.object(["text_lists": .array([list])]))
		let marked = try NativeRichText.read(numbered.rtfData)
		#expect(marked.string == "\t(9)\tNorthbound\n\t(10)\tSouthbound\n\t(11)\tHome")
		#expect(try NativeRichText.read(numbered.rtfData, includingMarkers: false).string == plain)
		#expect(numbered.attributes.customAttributes.first?.range.end == Int32(marked.length))
		#expect(numbered.attributes.customAttributes.last?.range.start == 22)
		let changed = try applyList(.object(["text_list": .object(["number_type": .integer(4), "is_enabled": .boolean(true), "starting_number": .integer(1)])]))
		#expect(try NativeRichText.read(changed.rtfData).string == "\t•\tNorthbound\n\t•\tSouthbound\n\t•\tHome")
		#expect(changed.attributes.customAttributes.last?.range.start == 17)
		let reset = try applyList(.object(["text_lists": .array([])]))
		#expect(try NativeRichText.read(reset.rtfData).string == plain)
		#expect(reset.attributes.customAttributes.first == original.attributes.customAttributes.first)
		#expect(reset.attributes.customAttributes.last?.range.start == 11)
		#expect(!reset.attributes.paragraphStyle.hasTextList && reset.attributes.paragraphStyle.textLists.isEmpty)
	}

	@Test func replacingPlainTextExtendsTheUniformFillWithoutCopyingOldAnnotations() throws {
		let source = try Fixture.presentation("atlas-continued")
		let id = source.identity.documentID
		let original = try texts(source)
		let string = "Deep water 🌊"
		var draft = NativeWorkspaceDraft(Fixture.snapshot([source]))
		for i in [7, 8, 9, 10, 11, 12] {
			let target = try slot(source, i)
			let operation = NativePresentationOperation(documentID: id, edit: .slide(.init(target.slide, .text(element: target.element, content: .text(string)))))
			try draft.apply(operation)
			let updated = try draft.stream(source.identity.key)
			let text = try texts(updated)[i]
			#expect(try NativeRichText.read(text.rtfData).string == string)
			let attributes = text.attributes
			try #require(attributes.customAttributes.count == 1)
			let run = attributes.customAttributes[0]
			#expect(run.attribute == original[i].attributes.customAttributes[0].attribute)
			#expect(run.range.start == 0 && run.range.end == Int32(string.utf16.count))
			try draft.apply(operation)
			#expect(try draft.stream(source.identity.key).snapshot == updated.snapshot)
		}
	}

	@Test func splitAndNondestructiveJoinKeepEachMediaRangeDistinct() throws {
		let source = try Fixture.presentation("atlas-continued")
		let id = source.identity.documentID
		let target = try slot(source, 12)
		let copy = UUID()
		var draft = NativeWorkspaceDraft(Fixture.snapshot([source]))
		try draft.apply(.init(documentID: id, edit: .reflow(.split(target, breaks: [11], nextCues: [copy], trimBreaks: true, copyActions: false, copyNotes: false))))
		let additional = try NativeTextSlot(cue: copy, action: #require(draft.assigned["action.1"]), element: #require(draft.assigned["element.1"]))
		let before = try NativeMediaInventory(snapshot: draft.current).occurrences
		try draft.apply(.init(documentID: id, edit: .reflow(.join(target, additional: [additional], separator: "\n", removeCues: false, unlinkTimeline: false))))
		let after = try NativeMediaInventory(snapshot: draft.current).occurrences
		let ids = Set(after.map { $0.reference.referenceID.lowercased() })
		#expect(after.count == before.count + 1)
		#expect(ids.count == after.count)
		let joined = try texts(draft.stream(source.identity.key))[12]
		#expect(try NativeRichText.read(joined.rtfData).string == "Northbound\nSouthbound\nHome")
		let runs = joined.attributes.customAttributes.filter(\.mediaFill.hasMedia)
		#expect(runs.map(\.range.start) == [0, 11])
		#expect(runs.map(\.range.end) == [10, 26])
	}

	@Test func listFillsTimersAndLinkedGroupsRetainNativeValues() throws {
		let start = try Fixture.presentation("atlas-continued"), native = try Fixture.presentation("atlas-next")
		let verse = try Fixture.manifest("atlas-verse")
		let groupsID = try #require(verse.operations.first { $0.documentID != start.identity.documentID && $0.documentID != verse.operations.first?.documentID }?.documentID)
		let timerID = try #require(verse.operations.first?.documentID)
		let definitions = try Fixture.intrinsic("Groups", id: groupsID, ["groups": .list([])])
		let timers = try Fixture.intrinsic("Timers", id: timerID, ["timers": .list([])])
		let client = try Fixture.intrinsic("Timers", id: timerID, scope: .client, ["timers": .list([])])
		try Fixture.withStore([start, definitions, timers, client]) { store in
			for batch in try [Fixture.manifest("atlas-type"), verse, Fixture.manifest("atlas-boxes")] {
				#expect(batch.issues.isEmpty)
				_ = try store.apply(batch)
				#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			}
			let snapshot = try store.read()
			let readback = try #require(snapshot.streams.first { $0.identity.kind == "Presentation" })
			let old = try native.protobufProjection().presentation(), actual = try readback.protobufProjection().presentation()
			try #require(actual.cues.count == 18 && old.cues.count == 18)
			#expect(actual.bibleReference == old.bibleReference)
			#expect(actual.cueGroups == old.cueGroups)
			#expect(actual.cues[0].actions.first?.duration == 14)
			let cli = try texts(readback), saved = try texts(native)
			for i in [0, 9, 11, 12, 13, 15, 17] {
				#expect(cli[i].ignoringRTFWriterVersion == saved[i].ignoringRTFWriterVersion)
			}
			let chord = try #require(cli[15].attributes.customAttributes.first { $0.chord == "Dm" })
			#expect(chord.range.start == 28)
			#expect(saved[16].attributes.paragraphStyle.alignment == .right)
			#expect(try NativeRichText.read(cli[16].rtfData).string == NativeRichText.read(saved[16].rtfData).string)
			let occurrence = try NativeMediaInventory(snapshot: snapshot, hashFiles: false).occurrences
			#expect(Set(occurrence.map(\.reference.referenceID)).count == 14)
			let index = try NativeWorkspaceReferences(snapshot: snapshot)
			#expect(index.uninspected.isEmpty)
			#expect(index.links.filter { $0.relation == "application_group_identifier" }.count == 3)
		}
	}

	@Test func invalidFillsNeverPublishFilesOrReplaceAValidStyle() throws {
		let setup = try Fixture.manifest("atlas-fills")
		let target = try #require(setup.operations.first {
			if case .resource(.textMedia) = $0.edit {
				return true
			}; return false
		})
		guard case let .resource(.textMedia(_, _, _, selected, _, _)) = target.edit else { return }
		let stream = try Fixture.presentation("atlas-continued")
		let testTarget = try slot(stream, 12), id = testTarget.element
		try Fixture.withStore([stream]) { store in
			let before = try store.read()
			for edit: NativePresentationEdit in [
				.resource(.textMedia(path: testTarget.slide, element: id, range: 1 ..< 1, source: selected, occurrence: UUID(), asset: nil)),
				.slide(.init(testTarget.slide, .format(element: id, range: nil, style: .object(["cut_out_fill": .object([:]), "text_gradient_fill": .object([:])])))),
				.slide(.init(testTarget.slide, .attribute(element: id, range: 1 ..< 2, key: "media_fill", value: .object([:])))),
			] {
				let batch = NativeEditBatch(operations: [.init(documentID: stream.identity.documentID, edit: edit)], batchID: UUID())
				#expect(throws: (any Error).self) { try store.apply(batch) }
			}
			#expect(try store.read().revision == before.revision)
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent("Media/Assets/Atlas.png").path))
		}
	}
}
