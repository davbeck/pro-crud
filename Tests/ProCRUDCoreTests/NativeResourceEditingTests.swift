import Foundation
import Loro
import Testing
@testable import ProCRUDCore

@Suite("Native media and resource editing")
struct NativeResourceEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation
	let path = "Media/Assets/First-Light-Rectangle.png"
	let moved = "Media/Assets/Relocated.png"

	func batch() throws -> NativeEditBatch {
		try .init(data: Fixture.read("media.json"), relativeTo: Fixture.root)
	}

	func image() throws -> NativeFileInput {
		try .init(url: Fixture.repo.appendingPathComponent("Fixtures/ProPresenter22/Interchange/MediaIdentity/Media/Assets/SharedRectangle.png"))
	}

	@Test func mediaActionsAndFillsShareAnAssetAndKeepTheirSettingsAfterNativeSave() throws {
		let initial = try Fixture.presentation("master-continued"), batch = try batch()
		let reopened = try Fixture.presentation("media-continued")
		let expected = try NativeMediaInventory(snapshot: Fixture.snapshot([reopened]))
		#expect(expected.occurrences.count == 2)
		#expect(Set(expected.occurrences.compactMap(\.reference.assetID)).count == 1)
		#expect(Set(expected.occurrences.map(\.reference.referenceID)).count == 2)
		#expect(try reopened.protobufProjection().presentation().ccli.songTitle == "Shared media continued in 22.2")
		try Fixture.withStore([initial]) { store in
			let plan = try NativeBatchPreparation(batch: batch, snapshot: store.read(), collectIssues: true)
			#expect(plan.issues.isEmpty)
			#expect(plan.files.count == 1)
			#expect(plan.files.first?.change.disposition == .copy)
			#expect(plan.outcomes[1].reused.first == plan.outcomes[0].assigned["asset"])
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent(path).path))
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let created = try store.read()
			let media = try NativeMediaInventory(snapshot: created, hashFiles: true)
			#expect(media.occurrences.map(\.reference) == expected.occurrences.map(\.reference))
			let bothFilesAvailable = media.occurrences.allSatisfy(\.localFilesAvailable)
			#expect(bothFilesAvailable)
			let expectedHash = try image().sha256
			#expect(media.occurrences.flatMap(\.files).compactMap(\.sha256) == [expectedHash, expectedHash])
			let edit = try #require(batch.operations.last)
			guard case let .field(.set(selector, _)) = edit.edit else { Issue.record("Missing drawing edit"); return }
			let drawing = try NativeDocumentTraversal.resolve(selector, in: reopened.verifiedDocument(), identity: reopened.identity)
			#expect(drawing.value == .boolean(true))
			let id = initial.identity.documentID
			let blocked = NativeEditBatch(operations: [.init(documentID: id, edit: .resource(.remove(path: path)))])
			#expect(throws: NativeEditIssue.self) { try store.apply(blocked) }
			let relocate = NativeEditBatch(operations: [.init(documentID: id, edit: .resource(.relocate(path: path, to: moved, deduplicate: false)))], batchID: UUID())
			let preview = try NativeBatchPreparation(batch: relocate, snapshot: created, collectIssues: true)
			#expect(preview.issues.isEmpty)
			#expect(preview.outcomes.first?.remapped.count == 3)
			#expect(preview.files.map(\.change.disposition) == [.copy, .retire])
			let receipts = try store.apply(relocate)
			let result = try NativeMediaInventory(snapshot: store.read(), hashFiles: true)
			#expect(Set(result.occurrences.compactMap(\.reference.assetID)).count == 1)
			#expect(Set(result.occurrences.map(\.reference.referenceID)).isDisjoint(with: expected.occurrences.map(\.reference.referenceID)))
			#expect(result.occurrences.allSatisfy { $0.localFilesAvailable && $0.files.first?.path.hasSuffix(moved) == true })
			#expect(try store.apply(relocate).allSatisfy(\.alreadyApplied))
			#expect(throws: (any Error).self) { try store.apply(batch) }
			let receipt = try #require(receipts.first?.operationID)
			let restore = NativeEditBatch(operations: [.init(documentID: id, edit: .resource(.restore(path: path, receipt: receipt)))], batchID: UUID())
			let beforeRestore = try store.read()
			_ = try store.apply(restore)
			#expect(try NativeFileInput(url: store.root.appendingPathComponent(path)).sha256 == expectedHash)
			#expect(try store.read().revision == beforeRestore.revision)
			#expect(try store.apply(restore).allSatisfy(\.alreadyApplied))
			let duplicate = NativeEditBatch(operations: [.init(documentID: id, edit: .resource(.relocate(path: path, to: moved, deduplicate: true)))], batchID: UUID())
			_ = try store.apply(duplicate)
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent(path).path))
			#expect(try store.apply(duplicate).allSatisfy(\.alreadyApplied))
		}
	}

	@Test func adoptingAnExistingProviderAssetKeepsItsRecordWithoutTakingOwnership() throws {
		let initial = try Fixture.presentation("media-continued")
		let setup = try batch()
		guard case let .resource(.setMedia(fill, .reuse(source, path), _, _, _)) = setup.operations[1].edit else {
			Issue.record("Missing media selector")
			return
		}
		let document = try initial.verifiedDocument()
		let editor = NativeObjectEditor(document: document, identity: initial.identity)
		let sourceNode = try editor.resolve(path, as: "rv.data.Media")
		let provider: NativeWorkspaceValue = .map(["provider": .string("fixture"), "item_id": .string("owned-item"), "rendition_id": .string("rendition"), "content_version": .string("42"), "parent_id": .string("owner")])
		var media = try #require(sourceNode.value).object(at: path)
		media["provider"] = provider
		var future = media
		future["identity_schema_version"] = .string("future")
		#expect(throws: NativeSemanticError.self) { try NativeMediaAuthoring(media: .map(future)) }
		try editor.assign(.map(media), to: sourceNode)
		let seed = try Fixture.stream(document, kind: "Presentation", id: initial.identity.documentID, path: initial.identity.corePath)
		let occurrence = UUID()
		let reuse = NativeResourceEdit.setMedia(path: fill, source: .reuse(stream: source, path: path), occurrence: occurrence, asset: nil, keepSettings: true)
		let asset = try #require(media["asset_id"]).uuid(at: "asset")
		try Fixture.withStore([seed]) { store in
			let update = NativeEditBatch(operations: [.init(documentID: source.documentID, edit: .resource(reuse))], batchID: UUID())
			let plan = try NativeBatchPreparation(batch: update, snapshot: store.read(), collectIssues: true)
			#expect(plan.issues.isEmpty)
			#expect(plan.files.isEmpty)
			#expect(plan.outcomes.first?.reused == [asset])
			_ = try store.apply(update)
			let fresh = try store.read()
			let saved = try #require(fresh.streams.first)
			let newMedia = fill + "/FillType/media"
			for selector in [path, newMedia] {
				let link = try NativeDocumentTraversal.resolve(selector + "/provider", in: saved.verifiedDocument(), identity: saved.identity)
				#expect(link.value == provider)
				#expect(link.readOnly == NativeEditPolicy.provider)
				let edit = NativeFieldEdit.set(path: selector + "/provider/item_id", value: .string("override"))
				#expect(throws: (any Error).self) { try store.apply(.init(operations: [.init(documentID: source.documentID, edit: .field(edit))])) }
			}
			let occurrences = try NativeMediaInventory(snapshot: fresh).occurrences
			#expect(occurrences.count == 2)
			let linked = occurrences.allSatisfy(\.reference.hasProvider)
			#expect(linked)
			#expect(Set(occurrences.compactMap { $0.reference.assetID?.uppercased() }) == [asset.uuidString])
			#expect(occurrences.contains { $0.reference.referenceID.uppercased() == occurrence.uuidString })
			let target = try NativeDocumentTraversal.resolve(newMedia, in: saved.verifiedDocument(), identity: saved.identity)
			let copied = try #require(target.value)
			var copy = try NativeIdentityCopy(namespace: UUID())
			try copy.collect(copied, type: "rv.data.Media")
			let clone = try copy.remap(copied, type: "rv.data.Media").object(at: fill)
			#expect(clone["provider"] == provider)
			#expect(clone["asset_id"] == media["asset_id"])
			#expect(try #require(clone["uuid"]).uuid(at: fill) != occurrence)
			#expect(throws: NativeSemanticError.self) { try copy.collect(provider, type: "rv.data.ProviderInfo") }
			let replacement = try NativeMediaAuthoring(source: .file(image()), url: NativeContentFactory.url("Media/Assets/new.png"), asset: UUID()).value(occurrence: UUID(), keeping: copied)
			#expect(try replacement.object(at: fill).optional("provider") == nil)
		}
	}

	@Test func sameAssetAndOccurrenceCannotBeReassignedToAnotherFileByAccident() throws {
		let original = try Fixture.presentation("media-continued")
		let input = try image()
		let fixture = try batch()
		guard case let .resource(.setMedia(path, _, id, _, _)) = fixture.operations[1].edit else { Issue.record("Missing fill edit"); return }
		func edit(_ occurrence: UUID?, asset: UUID?) -> NativeEditBatch {
			.init(operations: [.init(documentID: original.identity.documentID, edit: .resource(.setMedia(path: path, source: .file(input, destination: moved), occurrence: occurrence, asset: asset, keepSettings: true)))])
		}
		try Fixture.withStore([original]) { store in
			let snapshot = try store.read()
			let originalAsset = try #require(UUID(uuidString: "ED60965B-F5BC-5AF3-A59C-BC82A38C3808"))
			#expect(throws: NativeEditIssue.self) { try store.apply(edit(id, asset: UUID())) }
			#expect(throws: NativeEditIssue.self) { try store.apply(edit(nil, asset: originalAsset)) }
			let prepared = try NativeBatchPreparation(batch: edit(nil, asset: nil), snapshot: snapshot, collectIssues: true)
			#expect(prepared.issues.isEmpty)
			#expect(prepared.outcomes.first?.assigned["occurrence"] != id)
			#expect(prepared.outcomes.first?.assigned["asset"] != originalAsset)
			let edited = try #require(prepared.patches.first?.stream(replacing: original))
			let selector = path + "/FillType/media/TypeProperties/image/drawing/flipped_horizontally"
			#expect(try NativeDocumentTraversal.resolve(selector, in: edited.verifiedDocument(), identity: edited.identity).value == .boolean(true))
		}
	}

	@Test func fileVideoMatchesNativeSaveAndRemoteAndLiveSourcesNeedNoDownload() throws {
		let original = try Fixture.presentation("video-continued")
		let action = try #require(original.protobufProjection().presentation().cues.first?.actions.last)
		#expect(action.media.element.video.transport.inPoint == 1.5)
		#expect(action.media.element.video.transport.endPoint == 60)
		#expect(action.media.element.video.drawing.naturalSize.width == 854)
		let file = try NativeFileInput(url: Fixture.repo.appendingPathComponent("Fixtures/ProPresenter/Media/frame-test-30fps-480p.mp4"))
		let info = try NativeMediaAuthoring(source: .file(file), url: NativeContentFactory.url("Media/Assets/frame.mp4"), asset: UUID())
		#expect(info.kind == "video")
		let props = try #require(info.properties["transport"]).object(at: "transport")
		#expect(props["end_point"] == .number(60))
		let cue = try #require(original.presentationLayout().orderedCueIDs().first)
		let path = "/root/cues/@\(cue)/actions"
		let sources: [NativeMediaSource] = [.hls("https://example.invalid/test.m3u8"), .liveVideo(2), .web("https://example.invalid/page"), .hlsStream("https://example.invalid/live.m3u8")]
		var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
		for source in sources {
			let edit = NativeResourceEdit.addMediaAction(path: path, action: UUID(), occurrence: UUID(), role: .media, name: "Source", source: source, asset: nil, after: nil)
			try draft.apply(.init(documentID: original.identity.documentID, edit: .resource(edit)))
		}
		#expect(draft.files.isEmpty)
		let inventory = try NativeMediaInventory(snapshot: draft.current)
		#expect(inventory.occurrences.map(\.state).suffix(4) == [.remoteSource, .liveDevice, .webContent, .remoteSource])
		#expect(throws: NativeEditIssue.self) { try NativeMediaAuthoring(source: .hls("file:/not-a-stream"), url: nil, asset: UUID()) }
	}

	@Test func transferredAndReplacedPresentationsRetainHistoryAcrossNativeEdits() throws {
		let merged = try Fixture.presentation("merged-continued"), replaced = try Fixture.presentation("replaced-continued")
		#expect(merged.identity.documentID == replaced.identity.documentID)
		#expect(try merged.presentationLayout().orderedCueIDs().count == 12)
		#expect(try merged.presentationLayout().arrangements.map(\.name) == ["Double", "Double"])
		#expect(try merged.presentationLayout().selectedArrangementID == nil)
		#expect(try replaced.presentationLayout().orderedCueIDs().count == 6)
		#expect(try replaced.verifiedDocument().oplogVv().includesVv(other: merged.verifiedDocument().oplogVv()))
		#expect(try replaced.protobufProjection().presentation().ccli.songTitle == "Native edit after replacement")
	}
}

