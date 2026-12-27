// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JellyfinKit",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
        .library(name: "TrackerKit", targets: ["TrackerKit"]),
    ],
    targets: [
        .target(name: "JellyfinKit", path: "Sources"),
        .target(name: "TrackerKit", path: "Trackers"),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit", "TrackerKit"], path: "Tests"),
    ]
)
