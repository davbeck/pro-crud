import Foundation
import Loro

/// A logical path is relative to its collection. Native display paths are
/// decomposed and the unique SQLite key uses Unicode case folding and NFC.
enum NativeCatalogPath {
	/// Mirrors workspace_streams' unique (kind, core_path_key) index.
	struct Key: Hashable {
		let kind: String
		let path: String

		init(_ kind: String, _ path: String) {
			self.kind = kind
			self.path = NativeCatalogPath.key(path)
		}
	}

	static func key(_ path: String) -> String {
		path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
	}

	static func normalized(_ value: String, kind: String) throws -> String {
		let path = value.decomposedStringWithCanonicalMapping
		let parts = path.split(separator: "/", omittingEmptySubsequences: false)
		guard !parts.isEmpty, parts.allSatisfy({ component in
			!component.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && component != "." && component != ".." &&
				!component.contains("\\") && !component.contains(":") && component.utf8.count <= 255 &&
				!component.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
		}) else { throw NativeSemanticError.invalidValue(path: value, expected: "nonempty relative catalog components without traversal or separators") }
		switch kind {
		case "LibraryData": return path
		case "Effect", "Transition": guard parts.count == 1 else { throw NativeSemanticError.invalidValue(path: value, expected: "one preset name") }; return path
		case "Presentation" where parts.count >= 2 && !key(path).hasSuffix(".pro"): return path
		case "Theme" where parts.count >= 2 && parts.last == "Theme": return path
		default: throw NativeSemanticError.invalidValue(path: value, expected: "Library/Presentation without an extension or Collection/Theme")
		}
	}

	static func location(_ path: String, kind: String) -> String {
		kind == "Theme" ? "Themes/" + path : "Libraries/" + path + ".pro"
	}

	static func parent(_ path: String) -> String {
		path.split(separator: "/").dropLast().joined(separator: "/")
	}

	static func name(_ path: String) -> String {
		String(path.split(separator: "/").last ?? "")
	}
}

/// LibraryData is a nested tree of movable lists. Only the affected URL,
/// membership or order is changed. Sibling containers remain attached.
struct NativeLibraryTree {
	typealias Value = NativeWorkspaceValue
	struct Entry {
		let path: String
		let container: LoroMap
		let siblings: LoroMovableList?
		let index: UInt32
		let children: LoroMovableList?
		let items: LoroMovableList?
	}

	let libraries: [String: Entry]
	let members: [String: Entry]

