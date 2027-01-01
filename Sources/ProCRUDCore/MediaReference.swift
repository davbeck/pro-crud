import Foundation
import ProPresenterProto
import SwiftProtobuf

/// A document occurrence and its asset association are separate in 22. This
/// view reads the pinned wire schema without replacing the original message.
public struct MediaReference: Codable, Sendable, Equatable {
	public enum DependencyKind: String, Codable, Sendable {
		case file, liveDevice = "live-device", remoteStream = "remote-stream", remoteResource = "remote-resource", webContent = "web-content", unknown
	}

	public struct ExternalLocation: Codable, Sendable, Equatable {
		public let path: String
		public let macOSVolumeName: String?
		public let windowsVolumeName: String?
		public let driveLetter: String?
		public let networkShare: Bool?

		init(_ location: Rv_Data_URL.ExternalRelativePath) {
			path = location.path
			macOSVolumeName = location.hasMacos ? location.macos.volumeName : nil
			windowsVolumeName = location.hasWin32 ? location.win32.volumeName : nil
			driveLetter = location.hasWin32 ? location.win32.driveLetter : nil
			networkShare = location.hasWin32 ? location.win32.networkShare : nil
		}
	}

	public struct Locator: Codable, Sendable, Equatable {
		public let field: String
		public let absolute: String?
		public let relative: String?
		public let localRoot: Int?
		public let localPath: String?
		public let remote: String?
		public let external: ExternalLocation?

		init(field: String, url: Rv_Data_URL) {
			self.field = field
			if case let .absoluteString(value)? = url.storage {
				absolute = value
			} else {
				absolute = nil
			}
			if case let .relativePath(value)? = url.storage {
				relative = value
			} else {
				relative = nil
			}
			if case let .local(value)? = url.relativeFilePath {
				localRoot = value.root.rawValue
				localPath = value.path
			} else {
				localRoot = nil
				localPath = nil
			}
			if case let .external(volume)? = url.relativeFilePath {
				external = ExternalLocation(volume)
			} else {
				external = nil
			}
			remote = nil
		}

		init(field: String, remote: String) {
			self.field = field
			self.remote = remote
			external = nil
			absolute = nil
			relative = nil
			localRoot = nil
			localPath = nil
		}
	}

	public let path: String
	public let referenceID: String
	public let assetID: String?
	public let containerID: String?
	public let identitySchemaVersion: String?
	public let kind: String?
	public let dependencyKind: DependencyKind
	public let locators: [Locator]
	/// Locators selected by native SourceInfo → FileProperties → root URL
	/// precedence. Superseded values remain in `locators` for inspection.
	public let activeLocators: [Locator]
	public let hasProvider: Bool

	public init(media: Rv_Data_Media, path: String = "/") throws {
		self.path = path
		referenceID = media.uuid.string
		let root = try MediaWireMessage(media.serializedData())
		assetID = try root.message(10).map { try Rv_Data_UUID(serializedBytes: $0.data).string }
		containerID = try root.string(9)
		identitySchemaVersion = try root.string(11)
		hasProvider = root.fields.contains { $0.number == 13 }
		let schema = try ProtobufSchema.bundled(version: .v22)
		let descriptor = try schema.message(named: "rv.data.Media")
		let types = descriptor.fields.filter { $0.oneof != nil }
		let active = root.fields.last { wire in types.contains { $0.number == wire.number } }
		let type = active.flatMap { wire in types.first { $0.number == wire.number } }
		kind = type?.protoName
		var locators: [Locator] = []
		var selected: [Locator]?
		var sourceIsHLS = false
		if media.hasURL {
			locators.append(.init(field: "url", url: media.url))
		}
		if let type, let name = type.typeName, let properties = try root.message(type.number, oneofFields: Set(types.map(\.number))) {
			let fields = try schema.message(named: name).fieldsByName
			if let field = fields["file"], let file = try properties.message(field.number) {
				selected = []
				if let url = try file.message(1) {
					let locator = try Locator(field: "\(type.protoName)/file/local_url", url: Rv_Data_URL(serializedBytes: url.data))
					locators.append(locator)
					selected = [locator]
				}
			}
			if let field = fields["source"], let source = try properties.message(field.number) {
				// SourceType is a oneof: a later file/HLS field selects its type.
				switch source.fields.last(where: { $0.number == 1 || $0.number == 2 })?.number {
				case 1:
					selected = []
					if let file = try source.message(1, oneofFields: [1, 2]), let url = try file.message(1) {
						let locator = try Locator(field: "\(type.protoName)/source/file/url", url: Rv_Data_URL(serializedBytes: url.data))
						locators.append(locator)
						selected = [locator]
					}
				case 2:
					selected = []
					sourceIsHLS = true
					if let hls = try source.message(2, oneofFields: [1, 2]), let url = try hls.string(1) {
						let locator = Locator(field: "\(type.protoName)/source/hls/url", remote: url)
						locators.append(locator)
						selected = [locator]
					}
				default: break
				}
			}
			if type.protoName == "hls_stream", let url = try properties.string(5) {
				let locator = Locator(field: "hls_stream/url", remote: url)
				locators.append(locator)
				selected = [locator]
			}
			if type.protoName == "web_content", let url = try properties.message(2) {
				let locator = try Locator(field: "web_content/url", url: Rv_Data_URL(serializedBytes: url.data))
				locators.append(locator)
				selected = [locator]
			}
		}
		self.locators = locators
		let rootFallback = ["live_video", "hls_stream", "web_content"].contains(kind ?? "") ? [] : locators.filter { $0.field == "url" }
		activeLocators = (selected ?? rootFallback).filter { locator in
			locator.absolute != nil || locator.relative != nil || locator.localPath != nil || locator.external != nil || locator.remote != nil
		}
		if kind == "live_video" {
			dependencyKind = .liveDevice
		} else if kind == "hls_stream" || sourceIsHLS {
			dependencyKind = .remoteStream
		} else if kind == "web_content" {
			dependencyKind = .webContent
		} else if activeLocators.contains(where: { locator in
			guard locator.localPath == nil, locator.external == nil, locator.relative == nil,
			      let string = locator.absolute, let url = URL(string: string), url.scheme != nil
			else { return false }
			return !url.isFileURL
		}) {
			dependencyKind = .remoteResource
		} else if kind == "image" || kind == "audio" || kind == "video" {
			dependencyKind = .file
		} else {
			dependencyKind = .unknown
		}
	}

