// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SwiftTranslate",
    defaultLocalization: "de",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "Packages/KeyboardShortcuts")
    ],
    targets: [
        .executableTarget(
            name: "SwiftTranslate",
            dependencies: [
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            path: "SwiftTranslate",
            exclude: ["Support"],
            resources: [
                .process("Resources")
            ],
            linkerSettings: [
                .linkedFramework("Translation"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "SwiftTranslateTests",
            dependencies: ["SwiftTranslate"],
            path: "SwiftTranslateTests"
        )
    ]
)
