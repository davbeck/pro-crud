import AVFoundation
import Foundation
import Loro
import ProPresenterProto
import Synchronization

public enum NativeLocatedMediaKind: String, Codable, Sendable {
	case image, audio, video, web
}

public enum NativeMediaSource: Equatable, Codable, Sendable {
	/// Preserve an explicit locator without probing, downloading or copying the file.
	case locator(kind: NativeLocatedMediaKind, location: NativeEditValue)
	case file(NativeFileInput, destination: String? = nil, managed: Bool = true)
	case reuse(stream: NativeStreamKey, path: String)
	case liveVideo(Int)
	/// Video Stream from Add Media uses SourceInfo.hls inside video.
	case hls(String)
	/// The distinct Media.hls_stream union stores its address directly.
	case hlsStream(String)
	case web(String)
}

public enum NativeMediaRole: String, Codable, Sendable {
	case background, foreground, media

	var actionType: Int64 {
		switch self {
		case .background: 13
		case .foreground: 12
		case .media: 2
		}
	}
}

public enum NativeResourceEdit: Equatable, Codable, Sendable {
	case addMediaAction(path: String, action: UUID, occurrence: UUID, role: NativeMediaRole, name: String, source: NativeMediaSource, asset: UUID?, after: String?)
	case timelineMedia(action: UUID, occurrence: UUID, at: Double, name: String, source: NativeMediaSource, asset: UUID?, after: String?)
	case textMedia(path: String, element: UUID, range: Range<Int>?, source: NativeMediaSource, occurrence: UUID, asset: UUID?)
	case setMedia(path: String, source: NativeMediaSource, occurrence: UUID?, asset: UUID?, keepSettings: Bool)
	case register(file: NativeFileInput, path: String)
	case link(path: String, file: NativeFileInput, destination: String?)
	case url(path: String, location: NativeEditValue)
	case relocate(path: String, to: String, deduplicate: Bool)
	case remove(path: String)
	case restore(path: String, receipt: UUID)

	var input: NativeFileInput? {
		switch self {
		case let .textMedia(_, _, _, .file(file, _, _), _, _), let .timelineMedia(_, _, _, _, .file(file, _, _), _, _), let .register(file, _), let .link(_, file, _), let .addMediaAction(_, _, _, _, _, .file(file, _, _), _, _), let .setMedia(_, .file(file, _, _), _, _, _): file
		default: nil
		}
	}
}

struct NativeMediaAuthoring {
	enum Placement { case inline, playlist, timeline, text, shape }
	typealias Value = NativeWorkspaceValue
	typealias Factory = NativeContentFactory

	let kind: String
	let properties: [String: Value]
	let metadata: Value
	let provider: Value?
	let asset: UUID

	init(media: Value) throws {
		let object = try media.object(at: "/media")
		guard object["identity_schema_version"] == .string("1") else { throw NativeSemanticError.unsupportedNode(path: "/media/identity_schema_version", kind: "unknown media identity schema") }
		provider = object.optional("provider")
		let selected = try object.required("TypeProperties", at: "/media").tagged(at: "/media/TypeProperties")
		kind = selected.tag
		properties = try selected.value.object(at: "/media/TypeProperties")
		metadata = try object.required("metadata", at: "/media")
		asset = try object.required("asset_id", at: "/media").uuid(at: "/media/asset_id")
	}

