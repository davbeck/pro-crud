import Foundation
import Loro

extension NativeWorkspaceDraft {
	mutating func importFile(_ input: NativeFileInput, kind: NativeDocumentTransfer.Kind, entry: String?, resources: URL?) throws -> NativeWorkspaceValue {
		try input.check()
		let type = input.url.pathExtension.lowercased()
		if type == "probundle" || type == "protheme" {
			guard (type == "protheme") == (kind == .theme), resources == nil else {
				throw NativeEditIssue(.invalidTarget, "Archive kind must match the requested document kind. Resources come from the archive.", path: input.url.path)
			}
			let loaded = try DocumentLoader.loadForValidation(from: input.url)
			guard let base = loaded.resourceDirectory, let owner = loaded.temporaryResourceOwner else { throw NativeWriteError.invalidBatch }
			let candidates = try DocumentLoader.recursiveFiles(in: base).filter {
				kind == .theme ? $0.lastPathComponent == "Theme" : $0.pathExtension.lowercased() == "pro"
			}
			let files = try candidates.filter { file in
				guard let entry else { return true }
				return try DocumentLoader.relativePath(of: file, in: base) == entry
			}
			guard files.count == 1, let file = files.first else {
				let names = try candidates.map { try DocumentLoader.relativePath(of: $0, in: base) }.sorted()
				throw NativeEditIssue(.invalidTarget, "Select one archive entry from \(names).", path: input.url.path)
			}
			return try importData(Data(contentsOf: file), kind: kind, resources: base, archive: owner)
		}
		guard entry == nil else { throw NativeEditIssue(.manifest, "Entry selection requires an archive.") }
		return try importData(Data(contentsOf: input.url), kind: kind, resources: resources ?? input.url.deletingLastPathComponent(), archive: nil)
	}

	mutating func importData(_ data: Data, kind: NativeDocumentTransfer.Kind, resources: URL?, archive: TemporaryDirectoryOwner?) throws -> NativeWorkspaceValue {
		guard let message = NativeRoot.message(kind: kind.rawValue, scope: .shared) else { throw NativeWriteError.invalidBatch }
		let decoded = try NativeWireDecoder(theme: kind == .theme).decode(data, message: message)
		let document = LoroDoc()
		try NativeContainerAccess.write(decoded, to: document.getMap(id: "root"), message: message)
		let identity = NativeWorkspaceStream.Identity(documentID: decoded.nativeID ?? current.workspaceID, scope: .shared, kind: kind.rawValue, corePath: nil, availability: .available, byteCount: 0, sha256: nil, updatedAtMilliseconds: 0)
		return try transferredContent(document: document, identity: identity, sourceRoot: resources, locations: [:], archive: archive)
	}

	mutating func transferredContent(document: LoroDoc, identity: NativeWorkspaceStream.Identity, sourceRoot: URL?, locations: [String: String], archive: TemporaryDirectoryOwner? = nil) throws -> NativeWorkspaceValue {
		var traversal = try NativeDocumentTraversal(identity: identity, document: document)
		var urls: [(NativeNode, NativeNode?)] = []
		var ancestors: [NativeNode] = []
		try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
			while let last = ancestors.last, !node.path.hasPrefix(last.path + "/") {
				ancestors.removeLast()
			}
			if node.message == "rv.data.Media", !node.collection {
				ancestors.append(node)
			}
			if node.message == "rv.data.URL", node.value?.localResource != nil {
				urls.append((node, ancestors.last))
			}
		}
		guard traversal.unknown.isEmpty else { throw NativeProjectionError(issues: traversal.unknown) }
		var adopted: [String: (NativeFileInput, String)] = [:]
		var assets: [UUID: UUID] = [:]
		for (node, media) in urls {
			guard let value = node.value, let resource = value.localResource, let field = node.field else { throw NativeWriteError.invalidBatch }
			let replacement: NativeWorkspaceValue
			if let catalog = value.catalogResource(kind: identity.kind) {
				guard let location = locations[catalog.path] ?? current.streams.first(where: { $0.identity.corePath == catalog.path && $0.identity.kind == catalog.kind })?.identity.corePath else {
					throw NativeEditIssue(.unavailableDependency, "No copied catalog destination.", path: catalog.path)
				}
				replacement = try value.replacingLocalPath(with: Path.location(location, kind: catalog.kind))
			} else {
				guard let sourceRoot, resource.root == 10 || resource.root == 12, !resource.path.isEmpty else {
					throw NativeEditIssue(.unavailableDependency, "Supply the resource directory for this workspace-relative file.", path: node.path)
				}
				let (input, path): (NativeFileInput, String)
				if let copied = adopted[resource.path] {
					(input, path) = copied
				} else {
					let file = try NativeFilePlan.resolve(resource.path, in: sourceRoot)
					input = try NativeFileInput(url: file)
					var proposed = resource.path.hasPrefix("Media/") ? resource.path : "Media/Assets/" + file.lastPathComponent
					let destination = try NativeFilePlan.resolve(proposed, in: current.root)
					let taken = files.first { NativeCatalogPath.key($0.change.path) == NativeCatalogPath.key(proposed) }
					if try (FileManager.default.fileExists(atPath: destination.path) && NativeFileInput(url: destination).sha256 != input.sha256) || (taken != nil && taken?.change.sha256 != input.sha256) {
						proposed = "Media/Assets/\(input.sha256.prefix(16))-\(file.lastPathComponent)"
					}
					path = try stageFile(input, path: proposed, archive: archive)
					adopted[resource.path] = (input, path)
				}
				replacement = NativeContentFactory.url(path, platform: 0)
				if let media, let map = try media.slot(in: document).map, let original = media.id {
					let fields = try media.value?.object(at: media.path)
					let existing = try fields?.optional("asset_id")?.uuid(at: media.path)
					let sourceID = existing ?? original
					let asset = (path == resource.path && existing != nil) ? sourceID : NativeIdentityCopy.derived(current.workspaceID, "asset/\(input.sha256)/\(path)")
					guard assets[sourceID] == nil || assets[sourceID] == asset else {
						throw NativeEditIssue(.conflict, "One source asset resolves to different files.", path: media.path)
					}
					assets[sourceID] = asset
					if existing != asset {
						try map.insert(key: "asset_id", v: asset.uuidString.lowercased())
						try map.insert(key: "identity_schema_version", v: "1")
						if let existing {
							remapped[existing] = asset
						}
					}
				}
			}
			if replacement != value {
				try NativeFieldEditing.assign(replacement, field: field, slot: node.slot(in: document), path: node.path, schema: traversal.schema)
			}
		}
		return try .init(document.getMap(id: "root").getDeepValue())
	}
}
