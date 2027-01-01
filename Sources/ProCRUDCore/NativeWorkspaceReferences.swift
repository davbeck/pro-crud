import Foundation

/// References use native identities and paths. An external file, a missing
/// workspace member and an unclassified source are distinct results.
public struct NativeWorkspaceReferences: Encodable, Sendable {
	public struct Address: Encodable, Hashable, Sendable {
		public let stream: NativeStreamKey
		public let path: String
	}

	public struct Definition: Encodable, Hashable, Sendable {
		public let address: Address
		public let kind: String
		public let parent: Address?
		public let category: String?
		public let type: String
		public let id: UUID
		public let name: String?
		public let corePath: String?
	}

	public struct Link: Encodable, Sendable {
		public enum Resolution: String, Encodable, Sendable {
			case resolved, unresolved, ambiguous, resource, clientState, builtIn
		}

		public let source: Address
		public let relation: String
		public let targetID: UUID?
		public let targetIndex: Int?
		public let targetName: String?
		public let targetPath: String?
		public let targetType: String?
		public let targetKind: String?
		public let parentID: UUID?
		public let resolution: Resolution
		public let destinations: [Address]
	}

	public struct Gap: Encodable, Sendable {
		public let source: Address
		public let reason: String
	}

	public let workspaceID: UUID
	public let definitions: [Definition]
	public let links: [Link]
	public let uninspected: [Gap]

	public init(snapshot: NativeWorkspaceSnapshot) throws {
		try self.init(workspaceID: snapshot.workspaceID, slices: snapshot.streams.map { try NativeReferenceSlice($0) })
	}

	/// Inspect the same source paths as the dependency index without
	/// classifying UI coverage differences as unsafe dependency reads.
	static func coverageGaps(in snapshot: NativeWorkspaceSnapshot, controls: NativeEditorControls) throws -> [Gap] {
		try snapshot.streams.flatMap { try NativeReferenceSlice($0, controls: controls).gaps }
	}

	public func inbound(to address: Address) -> [Link] {
		links.filter { $0.destinations.contains(address) }
	}

	public func outbound(from address: Address) -> [Link] {
		links.filter { $0.source == address }
	}

	fileprivate init(workspaceID: UUID, slices: [NativeReferenceSlice]) {
		self.workspaceID = workspaceID
		definitions = slices.flatMap(\.definitions)
		uninspected = slices.flatMap(\.gaps)
		let byID = Dictionary(grouping: definitions, by: \.id)
		let inputRows = Dictionary(grouping: definitions.filter { $0.kind == "Workspace" && $0.address.stream.scope == .shared }, by: \.type)
		let byName = Dictionary(grouping: definitions.filter { $0.name?.isEmpty == false }, by: { $0.name ?? "" })
		let byPath = Dictionary(grouping: definitions.filter { $0.corePath != nil }, by: { $0.corePath ?? "" })
		links = slices.flatMap { slice in
			slice.edges.map { edge in
				var candidates: [Definition] = []
				if let index = edge.index, let type = edge.type {
					let rows = inputRows[type] ?? []
					if rows.indices.contains(index) {
						candidates = [rows[index]]
					}
				} else if let id = edge.id {
					candidates = byID[id] ?? []
				} else if let path = edge.path {
					candidates = byPath[path] ?? []
				} else if let name = edge.name {
					candidates = byName[name] ?? []
				}
				if let type = edge.type {
					candidates.removeAll { $0.type != type }
				}
				if let kind = edge.kind {
					candidates.removeAll { $0.kind != kind }
				}
				if let category = edge.category {
					candidates.removeAll { $0.category != category }
				}
				if let parent = edge.parent {
					let owners = Set((byID[parent] ?? []).map(\.address))
					candidates.removeAll { candidate in candidate.parent.map(owners.contains) != true }
				}
				if let owner = edge.document {
					candidates.removeAll { $0.address.stream.documentID != owner }
				}
				if edge.type == "Graphics.Element", let list = edge.source.path.range(of: "/elements/", options: .backwards) {
					let prefix = edge.source.path[...].prefix(upTo: list.upperBound)
					candidates.removeAll { $0.address.stream != edge.source.stream || !$0.address.path.hasPrefix(prefix) }
				}
				if let catalogPath = edge.catalogPath {
					let owners = Set((byPath[catalogPath] ?? []).map(\.id))
					candidates.removeAll { !owners.contains($0.address.stream.documentID) }
				}
				if let scope = edge.scope {
					candidates.removeAll { $0.address.stream.scope != scope }
				} else if edge.source.stream.scope == .shared {
					candidates.removeAll { $0.address.stream.scope == .client }
				}
				let resolution: Link.Resolution = edge.role ?? (candidates.count == 1 ? .resolved : candidates.isEmpty ? .unresolved : .ambiguous)
				return Link(source: edge.source, relation: edge.relation, targetID: edge.id ?? (edge.index == nil ? nil : candidates.first?.id), targetIndex: edge.index, targetName: edge.name, targetPath: edge.path,
				            targetType: edge.type, targetKind: edge.kind, parentID: edge.parent, resolution: resolution, destinations: candidates.map(\.address))
			}
		}
	}
}

