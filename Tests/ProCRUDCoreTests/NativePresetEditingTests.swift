import Foundation
import Loro
import Testing
@testable import ProCRUDCore

extension NativeEditingFixture {
	static func motion(_ name: String = "fx") throws -> NativeWorkspaceStream {
		try history(name + "-Motion", kind: "Presentation", id: #require(UUID(uuidString: "185F6173-CD81-5D77-8FE9-099C1BF1635B")), path: "Default/Motion Control")
	}

	static func favorites() throws -> [NativeWorkspaceStream] {
		try [
			history("fx-Transition", kind: "Transition", id: #require(UUID(uuidString: "6A3D8D8B-7B45-4C80-9703-2D28F617D5CE")), path: "Move In 1_25s"),
			history("fx-Effect", kind: "Effect", id: #require(UUID(uuidString: "EC7A2380-220E-4B25-A082-C0A20647FE67")), path: "Studio Grade"),
			history("fx-PlaylistMedia", kind: "PlaylistMedia", id: #require(UUID(uuidString: "7AB0161C-0FA5-51EE-AA34-23FE0B2C3AAF"))),
			motion(),
		]
	}
}

@Suite("Transition favorites and media effects presets")
struct NativePresetEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation
	typealias Value = NativeWorkspaceValue
	typealias Transfer = NativeDocumentTransfer

	func root(_ stream: NativeWorkspaceStream) throws -> [String: Value] {
		try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
	}

	@Test func nativeFavoriteLinksAreByDefinitionRatherThanCatalogID() throws {
		let streams = try Fixture.favorites()
		let initial = Fixture.snapshot(streams)
		for stream in streams.prefix(2) {
			let projection = try stream.protobufProjection()
			try projection.requireComplete()
			#expect(projection.messageType == "rv.data.\(stream.identity.kind).Preset")
			#expect(try root(stream)["uuid"] != .string(stream.identity.documentID.uuidString))
		}
		let graph = try NativeWorkspaceReferences(snapshot: initial)
		#expect(graph.uninspected.isEmpty)
		let links = graph.links.filter { $0.relation == "favorite_uuid" || $0.relation == "selected_effect_preset_uuid" }
		#expect(links.count == 3)
		#expect(links.allSatisfy { $0.resolution == .resolved && $0.destinations.first?.path == "/root" })
		let before = try Fixture.snapshot([Fixture.motion("pre-fx")])
		let plan = try NativeBatchPreparation(batch: Fixture.manifest("transit"), snapshot: before, collectIssues: true)
		try #require(plan.issues.isEmpty)
		let actual = try #require(plan.patches.first?.stream(replacing: before.streams.first))
		#expect(try root(actual) == root(Fixture.motion("transit")))
	}

	@Test func mixedBatchRefreshesCopiesRenamesAndPreservesIndependentEffects() throws {
		try Fixture.withStore(Fixture.favorites()) { store in
			let batch = try Fixture.manifest("favorites")
			let written = try store.apply(batch)
			#expect(written.count == 7)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let saved = try store.read()
			let definitions = saved.streams.filter { NativePreset(kind: $0.identity.kind) != nil }
			#expect(definitions.count == 6)
			for document in definitions {
				let value = try root(document)
				#expect(value["name"] == document.identity.corePath.map(Value.string))
				try document.protobufProjection().requireComplete()
			}
			let graph = try NativeWorkspaceReferences(snapshot: saved)
			let links = graph.links.filter { $0.relation == "favorite_uuid" || $0.relation == "selected_effect_preset_uuid" }
			#expect(links.count == 7)
			#expect(links.allSatisfy { $0.resolution == .resolved })
			let motion = try #require(saved.streams.first { $0.identity.kind == "Presentation" })
			let selected = try root(motion).required("transition", at: "/").object(at: "/")
			let push = try #require(definitions.first { $0.identity.corePath == "Studio Push" })
			let favorite = try root(push).required("transition", at: "/").object(at: "/")
			#expect(selected["duration"] == .number(1.75))
			#expect(selected["favorite_uuid"] == favorite["favorite_uuid"])
			#expect(selected["effect"]?.nativeID != favorite["effect"]?.nativeID)
			let refresh = Operation(documentID: push.identity.documentID, edit: .preset(.reapply))
			let repeated = try NativeBatchPreparation(batch: .init(operations: [refresh]), snapshot: saved, collectIssues: true)
			#expect(repeated.issues.isEmpty)
			#expect(repeated.patches.isEmpty)
			let remove = Operation(documentID: push.identity.documentID, edit: .catalog(.remove))
			#expect(throws: (any Error).self) { try store.apply(.init(operations: [remove])) }
			let unlink = Operation(documentID: motion.identity.documentID, edit: .preset(.unlink(path: "/root/transition")))
			let receipts = try store.apply(.init(operations: [unlink, remove], batchID: UUID()))
			let operation = try #require(receipts.first { $0.documentID == push.identity.documentID })
			let restore = Operation(documentID: push.identity.documentID, edit: .catalog(.restore(receipt: operation.operationID, path: "Restored", after: nil)))
			_ = try store.apply(.init(operations: [restore]))
			let restored = try #require(store.read().streams.first { $0.identity.corePath == "Restored" })
			#expect(try root(restored)["name"] == .string("Restored"))
			#expect(try root(restored)["transition"] == .map(favorite))
		}
	}

	@Test func presetTransfersRemapTheSelfReferenceAndKeepTheReplacedDefinition() throws {
		for original in try Fixture.favorites().prefix(2) {
			let id = UUID()
			let kind = try #require(Transfer.Kind(rawValue: original.identity.kind))
			let bytes = try original.protobufProjection().protobuf
			let input = Transfer.Source.interchange(kind: kind, data: bytes)
			let create = Operation(documentID: id, edit: .transfer(.init(source: input, mode: .create, path: "Imported")))
			let update = Operation(documentID: id, edit: .transfer(.init(source: input, mode: .replace)))
			let duplicate = Operation(documentID: UUID(), edit: .catalog(.duplicate(source: id, path: "Duplicate", after: nil)))
			let merge = Operation(documentID: id, edit: .transfer(.init(source: input, mode: .merge, namespace: UUID())))
			var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
			try draft.apply(create)
			let copy = try root(draft.stream(create.key))
			#expect(try root(original)["uuid"] != copy["uuid"])
			#expect(copy["name"] == .string("Imported"))
			try draft.apply(update)
			#expect(try root(draft.stream(create.key))["uuid"] == copy["uuid"])
			try draft.apply(duplicate)
			let clone = try root(draft.stream(duplicate.key))
			#expect(copy["uuid"] != clone["uuid"])
			#expect(clone["name"] == .string("Duplicate"))
			if kind == .transition {
				#expect(try clone["transition"]?.object(at: "/")["favorite_uuid"] == clone["uuid"])
				#expect(throws: (any Error).self) { try draft.apply(merge) }
			} else {
				try draft.apply(merge)
				let effects = try root(draft.stream(create.key)).required("effects", at: "/").array(at: "/")
				#expect(effects.count == 2)
				#expect(effects[0].nativeID != effects[1].nativeID)
			}
			let graph = try NativeWorkspaceReferences(snapshot: draft.current)
			#expect(graph.uninspected.isEmpty)
			#expect(graph.links.allSatisfy { $0.resolution == .resolved })
		}
	}
}

extension NativePresetEditingTests {
	@Test func presentationPickerMatchesTheNativeHistoryForEveryRenderer() throws {
		let doc = LoroDoc()
		_ = try doc.import(bytes: Fixture.read("picker-Transition.loro"))
		// Final operation of each distinct selection on the native editor's peer.
		// Use the last occurrence when the picker revisited a renderer.
		let selections: [Int32] = [96, 107, 118, 186, 197, 208, 219, 252, 263, 274, 285, 325, 336,
		                           354, 365, 405, 416, 434, 445, 492, 503, 572, 590, 608, 619, 630,
		                           648, 659, 670, 681, 692, 703, 714, 725, 757, 775, 793]
		var names = Set<String>()
		for counter in selections {
			try doc.checkout(frontiers: .fromId(id: .init(peer: 898_452, counter: counter)))
			let root = try Value(doc.getMap(id: "root").getDeepValue()).object(at: "/root")
			let transition = try root.required("transition", at: "/").object(at: "/transition")
			let expected = try transition.required("effect", at: "/transition")
			let id = try #require(expected.nativeID)
			let name = try expected.object(at: "/").required("name", at: "/").text(at: "/")
			names.insert(name)
			let value = try NativePreset.transition.input(.object([
				"duration": .number(0.6), "effect": .object(["renderer": .string(name), "uuid": .string(id.uuidString)]),
			])).object(at: "/")
			#expect(value["effect"] == expected, "\(name)")
		}
		#expect(names.count == 37)
		let catalog = try NativeEffectCatalog()
		#expect(Set(catalog.transitionRenderers.map(\.name)).subtracting(names) == ["Fade Reveal", "Mask Reveal", "Blur Reveal", "Blur Reveal Random", "Zoom Reveal", "Zoom Blur Reveal"])
		#expect(Set(catalog.transitionRenderers.map(\.renderID)).count == 43)
	}

	@Test func everySlideTransitionAndNestedBuildSurvivesContinuedEditing() throws {
		var draft = try NativeWorkspaceDraft(Fixture.snapshot([NativeWorkspaceSeed.initialLibrary()]))
		for name in ["picker", "letterforms"] {
			for edit in try Fixture.manifest(name).operations {
				try draft.apply(edit)
			}
		}
		let gallery = try #require(draft.current.streams.first { $0.identity.kind == "Presentation" })
		let id = gallery.identity.documentID
		let saved = try Fixture.history("continued-Transitions", kind: "Presentation", id: id, path: gallery.identity.corePath)
		func transitions(_ stream: NativeWorkspaceStream) throws -> [String: Value] {
			let doc = try stream.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: stream.identity, document: doc)
			var result = [String: Value]()
			try traversal.visit(Value(doc.getDeepValue())) { node in
				if node.message == "rv.data.Transition", let data = node.value, data != .null {
					result[node.path] = data
				}
			}
			return result
		}
		// Reproduce the two changes made in Build, without detaching either favorite.
		let doc = try gallery.verifiedDocument()
		var traversal = try NativeDocumentTraversal(identity: gallery.identity, document: doc)
		var edits: [Operation] = []
		let first = try #require(gallery.presentationLayout().orderedCueIDs().first)
		try traversal.visit(Value(doc.getDeepValue())) { node in
			if node.owner == "rv.data.Effect.EffectVariable.EffectFloat", node.value == .number(12.5) {
				edits.append(Operation(documentID: id, edit: .field(.set(path: node.path, value: .number(14.25)))))
			} else if node.path.hasPrefix("/root/cues/@\(first)/"), node.path.hasSuffix("/build_in/transition/duration") {
				edits.append(Operation(documentID: id, edit: .field(.set(path: node.path, value: .number(0.95)))))
			}
		}
		try #require(edits.count == 2)
		for edit in edits {
			try draft.apply(edit)
		}
		let actual = try transitions(draft.stream(gallery.identity.key))
		let expected = try transitions(saved)
		#expect(actual.count == 43)
		#expect(try actual.values.filter { try $0.object(at: "/").optional("text_animation") != nil }.count == 6)
		#expect(actual == expected)
	}

	@Test func transitionRenderersExpandInTransitionsAndInNestedAnimations() throws {
		let catalog = try NativeEffectCatalog()
		#expect(catalog.variableChoices["motion"]?["EFFECT_MOTION_GROW"] == 2)
		#expect(catalog.variableChoices["motion_style"]?["EFFECT_MOTION_STYLE_DRAMATIC"] == 4)
		let token = UUID().uuidString
		let id = NativeEditValue.string(token)
		func authored(_ name: String, _ values: [String: NativeEditValue]) throws -> Value {
			try NativePreset.transition.input(.object([
				"duration": .number(0.5),
				"effect": .object(["renderer": .string("Dissolve"), "uuid": .string(UUID().uuidString)]),
				"text_animation": .object(["duration": .number(0.75), "effect": .object(["renderer": .string(name), "uuid": id, "values": .object(values)])]),
			]))
		}
		for renderer in catalog.transitionRenderers where renderer.name.contains(" Reveal") {
			let data = try authored(renderer.name, ["Grouping": .string("EFFECT_GROUPING_WORD")]).object(at: "/")
			try NativePreset.checkTransition(data, path: "/")
			let animation = try data.required("text_animation", at: "/").object(at: "/")
			let effect = try animation.required("effect", at: "/").object(at: "/")
			#expect(effect["render_id"] == .string(renderer.renderID))
			#expect(effect["uuid"] == .string(token))
			let variables = try effect.required("variables", at: "/").array(at: "/")
			let grouping = try #require(variables.first).object(at: "/").required("Type", at: "/").tagged(at: "/")
			#expect(grouping.tag == "grouping")
			#expect(grouping.value == .map(["grouping": .integer(2)]))
		}
		#expect(throws: (any Error).self) { try authored("Blur", [:]) }
		#expect(throws: (any Error).self) { try authored("Fade Reveal", ["Motion": .integer(3)]) }
		#expect(throws: (any Error).self) { try authored("Mask Reveal", ["Motion": .integer(1)]) }
	}

	@Test func theAnimationFavoriteIsIndependentOfTheEnclosingTransition() throws {
		let pair = try Fixture.manifest("evening-presets")
		let source = try #require(pair.operations.first { op in
			guard case .preset(.favorite) = op.edit else { return false }
			return true
		})
		let enclosing = try #require(pair.operations.last)
		let nested = "/root/transition/text_animation"
		try Fixture.withStore(Fixture.favorites()) { store in
			let receipts = try store.apply(pair)
			#expect(receipts.count == 3)
			#expect(try store.apply(pair).allSatisfy(\.alreadyApplied))
			let original = try store.read()
			let lyrics = try #require(original.streams.first { $0.identity.key == source.key })
			let originalID = try #require(root(lyrics)["uuid"])
			func parent(_ state: NativeWorkspaceSnapshot) throws -> [String: Value] {
				let document = try #require(state.streams.first { $0.identity.key == enclosing.key })
				return try root(document).required("transition", at: "/").object(at: "/")
			}
			let scene = try parent(original)
			let animation = try scene.required("text_animation", at: "/").object(at: "/")
			#expect(animation["favorite_uuid"] == originalID)
			#expect(scene["favorite_uuid"] != originalID)
			let choices = try NativeWorkspaceTargets(snapshot: original, operation: .unlinkPreset)
			let target = try #require(choices.documents.first { $0.identity.key == enclosing.key })
			#expect(target.targets.map(\.path) == [nested])
			let change = Operation(documentID: source.documentID, edit: .field(.set(path: "/root/transition/duration", value: .number(1.25))))
			let reapply = Operation(documentID: source.documentID, edit: .preset(.reapply))
			_ = try store.apply(.init(operations: [change, reapply]))
			let refreshed = try store.read()
			let after = try parent(refreshed)
			#expect(after["favorite_uuid"] == scene["favorite_uuid"])
			#expect(after["effect"] == scene["effect"])
			let text = try after.required("text_animation", at: "/").object(at: "/")
			#expect(text["effect"] == animation["effect"])
			#expect(text["duration"] == .number(1.25))
			#expect(try NativeLocalWorkspaceWriter.prepare([reapply], in: refreshed).isEmpty)
			let remove = Operation(documentID: source.documentID, edit: .catalog(.remove))
			let unlink = Operation(documentID: enclosing.documentID, edit: .preset(.unlink(path: nested)))
			let outer = Operation(documentID: enclosing.documentID, edit: .preset(.unlink(path: "/root/transition")))
			#expect(throws: (any Error).self) { try store.apply(.init(operations: [remove])) }
			#expect(throws: (any Error).self) { try store.apply(.init(operations: [outer])) }
			_ = try store.apply(.init(operations: [unlink, remove]))
			let detached = try parent(store.read())
			#expect(detached["favorite_uuid"] == scene["favorite_uuid"])
			let inline = try detached.required("text_animation", at: "/").object(at: "/")
			#expect(inline.optional("favorite_uuid") == nil)
			#expect(inline["effect"] == text["effect"])
		}
	}

