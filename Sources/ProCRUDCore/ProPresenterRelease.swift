import Foundation

/// Interchange formats are families. The same profile applies throughout
/// a major version, even if the application reports a maintenance release.
public extension ProPresenterTargetVersion {
	init?(applicationVersion: String) {
		let parts = applicationVersion.split(separator: ".", omittingEmptySubsequences: false)
		guard (1 ... 3).contains(parts.count),
		      parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48 ... 57).contains($0) } && UInt($0) != nil })
		else { return nil }
		self.init(rawValue: String(parts[0]))
	}
}

/// The receiving native editor, independent of the registry's schema string,
/// SQLite user_version and the build used to verify the bundled descriptors.
public struct NativeEditingTarget: RawRepresentable, Encodable, Equatable, Sendable {
	public let rawValue: String
	let minor: UInt

	public init?(rawValue: String) {
		guard ProPresenterTargetVersion(applicationVersion: rawValue) == .v22 else { return nil }
		self.rawValue = rawValue
		minor = rawValue.split(separator: ".").dropFirst().first.flatMap { UInt($0) } ?? 0
	}

	/// Only a default for local editing. A portable manifest can name the
	/// receiving release explicitly. Reading a workspace never requires an app.
	public static let installed: Self? = {
		guard let bundle = Bundle(path: "/Applications/ProPresenter.app"),
		      bundle.bundleIdentifier == "com.renewedvision.propresenter",
		      let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return nil }
		return Self(rawValue: version)
	}()

	/// Differences across the released 22.x document descriptors. New point
	/// releases inherit all known additions. Keep fields scoped to their owner
	/// so an HLS recording restriction never affects HLS playback.
	static let additions: [String: [String: UInt]] = [
		"rv.data.Effect": ["hidden": 1, "hidden_parameters": 1, "duration_control": 1],
		"rv.data.PlaylistNodeLocal": ["shell_items": 2],
		"rv.data.Recording.Stream.Destination": ["hls": 2],
		"rv.data.Recording.Stream.HLSDestination": ["address": 2],
		"rv.data.TriggerSource": ["direct_trigger": 2],
	]

	private static let newestAddition = additions.values.flatMap(\.values).max() ?? 0
	var supportsAllKnownFields: Bool {
		minor >= Self.newestAddition
	}

	func supports(_ owner: String, _ field: String) -> Bool {
		minor >= (Self.additions[owner]?[field] ?? 0)
	}

	var supportsPlaylistShell: Bool {
		supports("rv.data.PlaylistNodeLocal", "shell_items")
	}
}

extension NativeEditingTarget {
	/// Check actual typed changes, including nested input to a generic field
	/// command or a copied preset. A later field already in the document may
	/// survive an unrelated edit unchanged.
	func validate(_ stream: NativeWorkspaceStream, replacing original: NativeWorkspaceStream?) throws {
		guard !supportsAllKnownFields, stream.versionVector != original?.versionVector else { return }
		let fields = try unavailable(in: stream)
		guard !fields.isEmpty else { return }
		let before = try original.map(unavailable(in:)) ?? [:]
		for path in fields.keys.sorted() where fields[path]?.value != before[path]?.value {
			guard let field = fields[path] else { continue }
			throw NativeEditIssue(.unsupportedOperation, "\(field.name) needs ProPresenter 22.\(field.minor) or later. The target is \(rawValue).", path: path)
		}
	}

	private struct Unavailable {
		let name: String
		let minor: UInt
		let value: NativeWorkspaceValue
	}

	private func unavailable(in stream: NativeWorkspaceStream) throws -> [String: Unavailable] {
		let document = try stream.verifiedDocument()
		var traversal = try NativeDocumentTraversal(identity: stream.identity, document: document)
		var fields = [String: Unavailable]()
		try traversal.visit(NativeWorkspaceValue(document.getDeepValue())) { node in
			guard let name = node.field?.protoName, let since = Self.additions[node.owner]?[name],
			      since > minor, let value = node.value, value != .null else { return }
			fields[node.path] = Unavailable(name: "\(node.owner).\(name)", minor: since, value: value)
		}
		return fields
	}
}
