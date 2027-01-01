import Foundation
import Loro

public enum NativeFieldEdit: Codable, Equatable, Sendable {
	case set(path: String, value: NativeEditValue)
	case reset(path: String)
	case insert(path: String, value: NativeEditValue, after: String?)
	case move(path: String, after: String?)
	case remove(path: String)
	case duplicate(path: String, id: UUID, after: String?)

	var path: String {
		switch self {
		case let .set(path, _), let .reset(path), let .insert(path, _, _), let .move(path, _), let .remove(path), let .duplicate(path, _, _): path
		}
	}

	var command: NativeEditCommand {
		switch self {
		case .set: .setField
		case .reset: .resetField
		case .insert: .insertEntry
		case .move: .moveEntry
		case .remove: .removeEntry
		case .duplicate: .duplicateEntry
		}
	}
}

enum NativeEditPolicy {
	static let libraryOperation = "use a library or document operation"
	static let playlistLink = "use a playlist linking operation"
	static let fixedLibrary = "The workspace root is the Libraries folder. Edit the library list inside it."
	static let nestedLibraryOnly = "Presentation membership belongs to a library inside the Libraries folder."
	static let catalogURL = "Catalog links use a local workspace path under Libraries. External volumes and file interchange URL forms cannot identify catalog entries."
	static let connected = "connected structure requires local link or visibility operations"
	static let provider = "provider-owned data"
	static let testTone = "ProPresenter 22.2 resets test tones on reopen. Test tones are temporary routing controls."
	static let builtInPatternName = "ProPresenter 22.2 names built-in test patterns by UUID. Their stored name localization key is empty."
	static let unusedPatternSelector = "No ProPresenter 22.2 test pattern defines a selector property. Use workspace test-patterns for the controls on each pattern."
	static let fixedShadowStyle = "The only shadow style on ProPresenter 22.2 is STYLE_DROP. Set enable, color, angle, offset, radius and opacity on the shadow."
	static let discardedUDPInterface = "ProPresenter 22.2 resets the UDP interface to Any on reopen, including interfaces selected in Settings."
	static let discardedGradient = "ProPresenter 22.2 replaces Presentation background gradients with black. Use a solid color or a gradient on an element."
	static func protectedContent(owner: String, key: String) -> String? {
		if owner == "rv.data.TestPatternDocument.TestPatternData.Property", key == "selector_property" {
			return unusedPatternSelector
		}
		if owner == "rv.data.Background", key == "gradient" {
			return discardedGradient
		}
		if owner.hasPrefix("rv.data.PlanningCenter") || owner.hasPrefix("rv.data.ProviderInfo") ||
			["provider", "provider_info", "pco_plan", "planning_center", "multi_tracks_licensing"].contains(key)
		{
			return provider
		}
		if owner == "rv.data.Media" && key == "identity_schema_version" {
			return "migration metadata"
		}
		if owner == "rv.data.Media" && key == "asset_id" ||
			owner.hasPrefix("rv.data.Media.") && ["file", "source", "url"].contains(key) ||
			owner == "rv.data.FileProperties" || owner.hasPrefix("rv.data.SourceInfo")
		{
			return "media identity and adoption"
		}
		if owner == "rv.data.CommunicationDeviceLocal" && key == "connected" {
			return "connection state"
		}
		if owner == "rv.data.ProPresenterLocalWorkspace" && key == "live_audience_look" {
			return "live Look state"
		}
		if owner == "rv.data.ProPresenterWorkspace" && key == "audio_channel_count" {
			return "use set-audio-channel-count to resize local buses and routes"
		}
		if owner == "rv.data.ProPresenterWorkspace" && ["media_identity_schema_version", "bundled_theme_rollout_sequence"].contains(key) {
			return "migration metadata"
		}
		if owner == "rv.data.PlaylistNodeLocal" && key == "shell_items" {
			return "client playlist shell projection"
		}
		if key == "rtf_data" {
			return "use a text operation for rich text"
		}
		return nil
	}

