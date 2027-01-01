import Foundation
import ProPresenterProto
import Testing
@testable import ProCRUDCore

extension Data {
	/// AppKit stamps its writer version into the RTF header (2907 on macOS
	/// 27.0.1, 2909 on 27.3). Keep every other byte, including binary payloads.
	var ignoringRTFWriterVersion: Data {
		let prefix = Data(#"{\rtf1\ansi\ansicpg1252\cocoartf"#.utf8)
		guard starts(with: prefix) else { return self }
		let suffix = dropFirst(prefix.count)
		let version = suffix.prefix { (48 ... 57).contains($0) }
		guard !version.isEmpty, suffix.dropFirst(version.count).first == 10 else { return self }
		return prefix + suffix.dropFirst(version.count)
	}
}

extension NativeWorkspaceValue {
	var ignoringRTFWriterVersion: Self {
		switch self {
		case let .map(fields):
			var result = fields.mapValues(\.ignoringRTFWriterVersion)
			if case let .binary(data) = fields["rtf_data"] {
				result["rtf_data"] = .binary(data.ignoringRTFWriterVersion)
			}
			return .map(result)
		case let .list(items): return .list(items.map(\.ignoringRTFWriterVersion))
		default: return self
		}
	}
}

extension Rv_Data_Graphics.Text {
	var ignoringRTFWriterVersion: Self {
		var copy = self
		copy.rtfData = rtfData.ignoringRTFWriterVersion
		return copy
	}
}

@Test func nativeRTFComparisonPreservesBodyAndFormatting() {
	func sample(_ version: Int, _ body: String) -> Data {
		Data("{\\rtf1\\ansi\\ansicpg1252\\cocoartf\(version)\n\(body)}".utf8)
	}
	let original = sample(2907, "Welcome")
	#expect(original.ignoringRTFWriterVersion == sample(2909, "Welcome").ignoringRTFWriterVersion)
	#expect(original.ignoringRTFWriterVersion != sample(2909, "\\b Welcome").ignoringRTFWriterVersion)
	#expect(original.ignoringRTFWriterVersion != sample(2909, "Welcome!").ignoringRTFWriterVersion)
}
