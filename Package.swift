// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ripple",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Ripple", targets: ["Ripple"])],
    targets: [
        .target(name: "RippleCore"),
        .executableTarget(name: "Ripple", dependencies: ["RippleCore"]),
        .testTarget(name: "RippleCoreTests", dependencies: ["RippleCore"]),
        .testTarget(name: "RippleTests", dependencies: ["Ripple", "RippleCore"])
    ]
)