	@Test func reproducesAllNativeMediaEffectDefaultsIncludingTheTypedParameters() throws {
		let controls = try Fixture.history("palette-Effect", kind: "Effect", id: #require(UUID(uuidString: "6480F5CE-BF49-4072-9B8B-7F82730EC25B")), path: "Studio Controls")
		let values = try root(controls).required("effects", at: "/").array(at: "/")
		let samples = try NativeEffectCatalog(snapshot: Fixture.snapshot(Fixture.favorites() + [controls]))
		#expect(samples.uninspected?.isEmpty == true)
		#expect(samples.presets?.count == 3)
		#expect(samples.transitions?.contains { $0.name == "Move In" } == true)
		#expect(samples.transitions?.contains { $0.type == "rv.data.Transition.TextAnimation" } == true)
		try #require(samples.media.count == 38 && values.count == 38)
		#expect(samples.media.flatMap(\.variables).count == 76)
		#expect(Set(samples.media.map(\.renderID)).count == 38)
		let inputs = try zip(values, samples.media).map { native, effect in
			let id = try #require(native.nativeID)
			return NativeEditValue.object(["effect": .string(effect.name), "uuid": .string(id.uuidString), "enabled": .boolean(false)])
		}
		let authored = try NativePreset.effect.input(.array(inputs))
		let effects = try authored.array(at: "/")
		for (expected, result) in zip(values, effects) {
			#expect(expected == result)
		}
		let uid = NativeEditValue.string(UUID().uuidString)
		func custom(_ value: NativeEditValue) throws -> Value {
			try NativePreset.effect.input(.array([.object(["effect": .string("Blur"), "uuid": uid, "values": value])]))
		}
		let customEffect = try custom(.object(["Intensity": .number(0.75)]))
		#expect(try customEffect.array(at: "/").first?.nativeID == uid.uuid)
		#expect(throws: (any Error).self) { try custom(.object(["Typo": .number(1)])) }
		#expect(throws: (any Error).self) { try custom(.object(["Intensity": .string("bad")])) }
		#expect(throws: (any Error).self) { try NativePreset.effect.input(.array([.object(["effect": .string("Missing"), "uuid": uid])])) }
	}

	@Test func copyToAnotherWorkspacePreservesASeparatePresetPerTargetAndResolvesBackReferences() throws {
		let streams = try Fixture.favorites()
		let initial = try #require(streams.first)
		try Fixture.withStore([initial]) { source in
			let state = try source.read()
			let input = try Transfer.Source.workspace(root: source.root, workspaceID: state.workspaceID, revision: state.revision, document: initial.identity.documentID)
			try Fixture.withStore([initial]) { destination in
				let operation = Operation(documentID: UUID(), edit: .transfer(.init(source: input, mode: .create, path: "Other")))
				let batch = NativeEditBatch(operations: [operation], batchID: UUID())
				let plan = try NativeBatchPreparation(batch: batch, snapshot: destination.read(), collectIssues: true)
				try #require(plan.issues.isEmpty, "\(plan.issues)")
				_ = try destination.apply(batch)
				let copy = try #require(destination.read().streams.first { $0.identity.key == operation.key })
				let previous = try root(initial), next = try root(copy)
				#expect(previous["uuid"] != next["uuid"])
				#expect(try next["transition"]?.object(at: "/")["favorite_uuid"] == next["uuid"])
				#expect(try source.read().revision == state.revision)
			}
		}
	}
}

extension NativePresetEditingTests {
	@Test(arguments: [false, true]) func transferReservesEachCatalogIndependently(existingEffect: Bool) throws {
		try Fixture.withStore(Fixture.favorites()) { source in
			_ = try source.apply(Fixture.manifest("favorites"))
			let saved = try source.read()
			let wash = try #require(saved.streams.first { $0.identity.corePath == "Studio Wash" })
			let rename = Operation(documentID: wash.identity.documentID, edit: .catalog(.move(path: "Studio Push", after: nil, references: .restrict)))
			_ = try source.apply(.init(operations: [rename]))
			let movie = Fixture.repo.appendingPathComponent("Fixtures/ProPresenter/Media/frame-test-30fps-480p.mp4")
			let media = "Media/Assets/First-Light-Video.mp4"
			let asset = source.root.appendingPathComponent(media)
			try FileManager.default.createDirectory(at: asset.deletingLastPathComponent(), withIntermediateDirectories: true)
			try FileManager.default.copyItem(at: movie, to: asset)
			let state = try source.read()
			let input = try Transfer.Source.workspace(root: source.root, workspaceID: state.workspaceID, revision: state.revision, document: Fixture.motion().identity.documentID)
			try Fixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { destination in
				if existingEffect {
					let conflict = try Operation(documentID: UUID(), edit: .transfer(.init(source: .interchange(kind: .effect, data: wash.protobufProjection().protobuf), mode: .create, path: "studio push")))
					_ = try destination.apply(.init(operations: [conflict]))
				}
				let operation = Operation(documentID: UUID(), edit: .transfer(.init(source: input, mode: .create, path: "Default/Motion")))
				let batch = NativeEditBatch(operations: [operation], batchID: UUID())
				_ = try destination.apply(batch)
				let final = try destination.read()
				let presets = final.streams.filter { NativePreset(kind: $0.identity.kind) != nil }
				let push = try #require(presets.first { $0.identity.kind == "Transition" && $0.identity.corePath == "Studio Push" })
				#expect(try root(push)["name"] == .string("Studio Push"))
				let expected = existingEffect ? "Studio Push 2" : "Studio Push"
				let copied = try #require(presets.first { $0.identity.kind == "Effect" && $0.identity.corePath == expected })
				#expect(try root(copied)["name"] == .string(expected))
				let graph = try NativeWorkspaceReferences(snapshot: final)
				let links = graph.links.filter { $0.relation == "favorite_uuid" || $0.relation == "selected_effect_preset_uuid" }
				#expect(links.count == 5)
				#expect(links.allSatisfy { $0.resolution == .resolved })
				#expect(links.contains { $0.destinations.first?.stream == copied.identity.key })
				#expect(try Data(contentsOf: destination.root.appendingPathComponent(media)) == Data(contentsOf: movie))
				#expect(try source.read().revision == state.revision)
				#expect(try destination.apply(batch).allSatisfy(\.alreadyApplied))
			}
		}
	}
}

extension NativePresetEditingTests {
	@Test func registrationChecksPresetCatalogsIndependently() throws {
		let presets = try Array(Fixture.favorites().prefix(2))
		try Fixture.withStore(presets) { store in
			try store.execute("UPDATE workspace_streams SET last_shared_version_vector=version_vector,last_shared_version_vector_absence_reason=NULL")
			let saved = try store.read()
			let imprint = store.root.appendingPathComponent("imprint.cloud")
			func registration(_ entries: [NativeWorkspaceStream]) throws -> NativeCloudWorkspace {
				var documents = ["presentations": [:], "themes": [:], "effects": [:], "transitions": [:]] as [String: [String: [String: Any]]]
				for entry in entries {
					documents[entry.identity.kind.lowercased() + "s"]?[entry.identity.documentID.uuidString.lowercased()] = try ["uploaded": true, "path": #require(entry.identity.corePath)]
				}
				try JSONSerialization.data(withJSONObject: ["timestamp": 1, "documents": documents]).write(to: imprint)
				return try NativeCloudWorkspace(id: UUID(), imprint: imprint)
			}
			for stream in saved.streams {
				let uploaded = try registration(saved.streams)
				try uploaded.verify(stream)
				#expect(throws: NativeWriteError.unconfirmedCloudDocument(stream.identity.documentID)) { try uploaded.verifyNew(stream.identity) }
				let missing = try registration(saved.streams.filter { $0.identity.kind != stream.identity.kind })
				#expect(throws: NativeWriteError.invalidCloudImprint) { try missing.verify(stream) }
				try missing.verifyNew(stream.identity)
			}
		}
	}
}
