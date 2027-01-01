import CryptoKit
import Foundation

/// JSON values in a manifest are decoded according to the native descriptor
/// at the selected field. In particular, booleans are never numbers.
public indirect enum NativeEditValue: Sendable, Equatable, Codable {
	case null
	case string(String)
	case boolean(Bool)
	case integer(Int64)
	case number(Double)
	case array([Self])
	case object([String: Self])

	public init(from decoder: Decoder) throws {
		let input = try decoder.singleValueContainer()
		if input.decodeNil() {
			self = .null
		} else if let value = try? input.decode(Bool.self) {
			self = .boolean(value)
		} else if let value = try? input.decode(String.self) {
			self = .string(value)
		} else if let value = try? input.decode(Int64.self) {
			self = .integer(value)
		} else if let value = try? input.decode(Double.self) {
			self = .number(value)
		} else if let value = try? input.decode([Self].self) {
			self = .array(value)
		} else {
			self = try .object(input.decode([String: Self].self))
		}
	}

	public func encode(to encoder: Encoder) throws {
		var output = encoder.singleValueContainer()
		switch self {
		case .null: try output.encodeNil()
		case let .boolean(value): try output.encode(value)
		case let .string(value): try output.encode(value)
		case let .integer(value): try output.encode(value)
		case let .number(value): try output.encode(value)
		case let .array(value): try output.encode(value)
		case let .object(value): try output.encode(value)
		}
	}

	var string: String? {
		if case let .string(value) = self {
			return value
		}
		return nil
	}

	var double: Double? {
		switch self {
		case let .number(n) where n.isFinite: n
		case let .integer(n): Double(n)
		default: nil
		}
	}

	var int: Int? {
		if case let .integer(value) = self {
			return Int(exactly: value)
		}
		return nil
	}

	var uuid: UUID? {
		string.flatMap(UUID.init(uuidString:))
	}

	var scope: NativeWorkspaceStream.Scope? {
		switch self {
		case .integer(0), .string("shared"): .shared
		case .integer(1), .string("client"): .client
		default: nil
		}
	}
}

public struct NativeEditIssue: Error, Encodable, Sendable, Equatable, CustomStringConvertible {
	public enum Code: String, Encodable, Sendable {
		case manifest, unsupportedOperation, invalidTarget, unavailableDependency
		case registration, activeWriter, unknownSchema, unavailableStore, pendingSync, conflict, unclassified, invalidReference
	}

	public let code: Code
	public let operation: Int?
	public let path: String
	public let message: String

	init(_ code: Code, _ message: String, operation: Int? = nil, path: String = "") {
		self.code = code
		self.message = message
		self.operation = operation
		self.path = path
	}

	public var description: String {
		(operation.map { "/operations/\($0)" } ?? "") + path + " \(message)"
	}
}

public struct NativeEditFailure: Error, Sendable, CustomStringConvertible {
	public let issues: [NativeEditIssue]

	public var description: String {
		issues.map(\.description).joined(separator: "\n")
	}
}

public struct NativeEditBatch: Sendable {
	public static let version = 1
	public let workspaceID: UUID?
	public let batchID: UUID?
	public let revision: String?
	public private(set) var targetVersion: NativeEditingTarget?
	public let operations: [NativePresentationOperation]
	public let issues: [NativeEditIssue]
	let indices: [Int]
	let inputs: [URL: Data]

	public init(operations: [NativePresentationOperation], workspaceID: UUID? = nil, batchID: UUID? = nil, revision: String? = nil, targetVersion: NativeEditingTarget? = nil) {
		self.workspaceID = workspaceID
		self.batchID = batchID
		self.revision = revision
		self.targetVersion = targetVersion
		self.operations = operations
		indices = Array(operations.indices)
		issues = operations.isEmpty ? [.init(.manifest, "Provide at least one native edit operation.")] : []
		inputs = [:]
	}

	/// Keep independently valid instructions available for a read-only analysis.
	/// A batch with any issue is always rejected at publication.
	public init(data: Data, relativeTo directory: URL, targetVersion: NativeEditingTarget? = nil) throws {
		let root = try JSONDecoder().decode([String: NativeEditValue].self, from: data)
		var issues: [NativeEditIssue] = []
		let allowed: Set = ["version", "operations", "workspaceID", "batchID", "revision", "targetVersion"]
		for key in root.keys.sorted() where !allowed.contains(key) {
			issues.append(.init(.manifest, "Unsupported manifest field.", path: "/\(key)"))
		}
		if root["version"] != .integer(Int64(Self.version)) {
			issues.append(.init(.manifest, "Expected native edit manifest version \(Self.version).", path: "/version"))
		}
		for key in ["workspaceID", "batchID"] where root[key] != nil && root[key]?.uuid == nil {
			issues.append(.init(.manifest, "Expected a UUID.", path: "/\(key)"))
		}
		self.targetVersion = targetVersion
		if let requested = root["targetVersion"] {
			if let version = requested.string.flatMap(NativeEditingTarget.init(rawValue:)), targetVersion == nil || targetVersion == version {
				self.targetVersion = version
			} else {
				issues.append(.init(.manifest, "Expected a 22.x editor release matching any explicit command-line target.", path: "/targetVersion"))
			}
		}
		workspaceID = root["workspaceID"]?.uuid
		batchID = root["batchID"]?.uuid
		revision = root["revision"]?.string
		if root["revision"] != nil, revision?.count != 64 || revision?.allSatisfy(\.isHexDigit) != true {
			issues.append(.init(.manifest, "Expected the workspace revision from preflight.", path: "/revision"))
		}
		guard case let .array(instructions)? = root["operations"], !instructions.isEmpty else {
			throw NativeEditFailure(issues: issues + [.init(.manifest, "Provide at least one native edit operation.", path: "/operations")])
		}
		var operations: [NativePresentationOperation] = [], indices: [Int] = [], inputs: [URL: Data] = [:]
		for (index, instruction) in instructions.enumerated() {
			guard case let .object(fields) = instruction, let name = fields["op"]?.string else {
				issues.append(.init(.manifest, "Expected an object with an op string.", operation: index))
				continue
			}
			guard let command = NativeEditCommand(rawValue: name) else {
				issues.append(.init(.unsupportedOperation, "Unsupported operation \(name).", operation: index, path: "/op"))
				continue
			}
			let arguments = NativeEditArguments(fields: fields, index: index)
			let invalid = arguments.validate(command.contract)
			if !invalid.isEmpty {
				issues.append(contentsOf: invalid)
				continue
			}
			do {
				var files: [String: Data] = [:]
				let contract = command.contract
				let types = contract.required.merging(contract.exactlyOne) { first, _ in first }.merging(contract.optional) { first, _ in first }
				for (key, type) in types where type == "file" || type == "file?" {
					guard let path = fields[key]?.string else { continue }
					let url = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: directory.path, isDirectory: true)).absoluteURL
					let bytes = try Data(contentsOf: url)
					let hash = Data(SHA256.hash(data: bytes))
					if let prior = inputs[url], prior != hash {
						throw NativeEditIssue(.conflict, "Input changed during preparation.", operation: index, path: "/\(key)")
					}
					inputs[url] = hash
					files[key] = bytes
				}
				let operation = try arguments.resolve(command, files: files, directory: directory)
				operations.append(operation)
				indices.append(index)
			} catch let issue as NativeEditIssue {
				issues.append(issue)
			} catch {
				issues.append(.init(.unavailableDependency, String(describing: error), operation: index))
			}
		}
		self.issues = issues
		self.operations = operations
		self.indices = indices
		self.inputs = inputs
	}

	/// Only explicit inputs belong to a batch receipt. A retry after an app
	/// update must still find the receipt recorded by the previous release.
	var forLocalEditing: Self {
		var batch = self
		batch.targetVersion = targetVersion ?? .installed
		return batch
	}

	public func validated() throws -> [NativePresentationOperation] {
		guard issues.isEmpty else { throw NativeEditFailure(issues: issues) }
		return operations
	}

	func recheckInputs(registry: URL? = nil, checkRevision: Bool = true) throws {
		for operation in operations {
			if case let .playlistContent(.importFile(input, _, _, _, _, _, _)) = operation.edit {
				try input.check()
			}
			if case let .resource(edit) = operation.edit {
				try edit.input?.check()
			}
			if case let .transfer(edit) = operation.edit, case let .file(_, input, _, _) = edit.source {
				try input.check()
			}
			if case let .transfer(edit) = operation.edit, case let .workspace(root, workspaceID, _, _) = edit.source {
				if let registry {
					let registration = try NativeWriteRegistration(root: root, registry: registry)
					guard registration.workspaceID == workspaceID else { throw NativeWriteError.notRegisteredLocalWorkspace }
				}
				if checkRevision {
					_ = try edit.sourceSnapshot()
				}
			}
		}
		for (url, hash) in inputs {
			guard let current = try? Data(contentsOf: url), Data(SHA256.hash(data: current)) == hash else {
				throw NativeEditIssue(.conflict, "Input changed after preparation.", path: url.path)
			}
		}
	}
}

