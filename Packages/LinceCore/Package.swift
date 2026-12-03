// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LinceCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "LinceCore", targets: ["LinceCore"]),
    ],
    targets: [
        .target(name: "CLinceScan"),
        .target(name: "LinceCore", dependencies: ["CLinceScan"]),
        .testTarget(name: "LinceCoreTests", dependencies: ["LinceCore"]),
    ]
)
