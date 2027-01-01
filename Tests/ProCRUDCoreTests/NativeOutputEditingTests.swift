import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Screen definitions, routing and reusable canvases")
struct NativeOutputEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Op = NativePresentationOperation
	typealias Value = NativeWorkspaceValue

	func uuid(_ raw: String) throws -> UUID {
		try #require(UUID(uuidString: raw))
	}

	let workspaceID = "2301E198-02CB-567A-9B93-4473E97EF0C2"
	let nativeStage = "38391D9E-8628-4A49-A019-758B86CB7358"
	let nativeScreen = "488B3671-E7A7-4FA5-9507-00C06B707069"
	let nativePart = "642BF97B-34FB-42B8-88AF-CE756C959932"
	let nativeLayout = "FE4FE752-797A-42BE-9426-B803B845F40D"
	let layoutSlide = "4F57C45B-8B93-4BE1-A932-5E9D3D0680FF"

	func initial() throws -> [NativeWorkspaceStream] {
		let id = try uuid(workspaceID)
		let existing = try NativeScreenConfiguration(screen: uuid("76DF51A3-11ED-5E71-ABB9-23DDFBD54B09"), name: "Studio Audience", role: .audience, size: .init(width: 1440, height: 900))
		let layers = NativeScreenConfiguration.layers(existing.screen)
		let look = Value.map(["uuid": .string(UUID().uuidString), "name": .string("Reference"), "screen_looks": .list([.map(layers)])])
		let live = Value.map(["uuid": .string(UUID().uuidString), "name": .string("Active"), "screen_looks": .list([.map(layers)])])
		let shared = try Fixture.intrinsic("Workspace", id: id, ["cloud_output_screens": .list([existing.shared]), "audience_looks": .list([look]), "masks": .list([])])
		let local = try Fixture.intrinsic("Workspace", id: id, scope: .client, ["pro_screens": .list([existing.local(part: UUID(), output: .unassigned, enabled: true)]), "live_audience_look": live, "stage_layout_mappings": .list([])])
		let slide = try NativeContentFactory.slide(uuid(layoutSlide), size: .init(width: 1920, height: 1080), text: nil, elementID: UUID())
		let stage = try Fixture.intrinsic("Stage", id: uuid("2BE86066-5D58-543A-BD94-7230FD03F6AA"), ["layouts": .list([.map(["name": .string("Studio Stage Native"), "uuid": .string(nativeLayout), "slide": slide])])])
		return try [shared, local, stage, Fixture.control("Props", "controls-native")]
	}

	func root(_ snapshot: NativeWorkspaceSnapshot, _ scope: NativeWorkspaceStream.Scope) throws -> [String: Value] {
		let stream = try #require(snapshot.streams.first { $0.identity.kind == "Workspace" && $0.identity.scope == scope })
		return try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
	}

	func configured() throws -> NativeWorkspaceSnapshot {
		let snapshot = try Fixture.snapshot(initial())
		let preparation = try NativeBatchPreparation(batch: Fixture.manifest("screen-control"), snapshot: snapshot, collectIssues: true)
		try #require(preparation.issues.isEmpty, "\(preparation.issues)")
		return preparation.patches.reduce(snapshot) { $0.replacing($1) }
	}

	@Test func reproducesNativeStageAndAudienceControlsIncludingNestedAssignmentID() throws {
		let final = try configured()
		let expected = try JSONDecoder().decode([String: Value].self, from: Fixture.read("screen-result.json"))
		let shared = try root(final, .shared)
		let local = try root(final, .client)
		let screens = try shared.required("cloud_output_screens", at: "/").array(at: "/")
		let routes = try local.required("pro_screens", at: "/").array(at: "/")
		#expect(Value.list(Array(screens.dropFirst())) == expected["screens"])
		#expect(Value.list(Array(routes.dropFirst())) == expected["local"])
		#expect(local["stage_layout_mappings"] == expected["mappings"])
		let looks = try shared.required("audience_looks", at: "/").array(at: "/") + [local.required("live_audience_look", at: "/")]
		for look in looks {
			let entries = try look.object(at: "/").required("screen_looks", at: "/").array(at: "/")
			#expect(entries.count == 2)
			#expect(entries.last == expected["layers"])
		}
		let index = try NativeWorkspaceReferences(snapshot: final)
		let link = try #require(index.links.first { $0.source.path.hasPrefix("/root/stage_layout_mappings/") && $0.source.path.hasSuffix("/layout") })
		#expect(link.targetID?.uuidString == layoutSlide)
		#expect(link.resolution == .resolved)
		#expect(link.destinations.first?.path == "/root/layouts/@\(nativeLayout)/slide")
	}

	@Test func commitsFourStreamsAndReplaysWithoutCopyingHardwareOrLeavingReferences() throws {
		try Fixture.withStore(configured().streams) { store in
			let batch = try Fixture.manifest("studio-output")
			let preparation = try NativeBatchPreparation(batch: batch, snapshot: store.read(), collectIssues: true)
			try #require(preparation.issues.isEmpty, "\(preparation.issues)")
			let commit = try store.apply(batch)
			#expect(commit.count == 4)
			let saved = try store.read()
			let index = try NativeWorkspaceReferences(snapshot: saved)
			#expect(index.uninspected.isEmpty)
			let mask = try #require(index.definitions.first { $0.type == "ProMask" })
			#expect(index.inbound(to: mask.address).count == 1)
			let prop = try #require(index.definitions.first { $0.type == "Cue" && $0.name == "Studio Break" })
			let stream = try #require(saved.streams.first { $0.identity.key == prop.address.stream })
			let value = try NativeDocumentTraversal.resolve(prop.address.path, in: stream.verifiedDocument(), identity: stream.identity).value
			let actions = try #require(value).object(at: "/").required("actions", at: "/").array(at: "/")
			#expect(try actions.first?.object(at: "/")["type"] == .integer(15))
			let replay = try store.apply(batch).allSatisfy(\.alreadyApplied)
			#expect(replay)
			let duplicate = try Fixture.manifest("duplicate-screen")
			var draft = NativeWorkspaceDraft(saved)
			try draft.apply(duplicate.operations[0])
			let copied = try #require(draft.assigned["screen"])
			#expect(draft.remapped.count == 2)
			let local = try root(draft.current, .client)
			let screen = try #require(try local.required("pro_screens", at: "/").array(at: "/").first { $0.nativeID == copied }).object(at: "/")
			#expect(try screen.required("RenderingEnabledOptional", at: "/").tagged(at: "/").value == .boolean(false))
			let parts = try screen.required("Arrangement", at: "/").tagged(at: "/").value.object(at: "/").required("screens", at: "/").array(at: "/")
			#expect(try parts.first?.object(at: "/")["output_display"] == nil)
			let deletion = try Op(documentID: uuid(workspaceID), edit: .output(.remove(screen: copied, references: .restrict)))
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([deletion], in: draft.current) }
			_ = try store.apply(duplicate)
			let after = try store.read()
			#expect(try root(saved, .client) == root(after, .client))
			#expect(try root(saved, .shared) == root(after, .shared))
		}
	}

	@Test func clientOnlyRoutingProtectsScopeAndRequiresMatchingScreenTypes() throws {
		let snapshot = try configured()
		let workspace = try uuid(workspaceID), stage = try uuid(nativeStage), screen = try uuid(nativeScreen), layout = try uuid(nativeLayout), part = try uuid(nativePart)
		func client(_ edit: NativeOutputEdit) -> Op {
			Op(documentID: workspace, scope: .client, edit: .output(edit))
		}
		let edits = [client(.rendering(screen: screen, enabled: nil)), client(.stage(screen: stage, layout: nil)), client(.route(screen: screen, part: part, output: .virtual(.syphon, id: UUID(), name: "Test", refreshRate: 30)))]
		let patches = try NativeLocalWorkspaceWriter.prepare(edits, in: snapshot)
		#expect(patches.count == 1)
		#expect(patches.first?.identity.scope == .client)
		let updated = patches.reduce(snapshot) { $0.replacing($1) }
		#expect(try NativeLocalWorkspaceWriter.prepare(edits, in: updated).isEmpty)
		for op in [
			client(.stage(screen: screen, layout: layout)),
			client(.stage(screen: stage, layout: UUID())),
			client(.route(screen: stage, part: part, output: .unassigned)),
			client(.bind(screen: screen, part: UUID(), output: .unassigned, enabled: false)),
			client(.rename(screen: screen, name: "Scoped incorrectly")),
			client(.arrangement(screen: stage, value: .object(["arrangement_combined": .object([:])]))),
			Op(documentID: workspace, edit: .output(.rendering(screen: screen, enabled: false))),
		] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([op], in: snapshot) }
		}
	}
}