	init(source: NativeMediaSource, url: Value?, asset: UUID, placement: Placement = .inline) throws {
		var type: String
		var width = 0.0, height = 0.0, duration = 0.0, rate = 0.0
		var format = ""
		var channelCount = 0, fileSource = false, playbackBehavior: Int64 = 1
		var artist: Value = .null
		var properties: [String: Value] = [:]
		switch source {
		case let .file(input, _, _):
			guard let url else { throw NativeWriteError.invalidBatch }
			let media = try DocumentEditor.media(from: input.url)
			format = media.metadata.format
			if case .image = media.typeProperties {
				type = "image"
				if placement == .text {
					format = ""
				} else {
					width = media.image.drawing.naturalSize.width
					height = media.image.drawing.naturalSize.height
				}
			} else if case .audio = media.typeProperties, placement == .shape {
				// The shape chooser stores the source with an untrimmed, unprobed transport.
				type = "audio"
				format = ""
				playbackBehavior = 0
			} else {
				let video: Bool
				if case .video = media.typeProperties {
					video = true
				} else {
					video = false
				}
				type = video ? "video" : "audio"
				let track = try NativeTrackInfo.load(input.url, video: video)
				duration = track.duration
				width = track.width
				height = track.height
				rate = track.frameRate
				if placement == .timeline || placement == .shape, let codec = track.videoFormat {
					format = codec
				}
				channelCount = track.channels
				if !video {
					format = track.audioFormat ?? format
					artist = .string(track.artist ?? "unknown")
				}
			}
			fileSource = placement != .inline
			let source: Value = fileSource ? Factory.union("file", .map(["url": url])) : .map(["__tag": .null])
			properties["source"] = .map(["SourceType": source])
			properties["file"] = Self.file(fileSource ? Factory.url(platform: 0) : url)
		case let .locator(kind, _):
			guard let url else { throw NativeWriteError.invalidBatch }
			if kind == .web {
				type = "web_content"
				properties["url"] = url
			} else {
				type = kind.rawValue
				fileSource = true
				playbackBehavior = 0
				properties["source"] = .map(["SourceType": Factory.union("file", .map(["url": url]))])
				properties["file"] = Self.file(Factory.url(platform: 0))
			}
		case let .hls(address):
			type = "video"
			let url = try Self.remote(address)
			properties["source"] = .map(["SourceType": Factory.union("hls", .map(["url": .string(url)]))])
			if placement == .playlist {
				channelCount = 16
				playbackBehavior = 0
			}
			properties["file"] = Self.file(Factory.url(platform: placement == .playlist ? 0 : 1))
		case let .hlsStream(address):
			type = "hls_stream"
			properties["url"] = try .string(Self.remote(address))
		case let .web(address):
			type = "web_content"
			properties["url"] = try Self.absolute(Self.remote(address))
		case let .liveVideo(index):
			guard index >= 0, Int32(exactly: index) != nil else { throw NativeEditIssue(.invalidTarget, "Expected a nonnegative live video input index.") }
			type = "live_video"
			properties["live_video"] = .map(["live_video_index": .integer(Int64(index))])
		case .reuse: throw NativeWriteError.invalidBatch
		}
		if type != "audio" {
			properties["drawing"] = Self.drawing(width: width, height: height, crop: fileSource || type != "image", text: placement == .text)
		}
		let videoSource = type == "video" || type == "hls_stream"
		if videoSource || type == "audio" || type == "live_video" {
			let channels: [Value] = (0 ..< (type == "live_video" ? 16 : channelCount)).map {
				.map(["index": .integer(Int64($0)), "muted": .boolean(false), "compress_limit": .boolean(false), "volume": .number(0), "outputs": .list([])])
			}
			properties["audio"] = .map(["audio_channels": .list(channels), "volume": .number(1), "is_custom_mapping": .boolean(false)])
		}
		if videoSource || type == "audio" {
			properties["transport"] = .map([
				"play_rate": .number(1), "in_point": .number(0), "out_point": .number(duration), "end_point": .number(duration),
				"fade_in_duration": .number(0), "fade_out_duration": .number(0), "playback_behavior": .integer(playbackBehavior),
				"loop_time": .number(0), "times_to_loop": .integer(1), "retrigger": .integer(3),
			])
		}
		if videoSource {
			properties["video"] = .map([
				"frame_rate": .number(rate), "field_type": .integer(0), "thumbnail_position": .number(-1),
				"end_behavior": .integer(0), "soft_loop": .boolean(false), "soft_loop_duration": .number(0.5), "hardware_decoding": .integer(0),
			])
		}
		self.asset = asset
		provider = nil
		kind = type
		self.properties = properties
		metadata = .map(["format": .string(format), "color_format": .integer(fileSource || videoSource || type == "live_video" ? 1 : 0),
		                 "manufacture_name": .null, "manufacture_url": fileSource || placement == .playlist && properties["source"]?.sourceType == .string("hls") ? Factory.url() : .null, "information": .null, "artist": artist])
	}

