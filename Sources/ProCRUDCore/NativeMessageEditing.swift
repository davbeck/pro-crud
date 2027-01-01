import Foundation
import Loro

public enum NativeMessageDismiss: String, Codable, Sendable {
	case manual, afterTime, afterTimers

	var code: NativeWorkspaceValue {
		switch self {
		case .manual: .integer(0)
		case .afterTime: .integer(1)
		case .afterTimers: .integer(2)
		}
	}
}

public struct NativeMessageOptions: Codable, Equatable, Sendable {
	public let dismiss: NativeMessageDismiss?
	public let seconds: Double?
	public let network: Bool?
	public init(dismiss: NativeMessageDismiss? = nil, seconds: Double? = nil, network: Bool? = nil) {
		self.dismiss = dismiss
		self.seconds = seconds
		self.network = network
	}
}

public enum NativeMessagePart: Codable, Equatable, Sendable {
	case literal(String)
	case text(id: UUID, name: String)
	case timer(id: UUID, timer: UUID)
	case clock(id: UUID)

	init(_ input: NativeEditValue, index: Int) throws {
		if case let .string(literal) = input {
			self = .literal(literal); return
		}
		let error = NativeSemanticError.invalidValue(path: "/parts/\(index)", expected: "literal text or an id with one text, timer or clock token")
		guard case let .object(fields) = input, fields.count == 2, let id = fields["id"]?.uuid else { throw error }
		if let name = fields["text"]?.string {
			self = .text(id: id, name: name)
		} else if let timer = fields["timer"]?.uuid {
			self = .timer(id: id, timer: timer)
		} else if fields["clock"] == .boolean(true) {
			self = .clock(id: id)
		} else {
			throw error
		}
	}

	static func values(_ fields: [String: NativeEditValue]) throws -> [UUID: NativeEditValue] {
		var result: [UUID: NativeEditValue] = [:]
		for (key, value) in fields {
			guard let id = UUID(uuidString: key), result.updateValue(value, forKey: id) == nil else { throw NativeSemanticError.invalidValue(path: "/values/" + key, expected: "a unique token UUID") }
		}
		return result
	}
}

/// UUID-keyed dictionaries use alternating keys and values in Codable.
/// JSONEncoder.sortedKeys cannot order such arrays. Keep the same layout
/// with a stable order so a second CLI process can verify the receipt.
public struct NativeMessageTokenValues: Codable, Equatable, Sendable {
	public let entries: [UUID: NativeEditValue]

	public init(_ entries: [UUID: NativeEditValue]) {
		self.entries = entries
	}

	public init(from decoder: Decoder) throws {
		entries = try [UUID: NativeEditValue](from: decoder)
	}

	public func encode(to encoder: Encoder) throws {
		var values = encoder.unkeyedContainer()
		for (id, value) in entries.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
			try values.encode(id)
			try values.encode(value)
		}
	}
}

public enum NativeMessageEdit: Codable, Equatable, Sendable {
	case add(id: UUID, title: String, parts: [NativeMessagePart], options: NativeMessageOptions, after: UUID?)
	case update(id: UUID, title: String?, parts: [NativeMessagePart]?, options: NativeMessageOptions)
	case duplicate(source: UUID, id: UUID, title: String)
	case remove(UUID)
	case values(UUID, NativeMessageTokenValues)

	public static func values(_ message: UUID, _ entries: [UUID: NativeEditValue]) -> Self {
		.values(message, NativeMessageTokenValues(entries))
	}
}

enum NativeMessageBody {
	/// Only complete placeholders in Message.message_text are references.
	/// A literal UUID elsewhere, including a prompt name, is display text.
	static func references(in text: String) -> [(range: Range<String.Index>, id: UUID)] {
		text.matches(of: /\$\{([a-fA-F0-9-]{36})\}/).compactMap { match in
			UUID(uuidString: String(match.1)).map { (match.range, $0) }
		}
	}

