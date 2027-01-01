import Foundation

/// The Devices pane's mapping popovers belong to the Mac user account.
/// Neither preference lives in the CommunicationDevices or KeyMappings streams.
public struct NativeDeviceMappings: Sendable, Codable {
	public enum Command: String, Codable, CaseIterable, Sendable {
		case note = "set-midi-note"
		case fill = "fill-midi-map"
		case sections = "fill-midi-sections"
		case clear = "reset-midi-map"
		case dmx = "set-dmx-base"
		case resetDMX = "reset-dmx-base"

		public var required: [String] {
			switch self {
			case .note: ["command", "note"]
			case .fill: ["note"]
			case .dmx: ["address"]
			default: []
			}
		}
	}

	public struct Operation: Sendable, Codable {
		public let op: Command
		public let command: String?
		public let note: Int?
		public let address: Int?
		public init(_ op: Command, command: String? = nil, note: Int? = nil, address: Int? = nil) {
			self.op = op
			self.command = command
			self.note = note
			self.address = address
		}
	}

	public struct State: Codable, Equatable, Sendable {
		public var midiMapping: [String: Int]?
		public var dmxBaseAddress: Int?

		public init(midiMapping: [String: Int]? = nil, dmxBaseAddress: Int? = nil) {
			self.midiMapping = midiMapping
			self.dmxBaseAddress = dmxBaseAddress
		}

		public var revision: String {
			get throws { try NativeWorkspaceManagement.digest(self) }
		}

		public var notes: [String: Int] {
			midiMapping ?? NativeDeviceMappings.defaults
		}

		public var baseAddress: Int {
			dmxBaseAddress ?? 1
		}
	}

	public struct Inspection: Encodable, Sendable {
		public let scope = "current-mac-user"
		public let revision: String
		public let notes: [String: Int]
		public let dmxBaseAddress: Int
		public let storedMIDI: Bool
		public let storedDMX: Bool

		init(_ state: State) throws {
			revision = try state.revision
			notes = state.notes
			dmxBaseAddress = state.baseAddress
			storedMIDI = state.midiMapping != nil
			storedDMX = state.dmxBaseAddress != nil
		}
	}

	public struct Result: Encodable, Sendable {
		public let batchID: UUID
		public let before: Inspection
		public let after: Inspection
		public let replayed: Bool
		public let dryRun: Bool
		public let changed: Bool
		public let changes: [Change]
	}

	public struct Change: Encodable, Sendable {
		public let operation: Int
		public let changes: [NativeEditChange]
	}

	/// Auto Fill uses the protocol's original order. Section fill instead
	/// walks the controls in display order, including the hidden logo note.
	static let sections = [
		["all", "slide", "background", "announcements", "props", "messages", "audio", "bailToLogo"].map { "clearCommands._" + $0 },
		["goToBeginning", "playOrPause", "play", "pause"].map { "videoControls._" + $0 },
		["nextPlaylistItem", "previousPlaylistItem", "nextSlide", "previousSlide", "startTimeline", "stopTimeline", "rewindTimeline"].map { "presentationActions._" + $0 },
		["selectPlaylist", "selectPlaylistItem", "triggerSlide", "selectMediaPlaylist", "triggerMedia", "selectAudioPlaylist", "triggerAudio", "selectPropCollection", "togglePropOnOrOff", "selectMacroCollection", "triggerMacro", "startTimer", "stopTimer", "resetTimer"].map { "selectByIndex._" + $0 },
	]

	public static let defaults: [String: Int] = {
		let order = [[0, 1, 2, 30, 3, 28, 4, 5], [6, 7, 8, 9], [10, 11, 12, 13, 14, 15, 16], [17, 18, 19, 20, 21, 22, 23, 32, 24, 31, 29, 25, 26, 27]]
		return Dictionary(uniqueKeysWithValues: zip(sections.joined(), order.joined()))
	}()

	public let version: Int
	public let batchID: UUID
	public let revision: String
	public let operations: [Operation]

	public init(batchID: UUID, revision: String, operations: [Operation]) {
		version = 1
		self.batchID = batchID
		self.revision = revision
		self.operations = operations
	}