extension NativeResourceEditingTests {
	@Test func remoteAndDisconnectedFileReferencesRoundTripWithoutFileAccess() throws {
		let original = try Fixture.presentation()
		let path = "/root/chord_chart"
		var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
		func set(_ input: NativeEditValue) throws -> NativeWorkspaceValue? {
			try draft.apply(.init(documentID: original.identity.documentID, edit: .resource(.url(path: path, location: input))))
			let stream = draft.current.streams[0]
			_ = try stream.protobufProjection().presentation()
			return try NativeDocumentTraversal.resolve(path, in: stream.verifiedDocument(), identity: stream.identity).value
		}
		let url = "https://example.invalid/chart.pdf"
		#expect(try set(.object(["absolute_string": .string(url)])) == NativeMediaAuthoring.absolute(url))
		let archive = "Charts/Opening.pdf"
		#expect(try set(.object(["local": .object(["root": .string("ROOT_USER_DOCUMENTS"), "path": .string(archive)])])) == NativeContentFactory.url(archive, root: 3))
		let mac = try set(.object(["external": .object(["path": .string(archive), "macos": .object(["volume_name": .string("Music")])])]))
		#expect(try mac?.object(at: path)["platform"] == .integer(1))
		let win = try set(.object(["external": .object(["path": .string(archive), "win32": .object(["drive_letter": .string("H"), "network_share": .boolean(true)])])]))
		#expect(try win?.object(at: path)["platform"] == .integer(2))
		let index = try NativeWorkspaceReferences(snapshot: draft.current)
		#expect(index.links.contains { $0.relation == "external" && $0.targetPath == archive })
		let relative = try set(.object(["relative_path": .string(archive)]))
		#expect(try relative?.object(at: path)["platform"] == .integer(1))
		#expect(try set(.null) == .null)
		#expect(draft.files.isEmpty)
		let errors: [NativeEditValue] = [
			.object(["absolute_string": .string("Invalid location")]), .object(["relative_path": .string("../escape.pdf")]),
			.object(["local": .object(["path": .string("x")])]), .object(["external": .object(["path": .string("x")])]),
			.object(["absolute_string": .string(url), "relative_path": .string(archive)]),
			.object(["local": .object(["root": .integer(10), "path": .string("Libraries/My/Other.pro")])]),
		]
		for input in errors {
			#expect(throws: (any Error).self) { try set(input) }
		}
	}
}

