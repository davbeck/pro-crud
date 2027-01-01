import Foundation

/// The JSON kind matches the 22.2 PropertyType member, including the
/// original capitalization of the slide label properties.
public enum NativeDataLinkKind: String, Codable, CaseIterable, Sendable {
	case alternateText = "alternate_text"
	case timerText = "timer_text"
	case clockText = "clock_text"
	case chordChart = "chord_chart"
	case outputScreen = "output_screen"
	case pcoLive = "pco_live"
	case alternateFill = "alternate_fill"
	case visibilityLink = "visibility_link"
	case slideText = "slide_text"
	case stageMessage = "stage_message"
	case videoCountdown = "video_countdown"
	case slideImage = "slide_image"
	case ccliText = "ccli_text"
	case groupName = "group_name"
	case groupColor = "group_color"
	case presentationNotes = "presentation_notes"
	case playlistItem = "playlist_item"
	case autoAdvanceTimeRemaining = "auto_advance_time_remaining"
	case captureStatusText = "capture_status_text"
	case captureStatusColor = "capture_status_color"
	case slideCount = "slide_count"
	case audioCountdown = "audio_countdown"
	case presentation
	case slideLabelText = "slide_Label_Text"
	case slideLabelColor = "slide_Label_Color"
	case rssFeed = "rss_feed"
	case fileFeed = "file_feed"
	case chordProChart = "chord_pro_chart"
	case playbackMarkerText = "playback_marker_text"
	case playbackMarkerColor = "playback_marker_color"
	case timecodeText = "timecode_text"
	case timecodeStatus = "timecode_status"

	public enum Target: String, Encodable, Sendable {
		case timer, screen, element

		var fields: (id: String, name: String) {
			switch self {
			case .timer: ("timer_uuid", "timer_name")
			case .screen: ("screen_id", "screen_name")
			case .element: ("other_element_uuid", "other_element_name")
			}
		}
	}

	var target: Target? {
		switch self {
		case .alternateText, .alternateFill:.element
		case .timerText:.timer
		case .outputScreen:.screen
		default: nil
		}
	}
}

public struct NativeDataLinkCatalog: Encodable, Sendable {
	static let type = "rv.data.Slide.Element.DataLink"
	public struct Entry: Encodable, Sendable {
		public let kind: NativeDataLinkKind
		public let target: NativeDataLinkKind.Target?
		public let payload: String
		public let fields: [String: String]
	}

	public let owners: [String]
	public let entries: [Entry]
	public let usage = "Pass a base Slide path, element UUID and kind to set-data-link. Use target for a timer, screen or different element on the same slide. Supply remaining native fields in payload. Discover nested fields and enum values with workspace coverage --message. For visibility_link include the typed conditions in payload. Use remove-data-link to detach."

	public init() throws {
		let schema = try ProtobufSchema.nativeWorkspace()
		let message = try schema.message(named: Self.type)
		entries = try NativeDataLinkKind.allCases.map { kind in
			guard let field = message.fieldsByName[kind.rawValue],!field.isExcludedFromNativeStorage, let name = field.typeName else {
				throw NativeSemanticError.unsupportedNode(path: "/data_links", kind: kind.rawValue)
			}
			let payload = try schema.message(named: name)
			let fields = payload.fields.filter { !$0.isExcludedFromNativeStorage }.map { field in
				(field.protoName, (field.typeName ?? String(describing: field.type)) + (field.isRepeated ? "[]" : ""))
			}
			return Entry(kind: kind, target: kind.target, payload: name, fields: Dictionary(uniqueKeysWithValues: fields))
		}
		owners = NativeEditCommand.setDataLink.contract.kinds
	}
}
