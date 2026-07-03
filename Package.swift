// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DeskDaemon",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DeskDaemonCore",
            targets: ["DeskDaemonCore"]
        ),
        .executable(
            name: "DeskDaemon",
            targets: ["DeskDaemonApp"]
        )
    ],
    targets: [
        .target(
            name: "DeskDaemonCore"
        ),
        .executableTarget(
            name: "DeskDaemonApp",
            dependencies: ["DeskDaemonCore"],
            exclude: ["Info.plist"]
        ),
        .testTarget(
            name: "DeskDaemonCoreTests",
            dependencies: ["DeskDaemonCore"]
        )
    ]
)
