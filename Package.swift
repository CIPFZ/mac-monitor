// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Monitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Monitor"),
        .testTarget(name: "MonitorTests", dependencies: ["Monitor"])
    ]
)