	/// On 22.2 the last attachment can reopen as literal text when the
	/// UTF-16 length exceeds the character count near a trailing token.
	/// Keep the supplied text intact and report this during preflight.
	static func displayRisk(_ text: String) -> Bool {
		guard let last = references(in: text).last else { return false }
		let prefix = text[..<last.range.upperBound]
		let excess = prefix.utf16.count - prefix.count
		return excess > 0 && text[last.range.upperBound...].count <= excess
	}

	static func remap(_ text: String, using mapping: [UUID: UUID]) -> String {
		var result = ""
		var cursor = text.startIndex
		for (range, id) in references(in: text) {
			guard let target = mapping[id] else { continue }
			result += text[cursor ..< range.lowerBound]
			result += placeholder(target)
			cursor = range.upperBound
		}
		return result + text[cursor...]
	}

	static func placeholder(_ id: UUID) -> String {
		"$" + "{\(id.uuidString)}"
	}

	static func compose(_ parts: [NativeMessagePart], author: NativeActionAuthor) throws -> (String, NativeWorkspaceValue) {
		typealias Value = NativeWorkspaceValue
		var text = ""
		var tokens: [Value] = []
		var ids = Set<UUID>()
		for (index, part) in parts.enumerated() {
			let id: UUID, tag: String, body: [String: Value]
			switch part {
			case let .literal(string): text += string; continue
			case let .text(token, name):
				guard !name.isEmpty else { throw NativeSemanticError.invalidValue(path: "/parts/\(index)/text", expected: "prompt name") }
				id = token; tag = "text"; body = ["name": .string(name)]
			case let .clock(token): id = token; tag = "clock"; body = [:]
			case let .timer(token, timer):
				let target = try author.definition(timer, type: "Timer", in: "Timers")
				guard let name = target.name else { throw NativeSemanticError.invalidValue(path: target.path, expected: "named timer") }
				id = token; tag = "timer"; body = ["timer_uuid": NativeContentFactory.id(timer), "name": .string(name)]
			}
			guard ids.insert(id).inserted else { throw NativeSemanticError.duplicateIdentity(path: "/parts/\(index)", identity: id.uuidString) }
			tokens.append(.map(["uuid": NativeContentFactory.id(id), "TokenType": NativeContentFactory.union(tag, .map(body))]))
			text += placeholder(id)
		}
		guard references(in: text).map(\.id) == tokens.compactMap(\.nativeID) else { throw NativeSemanticError.invalidValue(path: "/parts", expected: "use token objects for message placeholders") }
		return (text, .list(tokens))
	}
}