private struct NativeEditArguments {
	let fields: [String: NativeEditValue]
	let index: Int

	func validate(_ contract: NativeEditCommand.Contract) -> [NativeEditIssue] {
		var issues: [NativeEditIssue] = []
		func invalid(_ key: String, _ message: String) {
			issues.append(.init(.manifest, message, operation: index, path: "/\(key)"))
		}
		for key in contract.required.keys.sorted() where fields[key] == nil {
			invalid(key, "Missing required field.")
		}
		if !contract.exactlyOne.isEmpty, contract.exactlyOne.keys.filter({ fields[$0] != nil }).count != 1 {
			invalid("", "Provide exactly one of \(contract.exactlyOne.keys.sorted().joined(separator: ", ")).")
		}
		for key in fields.keys.sorted() where key != "op" {
			guard let value = fields[key], let type = contract.required[key] ?? contract.optional[key] ?? contract.exactlyOne[key] else {
				invalid(key, "Unsupported native edit field.")
				continue
			}
			switch (type, value) {
			case let ("deviceKind", .string(kind)) where NativeDeviceKind(rawValue: kind) != nil: break
			case let ("deviceBehavior", .string(role)) where NativeDeviceBehavior(rawValue: role) != nil: break
			case let ("audioOutput", .string(name)) where NativeAudioOutput(rawValue: name) != nil: break
			case ("channelMap?", .array), ("channelMap?", .null): break
			case let ("inputMode", .string(mode)) where NativeAudioInputMode(rawValue: mode) != nil: break
			case let ("inputKind", .string(kind)) where NativeInputKind(rawValue: kind) != nil: break
			case let ("copyrightDisplay", .string(mode)) where NativeCopyrightDisplay.Mode(rawValue: mode) != nil: break
			case ("copyrightParts", .array), ("recordingStreams", .array), ("channelMap", .array): break
			case let ("messageDismiss", .string(mode)) where NativeMessageDismiss(rawValue: mode) != nil: break
			case ("messageParts", .array), ("tokenValues", .object): break
			case let ("screenArrangement", .string(mode)) where NativeScreenArrangement(rawValue: mode) != nil: break
			case let ("screenRole", .string(role)) where NativeScreenRole(rawValue: role) != nil: break
			case ("boolean?", .null), ("boolean?", .boolean): break
			case let ("testPattern", .string(name)) where NativeTestPattern(rawValue: name) != nil: break
			case let ("testLocation", .string(name)) where ["all", "audience", "stage"].contains(name): break
			case let ("logoType", .string(name)) where NativeTestPatternEdit.Logo(rawValue: name) != nil: break
			case let ("completionDestination", .string(s)) where NativeCompletionDestination(rawValue: s) != nil: break
			case let ("completionTrigger", .string(s)) where NativeCompletionTrigger(rawValue: s) != nil: break
			case let ("dataLinkKind", .string(name)) where NativeDataLinkKind(rawValue: name) != nil: break
			case let ("actionKind", .string(name)) where NativeActionKind(rawValue: name) != nil: break
			case let ("delivery", .string(s)) where NativeDeliveryMode(rawValue: s) != nil: break
			case let ("actions", .string(s)) where TemplateActionPolicy(rawValue: s) != nil: break
			case let ("paths", .array(list)) where !list.isEmpty && list.allSatisfy { $0.string != nil }: break
			case let ("shape", .string(s)) where NativeShape(rawValue: s) != nil: break
			case let ("alignment", .string(s)) where NativeSlideEdit.Alignment(rawValue: s) != nil: break
			case let ("side", .string(s)) where NativeBuildSide(rawValue: s) != nil: break
			case let ("start", .string(s)) where NativeBuildStart(rawValue: s) != nil: break
			case let ("offsets", .array(list)) where list.allSatisfy { ($0.int ?? -1) >= 0 }: break
			case ("number", _) where value.double != nil: break
			case ("timestamp", .integer): break
			case ("nonnegative?", .null): break
			case ("nonnegative", _), ("nonnegative?", _):
				if (value.int ?? -1) < 0 {
					invalid(key, "Expected a nonnegative integer.")
				}
			case ("seconds", _) where (value.double ?? -1) >= 0: break
			case ("seconds?", .null): break
			case ("seconds?", _) where (value.double ?? 0) > 0: break
			case let ("role", .string(role)) where NativeMediaRole(rawValue: role) != nil: break
			case let ("resource", .string(path)) where !path.isEmpty: break
			case ("positive", _) where (value.int ?? 0) > 0: break
			case let ("bindings", .object(map)) where map.allSatisfy { UUID(uuidString: $0.key) != nil && $0.value.uuid != nil }: break
			case let ("kind", .string(kind)) where NativeDocumentTransfer.Kind(rawValue: kind) != nil: break
			case let ("mode", .string(mode)) where NativeDocumentTransfer.Mode(rawValue: mode) != nil: break
			case let ("root", .string(path)) where path.hasPrefix("/"): break
			case let ("revision", .string(value)) where value.count == 64 && value.allSatisfy(\.isHexDigit): break
			case let ("references", .string(policy)) where NativeCatalogEdit.References(rawValue: policy) != nil: break
			case ("scope", _) where value.scope.map(contract.scopes.contains) == true: break
			case ("letter?", .null), ("letter?", .string), ("uuid?", .null), ("string", .string), ("boolean", .boolean), ("value", _): break
			case ("file?", .null), ("string?", .null), ("string?", .string): break
			case let ("presentationDestination", .string(destination)) where NativePresentationDestination(rawValue: destination) != nil: break
			case let ("file?", .string(path)) where !path.isEmpty: break
			case let ("file", .string(path)) where !path.isEmpty: break
			case ("uuid", _), ("uuid?", _):
				if value.uuid == nil {
					invalid(key, "Expected a UUID.")
				}
			case ("uuid[]?", .null): break
			case let ("uuid[]?", .array(list)) where list.allSatisfy { $0.uuid != nil }: break
			case let ("layerPosition", .string(s)) where NativeLayerPosition(rawValue: s) != nil: break
			case let ("axis", .string(s)) where NativeElementProperties.Axis(rawValue: s) != nil: break
			case let ("uuid[]", .array(list)) where list.allSatisfy { $0.uuid != nil }: break
			default: invalid(key, "Expected \(type) for \(contract.op.rawValue).")
			}
		}
		return issues
	}

