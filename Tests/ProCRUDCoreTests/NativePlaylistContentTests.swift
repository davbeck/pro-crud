import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

extension NativeEditingFixture {
	static func history(_ name: String, kind: String, id: UUID, scope: NativeWorkspaceStream.Scope = .shared, path: String? = nil) throws -> NativeWorkspaceStream {
		let document = LoroDoc()
		_ = try document.import(bytes: read(name + ".loro"))
		return try stream(document, kind: kind, id: id, scope: scope, path: path)
	}

	static func manifest(_ name: String) throws -> NativeEditBatch {
		try .init(data: read(name + ".json"), relativeTo: root)
	}
}

@Suite("Native playlist trees, templates and local links")
struct NativePlaylistContentTests {
	typealias Fixture = NativeEditingFixture
	typealias Value = NativeWorkspaceValue
	typealias Op = NativePresentationOperation

	func sample(_ name: String, _ kind: String, _ scope: NativeWorkspaceStream.Scope = .shared) throws -> NativeWorkspaceStream {
		let ids = [
			"Library": "F1D34FE9-54BC-5CCE-AA9B-975968DEAEAE",
			"Media": "7AB0161C-0FA5-51EE-AA34-23FE0B2C3AAF",
			"Audio": "BD42ED50-41B7-5028-8922-2BD782F79BCE",
			"Templates": "33F263CE-95E2-51E9-9115-C5C2DD77EC92",
		]
		let text = try #require(ids[kind])
		let id = try #require(UUID(uuidString: text))
		return try Fixture.history(name + "-Playlist" + kind + (scope == .client ? "-client" : ""), kind: "Playlist" + kind, id: id, scope: scope)
	}

	func presentation() throws -> NativeWorkspaceStream {
		let verse = try Fixture.presentation("verse-joined")
		return try Fixture.stream(verse.verifiedDocument(), kind: "Presentation", id: verse.identity.documentID, path: "Default/Studio Verse")
	}

	@Test func nativeCueRenameChangesOnlyTheFirstOrdinaryMediaNameUnlessItIsLive() throws {
		let list = try sample("before-plays", "Library")
		var draft = try NativeWorkspaceDraft(Fixture.snapshot([list, Fixture.presentation("booth-relay")]))
		let initial = try Fixture.manifest("booth-lists").operations.prefix(3)
		let program = try Fixture.manifest("booth-programs").operations.prefix(1)
		let changes = try Fixture.manifest("booth-labels").operations.dropFirst(2)
		for operation in initial + program + changes {
			try draft.apply(operation)
		}
		// The names are from four independent native Rename operations.
		let expected = [
			"House Blank": [],
			"House Layers": ["Relay Station", "Relay Website", "Relay HLS"],
			"House Camera": ["Relay Camera", "Relay Recording"],
			"House Source": ["House Source", "Relay Camera", "Relay Recording"],
		]
		var checked = Set<String>()
		for item in changes {
			guard case let .playlist(.create(node, _, title, _, _)) = item.edit else { continue }
			let name = title.replacingOccurrences(of: "Check ", with: "House ")
			let rename = Op(documentID: list.identity.documentID, edit: .playlist(.rename(node, name)))
			try draft.apply(rename)
			let saved = try draft.stream(list.identity.key)
			let tree = try NativePlaylistTree(saved.verifiedDocument(), identity: list.identity, selecting: node)
			let row = try tree.node(node)
			let cue = try row.attributes.object(at: "/").required("ItemType", at: "/").tagged(at: "/").value.object(at: "/")
			#expect(row.name == name)
			#expect(cue["name"] == .string(name))
			let names = try cue.required("actions", at: "/").array(at: "/").map { try $0.object(at: "/").required("name", at: "/").text(at: "/") }
			#expect(names == expected[name])
			checked.insert(name)
			try draft.apply(rename)
			#expect(try draft.stream(list.identity.key).versionVector == saved.versionVector)
		}
		#expect(checked == Set(expected.keys))
	}

