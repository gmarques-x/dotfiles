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
        .executable(name: "CoreHIDGuard", targets: ["CoreHIDGuard"])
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
            dependencies: ["CoreConfig", "CoreEventEngine"]
        ),
        .target(
            name: "CoreLauncher",
            dependencies: ["CoreConfig", "CoreEventEngine"]
        ),
        .target(
            name: "CoreSwitcher",
            dependencies: ["CoreConfig", "CoreEventEngine"],
            linkerSettings: [.linkedFramework("ScreenCaptureKit")]
        ),
        .executableTarget(
            name: "CoreHIDGuard",
            dependencies: ["CoreHyperkey"]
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
        )
    ]
)
