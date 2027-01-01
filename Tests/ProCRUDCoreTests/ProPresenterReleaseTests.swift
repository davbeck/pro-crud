import CryptoKit
import Foundation
import SwiftProtobuf
import Testing
@testable import ProCRUDCore

@Suite("ProPresenter release families")
struct ProPresenterReleaseTests {
	typealias Fixture = NativeEditingFixture

	@Test(arguments: ["21", "21.0", "21.4.1", "21.17.3", "22", "22.0.1", "22.1", "22.2", "22.17.30"])
	func interchangeFollowsTheMajorFamily(release: String) throws {
		let family = try #require(ProPresenterTargetVersion(applicationVersion: release))
		#expect(family == (release.hasPrefix("21") ? .v21 : .v22))
		let value = DocumentFactory.presentation(name: "Service", targetVersion: family)
		// The qualified 21 creation profile uses legacy application metadata.
		#expect(value.applicationInfo.applicationVersion.majorVersion == (family == .v21 ? 7 : 22))
		#expect(try DocumentCompatibility.analyze(protobuf: value.serializedData(), messageType: "rv.data.Presentation", target: family).canWrite)
	}

	@Test(arguments: ["", "20", "22.", "22..1", "22.-2", "22.3.4.5", "22.beta", "any", "22.x"])
	func invalidExplicitTargetsAreNeverSilentlyTreatedAsCurrent(release: String) {
		#expect(ProPresenterTargetVersion(applicationVersion: release) == nil)
		#expect(NativeEditingTarget(rawValue: release) == nil)
	}

	/// Check the entire field set, including storage options and oneof membership,
	/// against independent measurements of each shipping editor. The measured
	/// releases are fixtures and are never consulted to allow a workspace edit.
	@Test func targetFieldsMatchMacReleaseDescriptors() throws {
		struct Sample: Decodable {
			let release: String
			let fields: Int
			let fieldSHA256: String
		}
		let data = try Data(contentsOf: Fixture.root.deletingLastPathComponent().appendingPathComponent("release-fields.json"))
		let samples = try JSONDecoder().decode([Sample].self, from: data)
		#expect(samples.map(\.release) == ["22", "22.0.1", "22.1", "22.2"])
		let files = try ProtobufSchema.nativeWorkspace().descriptorSet.file
		for sample in samples {
			let target = try #require(NativeEditingTarget(rawValue: sample.release))
			var rows = [String]()
			func capture(_ message: Google_Protobuf_DescriptorProto, parent: String) throws {
				let owner = parent + "." + message.name
				for field in message.field where target.supports(owner, field.name) {
					let index = field.hasOneofIndex ? field.oneofIndex : -1
					let options = try field.options.serializedData().map { String(format: "%02x", $0) }.joined()
					rows.append("\(owner).\(field.name) \(field.number) \(field.label.rawValue) \(field.type.rawValue) \(field.typeName) \(index) \(options)")
				}
				for child in message.nestedType {
					try capture(child, parent: owner)
				}
			}
			for file in files {
				for message in file.messageType {
					try capture(message, parent: file.package)
				}
			}
			let bytes = Data(rows.sorted().joined(separator: "\n").utf8)
			let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
			#expect(rows.count == sample.fields, "ProPresenter \(sample.release)")
			#expect(digest == sample.fieldSHA256, "ProPresenter \(sample.release)")
		}
	}

	@Test func introducedFieldsMatchTheBundledDescriptor() throws {
		let schema = try ProtobufSchema.nativeWorkspace()
		for (owner, additions) in NativeEditingTarget.additions {
			let message = try schema.message(named: owner)
			for (name, minor) in additions {
				#expect(message.fieldsByName[name] != nil)
				let prior = try #require(NativeEditingTarget(rawValue: "22.\(minor - 1).12"))
				let first = try #require(NativeEditingTarget(rawValue: "22.\(minor)"))
				#expect(!prior.supports(owner, name))
				#expect(first.supports(owner, name))
			}
		}
	}

	@Test func coverageDescribesTheReceivingEditorSeparatelyFromEvidence() throws {
		func fields(_ version: String, _ kind: String, _ message: String) throws -> Set<String> {
			let target = try #require(NativeEditingTarget(rawValue: version))
			let coverage = try NativeEditingCoverage(kind: kind, fields: true, owner: message, targetVersion: target)
			#expect(coverage.targetVersion == target)
			#expect(coverage.supportedSeries == "22.x")
			return Set(coverage.roots.flatMap { ($0.fields ?? []).map(\.field) })
		}
		let older = try fields("22.0.1", "Presentation", "Effect")
		let later = try fields("22.1", "Presentation", "Effect")
		#expect(later.subtracting(older) == ["hidden", "hidden_parameters", "duration_control"])
		let earlyPlaylist = try fields("22.1.7", "PlaylistLibrary", "PlaylistNodeLocal")
		#expect(earlyPlaylist.contains("expanded") && !earlyPlaylist.contains("shell_items"))
		#expect(try fields("22.2", "PlaylistLibrary", "PlaylistNodeLocal").contains("shell_items"))
		#expect(try !fields("22.1", "Workspace", "Recording.Stream.Destination").contains("hls"))
		#expect(try fields("22.10.3", "Workspace", "Recording.Stream.Destination").contains("hls"))
	}

