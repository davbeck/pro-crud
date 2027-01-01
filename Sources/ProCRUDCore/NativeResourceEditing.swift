import Foundation
import Loro

extension NativeWorkspaceDraft {
	mutating func resource(_ edit: NativeResourceEdit, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		let placement: NativeMediaAuthoring.Placement = identity.kind.hasPrefix("Playlist") ? .playlist : .inline
		switch edit {
		case let .register(file, path):
			_ = try stageFile(file, path: path)
		case let .link(path, file, destination):
			let location = try destination.map { try NativeContentFactory.url(stageFile(file, path: $0), platform: 0) } ?? NativeMediaAuthoring.absolute(file.url.absoluteString)
			try mutate(key) { document in
				try NativeObjectEditor(document: document, identity: identity).linkResource(location, at: path)
			}
		case let .url(path, location):
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				try editor.linkResource(NativeResourceLocation.parse(location, path: path), at: path)
			}
		case let .remove(path):
			let input = try NativeFileInput(url: NativeFilePlan.resolve(path, in: current.root))
			_ = try stageFile(input, path: path, retire: true)
		case let .restore(path, receipt):
			try restoreResource(path, receipt: receipt)
		case let .relocate(path, to, deduplicate):
			try relocateResource(path, to: to, deduplicate: deduplicate)
		case let .timelineMedia(action, occurrence, time, name, source, asset, after):
			guard identity.kind == "Presentation", key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "shared Presentation") }
			let media = try materialize(source, asset: asset, placement: .timeline)
			let actionValue = try media.action(action, occurrence: occurrence, role: .media, name: "", placement: .timeline)
			try mutate(key) { doc in
				let editor = NativeObjectEditor(document: doc, identity: identity)
				try editor.addTimelineEvent(NativeContentFactory.union("action", actionValue), time: time, name: name, after: after)
			}
			assigned = ["asset": media.asset, "occurrence": occurrence, "action": action]
			mediaOccurrences.insert(occurrence)
		case let .addMediaAction(path, action, occurrence, role, name, source, asset, after):
			let media = try materialize(source, asset: asset, placement: placement)
			let value = try media.action(action, occurrence: occurrence, role: role, name: name, placement: placement)
			var liveLabel: String?
			if case let .liveVideo(index) = source, role == .media, identity.kind == "Presentation",
			   let workspace = current.streams.first(where: { $0.identity.kind == "Workspace" && $0.identity.scope == .shared })
			{
				let root = try workspace.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
				if let inputs = try root.optional("cloud_video_inputs")?.array(at: "/root/cloud_video_inputs"), inputs.indices.contains(index),
				   case let .string(description) = try inputs[index].object(at: "/input")["user_description"], !description.isEmpty
				{
					liveLabel = "Input \(index + 1): " + description
				}
			}
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let list = try editor.resolve(path, as: "rv.data.Action")
				if let liveLabel, list.owner == "rv.data.Cue", let actions = try list.value?.array(at: path) {
					for entry in actions {
						guard let id = entry.nativeID, case let .map(fields) = entry, fields["type"] == .integer(11), case let .map(label) = fields["label"], label.optional("text") == nil else { continue }
						try editor.assign(.string(liveLabel), to: editor.resolve(path + "/@" + id.uuidString + "/label/text"))
						break
					}
				}
				try editor.insert(value, in: list, after: after)
			}
			assigned = ["asset": media.asset, "occurrence": occurrence, "action": action]
			mediaOccurrences.insert(occurrence)
		case let .textMedia(path, element, range, source, occurrence, asset):
			let media = try materialize(source, asset: asset, placement: .text)
			guard media.kind != "audio" else { throw NativeEditIssue(.invalidTarget, "Audio cannot fill text.", path: path) }
			let value = try media.value(occurrence: occurrence, uppercaseIDs: true)
			var copies = Set<UUID>()
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let slide = try NativeSlideEditor(editor: editor, path: path)
				let text = try NativeRichText(owner: slide, id: element, range: range)
				copies = try text.mediaFill(value)
			}
			assigned = ["asset": media.asset, "occurrence": occurrence]
			mediaOccurrences.insert(occurrence)
			mediaOccurrences.formUnion(copies)
		case let .setMedia(path, source, occurrence, asset, keep):
			let target = try stream(key)
			let node = try NativeObjectEditor(document: target.verifiedDocument(), identity: identity).resolve(path, as: "rv.data.Media", "rv.data.Graphics.Fill")
			let fill = node.message == "rv.data.Graphics.Fill"
			let shape = fill || path.hasSuffix("/FillType/media")
			let location: NativeMediaAuthoring.Placement = shape ? .shape : path.hasPrefix("/root/timeline/cues_v2/") ? .timeline : placement
			let media = try materialize(source, asset: asset, placement: location)
			let root = current.root
			var selected: UUID?, oldOccurrence: UUID?, oldAsset: UUID?
			try mutate(key) { document in
				let editor = NativeObjectEditor(document: document, identity: identity)
				let previous: NativeWorkspaceValue?
				if fill, case let .map(fields) = node.value, case let .map(wrapper) = fields["FillType"] {
					previous = wrapper["media"]
				} else {
					previous = fill || node.value == .null ? nil : node.value
				}
				oldOccurrence = previous?.nativeID
				oldAsset = previous?.mediaAssetID
				let changingAsset = oldAsset != nil && oldAsset != media.asset
				let next = oldOccurrence.map { changingAsset ? NativeIdentityCopy.derived($0, "asset/\(media.asset)") : $0 }
				guard let id = occurrence ?? next else { throw NativeEditIssue(.invalidTarget, "Supply a new occurrence UUID.", path: path) }
				guard !changingAsset || id != oldOccurrence else { throw NativeEditIssue(.conflict, "A different asset needs a new occurrence UUID. Omit occurrence to derive one.", path: path) }
				selected = id
				let uppercaseIDs: Bool
				if case .file = source {
					uppercaseIDs = shape
				} else {
					uppercaseIDs = false
				}
				let element = try media.value(occurrence: id, keeping: keep ? previous : nil, uppercaseIDs: uppercaseIDs)
				if oldAsset == media.asset, let old = NativeMediaBinding(previous, root: root), let next = NativeMediaBinding(element, root: root), old.source != next.source {
					throw NativeEditIssue(.conflict, "A new media source needs its own asset ID.", path: path)
				}
				try editor.assign(fill ? .map(["enable": .boolean(true), "FillType": NativeContentFactory.union("media", element)]) : element, to: node)
			}
			if let selected {
				if let oldOccurrence, oldOccurrence != selected {
					remapped[oldOccurrence] = selected
				}
				if let oldAsset, oldAsset != media.asset {
					remapped[oldAsset] = media.asset
				}
				assigned = ["asset": media.asset, "occurrence": selected]
				mediaOccurrences.insert(selected)
			}
		}
	}

	private mutating func materialize(_ source: NativeMediaSource, asset: UUID?, placement: NativeMediaAuthoring.Placement) throws -> NativeMediaAuthoring {
		let path: NativeWorkspaceValue?
		let label: String
		switch source {
		case let .reuse(streamID, selector):
			let owner = try stream(streamID)
			let editor = try NativeObjectEditor(document: owner.verifiedDocument(), identity: owner.identity)
			let node = try editor.resolve(selector, as: "rv.data.Media")
			guard let value = node.value, asset == nil else { throw NativeEditIssue(.invalidTarget, "Select an existing media occurrence to reuse.", path: selector) }
			try editor.checkReplacement(node)
			let media = try NativeMediaAuthoring(media: value)
			resourcesReused.insert(media.asset)
			return media
		case let .file(input, destination, managed):
			if managed {
				let name = destination ?? "Media/Assets/\(input.sha256.prefix(16))-\(input.url.lastPathComponent)"
				let relative = try stageFile(input, path: name)
				path = NativeContentFactory.url(relative, platform: placement == .timeline || placement == .text || placement == .shape ? 1 : 0)
				label = input.sha256 + "/" + relative
			} else {
				guard destination == nil else { throw NativeWriteError.invalidBatch }
				path = NativeMediaAuthoring.absolute(input.url.absoluteString)
				label = input.sha256 + "/" + input.url.absoluteString
			}
		case let .locator(kind, location):
			guard location != .null else { throw NativeEditIssue(.invalidTarget, "A media locator requires a location.") }
			let url = try NativeResourceLocation.parse(location, path: "/locator/location")
			let encoder = JSONEncoder()
			encoder.outputFormatting = [.sortedKeys]
			label = try "locator/" + kind.rawValue + "/" + encoder.encode(url).base64EncodedString()
			path = url
		case let .liveVideo(index): path = nil; label = "live_video/\(index)"
		case let .hls(url): path = nil; label = "hls/" + url
		case let .hlsStream(url): path = nil; label = "hls_stream/" + url
		case let .web(url): path = nil; label = "web_content/" + url
		}
		let id = asset ?? NativeIdentityCopy.derived(current.workspaceID, "asset/" + label)
		return try NativeMediaAuthoring(source: source, url: path, asset: id, placement: placement)
	}

	private mutating func restoreResource(_ path: String, receipt: UUID) throws {
		let root = current.root
		guard let journal = try NativeFileTransaction.completed(root: root, workspaceID: current.workspaceID, operationID: receipt),
		      let index = journal.changes.firstIndex(where: { $0.disposition == .retire && $0.path == path })
		else {
			throw NativeEditIssue(.unavailableDependency, "No retired resource at this path in the selected receipt.", path: path)
		}
		let database = try NativeWorkspaceSnapshot.openStore(at: root).1
		let hex = receipt.uuidString.replacingOccurrences(of: "-", with: "")
		let fingerprint = try database.query("SELECT payload_fingerprint FROM workspace_operation_receipts WHERE operation_id=X'\(hex)' AND workspace_generation=0") {
			WorkspaceDatabase.data($0, 0)
		}.first
		let backup = NativeFileTransaction.archive(root: root, id: receipt).appendingPathComponent(String(index))
		let input = try NativeFileInput(url: backup)
		guard fingerprint == journal.fingerprint, input.sha256 == journal.changes[index].sha256 else { throw NativeWriteError.operationCollision(receipt) }
		_ = try stageFile(input, path: path)
	}

	private mutating func relocateResource(_ path: String, to destination: String, deduplicate: Bool) throws {
		guard NativeCatalogPath.key(path) != NativeCatalogPath.key(destination) else { throw NativeEditIssue(.invalidTarget, "Choose a distinct destination.", path: destination) }
		let source = try NativeFileInput(url: NativeFilePlan.resolve(path, in: current.root))
		let plan = try NativeFilePlan(source, path: destination, root: current.root)
		guard !deduplicate || plan.change.disposition == .reuse else { throw NativeEditIssue(.unavailableDependency, "The retained file must exist and match byte for byte.", path: destination) }
		_ = try stageFile(source, path: destination)
		_ = try stageFile(source, path: path, retire: true)
		let index = try NativeResourceConsumers(current)
		let retained = Set(index.consumers(of: destination).compactMap(\.asset))
		guard !deduplicate || retained.count <= 1 else { throw NativeEditIssue(.conflict, "The retained path has several asset identities.", path: destination) }
		// 22.2 caches the locator by asset ID and the asset by occurrence ID.
		// Changing just the path or the asset leaves stale helper associations.
		let retainedAsset = deduplicate ? retained.first : nil
		if let retainedAsset {
			resourcesReused.insert(retainedAsset)
		}
		let all = index.consumers(of: path)
		for consumer in all {
			guard let node = consumer.media else { continue }
			guard let oldAsset = consumer.asset, let occurrence = node.id else { throw NativeEditIssue(.unavailableDependency, "Missing media identity.", path: node.path) }
			let asset = retainedAsset ?? NativeIdentityCopy.derived(oldAsset, "relocated/\(destination)")
			let next = NativeIdentityCopy.derived(occurrence, "asset/\(asset)")
			remapped[oldAsset] = asset
			remapped[occurrence] = next
			mediaOccurrences.insert(next)
		}
		let assignments = remapped
		let consumers = Dictionary(grouping: all, by: \.key)
		for stream in current.streams {
			let key = stream.identity.key
			guard let matches = consumers[key] else { continue }
			try mutate(key) { document in
				for consumer in matches {
					guard let value = consumer.node.value, let field = consumer.node.field else { throw NativeWriteError.invalidBatch }
					let edited = try value.relocatingResource(to: destination)
					try NativeFieldEditing.assign(edited, field: field, slot: consumer.node.slot(in: document), path: consumer.node.path, schema: .nativeWorkspace())
					if let media = consumer.media {
						guard let old = consumer.asset, let asset = assignments[old], let id = media.id, let next = assignments[id],
						      let map = try media.slot(in: document).map else { throw NativeWriteError.invalidBatch }
						try map.insert(key: "asset_id", v: asset.uuidString.lowercased())
						try map.insert(key: "uuid", v: next.uuidString.lowercased())
					}
				}
			}
		}
	}

	func validateResources() throws -> NativeAssetReadSet? {
		let retired = files.filter { $0.change.disposition == .retire }
		guard !retired.isEmpty || !mediaOccurrences.isEmpty else { return nil }
		let store = try NativeAssetReadSet.read(in: current.root)
		let index = try NativeResourceConsumers(current)
		for plan in retired {
			guard index.gaps.isEmpty else { throw NativeProjectionError(issues: index.gaps) }
			if let consumer = index.consumers(of: plan.change.path).first {
				throw NativeEditIssue(.invalidReference, "The resource is still in use by \(consumer.key.documentID).", path: consumer.node.path)
			}
			try plan.checkRetirement(in: current.root, store: store)
		}
		let byID = Dictionary(grouping: index.media, by: \.id)
		let sources = Dictionary(grouping: index.media, by: { $0.value?.mediaAssetID })
		let localFiles = Dictionary(grouping: index.files, by: \.asset)
		var checkedAssets = Set<UUID>()
		for id in mediaOccurrences.sorted(by: { $0.uuidString < $1.uuidString }) {
			let matches = byID[id] ?? []
			guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: "/media", identity: id.uuidString) }
			if let asset = matches.first?.value?.mediaAssetID {
				if let reference = store?.references.first(where: { $0.id == id }), reference.assetID != asset || reference.tombstoned {
					throw NativeEditIssue(.conflict, "This occurrence is already registered to another source.", path: id.uuidString)
				}
				guard checkedAssets.insert(asset).inserted else { continue }
				let bindings = (sources[asset] ?? []).compactMap { NativeMediaBinding($0.value, root: current.root)?.source }
				guard bindings.dropFirst().allSatisfy({ $0 == bindings.first }) else {
					throw NativeEditIssue(.conflict, "One asset cannot name multiple sources.", path: asset.uuidString)
				}
				let paths = Set((localFiles[asset] ?? []).map { NativeCatalogPath.key($0.path) })
				guard paths.count <= 1 else { throw NativeEditIssue(.conflict, "One asset cannot name multiple files.", path: asset.uuidString) }
				if let relative = paths.first, let existing = store?.assets.first(where: { $0.id == asset })?.storedPath,
				   NativeWorkspaceValue.workspaceFile(existing, relativeTo: current.root).map(NativeCatalogPath.key) != relative
				{
					throw NativeEditIssue(.conflict, "This asset is already registered to a different path.", path: asset.uuidString)
				}
			}
		}
		return NativeAssetReadSet(fingerprint: store?.fingerprint)
	}
}

