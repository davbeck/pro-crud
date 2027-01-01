import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Local native workspace registration")
struct NativeWorkspaceManagementTests {
	typealias Management = NativeWorkspaceManagement
	typealias Store = NativeEditingFixture.Store

	private func withRegistry(_ body: (Store, UUID) throws -> Void) throws {
		try NativeEditingFixture.withStore([NativeWorkspaceSeed.initialLibrary()]) { store in
			let id = try store.read().workspaceID
			try store.execute("""
			PRAGMA registry.user_version=1;
			CREATE TABLE registry.meta(key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
			INSERT INTO registry.meta VALUES('active_local_uuid','\(id)'),('unrelated','leave me');
			DETACH DATABASE registry;
			""")
			try body(store, id)
		}
	}

	@Test func publishedGuideCreatesAWorkspaceThenAuthorsAndReplaysTheService() throws {
		let guide = NativeEditingFixture.repo.appendingPathComponent("Docs/Format/NativeEditing.md")
		let text = try String(contentsOf: guide, encoding: .utf8)
		let manifests = text.components(separatedBy: "```json\n").dropFirst().map {
			Data($0.components(separatedBy: "\n```")[0].utf8)
		}
		try #require(manifests.count == 2)
		let service = try NativeEditBatch(data: manifests[0], relativeTo: guide.deletingLastPathComponent())
		let management = try Management(data: manifests[1])
		try withRegistry { store, _ in
			let created = try management.run(registry: store.registry, checkWriters: {})
			let root = try URL(fileURLWithPath: #require(created.changes.first?.root))
			let workspace = try NativeWorkspaceSnapshot.read(from: root)
			let plan = try NativeBatchPreparation(batch: service, snapshot: workspace, collectIssues: true)
			try #require(plan.issues.isEmpty, "\(plan.issues)")
			#expect(plan.outcomes.map(\.status) == [.changed, .changed, .changed])
			#expect(Set(plan.patches.map(\.identity.kind)) == ["LibraryData", "Presentation"])
			#expect(try Store.apply(service, in: root).count == 2)
			#expect(try Store.apply(service, in: root).allSatisfy(\.alreadyApplied))
			#expect(try store.read().streams.count == 1)
			let edited = try NativeWorkspaceSnapshot.read(from: root)
			let result = try #require(edited.streams.first { $0.identity.corePath == "Rehearsal/Opening" })
			let content = try result.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			#expect(content["notes"] == .string("Hold for the host."))
		}
	}

	@Test func registrationAndSelectionResumeAfterInterruptionWithoutReinitializingContent() throws {
		try withRegistry { store, old in
			let registry = store.registry, id = UUID()
			let initial = try NativeRegistryState.read(from: registry)
			let batch = Management(batchID: UUID(), revision: initial.revision, operations: [
				.init(.create, workspaceID: id, name: "Draft"),
				.init(.rename, workspaceID: id, name: "Stage"),
				.init(.select, workspaceID: id),
			])
			let bytes = try Data(contentsOf: registry)
			let preview = try batch.run(registry: registry, dryRun: true, checkWriters: {})
			let root = try URL(fileURLWithPath: #require(preview.changes.first?.root), isDirectory: true)
			#expect(preview.after.active == id)
			#expect(preview.after.entries.count == 2)
			#expect(!FileManager.default.fileExists(atPath: root.path))
			#expect(try Data(contentsOf: registry) == bytes)
			#expect(throws: CancellationError.self) {
				try batch.run(registry: registry, checkWriters: {}) { throw CancellationError() }
			}
			#expect(try NativeRegistryState.read(from: registry).revision == initial.revision)
			let staged = try NativeWorkspaceSnapshot.read(from: root)
			let result = try batch.run(registry: registry, checkWriters: {})
			#expect(!result.replayed)
			#expect(try batch.run(registry: registry, checkWriters: {}).replayed)
			#expect(try NativeWorkspaceSnapshot.read(from: root).revision == staged.revision)
			#expect(try NativeRegistryState.read(from: registry).revision == preview.after.revision)
			#expect(try NativeWriteRegistration(root: root, registry: registry).workspaceID == id)
			#expect(try WorkspaceDatabase(snapshotOf: registry).integer("SELECT count(*) FROM meta WHERE key='unrelated' AND value='leave me'") == 1)
			#expect(throws: NativeWriteError.operationCollision(batch.batchID)) {
				try Management(batchID: batch.batchID, operations: [.init(.select, workspaceID: old)]).run(registry: registry, checkWriters: {})
			}
			let detach = Management(batchID: UUID(), operations: [.init(.remove, workspaceID: id)])
			#expect(throws: NativeEditIssue.self) { try detach.run(registry: registry, checkWriters: {}) }
			let switchAndDetach = Management(batchID: UUID(), operations: [.init(.select, workspaceID: old), .init(.remove, workspaceID: id)])
			let detached = try switchAndDetach.run(registry: registry, checkWriters: {})
			#expect(detached.after.entries == initial.entries)
			#expect(try batch.run(registry: registry, checkWriters: {}).replayed)
			#expect(try NativeRegistryState.read(from: registry).revision == detached.after.revision)
			#expect(try NativeWorkspaceSnapshot.read(from: root).revision == staged.revision)
			let restore = Management(batchID: UUID(), operations: [.init(.restore, workspaceID: id, name: "Reattached", root: root.path)])
			#expect(try restore.run(registry: registry, checkWriters: {}).after.entries.count == 2)
			#expect(try NativeWriteRegistration(root: root, registry: registry).workspaceID == id)
		}
	}

