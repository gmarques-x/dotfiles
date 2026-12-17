// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VPN",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "VPNCore", targets: ["VPNCore"]),
        .library(name: "VPNUI", targets: ["VPNUI"]),
        .executable(name: "VPN", targets: ["VPNApp"])
    ],
    targets: [
        .target(
            name: "VPNCore"
        ),
        .target(
            name: "VPNUI",
            dependencies: [
                "VPNCore"
            ],
            linkerSettings: [
                .linkedFramework("ServiceManagement")
            ]
        ),
        .executableTarget(
            name: "VPNApp",
            dependencies: [
                "VPNUI"
            ]
        ),
        .testTarget(
            name: "VPNCoreTests",
            dependencies: [
                "VPNCore"
            ]
        )
    ]
)