	@Test func templateActionTargetsStayOnThePlaylistButADuplicatedTreeTargetsItsOwnRows() throws {
		let list = try sample("before-plays", "Library")
		let templates = try sample("before-plays", "Templates")
		let intro = try Fixture.manifest("booth-lists")
		let initial = Fixture.snapshot([list, templates])
		let first = Array(intro.operations.prefix(3))
		let parent = try #require(UUID(uuidString: "93DB59CF-FECE-5A79-A81C-1E408059AC7A"))
		let playlist = try #require(UUID(uuidString: "F58C3A0F-2679-5ED7-9D5E-8E5CEE198657"))
		let header = try #require(UUID(uuidString: "1601A9AD-528C-575C-8599-7663E79368CB"))
		let row = try #require(UUID(uuidString: "0DA9D7C7-C86B-54F5-AD8F-2EDE20DDD8B4"))
		let duplicate = UUID()
		let listID = list.identity.documentID
		let path = "/root/playlists/@\(header.uuidString)/Kind/item/ItemType/header/actions"
		let colorPath = String(path.dropLast("/actions".count)) + "/color"
		let replaceColor = Op(documentID: listID, edit: .field(.set(path: colorPath, value: .object(["red": .number(0.5)]))))
		let invalid = try NativeBatchPreparation(batch: .init(operations: first + [replaceColor]), snapshot: initial, collectIssues: true)
		#expect(invalid.issues.map(\.code) == [.invalidTarget])
		#expect(invalid.issues.first?.path == colorPath)
		let action = Op(documentID: listID, edit: .action(.add(path: path, action: UUID(), spec: .init(kind: .libraryPlaylist, target: playlist, item: row, enabled: false), after: nil)))
		let capture = Op(documentID: templates.identity.documentID, edit: .playlistContent(.capture(source: listID, playlist: playlist, name: "Linked", namespace: UUID(), path: nil)))
		let copy = Op(documentID: listID, edit: .playlistContent(.duplicate(source: playlist, id: duplicate, parent: parent, name: "Other", after: nil, copyExpansion: false)))
		let insert = Op(documentID: listID, edit: .playlistContent(.apply(source: templates.identity.documentID, template: .name("Linked"), playlist: duplicate, namespace: UUID(), after: nil, replace: false)))
		let plan = try NativeBatchPreparation(batch: .init(operations: first + [action, capture, copy, insert]), snapshot: initial, collectIssues: true)
		try #require(plan.issues.isEmpty, "\(plan.issues)")
		let snapshot = plan.patches.reduce(initial) { $0.replacing($1) }
		#expect(plan.outcomes[4].warnings.map(\.code) == [.playlistTemplateActions])
		let captured = try #require(plan.outcomes[4].remapped[row.uuidString])
		let copied = try #require(plan.outcomes[5].remapped[row.uuidString])
		#expect(captured != row && copied != row && captured != copied)
		let graph = try NativeWorkspaceReferences(snapshot: snapshot)
		let links = graph.links.filter { $0.relation == "item_uuid" }
		let shared = try #require(snapshot.streams.first { $0.identity.key == list.identity.key })
		let projection = try NativePlaylistProjection(shared: shared)
		let other = try #require(projection.document.rootNode.playlists.playlists.first { $0.uuid.string == duplicate.uuidString })
		let actions = other.items.items.flatMap(\.header.actions)
		#expect(actions.count == 2)
		#expect(actions.allSatisfy { !$0.isEnabled })
		#expect(links.count == 4)
		#expect(links.filter { $0.source.stream == list.identity.key && $0.targetID == row && $0.parentID == playlist }.count == 2)
		#expect(links.allSatisfy { $0.resolution == .resolved })
		#expect(links.contains { $0.source.stream == templates.identity.key && $0.targetID == row && $0.parentID == playlist })
		#expect(links.contains { $0.source.stream == list.identity.key && $0.targetID == copied && $0.parentID == duplicate })
	}

