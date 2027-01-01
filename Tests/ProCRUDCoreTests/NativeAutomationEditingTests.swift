import Foundation
import Loro
import ProPresenterProto
import Testing
@testable import ProCRUDCore

extension NativeEditingFixture {
	static let automationIDs = [
		"Calendar": "1B094386-B67D-5762-ABB0-BCADB5FB9E95",
		"ClearGroups": "58276A2A-BDE7-54E3-9448-3D16E51AD452",
		"Props": "5FF6B679-445B-5BA8-A6E2-E4CDE809A7A2",
		"CommunicationDevices": "60F5D89E-41ED-5F1B-AB60-B5BCF364DA65",
		"Timers": "A2C63259-C4FB-5887-81D0-01C1147479F1",
		"Macros": "DEEDC043-67CD-5656-88C2-0060B6789D2A",
		"KeyMappings": "E17451E8-5D76-5DFC-92ED-166F636DAC6D",
		"Labels": "EB77154D-C707-5ECD-8886-856634339D58",
	]
	static func control(_ kind: String, _ prefix: String = "controls", scope: NativeWorkspaceStream.Scope = .shared) throws -> NativeWorkspaceStream {
		let id = try #require(automationIDs[kind].flatMap(UUID.init(uuidString:)))
		return try history(prefix + "-" + kind + (scope == .client ? "-client" : ""), kind: kind, id: id, scope: scope)
	}

	static func controlStreams(_ prefix: String = "controls") throws -> [NativeWorkspaceStream] {
		try automationIDs.keys.sorted().map { try control($0, prefix) } + ["CommunicationDevices", "Timers"].map { try control($0, prefix, scope: .client) }
	}
}

