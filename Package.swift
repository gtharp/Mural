// swift-tools-version:5.10
import PackageDescription

// MuralCore is plain geometry and document code (no AppKit), so it tests anywhere.
// Mural is the macOS app.
let package = Package(
    name: "Mural",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MuralCore"),
        .testTarget(name: "MuralCoreTests", dependencies: ["MuralCore"]),
    ]
)

#if os(macOS)
package.targets += [
    .executableTarget(name: "Mural", dependencies: ["MuralCore"]),
    .testTarget(name: "MuralTests", dependencies: ["Mural", "MuralCore"]),
]
#endif