	static func restriction(owner: String, key: String, value: NativeWorkspaceValue?) -> String? {
		if let reason = protectedContent(owner: owner, key: key) {
			return reason
		}
		if (owner == "rv.data.DigitalAudio.Bus" && key == "test_tone") || (owner == "rv.data.DigitalAudio.Device.Channel" && key == "tone_enable") {
			return testTone
		}
		if owner == "rv.data.DigitalAudio.Setup", key == "disable_main_output_device" {
			return "use set-audio-output so Main and its disabled state agree"
		}
		if owner == "rv.data.CommunicationDevice.UDPHardware", key == "interface_id" {
			return discardedUDPInterface
		}
		if owner == "rv.data.TestPatternDocument.TestPatternData", key == "name_localization_key" {
			return builtInPatternName
		}
		if owner == "rv.data.Graphics.Shadow", key == "style" {
			return fixedShadowStyle
		}
		if ["uuid", "id", "identity_schema_version"].contains(key) {
			return "identity"
		}
		if ["rv.data.Effect.Preset", "rv.data.Transition.Preset"].contains(owner), key == "name" {
			return "use move-document to rename a preset"
		}
		if owner == "rv.data.KeyMapping" && key == "TargetIdentifier" {
			return "keyed identity"
		}
		if owner == "rv.data.Slide" && key == "element_build_order_v2" ||
			owner == "rv.data.Slide.Element" && ["reveal_from_index", "reveal_type"].contains(key) ||
			owner == "rv.data.Slide.Element.Build" && key == "elementUUID" ||
			owner == "rv.data.Slide.Element.ChildBuild" && key == "index"
		{
			return "use a build or delivery operation"
		}
		if owner == "rv.data.Presentation.Timeline.Cue", key == "name", case let .map(event) = value, case let .map(trigger) = event["trigger_info"], trigger["__tag"] == .string("cue_id") {
			return "slide caption follows Master order"
		}
		if owner == "rv.data.Action" && key == "type" {
			return "replace the typed action"
		}
		if owner == "rv.data.PlaylistLocalDocument" || owner == "rv.data.PlaylistDocument", key == "type" {
			return "playlist kind"
		}
		if owner == "rv.data.PlaylistNodeLocal" && key == "expanded" {
			return "use set-playlist-expanded"
		}
		if owner == "rv.data.LibraryTreeDocument", key == "rootLibrary" {
			return fixedLibrary
		}
		if owner == "rv.data.Library" || owner == "rv.data.LibraryItem" {
			return libraryOperation
		}
		if owner == "rv.data.PlaylistItem.Presentation" && ["document_path", "arrangement", "arrangement_name"].contains(key) {
			return playlistLink
		}
		if owner == "rv.data.Presentation.Arrangement" && key == "group_identifiers_v2" {
			return "use set-arrangement-groups"
		}
		if owner == "rv.data.Presentation" && key == "selected_arrangement" {
			return "use select-arrangement"
		}
		if owner == "rv.data.URL" {
			return "use the owning resource field"
		}
		return nil
	}

	static func childRestriction(owner: String, name: String, mapKey: String?, field: NativeNode.Field, value: NativeWorkspaceValue?, parent: String?) -> String? {
		if parent == fixedLibrary {
			if owner == "rv.data.Library.LibraryArray", name == "libraries" {
				return libraryOperation
			}
			if owner == "rv.data.Library", name == "libraryItems" {
				return nestedLibraryOnly
			}
		}
		if owner == "rv.data.URL", parent == libraryOperation || parent == playlistLink,
		   ["external", "absolute_string", "relative_path"].contains(name)
		{
			return catalogURL
		}
		if owner == "rv.data.FileProperties", name == "remote_properties", parent == "media identity and adoption" {
			return provider
		}
		let linked = owner == "rv.data.PlaylistItem.PlanningCenter" && name == "linked_data"
		return (linked && (parent == connected || parent == provider) ? nil : parent) ?? (mapKey == name ? "keyed identity" : nil) ?? (field.isExcludedFromNativeStorage ? "obsolete storage" : restriction(owner: owner, key: name, value: value))
	}

	static func entryRestriction(_ type: String?, value: NativeWorkspaceValue) -> String? {
		guard type == "rv.data.PlaylistNode", case let .map(node) = value, case let .map(kind) = node["Kind"] else { return nil }
		for key in ["playlist", "item"] {
			if case let .map(data) = kind[key], case let .map(wrapper) = data["LinkData"] ?? data["ItemType"],
			   case let .string(tag) = wrapper["__tag"], ["planning_center", "pco_plan", "provider_info"].contains(tag)
			{
				return connected
			}
		}
		return nil
	}

