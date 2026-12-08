// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ReviewPing",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ReviewPing", targets: ["ReviewPing"]),
        .library(name: "ReviewPingCore", targets: ["ReviewPingCore"]),
    ],
    targets: [
        .target(name: "ReviewPingCore"),
        .executableTarget(name: "ReviewPing", dependencies: ["ReviewPingCore"]),
        .testTarget(name: "ReviewPingCoreTests", dependencies: ["ReviewPingCore"]),
    ]
)
