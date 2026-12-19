// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CommandCenter",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CommandCenterCore", targets: ["CommandCenterCore"]),
        .library(name: "CommandCenterUI", targets: ["CommandCenterUI"]),
        .executable(name: "CommandCenter", targets: ["CommandCenterApp"])
    ],
    targets: [
        .target(
            name: "CommandCenterCore",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("AppKit")
            ]
        ),
        .target(
            name: "CommandCenterUI",
            dependencies: [
                "CommandCenterCore"
            ],
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "CommandCenterApp",
            dependencies: [
                "CommandCenterUI"
            ]
        ),
        .testTarget(
            name: "CommandCenterCoreTests",
            dependencies: [
                "CommandCenterCore"
            ]
        )
    ]
)
