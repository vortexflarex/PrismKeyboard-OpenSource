// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PrismCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "PrismCore", targets: ["PrismCore"])],
    targets: [
        .target(name: "PrismCore", path: "Shared", exclude: ["Theme.swift", "AnimatedThumbnail.swift", "GiphyClient.swift"]),
        .testTarget(name: "PrismCoreTests", dependencies: ["PrismCore"], path: "Tests/PrismCoreTests")
    ]
)
