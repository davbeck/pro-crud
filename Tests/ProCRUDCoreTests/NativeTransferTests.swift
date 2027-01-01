import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

@Suite("Native document transfer")
struct NativeTransferTests {
	typealias Fixture = NativeEditingFixture
	typealias Transfer = NativeDocumentTransfer
	typealias Operation = NativePresentationOperation

	@Test func importsNativeExportsWithFreshIdentitiesAndAppendsInMasterOrder() throws {
		let source = try Fixture.presentation("master-continued")
		let original = try source.presentationLayout()
		let presentation = try Transfer.Source.interchange(kind: .presentation, data: Fixture.read("First Light.pro"))
		let theme = try Transfer.Source.interchange(kind: .theme, data: Fixture.read("reexported-Theme"))
		let id = UUID(), themeID = UUID()
		let batch = NativeEditBatch(operations: [
			.init(documentID: id, edit: .transfer(.init(source: presentation, mode: .create, path: "Default/Imported"))),
			.init(documentID: themeID, edit: .transfer(.init(source: theme, mode: .create, path: "Imported/Theme"))),
			.init(documentID: id, edit: .transfer(.init(source: presentation, mode: .merge, namespace: UUID()))),
			.init(documentID: themeID, edit: .transfer(.init(source: theme, mode: .merge, namespace: UUID()))),
		], batchID: UUID())
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { store in
			let preparation = try NativeBatchPreparation(batch: batch, snapshot: store.read(), collectIssues: true)
			#expect(preparation.issues.isEmpty)
			#expect(preparation.outcomes.first?.remapped[source.identity.documentID.uuidString] == id)
			let mapping = preparation.outcomes.map(\.remapped)
			let expected = try [0, 2].flatMap { index in try original.orderedCueIDs().compactMap { mapping[index][$0.uuidString] } }
			#expect(try store.apply(batch).count == 3)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let copy = try #require(store.read().streams.first { $0.identity.documentID == id })
			let layout = try copy.presentationLayout()
			#expect(try layout.orderedCueIDs() == expected)
			#expect(try layout.orderedCueIDs().count == 12)
			#expect(try Set(layout.orderedCueIDs()).isDisjoint(with: original.orderedCueIDs()))
			#expect(layout.arrangements.count == 2)
			for arrangement in layout.arrangements {
				#expect(try layout.orderedCueIDs(arrangement: arrangement.id).count == 8)
			}
			let templates = try #require(store.read().streams.first { $0.identity.documentID == themeID })
			guard case let .theme(document) = try templates.protobufProjection().payload() else { Issue.record("Missing imported Theme"); return }
			#expect(document.slides.map(\.name) == ["Headline", "Headline"])
			#expect(document.slides.first != document.slides.last)
			#expect(try NativeWorkspaceReferences(snapshot: store.read()).uninspected.isEmpty)

			let replacement = NativeEditBatch(operations: [
				.init(documentID: id, edit: .transfer(.init(source: presentation, mode: .replace))),
				.init(documentID: id, edit: .copyrightTitle("Replaced in place")),
			], batchID: UUID())
			_ = try store.apply(replacement)
			let after = try #require(store.read().streams.first { $0.identity.documentID == id })
			#expect(try after.verifiedDocument().oplogVv().includesVv(other: copy.verifiedDocument().oplogVv()))
			#expect(after.identity.corePath == copy.identity.corePath)
			#expect(try after.presentationLayout().orderedCueIDs() == Array(expected.prefix(6)))
			#expect(try after.protobufProjection().presentation().ccli.songTitle == "Replaced in place")
		}
	}

