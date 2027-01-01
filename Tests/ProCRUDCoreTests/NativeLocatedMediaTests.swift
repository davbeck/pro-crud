import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native media locators and asset ownership")
struct NativeLocatedMediaTests {
	typealias Fixture = NativeEditingFixture
	typealias Op = NativePresentationOperation

	@Test func offlineFilesRemainEditableAndIdentifiableWithoutAdoptingThem() throws {
		let source = try Fixture.presentation("relay-saved")
		let batch = try Fixture.manifest("tour")
		try #require(batch.issues.isEmpty)
		try Fixture.withStore([source]) { store in
			let plan = try NativeBatchPreparation(batch: batch, snapshot: store.read(), collectIssues: true)
			try #require(plan.issues.isEmpty, "\(plan.issues)")
			#expect(plan.files.isEmpty)
			_ = try store.apply(batch)
			#expect(try store.apply(batch).allSatisfy(\.alreadyApplied))
			let edited = try store.read()
			let inventory = try NativeMediaInventory(snapshot: edited)
			let sources = inventory.occurrences
			let poster = try #require(sources.first { $0.reference.activeLocators.first?.external?.macOSVolumeName == "Studio Archive" })
			#expect(poster.reference.activeLocators.first?.external?.path == "Concert/Poster.png")
			#expect(poster.state == .unresolvedFiles)
			let track = try #require(sources.first { $0.reference.activeLocators.first?.external?.windowsVolumeName == "example.invalid" })
			let volume = try #require(track.reference.activeLocators.first?.external)
			#expect(volume.driveLetter == "S" && volume.networkShare == true)
			#expect(volume.path == "Tracks/Anthem.m4a")
			#expect(track.state == .unresolvedFiles)
			let web = try #require(sources.first { $0.reference.activeLocators.first?.external?.macOSVolumeName == "Studio Programs" })
			#expect(web.state == .webContent)
			let film = try #require(sources.first { $0.reference.activeLocators.first?.relative == "Media/Assets/Relay Station.mp4" })
			#expect(sources.filter { $0.reference.assetID?.lowercased() == film.reference.assetID?.lowercased() }.count == 3)
			let remote = try #require(sources.first { $0.reference.activeLocators.first?.absolute == "https://example.invalid/talk.mp4" })
			#expect(remote.state == .remoteSource)
			#expect(!FileManager.default.fileExists(atPath: store.root.appendingPathComponent("Media/Assets/Relay Station.mp4").path))
		}
	}

	@Test(arguments: [NativeLocatedMediaKind.web, .image])
	func platformAloneIsNotAnActiveLocator(_ kind: NativeLocatedMediaKind) throws {
		let source = try Fixture.presentation("master-continued")
		let id = source.identity.documentID
		guard case let .resource(.addMediaAction(path, action, _, _, _, _, _, _)) = try Fixture.manifest("media").operations.first?.edit else { throw NativeWriteError.invalidBatch }
		let asset = UUID()
		func insert(_ action: UUID, _ address: String) -> Op {
			let url = NativeEditValue.object(["absolute_string": .string(address)])
			return .init(documentID: id, edit: .resource(.addMediaAction(path: path, action: action, occurrence: UUID(), role: .media, name: "Shared", source: .locator(kind: kind, location: url), asset: asset, after: nil)))
		}
		var draft = NativeWorkspaceDraft(Fixture.snapshot([source]))
		let url = "https://example.invalid/relay"
		try draft.apply(insert(action, url))
		let suffix = kind == .web ? "web_content/url" : "image/source/SourceType/file/url"
		let location = path + "/@" + action.uuidString + "/ActionTypeData/media/element/TypeProperties/" + suffix
		// Reproduce the platform-only URL left by native template insertion.
		try draft.mutate(source.identity.key) { document in
			let node = try NativeDocumentTraversal.resolve(location, in: document, identity: source.identity)
			let field = try #require(node.field)
			try NativeFieldEditing.assign(NativeContentFactory.url(), field: field, slot: node.slot(in: document), path: location, schema: .nativeWorkspace())
		}
		let missing = try #require(try NativeMediaInventory(snapshot: draft.current).occurrences.first)
		#expect(missing.reference.activeLocators.isEmpty)
		#expect(!missing.diagnostics.isEmpty)
		try draft.apply(insert(UUID(), url))
		_ = try draft.validateResources()
		try draft.apply(insert(UUID(), url + "-other"))
		#expect(throws: NativeEditIssue.self) { try draft.validateResources() }
	}

