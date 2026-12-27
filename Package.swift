// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PopNow",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9),
    ],
    products: [
        .library(
            name: "PopNow",
            targets: ["PopNow"]
        ),
    ],
    targets: [
        .target(
            name: "PopNow"
        ),
        .testTarget(
            name: "PopNowTests",
            dependencies: ["PopNow"]
        ),
    ]
)
