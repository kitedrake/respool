// swift-tools-version: 6.2
import PackageDescription

// Respool: drag-and-drop video converter with presets (1080p movies, small files for messaging, streaming quality,
// editing and remuxing). The encoding itself is done by FFmpeg, built by scripts/build-ffmpeg.sh and carried in the app.
let package = Package(
    name: "Respool",
    platforms: [.macOS(.v26)],
    dependencies: [
        // In-app updates (release builds only; see build.sh). Pinned: bump deliberately.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(
            name: "RespoolCore",
            path: "Sources/RespoolCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Respool",
            dependencies: ["RespoolCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Respool",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "RespoolCoreTests",
            dependencies: ["RespoolCore"],
            path: "Tests/RespoolCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
