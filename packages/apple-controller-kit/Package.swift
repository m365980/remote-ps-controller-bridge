// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppleControllerKit",
    platforms: [
        .macOS(.v13),
        .iOS(.v15)
    ],
    products: [
        .library(
            name: "AppleControllerKit",
            targets: ["AppleControllerKit"]
        )
    ],
    targets: [
        .target(
            name: "AppleControllerKit",
            dependencies: [],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "AppleControllerKitTests",
            dependencies: ["AppleControllerKit"]
        )
    ]
)
