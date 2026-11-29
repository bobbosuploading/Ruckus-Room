// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RuckusCore",
    platforms: [
        .iOS(.v18),
        .tvOS(.v18),
        .macOS(.v15), // lets `swift test` run on the Mac without a simulator
    ],
    products: [
        .library(name: "RuckusCore", targets: ["RuckusCore"]),
    ],
    targets: [
        .target(name: "RuckusCore"),
        .testTarget(name: "RuckusCoreTests", dependencies: ["RuckusCore"]),
    ]
)