private extension NativeWorkspaceValue {
	var mediaAssetID: UUID? {
		guard case let .map(fields) = self, case let .string(asset) = fields["asset_id"] else { return nil }
		return UUID(uuidString: asset)
	}
}

struct NativeResourceConsumers {
	struct Consumer {
		let key: NativeStreamKey
		let node: NativeNode
		let media: NativeNode?
		let path: String
		var asset: UUID? {
			media?.value?.mediaAssetID
		}
	}

	var media: [NativeNode] = []
	var files: [Consumer] = []
	var gaps: [NativeProjectionIssue] = []

	init(_ snapshot: NativeWorkspaceSnapshot) throws {
		for stream in snapshot.streams {
			do {
				let document = try stream.verifiedDocument()
				var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document)
				var ancestors: [NativeNode] = []
				try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
					while let last = ancestors.last, !node.path.hasPrefix(last.path + "/") {
						ancestors.removeLast()
					}
					if node.message == "rv.data.Media", !node.collection, node.value != nil, node.value != .null {
						ancestors.append(node)
						media.append(node)
					}
					guard node.message == "rv.data.URL", let url = node.value else { return }
					guard let relative = url.workspacePath(relativeTo: snapshot.root) else { return }
					let owner = ancestors.last.flatMap { $0.ownsMediaSource(node, root: snapshot.root) ? $0 : nil }
					files.append(.init(key: stream.identity.key, node: node, media: owner, path: relative))
				}
				gaps += traversal.unknown
			} catch {
				gaps.append(.init(path: "/streams/\(stream.identity.documentID)", message: String(describing: error)))
			}
		}
	}

	func consumers(of path: String) -> [Consumer] {
		files.filter { NativeCatalogPath.key($0.path) == NativeCatalogPath.key(path) }
	}
}

