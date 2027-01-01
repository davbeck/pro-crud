import Foundation
import Loro

public enum NativeOccurrenceEdit: Codable, Sendable, Equatable {
	case exclude
	case restore
	case endBefore
	case detach(event: UUID, includeFuture: Bool)
}

/// Resolve recurring weekdays in the same civil time zone used for editing.
/// Native calendars store the instant as seconds, without a time zone.
public struct NativeCalendarSchedule: Encodable, Sendable {
	public struct Occurrence: Encodable, Sendable {
		public let event: UUID
		public let name: String
		public let seconds: Int64
		public let excluded: Bool
		public let actions: [UUID]
	}

	public let stream: UUID
	public let active: Bool
	public let timeZone: String
	public let occurrences: [Occurrence]

	public init(stream: NativeWorkspaceStream, from: Int64, through: Int64, timeZone: String) throws {
		guard stream.identity.kind == "Calendar", stream.identity.scope == .shared, through >= from else {
			throw NativeSemanticError.invalidValue(path: "/calendar", expected: "shared Calendar and an ordered range of Unix seconds")
		}
		// Timestamps must represent Gregorian dates, even when an unbounded
		// schedule has no occurrences inside the requested range.
		try NativeEvent.validate(from)
		try NativeEvent.validate(through)
		let calendar = try NativeEvent.calendar(timeZone)
		self.stream = stream.identity.documentID
		self.timeZone = timeZone
		let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
		active = root["active"] == .boolean(true)
		var result: [Occurrence] = []
		for value in try root.required("events", at: "/root").array(at: "/root/events") {
			let event = try NativeEvent(value)
			let fields = event.fields
			let name = try fields.required("name", at: "/event").text(at: "/name")
			let actions = try fields.optional("actions")?.array(at: "/event/actions").compactMap(\.nativeID) ?? []
			for time in try event.occurrences(from: from, through: through, calendar: calendar) {
				result.append(.init(event: event.id, name: name, seconds: time, excluded: event.excluded[String(time)] != nil, actions: actions))
			}
		}
		occurrences = result.sorted { $0.seconds < $1.seconds }
	}
}

private struct NativeEvent {
	typealias Value = NativeWorkspaceValue
	let id: UUID
	let start: Int64
	let limit: Int64?
	let days: Set<Int>
	let fields: [String: Value]
	let excluded: [String: Value]
	static let exclusions = "recurrence_excluded_dates_v2"

	init(_ value: Value) throws {
		let path = "/root/events"
		let fields = try value.object(at: path)
		self.fields = fields
		id = try fields.required("uuid", at: path).uuid(at: path)
		func seconds(_ value: Value) throws -> Int64 {
			guard case let .integer(number) = try value.object(at: path).required("seconds", at: path) else { throw NativeSemanticError.invalidValue(path: path, expected: "timestamp seconds") }
			try Self.validate(number)
			return number
		}
		start = try seconds(fields.required("date", at: path))
		limit = try fields.optional("recurrence_limit_date").map(seconds)
		let list = try fields.optional("recurrence_days")?.array(at: path) ?? []
		days = try Set(list.map { try $0.int(at: path) })
		guard days.isSubset(of: Set(1 ... 7)) else { throw NativeSemanticError.invalidValue(path: path, expected: "Sunday = 1 through Saturday = 7") }
		excluded = try fields.optional(Self.exclusions)?.object(at: path) ?? [:]
		for (key, entry) in excluded {
			guard let number = Int64(key), try entry.object(at: path).optional("seconds").map({ $0 == .integer(number) }) != false else {
				throw NativeSemanticError.invalidValue(path: path, expected: "matching exclusion timestamp and key")
			}
		}
	}

	static func validate(_ seconds: Int64) throws {
		guard (-62_135_596_800 ... 253_402_300_799).contains(seconds) else { throw NativeSemanticError.invalidValue(path: "/date", expected: "a Gregorian timestamp in years 1 to 9999") }
	}

	static func calendar(_ zone: String) throws -> Calendar {
		guard let zone = TimeZone(identifier: zone) else { throw NativeSemanticError.invalidValue(path: "/timeZone", expected: "a time zone identifier") }
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = zone
		return calendar
	}

