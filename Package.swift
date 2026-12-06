// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Sidechain",
    platforms: [.macOS("14.2")],
    targets: [
        .target(name: "SidechainCore"),
        .executableTarget(name: "Sidechain", dependencies: ["SidechainCore"]),
        .executableTarget(name: "SidechainCLI", dependencies: ["SidechainCore"]),
        .testTarget(name: "SidechainCoreTests", dependencies: ["SidechainCore"]),
    ]
)
