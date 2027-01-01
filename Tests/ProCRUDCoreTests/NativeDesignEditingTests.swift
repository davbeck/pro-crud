import AppKit
import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native Theme authoring and reflow")
struct NativeDesignEditingTests {
	typealias Fixture = NativeEditingFixture

	func controls() throws -> (NativeWorkspaceStream, NativeWorkspaceStream, NativeEditBatch) {
		let batch = try NativeEditBatch(data: Fixture.read("art.json"), relativeTo: Fixture.root)
		let document = LoroDoc()
		_ = try document.import(bytes: Fixture.read("studio-theme.loro"))
		let theme = try Fixture.stream(document, kind: "Theme", id: batch.operations[0].documentID, path: "Studio Forms/Theme")
		return try (theme, Fixture.presentation("verse"), batch)
	}

	func slots(_ verse: NativeWorkspaceStream) throws -> [NativeTextSlot] {
		let layout = try verse.presentationLayout()
		return try layout.groups.flatMap(\.cueIDs).map { id in
			let cue = try #require(layout.cues[id])
			let actions = try cue.object(at: "/cue").required("actions", at: "/cue").array(at: "/actions")
			let action = try #require(actions.first?.nativeID)
			let slot = NativeTextSlot(cue: id, action: action, element: UUID())
			let source = try NativeSlideEditor(editor: .init(document: verse.verifiedDocument(), identity: verse.identity), path: slot.slide)
			let element = try #require(UUID(uuidString: source.slide.elements[0].element.uuid.string))
			return .init(cue: id, action: action, element: element)
		}
	}

	@Test func applyAndReapplyPreservesContentAndMatchesNativeStreams() throws {
		let (theme, verse, batch) = try controls()
		#expect(batch.issues.isEmpty)
		let initial = try Fixture.snapshot([NativeWorkspaceSeed.initialLibrary(), Fixture.presentation("underline")])
		let result = try NativeBatchPreparation(batch: batch, snapshot: initial, collectIssues: true)
		#expect(result.issues.isEmpty)
		try #require(result.outcomes.count == 12)
		let targets = result.outcomes[7].templates
		#expect(targets.map(\.report.transform.xScale) == [1, 2.0 / 3.0])
		#expect(targets.map(\.report.transform.fontScale) == [1, 2.0 / 3.0])
		#expect(targets.flatMap(\.report.assignments).map(\.reason) == ["exact-name", "reverse-order-text-fallback"])
		#expect(result.outcomes[8].status == .unchanged)
		let final = result.patches.reduce(initial) { $0.replacing($1) }
		let captured = try #require(final.streams.first { $0.identity.key == theme.identity.key })
		#expect(try captured.decodedValue().ignoringRTFWriterVersion == theme.decodedValue().ignoringRTFWriterVersion)
		let saved = try #require(final.streams.first { $0.identity.key == verse.identity.key })
		let changes = try NativeEditChange.compare(saved.decodedValue(), verse.decodedValue())
		// Each independent execution creates its own Loro tree peer.
		let placements = changes.filter { $0.path.hasPrefix("/root/cue_group_placements/") }
		#expect(placements.count == 9)
		#expect(placements.allSatisfy { $0.path.hasSuffix("/id") || $0.path.hasSuffix("/parent") })
		#expect(changes.dropFirst(placements.count).allSatisfy { $0.path.hasSuffix("/text/rtf_data") })
		let ordered = try slots(saved)
		try #require(ordered.count == 4)
		let editor = try NativeObjectEditor(document: saved.verifiedDocument(), identity: saved.identity)
		let control = try NativeObjectEditor(document: verse.verifiedDocument(), identity: verse.identity)
		let runs = try ordered.map { try $0.richText(editor).original }
		#expect(runs.map(\.string) == ["Dawn", "Noon", "Sunset", "Starlight"])
		#expect(runs[1].attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == 1)
		for (i, slot) in ordered.enumerated() {
			#expect(try runs[i].isEqual(to: slot.richText(control).original))
			if (1 ... 2).contains(i) {
				#expect(result.outcomes[11].assigned["cue.\(i)"] == slot.cue)
				#expect(result.outcomes[11].assigned["action.\(i)"] == slot.action)
				#expect(result.outcomes[11].assigned["element.\(i)"] == slot.element)
			}
		}
	}

