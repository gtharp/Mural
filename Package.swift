// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mural",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MuralCore"),
        .executableTarget(name: "Mural", dependencies: ["MuralCore"]),
        .testTarget(name: "MuralCoreTests", dependencies: ["MuralCore"]),
        .testTarget(name: "MuralTests", dependencies: ["Mural", "MuralCore"]),
    ]
)
