// swift-tools-version: 6.0
import PackageDescription

// This package is built separately. Its source links reuse the real deck and
// telemetry models without linking the preview or its listener into Cydeck.app.
let package = Package(
    name: "CydeckPreview",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/oozoofrog/Swiftal.git", exact: "0.23.0"),
    ],
    targets: [
        .target(name: "CydeckCore"),
        .executableTarget(
            name: "CydeckPreview",
            dependencies: [
                "CydeckCore",
                .product(name: "Swiftal", package: "Swiftal"),
                .product(name: "SwiftalPreview", package: "Swiftal")
            ],
            exclude: ["Menu/main.swift"],
            resources: [.copy("Menu/Fonts"), .process("Menu/Resources")],
            swiftSettings: [.define("CYDECK_PREVIEW")]
        ),
        .testTarget(name: "CydeckPreviewTests", dependencies: ["CydeckPreview", .product(name: "SwiftalPreview", package: "Swiftal")])
    ],
    swiftLanguageModes: [.v5]
)
