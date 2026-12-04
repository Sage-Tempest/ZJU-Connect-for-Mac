// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZJUConnectMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "ZJUConnectCore",
            targets: ["ZJUConnectCore"]
        ),
        .executable(
            name: "ZJUConnectMac",
            targets: ["ZJUConnectMac"]
        )
    ],
    targets: [
        .target(
            name: "ZJUConnectCore",
            path: "Sources/ZJUConnectCore",
            linkerSettings: [
                .linkedFramework("Security"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("Network")
            ]
        ),
        .executableTarget(
            name: "ZJUConnectMac",
            dependencies: ["ZJUConnectCore"],
            path: "Sources/ZJUConnectMac",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreImage"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "ZJUConnectMacTests",
            dependencies: ["ZJUConnectCore"],
            path: "Tests/ZJUConnectMacTests"
        )
    ]
)
