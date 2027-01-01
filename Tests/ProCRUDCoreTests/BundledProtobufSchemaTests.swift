import Foundation
import Testing
@testable import ProCRUDCore

struct BundledProtobufSchemaTests {
	@Test(arguments: [ProPresenterTargetVersion.v21, .v22])
	func bundlesTheCanonicalDescriptorSet(version: ProPresenterTargetVersion) throws {
		let packageRoot = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent()
			.deletingLastPathComponent()
			.deletingLastPathComponent()
		let canonicalSchema = packageRoot
			.appendingPathComponent("Sources/ProCRUDCore/Resources/\(version == .v21 ? "Protobuf" : "Protobuf22")/schema.pb")

		#expect(try BundledProtobufSchema.data(version: version) == Data(contentsOf: canonicalSchema))
	}

	@Test
	func coreBundleContainsOnlyVersionedSchemasAndNativeEditingResources() throws {
		let resourceRoot = try #require(Bundle.module.resourceURL)
		let fileManager = FileManager.default
		let enumerator = try #require(fileManager.enumerator(
			at: resourceRoot,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: [.skipsHiddenFiles],
		))
		var regularFilePaths: [String] = []
		for case let url as URL in enumerator {
			guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
				continue
			}
			regularFilePaths.append(String(url.path.dropFirst(resourceRoot.path.count + 1)))
		}

		let native = [
			"Protobuf22/schema-22.2.pb": "Vendor/ProPresenter22Proto/schema-22.2.pb",
			"schema-9.sql": "Fixtures/ProPresenter22/Native/schema-9.sql",
			"effects-22.2.json": "Sources/ProCRUDCore/Resources/effects-22.2.json",
			"edit-trials-22.2.json": "Sources/ProCRUDCore/Resources/edit-trials-22.2.json",
		]
		let schemas = ["Protobuf/schema.pb", "Protobuf21/schema.pb", "Protobuf22/schema.pb"]
		#expect(regularFilePaths.sorted() == (schemas + native.keys).sorted())
		for (file, source) in native {
			let bundled = try Data(contentsOf: resourceRoot.appendingPathComponent(file))
			#expect(try bundled == Data(contentsOf: NativeEditingFixture.repo.appendingPathComponent(source)))
		}
	}
}
