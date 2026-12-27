// swift-tools-version: 6.2
import Foundation
import PackageDescription

// `SNAPSHOTS=1 swift build` adds the picture taker of .github/scripts/snapshots.sh.
let snapshots = ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil

let package = Package(
    name: "SwiftTranslate",
    defaultLocalization: "de",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "Packages/KeyboardShortcuts"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0", traits: []),
        // Pinned: the prebuilt Metal library copied by bundle-prototype.sh must match this version.
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.1"),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.5"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .executableTarget(
            name: "SwiftTranslate",
            dependencies: [
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "SwiftTranslate",
            exclude: ["Support"],
            resources: [
                .process("Resources")
            ],
            swiftSettings: snapshots ? [.define("SNAPSHOTS")] : [],
            linkerSettings: [
                .linkedFramework("Translation"),
                .linkedFramework("ServiceManagement"),
                // bundle-app.sh puts Sparkle into the app's Frameworks folder.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "SwiftTranslateTests",
            dependencies: ["SwiftTranslate"],
            path: "SwiftTranslateTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
