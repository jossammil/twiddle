// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HIDKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "HIDKit", targets: ["HIDKit"]),
    ],
    targets: [
        .target(name: "HIDKit"),
        .testTarget(name: "HIDKitTests", dependencies: ["HIDKit"]),
    ]
)
