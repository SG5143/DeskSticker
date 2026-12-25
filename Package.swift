// swift-tools-version: 6.0
import PackageDescription
import Foundation

let package = Package(
    name: "DeskSticker",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "DeskSticker",
            path: ".",
            exclude: ["Tests", "Info.plist", "build.sh", "test.sh", "DeskSticker.app", "docs", "AGENTS.md", "README.md"].filter {
                FileManager.default.fileExists(atPath: $0)
            },
            sources: ["main.swift", "StickerStore.swift", "Sources"]
        ),
        .testTarget(
            name: "DeskStickerTests",
            dependencies: ["DeskSticker"],
            path: "Tests",
            exclude: ["README.md"],
            resources: [.process("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