	static func operations(for node: NativeNode) -> [String] {
		guard node.readOnly == nil else { return [] }
		var operations: [NativeEditCommand] = []
		if node.owner == "rv.data.DigitalAudio.Setup", node.field?.protoName == "main_output_device" {
			return []
		}
		if let index = node.oneof {
			if case let .map(values) = node.value, case let .string(member) = values["__tag"], protectedContent(owner: node.owner, key: member) != nil {
				return []
			}
			if !["rv.data.Action", "rv.data.Presentation.CueGroupPlacementNode", "rv.data.PlaylistNode", "rv.data.PlaylistNode.Item", "rv.data.PlaylistNode.Playlist", "rv.data.Action.SlideType", "rv.data.Media"].contains(node.owner),
			   index >= 0
			{
				operations += [.setField, .resetField]
			}
			return operations.map(\.rawValue)
		}
		guard let field = node.field else { return [] }
		if ["rv.data.PlaylistItem.PlanningCenter", "rv.data.PlaylistItem.Placeholder"].contains(node.owner), field.protoName == "linked_data" {
			return []
		}
		if node.owner == "rv.data.Slide.Element", ["build_in", "build_out", "childBuilds"].contains(field.protoName) {
			return []
		}
		if field.isRepeated {
			if NativeInputKind.allCases.contains(where: { $0.shared == field.protoName || $0.local == field.protoName }),
			   ["rv.data.ProPresenterWorkspace", "rv.data.ProPresenterLocalWorkspace"].contains(node.owner),!node.collection
			{
				return [NativeEditCommand.replaceEntry.rawValue]
			}
			if field.isNativeTree || ["cues", "arrangements", "node_states"].contains(field.protoName) && ["rv.data.Presentation", "rv.data.PlaylistLocalDocument"].contains(node.owner) {
				return []
			}
			if node.collection {
				var choices = [NativeEditCommand.insertEntry, .restoreEntry]
				if node.message == "rv.data.Action" {
					choices += [.addAction, .addMediaAction, .copyActions]
				}
				return choices.map(\.rawValue)
			}
			if node.index != nil {
				operations += [.moveEntry, .moveEntryTo, .copyEntry]
			}
			if node.index != nil || node.mapKey != nil {
				operations += [.removeEntry, .replaceEntry]
				if node.message == "rv.data.Action" {
					operations.append(.replaceAction)
				}
				if node.id != nil, node.index != nil {
					operations.append(.duplicateEntry)
				}
			}
		}
		if !field.isRepeated, field.oneof == nil, field.isNativeOptional {
			operations.append(.resetField)
		}
		if !field.isMessage || field.typeName == "rv.data.UUID" || !field.isRepeated && (node.value == nil || node.value == .null) {
			operations.append(.setField)
		}
		return operations.map(\.rawValue)
	}
}

