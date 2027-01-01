import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Message definitions, placeholders and local values")
struct NativeMessageEditingTests {
	typealias Fixture = NativeEditingFixture
	typealias Op = NativePresentationOperation
	typealias Value = NativeWorkspaceValue

	func id(_ raw: String) throws -> UUID {
		try #require(UUID(uuidString: raw))
	}

	let tokens = "476BF142-605A-4C90-8F8E-336C625511BD"
	let location = "4571005B-090F-4E2C-8D96-9EF220C43335"
	let timer = "F2334FEB-0361-48FA-9F49-1C3115E051D9"
	let clock = "C0641C86-2F60-47CC-BED3-01D9FACD1D34"
	let stream = "E03F32FA-2768-57A0-B38D-F92F98CBE392"

	func sources(_ prefix: String = "native-msg") throws -> [NativeWorkspaceStream] {
		try [Fixture.history(prefix + "-Messages", kind: "Messages", id: id(stream)), Fixture.history(prefix + "-Messages-client", kind: "Messages", id: id(stream), scope: .client), Fixture.control("Timers"), Fixture.control("Timers", scope: .client), Fixture.history("studio-designs", kind: "Theme", id: id("A0CBAB0C-03E9-5181-A86C-7EED97D728C1"), path: "Studio Designs/Theme")]
	}

	func rows(_ snapshot: NativeWorkspaceSnapshot, scope: NativeWorkspaceStream.Scope) throws -> [[String: Value]] {
		let stream = try #require(snapshot.streams.first { $0.identity.kind == "Messages" && $0.identity.scope == scope })
		let root = try stream.decodedValue().object(at: "/").required("root", at: "/").object(at: "/")
		return try root.required("messages", at: "/").array(at: "/").map { try $0.object(at: "/messages") }
	}

	@Test func tokenMapEncodingKeepsReceiptsStableForActionsAndClientSettings() throws {
		let a = try id(location), b = try id(clock), c = try id(timer)
		let message = try id(tokens), document = try id(stream)
		let action = UUID(), batchID = UUID()
		let snapshot = try Fixture.snapshot(sources())
		let values: [UUID: NativeEditValue] = [b: .integer(1), c: .integer(2), a: .integer(3)]
		let encoder = JSONEncoder()
		let encoded = try encoder.encode(NativeMessageTokenValues(values))
		let order = try JSONDecoder().decode([NativeEditValue].self, from: encoded)
		#expect(order == [.string(a.uuidString), .integer(3), .string(b.uuidString), .integer(1), .string(c.uuidString), .integer(2)])
		#expect(try JSONDecoder().decode([UUID: NativeEditValue].self, from: encoded) == values)
		func context(_ client: [UUID: NativeEditValue], _ invocation: [UUID: NativeEditValue]) throws -> Data {
			let spec = NativeActionSpec(kind: .message, target: message, values: invocation)
			let batch = NativeEditBatch(operations: [
				.init(documentID: document, scope: .client, edit: .message(.values(message, client))),
				.init(documentID: action, edit: .action(.add(path: "/actions", action: action, spec: spec, after: nil))),
			], batchID: batchID)
			let request = try #require(try NativeBatchRequest(batch, snapshot: snapshot, cloudID: nil))
			return try request.context([])
		}
		let original = try context(values, values)
		let reordered: [UUID: NativeEditValue] = [a: .integer(3), b: .integer(1), c: .integer(2)]
		#expect(try context(reordered, reordered) == original)
		#expect(try context(values, [a: .string("Changed")]) != original)
		#expect(try context([b: .string("Changed")], values) != original)
	}