	@Test func joiningAndSplittingClipsRangesAndKeepsOriginalIDs() throws {
		let (_, verse, _) = try controls()
		let ordered = try slots(verse)
		let source = try #require(ordered.first)
		let others = Array(ordered[1 ... 2])
		func prepare(_ edit: NativeReflowEdit, in stream: NativeWorkspaceStream) throws -> NativeWorkspaceStream {
			let op = NativePresentationOperation(documentID: stream.identity.documentID, edit: .reflow(edit))
			let patches = try NativeLocalWorkspaceWriter.prepare([op], in: Fixture.snapshot([stream]))
			return try #require(patches.first?.stream(replacing: stream))
		}
		let joined = try prepare(.join(source, additional: others, separator: "\n", removeCues: true, unlinkTimeline: false), in: verse)
		#expect(try slots(joined) == [source, ordered[3]])
		let owner = try NativeObjectEditor(document: joined.verifiedDocument(), identity: joined.identity)
		let text = try source.richText(owner)
		#expect(text.original.string == "Dawn\nNoon\nSunset")
		#expect(text.original.attribute(.underlineStyle, at: 5, effectiveRange: nil) as? Int == 1)
		let attributes = text.owner.slide.elements[0].element.text.attributes.customAttributes
		#expect(attributes.map(\.range.start) == [10])
		#expect(attributes.map(\.range.end) == [16])
		let split = try prepare(.split(source, breaks: [5, 10], nextCues: others.map(\.cue), trimBreaks: true, copyActions: false, copyNotes: false), in: joined)
		#expect(try slots(split) == ordered)
		#expect(throws: (any Error).self) {
			try prepare(.join(source, additional: [source], separator: "", removeCues: true, unlinkTimeline: false), in: joined)
		}
		for offsets in [[0], [5, 5], [16], [12, 4]] {
			#expect(throws: (any Error).self) {
				try prepare(.split(source, breaks: offsets, nextCues: offsets.map { _ in UUID() }, trimBreaks: true, copyActions: true, copyNotes: true), in: joined)
			}
		}
		#expect(throws: (any Error).self) {
			try prepare(.split(source, breaks: [3], nextCues: [source.cue], trimBreaks: false, copyActions: true, copyNotes: true), in: joined)
		}
	}
}

extension NativeDesignEditingTests {
	@Test func nativeReopenContinuedSaveExportAndJoin() throws {
		let (theme, verse, _) = try controls()
		let native = try Fixture.presentation("verse-continued")
		#expect(try native.verifiedDocument().oplogVv().includesVv(other: verse.verifiedDocument().oplogVv()))
		let saved = try native.presentationLayout()
		#expect(try saved.cues == verse.presentationLayout().cues)
		#expect(try saved.groups == verse.presentationLayout().groups)
		let exported = try Rv_Data_Presentation(serializedBytes: Fixture.read("Studio Verse.pro"))
		#expect(exported.ccli.songTitle == "Verse Continuation")
		let projected = try native.protobufProjection().presentation()
		#expect(projected.ccli.songTitle == exported.ccli.songTitle)
		let ordered = try slots(native)
		for slot in ordered {
			let cue = try #require(exported.cues.first { $0.uuid.string == slot.cue.uuidString })
			let slide = try #require(cue.actions.first { $0.uuid.string == slot.action.uuidString }?.slide.presentation.baseSlide)
			let text = try slot.richText(NativeObjectEditor(document: native.verifiedDocument(), identity: native.identity))
			#expect(slide.elementBuildOrder == text.owner.slide.elementBuildOrder)
			#expect(slide.elements.map(\.element.uuid) == text.owner.slide.elements.map(\.element.uuid))
			#expect(try NativeRichText.read(slide.elements[0].element.text.rtfData).isEqual(to: text.original))
		}
		let archive = try DocumentLoader.load(from: Fixture.root.appendingPathComponent("Studio Forms.proTheme"))
		guard case let .theme(collection) = archive.payload, case let .theme(original) = try theme.protobufProjection().payload() else {
			Issue.record("Expected the native Theme export")
			return
		}
		#expect(collection.slides.map(\.name) == ["Opening", "Shapes", "Poem", "Closing"])
		#expect(collection.slides.map(\.baseSlide.uuid) == original.slides.map(\.baseSlide.uuid))
		#expect(collection.slides.map(\.baseSlide.elementBuildOrder) == original.slides.map(\.baseSlide.elementBuildOrder))
		let join = try NativeEditBatch(data: Fixture.read("join.json"), relativeTo: Fixture.root)
		let result = try NativeBatchPreparation(batch: join, snapshot: Fixture.snapshot([native]), collectIssues: false)
		let joined = try #require(result.patches.first?.stream(replacing: native))
		let trial = try Fixture.presentation("verse-joined")
		let changes = try NativeEditChange.compare(joined.decodedValue(), trial.decodedValue())
		#expect(changes.allSatisfy { $0.path.hasSuffix("/text/rtf_data") })
		let slot = try #require(ordered.first)
		let fresh = try slot.richText(.init(document: joined.verifiedDocument(), identity: joined.identity))
		let stored = try slot.richText(.init(document: trial.verifiedDocument(), identity: trial.identity))
		#expect(fresh.original.isEqual(to: stored.original))
		#expect(stored.original.string == "Dawn\nNoon\nSunset")
	}
}