private struct NativeReferenceSlice {
	typealias Index = NativeWorkspaceReferences
	struct Edge {
		let source: Index.Address
		let relation: String
		var id: UUID?
		var name: String?
		var path: String?
		var type: String?
		var kind: String?
		var category: String?
		var parent: UUID?
		var document: UUID?
		var catalogPath: String?
		var role: Index.Link.Resolution?
		var scope: NativeWorkspaceStream.Scope?
		var index: Int?
	}

	let identity: NativeWorkspaceStream.Identity
	var definitions: [Index.Definition] = []
	var edges: [Edge] = []
	var gaps: [Index.Gap] = []
	private var playlistTargets: [String: (kind: String, parent: UUID?)] = [:]
	private var tokenOwners: [String: UUID] = [:]

	init(_ stream: NativeWorkspaceStream, controls: NativeEditorControls? = nil) throws {
		try Task.checkCancellation()
		identity = stream.identity
		if let path = identity.corePath {
			definitions.append(.init(address: address("/root"), kind: identity.kind, parent: nil, category: nil, type: identity.kind, id: identity.documentID,
			                         name: identity.kind == "Theme" ? String(path.dropLast("/Theme".count)) : path.split(separator: "/").last.map(String.init), corePath: path))
		}
		do {
			let document = try stream.verifiedDocument()
			var traversal = try NativeDocumentTraversal(identity: identity, document: document)
			var pairedPaths: [String: String] = [:]
			var themeIDs: [String: UUID] = [:]
			try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
				if let issue = controls?.observation(node, kind: identity.kind) {
					gaps.append(.init(source: address(node.path), reason: issue))
				}
				guard !node.collection, let value = node.value, value != .null else { return }
				if let kind = NativeInputKind.reference(node), let key = node.field?.protoName {
					try edges.append(.init(source: address(node.path), relation: key, type: kind.definition, kind: "Workspace", scope: .shared, index: value.int(at: node.path)))
				}
				guard let message = node.message else { return }
				let type = String(message.dropFirst("rv.data.".count))
				if type == "UUID" {
					guard let id = try? value.uuid(at: node.path) else {
						gaps.append(.init(source: address(node.path), reason: "Invalid native UUID."))
						return
					}
					try record(id: id, node: node, pairedPaths: pairedPaths, themeID: themeIDs[node.parent ?? ""])
				} else if case let .map(object) = value {
					if type == "TemplateIdentification" {
						if let owner = try object.optional("uuid")?.uuid(at: node.path) {
							themeIDs[node.path] = owner
						} else if case let .string(name) = object["name"], !name.isEmpty {
							pairedPaths[node.path] = name + "/Theme"
						}
					}
					try record(object, node: node, type: type, pairedPaths: &pairedPaths)
				}
			}
			gaps += traversal.unknown.map { .init(source: address($0.path), reason: $0.message) }
		} catch {
			gaps.append(.init(source: address("/root"), reason: String(describing: error)))
		}
	}

	func address(_ path: String) -> Index.Address {
		.init(stream: identity.key, path: path)
	}

	private mutating func record(_ object: [String: NativeWorkspaceValue], node: NativeNode, type: String, pairedPaths: inout [String: String]) throws {
		let path = node.path
		if type == "Action", case let .integer(code) = object["type"],
		   let kind = NativeActionKind.allCases.first(where: { $0.code == code }), kind.member == "playlist_item", let target = kind.target,
		   case let .map(data) = object["ActionTypeData"], case let .map(payload) = data["playlist_item"]
		{
			playlistTargets[path + "/ActionTypeData/playlist_item"] = try (target.kind, payload.optional("playlist_uuid")?.uuid(at: path))
		}
		if type == "Message", let id = node.id, case let .string(body) = object["message_text"] {
			for reference in NativeMessageBody.references(in: body) {
				edges.append(.init(source: address(path + "/message_text"), relation: "message_text", id: reference.id, type: "Message.Token", parent: id, document: identity.documentID))
			}
		}
		if type == "Action.MessageType", case let .map(identifier) = object["message_identificaton"], let message = try identifier.optional("parameter_uuid")?.uuid(at: path) {
			tokenOwners[path + "/content"] = message
		} else if type == "LocalMessage", let message = node.id {
			tokenOwners[path + "/token_values"] = message
		}
		if type == "URL", let value = node.value {
			guard let (root, raw) = value.localResource else {
				if case let .map(storage) = object["Storage"], case let .string(tag) = storage["__tag"], case let .string(raw) = storage[tag] {
					edges.append(.init(source: address(path), relation: "url", path: raw, role: .resource))
				} else if case let .map(relative) = object["RelativeFilePath"], case let .map(external) = relative["external"], case let .string(raw) = external["path"] {
					edges.append(.init(source: address(path), relation: "external", path: raw, role: .resource))
				}
				return
			}
			if let reference = value.catalogResource(kind: identity.kind) {
				edges.append(.init(source: address(path), relation: node.field?.protoName ?? "url", path: reference.path, type: reference.kind))
			} else if node.owner != "rv.data.Library" {
				edges.append(.init(source: address(path), relation: "local:\(root)", path: raw, role: .resource))
			}
			return
		}
		if type == "PlaylistItem.Presentation" || type == "ProAudienceLook.ProScreenLook" {
			let reference = (object["document_path"] ?? object["template_document_file_path"])?.catalogResource(kind: identity.kind)
			pairedPaths[path] = reference?.path
		}
		if type == "CollectionElementType" || type == "KeyMapping.CollectionElementTypeKey" {
			let id = try object.optional("parameter_uuid")?.uuid(at: path)
			let name = try object.optional("parameter_name")?.text(at: path)
			if id != nil || name?.isEmpty == false {
				let parent = try object.optional("parent_collection")?.object(at: path).optional("parameter_uuid")?.uuid(at: path)
				let prop = path.hasSuffix("/prop/identification") || path.hasSuffix("/prop_identifier")
				let assignment = identity.kind == "Workspace" && path.hasPrefix("/root/stage_layout_mappings/") && path.hasSuffix("/layout")
				edges.append(.init(source: address(path), relation: "collection", id: id, name: name, type: assignment ? "Slide" : Self.collectionType(path), kind: assignment ? "Stage" : prop ? "Props" : nil, parent: parent))
			}
		}
		for (id, name, target) in Self.namedPairs[type] ?? [] where object.optional(id) == nil {
			if case let .string(value) = object[name], !value.isEmpty {
				var link = Edge(source: address(path + "/" + name), relation: name, name: value, type: target, catalogPath: pairedPaths[path])
				if let playlist = playlistTargets[path] {
					link.kind = playlist.kind
					link.category = id == "playlist_uuid" ? "playlist" : "item"
					link.parent = id == "item_uuid" ? playlist.parent : nil
				}
				edges.append(link)
			}
		}
		guard let id = node.id, object["uuid"] != nil || object["id"] != nil || type == "ProMask", type != "Presentation" else { return }
		if type == "Presentation.CueGroupPlacementNode" {
			if case let .map(kind) = object["Kind"], kind["__tag"] == .string("cue") {
				edges.append(.init(source: address(path + "/uuid"), relation: "placement", id: id, type: "Cue", document: identity.documentID))
				return
			}
		}
		// A horizontal blend still saves empty top and bottom descriptors
		// with fresh UUIDs. They have no hardware targets.
		if type == "EdgeBlend.Screen", ["top_screen", "bottom_screen"].contains(node.field?.protoName),
		   object["radius"] == .number(0), object["intensity"] == .number(0)
		{
			return
		}
		if let target = Self.mirrors[type] {
			let scope: NativeWorkspaceStream.Scope? = type.hasPrefix("Recording.") ? (path.hasPrefix("/root/record_settings/active_local_preset") ? .client : .shared) : nil
			edges.append(.init(source: address(path), relation: type, id: id, type: target,
			                   role: type == "PlaylistNodeLocal" || type == "PlaylistLocal" ? .clientState : nil, scope: scope))
		} else if type != "Effect" {
			var parent = node.parent
			if ["Cue", "MacrosDocument.Macro", "Message.Token"].contains(type), let list = parent, let slash = list.lastIndex(of: "/") {
				parent = String(list[..<slash])
			}
			let category = try object.optional("Kind")?.object(at: path).optional("__tag")?.text(at: path)
			definitions.append(.init(address: address(path), kind: identity.kind, parent: parent.map(address), category: category, type: type, id: id, name: node.name, corePath: nil))
		}
	}

	private mutating func record(id: UUID, node: NativeNode, pairedPaths: [String: String], themeID: UUID?) throws {
		guard let key = node.field?.protoName, !["id", "uuid", "parameter_uuid"].contains(key) else { return }
		let parent = node.parent ?? ""
		var edge = Edge(source: address(node.path), relation: key, id: id, type: Self.referenceTypes[key])
		if node.owner == "rv.data.Presentation" || node.owner == "rv.data.Presentation.Arrangement" || Self.localKeys.contains(key) {
			edge.document = identity.documentID
		}
		if let playlist = playlistTargets[parent] {
			edge.kind = playlist.kind
			edge.category = key == "playlist_uuid" ? "playlist" : "item"
			edge.parent = key == "item_uuid" ? playlist.parent : nil
		}
		if key == "token_id", let slash = parent.lastIndex(of: "/") {
			edge.parent = tokenOwners[String(parent[..<slash])]
		}
		if key == "test_pattern_id", NativeTestPattern.catalog.contains(where: { $0.id == id.uuidString }) {
			edge.role = .builtIn
		}
		if key == "asset_id" {
			edge.role = .resource
		}
		if node.owner == "rv.data.Recording.Stream.Destination.Resi", ["destination_group_id", "encoder_profile_id"].contains(key) {
			// The destination stores links to the provider's configuration.
			edge.role = .resource
			edge.type = key == "destination_group_id" ? "Resi.DestinationGroup" : "Resi.EncoderProfile"
		}
		if key == "slide_uuid" {
			edge.document = themeID
		}
		if key == "arrangement" || key == "template_slide_uuid" || key == "slide_uuid" {
			edge.catalogPath = pairedPaths[parent]
		}
		if key == "application_group_identifier" {
			edge.type = "Group"
		}
		if node.owner == "rv.data.TriggerSource.Playlist" {
			edge.type = "PlaylistNode"
		}
		edges.append(edge)
	}

	private static let mirrors = [
		"ProPresenterScreen": "CloudProPresenterScreen", "VideoInput": "CloudVideoInput", "AudioInput": "CloudAudioInput",
		"PlaylistNodeLocal": "PlaylistNode", "PlaylistLocal": "PlaylistNode", "LocalTimer": "Timer", "LocalMessage": "Message",
		"CommunicationDeviceLocal": "CommunicationDeviceCloud", "Recording.LocalPreset": "Recording.Preset", "Recording.LocalStream": "Recording.Stream",
		"TemplateIdentification": "Theme", "Action.LayerIdentification": "Layer", "EdgeBlend.Screen": "Screen",
	]
	private static let namedPairs = [
		"Slide.Element.DataLink.AlternateElementText": [("other_element_uuid", "other_element_name", "Graphics.Element")],
		"Slide.Element.DataLink.AlternateElementFill": [("other_element_uuid", "other_element_name", "Graphics.Element")],
		"Slide.Element.DataLink.VisibilityLink.Condition.ElementVisibility": [("other_element_uuid", "other_element_name", "Graphics.Element")],
		"Slide.Element.DataLink.TimerText": [("timer_uuid", "timer_name", "Timer")],
		"Slide.Element.DataLink.VisibilityLink.Condition.TimerVisibility": [("timer_uuid", "timer_name", "Timer")],
		"Slide.Element.DataLink.OutputScreen": [("screen_id", "screen_name", "CloudProPresenterScreen")],
		"Action.PlaylistItemType": [("playlist_uuid", "playlist_name", "PlaylistNode"), ("item_uuid", "item_name", "PlaylistNode")],
		"PlaylistItem.Presentation": [("arrangement", "arrangement_name", "Presentation.Arrangement")],
		"TemplateIdentification": [("uuid", "name", "Theme"), ("slide_uuid", "slide_name", "Slide")],
	]
	private static let localKeys: Set<String> = ["cue_id", "elementUUID", "element_build_order_v2", "other_element_uuid", "completion_target_uuid", "completion_action_uuid", "group_identifiers_v2"]
	private static let referenceTypes = [
		"completion_target_uuid": "Cue", "completion_action_uuid": "Action", "mask_uuid": "ProMask", "pro_screen_uuid": "CloudProPresenterScreen", "screen_id": "CloudProPresenterScreen", "specific_screen": "CloudProPresenterScreen",
		"timer_uuid": "Timer", "macro_id": "MacrosDocument.Macro", "prop_cue_uuid": "Cue", "token_id": "Message.Token",
		"playlist_uuid": "PlaylistNode", "playlist_item_uuid": "PlaylistNode", "item_uuid": "PlaylistNode",
		"selected_arrangement": "Presentation.Arrangement", "arrangement": "Presentation.Arrangement",
		"presentation_uuid": "Presentation", "cue_id": "Cue", "group_identifiers_v2": "Presentation.CueGroupPlacementNode",
		"elementUUID": "Graphics.Element", "other_element_uuid": "Graphics.Element", "template_slide_uuid": "Slide", "slide_uuid": "Slide",
		"test_pattern_id": "TestPatternDocument.TestPatternData", "original_look_uuid": "ProAudienceLook",
		"effects_preset_uuid": "Effect.Preset", "selected_effect_preset_uuid": "Effect.Preset", "favorite_uuid": "Transition.Preset",
		"layer_preset_uuid": "Layer.Preset", "asset_id": "MediaAsset",
	]

	private static func collectionType(_ path: String) -> String? {
		for (suffix, type) in [
			("/prop/identification/parent_collection", "PropDocument.PropCollection"), ("/macro/identification/parent_collection", "MacrosDocument.MacroCollection"),
			("/mask/identification", "ProMask"), ("/screen", "CloudProPresenterScreen"), ("/timer_identification", "Timer"), ("/timer_identifier", "Timer"), ("/macro/identification", "MacrosDocument.Macro"),
			("/macro_identifier", "MacrosDocument.Macro"), ("/prop/identification", "Cue"), ("/prop_identifier", "Cue"),
			("/clear_group/identification", "ClearGroupsDocument.ClearGroup"), ("/clear_group_identifier", "ClearGroupsDocument.ClearGroup"),
			("/presentation_document/identification", "Presentation"), ("/layout", "Stage.Layout"), ("/audience_look/identification", "ProAudienceLook"),
			("/message_identificaton", "Message"), ("/device_identification", "CommunicationDeviceCloud"),
			("/cue_identifier", "Cue"), ("/group_identifier", "Group"), ("/preset_identification", "Recording.Preset"),
		] where path.hasSuffix(suffix) {
			return type
		}
		return nil
	}
}