extension NativeOutputEditingTests {
	@Test func patternSelectionAndSevenDistinctOverridesMatchNativeHistory() throws {
		let id = try uuid("0C5AD4E6-7E01-5C81-B7C2-FBCE69E1B236")
		let original = try Fixture.history("patterns-initial-client", kind: "TestPatterns", id: id, scope: .client)
		let control = try Fixture.history("patterns-client", kind: "TestPatterns", id: id, scope: .client)
		let intrinsic = try Fixture.intrinsic("TestPatterns", id: id, ["patterns": .list([])])
		let snapshot = try Fixture.snapshot(initial() + [original, intrinsic])
		let result = try NativeBatchPreparation(batch: Fixture.manifest("pattern-control"), snapshot: snapshot, collectIssues: true)
		try #require(result.issues.isEmpty, "\(result.issues)")
		try #require(result.patches.count == 1)
		let patch = result.patches[0]
		#expect(patch.identity.key == original.identity.key)
		let saved = try #require(patch.stream(replacing: original))
		#expect(try saved.decodedValue() == control.decodedValue())
		let updated = snapshot.replacing(patch)
		let index = try NativeWorkspaceReferences(snapshot: updated)
		#expect(index.links.first { $0.relation == "test_pattern_id" }?.resolution == .builtIn)
		let command = Op(documentID: id, scope: .client, edit: .output(.pattern(.configure(.text, properties: ["text": .string("Overridden")], location: .stage, logo: .proPresenter, identify: false))))
		let reset = Op(documentID: id, scope: .client, edit: .output(.pattern(.reset(.text))))
		let cleared = try NativeLocalWorkspaceWriter.prepare([command, reset], in: updated).reduce(updated) { $0.replacing($1) }
		let local = try #require(cleared.streams.first { $0.identity.key == original.identity.key })
		let data = try local.decodedValue().object(at: "/").required("root", at: "/").object(at: "/")
		let state = try data.required("state", at: "/").object(at: "/")
		#expect(state["test_pattern_id"] == .string(NativeTestPattern.text.definition.id))
		#expect(state["display_location"] == .integer(2))
		#expect(state["specific_screen"] == .null)
		let properties = try data.required("patterns", at: "/").array(at: "/")
		#expect(!properties.contains { $0.nativeID?.uuidString == NativeTestPattern.text.definition.id })
		#expect(try NativeLocalWorkspaceWriter.prepare([reset], in: cleared).isEmpty)
	}