	private static func remote(_ string: String) throws -> String {
		guard let url = URL(string: string, encodingInvalidCharacters: false), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else {
			throw NativeEditIssue(.invalidTarget, "Expected an absolute HTTP or HTTPS source.")
		}
		return string
	}

	static func absolute(_ address: String) -> Value {
		.map(["platform": .integer(1), "Storage": Factory.union("absolute_string", .string(address)), "RelativeFilePath": .null])
	}

	private static func file(_ url: Value) -> Value {
		.map(["local_url": url, "remote_properties": .map(["procontent": .map(["download_identifier": .null])])])
	}

	private static func drawing(width: Double, height: Double, crop: Bool, text: Bool) -> Value {
		var fields: [String: Value] = [
			"scale_behavior": .integer(text ? 1 : 0), "scale_alignment": .integer(0), "is_blurred": .boolean(false), "crop_enable": .boolean(false),
			"flipped_horizontally": .boolean(false), "flipped_vertically": .boolean(false), "native_rotation": .integer(0),
			"natural_size": .map(["width": .number(width), "height": .number(height)]), "custom_image_rotation": .number(0),
			"custom_image_bounds": .map(["origin": .map(["x": .number(0), "y": .number(0)]), "size": .map(["width": .number(0), "height": .number(0)])]),
			"custom_image_aspect_locked": .boolean(false), "alpha_inverted": .boolean(false), "alpha_type": .integer(1),
			"selected_effect_preset_uuid": .null, "effects": .list([]),
		]
		if crop {
			fields["crop_insets"] = .map(["left": .number(0), "right": .number(0), "top": .number(0), "bottom": .number(0)])
		}
		return .map(fields)
	}

	func value(occurrence: UUID, keeping original: Value? = nil, uppercaseIDs: Bool = false) throws -> Value {
		guard occurrence != asset else { throw NativeSemanticError.duplicateIdentity(path: "/media/asset_id", identity: asset.uuidString) }
		var merged = properties
		if let original {
			let previous = try Self(media: original)
			for (key, keepNew) in [
				("drawing", ["natural_size", "native_rotation"]), ("audio", []), ("video", ["frame_rate"]),
				("transport", ["end_point", "out_point", "in_point"]),
			] {
				guard case let .map(old) = previous.properties[key], case var .map(new) = merged[key] else { continue }
				for (name, setting) in old where !keepNew.contains(name) {
					new[name] = setting
				}
				merged[key] = .map(new)
			}
		}
		func identity(_ id: UUID) -> Value {
			uppercaseIDs ? Factory.id(id) : .string(id.uuidString.lowercased())
		}
		var fields: [String: Value] = [
			"uuid": identity(occurrence), "asset_id": identity(asset),
			"identity_schema_version": .string("1"), "metadata": metadata, "TypeProperties": Factory.union(kind, .map(merged)),
		]
		fields["provider"] = provider
		return .map(fields)
	}

