import Foundation

public enum NativePlaybackEdit: Codable, Sendable, Equatable {
	case settings(path: String, changes: NativeEditValue)
	case marker(path: String, id: UUID, time: Double, color: NativeEditValue, name: String?)
	case removeMarker(path: String, id: UUID)
}

extension NativeWorkspaceDraft {
	mutating func playback(_ edit: NativePlaybackEdit, key: NativeStreamKey) throws {
		let identity = try stream(key).identity
		try mutate(key) { document in
			let editor = NativeObjectEditor(document: document, identity: identity)
			switch edit {
			case let .settings(path, changes):
				try editor.adjustMedia(path: path, changes: changes)
			case let .marker(path, id, time, color, name):
				guard time.isFinite, time >= 0 else { throw NativeSemanticError.invalidValue(path: path, expected: "nonnegative seconds") }
				let builder = try NativeValueBuilder(schema: .nativeWorkspace())
				let fields: [String: NativeWorkspaceValue] = try ["time": .number(time), "color": builder.color(color, path: path + "/color"), "name": name.map(NativeWorkspaceValue.string) ?? .null]
				try editor.changeMarker(path: path, id: id, changes: fields)
			case let .removeMarker(path, id):
				try editor.changeMarker(path: path, id: id, changes: nil)
			}
		}
		if case let .marker(_, id, _, _, _) = edit {
			assigned["marker"] = id
		}
	}
}

private extension NativeObjectEditor {
	/// The inspector edits the active type's settings. Never re-create its source
	/// or implicitly replace an effects preset when changing a crop or a gain.
	func adjustMedia(path: String, changes: NativeEditValue) throws {
		let media = try resolve(path, as: "rv.data.Media")
		let properties = try media.value?.object(at: path).required("TypeProperties", at: path).tagged(at: path)
		guard let properties, case let .object(updates) = changes, !updates.isEmpty,
		      Set(updates.keys).isSubset(of: ["drawing", "video", "audio", "transport"])
		else { throw NativeSemanticError.invalidValue(path: path, expected: "a media occurrence and drawing, video, audio or transport changes") }
		let builder = try NativeValueBuilder(schema: .nativeWorkspace())
		for group in updates.keys.sorted() {
			let location = path + "/TypeProperties/" + properties.tag + "/" + group
			guard case let .object(fields) = updates[group], !fields.isEmpty else {
				throw NativeSemanticError.invalidValue(path: location, expected: "at least one property")
			}
			let node = try resolve(location, as: "rv.data.Media." + group.capitalized + "Properties")
			guard let type = node.message, let value = node.value else { throw NativeSemanticError.invalidValue(path: location, expected: "active media settings") }
			let original = try value.object(at: location)
			var settings = try builder.mediaChanges(fields, original: original, type: type, path: location)
			if group == "drawing" {
				try Self.orientCrop(&settings, original: original, input: fields["crop_insets"], path: location)
			}
			if group == "transport" {
				try Self.checkTransport(original.merging(settings) { _, new in new }, path: location)
			}
			try update(settings, at: node)
		}
	}