enum NativeFieldEditing {
	static func apply(_ edit: NativeFieldEdit, document: LoroDoc, identity: NativeWorkspaceStream.Identity, moveToEnd: Bool = false) throws {
		let target = try NativeDocumentTraversal.resolve(edit.path, in: document, identity: identity)
		guard NativeEditPolicy.operations(for: target).contains(edit.command.rawValue) else {
			if target.readOnly == nil, edit.command == .setField, target.message != nil, !target.collection, target.value != nil {
				throw NativeEditIssue(.invalidTarget, "Edit the existing \(target.type) through its member fields.", path: edit.path)
			}
			throw NativeSemanticError.unsupportedNode(path: edit.path, kind: target.readOnly ?? "unsupported \(edit.command.rawValue) on \(target.type)")
		}
		if target.message != nil && (edit.command == .removeEntry || edit.command == .resetField) || target.oneof != nil {
			try NativeObjectEditor(document: document, identity: identity).checkReplacement(target)
		}
		let slot = try target.slot(in: document)
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		if let field = target.field, field.isAtomicList(in: builder.schema), edit.command != .insertEntry {
			return try editAtomicList(edit, target: target, field: field, document: document, identity: identity, builder: builder, moveToEnd: moveToEnd)
		}
		func anchor(_ path: String?, in list: LoroMovableList, excluding: UInt32? = nil) throws -> UInt32 {
			guard let path else { return 0 }
			let node = try NativeDocumentTraversal.resolve(path, in: document, identity: identity)
			guard case let .item(parent, index) = try node.slot(in: document), parent.id() == list.id() else {
				throw NativeSemanticError.invalidValue(path: path, expected: "a sibling occurrence in the destination list")
			}
			if let excluding, index >= excluding {
				return index
			}
			return index + 1
		}
		switch edit {
		case .reset, .set:
			if let oneof = target.oneof {
				try select(edit, in: slot, target: target, oneof: oneof, builder: builder)
				return
			}
			guard let field = target.field else { throw NativeSemanticError.invalidValue(path: edit.path, expected: "native property") }
			let replacement: NativeWorkspaceValue
			if case let .set(_, input) = edit {
				replacement = try builder.value(input, field: field, path: target.path, repeatedItem: field.isRepeated)
			} else {
				guard target.value != nil else { return }
				replacement = .null
			}
			if target.value == replacement {
				return
			}
			try assign(replacement, field: field, slot: slot, path: target.path, schema: builder.schema)
		case let .insert(_, input, after):
			guard let field = target.field else { throw NativeSemanticError.invalidValue(path: target.path, expected: "collection field") }
			let value = try builder.value(input, field: field, path: target.path, repeatedItem: true)
			let editor = NativeObjectEditor(document: document, identity: identity)
			try editor.insertEntry(value, in: target, after: after, position: 0)
			if target.message == "rv.data.CloudProPresenterScreen", let id = value.nativeID {
				let screen = try NativeScreenConfiguration(editor.resolve(target.path + "/@" + id.uuidString))
				if screen.role == .audience {
					try editor.addScreenToLooks(id)
				}
			}
		case .duplicate:
			throw NativeEditIssue(.invalidTarget, "Duplication needs workspace-level preparation.")
		case let .move(_, after):
			guard case let .item(list, index) = slot else { throw NativeSemanticError.invalidValue(path: edit.path, expected: "an ordered list entry") }
			let to = try moveToEnd ? list.len() - 1 : anchor(after, in: list, excluding: index)
			if to != index {
				try list.mov(from: index, to: to)
			}
		case .remove:
			switch slot {
			case let .item(list, index): try list.delete(pos: index, len: 1)
			case let .field(map, key) where target.mapKey != nil: try map.delete(key: key)
			default: throw NativeSemanticError.invalidValue(path: edit.path, expected: "collection entry")
			}
		}
	}

	private static func editAtomicList(_ edit: NativeFieldEdit, target: NativeNode, field: NativeNode.Field, document: LoroDoc,
	                                   identity: NativeWorkspaceStream.Identity, builder: NativeValueBuilder, moveToEnd: Bool) throws
	{
		let parent = try target.collection ? target : NativeDocumentTraversal.resolve(target.parent ?? "", in: document, identity: identity)
		guard case let .list(original) = parent.value else { throw NativeSemanticError.invalidValue(path: target.path, expected: "atomic list") }
		var values = original
		func position(after path: String?, moving: Int? = nil) throws -> Int {
			guard let path else { return 0 }
			let anchor = try NativeDocumentTraversal.resolve(path, in: document, identity: identity)
			guard anchor.parent == parent.path, let index = anchor.index else { throw NativeSemanticError.invalidValue(path: path, expected: "sibling occurrence") }
			return moving.map { $0 <= index } == true ? index : index + 1
		}
		if let index = target.index, values.indices.contains(index) {
			switch edit {
			case let .set(_, input): values[index] = try builder.value(input, field: field, path: edit.path, repeatedItem: true)
			case .remove: values.remove(at: index)
			case let .move(_, after):
				let destination = try moveToEnd ? values.count - 1 : position(after: after, moving: index)
				values.insert(values.remove(at: index), at: destination)
			default: throw NativeSemanticError.invalidValue(path: edit.path, expected: "atomic occurrence edit")
			}
		} else {
			throw NativeSemanticError.invalidValue(path: edit.path, expected: "atomic list occurrence")
		}
		if original != values {
			try assign(.list(values), field: field, slot: parent.slot(in: document), path: parent.path, schema: builder.schema)
		}
	}

	static func insert(_ value: NativeWorkspaceValue, in list: LoroMovableList, at position: UInt32, field: NativeNode.Field, path: String, schema: ProtobufSchema) throws {
		try insert(contentsOf: [value], in: list, at: position, field: field, path: path, schema: schema)
	}

