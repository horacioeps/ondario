// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Ondario",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "EditorCore"),
        .executableTarget(name: "EditorApp", dependencies: ["EditorCore"]),
        // The Command Line Tools have no XCTest, so the tests are a small program.
        .executableTarget(name: "SelfTest", dependencies: ["EditorCore"]),
    ]
)