extension NativeWorkspaceValue {
	var localResource: (root: Int64, path: String)? {
		guard case let .map(url) = self, case let .map(relative) = url["RelativeFilePath"], relative["__tag"] == .string("local"),
		      case let .map(local) = relative["local"], case let .integer(root) = local["root"], case let .string(path) = local["path"] else { return nil }
		return (root, path)
	}

	func catalogResource(kind: String) -> (kind: String, path: String)? {
		guard let (root, raw) = localResource, root == 10 || (root == 12 && kind == "Workspace") else { return nil }
		if raw.hasPrefix("Libraries/"), raw.hasSuffix(".pro") {
			return ("Presentation", String(raw.dropFirst("Libraries/".count).dropLast(4)))
		}
		if raw.hasPrefix("Themes/"), raw.hasSuffix("/Theme") {
			return ("Theme", String(raw.dropFirst("Themes/".count)))
		}
		return nil
	}
}

extension NativeWorkspaceReferences {
	/// Compare final graphs, allowing stale links that already existed and are
	/// unrelated to the requested changes. A deletion requires complete reads.
	static func validate(before: NativeWorkspaceSnapshot, after: NativeWorkspaceSnapshot, changed: Set<NativeStreamKey>) throws {
		guard !changed.isEmpty else { return }
		let oldSlices = try before.streams.map { try NativeReferenceSlice($0) }
		let original = Dictionary(uniqueKeysWithValues: oldSlices.map { ($0.identity.key, $0) })
		let newSlices = try after.streams.map { stream in
			if !changed.contains(stream.identity.key), let previous = original[stream.identity.key] {
				return previous
			}
			return try NativeReferenceSlice(stream)
		}
		let old = Self(workspaceID: before.workspaceID, slices: oldSlices)
		let new = Self(workspaceID: after.workspaceID, slices: newSlices)
		let catalogs = Set(oldSlices.filter { $0.identity.kind == "LibraryData" }.map(\.identity.key))
		try old.validateChanges(to: new, changed: changed, catalogs: catalogs)
	}