	@Test func updatingFontAndColorOverridesKeepsUnspecifiedComponents() throws {
		let stream = try Fixture.intrinsic("TestPatterns", scope: .client, ["patterns": .list([])])
		let before = Fixture.snapshot([stream])
		func op(_ name: NativeTestPattern, _ property: String, _ members: [String: NativeEditValue]) -> Op {
			.init(documentID: stream.identity.documentID, scope: .client, edit: .output(.pattern(.configure(name, properties: [property: .object(members)], location: nil, logo: nil, identify: nil))))
		}
		let initial = [
			op(.text, "font", ["name": .string("AvenirNext-Bold"), "size": .integer(64), "bold": .boolean(true)]),
			op(.solidColor, "color", ["red": .integer(1), "green": .number(0.5), "blue": .integer(0), "alpha": .integer(1)]),
		]
		let change = [op(.text, "font", ["size": .integer(84)]), op(.solidColor, "color", ["alpha": .number(0.25)])]
		let after = try NativeLocalWorkspaceWriter.prepare(initial + change, in: before).reduce(before) { $0.replacing($1) }
		let complete = [
			op(.text, "font", ["name": .string("AvenirNext-Bold"), "size": .integer(84), "bold": .boolean(true)]),
			op(.solidColor, "color", ["red": .integer(1), "green": .number(0.5), "blue": .integer(0), "alpha": .number(0.25)]),
		]
		let expected = try NativeLocalWorkspaceWriter.prepare(complete, in: before).reduce(before) { $0.replacing($1) }
		#expect(try after.streams[0].decodedValue() == expected.streams[0].decodedValue())
		#expect(try NativeLocalWorkspaceWriter.prepare([change[1]], in: after).isEmpty)
	}