	@Test func hierarchyCopyRemapsEveryItemAndKeepsSharedContentAndLocalExpansion() throws {
		let batch = try Fixture.manifest("tree")
		try #require(batch.issues.isEmpty)
		let initial = try Fixture.snapshot([sample("before-plays", "Library"), sample("before-plays", "Library", .client), sample("before-plays", "Templates"), presentation()])
		let result = try NativeBatchPreparation(batch: batch, snapshot: initial, collectIssues: true)
		#expect(result.issues.isEmpty)
		try #require(result.outcomes.count == 14)
		#expect(result.patches.count == 3)
		let mapping = result.outcomes[10].remapped
		#expect(mapping.count == 7)
		#expect(Set(mapping.keys).isDisjoint(with: mapping.values.map(\.uuidString)))
		#expect(result.outcomes[11].remapped.count == 5)
		#expect(result.outcomes[13].remapped.count == 4)
		let current = result.patches.reduce(initial) { $0.replacing($1) }
		for reference in try [sample("plays", "Library", .client)] {
			let edited = try #require(current.streams.first { $0.identity.key == reference.identity.key })
			#expect(try edited.protobufProjection().protobuf == reference.protobufProjection().protobuf)
		}
		let shared = try #require(current.streams.first { $0.identity.kind == "PlaylistLibrary" && $0.identity.scope == .shared })
		let projection = try NativePlaylistProjection(shared: shared, client: sample("plays", "Library", .client))
		let branches = projection.document.rootNode.playlists.playlists
		#expect(branches.map(\.name) == ["Studio Run", "Night Run", "Playlist"])
		let expanded = branches.map(\.expanded)
		#expect(expanded == [true, true, false])
		let lists = branches[0].playlists.playlists + branches[1].playlists.playlists
		#expect(lists.map(\.name) == ["Matinee", "Encore", "Matinee"])
		let native = try NativePlaylistProjection(shared: sample("natives", "Library")).document.rootNode.playlists.playlists
		let applied = try #require(native.first?.playlists.playlists.first { $0.name == "Studio Running Order" })
		let saved = try NativeObjectEditor(document: sample("natives", "Templates").verifiedDocument(), identity: sample("natives", "Templates").identity).playlistTemplate(.name("Studio Native Order"))
		let editedTemplates = try #require(current.streams.first { $0.identity.kind == "PlaylistTemplates" })
		let captured = try NativeObjectEditor(document: editedTemplates.verifiedDocument(), identity: editedTemplates.identity).playlistTemplate(.name("Studio Running Order"))
		#expect(try saved.map(withoutIdentity) == captured.map(withoutIdentity))
		#expect(lists[1].items.items.map(withoutRowID) == applied.items.items.map(withoutRowID))
		for playlist in [lists[0], lists[2]] {
			let rows = playlist.items.items
			#expect(rows.map(\.name) == ["Session", "Morning", "Interlude", "Evening"])
			#expect(rows.map(\.isHidden) == [false, false, false, true])
			#expect(rows[1].presentation == rows[2].placeholder.linkedData.presentation)
			#expect(rows[1].presentation == rows[3].presentation)
		}
		let refs = try NativeWorkspaceReferences(snapshot: current)
		let links = refs.links.filter { $0.relation == "document_path" }
		#expect(links.count == 11)
		#expect(links.allSatisfy { $0.resolution == .resolved })
		let duplicate = try #require(UUID(uuidString: branches[1].uuid.string))
		let remove = Op(documentID: shared.identity.documentID, edit: .playlistContent(.remove(duplicate, removeExpansion: true)))
		let patches = try NativeLocalWorkspaceWriter.prepare([remove], in: current)
		#expect(patches.count == 2)
		let final = patches.reduce(current) { $0.replacing($1) }
		let remaining = try NativeWorkspaceReferences(snapshot: final)
		#expect(!remaining.definitions.contains { $0.id == duplicate })
		#expect(!remaining.links.contains { $0.targetID == duplicate })
		#expect(remaining.links.filter { $0.relation == "document_path" }.count == 8)
	}