	/// An unchanged URL may still resolve after its former owner moved or
	/// was removed. LibraryData rows describe membership, not consumers.
	private func validateCatalogLinks(to new: Self, removedPaths: Set<String>, excluding catalogs: Set<NativeStreamKey>) throws {
		guard !removedPaths.isEmpty else { return }
		let previous = Dictionary(grouping: links.filter {
			$0.targetPath.map(removedPaths.contains) == true && $0.resolution == .resolved && !catalogs.contains($0.source.stream)
		}, by: \.source)
		for link in new.links where link.resolution == .resolved {
			guard let path = link.targetPath, let old = previous[link.source]?.first(where: {
				$0.targetPath == path && $0.targetType == link.targetType
			}), old.destinations != link.destinations else { continue }
			throw NativeEditIssue(.invalidReference, "Reusing \(path) would redirect an existing \(link.relation) link. Remap or remove its consumer first.",
			                      path: "/streams/\(link.source.stream.documentID)/\(link.source.stream.scope)\(link.source.path)")
		}
	}

	private struct Identity: Hashable {
		let owner: NativeStreamKey
		let type: String
		let id: UUID

		init(_ definition: Definition) {
			owner = definition.address.stream
			type = definition.type
			id = definition.id
		}
	}

	private struct Selector: Hashable {
		let stream: NativeStreamKey
		let relation: String
		let id: UUID?
		let path: String?
		let name: String?
		let type: String?
		let kind: String?
		let parentID: UUID?
		let index: Int?

