// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PluginKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PluginKit", targets: ["PluginKit"]),
    ],
    dependencies: [
        .package(path: "../SharedKit"),
    ],
    targets: [
        .target(
            name: "PluginKit",
            dependencies: [
                "SharedKit",
            ]
        ),
        .testTarget(
            name: "PluginKitTests",
            dependencies: ["PluginKit", "SharedKit"]
        ),
    ]
)
