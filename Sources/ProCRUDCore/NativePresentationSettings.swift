import Foundation
import ImageIO
import Loro

public enum NativePresentationDestination: String, Codable, Sendable {
	case presentation, announcements
}

public enum NativeArtworkChange: Equatable, Codable, Sendable {
	case image(Data)
	case clear
}

public enum NativePresentationSettings: Equatable, Codable, Sendable {
	case resize(CGSize)
	case background(enabled: Bool, color: NativeEditValue? = nil)
	case destination(NativePresentationDestination)
	case credits([String: NativeEditValue], artwork: NativeArtworkChange? = nil)
}

extension NativeWorkspaceDraft {
	mutating func presentationSettings(_ edit: NativePresentationSettings, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		guard identity.kind == "Presentation", key.scope == .shared else { throw NativeSemanticError.invalidValue(path: "/stream", expected: "shared Presentation") }
		try mutate(key) { document in
			let editor = NativeObjectEditor(document: document, identity: identity)
			switch edit {
			case let .resize(size): try editor.resizePresentation(size)
			case let .background(enabled, color):
				let target = try editor.resolve("/root/background", as: "rv.data.Background")
				var fields: [String: NativeWorkspaceValue] = ["is_enabled": .boolean(enabled)]
				if let color {
					let value = try NativeValueBuilder(schema: .nativeWorkspace()).color(color, path: "/color")
					fields["Fill"] = NativeContentFactory.union("color", value)
				}
				if target.value == .null || target.value == nil {
					if fields["Fill"] == nil {
						fields["Fill"] = NativeContentFactory.union("color", NativeContentFactory.color(0, 0, 0))
					}
					try editor.assign(.map(fields), to: target)
				} else {
					try editor.update(fields, at: target)
				}
			case let .destination(value):
				try editor.assign(.integer(value == .presentation ? 0 : 1), to: editor.resolve("/root/content_destination"))
			case let .credits(values, artwork):
				try editor.credits(values, artwork: artwork)
			}
		}
	}
}

private extension NativeObjectEditor {
	func credits(_ fields: [String: NativeEditValue], artwork: NativeArtworkChange?) throws {
		let names = ["title": "song_title", "artist": "artist_credits", "author": "author", "album": "album", "publisher": "publisher", "year": "copyright_year", "songNumber": "song_number", "showOnScreen": "display"]
		guard !fields.isEmpty || artwork != nil else { throw NativeEditIssue(.manifest, "Provide at least one credit, display setting or artwork change.") }
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		let type = "rv.data.Presentation.CCLI"
		let descriptor = try builder.schema.message(named: type)
		var changes = [String: Value]()
		for (key, input) in fields {
			guard let name = names[key], let field = descriptor.fieldsByName[name] else { throw NativeSemanticError.invalidValue(path: "/" + key, expected: "a song credit") }
			changes[name] = try builder.value(input, field: field, path: "/" + key)
		}
		switch artwork {
		case let .image(data):
			guard let image = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else { throw NativeSemanticError.invalidValue(path: "/artworkFile", expected: "a readable image") }
			changes["artwork"] = .binary(data)
		case .clear: changes["artwork"] = .null
		case nil: break
		}
		let target = try resolve("/root/ccli", as: type)
		if target.value == nil || target.value == .null {
			let defaults = try builder.message(.object([:]), type: type, path: target.path).object(at: target.path)
			try assign(.map(defaults.merging(changes) { _, new in new }), to: target)
		} else {
			try update(changes, at: target)
		}
	}
}
