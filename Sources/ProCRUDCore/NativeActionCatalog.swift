import Foundation

/// The action discriminant is separate from its native oneof. Multiple
/// discriminants share a payload. Keep creation and validation in agreement.
public enum NativeActionKind: String, CaseIterable, Codable, Sendable {
	case stage, media, timer, communication, clear, prop, mask, message
	case multiScreen = "multi-screen"
	case presentationSlide = "presentation-slide"
	case foregroundMedia = "foreground-media"
	case backgroundMedia = "background-media"
	case presentationDocument = "presentation-document"
	case propSlide = "prop-slide"
	case externalPresentation = "external-presentation"
	case audienceLook = "audience-look"
	case audioInput = "audio-input"
	case audioPlaylist = "audio-playlist"
	case mediaPlaylist = "media-playlist"
	case slideDestination = "slide-destination"
	case macro
	case clearGroup = "clear-group"
	case capture
	case libraryPlaylist = "library-playlist"

	var code: Int {
		switch self {
		case .stage: 1
		case .media: 2
		case .timer: 3
		case .communication: 4
		case .clear: 5
		case .prop: 6
		case .mask: 7
		case .message: 8
		case .multiScreen: 10
		case .presentationSlide: 11
		case .foregroundMedia: 12
		case .backgroundMedia: 13
		case .presentationDocument: 14
		case .propSlide: 15
		case .externalPresentation: 17
		case .audienceLook: 18
		case .audioInput: 19
		case .audioPlaylist: 20
		case .mediaPlaylist: 21
		case .slideDestination: 22
		case .macro: 23
		case .clearGroup: 24
		case .capture: 25
		case .libraryPlaylist: 26
		}
	}

	var member: String {
		switch self {
		case .audioPlaylist, .mediaPlaylist, .libraryPlaylist: "playlist_item"
		case .presentationSlide, .propSlide: "slide"
		case .foregroundMedia, .backgroundMedia: "media"
		default: rawValue.replacingOccurrences(of: "-", with: "_")
		}
	}

	var target: (kind: String, type: String, field: String)? {
		switch self {
		case .timer: ("Timers", "Timer", "timer_identification")
		case .communication: ("CommunicationDevices", "CommunicationDeviceCloud", "device_identification")
		case .prop: ("Props", "Cue", "identification")
		case .mask: ("Workspace", "ProMask", "identification")
		case .message: ("Messages", "Message", "message_identificaton")
		case .audienceLook: ("Workspace", "ProAudienceLook", "identification")
		case .macro: ("Macros", "MacrosDocument.Macro", "identification")
		case .clearGroup: ("ClearGroups", "ClearGroupsDocument.ClearGroup", "identification")
		case .stage: ("Stage", "Stage.Layout", "layout")
		case .audioPlaylist: ("PlaylistAudio", "PlaylistNode", "playlist_uuid")
		case .mediaPlaylist: ("PlaylistMedia", "PlaylistNode", "playlist_uuid")
		case .libraryPlaylist: ("PlaylistLibrary", "PlaylistNode", "playlist_uuid")
		case .audioInput: ("Workspace", "CloudAudioInput", "index")
		case .capture: ("Workspace", "Recording.Preset", "preset_identification")
		default: nil
		}
	}

	var command: NativeEditCommand {
		switch self {
		case .media, .backgroundMedia, .foregroundMedia:.addMediaAction
		case .presentationSlide:.addSlide
		default:.addAction
		}
	}
}

public struct NativeActionCatalog: Encodable, Sendable {
	public struct Entry: Encodable, Sendable {
		public let kind: NativeActionKind
		public let code: Int
		public let member: String
		public let payload: String
		public let fields: [String: String]
		public let targetKind: String?
		public let targetType: String?
		public let targetField: String?
		public let command: NativeEditCommand
	}

	public let entries: [Entry]
	public let owners: [String]
	public init() throws {
		let schema = try ProtobufSchema.nativeWorkspace()
		let action = try schema.message(named: "rv.data.Action")
		entries = try NativeActionKind.allCases.map { kind in
			guard let field = action.fieldsByName[kind.member], !field.isExcludedFromNativeStorage, let name = field.typeName else {
				throw NativeSemanticError.unsupportedNode(path: "/actions", kind: kind.rawValue)
			}
			let payload = try schema.message(named: name)
			let pairs = payload.fields.filter { !$0.isExcludedFromNativeStorage }.map { field in
				(field.protoName, (field.typeName ?? String(describing: field.type)) + (field.isRepeated ? "[]" : ""))
			}
			return Entry(kind: kind, code: kind.code, member: kind.member, payload: name, fields: Dictionary(uniqueKeysWithValues: pairs), targetKind: kind.target?.kind, targetType: kind.target?.type, targetField: kind.target?.field, command: kind.command)
		}
		owners = schema.messages.flatMap { name, message in
			message.fields.compactMap { field in
				field.typeName == "rv.data.Action" && !field.isExcludedFromNativeStorage ? name + "." + field.protoName : nil
			}
		}.sorted()
	}
}