extension NativeWorkspaceDraft {
	mutating func message(_ edit: NativeMessageEdit, key: NativeStreamKey) throws {
		typealias Value = NativeWorkspaceValue
		let definitionKey = NativeStreamKey(documentID: key.documentID, scope: .shared)
		let localKey = NativeStreamKey(documentID: key.documentID, scope: .client)
		let shared = try stream(definitionKey)
		let author = try NativeActionAuthor(snapshot: current)
		let local = current.streams.first { $0.identity.key == localKey }
		let list = "/root/messages"
		let destination: UUID
		var settings: [UUID: NativeEditValue] = [:]
		var fields: [String: Value]
		var localFields: [String: Value]?
		var inserting = false
		var after: UUID?
		let title: String?
		let options: NativeMessageOptions
		let parts: [NativeMessagePart]?
		func existing(_ source: NativeWorkspaceStream?, id: UUID) throws -> [String: Value]? {
			guard let source else { return nil }
			let root = try source.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			let matches = try root.optional("messages")?.array(at: list).filter { $0.nativeID == id } ?? []
			guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: list, identity: id.uuidString) }
			return try matches.first?.object(at: list)
		}
		func definition(_ id: UUID) throws -> [String: Value] {
			guard let result = try existing(shared, id: id) else { throw NativeSemanticError.missingReference(path: list, identity: id.uuidString) }
			return result
		}
		guard shared.identity.kind == "Messages" else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "Messages") }
		if case .values = edit {
			guard key.scope == .client, local != nil else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "Messages client stream") }
		} else if key.scope != .shared {
			throw NativeSemanticError.invalidValue(path: "/scope", expected: "shared")
		}
		switch edit {
		case let .remove(id):
			_ = try definition(id)
			for source in [shared, local].compactMap(\.self) {
				try mutate(source.identity.key) { doc in
					let editor = NativeObjectEditor(document: doc, identity: source.identity)
					try editor.updateRow(list, matching: { $0["uuid"] == NativeContentFactory.id(id) }, changes: nil)
				}
			}
			return
		case let .values(id, values):
			fields = try definition(id)
			destination = id; settings = values.entries; parts = nil; title = nil; options = .init()
			localFields = try existing(local, id: id)
		case let .add(id, name, body, settings, anchor):
			fields = ["uuid": NativeContentFactory.id(id), "clear_type": .integer(0), "time_to_remove": .number(0), "visible_on_network": .boolean(false)]
			destination = id; title = name; options = settings; parts = body; after = anchor; inserting = true
		case let .update(id, name, body, settings):
			fields = try definition(id)
			destination = id; title = name; options = settings; parts = body
			localFields = try existing(local, id: id)
		case let .duplicate(source, id, name):
			let original = try Value.map(definition(source))
			var copy = try NativeIdentityCopy(namespace: id)
			try copy.collect(original, type: "rv.data.Message")
			try copy.assign(source, to: id)
			fields = try copy.remap(original, type: "rv.data.Message").object(at: list)
			if let values = try existing(local, id: source) {
				localFields = try copy.remap(.map(values), type: "rv.data.LocalMessage").object(at: list)
			}
			destination = id; title = name; parts = nil; options = .init(); after = source; inserting = true
			remapped = copy.identities
		}
		let identifier = NativeContentFactory.id(destination)
		let path = list + "/@" + destination.uuidString
		let previous = fields
		if let title {
			guard !title.isEmpty else { throw NativeSemanticError.invalidValue(path: "/title", expected: "a message title") }
			fields["title"] = .string(title)
		}
		if let parts {
			let body = try NativeMessageBody.compose(parts, author: author)
			fields["message_text"] = .string(body.0)
			fields["tokens"] = body.1
		}
		if let mode = options.dismiss {
			fields["clear_type"] = mode.code
		}
		if let time = options.seconds {
			guard time.isFinite, time >= 0 else { throw NativeSemanticError.invalidValue(path: "/seconds", expected: "nonnegative seconds") }
			fields["time_to_remove"] = .number(time)
		}
		if let network = options.network {
			fields["visible_on_network"] = .boolean(network)
		}
		if inserting || parts != nil, case let .string(body) = fields["message_text"], NativeMessageBody.displayRisk(body) {
			warnings.append(.init(code: .messageTokenDisplay, path: path + "/message_text", message: "ProPresenter 22.2 may show the last token literally and drop it on the next text edit. Use precomposed accents or move emoji after the last token."))
		}
		if key.scope == .shared {
			if inserting {
				guard try existing(shared, id: destination) == nil, try existing(local, id: destination) == nil else { throw NativeSemanticError.duplicateIdentity(path: list, identity: destination.uuidString) }
				try mutate(key) { doc in
					let editor = NativeObjectEditor(document: doc, identity: shared.identity)
					try editor.insert(.map(fields), in: editor.resolve(list), after: after.map { list + "/@" + $0.uuidString })
				}
				assigned["message"] = destination
			} else if fields != previous {
				try mutate(key) { doc in
					let editor = NativeObjectEditor(document: doc, identity: shared.identity)
					try editor.update(fields, at: editor.resolve(path, as: "rv.data.Message"))
				}
			}
		}
		guard let local, inserting || fields["tokens"] != previous["tokens"] || key.scope == .client else { return }
		let stored = try localFields?.optional("token_values")?.array(at: path) ?? []
		let tokens = try fields.required("tokens", at: path).array(at: path)
		let content = try author.messageValues(tokens, stored: stored, options: settings)
		try mutate(localKey) { doc in
			let editor = NativeObjectEditor(document: doc, identity: local.identity)
			try editor.updateRow(list, matching: { $0["uuid"] == identifier }, changes: ["uuid": identifier, "token_values": .list(content)])
		}
	}
}
