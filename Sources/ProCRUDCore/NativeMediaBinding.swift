import Foundation

/// The native helper binds an asset to its selected source. Other URLs in
/// the same media map (credits, inactive fallbacks) remain file consumers
/// but do not determine the asset's identity.
struct NativeMediaBinding {
	enum Source: Equatable {
		case workspace(String)
		case file(NativeWorkspaceValue)
		case videoInput(Int64)
		case hls(String)
		case web(NativeWorkspaceValue)
	}

	let source: Source
	let field: String?

	init?(_ value: NativeWorkspaceValue?, root: URL) {
		guard case let .map(media) = value, case let .map(types) = media["TypeProperties"],
		      case let .string(kind) = types["__tag"], case let .map(properties) = types[kind] else { return nil }
		let base = "/TypeProperties/" + kind
		switch kind {
		case "live_video":
			guard case let .map(input) = properties["live_video"], case let .integer(index) = input["live_video_index"] else { return nil }
			source = .videoInput(index)
			field = nil
		case "hls_stream":
			guard case let .string(address) = properties["url"] else { return nil }
			source = .hls(address)
			field = nil
		case "web_content":
			guard let url = properties.optional("url"), url.hasLocation else { return nil }
			source = .web(url)
			field = base + "/url"
		default:
			let url: NativeWorkspaceValue
			if case let .map(info) = properties["source"], case let .map(choice) = info["SourceType"],
			   case let .string(tag) = choice["__tag"], case let .map(selected) = choice[tag], let value = selected.optional("url")
			{
				if tag == "hls", case let .string(address) = value {
					source = .hls(address)
					field = nil
					return
				}
				guard tag == "file" else { return nil }
				url = value
				field = base + "/source/SourceType/file/url"
			} else if case let .map(file) = properties["file"], let value = file.optional("local_url") {
				url = value
				field = base + "/file/local_url"
			} else {
				return nil
			}
			guard url.hasLocation else { return nil }
			if let path = url.workspacePath(relativeTo: root) {
				source = .workspace(NativeCatalogPath.key(path))
			} else {
				source = .file(url)
			}
		}
	}
}

extension NativeNode {
	func ownsMediaSource(_ child: NativeNode, root: URL) -> Bool {
		guard let field = NativeMediaBinding(value, root: root)?.field else { return false }
		return child.path == path + field
	}
}

extension NativeWorkspaceValue {
	/// Native playlist insertion can keep an asset and its target platform
	/// but clear both URL alternatives. That occurrence names no source.
	fileprivate var hasLocation: Bool {
		guard case let .map(url) = self else { return false }
		return url.optional("Storage") != nil || url.optional("RelativeFilePath") != nil
	}

	var relativeResource: String? {
		guard case let .map(url) = self, case let .map(storage) = url["Storage"], storage["__tag"] == .string("relative_path"),
		      case let .string(path) = storage["relative_path"] else { return nil }
		return path
	}

	func workspacePath(relativeTo root: URL) -> String? {
		// Older locators can contain redundant separators or ".". Compare
		// components without changing the stored spelling of the locator.
		if let local = localResource {
			guard local.root == 10 || local.root == 12 else { return nil }
			return Self.relativeComponents(local.path)
		}
		if let relativeResource {
			return Self.relativeComponents(relativeResource)
		}
		guard case let .map(url) = self, case let .map(storage) = url["Storage"], case let .string(address) = storage["absolute_string"] else { return nil }
		return Self.workspaceFile(address, relativeTo: root)
	}

	private static func relativeComponents(_ path: String) -> String {
		path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
	}

	static func workspaceFile(_ address: String, relativeTo root: URL) -> String? {
		let file = address.hasPrefix("/") ? URL(fileURLWithPath: address, isDirectory: false) : URL(string: address)
		guard let file, file.isFileURL else { return nil }
		let base = root.standardizedFileURL.pathComponents
		let parts = file.standardizedFileURL.pathComponents
		guard parts.count > base.count else { return nil }
		let prefix = parts.prefix(base.count)
		if !prefix.elementsEqual(base) {
			guard prefix.elementsEqual(base, by: { NativeCatalogPath.key($0) == NativeCatalogPath.key($1) }),
			      (try? root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) != true
			else { return nil }
		}
		return parts.dropFirst(base.count).joined(separator: "/")
	}

	func relocatingResource(to path: String) throws -> Self {
		if localResource != nil {
			return try replacingLocalPath(with: path)
		}
		if relativeResource != nil, case var .map(url) = self {
			url["Storage"] = NativeContentFactory.union("relative_path", .string(path))
			return .map(url)
		}
		return NativeContentFactory.url(path, platform: 0)
	}
}
