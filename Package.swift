// swift-tools-version: 6.2
import PackageDescription

// Spool: drag-and-drop video converter with presets (1080p movies, small files for messaging, streaming quality,
// editing and remuxing). The encoding itself is done by FFmpeg, built by scripts/build-ffmpeg.sh and carried in the app.
let package = Package(
    name: "Spool",
    platforms: [.macOS(.v26)],
    dependencies: [
        // In-app updates (release builds only; see build.sh). Pinned: bump deliberately.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(
            name: "SpoolCore",
            path: "Sources/SpoolCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Spool",
            dependencies: ["SpoolCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Spool",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SpoolCoreTests",
            dependencies: ["SpoolCore"],
            path: "Tests/SpoolCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
