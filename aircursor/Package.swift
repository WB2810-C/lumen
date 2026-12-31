// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    // Gesture logic without any Apple UI code, so it can be tested anywhere.
    .target(name: "HandCore"),
    .testTarget(name: "HandCoreTests", dependencies: ["HandCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "AirCursor", dependencies: ["HandCore"]))
#endif

let package = Package(name: "AirCursor", platforms: [.macOS(.v14)], targets: targets)
