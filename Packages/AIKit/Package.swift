// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AIKit", targets: ["AIKit"]),
    ],
    dependencies: [
        .package(path: "../SharedKit"),
    ],
    targets: [
        .target(
            name: "AIKit",
            dependencies: [
                "SharedKit",
            ]
        ),
        .testTarget(
            name: "AIKitTests",
            dependencies: ["AIKit", "SharedKit"]
        ),
    ]
)
