// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Editor",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "EditorCore", targets: ["EditorCore"]),
        .library(name: "EditorUI", targets: ["EditorUI"]),
        .executable(name: "Editor", targets: ["EditorApp"])
    ],
    dependencies: [
        .package(path: "../DotfilesUI")
    ],
    targets: [
        .target(
            name: "EditorCore"
        ),
        .target(
            name: "EditorUI",
            dependencies: [
                "EditorCore",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ],
            linkerSettings: [
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "EditorApp",
            dependencies: [
                "EditorUI"
            ]
        ),
        .testTarget(
            name: "EditorCoreTests",
            dependencies: [
                "EditorCore",
                "EditorUI"
            ]
        )
    ]
)