	public init(data: Data) throws {
		let decoder = JSONDecoder()
		let keys = try decoder.decode([String: NativeEditValue].self, from: data)
		guard Set(keys.keys) == ["version", "batchID", "revision", "operations"], case let .array(steps) = keys["operations"] else { throw NativeWriteError.invalidBatch }
		self = try decoder.decode(Self.self, from: data)
		for (i, pair) in zip(steps, operations).enumerated() {
			guard case let .object(fields) = pair.0, Set(fields.keys) == Set(["op"] + pair.1.op.required) else {
				throw NativeEditIssue(.manifest, "Expected op and the fields for \(pair.1.op.rawValue).", operation: i)
			}
		}
		try validate()
	}

	func validate() throws {
		guard version == 1, revision.count == 64, revision.allSatisfy(\.isHexDigit),!operations.isEmpty else { throw NativeWriteError.invalidBatch }
		for (index, step) in operations.enumerated() {
			guard (step.op == .note) == (step.command != nil), (step.op == .note || step.op == .fill) == (step.note != nil), (step.op == .dmx) == (step.address != nil) else {
				throw NativeEditIssue(.manifest, "Missing or extraneous mapping argument.", operation: index)
			}
			if let command = step.command, Self.defaults[command] == nil {
				throw NativeEditIssue(.manifest, "Choose a MIDI command from device-mappings.", operation: index)
			}
			if let value = step.note,!(0 ... 127).contains(value) {
				throw NativeEditIssue(.manifest, "MIDI notes range from 0 through 127.", operation: index)
			}
			if let value = step.address,!(1 ... 495).contains(value) {
				throw NativeEditIssue(.manifest, "DMX base addresses range from 1 through 495.", operation: index)
			}
		}
	}

	func prepare(_ initial: State) throws -> (State, [Change]) {
		try validate()
		guard try initial.revision == revision else { throw NativeEditIssue(.conflict, "Mac device mappings have changed. Read their current revision and review the changes.") }
		var state = initial, changes = [Change]()
		for (i, step) in operations.enumerated() {
			let existing = state
			var notes = existing.notes
			switch step.op {
			case .note:
				guard let command = step.command, let note = step.note else { throw NativeWriteError.invalidBatch }
				notes[command] = note
				state.midiMapping = notes
			case .fill, .sections:
				for group in Self.sections {
					guard let start = step.note ?? group.first.flatMap({ notes[$0] }) else { throw NativeEditIssue(.invalidTarget, "Section has no starting MIDI note.", operation: i) }
					for (n, command) in group.enumerated() {
						guard let offset = step.op == .fill ? Self.defaults[command] : n, (0 ... 127).contains(start), offset <= 127 - start else { throw NativeEditIssue(.manifest, "The last note in the range would exceed 127.", operation: i) }
						notes[command] = start + offset
					}
				}
				state.midiMapping = notes
			case .clear:
				guard Set(notes.keys).isSubset(of: Self.defaults.keys) else { throw NativeEditIssue(.unclassified, "Cannot reset an unrecognized MIDI command.", operation: i) }
				state.midiMapping = nil
			case .dmx: state.dmxBaseAddress = step.address
			case .resetDMX: state.dmxBaseAddress = nil
			}
			changes.append(.init(operation: i, changes: Self.diff(existing, state)))
		}
		return (state, changes)
	}

	private static func diff(_ before: State, _ after: State) -> [NativeEditChange] {
		var result: [NativeEditChange] = []
		func record(_ key: String, _ left: Int?, _ right: Int?) {
			guard left != right else { return }
			result.append(.init(path: key, before: left.map { .integer(Int64($0)) }, after: right.map { .integer(Int64($0)) }))
		}
		for key in Set(before.notes.keys).union(after.notes.keys).sorted() {
			record("/notes/" + key, before.notes[key], after.notes[key])
		}
		if (before.midiMapping == nil) != (after.midiMapping == nil) {
			result.append(.init(path: "/storedMIDI", before: .boolean(before.midiMapping != nil), after: .boolean(after.midiMapping != nil)))
		}
		record("/dmxBaseAddress", before.dmxBaseAddress, after.dmxBaseAddress)
		return result
	}
}