@Suite("Native automation and reusable controls")
struct NativeAutomationEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Operation = NativePresentationOperation
	typealias Value = NativeWorkspaceValue
	let zone = "America/Los_Angeles"
	let start: Int64 = 2_219_421_600
	let day: Int64 = 86400

	@Test func tenScopedStreamsReproduceAuthoringAndAcceptContinuedNativeEdits() throws {
		let initial = try Fixture.controlStreams("controls-before")
		let batch = try Fixture.manifest("controls")
		try #require(batch.issues.isEmpty)
		try Fixture.withStore(initial) { store in
			let committed = try store.apply(batch)
			#expect(committed.count == 10)
			let snapshot = try store.read()
			let refs = try NativeWorkspaceReferences(snapshot: snapshot)
			#expect(refs.uninspected.isEmpty)
			#expect(refs.links.filter { $0.resolution == .unresolved || $0.resolution == .ambiguous }.isEmpty)
			for expected in try Fixture.controlStreams() {
				let actual = try #require(snapshot.streams.first { $0.identity.key == expected.identity.key })
				#expect(try actual.decodedValue().ignoringRTFWriterVersion == expected.decodedValue().ignoringRTFWriterVersion)
				try actual.protobufProjection().requireComplete()
			}
			let shortcuts = try Fixture.manifest("shortcuts")
			_ = try store.apply(shortcuts)
			let final = try store.read()
			for kind in ["KeyMappings", "CommunicationDevices"] {
				let prior = try Fixture.control(kind, "controls-native")
				let stream = try #require(final.streams.first { $0.identity.key == prior.identity.key })
				#expect(try stream.decodedValue() == prior.decodedValue())
				#expect(try stream.protobufProjection().protobuf == prior.protobufProjection().protobuf)
			}
			let props = try Fixture.control("Props", "controls-native")
			let path = "/root/prop_collections/@4370B0B2-5639-5444-B008-CF1E88BE63DE/cues"
			let selected = try NativeDocumentTraversal.resolve(path, in: props.verifiedDocument(), identity: props.identity)
			let wrapper = try #require(selected.value?.array(at: path).first)
			var encoder = try NativeProtobufEncoder(schema: .nativeWorkspace())
			let cue = try Rv_Data_Cue(serializedBytes: encoder.encode(wrapper, message: "rv.data.Cue", path: path))
			let prop = try #require(cue.actions.first?.slide.prop)
			let action = try #require(cue.actions.first)
			let stored = try NativeDocumentTraversal.resolve(path + "/@\(cue.uuid.string)/actions/@\(action.uuid.string)/ActionTypeData/slide/Slide/prop", in: props.verifiedDocument(), identity: props.identity)
			let attributes = try #require(stored.value).object(at: path)
			#expect(attributes["auto_clear_enabled"] == .boolean(true))
			#expect(attributes["auto_clear_duration"] == .number(10))
			#expect(prop.baseSlide.elements.count == 2)
			let renamed = try Fixture.control("Macros", "controls-native")
			let location = "/root/macro_collections/@32A493ED-E455-58BF-BB4C-80EFB872C528/macros"
			let collection = try NativeDocumentTraversal.resolve(location, in: renamed.verifiedDocument(), identity: renamed.identity)
			let macros = try #require(collection.value).array(at: location).map { try Rv_Data_MacrosDocument.Macro(serializedBytes: encoder.encode($0, message: "rv.data.MacrosDocument.Macro", path: location)) }
			#expect(macros.map(\.name) == ["Studio Reset", "Studio Clock Native"])
			#expect(macros[1].actions[1].delayTime == 2)
			#expect(macros[0].actions.last?.isEnabled == false)
		}
	}

	@Test func shortcutUpdatesByIdentityAfterRenamePreserveUnchangedBindingsAndSupportRemoval() throws {
		let bindings = try Fixture.control("KeyMappings", "controls-native")
		let definitions = try Fixture.control("Macros", "controls-native")
		let snapshot = try Fixture.snapshot([bindings, definitions, Fixture.control("ClearGroups"), Fixture.control("Props")])
		let stream = bindings.identity.documentID
		let macro = try #require(UUID(uuidString: "166E4565-8335-524C-93FB-53FE7A8747C9"))
		func mapping(_ keyboard: NativeEditValue?, _ midi: NativeEditValue?) -> Operation {
			.init(documentID: stream, edit: .automation(.shortcut(target: .macro(macro), keyboard: keyboard, midi: midi)))
		}
		let midi: NativeEditValue = .object(["channel": .integer(1), "pitch": .integer(43), "velocity": .integer(65)])
		let key: NativeEditValue = .object(["key_equivalent": .string("w"), "key_equivalent_modifier_flags": .array([.integer(3), .integer(2), .integer(1)])])
		let edits = [mapping(nil, midi), mapping(key, nil)]
		let patches = try NativeLocalWorkspaceWriter.prepare(edits, in: snapshot)
		#expect(patches.count == 1)
		let result = patches.reduce(snapshot) { $0.replacing($1) }
		func shortcuts(_ snapshot: NativeWorkspaceSnapshot) throws -> [Rv_Data_KeyMapping] {
			let stored = try #require(snapshot.streams.first { $0.identity.key == bindings.identity.key })
			return try Rv_Data_KeyMappingDocument(serializedBytes: stored.protobufProjection().protobuf).keymappings
		}
		let keys = try shortcuts(result)
		#expect(keys.count == 4)
		let clock = try #require(keys.first(where: { $0.macroIdentifier.parameterUuid.string == macro.uuidString }))
		#expect(clock.macroIdentifier.parameterName == "Studio Clock Native")
		#expect(clock.keyboard.keyEquivalent == "w")
		#expect(clock.midi.velocity == 65 && clock.midi.pitch == 43)
		#expect(try NativeLocalWorkspaceWriter.prepare(edits, in: result).isEmpty)
		let remove = Operation(documentID: stream, edit: .automation(.removeShortcut(.macro(macro))))
		let aliasBindings = try Fixture.control("KeyMappings", "reassigned")
		let aliases = try Fixture.snapshot([aliasBindings, definitions, Fixture.control("ClearGroups"), Fixture.control("Props")])
		#expect(try shortcuts(aliases).filter { $0.macroIdentifier.parameterUuid.string == macro.uuidString }.count == 2)
		#expect(try NativeLocalWorkspaceWriter.prepare([mapping(key, nil)], in: aliases).isEmpty)
		let cleaned = try NativeLocalWorkspaceWriter.prepare([remove], in: aliases).reduce(aliases) { $0.replacing($1) }
		#expect(try shortcuts(cleaned).filter { $0.macroIdentifier.parameterUuid.string == macro.uuidString }.isEmpty)
		let rename = Operation(documentID: definitions.identity.documentID, edit: .field(.set(path: "/root/macro_collections/@32A493ED-E455-58BF-BB4C-80EFB872C528/macros/@\(macro)/name", value: .string("Studio Clock Continued"))))
		let renamed = try NativeLocalWorkspaceWriter.prepare([rename], in: result).reduce(result) { $0.replacing($1) }
		let continued = try #require(try shortcuts(renamed).first(where: { $0.macroIdentifier.parameterUuid.string == macro.uuidString }))
		#expect(continued.macroIdentifier.parameterName == "Studio Clock Continued")
		#expect(continued.keyboard == clock.keyboard && continued.midi == clock.midi)
		let removed = try NativeLocalWorkspaceWriter.prepare([remove], in: result).reduce(result) { $0.replacing($1) }
		#expect(try shortcuts(removed).count == 3)
		#expect(try NativeLocalWorkspaceWriter.prepare([remove], in: removed).isEmpty)
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([mapping(.object(["key_equivalent": .string("XX")]), nil)], in: snapshot) }
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([mapping(nil, .object(["channel": .integer(1), "pitch": .integer(128), "velocity": .integer(25)]))], in: snapshot) }
	}

	@Test func recurringEventSplitMatchesNativeSingleAndFutureEvents() throws {
		let batch = try Fixture.manifest("split-calendar")
		let original = try Fixture.control("Calendar")
		let snapshot = try Fixture.snapshot([original, Fixture.control("Macros")])
		let expected = try Fixture.control("Calendar", "controls-native")
		let schedule = try NativeCalendarSchedule(stream: original, from: start, through: start + 35 * day, timeZone: zone)
		#expect(!schedule.active)
		#expect(schedule.occurrences.filter { !$0.excluded }.map { ($0.seconds - start) / day } == [0, 2, 9, 14, 16, 21])
		let preparation = try NativeBatchPreparation(batch: batch, snapshot: snapshot, collectIssues: true)
		try #require(preparation.issues.isEmpty)
		try #require(preparation.patches.count == 1)
		let actual = try #require(preparation.patches[0].stream(replacing: original))
		func events(_ stream: NativeWorkspaceStream) throws -> [Value] {
			try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root").required("events", at: "/root").array(at: "/root/events")
		}
		func firstAction(_ event: Value) throws -> UUID {
			try #require(event.object(at: "/event").required("actions", at: "/event").array(at: "/actions").first?.nativeID)
		}
		let result = try events(actual)
		let control = try events(expected)
		try #require(result.count == 3 && control.count == 3)
		let ids = try result.map(firstAction)
		#expect(Set(ids).count == 3)
		var comparison = try NativeIdentityCopy(namespace: UUID())
		for index in [1, 2] {
			#expect(preparation.outcomes[(index - 1) * 2].remapped[ids[0].uuidString] == ids[index])
			try comparison.bind([ids[index].uuidString: firstAction(control[index])])
		}
		#expect(try result.map { try comparison.remap($0, type: "rv.data.Calendar.Event") } == control)
		let refreshed = try NativeCalendarSchedule(stream: actual, from: start, through: start + 35 * day, timeZone: zone)
		#expect(refreshed.occurrences.filter { !$0.excluded }.map(\.seconds) == schedule.occurrences.filter { !$0.excluded }.map(\.seconds))
		let id = try #require(schedule.occurrences.first?.event)
		func operation(_ seconds: Int64, _ edit: NativeOccurrenceEdit) -> Operation {
			.init(documentID: original.identity.documentID, edit: .automation(.occurrence(event: id, seconds: seconds, timeZone: zone, edit: edit)))
		}
		let changeKey = Operation(documentID: original.identity.documentID, edit: .field(.set(path: "/root/events/@\(id)/recurrence_excluded_dates_v2/=\(start + 7 * day)/seconds", value: .integer(start))))
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([changeKey], in: snapshot) }
		let restore = operation(start + 7 * day, .restore)
		let restored = try NativeLocalWorkspaceWriter.prepare([restore], in: snapshot).reduce(snapshot) { $0.replacing($1) }
		#expect(try NativeLocalWorkspaceWriter.prepare([restore], in: restored).isEmpty)
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([operation(start + day, .exclude)], in: snapshot) }
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([operation(start + 7 * day, .detach(event: UUID(), includeFuture: false))], in: snapshot) }
		let end = operation(start + 2 * day, .endBefore)
		let earlier = try NativeLocalWorkspaceWriter.prepare([end], in: snapshot).reduce(snapshot) { $0.replacing($1) }
		let range = try NativeCalendarSchedule(stream: earlier.streams[0], from: start, through: start + 35 * day, timeZone: zone)
		#expect(range.occurrences.map(\.seconds) == [start])
	}
}