	@Test func oneAssetCannotServeConflictingLocatorsOrChangeSourceInPlace() throws {
		let stream = try Fixture.presentation("master-continued")
		let id = stream.identity.documentID
		let setup = try Fixture.manifest("media")
		guard case let .resource(.addMediaAction(path, action, occurrence, _, _, _, _, _)) = setup.operations.first?.edit else { throw NativeWriteError.invalidBatch }
		let asset = UUID()
		let first = NativeMediaSource.hls("https://example.invalid/a.m3u8")
		let second = NativeMediaSource.hls("https://example.invalid/b.m3u8")
		let address = path + "/@" + action.uuidString + "/ActionTypeData/media/element"
		func insert(_ actionID: UUID, _ reference: UUID, _ source: NativeMediaSource) -> Op {
			.init(documentID: id, edit: .resource(.addMediaAction(path: path, action: actionID, occurrence: reference, role: .media, name: "Source", source: source, asset: asset, after: nil)))
		}
		let original = insert(action, occurrence, first)
		let duplicateSource = insert(UUID(), UUID(), first)
		let conflict = insert(UUID(), UUID(), second)
		let live = insert(UUID(), UUID(), .liveVideo(0))
		let replace = Op(documentID: id, edit: .resource(.setMedia(path: address, source: second, occurrence: nil, asset: asset, keepSettings: false)))
		try Fixture.withStore([stream]) { store in
			let before = try store.read()
			for invalid in [conflict, live, replace] {
				#expect(throws: NativeEditIssue.self) { try store.apply(.init(operations: [original, invalid])) }
				#expect(try store.read().revision == before.revision)
			}
			_ = try store.apply(.init(operations: [original, duplicateSource]))
			#expect(try NativeMediaInventory(snapshot: store.read()).occurrences.count == 2)
		}
	}

	@Test func relativeFilesFollowMovesAndCreditsDoNotRebindPlayback() throws {
		let stream = try Fixture.presentation("master-continued")
		let id = stream.identity.documentID
		let input = try NativeFileInput(url: Fixture.root.appendingPathComponent("Quiet Tone.m4a"))
		let credits = try NativeFileInput(url: Fixture.root.appendingPathComponent("Studio Feed.txt"))
		guard case let .resource(.addMediaAction(path, action, occurrence, _, _, _, _, _)) = try Fixture.manifest("media").operations.first?.edit else { throw NativeWriteError.invalidBatch }
		let asset = UUID()
		let audioPath = "Media/Assets/Local.m4a", creditsPath = "Media/Credits.txt"
		let source = NativeMediaSource.locator(kind: .audio, location: .object(["relative_path": .string(audioPath)]))
		let address = path + "/@" + action.uuidString + "/ActionTypeData/media/element/metadata/manufacture_url"
		func edit(_ edit: NativeResourceEdit) -> Op {
			.init(documentID: id, edit: .resource(edit))
		}
		let operations = [
			edit(.register(file: input, path: audioPath)),
			edit(.addMediaAction(path: path, action: action, occurrence: occurrence, role: .media, name: "Track", source: source, asset: asset, after: nil)),
			edit(.link(path: address, file: credits, destination: creditsPath)),
		]
		try Fixture.withStore([stream]) { store in
			_ = try store.apply(.init(operations: operations))
			#expect(throws: NativeEditIssue.self) { try store.apply(.init(operations: [edit(.remove(path: audioPath))])) }
			_ = try store.apply(.init(operations: [edit(.relocate(path: creditsPath, to: "Media/New Credits.txt", deduplicate: false))]))
			let reference = try #require(NativeMediaInventory(snapshot: store.read()).occurrences.first?.reference)
			#expect(reference.assetID?.uppercased() == asset.uuidString)
			#expect(reference.referenceID.uppercased() == occurrence.uuidString)
			let moved = "Media/Assets/Moved.m4a"
			_ = try store.apply(.init(operations: [edit(.relocate(path: audioPath, to: moved, deduplicate: false))]))
			let new = try #require(NativeMediaInventory(snapshot: store.read(), hashFiles: true).occurrences.first)
			#expect(new.reference.assetID != reference.assetID)
			#expect(new.reference.referenceID != reference.referenceID)
			#expect(new.reference.activeLocators.first?.relative == moved)
			#expect(new.files.first?.sha256 == input.sha256)
		}
	}
}