	private func withoutIdentity(_ value: Value) throws -> Value {
		switch value {
		case var .map(fields):
			fields.removeValue(forKey: "uuid")
			return try .map(fields.mapValues(withoutIdentity))
		case let .list(list): return try .list(list.map(withoutIdentity))
		default: return value
		}
	}

	private func withoutRowID(_ row: Rv_Data_PlaylistItem) -> Rv_Data_PlaylistItem {
		var row = row
		row.clearUuid()
		return row
	}

	@Test func mediaAudioLiveAndPreferencesSurviveCommitReplayAndSeparateBranches() throws {
		let clips = try Fixture.manifest("clips")
		let video = try Fixture.manifest("video-input")
		try #require(clips.issues.isEmpty && video.issues.isEmpty)
		let screenID = video.operations[0].documentID
		let streams = try [sample("before-plays", "Audio"), sample("before-plays", "Media"), sample("before-plays", "Audio", .client), sample("before-plays", "Media", .client),
		                   Fixture.intrinsic("Workspace", id: screenID, ["cloud_video_inputs": .list([])]), Fixture.intrinsic("Workspace", id: screenID, scope: .client, ["video_inputs": .list([])])]
		try Fixture.withStore(streams) { store in
			let patches = try store.apply(clips)
			#expect(patches.count == 4)
			let replay = try store.apply(clips)
			let replayed = replay.allSatisfy(\.alreadyApplied)
			#expect(replayed)
			let stored = try store.read()
			let inventory = try NativeMediaInventory(snapshot: stored, hashFiles: true)
			#expect(inventory.occurrences.count == 2)
			let available = inventory.occurrences.allSatisfy(\.localFilesAvailable)
			#expect(available)
			for kind in ["Media", "Audio"] {
				let expected = try sample("plays", kind, .client)
				let actual = try #require(stored.streams.first { $0.identity.key == expected.identity.key })
				#expect(try actual.protobufProjection().protobuf == expected.protobufProjection().protobuf)
			}
			let audio = try #require(stored.streams.first { $0.identity.kind == "PlaylistAudio" && $0.identity.scope == .shared })
			let authored = try NativePlaylistProjection(shared: audio).document.rootNode.playlists.playlists[0].items.items[0]
			let duplicated = try NativePlaylistProjection(shared: sample("natives", "Audio")).document.rootNode.playlists.playlists[1].items.items[0]
			#expect(authored.uuid != duplicated.uuid)
			#expect(authored.cue.name == duplicated.cue.name)
			let sound = try #require(authored.cue.actions.first)
			let expectedSound = try #require(duplicated.cue.actions.first)
			#expect(sound.duration == expectedSound.duration)
			#expect(sound.duration == 1)
			#expect(sound.media.element.audio == expectedSound.media.element.audio)
			#expect(sound.media.element.metadata == expectedSound.media.element.metadata)
			let input = try store.apply(video)
			#expect(input.count == 3)
			let changed = try store.read()
			let source = try #require(changed.streams.first { $0.identity.kind == "PlaylistMedia" && $0.identity.scope == .shared })
			let projection = try NativePlaylistProjection(shared: source)
			let expected = try NativePlaylistProjection(shared: sample("input", "Media"))
			var expectedLive = expected.document.liveVideoPlaylist
			expectedLive.items.items[0].cue.name = "Studio Live"
			#expect(projection.document.liveVideoPlaylist == expectedLive)
			let live = try #require(projection.document.liveVideoPlaylist.items.items.first)
			#expect(live.name == "Studio Live")
			#expect(live.cue.actions.count == 1)
			let name = "Revised"
			let node = try #require(UUID(uuidString: live.uuid.string))
			let edit = Op(documentID: source.identity.documentID, edit: .playlist(.rename(node, name)))
			let applied = try NativeLocalWorkspaceWriter.prepare([edit], in: changed)
			let edited = try #require(applied.first?.stream(replacing: source))
			let result = try NativePlaylistProjection(shared: edited)
			#expect(result.document.rootNode == projection.document.rootNode)
			#expect(result.document.liveVideoPlaylist.items.items.first?.name == name)
		}
	}
}

