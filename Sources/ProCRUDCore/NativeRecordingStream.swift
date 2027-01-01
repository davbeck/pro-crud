import Foundation

/// Each row corresponds to the channel_index of one native routing map.
public struct NativeChannelMap: Codable, Equatable, Sendable {
	public let channels: [[Int]]

	public init(channels: [[Int]]) throws {
		guard channels.allSatisfy({ Set($0).count == $0.count && $0.allSatisfy { UInt32(exactly: $0) != nil }}) else {
			throw NativeSemanticError.invalidValue(path: "/channels", expected: "unique nonnegative channel indices for each route")
		}
		self.channels = channels
	}

	init(_ input: NativeEditValue) throws {
		guard case let .array(rows) = input else { throw NativeSemanticError.invalidValue(path: "/channels", expected: "channel map") }
		try self.init(channels: rows.map { row in
			guard case let .array(indices) = row, indices.allSatisfy({ $0.int != nil }) else { throw NativeSemanticError.invalidValue(path: "/channels", expected: "array of channel indices") }
			return indices.compactMap(\.int)
		})
	}

	var value: NativeWorkspaceValue {
		.list(channels.enumerated().map { channel, outputs in
			.map(["channel_index": .integer(Int64(channel)), "mapped_indices": .list(outputs.map { .integer(Int64($0)) })])
		})
	}
}

public struct NativeRecordingStream: Codable, Equatable, Sendable {
	public let id: UUID
	public let screen: UUID?
	public let encoder: NativeEditValue
	public let destinations: [NativeEditValue]

	public init(id: UUID, screen: UUID?, encoder: NativeEditValue, destinations: [NativeEditValue]) {
		self.id = id
		self.screen = screen
		self.encoder = encoder
		self.destinations = destinations
	}

	init(_ input: NativeEditValue, index: Int) throws {
		guard case let .object(fields) = input, Set(fields.keys).isSubset(of: ["id", "encoder", "screen", "destinations"]),
		      let id = fields["id"]?.uuid, fields["screen"] == nil || fields["screen"] == .null || fields["screen"]?.uuid != nil,
		      let encoder = fields["encoder"], case let .array(destinations) = fields["destinations"]
		else {
			throw NativeSemanticError.invalidValue(path: "/streams/\(index)", expected: "stream id, optional screen, encoder and destinations")
		}
		self.init(id: id, screen: fields["screen"]?.uuid, encoder: encoder, destinations: destinations)
	}

	func value(author: NativeActionAuthor) throws -> NativeWorkspaceValue {
		typealias Value = NativeWorkspaceValue
		let path = "/streams/@" + id.uuidString
		var source: [String: Value] = ["screen_id": .null, "screen_name": .null]
		if let screen {
			let definition = try author.definition(screen, type: "CloudProPresenterScreen", in: "Workspace")
			source["screen_id"] = NativeContentFactory.id(screen)
			source["screen_name"] = definition.name.map(Value.string) ?? .null
		}
		let settings = try author.builder.message(encoder, type: "rv.data.Recording.Stream.Encoder", path: path + "/encoder")
		let fields = try settings.object(at: path)
		for key in ["video_width", "video_height", "frameRate"] {
			guard try fields.required(key, at: path).int(at: path) > 0 else { throw NativeSemanticError.invalidValue(path: path + "/encoder/" + key, expected: "positive dimension or frame rate") }
		}
		guard !destinations.isEmpty else { throw NativeSemanticError.invalidValue(path: path, expected: "a recording destination") }
		let targets = try destinations.enumerated().map { index, item in
			let location = path + "/destinations/\(index)"
			let value = try author.builder.message(item, type: "rv.data.Recording.Stream.Destination", path: location)
			let destination = try value.object(at: location).required("Destination", at: location).tagged(at: location)
			let body = try destination.value.object(at: location)
			switch destination.tag {
			case "disk":
				guard try body.required("container", at: location).int(at: location) > 0 else { throw NativeSemanticError.invalidValue(path: location, expected: "MOV or MP4 container") }
			case "rtmp", "hls":
				guard let url = try URL(string: body.required("address", at: location).text(at: location)), let scheme = url.scheme?.lowercased(), url.host != nil,
				      (destination.tag == "rtmp" ? ["rtmp", "rtmps"] : ["http", "https"]).contains(scheme) else { throw NativeSemanticError.invalidValue(path: location, expected: "an absolute " + destination.tag + " address") }
			case "resi": break
			default: throw NativeSemanticError.unsupportedNode(path: location, kind: destination.tag)
			}
			return value
		}
		return .map(["id": NativeContentFactory.id(id), "Source": NativeContentFactory.union("output_screen", .map(source)), "encoder": settings, "destinations": .list(targets)])
	}

	static func directory(_ folder: String) throws -> NativeWorkspaceValue {
		guard !folder.isEmpty,!folder.contains("\0"),!folder.split(separator: "/").contains("..") else { throw NativeSemanticError.invalidValue(path: "/folder", expected: "absolute or home-relative recording directory") }
		if folder.hasPrefix("/") {
			return NativeMediaAuthoring.absolute(URL(fileURLWithPath: folder, isDirectory: true).absoluteString)
		}
		return NativeContentFactory.url(folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder, root: 2)
	}

	static func diskLocation(_ input: NativeEditValue) throws -> NativeWorkspaceValue {
		let url = try NativeResourceLocation.parse(input, path: "/location")
		let issue = NativeSemanticError.invalidValue(path: "/location", expected: "a file URL or a relative, local or external directory")
		guard url != .null else { throw issue }
		if case let .object(fields) = input, let raw = fields["absolute_string"]?.string {
			guard let address = URL(string: raw), address.isFileURL, address.path.hasPrefix("/") else { throw issue }
		}
		return url
	}

	static func disk(_ folder: String) throws -> NativeWorkspaceValue {
		try .map(["Destination": NativeContentFactory.union("disk", .map(["location": directory(folder)]))])
	}
}
