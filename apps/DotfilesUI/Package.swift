// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DotfilesUI",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DotfilesUI", targets: ["DotfilesUI"])
    ],
    targets: [
        .target(
            name: "DotfilesUI",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "DotfilesUITests",
            dependencies: ["DotfilesUI"]
        )
    ]
)
