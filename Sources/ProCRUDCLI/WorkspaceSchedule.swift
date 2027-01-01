import ArgumentParser
import Foundation
import ProCRUDCore

struct WorkspaceSchedule: ParsableCommand {
	static let configuration = CommandConfiguration(commandName: "schedule", abstract: "List scheduled and excluded Calendar occurrences, including disabled schedules. Never runs actions.")
	@Argument(help: "Native workspace root.") var input: String
	@Option(help: "First Unix second, inclusive.") var from: Int64
	@Option(help: "Last Unix second, inclusive.") var through: Int64
	@Option(help: "Calendar time zone identifier. Defaults to this computer's current zone.") var timeZone: String = TimeZone.current.identifier

	func run() throws {
		let snapshot = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: input))
		let calendars = snapshot.streams.filter { $0.identity.kind == "Calendar" && $0.identity.scope == .shared }
		guard calendars.count == 1, let stream = calendars.first else { throw ValidationError("Expected one shared Calendar.") }
		try print(prettyJSON(NativeCalendarSchedule(stream: stream, from: from, through: through, timeZone: timeZone)))
	}
}