	static func insert(contentsOf additions: [NativeWorkspaceValue], in list: LoroMovableList, at position: UInt32, field: NativeNode.Field, path: String, schema: ProtobufSchema) throws {
		if additions.contains(where: { $0.nativeID != nil }), case let .list(values) = try NativeWorkspaceValue(list.getDeepValue()) {
			var ids = Set(values.compactMap(\.nativeID))
			for id in additions.compactMap(\.nativeID) where !ids.insert(id).inserted {
				throw NativeSemanticError.duplicateIdentity(path: path, identity: id.uuidString)
			}
		}
		for (offset, value) in additions.enumerated() {
			let index = position + UInt32(offset)
			if let type = field.typeName, field.isMessage, type != "rv.data.UUID", try !schema.message(named: type).isNativeAtomic {
				try NativeContainerAccess.write(value, to: list.insertContainer(pos: index, child: LoroMap()), message: type)
			} else {
				try list.insert(pos: index, v: NativeContainerAccess.atomic(value))
			}
		}
	}

	private static func select(_ edit: NativeFieldEdit, in slot: NativeStorageSlot, target: NativeNode, oneof: Int, builder: NativeValueBuilder) throws {
		guard case let .field(parent, key) = slot else { throw NativeSemanticError.invalidValue(path: edit.path, expected: "native union wrapper") }
		let descriptor = try builder.schema.message(named: target.owner)
		let previous: String?
		if case let .map(fields) = target.value, case let .string(tag) = fields["__tag"] {
			previous = tag
		} else {
			previous = nil
		}
		if case .reset = edit {
			guard let previous, let wrapper = slot.map else { return }
			try wrapper.delete(key: previous)
			try wrapper.insert(key: "__tag", v: LoroValue.null)
			return
		}
		guard case let .set(_, .object(object)) = edit, object.count == 1, let (name, input) = object.first,
		      let field = descriptor.fieldsByName[name], field.protoName == name, field.oneof == oneof, !field.isExcludedFromNativeStorage
		else {
			throw NativeSemanticError.invalidValue(path: edit.path, expected: "exactly one active member of \(descriptor.oneofNames[oneof])")
		}
		if let restriction = NativeEditPolicy.protectedContent(owner: target.owner, key: name) {
			throw NativeSemanticError.unsupportedNode(path: edit.path + "/" + name, kind: restriction)
		}
		let value = try builder.value(input, field: field, path: edit.path + "/" + name)
		if previous == name, case let .map(fields) = target.value {
			guard fields[name] != value else { return }
			guard !field.isMessage || field.typeName == "rv.data.UUID" else { throw NativeSemanticError.invalidValue(path: edit.path, expected: "edit existing member fields in place") }
		}
		let wrapper = try slot.map ?? parent.insertContainer(key: key, child: LoroMap())
		if let previous, previous != name {
			try wrapper.delete(key: previous)
		}
		try wrapper.insert(key: "__tag", v: name)
		try NativeContainerAccess.insert(value, key: name, field: field, in: wrapper, schema: builder.schema)
	}

	static func assign(_ value: NativeWorkspaceValue, field: NativeNode.Field, slot: NativeStorageSlot, path: String, schema: ProtobufSchema) throws {
		func packed(_ original: LoroValue?, steps: ArraySlice<NativeStorageStep>) throws -> LoroValue {
			guard let step = steps.first else { return try NativeContainerAccess.atomic(value) }
			if case var .list(values) = original, case let .index(index) = step, values.indices.contains(Int(index)) {
				values[Int(index)] = try packed(values[Int(index)], steps: steps.dropFirst())
				return .list(value: values)
			}
			guard case let .map(map) = original, case let .key(key) = step else { throw NativeSemanticError.invalidValue(path: path, expected: "atomic native map") }
			var replacement = map
			replacement[key] = try packed(map[key], steps: steps.dropFirst())
			return .map(value: replacement)
		}
		switch slot {
		case let .field(parent, key):
			if value == .null, field.isMessage, let type = field.typeName, try !schema.message(named: type).isNativeAtomic {
				try parent.delete(key: key)
			} else {
				try NativeContainerAccess.insert(value, key: key, field: field, in: parent, schema: schema)
			}
		case let .item(list, index): try list.set(pos: index, v: NativeContainerAccess.atomic(value))
		case let .packed(map, key, route): try map.insert(key: key, v: packed(map.get(key: key)?.asValue(), steps: route[...]))
		case let .packedItem(list, index, route): try list.set(pos: index, v: packed(list.get(index: index)?.asValue(), steps: route[...]))
		case .root: throw NativeSemanticError.invalidValue(path: path, expected: "a field target")
		}
	}
}