	@Test func crossWorkspaceCopyPinsSourceAndRejectsIDAndNameCollisions() throws {
		let library = try NativeWorkspaceSeed.initialLibrary()
		try Fixture.withStore([library]) { source in
			let id = UUID(), copy = UUID()
			_ = try source.apply(.init(operations: [
				.init(documentID: id, edit: .catalog(.createPresentation(path: "Default/Original", width: 1200, height: 800, text: "Original", ids: .init(namespace: id), after: nil))),
			]))
			let original = try source.read()
			let input = try Transfer.Source.workspace(root: source.root, workspaceID: original.workspaceID, revision: original.revision, document: id)
			let create = Operation(documentID: copy, edit: .transfer(.init(source: input, mode: .create, path: "Default/Copy")))
			try Fixture.withStore([library]) { destination in
				let batch = NativeEditBatch(operations: [create], batchID: UUID())
				_ = try destination.apply(batch)
				#expect(try destination.apply(batch).allSatisfy(\.alreadyApplied))
				let other = Operation(documentID: UUID(), edit: .transfer(.init(source: input, mode: .create, path: "Default/COPY")))
				let duplicate = try NativeBatchPreparation(batch: .init(operations: [create, other]), snapshot: destination.read(), collectIssues: true)
				#expect(duplicate.issues.count == 2)
				#expect(try source.read().revision == original.revision)
				let before = try destination.read()
				_ = try source.apply(.init(operations: [.init(documentID: id, edit: .notes("Changed after preparation"))]))
				#expect(throws: NativeWriteError.self) { try batch.recheckInputs() }
				#expect(throws: NativeWriteError.self) { try destination.apply(.init(operations: [other])) }
				#expect(try destination.read().revision == before.revision)
			}
		}
	}

	@Test func neitherUnknownWireFieldsNorUnclassifiedNativeDataCanBeLost() throws {
		let data = try Fixture.read("First Light.pro")
		let decoder = try NativeWireDecoder()
		#expect(throws: NativeSemanticError.self) { try decoder.decode(data + Data([0xF8, 0xFF, 0x7F, 1]), message: "rv.data.Presentation") }
		#expect(throws: (any Error).self) { try decoder.decode(data.dropLast(), message: "rv.data.Presentation") }
		let presentation = try Fixture.presentation("master-continued")
		let document = try presentation.verifiedDocument()
		try document.getMap(id: "root").insert(key: "future_field", v: "opaque")
		let stream = try Fixture.stream(document, kind: "Presentation", id: presentation.identity.documentID, path: "Default/Original")
		var draft = try NativeWorkspaceDraft(Fixture.snapshot([NativeWorkspaceSeed.initialLibrary(), stream]))
		let replace = Transfer(source: .interchange(kind: .presentation, data: data), mode: .replace)
		#expect(throws: NativeProjectionError.self) { try draft.apply(.init(documentID: stream.identity.documentID, edit: .transfer(replace))) }
		#expect(draft.touched.isEmpty)
	}
}

extension NativeTransferTests {
	@Test func importsZippedMediaOnceAndDisambiguatesThemeCollections() throws {
		let examples = Fixture.repo.appendingPathComponent("Fixtures/ProPresenter22/Interchange/MediaIdentity")
		let media = "Media/Assets/SharedRectangle.png"
		let original = try NativeFileInput(url: examples.appendingPathComponent(media))
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { store in
			let directory = store.root.deletingLastPathComponent()
			let archive = directory.appendingPathComponent("Slides.probundle")
			try ZIPArchive.create(from: examples, entries: ["NativeBundle.pro", media], to: archive)
			let old = store.root.appendingPathComponent(media)
			try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
			try Data("prior file".utf8).write(to: old)
			let payload = """
			{"version":1,"batchID":"\(UUID())","operations":[
			  {"op":"import-document","kind":"Presentation","mode":"create","stream":"\(UUID())","path":"Default/Imported","file":"Slides.probundle"}
			]}
			"""
			let batch = try NativeEditBatch(data: Data(payload.utf8), relativeTo: directory)
			_ = try batch.validated()
			let plan = try NativeBatchPreparation(batch: batch, snapshot: store.read(), collectIssues: true)
			#expect(plan.issues.isEmpty)
			#expect(plan.files.count == 1)
			let resource = try #require(plan.files.first?.change)
			#expect(resource.path != media)
			#expect(resource.sha256 == original.sha256)
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent(resource.path).path))
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			#expect(try Data(contentsOf: old) == Data("prior file".utf8))
			let inventory = try NativeMediaInventory(snapshot: store.read(), hashFiles: true)
			#expect(inventory.occurrences.count == 2)
			#expect(Set(inventory.occurrences.compactMap(\.reference.assetID)).count == 1)
			#expect(Set(inventory.occurrences.map(\.reference.referenceID)).count == 2)
			#expect(inventory.occurrences.allSatisfy { $0.localFilesAvailable && $0.files.first?.sha256 == original.sha256 })