extension NativePlaylistContentTests {
	@Test func reconciliationMatchesRemoteIdentitiesAndKeepsRefreshedWrappers() throws {
		let before = try sample("before-plays", "Library")
		let stream = before.identity.documentID
		let doc = try before.verifiedDocument()
		let layout = try NativePlaylistLayout(root: Value(doc.getMap(id: "root").getDeepValue()))
		let list = try #require(layout.playlists.first?.children.first)
		let branch = try NativePlaylistTree(doc, identity: before.identity, selecting: list.id)
		let plan = NativeContentFactory.union("pco_plan", .map(["plan_id_str": .string("183"), "parent_id_num": .integer(999)]))
		try NativeContainerAccess.write(.map(["LinkData": plan]), to: branch.attributes(list), message: "rv.data.PlaylistNode.Playlist")
		let parent = try NativeStructuralEditing.treeID(list.nodeID)
		let verse = try presentation()
		let initial = Fixture.snapshot([before, verse])
		let reference = try NativePlaylistEditing.presentation(verse.identity.documentID, arrangement: nil, context: initial)
		let link = UUID()
		let original: Value = .map(["uuid": .string(link.uuidString), "name": .string("Local override"), "is_hidden": .boolean(false), "ItemType": NativeContentFactory.union("presentation", reference.value)])
		func insert(_ remote: Int64, _ id: UUID, name: String, linked: Bool) throws -> TreeId {
			let item: Value = .map(["pco_id_str": .string(String(remote)), "service_id_num": .integer(22), "name": .string(name)])
			let provider = NativeContentFactory.union("planning_center", .map(["item": item, "linked_data": linked ? original : .null]))
			let kind = NativeContentFactory.union("item", .map(["is_hidden": .boolean(linked), "ItemType": provider]))
			return try branch.insert(.map(["uuid": .string(id.uuidString), "name": .string(name), "Kind": kind]), parent: parent, at: 0)
		}
		func snapshot() throws -> NativeWorkspaceSnapshot {
			try .init(root: Fixture.root, workspaceID: initial.workspaceID, metadata: [:], streams: [Fixture.stream(doc, kind: "PlaylistLibrary", id: stream), verse])
		}
		let old = UUID(), second = UUID(), new = UUID(), other = UUID()
		let first = try insert(1, old, name: "Song", linked: true)
		let next = try insert(2, second, name: "Song", linked: false)
		let saved = try NativePlaylistCheckpoint(snapshot: snapshot(), stream: stream, playlist: list.id)
		let batch = try NativeEditBatch(data: JSONEncoder().encode(saved), relativeTo: Fixture.root)
		try #require(batch.issues.isEmpty)
		try branch.tree.delete(target: first)
		try branch.tree.delete(target: next)
		_ = try insert(2, other, name: "Changed", linked: false)
		let missing = try NativeBatchPreparation(batch: batch, snapshot: snapshot(), collectIssues: true)
		#expect(!missing.issues.isEmpty)
		let refreshed = try insert(1, new, name: "Changed", linked: false)
		let source = try snapshot()
		let applied = try NativeBatchPreparation(batch: batch, snapshot: source, collectIssues: true)
		try #require(applied.issues.isEmpty)
		#expect(applied.outcomes.first?.remapped == [old.uuidString: new, second.uuidString: other])
		let result = applied.patches.reduce(source) { $0.replacing($1) }
		let joined = try NativePlaylistProjection(shared: result.streams[0]).document.rootNode.playlists.playlists[0]
		#expect(joined.items.items.map(\.isHidden) == [true, false])
		#expect(joined.items.items.map(\.name) == ["Changed", "Changed"])
		#expect(joined.items.items.map(\.planningCenter.item.pcoIDStr) == ["1", "2"])
		#expect(joined.items.items[0].planningCenter.linkedData.uuid.string == link.uuidString)
		#expect(try NativeLocalWorkspaceWriter.prepare(batch.operations, in: result).isEmpty)
		let root = "/root/playlists/@\(new)/Kind/item/ItemType/planning_center"
		let local = root + "/linked_data/ItemType/presentation"
		func field(_ path: String, _ value: NativeEditValue) -> Op {
			Op(documentID: stream, edit: .field(.set(path: path, value: value)))
		}
		let overrides = [field(local + "/content_destination", .integer(1)), field(local + "/user_music_key", .object(["music_key": .integer(1), "music_scale": .integer(1)]))]
		let customized = try NativeLocalWorkspaceWriter.prepare(overrides, in: result).reduce(result) { $0.replacing($1) }
		let localItem = try NativePlaylistProjection(shared: customized.streams[0]).document.rootNode.playlists.playlists[0].items.items[0].planningCenter
		#expect(localItem.item == joined.items.items[0].planningCenter.item)
		#expect(localItem.linkedData.presentation.userMusicKey.musicScale.rawValue == 1)
		#expect(localItem.linkedData.presentation.contentDestination.rawValue == 1)
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([field(root + "/item/name", .string("Override provider title"))], in: customized) }
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare(batch.operations, in: customized) }
		let convert = Op(documentID: stream, edit: .playlistContent(.convert(playlist: list.id)))
		let standard = try NativeLocalWorkspaceWriter.prepare([convert], in: result).reduce(result) { $0.replacing($1) }
		let detached = try NativePlaylistProjection(shared: standard.streams[0]).document.rootNode.playlists.playlists[0]
		#expect(detached.linkData == nil)
		#expect(detached.items.items.map(\.uuid) == joined.items.items.map(\.uuid))
		#expect(detached.items.items[0].presentation == joined.items.items[0].planningCenter.linkedData.presentation)
		#expect(detached.items.items[1].itemType == .placeholder(.init()))
		_ = try insert(1, UUID(), name: "Duplicate provider identity", linked: false)
		#expect(throws: (any Error).self) { try NativePlaylistCheckpoint(snapshot: snapshot(), stream: stream, playlist: list.id) }
		try branch.tree.delete(target: refreshed)
		let changed = try NativePlaylistTree(doc, identity: before.identity, selecting: list.id)
		try changed.playlistLink(other).setLink(to: original)
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare(batch.operations, in: snapshot()) }
	}

	@Test func smartDirectoryRulesRequireEmptyLocalListsAndCanBeCleared() throws {
		let src = try sample("plays", "Media")
		let doc = try src.verifiedDocument()
		let lists = try NativePlaylistLayout(root: Value(doc.getMap(id: "root").getDeepValue())).playlists[0].children
		let tree = try NativePlaylistTree(doc, identity: src.identity, selecting: lists[0].id)
		#expect(throws: NativeSemanticError.self) { try tree.setFolder(lists[0].id, directory: Fixture.root.path, foreground: true) }
		let empty = try #require(lists.first(where: { $0.kind == .playlist && $0.children.isEmpty }))
		let edit = Op(documentID: src.identity.documentID, edit: .playlistContent(.folder(empty.id, directory: Fixture.root.path, foreground: true)))
		let initial = Fixture.snapshot([src])
		let applied = try NativeLocalWorkspaceWriter.prepare([edit], in: initial).reduce(initial) { $0.replacing($1) }
		let rule = try NativePlaylistProjection(shared: applied.streams[0]).document.rootNode.playlists.playlists.last?.smartDirectory
		#expect(rule?.smartDirectory.absoluteString == Fixture.root.standardizedFileURL.absoluteString)
		let clear = Op(documentID: src.identity.documentID, edit: .playlistContent(.folder(empty.id, directory: nil, foreground: false)))
		let reset = try NativeLocalWorkspaceWriter.prepare([clear], in: applied).reduce(applied) { $0.replacing($1) }
		#expect(try src.decodedValue() == reset.streams[0].decodedValue())
	}
}