	@Test func nativeCopyPreservesHistoryAndManagedFilesUnderAnIndependentRegistration() throws {
		try withRegistry { store, id in
			let target = UUID()
			let media = store.root.appendingPathComponent("Media/Assets")
			try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
			let storeDirectory = store.root.appendingPathComponent("MediaStore")
			try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
			try Data(media.path.utf8).write(to: storeDirectory.appendingPathComponent("source-only"))
			let item = media.appendingPathComponent("Clip")
			try Data("alpha".utf8).write(to: item)
			let batch = Management(batchID: UUID(), operations: [.init(.duplicate, workspaceID: target, name: "Independent copy", source: id)])
			let initial = try store.read()
			let result = try batch.run(registry: store.registry, checkWriters: {})
			let copy = try NativeWorkspaceSnapshot.read(from: URL(fileURLWithPath: #require(result.changes.first?.root)))
			#expect(copy.workspaceID == target)
			#expect(!FileManager.default.fileExists(atPath: copy.root.appendingPathComponent("MediaStore").path))
			#expect(copy.streams.map(\.snapshot) == initial.streams.map(\.snapshot))
			#expect(copy.streams.map(\.versionVector) == initial.streams.map(\.versionVector))
			#expect(result.changes.first?.files == 1)
			try Data("modified".utf8).write(to: item)
			#expect(try Data(contentsOf: copy.root.appendingPathComponent("Media/Assets/Clip")) == Data("alpha".utf8))
			let next = Management(batchID: UUID(), operations: [.init(.duplicate, workspaceID: UUID(), name: "Race", source: id)])
			#expect(throws: NativeWriteError.conflict(id)) {
				try next.run(registry: store.registry, checkWriters: {}) { try Data("changed".utf8).write(to: item) }
			}
			#expect(try NativeRegistryState.read(from: store.registry).revision == result.after.revision)
			#expect(throws: NativeWriteError.conflict(next.batchID)) { try next.run(registry: store.registry, checkWriters: {}) }
		}
	}

	@Test func registryRejectsUnknownFieldsStaleStateAndCloudAssociations() throws {
		let invalid = #"{"version":1,"batchID":"\#(UUID())","operations":[{"op":"remove-workspace","workspaceID":"\#(UUID())","recursive":true}]}"#
		#expect(throws: NativeEditIssue.self) { try Management(data: Data(invalid.utf8)) }
		try withRegistry { store, id in
			let stale = Management(batchID: UUID(), revision: "stale", operations: [.init(.select, workspaceID: id)])
			#expect(throws: NativeWriteError.conflict(stale.batchID)) { try stale.run(registry: store.registry, checkWriters: {}) }
			try NativeTransactionDatabase(url: store.registry).execute("UPDATE workspaces SET cloud_uuid=?", [.text(UUID().uuidString)])
			let copy = Management(batchID: UUID(), operations: [.init(.duplicate, workspaceID: UUID(), name: "Unsafe", source: id)])
			#expect(throws: NativeWriteError.localWorkspaceRequired) { try copy.run(registry: store.registry, checkWriters: {}) }
		}
	}
}