			let themes = directory.appendingPathComponent("Examples.proTheme")
			let entries = ["One/Theme", "Two/Theme"]
			for entry in entries {
				let target = directory.appendingPathComponent(entry)
				try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
				try Fixture.read("reexported-Theme").write(to: target)
			}
			try ZIPArchive.create(from: directory, entries: entries, to: themes)
			let collection = try NativeFileInput(url: themes)
			func load(entry: String?) -> NativeEditBatch {
				let edit = Transfer(source: .file(kind: .theme, input: collection, entry: entry), mode: .create, path: "From archive/Theme")
				return .init(operations: [.init(documentID: UUID(), edit: .transfer(edit))])
			}
			#expect(throws: NativeEditIssue.self) { try store.apply(load(entry: nil)) }
			#expect(throws: NativeEditIssue.self) { try store.apply(load(entry: "../One/Theme")) }
			#expect(try store.apply(load(entry: "Two/Theme")).count == 1)
		}
	}
}

extension NativeTransferTests {
	@Test(arguments: [true, false])
	func copyResolvesInputPositionsByIdentityAcrossWorkspaces(explicit: Bool) throws {
		let video = UUID(), audio = UUID(), destinationVideo = explicit ? UUID() : video
		func workspace(videoIDs: [UUID], audioIDs: [UUID]) throws -> NativeWorkspaceStream {
			func rows(_ ids: [UUID]) -> NativeWorkspaceValue {
				.list(ids.map { .map(["uuid": NativeContentFactory.id($0), "user_description": .string("Input")]) })
			}
			return try Fixture.intrinsic("Workspace", ["cloud_video_inputs": rows(videoIDs), "cloud_audio_inputs": rows(audioIDs)])
		}
		let library = try NativeWorkspaceSeed.initialLibrary()
		let id = UUID(), copy = UUID(), ids = NativeSlideIdentities(namespace: id)
		let actions = "/root/cues/@\(ids.cue)/actions"
		let slide = NativeTextSlot(cue: ids.cue, action: ids.action, element: ids.element).slide
		let visibility: NativeEditValue = .object(["conditions": .array([.object(["video_input_visibility": .object(["video_input_index": .integer(0)])])])])
		let mode: NativeEditValue = .object(["behavior_mode": .object(["auto_on": .object(["linked_video_inputs": .array([.integer(0)])])])])
		let spec = NativeActionSpec(kind: .audioInput, target: audio, payload: mode)
		try Fixture.withStore([library, workspace(videoIDs: [video], audioIDs: [audio])]) { source in
			_ = try source.apply(.init(operations: [
				.init(documentID: id, edit: .catalog(.createPresentation(path: "Default/Camera", width: 1920, height: 1080, text: "Live", ids: ids, after: nil))),
				.init(documentID: id, edit: .resource(.addMediaAction(path: actions, action: UUID(), occurrence: UUID(), role: .media, name: "Camera", source: .liveVideo(0), asset: nil, after: nil))),
				.init(documentID: id, edit: .action(.add(path: actions, action: UUID(), spec: spec, after: nil))),
				.init(documentID: id, edit: .slide(.init(slide, .setDataLink(element: ids.element, kind: .visibilityLink, payload: visibility)))),
			]))
			let before = try source.read()
			let input = try Transfer.Source.workspace(root: source.root, workspaceID: before.workspaceID, revision: before.revision, document: id)
			let bindings = explicit ? [video.uuidString.lowercased(): destinationVideo] : [:]
			let operation = Operation(documentID: copy, edit: .transfer(.init(source: input, mode: .create, path: "Default/Copy", bindings: bindings)))
			try Fixture.withStore([library, workspace(videoIDs: [UUID(), destinationVideo], audioIDs: [UUID(), UUID(), audio])]) { destination in
				let batch = NativeEditBatch(operations: [operation], batchID: UUID())
				_ = try destination.apply(batch)
				let links = try NativeWorkspaceReferences(snapshot: destination.read()).links.filter { $0.source.stream.documentID == copy && $0.targetIndex != nil }
				#expect(Set(links.map(\.relation)) == ["live_video_index", "video_input_index", "linked_video_inputs", "index"])
				for link in links {
					let isAudio = link.relation == "index"
					#expect(link.targetID == (isAudio ? audio : destinationVideo))
					#expect(link.targetIndex == (isAudio ? 2 : 1))
				}
				#expect(try destination.apply(batch).allSatisfy(\.alreadyApplied))
				#expect(try source.read().revision == before.revision)
			}
		}
	}
}