		init(_ link: Link) {
			stream = link.source.stream
			relation = link.relation
			id = link.targetID
			path = link.targetPath
			name = id == nil ? link.targetName : nil
			type = link.targetType
			kind = link.targetKind
			parentID = link.parentID
			index = link.targetIndex
		}
	}

	private func validateChanges(to new: Self, changed: Set<NativeStreamKey>, catalogs: Set<NativeStreamKey>) throws {
		// Preset references use a workspace-wide definition ID distinct
		// from the UUID of the stream that contains it.
		var presetIDs = Set<UUID>()
		for entry in new.definitions where entry.type == "Effect.Preset" || entry.type == "Transition.Preset" {
			guard presetIDs.insert(entry.id).inserted else {
				throw NativeSemanticError.duplicateIdentity(path: entry.address.path, identity: entry.id.uuidString)
			}
		}
		let oldIDs = Dictionary(grouping: definitions, by: Identity.init)
		let newIDs = Dictionary(grouping: new.definitions, by: Identity.init)
		for definition in new.definitions where changed.contains(definition.address.stream) {
			let key = Identity(definition)
			if (newIDs[key]?.count ?? 0) > max(1, oldIDs[key]?.count ?? 0) {
				throw NativeSemanticError.duplicateIdentity(path: definition.address.path, identity: definition.id.uuidString)
			}
		}
		let removed = definitions.filter { old in
			let key = Identity(old)
			guard let candidates = newIDs[key] else { return true }
			if candidates.count < (oldIDs[key]?.count ?? 0) {
				return true
			}
			return old.corePath != nil && !candidates.contains(where: { $0.corePath == old.corePath })
		}
		let gaps = Set(uninspected.map(\.source))
		if let gap = new.uninspected.first(where: { !gaps.contains($0.source) }) {
			throw NativeSemanticError.unsupportedNode(path: gap.source.path, kind: gap.reason)
		}
		if !removed.isEmpty, let gap = (uninspected + new.uninspected).first {
			throw NativeSemanticError.unsupportedNode(path: "/streams/\(gap.source.stream.documentID)\(gap.source.path)", kind: "incomplete reference inspection: \(gap.reason)")
		}
		let removedIDs = Set(removed.map(\.id))
		let removedPaths = Set(removed.compactMap(\.corePath))
		try validateCatalogLinks(to: new, removedPaths: removedPaths, excluding: catalogs)
		let removedNames = Set(removed.compactMap(\.name))
		var prior = Dictionary(grouping: links.filter { $0.resolution == .unresolved || $0.resolution == .ambiguous }, by: Selector.init).mapValues(\.count)
		for link in new.links where link.resolution == .unresolved || link.resolution == .ambiguous {
			let key = Selector(link)
			let affected = key.id.map(removedIDs.contains) == true || key.path.map(removedPaths.contains) == true || key.name.map(removedNames.contains) == true
			if !affected, let count = prior[key], count > 0 {
				prior[key] = count - 1
				continue
			}
			let target = key.id?.uuidString ?? key.path ?? key.name ?? key.relation
			throw NativeEditIssue(.invalidReference, "\(link.resolution.rawValue) \(key.relation) reference to \(target). Relink or remove its consumer in the same batch.",
			                      path: "/streams/\(link.source.stream.documentID)/\(link.source.stream.scope)\(link.source.path)")
		}
	}
}