	@Test func composesNativeTextClockAndTimerTokensInBothScopes() throws {
		let before = try Fixture.snapshot(sources("natives"))
		let result = try NativeBatchPreparation(batch: Fixture.manifest("message-control"), snapshot: before, collectIssues: true)
		try #require(result.issues.isEmpty, "\(result.issues)")
		#expect(result.patches.count == 2)
		let saved = result.patches.reduce(before) { $0.replacing($1) }
		let control = try Fixture.snapshot(sources())
		for scope: NativeWorkspaceStream.Scope in [.shared, .client] {
			#expect(try rows(saved, scope: scope) == rows(control, scope: scope))
		}
		let index = try NativeWorkspaceReferences(snapshot: saved)
		let links = index.links.filter { $0.targetType == "Message.Token" }
		#expect(links.count == 12)
		#expect(links.allSatisfy { $0.resolution == .resolved && $0.parentID?.uuidString == tokens })
	}

	@Test func duplicateBindsOnlyPlaceholdersAndLocalPromptsToTheNewIDs() throws {
		let manifest = try Fixture.manifest("messages")
		let batch = NativeEditBatch(operations: manifest.operations, batchID: UUID())
		try Fixture.withStore(sources()) { store in
			let receipts = try store.apply(batch)
			#expect(receipts.count == 2)
			let saved = try store.read()
			let messages = try rows(saved, scope: .shared)
			let local = try rows(saved, scope: .client)
			try #require(messages.count == 4 && local.count == 4)
			var ids = Set<UUID>()
			for i in 2 ... 3 {
				let body = try messages[i].required("message_text", at: "/").text(at: "/")
				let placeholders = NativeMessageBody.references(in: body).map(\.id)
				#expect(placeholders.count == 3)
				#expect(ids.isDisjoint(with: placeholders))
				ids.formUnion(placeholders)
				#expect(try messages[i].required("tokens", at: "/").array(at: "/").compactMap(\.nativeID) == placeholders)
				#expect(messages[i]["uuid"] == local[i]["uuid"])
				let fields = try local[i].required("token_values", at: "/").array(at: "/").map { try $0.object(at: "/") }
				#expect(try fields.map { try $0.required("token_id", at: "/").uuid(at: "/") } == Array(placeholders.reversed()))
				let text = try fields.last?.required("TokenValueType", at: "/").tagged(at: "/").value
				#expect(text == .map(["value": .string("Door Two")]))
				#expect(messages[i]["clear_type"] == .integer(i == 2 ? 1 : 2))
			}
			let replay = try store.apply(batch)
			let matched = replay.allSatisfy(\.alreadyApplied)
			#expect(matched)
			let remove = try Fixture.manifest("message-remove")
			_ = try store.apply(.init(operations: remove.operations, batchID: UUID()))
			let after = try store.read()
			#expect(try rows(after, scope: .client) == Array(local.dropLast()))
			#expect(try rows(after, scope: .shared) == Array(messages.dropLast()))
		}
	}

	@Test func localChangesAndPromptResetsLeaveTheTemplateAndDefinitionAlone() throws {
		let initial = try Fixture.snapshot(sources())
		let message = try id(tokens)
		let document = try id(stream)
		let target = try id(location)
		func set(_ value: NativeEditValue) -> Op {
			.init(documentID: document, scope: .client, edit: .message(.values(message, [target: value])))
		}
		#expect(try NativeLocalWorkspaceWriter.prepare([set(.string("Chapel"))], in: initial).isEmpty)
		let patches = try NativeLocalWorkspaceWriter.prepare([set(.string("Lobby")), set(.null)], in: initial)
		#expect(patches.count == 1)
		#expect(patches[0].identity.scope == .client)
		let final = patches.reduce(initial) { $0.replacing($1) }
		let values = try rows(final, scope: .client)[1].required("token_values", at: "/").array(at: "/")
		let prompt = try values.first { try $0.object(at: "/")["token_id"] == .string(location) }
		#expect(try prompt?.object(at: "/")["TokenValueType"] == NativeContentFactory.union("text", .map(["value": .string("")])))
		let before = try rows(initial, scope: .shared)
		#expect(try rows(final, scope: .shared) == before)
	}