	@Test func allBuiltInsAppearedInSelectionHistoryAndAnEmptyClientMaySetItsOwnPreferences() throws {
		let history = try Fixture.history("patterns-client", kind: "TestPatterns", id: UUID(), scope: .client).verifiedDocument()
		let changes = history.exportJsonUpdates(startVv: VersionVector(), endVv: history.oplogVv())
		#expect(NativeTestPattern.catalog.count == 10)
		#expect(Set(NativeTestPattern.catalog.map(\.id)).count == 10)
		for item in NativeTestPattern.catalog {
			#expect(changes.contains(item.id))
			#expect(UUID(uuidString: item.id) != nil)
		}
		let stream = try Fixture.intrinsic("TestPatterns", scope: .client, ["patterns": .list([])])
		let snapshot = Fixture.snapshot([stream])
		func op(_ pattern: NativeTestPattern, _ properties: [String: NativeEditValue], screen: UUID? = nil) -> Op {
			.init(documentID: stream.identity.documentID, scope: .client, edit: .output(.pattern(.configure(pattern, properties: properties, location: screen.map { .screen($0) }, logo: nil, identify: nil))))
		}
		let font = NativeEditValue.object(["family": .string("Avenir Next"), "name": .string("AvenirNext-Bold"), "size": .integer(64), "bold": .boolean(true)])
		let ops = [op(.text, ["font": font, "text": .string("Welcome")]), op(.blendGrid, ["centerCircle": .boolean(false)])]
		let saved = try NativeLocalWorkspaceWriter.prepare(ops, in: snapshot).reduce(snapshot) { $0.replacing($1) }
		try saved.streams[0].protobufProjection().requireComplete()
		for invalid in [op(.lines, ["speed": .integer(101)]), op(.colorBars, ["text": .string("No")]), op(.focus, ["showGrid": .integer(1)]), op(.text, [:], screen: UUID())] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([invalid], in: saved) }
		}
	}

	@Test func stageActionInitiallyListsTheScreensWithNoLayoutSelected() throws {
		let snapshot = try configured()
		let author = try NativeActionAuthor(snapshot: snapshot)
		let action = try author.make(uuid("F68DD3F9-B1A0-41B8-ADEA-AD5CE6970C83"), spec: .init(kind: .stage)).object(at: "/")
		#expect(action["name"] == .string("Stage"))
		let body = try action.required("ActionTypeData", at: "/").tagged(at: "/").value.object(at: "/")
		let assignments = try body.required("stage_screen_assignments", at: "/").array(at: "/")
		#expect(assignments == [.map(["screen": .map(["parameter_uuid": .string(nativeStage), "parameter_name": .string("Studio Stage")]), "layout": .map(["parameter_name": .null, "parameter_uuid": .null])])])
	}
}

extension NativeOutputEditingTests {
	@Test func croppedHardwareWarnsAndCopiesKeepTheBlendWithoutTheHardware() throws {
		let before = try Fixture.snapshot(initial())
		let commands = try Fixture.manifest("panorama").operations
		let batch = NativeEditBatch(operations: Array(commands.prefix(6)))
		let prepared = try NativeBatchPreparation(batch: batch, snapshot: before, collectIssues: true)
		try #require(prepared.issues.isEmpty, "\(prepared.issues)")
		#expect(prepared.outcomes.flatMap(\.warnings).map(\.code) == [.croppedCornerPins])
		let cropped = prepared.patches.reduce(before) { $0.replacing($1) }
		let original = try #require(try root(cropped, .shared).required("cloud_output_screens", at: "/").array(at: "/").last?.nativeID)
		let newID = UUID()
		let op = try Op(documentID: uuid(workspaceID), edit: .output(.duplicate(screen: original, id: newID, name: "Spare")))
		let after = try NativeLocalWorkspaceWriter.prepare([op], in: cropped).reduce(cropped) { $0.replacing($1) }
		let screens = try root(after, .client).required("pro_screens", at: "/").array(at: "/")
		func parts(_ screen: UUID) throws -> [Value] {
			let row = try #require(screens.first { $0.nativeID == screen })
			let content = try row.object(at: "/").required("Arrangement", at: "/").tagged(at: "/")
			#expect(content.tag == "arrangement_edge_blend")
			return try content.value.object(at: "/").required("screens", at: "/").array(at: "/")
		}
		let source = try parts(original), copy = try parts(newID)
		#expect(copy.count == 2)
		#expect(Set(copy.compactMap(\.nativeID)).isDisjoint(with: source.compactMap(\.nativeID)))
		for (left, right) in zip(source, copy) {
			let old = try left.object(at: "/"), new = try right.object(at: "/")
			#expect(old["output_display"] != nil && new["output_display"] == nil)
			#expect(old["corner_values"] == new["corner_values"])
			#expect(try new.required("alpha_settings", at: "/").object(at: "/")["alpha_device"] == nil)
		}
		let edges = try NativeWorkspaceReferences(snapshot: after).links.filter { $0.relation == "EdgeBlend.Screen" }
		#expect(edges.count == 8)
		#expect(edges.allSatisfy { $0.resolution == .resolved })
		let uncropped = try Fixture.manifest("panorama-pins").operations[0]
		let saved = try NativeBatchPreparation(batch: .init(operations: [uncropped]), snapshot: after, collectIssues: true)
		#expect(saved.issues.isEmpty)
		#expect(saved.outcomes.flatMap(\.warnings).isEmpty)
	}