extension NativeAutomationEditingTests {
	@Test func weekdayRecurrenceUsesCivilTimeAcrossSpringForward() throws {
		let formatter = ISO8601DateFormatter()
		func seconds(_ string: String) throws -> Int64 {
			try Int64(#require(formatter.date(from: string)).timeIntervalSince1970)
		}
		let before = try seconds("2026-03-01T11:00:00-08:00")
		let after = try seconds("2026-03-08T11:00:00-07:00")
		let value: Value = .map([
			"uuid": .string(UUID().uuidString), "name": .string("Sunday"), "date": .map(["seconds": .integer(before), "nanos": .integer(0)]),
			"recurrence_days": .list([.integer(1)]), "recurrence_excluded_dates_v2": .map([:]), "actions": .list([]),
		])
		let stream = try Fixture.intrinsic("Calendar", ["active": .boolean(false), "events": .list([value])])
		let schedule = try NativeCalendarSchedule(stream: stream, from: before, through: after, timeZone: zone)
		#expect(schedule.occurrences.map(\.seconds) == [before, after])
		#expect(after - before == 7 * day - 3600)
		#expect(throws: NativeSemanticError.self) { try NativeCalendarSchedule(stream: stream, from: Int64.min, through: Int64.max, timeZone: zone) }
		let limited = try NativeCalendarSchedule(stream: stream, from: after, through: after, timeZone: zone)
		#expect(limited.occurrences.map(\.seconds) == [after])
		#expect(throws: NativeSemanticError.self) { try NativeCalendarSchedule(stream: stream, from: before, through: after, timeZone: "Test/NotAZone") }
	}

	@Test func groupHotKeyUsesNativeLetterCodeAndIsIndependentOfKeyMappings() throws {
		let id = UUID()
		let groups = try Fixture.intrinsic("Groups", ["groups": .list([.map(["uuid": .string(id.uuidString), "name": .string("Bridge"), "hotKey": .map(["code": .integer(0)])])])])
		let snapshot = try Fixture.snapshot([groups, Fixture.control("KeyMappings")])
		let path = "/root/groups/@\(id)"
		func hotKey(_ letter: String?) -> Operation {
			.init(documentID: groups.identity.documentID, edit: .automation(.hotKey(path: path, letter: letter)))
		}
		let edits = try NativeLocalWorkspaceWriter.prepare([hotKey("k")], in: snapshot)
		#expect(edits.count == 1)
		let changed = edits.reduce(snapshot) { $0.replacing($1) }
		let value = try NativeDocumentTraversal.resolve(path + "/hotKey/code", in: changed.streams[0].verifiedDocument(), identity: groups.identity)
		#expect(value.value == .integer(11))
		let reset = try NativeLocalWorkspaceWriter.prepare([hotKey(nil)], in: changed).reduce(changed) { $0.replacing($1) }
		#expect(try reset.streams[0].decodedValue() == groups.decodedValue())
		#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([hotKey("!")], in: snapshot) }
	}
}