extension NativeWorkspaceReferences {
	/// Use the same foreign-key and client-mirror catalog for discovery and
	/// final graph validation. Name-only links also depend on the path.
	static func relation(_ node: NativeNode) -> String? {
		NativeReferenceSlice.relation(node)
	}
}

private extension NativeReferenceSlice {
	static func relation(_ node: NativeNode) -> String? {
		guard let field = node.field else { return nil }
		if let input = NativeInputKind.reference(node) {
			return input.definition + " position"
		}
		let owner = String(node.owner.dropFirst("rv.data.".count))
		let key = field.protoName
		if key == "message_text" && owner == "Message" {
			return "Message.Token"
		}
		if field.typeName == "rv.data.URL" {
			return "catalog or resource"
		}
		if field.typeName == "rv.data.CollectionElementType" || field.typeName == "rv.data.KeyMapping.CollectionElementTypeKey" {
			return collectionType(node.path) ?? "collection"
		}
		if field.typeName == "rv.data.UUID" {
			if key == "id" || key == "uuid" {
				return mirrors[owner]
			}
			if key == "application_group_identifier" {
				return "Group"
			}
			if key == "parameter_uuid" {
				return collectionType(node.parent ?? "") ?? "collection"
			}
			return referenceTypes[key] ?? "workspace identity"
		}
		return namedPairs[owner]?.first { $0.1 == key }?.2
	}
}