	@Test func invalidOrDanglingTokensDoNotPublish() throws {
		let initial = try Fixture.snapshot(sources())
		let message = try id(tokens)
		let target = try id(location)
		let document = try id(stream)
		func change(_ parts: [NativeMessagePart]) -> Op {
			.init(documentID: document, edit: .message(.update(id: message, title: nil, parts: parts, options: .init())))
		}
		let token = NativeMessagePart.text(id: target, name: "Location")
		let invalid: [Op] = [
			change([token, token]), change([.clock(id: target)]), change([.timer(id: UUID(), timer: UUID())]),
			change([.literal(NativeMessageBody.placeholder(UUID()))]),
			.init(documentID: document, scope: .client, edit: .message(.values(message, [UUID(): .string("Wrong token")]))),
			.init(documentID: document, scope: .client, edit: .message(.values(message, [target: .integer(4)]))),
			.init(documentID: document, edit: .field(.set(path: "/root/messages/@" + tokens + "/message_text", value: .string(NativeMessageBody.placeholder(UUID()))))),
		]
		for value in invalid {
			#expect(throws: (any Error).self) { try NativeLocalWorkspaceWriter.prepare([value], in: initial) }
		}
		let raw = target.uuidString + " / " + NativeMessageBody.placeholder(target)
		let replacement = UUID()
		#expect(NativeMessageBody.remap(raw, using: [target: replacement]) == target.uuidString + " / " + NativeMessageBody.placeholder(replacement))
	}
}

extension NativeMessageEditingTests {
	@Test func messageActionSnapshotsPromptsInBodyOrderWithIndependentOverrides() throws {
		let snapshot = try Fixture.snapshot(sources())
		let expected = try JSONDecoder().decode(Value.self, from: Fixture.read("message-action.json"))
		let action = try #require(expected.nativeID)
		let author = try NativeActionAuthor(snapshot: snapshot)
		let target = try id(tokens)
		let created = try author.make(action, spec: .init(kind: .message, target: target))
		#expect(created == expected)
		let prompt = try id(location)
		let override = try author.make(action, spec: .init(kind: .message, target: target, values: [prompt: .string("West Hall")]))
		let body = try override.object(at: "/").required("ActionTypeData", at: "/").tagged(at: "/").value.object(at: "/")
		let content = try body.required("content", at: "/").array(at: "/")
		let token = try content[2].object(at: "/")
		#expect(token["token_id"] == .string(location))
		#expect(token["TokenValueType"] == NativeContentFactory.union("text", .map(["value": .string("West Hall")])))
		#expect(try author.make(action, spec: .init(kind: .message, target: target)) == expected)
		#expect(throws: (any Error).self) { try author.make(action, spec: .init(kind: .message, target: target, values: [:], payload: .object(["content": .array([])]))) }
	}
}

extension NativeMessageEditingTests {
	@Test func preflightReportsTheNativeUnicodeIssueWithoutRewritingText() throws {
		let initial = try Fixture.snapshot(sources())
		let doc = try id(stream)
		let cases = [("🚪 ", "", true), ("🚪 ", ".", true), ("🚪 ", "...", false), ("e\u{301} ", "", true), ("é ", "", false), ("test ", " 🚪", false)]
		for (prefix, suffix, risk) in cases {
			let token = UUID()
			let parts: [NativeMessagePart] = [.literal(prefix), .clock(id: token), .literal(suffix)]
			let op = Op(documentID: doc, edit: .message(.add(id: UUID(), title: "One token", parts: parts, options: .init(), after: nil)))
			let result = try NativeBatchPreparation(batch: .init(operations: [op]), snapshot: initial, collectIssues: true)
			#expect(result.issues.isEmpty)
			let outcome = try #require(result.outcomes.first)
			#expect(outcome.warnings.map(\.code) == (risk ? [.messageTokenDisplay] : []))
			let saved = result.patches.reduce(initial) { $0.replacing($1) }
			let text = try rows(saved, scope: .shared).last?.required("message_text", at: "/").text(at: "/")
			#expect(text?.utf8.elementsEqual((prefix + NativeMessageBody.placeholder(token) + suffix).utf8) == true)
		}
	}
}
