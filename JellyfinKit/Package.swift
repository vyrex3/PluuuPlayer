// swift-tools-version: 5.9
import PackageDescription

// Die Verschlüsselung bringen Apple-Geräte selbst mit. Nur für die Prüfungen auf Linux kommt dieselbe von Apple als Paket dazu.
#if os(Linux)
let crypto: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")]
let trackers: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let crypto: [Package.Dependency] = []
let trackers: [Target.Dependency] = []
#endif

let package = Package(
    name: "JellyfinKit",
    platforms: [.iOS(.v17), .tvOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
        .library(name: "TrackerKit", targets: ["TrackerKit"]),
    ],
    dependencies: crypto,
    targets: [
        .target(name: "JellyfinKit", path: "Sources"),
        .target(name: "TrackerKit", dependencies: trackers, path: "Trackers"),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit", "TrackerKit"], path: "Tests"),
    ]
)