extension NativeDesignEditingTests {
	@Test func templatePathsAndMessageFallbacksTrackRenameReorderRelocationAndDeletion() throws {
		typealias Value = NativeWorkspaceValue
		let (theme, _, _) = try controls()
		let link = try NativeEditBatch(data: Fixture.read("link.json"), relativeTo: Fixture.root)
		let show = try NativeEditBatch(data: Fixture.read("show.json"), relativeTo: Fixture.root)
		let screen: Value = .string("76DF51A3-11ED-5E71-ABB9-23DDFBD54B09")
		let messages = try Fixture.intrinsic("Messages", id: link.operations[0].documentID, ["messages": .list([])])
		let workspace = try Fixture.intrinsic("Workspace", id: link.operations[2].documentID, [
			"cloud_output_screens": .list([.map(["uuid": screen, "name": .string("Audience")])]),
			"audience_looks": .list([.map(["uuid": .string("9B1A7501-2511-5B76-B326-FCA4EC76FC54"), "name": .string("Default"),
			                               "screen_looks": .list([.map(["pro_screen_uuid": screen])])])]),
		])
		let initial = Fixture.snapshot([theme, messages, workspace])
		let batch = NativeEditBatch(operations: link.operations + show.operations)
		let result = try NativeBatchPreparation(batch: batch, snapshot: initial, collectIssues: true)
		#expect(result.issues.isEmpty)
		#expect(result.outcomes.count == 8)
		let final = result.patches.reduce(initial) { $0.replacing($1) }
		let refs = try NativeWorkspaceReferences(snapshot: final)
		#expect(refs.uninspected.isEmpty)
		#expect(refs.links.allSatisfy { $0.resolution == .resolved })
		let name = "/root/messages/@9631CD07-1473-51A9-AC7A-13BE7EB8EF4E"
		let saved = try #require(final.streams.first { $0.identity.key == messages.identity.key })
		let editor = try NativeObjectEditor(document: saved.verifiedDocument(), identity: saved.identity)
		let target = try editor.resolve(name + "/template", as: "rv.data.TemplateIdentification")
		let metadata = try #require(target.value).object(at: name)
		#expect(metadata["name"] == .string("Studio Designs"))
		#expect(metadata["slide_name"] == .string("Verses"))
		#expect(metadata["slide_index"] == .integer(0))
		let real = try Fixture.history("natives-Messages", kind: "Messages", id: saved.identity.documentID)
		let local = try Fixture.history("natives-Messages-client", kind: "Messages", id: saved.identity.documentID, scope: .client)
		let changes: [NativePresentationOperation] = [
			.init(documentID: saved.identity.documentID, edit: .field(.set(path: name + "/clear_type", value: .integer(1)))),
			.init(documentID: saved.identity.documentID, edit: .field(.set(path: name + "/time_to_remove", value: .integer(10)))),
		]
		let edits = try NativeLocalWorkspaceWriter.prepare(changes, in: Fixture.snapshot(final.streams + [local]))
		#expect(edits.count == 1)
		let continued = try #require(edits.first?.stream(replacing: saved))
		#expect(try continued.protobufProjection().protobuf == real.protobufProjection().protobuf)
		let template = try #require(metadata["slide_uuid"]).uuid(at: name)
		let id = theme.identity.documentID
		let address = "/root/slides/@\(template)"
		let deletion = NativePresentationOperation(documentID: id, edit: .field(.remove(path: address)))
		let removal = try NativeBatchPreparation(batch: .init(operations: [deletion]), snapshot: final, collectIssues: true)
		#expect(removal.issues.contains { $0.code == .invalidReference })
		guard case let .design(.link(path, _, _)) = show.operations[0].edit else { Issue.record("Missing screen selector"); return }
		let remove = NativeEditBatch(operations: [
			deletion,
			.init(documentID: messages.identity.documentID, edit: .design(.unlink(path: name))),
			.init(documentID: workspace.identity.documentID, edit: .design(.unlink(path: path))),
		])
		let clean = try NativeBatchPreparation(batch: remove, snapshot: final, collectIssues: true)
		#expect(clean.issues.isEmpty)
		#expect(clean.patches.count == 3)
		let again = try NativeBatchPreparation(batch: .init(operations: [show.operations[0]]), snapshot: final, collectIssues: false)
		#expect(again.patches.isEmpty)
	}
}

