import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native 22.x editing coverage")
struct NativeEditingCoverageTests {
	typealias Fixture = NativeEditingFixture
	typealias Matrix = NativeEditingCoverage

	@Test func everyRootOwnsAllItsDeclaredFieldsIncludingInactiveBranches() throws {
		let matrix = try Matrix(fields: true)
		#expect(matrix.referenceVersion == "22.2")
		#expect(matrix.referenceBuild == "369229837")
		#expect(matrix.schema == 9)
		#expect(matrix.modes == ["local", "cloud"])
		#expect(matrix.roots.filter { $0.scope == .shared }.map(\.kind) == NativeRoot.kinds)
		#expect(matrix.roots.filter { $0.scope == .client }.map(\.kind) == ["CommunicationDevices", "Messages", "PlaylistAudio", "PlaylistLibrary", "PlaylistMedia", "TestPatterns", "Timers", "Workspace"])
		let schema = try ProtobufSchema.nativeWorkspace()
		var allFields = Set<String>()
		for root in matrix.roots {
			let fields = try #require(root.fields)
			#expect(fields.count == root.fieldCount)
			let gaps = fields.filter { ![.nativeVerified, .inapplicable].contains($0.status.edit) }
			#expect(gaps.map(\.path).isEmpty, "\(root.kind) \(root.scope)")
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

	@Test func libraryRootAndCatalogLinksStayDistinctFromMediaLocations() throws {
		let matrix = try Matrix(scope: .shared, fields: true)
		let library = try #require(matrix.roots.first { $0.kind == "LibraryData" }?.fields)
		let root = "/root/rootLibrary"
		let folder = root + "/ChildType/libraryChildren/libraries"
		#expect(library.first { $0.path == root }?.owner == .constant)
		#expect(library.first { $0.path == root + "/url" }?.owner == .constant)
		#expect(library.first { $0.path == root + "/ChildType/libraryItems" }?.owner == .inactive)
		#expect(library.first { $0.path == folder }?.operations.contains(.addLibraryFolder) == true)
		#expect(library.first { $0.path == folder + "/*/ChildType/libraryItems" }?.operations.contains(.addLibrary) == true)
		#expect(library.first { $0.path == folder + "/*/url" }?.operations.contains(.moveLibrary) == true)
		let catalogs = matrix.roots.filter { $0.kind == "LibraryData" || $0.kind.hasPrefix("Playlist") }
		#expect(catalogs.count == 5)
		for source in catalogs {
			let fields = try #require(source.fields)
			let unused = fields.filter { $0.restriction == NativeEditPolicy.catalogURL }
			#expect(unused.count == 10)
			#expect(unused.allSatisfy { $0.owner == .inactive && $0.operations.isEmpty && $0.evidence?.hasSuffix("#catalog-links-after-a-native-rename") == true })
			if source.kind != "LibraryData" {
				#expect(fields.contains { $0.path.hasSuffix("document_path/RelativeFilePath/local/path") && $0.operations.contains(.setPlaylistPresentation) })
				#expect(fields.contains { $0.field == "external" && $0.status.edit == .nativeVerified })
			}
		}
	}

	@Test func constantsAndDiscardedInterfacesHaveEvidenceAndDoNotAdvertisePersistentWrites() throws {
		let fields = try Matrix(fields: true).roots.flatMap { $0.fields ?? [] }
		let styles = fields.filter { $0.owner == .constant && $0.message == "rv.data.Graphics.Shadow" }
		try #require(!styles.isEmpty)
		for entry in styles {
			#expect(entry.cases == ["STYLE_DROP": 0])
			#expect(entry.operations.isEmpty)
			#expect(entry.status.edit == .inapplicable)
		}
		let builtIns = fields.filter { $0.message.hasPrefix("rv.data.TestPatternDocument.") && [.inactive, .constant].contains($0.owner) }
		#expect(builtIns.count == 6)
		#expect(Set(builtIns.map(\.field)) == ["name_localization_key", "selector_property", "value"])
		#expect(builtIns.allSatisfy { $0.evidence?.hasSuffix("#test-pattern-scopes") == true && $0.operations.isEmpty })
		#expect(!NativeTestPattern.catalog.flatMap(\.properties).contains { $0.member == "selector_property" })
		let interface = try #require(fields.first { $0.message == "rv.data.CommunicationDevice.UDPHardware" && $0.field == "interface_id" })
		#expect(interface.owner == .discarded)
		#expect(interface.evidence?.hasSuffix("#audio-devices-and-local-interfaces") == true)
		#expect(interface.operations.isEmpty)
		#expect(fields.contains { $0.message == "rv.data.CommunicationDevice.TCPHardware" && $0.field == "interface_id" && $0.operations.contains(.bindDevice) })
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
			#expect(op.status == .nativeVerified, "\(op.command)")
			try paths.insert(#require(op.evidence))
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
		for trial in matrix.trials.values {
			paths.insert(trial.evidence)
			#expect(!trial.fixtures.isEmpty)
			files.formUnion(trial.fixtures)
			for path in trial.fixtures where manifestOps[path] == nil {
				let url = Fixture.repo.appendingPathComponent(path)
				let batch = try Fixture.manifest(url.deletingPathExtension().lastPathComponent)
				#expect(batch.issues.isEmpty, "\(path) \(batch.issues)")
				#expect(!batch.operations.isEmpty)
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

	@Test func reviewedSelectorsResolveInJustTheirOwnRootAndScope() throws {
		let matrix = try Matrix(fields: true)
		let index = try NativeFieldEvidence.index.get()
		var referenced = Set<String>()
		var remaining = index.observations
		for root in matrix.roots {
			let key = root.kind + (root.scope == .client ? ".client" : "")
			for field in try #require(root.fields) {
				let observation = remaining[key]?.removeValue(forKey: field.path)
				guard let observation else {
					#expect(field.trial == nil)
					#expect(field.status.edit != .nativeVerified && field.status.preserve != .nativeVerified)
					continue
				}
				referenced.insert(observation.trial)
				let trial = try #require(matrix.trials[observation.trial])
				#expect(field.trial == observation.trial)
				#expect(field.status.preserve == .nativeVerified)
				if observation.edited {
					#expect(field.status.edit == .nativeVerified)
					#expect(field.evidence == trial.evidence)
					#expect(!field.operations.isEmpty)
				} else {
					#expect(field.status.edit == .inapplicable)
				}
			}
		}
		let unresolved = remaining.filter { !$0.value.isEmpty }
		#expect(unresolved.isEmpty)
		#expect(referenced == Set(index.trials.keys))
		let single = try Matrix(kind: "Presentation", owner: "Presentation.CCLI", editStatus: .nativeVerified)
		let expected = Set(single.roots.flatMap { ($0.fields ?? []).compactMap(\.trial) })
		#expect(!expected.isEmpty && Set(single.trials.keys) == expected)
	}

	@Test func aRetainedDefaultCannotOverrideAnIntentionalEdit() throws {
		let data = Data(#"{"trial":{"section":"controls","fixtures":["controls.json"],"edited":{"Calendar":{"/root":["active"]}},"retained":{"Calendar":{"/root":["active"]}}}}"#.utf8)
		#expect(throws: DecodingError.self) { try NativeFieldEvidence(data: data) }
	}

	@Test func mediaReuseDoesNotMakeProviderFieldsOrMigrationVersionsWritable() throws {
		let matrix = try Matrix(kind: "Presentation", fields: true)
		let fields = try #require(matrix.roots.first?.fields)
		let versions = fields.filter { $0.message == "rv.data.Media" && $0.field == "identity_schema_version" }
		#expect(versions.count == 1)
		#expect(versions.first?.owner == .migration)
		let remote = fields.filter { $0.message.hasPrefix("rv.data.FileProperties.RemoteProperties") || $0.message == "rv.data.ProviderInfo" }
		#expect(!remote.isEmpty)
		#expect(remote.allSatisfy { $0.operations.isEmpty && $0.owner == .provider })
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

	@Test func catalogRolesDependOnTheOwningDocument() throws {
		let matrix = try Matrix(scope: .shared, fields: true)
		for kind in ["Library", "Media", "Audio", "Templates"] {
			let root = try #require(matrix.roots.first { $0.kind == "Playlist" + kind })
			let fields = try #require(root.fields)
			func entry(_ message: String, _ name: String) throws -> Matrix.Field {
				try #require(fields.first { $0.message == "rv.data." + message && $0.field == name })
			}
			let provider = try entry("PlaylistItem.PlanningCenter", "linked_data")
			#expect(provider.operations.contains(.linkPlaylistContent) == (kind == "Library"))
			let sample = try entry("PlaylistItem", "placeholder")
			#expect(sample.operations.contains(.savePlaylistTemplate) == (kind == "Templates"))
			#expect(try entry("PlaylistItem.Placeholder", "linked_data").operations.contains(.linkPlaylistContent))
			if kind == "Templates" {
				continue
			}
			let stream = try NativePlaylistContentTests().sample("plays", kind)
			let layout = try NativePlaylistLayout(root: stream.decodedValue().object(at: "/").required("root", at: "/"))
			let inputs = try entry("PlaylistDocument", "live_video_playlist_nodes")
			#expect(!layout.liveVideoPlaylists.isEmpty == (kind == "Media"))
			#expect(inputs.operations.contains(.addPlaylistCue) == (kind == "Media"))
			let directory = try entry("PlaylistNode.Playlist", "smart_directory")
			#expect(directory.operations.contains(.setPlaylistFolder) == (kind != "Library"))
			#expect(try entry("PlaylistNode.Item", "placeholder").operations.contains(.addPlaylistPlaceholder))
			let slide = try entry("Action.SlideType", "presentation")
			#expect(slide.operations.contains(.copyActions))
			#expect(!slide.operations.contains(.setField))
		}
	}

	@Test func variableCoverageTracksActualRendererParametersAndSurfacesUnknownData() throws {
		let matrix = try Matrix(scope: .shared, owner: "Effect.EffectVariable")
		let catalog = try NativeEffectCatalog()
		for root in matrix.roots {
			let available = (root.kind == "Transition" ? [] : catalog.media) + (root.kind == "Effect" ? [] : catalog.transitionRenderers)
			let types = Set(available.flatMap(\.variables).map(\.kind))
			let declarations = try #require(root.fields).filter { $0.oneof == "Type" }
			#expect(!declarations.isEmpty)
			#expect(Set(declarations.filter { $0.status.edit == .nativeVerified }.map(\.field)) == types)
			#expect(declarations.filter { !types.contains($0.field) }.allSatisfy { $0.owner == .inactive && $0.operations.isEmpty })
		}

		let entry = try #require(Fixture.favorites().first)
		let base = Fixture.snapshot([entry])
		#expect(try Matrix(snapshot: base, kind: "Transition").observedGaps?.isEmpty == true)
		func with(_ name: String, value: NativeEditValue) throws -> NativeWorkspaceSnapshot {
			let op = NativePresentationOperation(documentID: entry.identity.documentID, edit: .field(.set(path: "/root/transition/effect/" + name, value: value)))
			return try NativeLocalWorkspaceWriter.prepare([op], in: base).reduce(base) { $0.replacing($1) }
		}
		let unknown = try with("render_id", value: .string(UUID().uuidString))
		let issues = try #require(Matrix(snapshot: unknown, kind: "Transition").observedGaps)
		#expect(issues.map(\.source.path) == ["/root/transition/effect"])
		#expect(try NativeWorkspaceReferences(snapshot: unknown).uninspected.isEmpty)
		let cut = try #require(catalog.transitionRenderers.first { $0.name == "Cut" })
		let mismatched = try with("render_id", value: .string(cut.renderID))
		let layout = try #require(Matrix(snapshot: mismatched, kind: "Transition").observedGaps)
		#expect(layout.map(\.reason) == ["Parameter layout differs from the 22.2 Cut control."])
		let filter = try #require(catalog.media.first)
		let mixed = try with("render_id", value: .string(filter.renderID))
		let misplaced = try #require(Matrix(snapshot: mixed, kind: "Transition").observedGaps)
		#expect(misplaced.map(\.reason) == ["Renderer outside the 22.2 catalog."])
	}

	@Test func anUnclassifiedStreamRemainsVisibleInALiveInventory() throws {
		let stream = try Fixture.stream(.init(), kind: "Future")
		let inventory = try Matrix(snapshot: Fixture.snapshot([stream]), kind: "Labels")
		#expect(inventory.observedGaps?.first?.source.stream.documentID == stream.identity.documentID)
	}
}