	init(document: LoroDoc) throws {
		let root = try NativeContainerAccess.map(document.getMap(id: "root"), keys: ["rootLibrary"])
		var libraries: [String: Entry] = [:]
		var members: [String: Entry] = [:]
		func url(_ map: LoroMap) throws -> String {
			guard let value = map.get(key: "url")?.asValue(), let (root, path) = try Value(value).localResource, root == 10,
			      path == "Libraries" || path.hasPrefix("Libraries/")
			else {
				throw NativeSemanticError.invalidValue(path: "/root/rootLibrary", expected: "local library URL")
			}
			return String(path.dropFirst("Libraries/".count))
		}

		func visit(_ map: LoroMap, parent: String?, list: LoroMovableList?, index: UInt32) throws {
			let path = try url(map)
			let key = NativeCatalogPath.key(path)
			guard libraries[key] == nil, parent == nil ? path.isEmpty : (NativeCatalogPath.parent(path) == parent && !path.isEmpty) else {
				throw NativeSemanticError.invalidValue(path: path, expected: "unique library URL matching its parent")
			}
			let type = try NativeContainerAccess.map(map, keys: ["ChildType"])
			let tag = type.get(key: "__tag")?.asValue()
			let children = type.get(key: "libraryChildren")?.asLoroMap()?.get(key: "libraries")?.asLoroMovableList()
			let items = type.get(key: "libraryItems")?.asLoroMap()?.get(key: "items")?.asLoroMovableList()
			guard children != nil && items == nil && tag == .string(value: "libraryChildren") ||
				items != nil && children == nil && tag == .string(value: "libraryItems")
			else {
				throw NativeSemanticError.invalidValue(path: path, expected: "one Library child collection")
			}
			libraries[key] = Entry(path: path, container: map, siblings: list, index: index, children: children, items: items)
			if let children {
				for position in 0 ..< children.len() {
					guard let child = children.get(index: position)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "library map") }
					try visit(child, parent: path, list: children, index: position)
				}
			}
			if let items {
				for position in 0 ..< items.len() {
					guard let item = items.get(index: position)?.asLoroMap() else { throw NativeSemanticError.invalidValue(path: path, expected: "library item map") }
					let file = try url(item)
					let corePath = String(file.dropLast(4))
					let key = NativeCatalogPath.key(corePath)
					guard file.hasSuffix(".pro"), NativeCatalogPath.parent(corePath) == path, members[key] == nil else {
						throw NativeSemanticError.invalidValue(path: file, expected: "unique Presentation URL in its owning library")
					}
					members[key] = Entry(path: corePath, container: item, siblings: items, index: position, children: nil, items: nil)
				}
			}
		}
		try visit(root, parent: nil, list: nil, index: 0)
		self.libraries = libraries
		self.members = members
	}

	func library(_ path: String) throws -> Entry {
		guard let entry = libraries[NativeCatalogPath.key(path)], entry.path == path else {
			throw NativeSemanticError.missingReference(path: path, identity: "exact Library path")
		}
		return entry
	}

	func member(_ path: String) throws -> Entry {
		guard let entry = members[NativeCatalogPath.key(path)], entry.path == path else {
			throw NativeSemanticError.missingReference(path: path, identity: "exact Presentation catalog member")
		}
		return entry
	}

	static func position(after anchor: Entry?, in list: LoroMovableList, moving entry: Entry? = nil) throws -> UInt32 {
		guard let anchor else { return 0 }
		guard anchor.siblings?.id() == list.id(), entry?.container.id() != anchor.container.id() else {
			throw NativeSemanticError.invalidValue(path: anchor.path, expected: "another entry in the destination collection")
		}
		if let entry, entry.siblings?.id() == list.id(), entry.index < anchor.index {
			return anchor.index
		}
		return anchor.index + 1
	}

	func add(_ path: String, folder: Bool, after: String?) throws {
		let parent = try library(NativeCatalogPath.parent(path))
		guard let list = parent.children else { throw NativeSemanticError.invalidValue(path: parent.path, expected: "library folder") }
		guard libraries[NativeCatalogPath.key(path)] == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: "library") }
		let index = try Self.position(after: after.map(library), in: list)
		let nested = folder ? NativeContentFactory.union("libraryChildren", .map(["libraries": .list([])])) :
			NativeContentFactory.union("libraryItems", .map(["items": .list([])]))
		let value = Value.map(["url": NativeContentFactory.url("Libraries/" + path), "ChildType": nested])
		try NativeContainerAccess.write(value, to: list.insertContainer(pos: index, child: LoroMap()), message: "rv.data.Library")
	}

	func insert(_ path: String, after: String?) throws {
		let parent = try library(NativeCatalogPath.parent(path))
		guard let list = parent.items else { throw NativeSemanticError.invalidValue(path: parent.path, expected: "library containing Presentations") }
		guard members[NativeCatalogPath.key(path)] == nil else { throw NativeSemanticError.duplicateIdentity(path: path, identity: "Presentation") }
		let index = try Self.position(after: after.map(member), in: list)
		let item = try list.insertContainer(pos: index, child: LoroMap())
		try item.insert(key: "url", v: NativeContainerAccess.atomic(NativeContentFactory.url("Libraries/\(path).pro", platform: 0)))
	}

	func remove(_ entry: Entry) throws {
		guard let list = entry.siblings, entry.children?.isEmpty() != false, entry.items?.isEmpty() != false else {
			throw NativeSemanticError.invalidValue(path: entry.path, expected: "empty non-root collection or an individual member")
		}
		try list.delete(pos: entry.index, len: 1)
	}

	func reorder(_ entry: Entry, after: Entry?) throws {
		guard let list = entry.siblings else { throw NativeSemanticError.invalidValue(path: entry.path, expected: "a movable library entry") }
		let index = try Self.position(after: after, in: list, moving: entry)
		if index != entry.index {
			try list.mov(from: entry.index, to: index)
		}
	}

	func moveMember(_ path: String, to destination: String, after: String?) throws {
		let item = try member(path)
		if NativeCatalogPath.parent(path) == NativeCatalogPath.parent(destination) {
			try Self.replaceURL(of: item, with: "Libraries/\(destination).pro")
			if let after {
				try reorder(item, after: member(after))
			}
		} else {
			let fields = try Value(item.container.getDeepValue()).object(at: path)
			guard fields.keys.count == 1, fields["url"] != nil else { throw NativeSemanticError.unsupportedNode(path: path, kind: "unknown member metadata") }
			try insert(destination, after: after)
			try remove(item)
		}
	}

	static func replaceURL(of entry: Entry, with path: String) throws {
		guard let original = entry.container.get(key: "url")?.asValue() else { throw NativeSemanticError.invalidValue(path: entry.path, expected: "atomic native URL") }
		try entry.container.insert(key: "url", v: NativeContainerAccess.atomic(Value(original).replacingLocalPath(with: path)))
	}
}

extension NativeWorkspaceValue {
	func replacingLocalPath(with path: String) throws -> Self {
		guard case var .map(fields) = self, case var .map(relative) = fields["RelativeFilePath"], relative["__tag"] == .string("local"),
		      case var .map(local) = relative["local"] else { throw NativeSemanticError.invalidValue(path: path, expected: "native relative file URL") }
		local["path"] = .string(path)
		relative["local"] = .map(local)
		fields["RelativeFilePath"] = .map(relative)
		return .map(fields)
	}
}
