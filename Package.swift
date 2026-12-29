// swift-tools-version: 6.0
import PackageDescription
import Foundation

let excluded = ["Tests", "Info.plist", "build.sh", "test.sh", "DeskSticker.app", "docs", "AGENTS.md", "README.md"].filter {
    FileManager.default.fileExists(atPath: $0)
}

let package = Package(
    name: "DeskSticker",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "DeskSticker", targets: ["DeskSticker"]),
        .library(name: "DeskStickerUI", targets: ["DeskStickerUI"])
    ],
    targets: [
        .executableTarget(
            name: "DeskSticker",
            dependencies: ["DeskStickerUI"],
            path: ".",
            exclude: excluded + ["Sources", "StickerStore.swift"],
            sources: ["main.swift"]
        ),
        .target(
            name: "DeskStickerUI",
            path: ".",
            exclude: excluded + ["main.swift"],
            sources: ["StickerStore.swift", "Sources"]
        ),
        .testTarget(
            name: "DeskStickerTests",
            dependencies: ["DeskStickerUI"],
            path: "Tests",
            exclude: ["README.md"],
            resources: [.process("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
