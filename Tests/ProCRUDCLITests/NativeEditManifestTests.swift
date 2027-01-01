import ArgumentParser
import Foundation
import ProCRUDCore
import Testing
@testable import ProCRUDCLI

@Suite("Native edit manifest")
struct NativeEditManifestTests {
	@Test func fileIntentsAndNativeCoverageMatchTheCLI() throws {
		let matrix = try NativeEditingCoverage()
		let create = try Create.configuration.subcommands.map { try "create " + #require($0.configuration.commandName) }
		let edit = try Edit.configuration.subcommands.map { try "edit " + #require($0.configuration.commandName) }
		#expect(Set(matrix.fileIntents.keys) == Set(create + edit))
		#expect(matrix.fileIntents.values.allSatisfy { !$0.isEmpty })
		#expect(try ProCRUD.parseAsRoot(["workspace", "coverage", "--kind", "PlaylistAudio", "--scope", "client", "--message", "PlaylistNodeLocal", "--fields"]) is WorkspaceCoverage)
	}

	@Test func oneOperationSelectsTheCorrectContractAndStore() throws {
		let args = try WorkspaceOperations.parse(["--operation", "add-slide"])
		let batch = try WorkspaceOperations.Inventory(operation: args.operation)
		#expect(batch.operations.map(\.op) == [.addSlide])
		#expect(batch.deviceMappings.isEmpty && batch.management.isEmpty)
		let registry = try WorkspaceOperations.Inventory(operation: "create-workspace")
		#expect(registry.management == ["create-workspace": ["op", "workspaceID", "name"]])
		#expect(registry.operations.isEmpty && registry.deviceMappings.isEmpty)
		let mappings = try WorkspaceOperations.Inventory(operation: "set-dmx-base")
		#expect(mappings.deviceMappings == ["set-dmx-base": ["op", "address"]])
		#expect(mappings.operations.isEmpty && mappings.management.isEmpty)
		#expect(throws: ValidationError.self) { try WorkspaceOperations.Inventory(operation: "unknown") }
	}

	@Test func editCommandsUseTheRegistryAndSyncStatusUsesTheReceipt() throws {
		let base = ["/tmp/Exact", "--file", "/tmp/native-edits.json", "--registry", "/tmp/registry-v1.sqlite3"]
		let id = UUID()
		#expect(try WorkspaceApply.parse(base).registry == "/tmp/registry-v1.sqlite3")
		#expect(throws: (any Error).self) { try WorkspaceApply.parse(base + ["--cloud-id", id.uuidString]) }
		#expect(try ProCRUD.parseAsRoot(["workspace", "sync-status", "/tmp/Exact", "--operation", id.uuidString]) is WorkspaceSyncStatus)
	}

	@Test func nativePlaylistAndTemplateOperationsRequireScopedIdentitiesAndExplicitOverlayValues() throws {
		let stream = UUID(), node = UUID(), parent = UUID(), target = UUID(), linked = UUID(), element = UUID()
		let instructions: [[String: Any]] = [
			["stream": stream.uuidString, "op": "add-playlist", "node": node.uuidString, "parent": parent.uuidString, "name": "Service"],
			["stream": stream.uuidString, "op": "set-playlist-item-hidden", "item": node.uuidString, "hidden": true],
			["stream": stream.uuidString, "op": "link-planning-center-item", "item": node.uuidString, "presentation": target.uuidString, "linkedItem": linked.uuidString],
			["stream": stream.uuidString, "op": "set-playlist-item-arrangement", "item": node.uuidString, "arrangement": NSNull()],
			["stream": stream.uuidString, "op": "set-template-text", "template": node.uuidString, "element": element.uuidString, "text": ""],
		]
		#expect(try decode(instructions).map(\.edit) == [.playlist(.create(id: node, parent: parent, name: "Service", kind: .playlist, after: nil)), .playlist(.hidden(node, true)), .playlist(.link(item: node, presentation: target, linkedID: linked, arrangement: nil)), .playlist(.arrangement(item: node, arrangement: nil)), .template(.text(slide: node, element: element, content: .text("")))])
		for instruction in instructions {
			#expect(throws: ValidationError.self) { try decode([instruction.merging(["remotePlanUpdate": true]) { _, new in new }]) }
		}
		#expect(throws: ValidationError.self) { try decode([["stream": stream.uuidString, "op": "set-playlist-item-arrangement", "item": node.uuidString]]) }
	}

	@Test func orderedOperationsDecodeWithoutImplicitConversionOrFieldLoss() throws {
		let stream = UUID(), group = UUID(), cue = UUID(), anchor = UUID(), arrangement = UUID(), action = UUID()
		let instructions: [[String: Any]] = [
			["stream": stream.uuidString, "op": "set-copyright-title", "title": ""],
			["stream": stream.uuidString, "op": "set-notes", "text": "Operator notes"],
			["stream": stream.uuidString, "op": "set-slide-notes", "action": action.uuidString, "text": "Rich notes"],
			["stream": stream.uuidString, "op": "move-cue", "cue": cue.uuidString, "after": anchor.uuidString],
			["stream": stream.uuidString, "op": "transfer-cue", "cue": cue.uuidString, "group": group.uuidString],
			["stream": stream.uuidString, "op": "rename-cue-group", "group": group.uuidString, "name": "Verse"],
			["stream": stream.uuidString, "op": "set-arrangement-groups", "arrangement": arrangement.uuidString, "groups": [group.uuidString, group.uuidString]],
			["stream": stream.uuidString, "op": "set-arrangement-groups", "arrangement": arrangement.uuidString, "groups": []],
		]
		let operations = try decode(instructions)
		#expect(operations.map(\.documentID) == Array(repeating: stream, count: instructions.count))
		#expect(operations.map(\.edit) == [.copyrightTitle(""), .notes("Operator notes"), .slideNotes(actionID: action, content: .text("Rich notes")), .moveCue(cue, after: anchor), .transferCue(cue, to: group, after: nil), .cueGroupName(group, "Verse"), .arrangementGroups(arrangement, [group, group]), .arrangementGroups(arrangement, [])])
		let base = ["/tmp/Exact", "--file", "/tmp/native-edits.json", "--registry", "/tmp/registry-v1.sqlite3"]
		#expect(try ProCRUD.parseAsRoot(["workspace", "apply"] + base) is WorkspaceApply)
		#expect(throws: (any Error).self) { try WorkspaceApply.parse(base + ["--target-version", "21"]) }
	}

	@Test func unsupportedVersionsFieldsAndMalformedOperationsFail() throws {
		let valid: [String: Any] = ["stream": UUID().uuidString, "op": "set-notes", "text": "Notes"]
		#expect(throws: ValidationError.self) { try decode([valid], version: 2) }
		#expect(throws: ValidationError.self) { try decode([]) }
		for replacement: [String: Any] in [
			["stream": "bad"], ["op": "set-media"], ["target-version": 21], ["typo": "ignored?"], ["text": NSNull()],
		] {
			#expect(throws: ValidationError.self) { try decode([valid.merging(replacement) { _, new in new }]) }
		}
		#expect(throws: ValidationError.self) { try decode([["stream": UUID().uuidString, "op": "set-slide-notes", "action": UUID().uuidString, "text": "X", "rtfFile": "Notes.rtf"]]) }
	}

	@Test func richTextFilesResolveRelativeToTheManifest() throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let data = Data("{\\rtf1 Notes}".utf8)
		try data.write(to: directory.appendingPathComponent("Notes.rtf"))
		let action = UUID()
		let instructions: [[String: Any]] = [["stream": UUID().uuidString, "op": "set-slide-notes", "action": action.uuidString, "rtfFile": "Notes.rtf"]]
		let bytes = try JSONSerialization.data(withJSONObject: ["version": 1, "operations": instructions])
		let result = try NativeEditManifest.decode(bytes, relativeTo: directory)
		#expect(result.first?.edit == .slideNotes(actionID: action, content: .rtf(data)))
		let element = UUID()
		let textInstructions: [[String: Any]] = [["stream": UUID().uuidString, "op": "set-text", "action": action.uuidString, "element": element.uuidString, "rtfFile": "Notes.rtf"]]
		let textBytes = try JSONSerialization.data(withJSONObject: ["version": 1, "operations": textInstructions])
		#expect(try NativeEditManifest.decode(textBytes, relativeTo: directory).first?.edit == .slideText(actionID: action, elementID: element, content: .rtf(data)))
	}

	@Test func nativeTextRequiresScopedIDsAndOneContentSource() throws {
		let stream = UUID(), action = UUID(), element = UUID()
		let valid: [String: Any] = ["stream": stream.uuidString, "op": "set-text", "action": action.uuidString, "element": element.uuidString, "text": ""]
		#expect(try decode([valid]).first?.edit == .slideText(actionID: action, elementID: element, content: .text("")))
		#expect(throws: ValidationError.self) { try decode([valid.merging(["rtfFile": "Notes.rtf"]) { _, new in new }]) }
		#expect(throws: ValidationError.self) { try decode([valid.filter { $0.key != "element" }]) }
		let base = ["/tmp/Exact", "--stream", stream.uuidString, "--action", action.uuidString, "--element", element.uuidString, "--registry", "/tmp/registry-v1.sqlite3"]
		#expect(try ProCRUD.parseAsRoot(["workspace", "set-text"] + base + ["--text", ""]) is WorkspaceSetText)
		#expect(throws: (any Error).self) { try WorkspaceSetText.parse(base) }
		#expect(throws: (any Error).self) { try WorkspaceSetText.parse(base + ["--text", "X", "--rtf", "Notes.rtf"]) }
	}

	@Test func arrangementCreationRequiresStableIdentitiesExplicitGroupsAndSelectionPolicy() throws {
		let stream = UUID(), arrangement = UUID(), copy = UUID(), group = UUID()
		let create: [String: Any] = ["stream": stream.uuidString, "op": "add-arrangement", "arrangement": arrangement.uuidString, "name": "Created", "groups": [group.uuidString, group.uuidString], "select": false]
		let duplicate: [String: Any] = ["stream": stream.uuidString, "op": "duplicate-arrangement", "arrangement": arrangement.uuidString, "newArrangement": copy.uuidString, "name": "Copy", "select": true]
		let remove: [String: Any] = ["stream": stream.uuidString, "op": "remove-arrangement", "arrangement": copy.uuidString]
		let operations = try decode([create, duplicate, remove])
		#expect(operations.map(\.edit) == [.createArrangement(id: arrangement, name: "Created", groups: [group, group], select: false), .duplicateArrangement(arrangement, newID: copy, name: "Copy", select: true), .removeArrangement(copy)])
		for key in ["arrangement", "groups", "select"] {
			var missing = create; missing.removeValue(forKey: key)
			#expect(throws: ValidationError.self) { try decode([missing]) }
		}
		var missing = duplicate; missing.removeValue(forKey: "newArrangement")
		#expect(throws: ValidationError.self) { try decode([missing]) }
	}

	@Test func arrangementSelectionRequiresExplicitUUIDOrNullForMaster() throws {
		let stream = UUID(), arrangement = UUID()
		let operations = try decode([
			["stream": stream.uuidString, "op": "rename-arrangement", "arrangement": arrangement.uuidString, "name": "Verse"],
			["stream": stream.uuidString, "op": "select-arrangement", "arrangement": arrangement.uuidString],
			["stream": stream.uuidString, "op": "select-arrangement", "arrangement": NSNull()],
		])
		#expect(operations.map(\.edit) == [.arrangementName(arrangement, "Verse"), .selectedArrangement(arrangement), .selectedArrangement(nil)])
		#expect(throws: ValidationError.self) { try decode([["stream": stream.uuidString, "op": "select-arrangement"]]) }
		#expect(throws: ValidationError.self) { try decode([["stream": stream.uuidString, "op": "select-arrangement", "arrangement": "Master"]]) }
	}

	@Test func arrangementUnlinkAndDeletionRequireExactIdentities() throws {
		let stream = UUID(), action = UUID(), arrangement = UUID()
		let unlink: [String: Any] = ["stream": stream.uuidString, "op": "clear-document-action-arrangement", "action": action.uuidString]
		let remove: [String: Any] = ["stream": stream.uuidString, "op": "remove-arrangement", "arrangement": arrangement.uuidString]
		#expect(try decode([unlink, remove]).map(\.edit) == [.clearDocumentActionArrangement(action), .removeArrangement(arrangement)])
		#expect(throws: ValidationError.self) { try decode([unlink.filter { $0.key != "action" }]) }
		#expect(throws: ValidationError.self) { try decode([remove.filter { $0.key != "arrangement" }]) }
		#expect(try ProCRUD.parseAsRoot(["workspace", "arrangement-references", "/tmp/Exact"]) is WorkspaceArrangementReferences)
	}

	@Test func groupSplittingRequiresStableGroupAndTemplateIdentities() throws {
		let stream = UUID(), cue = UUID(), group = UUID(), template = UUID()
		let split: [String: Any] = ["stream": stream.uuidString, "op": "split-cue-group", "cue": cue.uuidString, "group": group.uuidString, "templateGroup": template.uuidString, "name": "New group"]
		#expect(try decode([split]).first?.edit == .splitCueGroup(startingAt: cue, newID: group, template: template, name: "New group"))
		for key in ["cue", "group", "templateGroup", "name"] {
			#expect(throws: ValidationError.self) { try decode([split.filter { $0.key != key }]) }
		}
	}

	@Test func mediaRemovalRequiresAnActionUUIDAndCannotRequestFileDeletion() throws {
		let stream = UUID(), action = UUID()
		let remove: [String: Any] = ["stream": stream.uuidString, "op": "remove-media-action", "action": action.uuidString]
		#expect(try decode([remove]).first?.edit == .removeMediaAction(action))
		#expect(throws: ValidationError.self) { try decode([remove.filter { $0.key != "action" }]) }
		#expect(throws: ValidationError.self) { try decode([remove.merging(["action": "bad"]) { _, new in new }]) }
		#expect(throws: ValidationError.self) { try decode([remove.merging(["deleteFiles": true]) { _, new in new }]) }
	}

	private func decode(_ operations: [[String: Any]], version: Int = 1) throws -> [NativePresentationOperation] {
		let data = try JSONSerialization.data(withJSONObject: ["version": version, "operations": operations])
		return try NativeEditManifest.decode(data, relativeTo: URL(fileURLWithPath: "/tmp"))
	}
}
