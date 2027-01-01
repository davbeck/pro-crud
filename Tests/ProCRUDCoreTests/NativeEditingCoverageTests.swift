import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native 22.2 editing coverage")
struct NativeEditingCoverageTests {
	typealias Fixture = NativeEditingFixture
	typealias Matrix = NativeEditingCoverage

	@Test func everyRootOwnsAllItsDeclaredFieldsIncludingInactiveBranches() throws {
		let matrix = try Matrix(fields: true)
		#expect(matrix.version == "22.2")
		#expect(matrix.build == "369229837")
		#expect(matrix.schema == 9)
		#expect(matrix.modes == ["local", "cloud"])
		#expect(matrix.roots.filter { $0.scope == .shared }.map(\.kind) == NativeRoot.kinds)
		#expect(matrix.roots.filter { $0.scope == .client }.map(\.kind) == ["CommunicationDevices", "Messages", "PlaylistAudio", "PlaylistLibrary", "PlaylistMedia", "TestPatterns", "Timers", "Workspace"])
		let schema = try ProtobufSchema.nativeWorkspace()
		var allFields = Set<String>()
		for root in matrix.roots {
			let fields = try #require(root.fields)
			#expect(fields.count == root.fieldCount)
			#expect(fields.allSatisfy { $0.status.edit != .blocked && $0.status.edit != .untested })
			#expect(Set(fields.map(\.path)).count == fields.count)
			#expect(root.byEditStatus.values.reduce(0,+) == fields.count)
			#expect(root.byOwner.values.reduce(0,+) == fields.count)
			let ops = Set(root.operations)
			#expect(fields.allSatisfy { ops.isSuperset(of: $0.operations) })
			#expect(fields.filter { $0.status.edit == .nativeVerified }.allSatisfy { $0.evidence != nil && !$0.operations.isEmpty })
			#expect(fields.filter { $0.status.edit == .inapplicable }.allSatisfy { $0.restriction != nil && $0.evidence != nil })
			var seen = Set<String>(), pending = [root.message], declared = Set<String>()
			while let name = pending.popLast() {
				guard seen.insert(name).inserted else { continue }
				for field in try schema.message(named: name).fields {
					declared.insert("\(name).\(field.protoName)#\(field.number)")
					if field.isMessage, let target = field.typeName, target != "rv.data.UUID",!field.isExcludedFromNativeStorage {
						pending.append(target)
					}
				}
			}
			let mapped = Set(fields.map { "\($0.message).\($0.field)#\($0.number)" })
			#expect(mapped == declared)
			allFields.formUnion(mapped)
		}
		#expect(allFields.count == 1327)
	}

	@Test func operationProofsResolveToTheDeclaredTestsCommandsAndAcceptanceSections() throws {
		let matrix = try Matrix(fields: true)
		#expect(Set(matrix.operations.map(\.command)) == Set(NativeEditCommand.allCases))
		let note = String(Matrix.notes.dropLast())
		let sections = try Set(String(contentsOf: Fixture.repo.appendingPathComponent(note), encoding: .utf8).split(separator: "\n")
			.filter { $0.hasPrefix("##") }.map { String($0.drop(while: { $0 == "#" || $0 == " " })).lowercased().replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "-") })
		var paths = Set(matrix.roots.flatMap { $0.fields ?? [] }.compactMap(\.evidence))
		var files = Set([matrix.syncEvidence])
		var manifestOps = [String: Set<String>]()
		for op in matrix.operations {
			#expect(!op.constraints.isEmpty)
			#expect(op.fixture != nil, "Missing executable example for \(op.command.rawValue)")
			files.formUnion([op.core, op.test])
			if let evidence = op.evidence {
				paths.insert(evidence)
				#expect(op.status == .nativeVerified)
				#expect(op.fixture != nil)
			} else {
				#expect(op.status == .implemented)
			}
			if let path = op.fixture {
				if manifestOps[path] == nil {
					let file = Fixture.repo.appendingPathComponent(path)
					let batch = try Fixture.manifest(file.deletingPathExtension().lastPathComponent)
					#expect(batch.issues.isEmpty, "\(path) \(batch.issues)")
					let values = try JSONDecoder().decode([String: NativeEditValue].self, from: Data(contentsOf: file))
					guard case let .array(items) = values["operations"] else { Issue.record("Invalid manifest \(path)"); continue }
					#expect(items.count == batch.operations.count)
					manifestOps[path] = Set(items.compactMap { value -> String? in
						if case let .object(op) = value, case let .string(name) = op["op"] {
							return name
						}
						return nil
					})
				}
				#expect(manifestOps[path]?.contains(op.command.rawValue) == true)
			}
		}
		for store in matrix.otherStores {
			files.formUnion(["Sources/ProCRUDCore/" + store.core, "Tests/ProCRUDCoreTests/" + store.test])
			paths.insert(store.evidence)
		}
		for file in files {
			#expect(FileManager.default.fileExists(atPath: Fixture.repo.appendingPathComponent(file).path), "\(file)")
		}
		for path in paths {
			#expect(path.hasPrefix(Matrix.notes))
			#expect(sections.contains(String(path.dropFirst(Matrix.notes.count))), "\(path)")
		}
	}

	@Test func clientShellCannotInheritAProviderLinkException() throws {
		let result = try Matrix(kind: "PlaylistLibrary", owner: "PlaylistItem.PlanningCenter")
		let shared = try #require(result.roots.first { $0.scope == .shared }?.fields)
		let shell = try #require(result.roots.first { $0.scope == .client }?.fields)
		#expect(shared.first { $0.field == "item" }?.owner == .provider)
		#expect(shared.first { $0.field == "linked_data" }?.operations.contains(.linkPlaylistContent) == true)
		#expect(shell.first { $0.field == "linked_data" }?.owner == .projection)
		#expect(shell.flatMap(\.operations).isEmpty)
		#expect(!NativeEditCommand.addAction.contract.scopes.contains(.client))
		#expect(NativeEditCommand.setResourceUrl.contract.scopesByKind["PlaylistLibrary"] == [.shared])
		#expect(NativeEditCommand.setResourceUrl.contract.scopesByKind["Workspace"] == [.shared, .client])
		#expect(!NativeEditCommand.setElementText.contract.scopes.contains(.client))
		#expect(NativeEditCommand.addAction.contract.kinds.contains("Ccli"))
		let actions = try Matrix(command: .addAction)
		#expect(actions.operations.map(\.command) == [.addAction])
		#expect(actions.roots.allSatisfy { $0.fieldCount > 0 && $0.fields == nil })
		#expect(throws: NativeEditIssue.self) { try Matrix(kind: "Presentation", scope: .client) }
		#expect(throws: NativeEditIssue.self) { try Matrix(owner: "FutureType") }
	}

	@Test func anUnclassifiedStreamRemainsVisibleInALiveInventory() throws {
		let stream = try Fixture.stream(.init(), kind: "Future")
		let inventory = try Matrix(snapshot: Fixture.snapshot([stream]), kind: "Labels")
		#expect(inventory.observedGaps?.first?.source.stream.documentID == stream.identity.documentID)
	}
}
