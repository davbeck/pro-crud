// swift-tools-version: 6.3

import PackageDescription

let package = Package(
	name: "ProCRUD",
	platforms: [
		.macOS(.v26),
	],
	products: [
		.executable(name: "pro-crud", targets: ["ProCRUDCLI"]),
		.library(name: "ProCRUDCore", targets: ["ProCRUDCore"]),
	],
	dependencies: [
		.package(url: "https://github.com/vdka/SecretsManager.git", from: "1.1.4"),
		.package(url: "https://github.com/loro-dev/loro-swift.git", exact: "1.13.3"),
		.package(url: "https://github.com/apple/swift-protobuf.git", from: "1.30.0"),
		.package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
		.package(url: "https://github.com/pointfreeco/swift-custom-dump.git", from: "1.6.1"),
		.package(url: "https://github.com/pointfreeco/swift-snapshot-testing.git", from: "1.18.7"),
		.package(url: "https://github.com/SimplyDanny/SwiftLintPlugins.git", from: "0.65.0"),
		.package(url: "https://github.com/nicklockwood/SwiftFormat", from: "0.62.1"),
	],
	targets: [
		.target(
			name: "PlanningCenterKit",
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.testTarget(
			name: "PlanningCenterKitTests",
			dependencies: ["PlanningCenterKit", .product(name: "CustomDump", package: "swift-custom-dump")],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.systemLibrary(name: "CSQLite"),
		.target(
			name: "CBLAKE3",
			exclude: ["README.md", "LICENSE.txt"],
			cSettings: [
				.define("BLAKE3_NO_SSE2"),
				.define("BLAKE3_NO_SSE41"),
				.define("BLAKE3_NO_AVX2"),
				.define("BLAKE3_NO_AVX512"),
				.define("BLAKE3_USE_NEON", to: "0"),
			],
		),
		.target(name: "CXXHash", exclude: ["README.md", "LICENSE.txt"]),
		.target(
			name: "ProPresenterProto",
			dependencies: [
				.product(name: "SwiftProtobuf", package: "swift-protobuf"),
			],
		),
		.target(
			name: "ProCRUDCore",
			dependencies: [
				"ProPresenterProto",
				"CBLAKE3",
				"CSQLite",
				"CXXHash",
				.product(name: "Loro", package: "loro-swift"),
			],
			resources: [
				.copy("Resources/Protobuf"),
				.copy("Resources/Protobuf21"),
				.copy("Resources/Protobuf22"),
				.copy("Resources/effects-22.2.json"),
				.copy("Resources/edit-trials-22.2.json"),
				.copy("../../Fixtures/ProPresenter22/Native/schema-9.sql"),
			],
			linkerSettings: [
				.linkedFramework("AppKit"),
				.linkedFramework("AVFoundation"),
			],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.executableTarget(
			name: "ProCRUDCLI",
			dependencies: [
				"PlanningCenterKit",
				"ProCRUDCore",
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				.product(name: "SwiftProtobuf", package: "swift-protobuf"),
			],
			resources: [
				.copy("../../skills"),
				.copy("../../Docs/Format"),
				.copy("Resources/Protobuf"),
			],
			plugins: [
				.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins"),
				.plugin(name: "GitVersionPlugin"),
				.plugin(name: "SecretsManagerPlugin", package: "SecretsManager"),
			],
		),
		.plugin(
			name: "GitVersionPlugin",
			capability: .buildTool(),
		),
		.executableTarget(
			name: "FixtureGenerator",
			dependencies: [
				"ProCRUDCore",
				"ProPresenterProto",
			],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.executableTarget(
			name: "NativeTestHarness",
			dependencies: [
				"ProCRUDCore",
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
			],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.testTarget(
			name: "ProCRUDCoreTests",
			dependencies: [
				"ProCRUDCore",
				"CSQLite",
				.product(name: "CustomDump", package: "swift-custom-dump"),
				.product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
			],
			exclude: ["__Snapshots__"],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.testTarget(
			name: "NativeTestHarnessTests",
			dependencies: [
				"NativeTestHarness",
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
			],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
		.testTarget(
			name: "ProCRUDCLITests",
			dependencies: [
				"ProCRUDCLI",
				.product(name: "CustomDump", package: "swift-custom-dump"),
			],
			plugins: [.plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins")],
		),
	],
)

for target in package.targets {
	guard target.type != .plugin, target.type != .system, target.name != "CXXHash", target.name != "CBLAKE3" else { continue }
	var settings = target.swiftSettings ?? []
	settings.append(contentsOf: [
		.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
		.enableUpcomingFeature("InferIsolatedConformances"),
	])
	target.swiftSettings = settings
}
