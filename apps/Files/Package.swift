// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Files",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FilesCore", targets: ["FilesCore"]),
        .library(name: "FilesUI", targets: ["FilesUI"]),
        .executable(name: "Files", targets: ["FilesApp"])
    ],
    dependencies: [
        .package(path: "../DotfilesUI"),
        .package(path: "../Editor")
    ],
    targets: [
        .target(
            name: "FilesCore",
            linkerSettings: [
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("NetFS")
            ]
        ),
        .target(
            name: "FilesUI",
            dependencies: [
                "FilesCore",
                .product(name: "DotfilesUI", package: "DotfilesUI"),
                .product(name: "EditorCore", package: "Editor"),
                .product(name: "EditorUI", package: "Editor")
            ],
            linkerSettings: [
                .linkedFramework("QuickLookUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "FilesApp",
            dependencies: [
                "FilesUI"
            ]
        ),
        .testTarget(
            name: "FilesCoreTests",
            dependencies: [
                "FilesCore",
                "FilesUI"
            ]
        )
    ]
)
