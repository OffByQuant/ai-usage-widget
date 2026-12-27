// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "UsageCore",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "UsageCore"),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"], resources: [.copy("Fixtures")]),
    ]
)