extension NativeDesignEditingTests {
	@Test func actionPoliciesOverflowAndRepeatedDelivery() throws {
		let (theme, verse, _) = try controls()
		let source = try #require(slots(verse).dropFirst().first)
		let id = theme.identity.documentID
		let poem = try #require(UUID(uuidString: "77FBDD03-BB04-5F82-8B91-2C65E8071EF7"))
		let empty = UUID()
		let cue = "/root/cues/@\(source.cue)/actions"
		let template = "/root/slides/@\(poem)/actions"
		let target = verse.identity.documentID
		let keep = UUID()
		func clear(_ id: UUID) -> NativeEditValue {
			.object(["uuid": .string(id.uuidString), "name": .string("Clear"), "label": .object([:]), "type": .integer(5), "isEnabled": .boolean(true), "duration": .integer(0), "delay_time": .integer(0), "clear": .object(["target_layer": .integer(0), "content_destination": .integer(0)])])
		}
		func apply(_ policy: TemplateActionPolicy, template: UUID = poem, discard: Bool = false) -> NativePresentationOperation {
			.init(documentID: target, edit: .design(.apply(theme: id, template: template, paths: [source.slide], actions: policy, discardOverflow: discard)))
		}
		func perform(_ ops: [NativePresentationOperation], in snapshot: NativeWorkspaceSnapshot) throws -> NativeWorkspaceSnapshot {
			let patches = try NativeLocalWorkspaceWriter.prepare(ops, in: snapshot)
			return patches.reduce(snapshot) { $0.replacing($1) }
		}
		let initial = try perform([
			.init(documentID: id, edit: .design(.add(id: empty, name: "Blank", size: CGSize(width: 1920, height: 1080), text: nil, element: UUID(), after: poem))),
			.init(documentID: id, edit: .field(.insert(path: template, value: clear(UUID()), after: nil))),
			.init(documentID: target, edit: .field(.insert(path: cue, value: clear(keep), after: nil))),
		], in: Fixture.snapshot([verse, theme]))
		#expect(throws: (any Error).self) { try perform([apply(.preserve, template: empty)], in: initial) }
		_ = try perform([apply(.preserve, template: empty, discard: true)], in: initial)
		for policy in [TemplateActionPolicy.preserve, .append, .replace] {
			let first = try perform([apply(policy)], in: initial)
			let result = try #require(first.streams.first { $0.identity.documentID == target })
			let editor = try NativeObjectEditor(document: result.verifiedDocument(), identity: result.identity)
			let actions = try #require(try editor.resolve(cue).value).array(at: cue).compactMap(\.nativeID)
			#expect(actions.contains(keep) == (policy != .replace))
			#expect(actions.contains(source.action))
			#expect(actions.count == (policy == .append ? 3 : 2))
			let again = try NativeBatchPreparation(batch: .init(operations: [apply(policy)]), snapshot: first, collectIssues: false, reportChanges: true)
			#expect(again.outcomes.first?.status == .unchanged)
			#expect(again.patches.isEmpty)
		}
	}
}
