// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ZhixiCenter",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ZhixiCenterCore", targets: ["ZhixiCenterCore"]),
    ],
    targets: [
        .target(
            name: "ZhixiCenterCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "ZhixiCenterCoreTests",
            dependencies: ["ZhixiCenterCore"]
        ),
    ]
)
