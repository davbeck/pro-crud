import Foundation

public enum NativeCopyrightPart: Equatable, Codable, Sendable {
	public enum Field: String, Codable, Sendable {
		case artist, author, publisher, title, year, license, song

		var code: Int64 {
			switch self {
			case .artist: 1
			case .author: 2
			case .publisher: 3
			case .title: 4
			case .year: 5
			case .license: 6
			case .song: 7
			}
		}
	}

	case text(String)
	case field(Field)

	init(_ value: NativeEditValue) throws {
		if case let .string(text) = value {
			self = .text(text)
		} else if case let .object(part) = value, part.count == 1, let raw = part["field"]?.string, let field = Field(rawValue: raw) {
			self = .field(field)
		} else {
			throw NativeSemanticError.invalidValue(path: "/parts", expected: "literal text or one named copyright field")
		}
	}

	var value: NativeWorkspaceValue {
		switch self {
		case let .text(text): .map(["token_type": .integer(0), "text": .string(text)])
		case let .field(field): .map(["token_type": .integer(field.code)])
		}
	}
}

public struct NativeCopyrightDisplay: Equatable, Codable, Sendable {
	public enum Mode: String, Codable, Sendable {
		case first, last, both, all
		var code: Int64 {
			switch self {
			case .first: 0
			case .last: 1
			case .both: 2
			case .all: 3
			}
		}
	}

	public let enabled: Bool?
	public let display: Mode?
	public let license: String?
	public let parts: [NativeCopyrightPart]?
	public init(enabled: Bool? = nil, display: Mode? = nil, license: String? = nil, parts: [NativeCopyrightPart]? = nil) {
		self.enabled = enabled
		self.display = display
		self.license = license
		self.parts = parts
	}
}

extension NativeWorkspaceDraft {
	mutating func copyright(_ edit: NativeCopyrightDisplay, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		guard identity.kind == "Ccli", identity.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "shared Ccli") }
		var changes: [String: NativeWorkspaceValue] = [:]
		changes["ccli_license"] = edit.license.map(NativeWorkspaceValue.string)
		changes["enable_ccli_display"] = edit.enabled.map(NativeWorkspaceValue.boolean)
		changes["display_type"] = edit.display.map { .integer($0.code) }
		guard !changes.isEmpty || edit.parts != nil else { throw NativeEditIssue(.manifest, "Specify a copyright setting or format.") }
		try mutate(key) { doc in
			let editor = NativeObjectEditor(document: doc, identity: identity)
			if let parts = edit.parts {
				let layout = try editor.resolve("/root/layout")
				let fields: [String: NativeWorkspaceValue] = ["tokens_v2": .list(parts.map(\.value))]
				if layout.value == nil || layout.value == .null {
					changes["layout"] = .map(fields)
				} else {
					try editor.update(fields, at: layout)
				}
			}
			if !changes.isEmpty {
				try editor.update(changes, at: editor.resolve("/root"))
			}
		}
	}
}
