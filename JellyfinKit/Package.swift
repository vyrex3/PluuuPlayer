// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JellyfinKit",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
    ],
    targets: [
        .target(name: "JellyfinKit", path: "Sources"),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit"], path: "Tests"),
    ]
)