	@Test func manifestAndReceiptBindOnlyTheExplicitTarget() throws {
		let stream = try Fixture.presentation()
		let id = UUID()
		func batch(_ version: String?, explicit: String? = nil) throws -> NativeEditBatch {
			var data: [String: Any] = ["version": 1, "batchID": id.uuidString, "operations": [
				["op": "set-notes", "stream": stream.identity.documentID.uuidString, "text": "Ready"],
			]]
			data["targetVersion"] = version
			return try .init(data: JSONSerialization.data(withJSONObject: data), relativeTo: Fixture.root, targetVersion: explicit.flatMap(NativeEditingTarget.init(rawValue:)))
		}
		for invalid in try [batch("21"), batch("22.1", explicit: "22.2"), batch("22.x")] {
			#expect(invalid.issues.first?.path == "/targetVersion")
		}
		let implicit = try batch(nil)
		let request = try #require(try NativeBatchRequest(implicit, snapshot: Fixture.snapshot([stream]), cloudID: nil))
		let receipt = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
		#expect(receipt["targetVersion"] == nil)
		try Fixture.withStore([stream]) { store in
			let first = try batch("22.1")
			#expect(try store.apply(first).first?.alreadyApplied == false)
			#expect(try store.apply(batch(nil, explicit: "22.1")).first?.alreadyApplied == true)
			#expect(throws: NativeWriteError.self) { try store.apply(batch("22.2")) }
		}
	}
}

extension NativePlaylistContentTests {
	@Test(arguments: ["22", "22.0.1", "22.1", "22.2", "22.10.3"])
	func newAndCopiedExpansionUseTheReceivingPlaylistLayout(release: String) throws {
		let target = try #require(NativeEditingTarget(rawValue: release))
		let shared = try sample("before-plays", "Library")
		let client = try sample("before-plays", "Library", .client)
		let initial = try Fixture.snapshot([shared, client, sample("before-plays", "Templates"), presentation()])
		let batch = try NativeEditBatch(data: Fixture.read("tree.json"), relativeTo: Fixture.root, targetVersion: target)
		let plan = try NativeBatchPreparation(batch: batch, snapshot: initial, collectIssues: true)
		try #require(plan.issues.isEmpty, "\(plan.issues)")
		let result = plan.patches.reduce(initial) { $0.replacing($1) }
		let after = try #require(result.streams.first { $0.identity.key == client.identity.key })
		let library = try #require(result.streams.first { $0.identity.key == shared.identity.key })
		let projection = try NativePlaylistProjection(shared: library, client: after)
		let expanded = projection.document.rootNode.playlists.playlists.filter(\.expanded)
		#expect(expanded.map(\.name) == ["Studio Run", "Night Run"])
		let states = try after.decodedValue().object(at: "/").required("root", at: "/").object(at: "/root")
			.required("node_states", at: "/root").object(at: "/root/node_states")
		for item in expanded {
			let state = try states.required(item.uuid.string, at: "/node_states").object(at: "/node_states")
			if ["22", "22.0.1", "22.1"].contains(release) {
				#expect(state["shell_items"] == nil)
			} else {
				#expect(state["shell_items"] == .map([:]))
			}
		}
	}
}

extension NativeRecordingEditingTests {
	@Test func availabilityIsSpecificToRecordingDestinationsAndNewValues() throws {
		let initial = try Fixture.snapshot(sources("record-seed"))
		let early = try #require(NativeEditingTarget(rawValue: "22.1.5"))
		let future = try #require(NativeEditingTarget(rawValue: "22.12.3"))
		let preset = UUID()
		func operation(_ type: String) throws -> Op {
			let destination = Input.object([type: .object(["address": .string(type == "hls" ? "https://example.invalid/live" : "rtmp://example.invalid/live")])])
			let encoder = Input.object(["video_width": .integer(1280), "video_height": .integer(720), "frameRate": .integer(7)])
			let recording = NativeRecordingStream(id: UUID(), screen: nil, encoder: encoder, destinations: [destination])
			return try Op(documentID: id(workspace), edit: .recording(.add(preset, name: "Streaming", streams: [recording])))
		}
		let rtmp = try NativeEditBatch(operations: [operation("rtmp")], targetVersion: early)
		#expect(try !NativeBatchPreparation(batch: rtmp, snapshot: initial, collectIssues: false).patches.isEmpty)
		let add = try operation("hls")
		let incompatible = NativeEditBatch(operations: [add], targetVersion: early)
		let preview = try NativeBatchPreparation(batch: incompatible, snapshot: initial, collectIssues: true)
		let issue = try #require(preview.issues.first)
		#expect(issue.code == .unsupportedOperation && issue.operation == 0)
		#expect(issue.path.contains("/hls") && issue.message.contains("22.2"))
		#expect(preview.patches.isEmpty)
		#expect(throws: NativeEditIssue.self) { try NativeBatchPreparation(batch: incompatible, snapshot: initial, collectIssues: false) }
		let compatible = NativeEditBatch(operations: [add], targetVersion: future)
		let plan = try NativeBatchPreparation(batch: compatible, snapshot: initial, collectIssues: false)
		let saved = plan.patches.reduce(initial) { $0.replacing($1) }
		let targets = try NativeWorkspaceTargets(snapshot: saved, fields: true, targetVersion: early)
		let hls = targets.documents.flatMap(\.targets).filter { $0.path.hasSuffix("/hls") && $0.present }
		#expect(!hls.isEmpty && hls.allSatisfy { $0.operations.isEmpty && $0.restriction != nil })
		let rename = try Op(documentID: id(workspace), edit: .recording(.update(preset, name: "Updated", streams: nil)))
		let renamed = try NativeBatchPreparation(batch: .init(operations: [rename], targetVersion: early), snapshot: saved, collectIssues: false)
		#expect(!renamed.patches.isEmpty)
	}
}
