// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "RateCue",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "RateCue", targets: ["RateCue"]),
        .executable(name: "RateCueMCP", targets: ["RateCueMCP"])
    ],
    targets: [
        .target(name: "RateCuePolicy"),
        .target(name: "RateCuePlatform", dependencies: ["RateCuePolicy"]),
        .executableTarget(name: "RateCue", dependencies: ["RateCuePolicy", "RateCuePlatform"]),
        .target(name: "RateCueMCPCore", dependencies: ["RateCuePlatform"]),
        .executableTarget(name: "RateCueMCP", dependencies: ["RateCueMCPCore", "RateCuePlatform"]),
        .testTarget(name: "RateCueTests", dependencies: ["RateCuePolicy", "RateCuePlatform", "RateCueMCPCore"])
    ]
)