extension NativeFilePlan {
	func checkRetirement(in root: URL, store: NativeMediaStoreSnapshot?) throws {
		guard change.disposition == .retire, let store else { return }
		let key = NativeCatalogPath.key(change.path)
		let assets = Set(store.assets.compactMap { asset -> UUID? in
			guard !asset.purged, let address = asset.storedPath,
			      let relative = NativeWorkspaceValue.workspaceFile(address, relativeTo: root),
			      NativeCatalogPath.key(relative) == key else { return nil }
			return asset.id
		})
		if store.references.contains(where: { !$0.tombstoned && !$0.projectionOwned && $0.assetID.map(assets.contains) == true }) {
			throw NativeEditIssue(.invalidReference, "An independent MediaStore reference still owns this file.", path: change.path)
		}
	}
}

struct NativeAssetReadSet {
	let fingerprint: String?

	static func read(in root: URL) throws -> NativeMediaStoreSnapshot? {
		let directory = root.appendingPathComponent("MediaStore")
		return try FileManager.default.fileExists(atPath: directory.path) ? NativeMediaStoreSnapshot.read(at: directory) : nil
	}

	func verify(in root: URL) throws {
		guard try Self.read(in: root)?.fingerprint == fingerprint else { throw NativeMediaStoreError.changedDuringRead }
	}
}