	/// Visits the actual document bytes, including media in nested actions and
	/// fills. The descriptor traversal does not consult projection caches.
	public static func collect(protobuf: Data, messageType: String, rootPath: String = "") throws -> [Self] {
		let schema = try ProtobufSchema.bundled(version: .v22)
		func visit(_ data: Data, message: String, path: String) throws -> [Self] {
			if message == Rv_Data_Media.protoMessageName {
				let reference = try Self(media: Rv_Data_Media(serializedBytes: data), path: path)
				guard reference.kind != nil || !reference.referenceID.isEmpty || reference.assetID != nil || reference.containerID != nil || reference.identitySchemaVersion != nil || !reference.locators.isEmpty || reference.hasProvider else { return [] }
				return [reference]
			}
			let descriptor = try schema.message(named: message)
			let wire = try MediaWireMessage(data)
			var result: [Self] = []
			for field in descriptor.fields where field.isMessage {
				guard let nested = field.typeName else { continue }
				let siblings = Set(descriptor.fields.filter { field.oneof != nil && $0.oneof == field.oneof }.map(\.number))
				if !siblings.isEmpty, wire.fields.last(where: { siblings.contains($0.number) })?.number != field.number {
					continue
				}
				let payloads = wire.payloads(field.number, oneofFields: siblings)
				if field.isRepeated {
					for (index, payload) in payloads.enumerated() {
						try result.append(contentsOf: visit(payload, message: nested, path: "\(path)/\(field.protoName)[index=\(index)]"))
					}
				} else if !payloads.isEmpty {
					// Singular message occurrences merge in protobuf; inspecting only
					// the final occurrence loses fields from earlier wire records.
					try result.append(contentsOf: visit(payloads.reduce(into: Data()) { $0.append($1) }, message: nested, path: "\(path)/\(field.protoName)"))
				}
			}
			return result
		}
		return try visit(protobuf, message: messageType, path: rootPath)
	}
}

struct MediaWireMessage {
	let data: Data
	let fields: [ProtobufJSONPatcher.WireField]

	init(_ data: Data) throws {
		self.data = data
		fields = try ProtobufJSONPatcher.WireField.parse(data)
	}

	func payloads(_ number: Int, oneofFields: Set<Int> = []) -> [Data] {
		let reset = fields.lastIndex { $0.number != number && oneofFields.contains($0.number) }
		return fields.enumerated().filter { $0.element.number == number && $0.offset > (reset ?? -1) }.compactMap(\.element.payload)
	}

	func message(_ number: Int, oneofFields: Set<Int> = []) throws -> Self? {
		let payloads = payloads(number, oneofFields: oneofFields)
		return try payloads.isEmpty ? nil : Self(payloads.reduce(into: Data()) { $0.append($1) })
	}

	func string(_ number: Int) throws -> String? {
		guard let payload = fields.last(where: { $0.number == number })?.payload else { return nil }
		guard let string = String(data: payload, encoding: .utf8) else { throw NativeSemanticError.invalidValue(path: "field[\(number)]", expected: "UTF-8 string") }
		return string
	}
}