extension NativePlaylistContentTests {
	@Test(arguments: [
		"Interchange/EmptyPlaylist.proPlaylist", "Interchange/NonemptyPlaylist.proPlaylist",
		"Native/PlaylistEditing/CLIInput.proPlaylist", "Native/PlanningCenterEditing/CLIInput.proPlaylist",
		"Native/PlanningCenterEditing/OwnedOfflineInput.proPlaylist",
	])
	func importsNestedDependenciesOnlyOnce(_ archive: String) throws {
		let stream = try sample("before-plays", "Library")
		let parent = try #require(UUID(uuidString: NativePlaylistProjection(shared: stream).document.rootNode.uuid.string))
		let file = Fixture.repo.appendingPathComponent("Fixtures/ProPresenter22/" + archive)
		let input = try NativeFileInput(url: file)
		let loaded = try DocumentLoader.loadForValidation(from: file)
		guard case let .playlist(payload) = loaded.payload else { Issue.record("Missing playlist payload"); return }
		let expected = payload.rootNode.playlists.playlists
		let count = try DocumentLoader.recursiveFiles(in: #require(loaded.resourceDirectory)).filter { $0.pathExtension.lowercased() == "pro" }.count
		let definition = UUID()
		let groups = try Fixture.intrinsic("Groups", ["groups": .list([
			.map(["uuid": .string(definition.uuidString), "name": .string("Native Verse")]),
			.map(["uuid": .string("CFEF95A3-03F6-4E8D-889D-EF0379A711C2"), "name": .string("Chorus 4")]),
			.map(["uuid": .string("7DDF09E5-0ABF-4A16-95AD-8F4D6C581A83"), "name": .string("Native Continued Split")]),
		])])
		func batch(reuse: Bool) -> NativeEditBatch {
			let operation = NativePlaylistContentEdit.importFile(input, parent: parent, after: nil, namespace: UUID(), library: "Default", reusePresentations: reuse, bindings: ["DA75DA14-EE4F-4CDB-BF46-4B292E412F3D": definition])
			return NativeEditBatch(operations: [.init(documentID: stream.identity.documentID, edit: .playlistContent(operation))], batchID: UUID())
		}
		try Fixture.withStore([NativeWorkspaceSeed.initialLibrary(), groups, stream]) { store in
			let create = batch(reuse: false)
			let preflight = try NativeBatchPreparation(batch: create, snapshot: store.read(), collectIssues: true)
			try #require(preflight.issues.isEmpty)
			_ = try store.apply(create)
			let saved = try store.read()
			#expect(saved.streams.filter { $0.identity.kind == "Presentation" }.count == count)
			let playlist = try #require(saved.streams.first { $0.identity.kind == "PlaylistLibrary" })
			let actual = try NativePlaylistProjection(shared: playlist).document.rootNode.playlists.playlists
			#expect(actual.count == expected.count + 1)
			for (list, source) in zip(actual, expected) {
				#expect(list.name == source.name)
				#expect(list.uuid != source.uuid)
				#expect(list.items.items.map(\.isHidden) == source.items.items.map(\.isHidden))
				#expect(list.items.items.map(\.name) == source.items.items.map(\.name))
				var expectedPlan = source.pcoPlan
				expectedPlan.clearLastUpdateCheckDate()
				expectedPlan.clearCreatedDate()
				#expect(list.pcoPlan == expectedPlan)
				if case .pcoPlan = source.linkData {
					#expect(list.items.items.map(\.planningCenter.item) == source.items.items.map(\.planningCenter.item))
				}
			}
			let refs = try NativeWorkspaceReferences(snapshot: saved)
			#expect(refs.links.filter { $0.relation == "document_path" && $0.resolution != .resolved }.isEmpty)
			let retry = try store.apply(create)
			#expect(retry.filter { !$0.alreadyApplied }.isEmpty)
			if archive == "Native/PlanningCenterEditing/CLIInput.proPlaylist" {
				let item = actual[0].items.items[0]
				let presentation = try #require(saved.streams.first { $0.identity.kind == "Presentation" })
				let id = UUID()
				let operation = try NativePlaylistContentEdit.sequence(item: #require(UUID(uuidString: item.uuid.string)), presentation: presentation.identity.documentID, arrangement: id, name: "Stored Order", linked: #require(UUID(uuidString: item.planningCenter.linkedData.uuid.string)))
				let request = NativeEditBatch(operations: [Op(documentID: stream.identity.documentID, edit: .playlistContent(operation))], batchID: UUID())
				#expect(try store.apply(request).count == 2)
				let snapshot = try store.read()
				let document = try #require(snapshot.streams.first { $0.identity.kind == "Presentation" }).presentationLayout()
				let order = try #require(document.arrangements.first { $0.id == id }).groupIDs
				#expect(order.count == 3)
				#expect(order.first == order.last)
				let updated = try #require(snapshot.streams.first { $0.identity.key == stream.identity.key })
				let row = try NativePlaylistProjection(shared: updated).document.rootNode.playlists.playlists[0].items.items[0]
				#expect(row.planningCenter.item == item.planningCenter.item)
				#expect(row.planningCenter.linkedData.presentation.arrangement.string == id.uuidString)
			}
			_ = try store.apply(batch(reuse: true))
			let reused = try store.read()
			#expect(reused.streams.filter { $0.identity.kind == "Presentation" }.count == count)
		}
	}
}

extension NativePlaylistContentTests {
	@Test func templateRowsCanBeRelinkedWithoutChangingTheSourcePlaylistOrOuterIdentity() throws {
		let templates = try sample("plays", "Templates"), tree = try sample("plays", "Library")
		let destination = try Fixture.presentation("blank")
		var draft = try NativeWorkspaceDraft(Fixture.snapshot([templates, tree, presentation(), destination]))
		func items() throws -> [Value] {
			try NativeObjectEditor(document: #require(draft.current.streams.first { $0.identity.kind == "PlaylistTemplates" }).verifiedDocument(), identity: templates.identity).playlistTemplate(.name("Studio Running Order"))
		}
		func edit(_ value: NativePlaylistContentEdit) throws {
			try draft.apply(.init(documentID: templates.identity.documentID, edit: .playlistContent(value)))
		}
		let before = try items()
		let wrapper = try #require(before[2].nativeID)
		let item = try #require(before[1].nativeID)
		let source = try #require(UUID(uuidString: "D3D28F9F-25C9-5F42-9729-56AA9578B417"))
		let linked = UUID()
		let link = NativePlaylistContentEdit.link(item: wrapper, source: tree.identity.documentID, node: source, linked: linked)
		#expect(throws: NativeSemanticError.self) { try edit(link) }
		try edit(.unlink(item: wrapper))
		try edit(link)
		try edit(.presentation(item: item, presentation: destination.identity.documentID, arrangement: nil))
		try edit(.presentation(item: wrapper, presentation: destination.identity.documentID, arrangement: nil))
		let after = try items()
		#expect(after.map(\.nativeID) == before.map(\.nativeID))
		#expect(after[0] == before[0])
		#expect(after[3] == before[3])
		#expect(try after[1].object(at: "/item")["name"] == before[1].object(at: "/item")["name"])
		let sample = try after[2].object(at: "/").required("ItemType", at: "/").tagged(at: "/").value.object(at: "/").required("linked_data", at: "/")
		#expect(sample.nativeID == linked)
		let links = try NativeWorkspaceReferences(snapshot: draft.current).links.filter { $0.source.stream == templates.identity.key && $0.targetPath == destination.identity.corePath }
		#expect(links.count == 2)
		#expect(draft.current.streams.first { $0.identity.key == tree.identity.key }?.versionVector == tree.versionVector)
	}
}
