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
    dependencies: [
        .package(path: "../DotfilesUI")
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
                "CommandCenterCore",
                "DotfilesUI"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Accessibility")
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
        ),
        .testTarget(
            name: "CommandCenterUITests",
            dependencies: [
                "CommandCenterUI",
                "CommandCenterCore"
            ]
        )
    ]
)
