import CoreFoundation
import Darwin
import Foundation

/// A single CFPreferences domain update covers both map keys. Journal
/// before publishing so a retry can distinguish a completed update from
/// a stale manifest without assigning anything to a workspace.
struct NativeDeviceMappingStore {
	typealias State = NativeDeviceMappings.State
	let support: URL
	var read: () throws -> State
	var write: (State, State) throws -> Void
	var requireClosed: () throws -> Void

	static func local() throws -> Self {
		let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
		return .init(support: directory.resolvingSymlinksInPath(), read: preferences, write: publish, requireClosed: NativeLocalWorkspaceWriter.requireStoppedWriters)
	}

	private static let domain = "com.renewedvision.propresenter"
	private static let midi = "midiMapping-v2"
	private static let dmx = "dmxBaseAddress"

	private static func synchronize() throws {
		guard CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
			throw NativeEditIssue(.unavailableStore, "Cannot synchronize ProPresenter device mappings for this Mac user.")
		}
	}

	private static func preferences() throws -> State {
		try synchronize()
		let keys = [midi, dmx] as CFArray
		guard let data = CFPreferencesCopyMultiple(keys, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] else {
			throw NativeEditIssue(.unavailableStore, "Cannot read ProPresenter device mappings.")
		}
		var result = State()
		if let value = data[midi] {
			guard let bytes = value as? Data, let map = try? JSONDecoder().decode([String: Int].self, from: bytes) else {
				throw NativeEditIssue(.unclassified, "Unrecognized MIDI mapping format.")
			}
			result.midiMapping = map
		}
		if let value = data[dmx] {
			guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let address = value as? Int else {
				throw NativeEditIssue(.unclassified, "Unrecognized DMX base address.")
			}
			result.dmxBaseAddress = address
		}
		return result
	}

	private static func publish(_ old: State, _ desired: State) throws {
		var set: [String: Any] = [:], remove = [String]()
		if old.midiMapping != desired.midiMapping {
			if let map = desired.midiMapping {
				let encoder = JSONEncoder()
				encoder.outputFormatting = [.sortedKeys]
				set[midi] = try encoder.encode(map)
			} else {
				remove.append(midi)
			}
		}
		if old.dmxBaseAddress != desired.dmxBaseAddress {
			if let address = desired.dmxBaseAddress {
				set[dmx] = address
			} else {
				remove.append(dmx)
			}
		}
		CFPreferencesSetMultiple(set as CFDictionary, remove as CFArray, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
		try synchronize()
	}
}

public extension NativeDeviceMappings {
	static func inspect() throws -> Inspection {
		try .init(NativeDeviceMappingStore.local().read())
	}

	func run(dryRun: Bool = false) throws -> Result {
		try run(store: NativeDeviceMappingStore.local(), dryRun: dryRun)
	}
}

extension NativeDeviceMappings {
	private struct Intent: Codable {
		let fingerprint: String
		let before: State
		let after: State
	}

	func run(store: NativeDeviceMappingStore, dryRun: Bool = false) throws -> Result {
		try validate()
		try store.requireClosed()
		let directory = store.support.appendingPathComponent("pro-crud/device-mappings-v1", isDirectory: true)
		if dryRun {
			return try process(store: store, directory: directory, dryRun: true)
		}
		try NativeFilePublication.makeDirectory(directory, under: store.support)
		let descriptor = open(directory.appendingPathComponent("lock").path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
		guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
		defer { close(descriptor) }
		return try process(store: store, directory: directory, dryRun: false)
	}

	private func process(store: NativeDeviceMappingStore, directory: URL, dryRun: Bool) throws -> Result {
		let manager = FileManager.default
		let intentURL = directory.appendingPathComponent(batchID.uuidString + ".json")
		let completed = directory.appendingPathComponent(batchID.uuidString + ".committed")
		let fingerprint = try NativeWorkspaceManagement.digest(self)
		let stored = manager.fileExists(atPath: intentURL.path)
		let done = manager.fileExists(atPath: completed.path)
		let current = try store.read()
		let before: State
		let after: State
		let changes: [Change]
		if stored {
			let intent = try JSONDecoder().decode(Intent.self, from: Data(contentsOf: intentURL))
			guard intent.fingerprint == fingerprint else { throw NativeWriteError.operationCollision(batchID) }
			before = intent.before
			(after, changes) = try prepare(before)
			guard after == intent.after else { throw NativeWriteError.operationCollision(batchID) }
		} else {
			before = current
			(after, changes) = try prepare(current)
		}
		if done {
			guard stored, try Data(contentsOf: completed) == Data(fingerprint.utf8) else { throw NativeWriteError.operationCollision(batchID) }
		} else {
			guard current == before || current == after else { throw NativeEditIssue(.conflict, "The interrupted mapping edit no longer matches the current Mac preferences.") }
			if !dryRun {
				if !stored {
					let intent = Intent(fingerprint: fingerprint, before: before, after: after)
					try NativeFilePublication.publish(JSONEncoder().encode(intent), to: intentURL)
				}
				try store.requireClosed()
				guard try store.read() == current else { throw NativeEditIssue(.conflict, "Mac device mappings changed before publication.") }
				if current != after {
					try store.write(current, after)
				}
				guard try store.read() == after else { throw NativeEditIssue(.conflict, "Mac device mappings failed readback.") }
				try NativeFilePublication.publish(Data(fingerprint.utf8), to: completed)
			}
		}
		let replay = done || (stored && current == after)
		return try .init(batchID: batchID, before: .init(before), after: .init(after), replayed: replay, dryRun: dryRun, changed:!replay && current != after, changes: changes)
	}
}
