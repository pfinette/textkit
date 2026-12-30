// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "textkit",
    platforms: [.macOS(.v15)],
    products: [.library(name: "TextKit", targets: ["TextKit"])],
    targets: [
        .target(name: "TextKit"),
        .testTarget(name: "TextKitTests", dependencies: ["TextKit"], path: "Tests"),
    ]
)
