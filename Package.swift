// swift-tools-version: 6.0
import PackageDescription

// FyngarinKit: the app's engine, as a Swift package so it can be unit-tested with `swift test`.
// The macOS app itself is generated from project.yml (XcodeGen) and links these libraries.
let package = Package(
    name: "FyngarinKit",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FyngarinCore", targets: ["FyngarinCore"]),
        .library(name: "FyngarinVoice", targets: ["FyngarinVoice"]),
    ],
    dependencies: [
        // Claude behind Apple's Foundation Models API, Apache-2.0.
        .package(url: "https://github.com/anthropics/ClaudeForFoundationModels", exact: "0.2.3"),
    ],
    targets: [
        // Capture, lighting, tracking, filtering, gestures, mapping, commands, output.
        .target(
            name: "FyngarinCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Speech recognition (incl. the wake word, on Apple's on-device recognizer) and the assistant (Apple Foundation Models / Claude).
        .target(
            name: "FyngarinVoice",
            dependencies: [
                "FyngarinCore",
                .product(name: "ClaudeForFoundationModels", package: "ClaudeForFoundationModels"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FyngarinCoreTests",
            dependencies: ["FyngarinCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FyngarinVoiceTests",
            dependencies: ["FyngarinVoice"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
