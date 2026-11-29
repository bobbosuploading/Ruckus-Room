// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RuckusCore",
    platforms: [
        .iOS(.v17),
        .tvOS(.v17),
        .macOS(.v14), // lets `swift test` run on the Mac without a simulator
    ],
    products: [
        .library(name: "RuckusCore", targets: ["RuckusCore"]),
    ],
    targets: [
        .target(name: "RuckusCore"),
        .testTarget(name: "RuckusCoreTests", dependencies: ["RuckusCore"]),
    ]
)