	@Test func nativeBlendIsIdempotentAndRoutingSurvivesMirrorGroupAndOverlapChanges() throws {
		let initial = try configured()
		let control = try JSONDecoder().decode(Value.self, from: Fixture.read("screen-blend.json"))
		let instance = try #require(initial.streams.first { $0.identity.kind == "Workspace" && $0.identity.scope == .client })
		let document = try instance.verifiedDocument()
		let editor = NativeObjectEditor(document: document, identity: instance.identity)
		let node = try editor.resolve("/root/pro_screens/@" + nativeScreen)
		try editor.update(control.object(at: node.path), at: node)
		let changed = try Fixture.stream(document, kind: "Workspace", id: uuid(workspaceID), scope: .client)
		let streams = initial.streams.map { $0.identity.key == changed.identity.key ? changed : $0 }
		let size = try Op(documentID: uuid(workspaceID), edit: .field(.set(path: "/root/cloud_output_screens/@" + nativeScreen + "/size/width", value: .integer(3648))))
		let snapshot = Fixture.snapshot(streams)
		let baseline = try NativeLocalWorkspaceWriter.prepare([size], in: snapshot).reduce(snapshot) { $0.replacing($1) }
		let check = try Fixture.manifest("blend-control")
		let prepared = try NativeBatchPreparation(batch: check, snapshot: baseline, collectIssues: true)
		try #require(prepared.issues.isEmpty, "\(prepared.issues)")
		#expect(prepared.patches.isEmpty)
		let refs = try NativeWorkspaceReferences(snapshot: baseline)
		let links = refs.links.filter { $0.relation == "EdgeBlend.Screen" }
		#expect(links.count == 2)
		#expect(links.allSatisfy { $0.resolution == .resolved })
		let batch = try Fixture.manifest("splits")
		let setup = try NativeBatchPreparation(batch: batch, snapshot: baseline, collectIssues: true)
		try #require(setup.issues.isEmpty, "\(setup.issues)")
		let result = setup.patches.reduce(baseline) { $0.replacing($1) }
		let shared = try root(result, .shared).required("cloud_output_screens", at: "/").array(at: "/")
		let dimensions = try shared.suffix(3).map { try $0.object(at: "/").required("size", at: "/") }
		#expect(dimensions == [CGSize(width: 3840, height: 2160), .init(width: 1280, height: 720), .init(width: 2480, height: 720)].map(NativeScreenConfiguration.dimensions))
		let routes = try root(result, .client).required("pro_screens", at: "/").array(at: "/").suffix(3).map { try $0.object(at: "/").required("Arrangement", at: "/").tagged(at: "/") }
		#expect(routes.map(\.tag) == ["arrangement_combined", "arrangement_single", "arrangement_edge_blend"])
		let parts = try routes.map { try $0.value.object(at: "/").required("screens", at: "/").array(at: "/") }
		#expect(parts.map(\.count) == [4, 2, 2])
		let first = try parts[0][0].object(at: "/first")
		#expect(first["corner_pinning_enabled"] == .boolean(true))
		#expect(try first.required("output_display", at: "/").object(at: "/")["name"] == .string("Studio Virtual"))
		let finish = try NativeBatchPreparation(batch: Fixture.manifest("finish-splits"), snapshot: result, collectIssues: true)
		try #require(finish.issues.isEmpty, "\(finish.issues)")
		let restored = finish.patches.reduce(result) { $0.replacing($1) }
		#expect(try root(restored, .shared).required("cloud_output_screens", at: "/").array(at: "/").count == 3)
		#expect(try NativeWorkspaceReferences(snapshot: restored).links.allSatisfy { $0.resolution != .unresolved })
	}
}

