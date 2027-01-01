import Foundation

/// Index path-taking commands once. A manifest can use a selector for the
/// destination ("path" or "paths") or as the source of a saved preset.
enum NativeTargetCommands {
	private static let commands: [String: [NativeEditCommand]] = {
		var byType: [String: [NativeEditCommand]] = [:]
		for command in NativeEditCommand.allCases {
			for type in command.targetMessages {
				byType[type, default: []].append(command)
			}
		}
		return byType
	}()

	private static let contracts = Dictionary(uniqueKeysWithValues: NativeEditCommand.allCases.map { ($0, $0.contract) })

	static func operations(_ node: NativeNode, in identity: NativeWorkspaceStream.Identity) -> [String] {
		guard node.readOnly == nil else { return [] }
		var operations = NativeEditPolicy.operations(for: node).compactMap(NativeEditCommand.init(rawValue:))
		if let type = node.message, !node.collection {
			for command in commands[type] ?? [] where !operations.contains(command) && accepts(command, node: node, identity: identity) {
				operations.append(command)
			}
			if type == "rv.data.Action", case let .map(entry) = node.value, entry["type"] == .integer(11) {
				operations.append(.setActionNotes)
			}
			if identity.scope == .shared, NativePreset(consumer: type) != nil, node.value != nil && node.value != .null {
				operations.append(.savePreset)
			}
		}
		return operations.filter { op in
			op == .savePreset || contracts[op]?.scopesByKind[identity.kind]?.contains(identity.scope) == true
		}.map(\.rawValue)
	}

	private static func accepts(_ command: NativeEditCommand, node: NativeNode, identity: NativeWorkspaceStream.Identity) -> Bool {
		switch command {
		case .addMediaAction, .addAction, .setActionNotes: return false // action collections or their owning action
		case .linkResource, .setResourceUrl:
			return node.field?.protoName != "template_document_file_path" && node.value?.catalogResource(kind: identity.kind) == nil
		case .applyPreset: return NativePreset.canLink(in: identity, path: node.path)
		case .unlinkPreset:
			guard case let .map(fields) = node.value, let preset = NativePreset(consumer: node.message) else { return false }
			return NativePreset.canLink(in: identity, path: node.path) && fields.optional(preset.reference) != nil
		case .setTransition: return true
		case .setMedia: return node.message == "rv.data.Media" || (node.value != nil && node.value != .null)
		case .removePlaybackMarker:
			guard case let .map(fields) = node.value, case let .list(markers) = fields["markers"] else { return false }
			return !markers.isEmpty
		default: return node.value != nil && node.value != .null
		}
	}
}
