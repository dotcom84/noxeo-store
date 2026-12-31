// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NoxeoStore",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "StoreCore"),
        .executableTarget(name: "NoxeoStore", dependencies: ["StoreCore"]),
        .testTarget(name: "StoreCoreTests", dependencies: ["StoreCore"]),
    ]
)
