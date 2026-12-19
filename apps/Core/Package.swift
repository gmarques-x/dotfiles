// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CoreConfig", targets: ["CoreConfig"]),
        .library(name: "CoreEventEngine", targets: ["CoreEventEngine"]),
        .library(name: "CoreHyperkey", targets: ["CoreHyperkey"]),
        .library(name: "CoreWindows", targets: ["CoreWindows"]),
        .library(name: "CoreLauncher", targets: ["CoreLauncher"]),
        .library(name: "CoreSwitcher", targets: ["CoreSwitcher"]),
        .library(name: "CoreThemes", targets: ["CoreThemes"]),
        .library(name: "CoreUI", targets: ["CoreUI"]),
        .executable(name: "CoreHIDGuard", targets: ["CoreHIDGuard"]),
        .executable(name: "Core", targets: ["CoreApp"])
    ],
    dependencies: [
        .package(path: "../DotfilesUI")
    ],
    targets: [
        .target(
            name: "CoreConfig",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .target(
            name: "CoreEventEngine",
            dependencies: ["CoreConfig"]
        ),
        .target(
            name: "CoreHyperkey",
            dependencies: ["CoreConfig", "CoreEventEngine"],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .target(
            name: "CoreWindows",
            dependencies: [
                "CoreConfig",
                "CoreEventEngine",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ]
        ),
        .target(
            name: "CoreLauncher",
            dependencies: ["CoreConfig", "CoreEventEngine"]
        ),
        .target(
            name: "CoreSwitcher",
            dependencies: [
                "CoreConfig",
                "CoreEventEngine",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ],
            linkerSettings: [.linkedFramework("ScreenCaptureKit")]
        ),
        .executableTarget(
            name: "CoreHIDGuard",
            dependencies: ["CoreHyperkey"]
        ),
        .target(
            name: "CoreThemes"
        ),
        .target(
            name: "CoreUI",
            dependencies: [
                "CoreConfig",
                "CoreEventEngine",
                "CoreHyperkey",
                "CoreWindows",
                "CoreLauncher",
                "CoreSwitcher",
                "CoreThemes",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ],
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
        .executableTarget(
            name: "CoreApp",
            dependencies: ["CoreUI"]
        ),
        .testTarget(
            name: "CoreConfigTests",
            dependencies: ["CoreConfig"]
        ),
        .testTarget(
            name: "CoreEventEngineTests",
            dependencies: ["CoreConfig", "CoreEventEngine"]
        ),
        .testTarget(
            name: "CoreHyperkeyTests",
            dependencies: ["CoreConfig", "CoreEventEngine", "CoreHyperkey"]
        ),
        .testTarget(
            name: "CoreWindowsTests",
            dependencies: ["CoreConfig", "CoreEventEngine", "CoreWindows"]
        ),
        .testTarget(
            name: "CoreLauncherTests",
            dependencies: ["CoreConfig", "CoreEventEngine", "CoreLauncher"]
        ),
        .testTarget(
            name: "CoreSwitcherTests",
            dependencies: ["CoreConfig", "CoreEventEngine", "CoreSwitcher"]
        ),
        .testTarget(
            name: "CoreThemesTests",
            dependencies: ["CoreThemes"]
        ),
        .testTarget(
            name: "CoreAppTests",
            dependencies: [
                "CoreConfig",
                "CoreEventEngine",
                "CoreWindows",
                "CoreSwitcher",
                "CoreThemes",
                "CoreUI",
                .product(name: "DotfilesUI", package: "DotfilesUI")
            ]
        )
    ]
)