	/// Insets use the displayed edges. Undo the old flips, turn the source, then
	/// apply the new flips. Explicit edge values refer to the final orientation.
	static func orientCrop(_ changes: inout [String: Value], original: [String: Value], input: NativeEditValue?, path: String) throws {
		guard case var .map(insets) = original["crop_insets"], input != .null,
		      ["flipped_horizontally", "flipped_vertically", "native_rotation"].contains(where: { changes[$0] != nil && changes[$0] != original[$0] })
		else { return }
		func flip(_ fields: [String: Value]) {
			if fields["flipped_horizontally"] == .boolean(true) {
				(insets["left"], insets["right"]) = (insets["right"], insets["left"])
			}
			if fields["flipped_vertically"] == .boolean(true) {
				(insets["top"], insets["bottom"]) = (insets["bottom"], insets["top"])
			}
		}
		let final = original.merging(changes) { _, new in new }
		let before = try original.optional("native_rotation")?.int(at: path) ?? 0
		let after = try final.optional("native_rotation")?.int(at: path) ?? 0
		guard [0, 90, 180, 270].contains(before) else { throw NativeSemanticError.unsupportedNode(path: path + "/native_rotation", kind: "unknown rotation") }
		flip(original)
		for _ in 0 ..< ((after - before + 360) % 360) / 90 {
			(insets["top"], insets["right"], insets["bottom"], insets["left"]) = (insets["left"], insets["top"], insets["right"], insets["bottom"])
		}
		flip(final)
		if case let .object(explicit) = input, case let .map(values) = changes["crop_insets"] {
			for key in explicit.keys {
				insets[key] = values[key]
			}
		}
		changes["crop_insets"] = .map(insets)
	}

	static func checkTransport(_ fields: [String: Value], path: String) throws {
		if case let .number(start) = fields["in_point"], case let .number(end) = fields["out_point"], start > end {
			throw NativeSemanticError.invalidValue(path: path, expected: "in_point no later than out_point")
		}
	}

	/// Native markers are a chronological movable list. Reposition an existing
	/// map by UUID, preserving its actions, nested IDs and unedited fields.
	func changeMarker(path: String, id: UUID, changes: [String: Value]?) throws {
		let node = try resolve(path, as: "rv.data.Action.MediaType")
		let location = path + "/markers"
		guard let media = try node.value?.object(at: path) else { throw NativeSemanticError.invalidValue(path: path, expected: "media action") }
		var list = try media.optional("markers")?.array(at: location) ?? []
		let matches = list.indices.filter { list[$0].nativeID == id }
		guard matches.count <= 1 else { throw NativeSemanticError.duplicateIdentity(path: location, identity: id.uuidString) }
		if let changes {
			let index = matches.first ?? list.count
			let previous: [String: Value] = try matches.first.map { try list[$0].object(at: location) } ?? ["uuid": .string(id.uuidString), "actions": .list([])]
			let entry = Value.map(previous.merging(changes) { _, new in new })
			if index == list.count {
				list.append(entry)
			} else {
				list[index] = entry
			}
			let timed = try list.map { item -> (entry: Value, time: Double) in
				guard case let .number(time) = try item.object(at: location)["time"] else { throw NativeSemanticError.invalidValue(path: location, expected: "marker seconds") }
				return (item, time)
			}
			list = timed.sorted { $0.time < $1.time }.map(\.entry)
		} else {
			guard let index = matches.first else { throw NativeSemanticError.missingReference(path: location, identity: id.uuidString) }
			list.remove(at: index)
		}
		try update(["markers": .list(list)], at: node)
	}
}

private extension NativeValueBuilder {
	/// Fields in a rectangle or edge inset are partial edits too. Lists, such
	/// as channel assignments, are supplied as a complete ordered selection.
	func mediaChanges(_ changes: [String: NativeEditValue], original: [String: Value], type: String, path: String) throws -> [String: Value] {
		let descriptor = try schema.message(named: type)
		var result: [String: Value] = [:]
		for (key, input) in changes {
			let target = path + "/" + key
			guard let field = descriptor.fieldsByName[key], field.protoName == key, !field.isExcludedFromNativeStorage,
			      !["effects", "selected_effect_preset_uuid"].contains(key)
			else { throw NativeSemanticError.unsupportedNode(path: target, kind: "unknown property or effect selection") }
			if case let .map(existing) = original[key], case let .object(children) = input,
			   let childType = field.typeName, field.isMessage, !field.isRepeated
			{
				let patch = try mediaChanges(children, original: existing, type: childType, path: target)
				result[key] = .map(existing.merging(patch) { _, new in new })
			} else {
				result[key] = try value(input, field: field, path: target)
			}
		}
		return result
	}
}