extension NativeOutputEditingTests {
	@Test func spacingIsAChildOfTheGridToggleAndSurvivesHidingTheGrid() throws {
		let original = try Fixture.intrinsic("TestPatterns", scope: .client, ["patterns": .list([])])
		let id = original.identity.documentID
		let control = try Fixture.history("grid-client", kind: "TestPatterns", id: id, scope: .client)
		func grid(_ stream: NativeWorkspaceStream) throws -> Value? {
			let patterns = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/").required("patterns", at: "/").array(at: "/")
			return patterns.first { $0.nativeID?.uuidString == NativeTestPattern.focus.definition.id }
		}
		func op(_ properties: [String: NativeEditValue]) -> Op {
			.init(documentID: id, scope: .client, edit: .output(.pattern(.configure(.focus, properties: properties, location: nil, logo: nil, identify: nil))))
		}
		let start = Fixture.snapshot([original])
		let changes = [op(["gridSpacing": .integer(56)]), op(["gridSpacing": .integer(41)]), op(["showGrid": .boolean(false)])]
		let saved = try NativeLocalWorkspaceWriter.prepare(changes, in: start).reduce(start) { $0.replacing($1) }
		let expected = try #require(try grid(control))
		#expect(try grid(saved.streams[0]) == expected)
		#expect(try NativeLocalWorkspaceWriter.prepare([op(["showGrid": .boolean(false), "gridSpacing": .integer(41)])], in: saved).isEmpty)
		let reset = try NativeLocalWorkspaceWriter.prepare([op(["gridSpacing": .null])], in: saved).reduce(saved) { $0.replacing($1) }
		let direct = try NativeLocalWorkspaceWriter.prepare([op(["showGrid": .boolean(false)])], in: start).reduce(start) { $0.replacing($1) }
		#expect(try grid(reset.streams[0]) == grid(direct.streams[0]))
		for invalid in [op(["gridSpacing": .integer(0)]), op(["showGrid": .null, "gridSpacing": .integer(42)])] {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([invalid], in: saved) }
		}
	}
}

extension NativeOutputEditingTests {
	@Test func aNewSharedScreenGetsLookRowsAndItsFirstBindingUsesSharedOrder() throws {
		let batch = try Fixture.manifest("orbit-settings")
		let commands = batch.operations.filter { $0.documentID.uuidString == workspaceID }
		let shared = try #require(commands.first)
		let binding = try #require(commands.first { $0.scope == .client })
		let initial = try Fixture.snapshot(initial())
		var draft = NativeWorkspaceDraft(initial)
		try draft.apply(shared)
		let monitor = try uuid("56D12091-9E6A-5E67-B8E2-8420C2BFCF21")
		let sharedRoot = try root(draft.current, .shared)
		let definitions = try sharedRoot.required("cloud_output_screens", at: "/root").array(at: "/screens")
		#expect(definitions.first?.nativeID == monitor)
		let look = try #require(sharedRoot.required("audience_looks", at: "/root").array(at: "/looks").first)
		let layers = try look.object(at: "/look").required("screen_looks", at: "/look").array(at: "/layers")
		#expect(layers.last == .map(NativeScreenConfiguration.layers(monitor)))
		#expect(try root(initial, .client) == root(draft.current, .client))
		try draft.apply(binding)
		#expect(try root(draft.current, .shared) == sharedRoot)
		let routes = try root(draft.current, .client).required("pro_screens", at: "/").array(at: "/screens")
		#expect(routes.map(\.nativeID) == definitions.map(\.nativeID))
		#expect(throws: NativeSemanticError.self) { try draft.apply(binding) }
	}
}