	func resolve(_ command: NativeEditCommand, files: [String: Data], directory: URL) throws -> NativePresentationOperation {
		func missing(_ key: String) -> NativeEditIssue {
			.init(.manifest, "Invalid \(key).", operation: index, path: "/\(key)")
		}
		func string(_ key: String) throws -> String {
			guard let value = fields[key]?.string else { throw missing(key) }
			return value
		}
		func id(_ key: String) throws -> UUID {
			guard let value = fields[key]?.uuid else { throw missing(key) }
			return value
		}
		func number(_ key: String) throws -> Double {
			guard let value = fields[key]?.double else { throw missing(key) }
			return value
		}
		func option<T: RawRepresentable>(_ key: String) throws -> T where T.RawValue == String {
			guard let value = try T(rawValue: string(key)) else { throw missing(key) }
			return value
		}
		func value(_ key: String) throws -> NativeEditValue {
			guard let value = fields[key] else { throw missing(key) }
			return value
		}
		func flag(_ key: String) throws -> Bool {
			guard case let .boolean(value)? = fields[key] else { throw missing(key) }
			return value
		}
		func ids(_ key: String) throws -> [UUID] {
			guard case let .array(list)? = fields[key] else { throw missing(key) }
			return try list.map { guard let id = $0.uuid else { throw missing(key) }; return id }
		}
		func bindings() -> [String: UUID] {
			guard case let .object(entries) = fields["bindings"] else { return [:] }
			return entries.compactMapValues(\.uuid)
		}
		func input() throws -> NativeFileInput {
			try NativeFileInput(url: URL(fileURLWithPath: string("file"), relativeTo: URL(fileURLWithPath: directory.path, isDirectory: true)).absoluteURL)
		}
		func mediaSource() throws -> NativeMediaSource {
			if fields["file"] != nil {
				let managed = try fields["managed"] == nil || flag("managed")
				guard managed || fields["destination"] == nil else { throw missing("destination") }
				return try .file(input(), destination: fields["destination"]?.string, managed: managed)
			}
			guard fields["managed"] == nil, fields["destination"] == nil else { throw missing("file") }
			if let locator = fields["locator"] {
				guard case let .object(parts) = locator, parts.count == 2, let type = parts["kind"]?.string,
				      let kind = NativeLocatedMediaKind(rawValue: type), let location = parts["location"], location != .null else { throw missing("locator") }
				return .locator(kind: kind, location: location)
			}
			if let address = fields["hls"]?.string {
				return .hls(address)
			}
			if let address = fields["hlsStream"]?.string {
				return .hlsStream(address)
			}
			if let address = fields["web"]?.string {
				return .web(address)
			}
			if let index = fields["liveVideo"]?.int {
				return .liveVideo(index)
			}
			guard case let .object(from) = fields["from"], let source = from["stream"]?.uuid, let path = from["path"]?.string,
			      Set(from.keys).isSubset(of: ["stream", "scope", "path"]), from["scope"] == nil || from["scope"]?.scope != nil,
			      fields["asset"] == nil else { throw missing("from") }
			return .reuse(stream: .init(documentID: source, scope: from["scope"]?.scope ?? .shared), path: path)
		}
		func outputRoute(_ part: UUID) throws -> NativeOutputRoute {
			guard let output = fields["output"] else { throw missing("output") }
			if let kind = output.string.flatMap(NativeOutputRoute.Kind.init(rawValue:)) {
				guard let name = fields["outputName"]?.string ?? fields["name"]?.string else { throw missing("outputName") }
				return .virtual(kind, id: fields["device"]?.uuid ?? NativeIdentityCopy.derived(part, "output"), name: name, refreshRate: fields["refreshRate"]?.double ?? 60)
			}
			guard fields["device"] == nil, fields["outputName"] == nil, fields["refreshRate"] == nil else { throw missing("output") }
			if output == .null {
				return .unassigned
			}
			guard case .object = output else { throw missing("output") }
			return .display(output)
		}
		func policy() throws -> NativeCatalogEdit.References {
			guard let policy = try NativeCatalogEdit.References(rawValue: string("references")) else { throw missing("references") }
			return policy
		}
		func text() throws -> NativeSlideTextContent {
			if let bytes = files["rtfFile"] {
				return .rtf(bytes)
			}
			return try .text(string("text"))
		}
		func notes() throws -> NativeSlideNotesContent {
			switch try text() {
			case let .rtf(data):.rtf(data)
			case let .text(content):.text(content)
			}
		}
		func slot() throws -> NativeTextSlot {
			try .init(cue: id("cue"), action: id("action"), element: id("element"))
		}
		func textRange() throws -> Range<Int> {
			guard let start = fields["start"]?.int, let end = fields["end"]?.int, start <= end else { throw missing("start/end") }
			return start ..< end
		}
		func bounds() throws -> CGRect {
			try CGRect(x: number("x"), y: number("y"), width: number("width"), height: number("height"))
		}
		func slide(_ change: NativeSlideEdit.Change) throws -> NativePresentationEdit {
			try .slide(.init(string("path"), change))
		}
		let after = fields["after"]?.uuid, arrangement = fields["arrangement"]?.uuid
		let edit: NativePresentationEdit
		let anchor = fields["afterPath"]?.string
		switch command {
		case .addLibrary, .addLibraryFolder: edit = try .catalog(.addLibrary(path: string("path"), folder: command == .addLibraryFolder, after: anchor))
		case .moveLibrary: edit = try .catalog(.moveLibrary(path: string("path"), to: string("to"), after: anchor, references: policy()))
		case .reorderLibrary: edit = try .catalog(.reorderLibrary(path: string("path"), after: anchor))
		case .removeLibrary: edit = try .catalog(.removeLibrary(path: string("path")))
		case .createPresentation, .createTheme:
			let ids = try NativeSlideIdentities(namespace: id("stream"), group: fields["group"]?.uuid, cue: fields["cue"]?.uuid, action: fields["action"]?.uuid, slide: fields["slide"]?.uuid, element: fields["element"]?.uuid)
			let width = fields["width"]?.int ?? 1920, height = fields["height"]?.int ?? 1080
			let content = fields["text"]?.string ?? ""
			if command == .createPresentation {
				edit = try .catalog(.createPresentation(path: string("path"), width: width, height: height, text: content, ids: ids, after: after))
			} else {
				edit = try .catalog(.createTheme(path: string("path"), width: width, height: height, name: string("name"), text: content, slide: ids.slide, element: ids.element))
			}
		case .duplicateDocument: edit = try .catalog(.duplicate(source: id("source"), path: string("path"), after: after))
		case .moveDocument: edit = try .catalog(.move(path: string("path"), after: after, references: policy()))
		case .reorderDocument: edit = .catalog(.reorder(after: after))
		case .removeDocument: edit = .catalog(.remove)
		case .restoreDocument: edit = try .catalog(.restore(receipt: id("receipt"), path: fields["path"]?.string, after: after))
		case .addCueGroup: edit = try .structure(.addGroup(id: id("group"), name: string("name"), after: after))
		case .addCue: edit = try .structure(.addCue(id: id("cue"), group: fields["group"]?.uuid, after: after))
		case .addSlide:
			let cue = try id("cue")
			let ids = NativeSlideIdentities(namespace: cue, cue: cue, action: fields["action"]?.uuid, slide: fields["slide"]?.uuid, element: fields["element"]?.uuid)
			edit = .structure(.addSlide(cue: cue, group: fields["group"]?.uuid, after: after, action: ids.action, slide: ids.slide, element: ids.element, width: fields["width"]?.int ?? 1920, height: fields["height"]?.int ?? 1080, text: fields["text"]?.string))
		case .duplicateCue: edit = try .structure(.copyCue(source: id("source"), id: id("cue"), group: fields["group"]?.uuid, after: after))
		case .duplicateCueGroup: edit = try .structure(.copyGroup(source: id("source"), id: id("group"), name: string("name"), after: after, includeInArrangements: flag("includeInArrangements")))
		case .placeCue: edit = try .structure(.placeCue(id: id("cue"), group: fields["group"]?.uuid, after: after))
		case .moveCueGroup: edit = try .structure(.moveGroup(id: id("group"), after: after))
		case .removeCue: edit = try .structure(.removeCue(id: id("cue"), unlinkTimeline: flag("unlinkTimeline")))
		case .removeCueGroup: edit = try .structure(.removeGroup(id: id("group"), deleteCues: flag("deleteCues"), unlinkArrangements: flag("unlinkArrangements"), unlinkTimeline: flag("unlinkTimeline")))
		case .importDocument, .copyDocument:
			let source: NativeDocumentTransfer.Source
			if command == .importDocument {
				guard let kind = try NativeDocumentTransfer.Kind(rawValue: string("kind")) else { throw missing("kind") }
				source = try .file(kind: kind, input: input(), entry: fields["entry"]?.string, resources: fields["resources"]?.string.map { URL(fileURLWithPath: $0, isDirectory: true) })
			} else {
				source = try .workspace(root: URL(fileURLWithPath: string("sourceRoot"), isDirectory: true).resolvingSymlinksInPath(), workspaceID: id("sourceWorkspaceID"), revision: string("sourceRevision"), document: id("source"))
			}
			guard let mode = try NativeDocumentTransfer.Mode(rawValue: string("mode")) else { throw missing("mode") }
			edit = .transfer(.init(source: source, mode: mode, path: fields["path"]?.string, after: after, namespace: fields["namespace"]?.uuid, bindings: bindings()))
		case .addMediaAction:
			guard let role = try NativeMediaRole(rawValue: string("role")) else { throw missing("role") }
			edit = try .resource(.addMediaAction(path: string("path"), action: id("action"), occurrence: id("occurrence"), role: role, name: string("name"), source: mediaSource(), asset: fields["asset"]?.uuid, after: anchor))
		case .setMedia:
			let keep = try fields["keepSettings"] == nil || flag("keepSettings")
			edit = try .resource(.setMedia(path: string("path"), source: mediaSource(), occurrence: fields["occurrence"]?.uuid, asset: fields["asset"]?.uuid, keepSettings: keep))
		case .registerResource: edit = try .resource(.register(file: input(), path: string("path")))
		case .linkResource: edit = try .resource(.link(path: string("path"), file: input(), destination: fields["destination"]?.string))
		case .relocateResource, .deduplicateResource: edit = try .resource(.relocate(path: string("path"), to: string("to"), deduplicate: command == .deduplicateResource))
		case .removeResource: edit = try .resource(.remove(path: string("path")))
		case .restoreResource: edit = try .resource(.restore(path: string("path"), receipt: id("receipt")))
		case .addTextElement: edit = try slide(.addText(id: id("element"), name: string("name"), bounds: bounds(), content: text(), after: after))
		case .addShape: edit = try slide(.addShape(id: id("element"), name: string("name"), bounds: bounds(), shape: option("shape"), options: fields["options"], color: fields["color"], after: after))
		case .setShape: edit = try slide(.shape(elements: ids("elements"), shape: option("shape"), options: fields["options"]))
		case .setElementText: edit = try slide(.text(element: id("element"), content: text()))
		case .setBackground:
			let color = try value("color")
			edit = try slide(.background(color: color == .null ? nil : color))
		case .resizeSlide:
			let size = try CGSize(width: number("width"), height: number("height"))
			let scale = try flag("scale")
			if try fields["content"] != nil && flag("content") {
				guard scale else { throw missing("scale") }; edit = try slide(.resizeContent(size: size))
			} else {
				edit = try slide(.resize(size: size, scale: scale))
			}
		case .transformElements:
			guard ["dx", "dy", "scaleX", "scaleY"].contains(where: { fields[$0] != nil }) else { throw missing("transform") }
			edit = try slide(.transform(elements: ids("elements"), dx: fields["dx"]?.double ?? 0, dy: fields["dy"]?.double ?? 0, scaleX: fields["scaleX"]?.double ?? 1, scaleY: fields["scaleY"]?.double ?? 1))
		case .alignElements: edit = try slide(.align(elements: ids("elements"), alignment: option("alignment"), canvas: flag("canvas")))
		case .layerElements: edit = try slide(.layer(elements: ids("elements"), after: after))
		case .copyElements: edit = try slide(.copy(source: .init(documentID: id("source"), scope: fields["sourceScope"]?.scope ?? .shared), path: string("sourcePath"), elements: ids("elements"), namespace: id("namespace"), after: after))
		case .removeElements: edit = try slide(.remove(elements: ids("elements")))
		case .setTextDelivery:
			let mode: NativeDeliveryMode = try fields["mode"] == nil ? .bullet : option("mode")
			edit = try slide(.delivery(element: id("element"), initiallyVisible: fields["initiallyVisible"]?.int, mode: mode))
		case .setBuild: edit = try slide(.build(element: id("element"), side: option("side"), build: id("build"), start: option("start"), delay: number("delay"), transition: fields["transition"]))
		case .removeBuild: edit = try slide(.removeBuild(element: id("element"), side: option("side")))
		case .setBuildOrder: edit = try slide(.order(ids("builds")))
		case .formatText:
			let range = try fields["start"] == nil && fields["end"] == nil ? nil : textRange()
			edit = try slide(.format(element: id("element"), range: range, style: value("style")))
		case .replaceTextRange: edit = try slide(.replaceText(element: id("element"), range: textRange(), content: text()))
		case .setTextAttribute: edit = try slide(.attribute(element: id("element"), range: textRange(), key: string("attribute"), value: value("value")))
		case .reflowSlide:
			guard case let .array(breaks) = fields["breaks"] else { throw missing("breaks") }
			edit = try .reflow(.split(slot(), breaks: breaks.compactMap(\.int), nextCues: ids("nextCues"), trimBreaks: flag("trimBreaks"), copyActions: flag("copyActions"), copyNotes: flag("copyNotes")))
		case .joinSlides:
			guard case let .array(items) = fields["additional"] else { throw missing("additional") }
			let additional: [NativeTextSlot] = try items.map { item in
				guard case let .object(fields) = item, fields.count == 3, let cue = fields["cue"]?.uuid, let action = fields["action"]?.uuid, let element = fields["element"]?.uuid else { throw missing("additional") }
				return .init(cue: cue, action: action, element: element)
			}
			edit = try .reflow(.join(slot(), additional: additional, separator: string("separator"), removeCues: flag("removeCues"), unlinkTimeline: flag("unlinkTimeline")))
		case .addTemplate:
			let template = try id("template")
			edit = try .design(.add(id: template, name: string("name"), size: .init(width: fields["width"]?.int ?? 1920, height: fields["height"]?.int ?? 1080), text: fields["text"]?.string, element: fields["element"]?.uuid ?? NativeIdentityCopy.derived(template, "element"), after: after))
		case .templateFromSlide: edit = try .design(.capture(id: id("template"), name: string("name"), source: .init(documentID: id("source"), scope: fields["sourceScope"]?.scope ?? .shared), path: string("sourcePath"), actions: flag("includeActions"), replace: flag("replace"), after: after))
		case .applyTemplate:
			guard case let .array(paths) = fields["paths"] else { throw missing("paths") }
			edit = try .design(.apply(theme: id("theme"), template: id("template"), paths: paths.compactMap(\.string), actions: option("actions"), discardOverflow: flag("discardOverflow")))
		case .setTemplateLink: edit = try .design(.link(path: string("path"), theme: id("theme"), template: id("template")))
		case .clearTemplateLink: edit = try .design(.unlink(path: string("path")))
		case .addPlaylistCue, .addPlaylistPlaceholder:
			let kind: NativePlaylistEdit.NewNode = try command == .addPlaylistCue ? .cue(id("cue")) : .placeholder
			edit = try .playlist(.create(id: id("node"), parent: id("parent"), name: string("name"), kind: kind, after: after))
		case .duplicatePlaylistNode: edit = try .playlistContent(.duplicate(source: id("source"), id: id("node"), parent: id("parent"), name: string("name"), after: after, copyExpansion: flag("copyExpansion")))
		case .removePlaylistSubtree: edit = try .playlistContent(.remove(id("node"), removeExpansion: flag("removeExpansion")))
		case .setPlaylistFolder: edit = try .playlistContent(.folder(id("node"), directory: string("directory"), foreground: flag("foreground")))
		case .clearPlaylistFolder: edit = try .playlistContent(.folder(id("node"), directory: nil, foreground: false))
		case .setPlaylistPresentation: edit = try .playlistContent(.presentation(item: id("item"), presentation: id("presentation"), arrangement: arrangement))
		case .linkPlaylistContent: edit = try .playlistContent(.link(item: id("item"), source: fields["sourceStream"]?.uuid ?? id("stream"), node: id("source"), linked: id("linkedItem")))
		case .unlinkPlaylistContent: edit = try .playlistContent(.unlink(item: id("item")))
		case .savePlaylistTemplate: edit = try .playlistContent(.capture(source: id("source"), playlist: id("playlist"), name: string("name"), namespace: id("namespace"), path: fields["path"]?.string))
		case .applyPlaylistTemplate:
			let template: NativePlaylistContentEdit.Template = try fields["path"]?.string.map(NativePlaylistContentEdit.Template.path) ?? .name(string("name"))
			edit = try .playlistContent(.apply(source: id("source"), template: template, playlist: id("playlist"), namespace: id("namespace"), after: after, replace: flag("replace")))
		case .convertPlaylist: edit = try .playlistContent(.convert(playlist: id("playlist")))
		case .applyPlanningCenterSequence: edit = try .playlistContent(.sequence(item: id("item"), presentation: id("presentation"), arrangement: id("arrangement"), name: string("name"), linked: id("linkedItem")))
		case .reconcilePlaylist:
			guard let bookmark = try Data(base64Encoded: string("checkpoint")), !bookmark.isEmpty else { throw missing("checkpoint") }
			edit = try .playlistContent(.reconcile(playlist: id("playlist"), sourcePlaylist: id("sourcePlaylist"), checkpoint: bookmark, skipMissing: flag("skipMissing"), replaceExisting: flag("replaceExisting")))
		case .importPlaylist: edit = try .playlistContent(.importFile(input(), parent: id("parent"), after: after, namespace: id("namespace"), library: fields["library"]?.string, reusePresentations: flag("reusePresentations"), bindings: bindings()))
		case .setKeyMapping, .removeKeyMapping:
			let target: NativeShortcutTarget
			if let name = fields["menu"]?.string {
				target = .menu(name)
			} else if let id = fields["macro"]?.uuid {
				target = .macro(id)
			} else if let id = fields["prop"]?.uuid {
				target = .prop(id)
			} else {
				target = try .clearGroup(id("clearGroup"))
			}
			edit = .automation(command == .setKeyMapping ? .shortcut(target: target, keyboard: fields["keyboard"], midi: fields["midi"]) : .removeShortcut(target))
		case .setHotKey: edit = try .automation(.hotKey(path: string("path"), letter: fields["letter"]?.string))
		case .excludeOccurrence, .restoreOccurrence, .endRecurrence, .detachOccurrence:
			guard case let .integer(seconds) = fields["seconds"] else { throw missing("seconds") }
			let change: NativeOccurrenceEdit = switch command {
			case .excludeOccurrence:.exclude
			case .restoreOccurrence:.restore
			case .endRecurrence:.endBefore
			default: try .detach(event: id("newEvent"), includeFuture: flag("includeFuture"))
			}
			edit = try .automation(.occurrence(event: id("event"), seconds: seconds, timeZone: string("timeZone"), edit: change))
		case .addAction, .replaceAction, .addTimelineAction:
			let tokenValues: [UUID: NativeEditValue]?
			if case let .object(values) = fields["values"] {
				tokenValues = try NativeMessagePart.values(values)
			} else {
				tokenValues = nil
			}
			let spec = try NativeActionSpec(kind: option("kind"), target: fields["target"]?.uuid, item: fields["item"]?.uuid, screen: fields["screen"]?.uuid, values: tokenValues, payload: fields["payload"] ?? .object([:]), name: fields["name"]?.string, label: fields["label"], enabled: fields["enabled"] == nil ? nil : flag("enabled"), delay: fields["delay"]?.double, duration: fields["duration"]?.double)
			switch command {
			case .addAction: edit = try .action(.add(path: string("path"), action: id("action"), spec: spec, after: anchor))
			case .addTimelineAction: edit = try .action(.timeline(action: id("action"), at: number("time"), name: fields["timelineName"]?.string ?? "", spec: spec, after: anchor))
			default: edit = try .action(.replace(path: string("path"), spec: spec))
			}
		case .setCueCompletion:
			let destination: NativeCompletionDestination = try option("destination")
			let trigger: NativeCompletionTrigger = try option("trigger")
			guard (destination == .cue) == (fields["cue"] != nil), (trigger == .action) == (fields["action"] != nil), (trigger == .time) == (fields["time"] != nil) else { throw missing("trigger") }
			edit = try .automation(.completion(path: string("path"), destination: destination, cue: fields["cue"]?.uuid, trigger: trigger, action: fields["action"]?.uuid, time: fields["time"]?.double))
		case .copyEntry, .moveEntryTo:
			let source = fields["source"]?.uuid
			let method: NativeEntryEdit.Transfer = try command == .copyEntry ? .copy(id: id("id"), bindings: bindings()) : .move(references: policy())
			edit = try .entry(.transfer(method, source: source, path: string("path"), to: string("to"), after: anchor))
		case .restoreEntry:
			guard let checkpoint = try Data(base64Encoded: string("checkpoint")),!checkpoint.isEmpty else { throw missing("checkpoint") }
			edit = try .entry(.restore(path: string("path"), checkpoint: checkpoint, after: anchor))
		case .replaceEntry: edit = try .entry(.replace(path: string("path"), value: value("value")))
		case .addScreen, .bindScreen, .setOutputDisplay:
			let screen = try id("screen")
			let part = fields["part"]?.uuid ?? NativeIdentityCopy.derived(screen, "part")
			let output = try outputRoute(part)
			let enabled = try fields["enabled"] == nil ? true : flag("enabled")
			if command == .addScreen {
				edit = try .output(.add(screen: screen, name: string("name"), role: option("role"), size: .init(width: number("width"), height: number("height")), part: part, output: output, enabled: enabled))
			} else if command == .bindScreen {
				edit = .output(.bind(screen: screen, part: part, output: output, enabled: enabled))
			} else {
				edit = .output(.route(screen: screen, part: part, output: output))
			}
		case .duplicateScreen: edit = try .output(.duplicate(screen: id("screen"), id: id("id"), name: string("name")))
		case .renameScreen: edit = try .output(.rename(screen: id("screen"), name: string("name")))
		case .resizeScreen: edit = try .output(.resize(screen: id("screen"), size: .init(width: number("width"), height: number("height"))))
		case .removeScreen: edit = try .output(.remove(screen: id("screen"), references: policy()))
		case .setScreenRendering: edit = try .output(.rendering(screen: id("screen"), enabled: fields["enabled"] == .null ? nil : flag("enabled")))
		case .setScreenArrangement: edit = try .output(.arrangement(screen: id("screen"), value: value("arrangement")))
		case .setStageLayout: edit = try .output(.stage(screen: id("screen"), layout: fields["layout"]?.uuid))
		case .addLook: edit = try .output(.look(id: id("look"), name: string("name"), duration: fields["duration"]?.double ?? 0))
		case .setLookLayers: edit = try .output(.layers(look: id("look"), screen: id("screen"), settings: value("settings")))
		case .addStageLayout, .addMask, .addProp:
			let item = try id("id")
			let size = CGSize(width: fields["width"]?.int ?? 1920, height: fields["height"]?.int ?? 1080)
			let slide = fields["slide"]?.uuid ?? NativeIdentityCopy.derived(item, "slide")
			let name = try string("name")
			switch command {
			case .addMask: edit = .output(.mask(id: item, name: name, size: size))
			case .addProp: edit = try .output(.prop(id: item, collection: id("collection"), name: name, action: fields["action"]?.uuid ?? NativeIdentityCopy.derived(item, "action"), slide: slide, size: size))
			default: edit = .output(.layout(id: item, name: name, slide: slide, size: size))
			}
		case .setTestPattern:
			let location: NativeTestPatternEdit.Location?
			if let id = fields["screen"]?.uuid {
				guard fields["location"] == nil else { throw missing("location") }
				location = .screen(id)
			} else {
				location = switch fields["location"]?.string { case "all":.all;case "audience":.audience;case "stage":.stage;default: nil }
			}
			guard case let .object(properties) = fields["properties"] ?? .object([:]) else { throw missing("properties") }
			edit = try .output(.pattern(.configure(option("pattern"), properties: properties, location: location, logo: fields["logo"]?.string.flatMap(NativeTestPatternEdit.Logo.init(rawValue:)), identify: fields["identify"] == nil ? nil : flag("identify"))))
		case .resetTestPattern: edit = try .output(.pattern(.reset(option("pattern"))))
		case .arrangeScreen: edit = try .output(.arrange(screen: id("screen"), mode: option("mode"), parts: ids("parts"), size: .init(width: number("width"), height: number("height")), rows: fields["rows"]?.int, overlap: fields["overlap"]?.int))
		case .addMessage, .setMessage:
			let parts: [NativeMessagePart]?
			if case let .array(list) = fields["parts"] {
				parts = try list.enumerated().map { try NativeMessagePart($0.element, index: $0.offset) }
			} else {
				parts = nil
			}
			let options = try NativeMessageOptions(dismiss: fields["dismiss"]?.string.flatMap(NativeMessageDismiss.init(rawValue:)), seconds: fields["seconds"]?.double, network: fields["network"] == nil ? nil : flag("network"))
			if command == .addMessage {
				guard let parts else { throw missing("parts") }
				edit = try .message(.add(id: id("message"), title: string("title"), parts: parts, options: options, after: fields["after"]?.uuid))
			} else {
				edit = try .message(.update(id: id("message"), title: fields["title"]?.string, parts: parts, options: options))
			}
		case .duplicateMessage: edit = try .message(.duplicate(source: id("message"), id: id("id"), title: string("title")))
		case .removeMessage: edit = try .message(.remove(id("message")))
		case .setMessageValues:
			guard case let .object(values) = fields["values"] else { throw missing("values") }
			edit = try .message(.values(id("message"), NativeMessagePart.values(values)))
		case .addInput: edit = try .input(.add(option("kind"), id("input"), name: string("name")))
		case .renameInput: edit = try .input(.rename(option("kind"), id("input"), name: string("name")))
		case .duplicateInput: edit = try .input(.duplicate(option("kind"), id("input"), id: id("id"), name: string("name")))
		case .removeInput: edit = try .input(.remove(option("kind"), id("input"), replacement: fields["replacement"]?.uuid, references: option("references")))
		case .moveInput: edit = try .input(.move(option("kind"), id("input"), after: fields["after"]?.uuid, references: option("references")))
		case .setAudioInputMode: edit = try .input(.mode(id("input"), option("mode"), linked: fields["linked"] == nil ? [] : ids("linked")))
		case .setVideoInput: edit = try .input(.video(id("input"), settings: value("settings")))
		case .bindInput: edit = try .input(.bind(option("kind"), id("input"), source: value("source")))
		case .setCopyrightDisplay:
			let parts: [NativeCopyrightPart]?
			if case let .array(source) = fields["parts"] {
				parts = try source.map { try NativeCopyrightPart($0) }
			} else {
				parts = nil
			}
			edit = try .copyright(.init(enabled: fields["enabled"] == nil ? nil : flag("enabled"), display: fields["display"]?.string.flatMap(NativeCopyrightDisplay.Mode.init(rawValue:)), license: fields["license"]?.string, parts: parts))
		case .addRecordingPreset, .setRecordingPreset:
			let streams: [NativeRecordingStream]?
			if case let .array(rows) = fields["streams"] {
				streams = try rows.enumerated().map { try NativeRecordingStream($0.element, index: $0.offset) }
			} else {
				streams = nil
			}
			if command == .addRecordingPreset {
				guard let streams else { throw missing("streams") }
				edit = try .recording(.add(id("preset"), name: string("name"), streams: streams))
			} else {
				edit = try .recording(.update(id("preset"), name: fields["name"]?.string, streams: streams))
			}
		case .duplicateRecordingPreset: edit = try .recording(.duplicate(id("preset"), id: id("id"), name: string("name")))
		case .removeRecordingPreset: edit = try .recording(.remove(id("preset")))
		case .selectRecordingPreset: edit = try .recording(.select(fields["preset"]?.uuid, activeIDs: fields["activeIDs"] == nil ? nil : ids("activeIDs")))
		case .setRecordingOutput:
			edit = try .recording(.output(id("preset"), recording: id("recording"), folder: fields["folder"]?.string, destination: fields["destination"]?.int, channels: fields["channels"].map { try NativeChannelMap($0) }, location: fields["location"]))
		case .addDevice: edit = try .device(.add(id("device"), kind: option("kind"), name: string("name"), behavior: fields["behavior"] == nil ? nil : option("behavior")))
		case .setDevice: edit = try .device(.update(id("device"), name: fields["name"]?.string, behavior: fields["behavior"] == nil ? nil : option("behavior")))
		case .duplicateDevice: edit = try .device(.duplicate(id("device"), id: id("id"), name: string("name")))
		case .removeDevice: edit = try .device(.remove(id("device")))
		case .bindDevice: edit = try .device(.bind(id("device"), hardware: fields["hardware"], autoReconnect: fields["autoReconnect"] == nil ? nil : flag("autoReconnect")))
		case .unbindDevice: edit = try .device(.unbind(id("device")))
		case .setAudioChannelCount:
			guard let count = fields["count"]?.int else { throw missing("count") }
			edit = .digitalAudio(.count(count))
		case .setAudioBus:
			guard let index = fields["bus"]?.int else { throw missing("bus") }
			edit = try .digitalAudio(.bus(index: index, settings: value("settings")))
		case .setAudioOutput: edit = try .digitalAudio(.output(option("output"), device: fields["device"], enabled: fields["enabled"] == nil ? nil : flag("enabled")))
		case .setAudioRouting: edit = try .digitalAudio(.route(option("output"), channels: fields["channels"] == .null ? nil : NativeChannelMap(value("channels"))))
		case .setAudioChannel: edit = try .digitalAudio(.channel(option("output"), index: fields["channel"]?.int, settings: value("settings")))
		case .setResourceUrl: edit = try .resource(.url(path: string("path"), location: value("location")))
		case .setActionNotes: edit = try .action(.notes(path: string("path"), content: notes()))
		case .setDataLink: edit = try slide(.setDataLink(element: id("element"), kind: option("kind"), target: fields["target"]?.uuid, payload: fields["payload"] ?? .object([:]), occurrence: fields["occurrence"]?.string))
		case .removeDataLink: edit = try slide(.removeDataLink(element: id("element"), kind: option("kind"), occurrence: fields["occurrence"]?.string))
		case .createPreset:
			if let effects = fields["effects"] {
				edit = try .preset(.create(id: id("preset"), name: string("name"), effects: effects))
			} else {
				edit = try .preset(.favorite(id: id("preset"), name: string("name"), transition: value("transition")))
			}
		case .savePreset: edit = try .preset(.save(id: id("preset"), name: string("name"), source: id("source"), path: string("path")))
		case .applyPreset: edit = try .preset(.apply(path: string("path"), preset: id("preset")))
		case .unlinkPreset: edit = try .preset(.unlink(path: string("path")))
		case .reapplyPreset: edit = .preset(.reapply)
		case .setTransition: edit = try .preset(.transition(path: string("path"), value: value("value")))
		case .setMediaEffects: edit = try .preset(.effects(path: string("path"), value: value("effects")))
		case .setMediaProperties: edit = try .playback(.settings(path: string("path"), changes: value("settings")))
		case .setPlaybackMarker: edit = try .playback(.marker(path: string("path"), id: id("marker"), time: number("time"), color: value("color"), name: fields["name"]?.string))
		case .removePlaybackMarker: edit = try .playback(.removeMarker(path: string("path"), id: id("marker")))
		case .setTimeline:
			edit = try .timeline(.settings(duration: fields["duration"]?.double, loop: fields["loop"] == nil ? nil : flag("loop"), timecode: fields["timecode"] == nil ? nil : flag("timecode"), offset: fields["offset"]?.double))
		case .addTimelineCue: edit = try .timeline(.cue(id("cue"), at: number("time"), after: anchor))
		case .setTimelineEvent: edit = try .timeline(.event(path: string("path"), at: fields["time"]?.double, name: fields["name"]?.string, cue: fields["cue"]?.uuid))
		case .addTimelineMedia: edit = try .resource(.timelineMedia(action: id("action"), occurrence: id("occurrence"), at: number("time"), name: string("name"), source: mediaSource(), asset: fields["asset"]?.uuid, after: anchor))
		case .setSlideShow: edit = .timeline(.slideShow(seconds: fields["duration"]?.double))
		case .resizePresentation: edit = try .presentationSettings(.resize(.init(width: number("width"), height: number("height"))))
		case .setPresentationBackground: edit = try .presentationSettings(.background(enabled: flag("enabled"), color: fields["color"]))
		case .setPresentationDestination:
			guard let destination = try NativePresentationDestination(rawValue: string("destination")) else { throw missing("destination") }
			edit = .presentationSettings(.destination(destination))
		case .setSongCredits:
			let values = fields.filter { !["op", "stream", "scope", "artworkFile"].contains($0.key) }
			let artwork: NativeArtworkChange? = fields["artworkFile"].map { _ in files["artworkFile"].map(NativeArtworkChange.image) ?? .clear }
			edit = .presentationSettings(.credits(values, artwork: artwork))
		case .setElementProperties:
			let selection = try fields["elements"] == .null ? nil : ids("elements")
			let properties = try NativeElementProperties(locked: fields["locked"].map { _ in try flag("locked") }, aspectRatioLocked: fields["aspectRatioLocked"].map { _ in try flag("aspectRatioLocked") }, hidden: fields["hidden"].map { _ in try flag("hidden") }, opacity: fields["opacity"]?.double, rotation: fields["rotation"]?.double, flip: fields["flip"]?.string.flatMap(NativeElementProperties.Axis.init(rawValue:)))
			edit = try slide(.properties(elements: selection, properties))
		case .arrangeElements: edit = try slide(.arrange(elements: ids("elements"), position: option("position")))
		case .setTextMedia:
			let range = try fields["start"] == nil && fields["end"] == nil ? nil : textRange()
			edit = try .resource(.textMedia(path: string("path"), element: id("element"), range: range, source: mediaSource(), occurrence: id("occurrence"), asset: fields["asset"]?.uuid))
		case .copyActions:
			edit = try .action(.copy(path: string("path"), source: id("source"), sourcePath: string("sourcePath"), actions: fields["actions"] == nil ? nil : ids("actions"), namespace: id("namespace"), bindings: bindings(), after: anchor))
		case .repairPresentationLinks: edit = try .catalog(.repairLinks(previousPath: string("previousPath")))
		case .setField, .insertEntry:
			guard let value = fields["value"] else { throw missing("value") }
			let path = try string("path")
			edit = .field(command == .setField ? .set(path: path, value: value) : .insert(path: path, value: value, after: anchor))
		case .resetField: edit = try .field(.reset(path: string("path")))
		case .moveEntry: edit = try .field(.move(path: string("path"), after: anchor))
		case .removeEntry: edit = try .field(.remove(path: string("path")))
		case .duplicateEntry: edit = try .field(.duplicate(path: string("path"), id: id("id"), after: anchor))
		case .renamePlaylistNode: edit = try .playlist(.rename(id("node"), string("name")))
		case .setPlaylistItemHidden: edit = try .playlist(.hidden(id("item"), flag("hidden")))
		case .movePlaylistNode: edit = try .playlist(.move(id("node"), parent: id("parent"), after: after))
		case .removePlaylistNode: edit = try .playlist(.remove(id("node")))
		case .addPlaylistGroup, .addPlaylist, .addPlaylistHeader, .addPlaylistPresentation:
			let kind: NativePlaylistEdit.NewNode
			switch command {
			case .addPlaylistGroup: kind = .group
			case .addPlaylist: kind = .playlist
			case .addPlaylistHeader: kind = .header
			default: kind = try .presentation(id("presentation"), arrangement: arrangement)
			}
			edit = try .playlist(.create(id: id("node"), parent: id("parent"), name: string("name"), kind: kind, after: after))
		case .linkPlanningCenterItem: edit = try .playlist(.link(item: id("item"), presentation: id("presentation"), linkedID: id("linkedItem"), arrangement: arrangement))
		case .unlinkPlanningCenterItem: edit = try .playlist(.unlink(id("item")))
		case .setPlaylistItemArrangement: edit = try .playlist(.arrangement(item: id("item"), arrangement: arrangement))
		case .setPlaylistExpanded: edit = try .playlistExpanded(id("node"), flag("expanded"))
		case .renameTemplate: edit = try .template(.rename(id("template"), string("name")))
		case .moveTemplate: edit = try .template(.move(id("template"), after: after))
		case .setTemplateText: edit = try .template(.text(slide: id("template"), element: id("element"), content: text()))
		case .setPresentationName: edit = try .presentationName(string("name"))
		case .setCopyrightTitle: edit = try .copyrightTitle(string("title"))
		case .setNotes: edit = try .notes(string("text"))
		case .setSlideNotes: edit = try .slideNotes(actionID: id("action"), content: notes())
		case .setText: edit = try .slideText(actionID: id("action"), elementID: id("element"), content: text())
		case .moveCue: edit = try .moveCue(id("cue"), after: id("after"))
		case .transferCue: edit = try .transferCue(id("cue"), to: id("group"), after: after)
		case .renameCueGroup: edit = try .cueGroupName(id("group"), string("name"))
		case .splitCueGroup: edit = try .splitCueGroup(startingAt: id("cue"), newID: id("group"), template: id("templateGroup"), name: string("name"))
		case .setArrangementGroups: edit = try .arrangementGroups(id("arrangement"), ids("groups"))
		case .renameArrangement: edit = try .arrangementName(id("arrangement"), string("name"))
		case .addArrangement: edit = try .createArrangement(id: id("arrangement"), name: string("name"), groups: ids("groups"), select: flag("select"))
		case .duplicateArrangement: edit = try .duplicateArrangement(id("arrangement"), newID: id("newArrangement"), name: string("name"), select: flag("select"))
		case .clearDocumentActionArrangement: edit = try .clearDocumentActionArrangement(id("action"))
		case .removeMediaAction: edit = try .removeMediaAction(id("action"))
		case .removeArrangement: edit = try .removeArrangement(id("arrangement"))
		case .selectArrangement: edit = .selectedArrangement(arrangement)
		}
		return try .init(documentID: id("stream"), scope: fields["scope"]?.scope ?? .shared, edit: edit)
	}
}