	func occurrences(from: Int64, through: Int64, calendar: Calendar) throws -> [Int64] {
		let lower = max(from, start)
		let upper = min(through, limit ?? through)
		guard lower <= upper else { return [] }
		if days.isEmpty {
			return lower == start ? [start] : []
		}
		func date(_ time: Int64) -> Date {
			Date(timeIntervalSince1970: Double(time))
		}
		let beginning = date(start)
		func distance(_ seconds: Int64) throws -> Int {
			guard let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: beginning), to: calendar.startOfDay(for: date(seconds))).day else {
				throw NativeSemanticError.invalidValue(path: "/date", expected: "calendar date")
			}
			return days
		}
		let first = try distance(lower), last = try distance(upper)
		guard first <= last else { return [] }
		var times: [Int64] = []
		for offset in first ... last {
			guard let day = calendar.date(byAdding: .day, value: offset, to: beginning), let time = Int64(exactly: day.timeIntervalSince1970) else {
				throw NativeSemanticError.invalidValue(path: "/date", expected: "valid occurrence")
			}
			if time >= lower, time <= upper, days.contains(calendar.component(.weekday, from: day)) {
				times.append(time)
			}
		}
		return times
	}

	static func stamp(_ seconds: Int64) -> Value {
		.map(["seconds": .integer(seconds), "nanos": .integer(0)])
	}
}

extension NativeObjectEditor {
	func calendar(event id: UUID, at seconds: Int64, timeZone: String, edit: NativeOccurrenceEdit) throws -> NativeIdentityCopy? {
		let path = "/root/events/@" + id.uuidString
		let type = "rv.data.Calendar.Event"
		let node = try resolve(path, as: type)
		guard identity.kind == "Calendar", let value = node.value, let map = try node.slot(in: document).map else { throw NativeWriteError.invalidBatch }
		let event = try NativeEvent(value)
		guard !event.days.isEmpty, try !event.occurrences(from: seconds, through: seconds, calendar: NativeEvent.calendar(timeZone)).isEmpty else {
			throw NativeSemanticError.invalidValue(path: "/seconds", expected: "a scheduled occurrence of this repeating event")
		}
		let excluded = try NativeContainerAccess.map(map, keys: [NativeEvent.exclusions])
		let key = String(seconds)
		func exclude() throws {
			if event.excluded[key] == nil {
				try excluded.insert(key: key, v: NativeContainerAccess.atomic(NativeEvent.stamp(seconds)))
			}
		}
		func finish() throws {
			// 22.2 ends the earlier series an hour before the selected start.
			let (end, overflow) = seconds.subtractingReportingOverflow(3600)
			guard !overflow, end >= event.start else { throw NativeSemanticError.invalidValue(path: "/seconds", expected: "a later occurrence. Edit the series itself at its first occurrence.") }
			try map.insert(key: "recurrence_limit_date", v: NativeContainerAccess.atomic(NativeEvent.stamp(end)))
			for name in event.excluded.keys where (Int64(name) ?? 0) >= seconds {
				try excluded.delete(key: name)
			}
		}
		switch edit {
		case .exclude: try exclude()
		case .restore:
			if event.excluded[key] != nil {
				try excluded.delete(key: key)
			}
		case .endBefore: try finish()
		case let .detach(newID, future):
			guard event.excluded[key] == nil else { throw NativeSemanticError.invalidValue(path: path, expected: "restore the excluded occurrence before editing it") }
			var fields = event.fields
			fields["date"] = NativeEvent.stamp(seconds)
			if future {
				try finish()
				fields[NativeEvent.exclusions] = .map(event.excluded.filter { (Int64($0.key) ?? 0) >= seconds })
			} else {
				try exclude()
				fields["recurrence_days"] = .list([])
				fields[NativeEvent.exclusions] = .map([:])
				fields["recurrence_limit_date"] = .null
			}
			if case let .list(actions) = fields["actions"] {
				fields["actions"] = try .list(actions.map { try calendarAction($0) })
			}
			let source = Value.map(fields)
			var copy = try NativeIdentityCopy(namespace: newID)
			try copy.collect(source, type: type)
			try copy.assign(id, to: newID)
			try insert(copy.remap(source, type: type), in: resolve("/root/events", as: type), after: nil)
			return copy
		}
		return nil
	}

	/// A new occurrence bound to a macro uses the target's name. The
	/// calendar editor clears the copied action label on this branch.
	private func calendarAction(_ action: Value) throws -> Value {
		var fields = try action.object(at: "/actions")
		if case let .map(data) = fields["ActionTypeData"], case let .map(macro) = data["macro"],
		   case let .map(identifier) = macro["identification"], case let .string(name) = identifier["parameter_name"]
		{
			fields["name"] = .string(name)
			if case var .map(label) = fields["label"] {
				label["text"] = .null
				fields["label"] = .map(label)
			}
		}
		return .map(fields)
	}
}