	func action(_ id: UUID, occurrence: UUID, role: NativeMediaRole, name: String, placement: Placement = .inline) throws -> Value {
		let subtype: Value
		let input = placement == .inline && role == .media && kind == "live_video"
		let stream = placement == .playlist && properties["source"]?.sourceType == .string("hls")
		if input || stream || role == .media && properties["source"]?.sourceType == .string("file") {
			subtype = Factory.union("audio", .map(["audio_type": .integer(0)]))
		} else if kind == "audio" || properties["source"]?.sourceType == .string("hls") {
			subtype = Factory.union("audio", .map(["audio_type": .integer(0), "playback_behavior": .integer(0), "loop_time": .number(0), "times_to_loop": .integer(1)]))
		} else {
			subtype = .map(["__tag": .null])
		}
		let duration = try properties["transport"]?.object(at: "/transport")["end_point"] ?? .number(0)
		let useNativeDefaults = input || stream || placement == .timeline
		var element = try value(occurrence: occurrence, uppercaseIDs: useNativeDefaults)
		if useNativeDefaults {
			var fields = try element.object(at: "/element")
			var meta = try metadata.object(at: "/metadata")
			meta["manufacture_url"] = meta.optional("manufacture_url") ?? Factory.url()
			fields["metadata"] = .map(meta)
			element = .map(fields)
		}
		let body: Value = .map([
			"element": element, "markers": .list([]), "MediaType": subtype,
			"layer_type": .integer(input ? 3 : role == .foreground ? 1 : 0),
		])
		return .map(["uuid": Factory.id(id), "type": .integer(role.actionType), "isEnabled": .boolean(true), "name": .string(name),
		             "label": .map(["text": name.isEmpty || stream ? .null : .string(name), "color": .null]), "delay_time": .number(0), "duration": role == .media ? duration : .number(0),
		             "ActionTypeData": Factory.union("media", body)])
	}
}

private extension NativeWorkspaceValue {
	var sourceType: NativeWorkspaceValue? {
		guard case let .map(fields) = self, case let .map(selection) = fields["SourceType"] else { return nil }
		return selection["__tag"]
	}
}

/// The batch API is synchronous. Run asynchronous AVFoundation loading on
/// its own executor so it can finish even from a single-threaded caller.
private struct NativeTrackInfo: Sendable {
	let duration: Double
	var width = 0.0, height = 0.0, frameRate = 0.0
	var channels = 0
	var audioFormat: String?, artist: String?, videoFormat: String?

	static func load(_ url: URL, video: Bool) throws -> Self {
		let completion = DispatchSemaphore(value: 0)
		let result = Mutex<Result<Self, Error>?>(nil)
		let queue = DispatchQueue(label: "pro-crud.native.track")
		Task.detached(executorPreference: queue) {
			defer { completion.signal() }
			do {
				let asset = AVURLAsset(url: url)
				// AVURLAsset reports a shorter duration on some AAC edit
				// lists. Core Audio gives the actual count of playable frames.
				let duration: Double
				if !video, let audio = try? AVAudioFile(forReading: url) {
					duration = Double(audio.length) / audio.fileFormat.sampleRate
				} else {
					duration = try await asset.load(.duration).seconds
				}
				guard let track = try await asset.loadTracks(withMediaType: video ? .video : .audio).first,
				      duration.isFinite, duration > 0
				else {
					throw NativeEditIssue(.unavailableDependency, "Cannot decode the media track or its duration.", path: url.path)
				}
				var info = Self(duration: duration)
				if let audio = try await asset.loadTracks(withMediaType: .audio).first, let format = try await audio.load(.formatDescriptions).first, let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
					info.channels = Int(stream.mChannelsPerFrame)
					if stream.mFormatID == kAudioFormatMPEG4AAC {
						info.audioFormat = "aac"
					}
				}
				if !video {
					let metadata = try await asset.load(.commonMetadata)
					let artist = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtist).first
					info.artist = try await artist?.load(.stringValue)
				}
				if video {
					let (natural, transform, rate, descriptions) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
					if let format = descriptions.first, CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264 {
						info.videoFormat = "h264"
					}
					let size = natural.applying(transform)
					info.width = abs(size.width)
					info.height = abs(size.height)
					info.frameRate = Double(rate)
				}
				result.withLock { $0 = .success(info) }
			} catch {
				result.withLock { $0 = .failure(error) }
			}
		}
		completion.wait()
		guard let loaded = result.withLock({ $0 }) else { throw NativeWriteError.invalidBatch }
		return try loaded.get()
	}
}