extension NativeResourceEditingTests {
	@Test func absoluteLocatorProtectsAFileAcrossWorkspacePathCasing() throws {
		let stream = try Fixture.presentation("master-continued")
		guard case let .resource(.addMediaAction(actions, action, occurrence, role, name, _, _, _)) = try batch().operations.first?.edit else {
			throw NativeWriteError.invalidBatch
		}
		try Fixture.withStore([stream]) { store in
			let root = store.root
			let sensitive = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == true
			let alternate = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent.lowercased())
			let file = (sensitive ? root : alternate).appendingPathComponent(path)
			let locator = NativeMediaSource.locator(kind: .image, location: .object(["absolute_string": .string(file.absoluteString)]))
			let add = NativeResourceEdit.addMediaAction(path: actions, action: action, occurrence: occurrence, role: role, name: name, source: locator, asset: nil, after: nil)
			let id = stream.identity.documentID
			_ = try store.apply(.init(operations: [
				.init(documentID: id, edit: .resource(.register(file: image(), path: path))),
				.init(documentID: id, edit: .resource(add)),
			]))
			let before = try store.read()
			#expect(try NativeMediaInventory(snapshot: before).occurrences.first?.localFilesAvailable == true)
			let remove = NativeEditBatch(operations: [.init(documentID: id, edit: .resource(.remove(path: path)))])
			let preview = try NativeBatchPreparation(batch: remove, snapshot: before, collectIssues: true)
			#expect(preview.issues.first?.code == .invalidReference)
			#expect(throws: NativeEditIssue.self) { try store.apply(remove) }
			#expect(try store.read().revision == before.revision)
			#expect(try NativeFileInput(url: file).sha256 == image().sha256)
			_ = try store.apply(.init(operations: [.init(documentID: id, edit: .resource(.relocate(path: path, to: moved, deduplicate: false)))]))
			let result = try NativeMediaInventory(snapshot: store.read())
			#expect(result.occurrences.first?.files.first?.path.hasSuffix(moved) == true)
		}
	}

	@Test(arguments: ["Media/./Photo.png", "Media//Photo.png"])
	func existingLocatorAliasesAreRecognizedAndNewOnesRejected(_ alias: String) throws {
		let original = try Fixture.presentation("media-continued")
		var draft = NativeWorkspaceDraft(Fixture.snapshot([original]))
		let consumers = try NativeResourceConsumers(draft.current).consumers(of: path)
		try #require(!consumers.isEmpty)
		try draft.mutate(original.identity.key) { document in
			for consumer in consumers {
				let node = consumer.node
				let field = try #require(node.field)
				try NativeFieldEditing.assign(NativeContentFactory.url(alias), field: field, slot: node.slot(in: document), path: node.path, schema: .nativeWorkspace())
			}
		}
		let index = try NativeResourceConsumers(draft.current)
		#expect(index.consumers(of: "Media/Photo.png").count == consumers.count)
		let relative = NativeEditValue.object(["relative_path": .string(alias)])
		let local = NativeEditValue.object(["local": .object(["root": .integer(10), "path": .string(alias)])])
		for input in [relative, local] {
			#expect(throws: NativeSemanticError.self) { try NativeResourceLocation.parse(input, path: "/url") }
		}
	}
}
