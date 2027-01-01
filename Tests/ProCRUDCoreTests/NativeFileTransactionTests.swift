import Foundation
import Testing
@testable import ProCRUDCore

@Suite("Native file publication")
struct NativeFileTransactionTests {
	typealias Fixture = NativeEditingFixture
	typealias Writer = NativeLocalWorkspaceWriter
	typealias Transaction = NativeFileTransaction
	let path = "Media/Assets/SharedRectangle.png"
	let manager = FileManager.default

	func input(_ store: Fixture.Store) throws -> NativeFileInput {
		let file = store.root.deletingLastPathComponent().appendingPathComponent("original.png")
		try manager.copyItem(at: Fixture.repo.appendingPathComponent("Fixtures/ProPresenter22/Interchange/MediaIdentity/" + path), to: file)
		return try NativeFileInput(url: file)
	}

	func patch(_ store: Fixture.Store) throws -> NativeLocalPatch {
		let snapshot = try store.read()
		let stream = try #require(snapshot.streams.first)
		let operation = NativePresentationOperation(documentID: stream.identity.documentID, edit: .notes("Published with the file"))
		return try #require(Writer.prepare([operation], in: snapshot).first)
	}

	func recover(_ store: Fixture.Store) throws -> [UUID] {
		try Transaction.recover(root: store.root, workspaceID: store.read().workspaceID, database: NativeTransactionDatabase(url: store.url))
	}

	@Test func cancellationAndChangingInputsRollbackDocumentsAndResourcesTogether() throws {
		try Fixture.withStore([Fixture.presentation()]) { store in
			let initial = try store.read()
			let input = try input(store)
			let destination = store.root.appendingPathComponent(path)
			let file = try NativeFilePlan(input, path: path, root: store.root)
			let patch = try patch(store)
			#expect(throws: CancellationError.self) {
				try Writer.commitPrepared([patch], database: store.url, files: [file]) {
					#expect(try Data(contentsOf: destination) == Data(contentsOf: input.url))
					throw CancellationError()
				}
			}
			#expect(!manager.fileExists(atPath: destination.path))
			#expect(throws: NativeEditIssue.self) {
				try Writer.commitPrepared([patch], database: store.url, files: [file]) {
					try Data("different".utf8).write(to: input.url, options: .atomic)
				}
			}
			#expect(!manager.fileExists(atPath: destination.path))
			#expect(try store.read().revision == initial.revision)
			#expect(try store.count("workspace_operation_receipts") == 0)
			#expect(try recover(store).isEmpty)
		}
	}

	@Test func crashBeforeStagingOrBeforeCommitRecoversWithoutRemovingInterveningChanges() throws {
		try Fixture.withStore([Fixture.presentation()]) { store in
			let file = try NativeFilePlan(input(store), path: path, root: store.root)
			let patch = try patch(store)
			let transaction = try Transaction(root: store.root, patch: patch, files: [file])
			let destination = store.root.appendingPathComponent(path)
			try transaction.prepare()
			#expect(try recover(store) == [patch.operationID])
			try transaction.prepare()
			try transaction.publish([file])
			#expect(manager.fileExists(atPath: destination.path))
			#expect(try recover(store) == [patch.operationID])
			#expect(!manager.fileExists(atPath: destination.path))
			try transaction.prepare()
			try transaction.publish([file])
			let updated = Data("external replacement".utf8)
			try updated.write(to: destination, options: .atomic)
			#expect(try recover(store) == [patch.operationID])
			#expect(try Data(contentsOf: destination) == updated)
			#expect(try recover(store).isEmpty)
		}
	}

	@Test func committedIntentCompletesAfterCrashAndKeepsRecoverableRetirements() throws {
		try Fixture.withStore([Fixture.presentation()]) { store in
			let input = try input(store), patch = try patch(store)
			let destination = store.root.appendingPathComponent(path)
			let file = try NativeFilePlan(input, path: path, root: store.root)
			let transaction = try Transaction(root: store.root, patch: patch, files: [file])
			try transaction.prepare()
			try transaction.publish([file])
			_ = try Writer.commitPrepared([patch], database: store.url)
			try manager.removeItem(at: destination)
			#expect(try recover(store) == [patch.operationID])
			#expect(try NativeFileInput(url: destination).sha256 == input.sha256)
			#expect(try NativeFilePlan(input, path: path, root: store.root).change.disposition == .reuse)
			let retire = try NativeFilePlan(.init(url: destination), path: path, root: store.root, retire: true)
			let snapshot = try store.read(), id = UUID()
			let unchanged = try NativeLocalPatch.unchanged(stream: #require(snapshot.streams.first), workspaceID: snapshot.workspaceID, operationID: id)
			let retiring = try Transaction(root: store.root, patch: unchanged, files: [retire])
			try retiring.prepare()
			try retiring.publish([retire])
			#expect(try recover(store) == [id])
			#expect(manager.fileExists(atPath: destination.path))
			try retiring.prepare()
			try retiring.publish([retire])
			_ = try Writer.commitPrepared([unchanged], database: store.url)
			#expect(try recover(store) == [id])
			#expect(!manager.fileExists(atPath: destination.path))
			let backup = Transaction.archive(root: store.root, id: id).appendingPathComponent("0")
			#expect(try NativeFileInput(url: backup).sha256 == input.sha256)
			#expect(try recover(store).isEmpty)
		}
	}

	@Test func rejectsSymlinksEscapesAndResourcePathCollisions() throws {
		try Fixture.withStore([Fixture.presentation()]) { store in
			let input = try input(store)
			for name in ["Media/../store", "Media//image", "Media/.hidden/image", "DocumentStore/image", "/Media/asset", "Media/\\file"] {
				#expect(throws: (any Error).self) { try NativeFilePlan(input, path: name, root: store.root) }
			}
			let media = store.root.appendingPathComponent("Media")
			try manager.createDirectory(at: media, withIntermediateDirectories: false)
			let taken = media.appendingPathComponent("other.png")
			try Data("different".utf8).write(to: taken)
			#expect(throws: NativeEditIssue.self) { try NativeFilePlan(input, path: "Media/other.png", root: store.root) }
			try manager.createSymbolicLink(at: media.appendingPathComponent("Assets"), withDestinationURL: store.root.deletingLastPathComponent())
			#expect(throws: NativeEditIssue.self) { try NativeFilePlan(input, path: path, root: store.root) }
		}
	}
}
