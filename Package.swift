// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kurodeck",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KurodeckCore"),
        .executableTarget(
            name: "Kurodeck",
            dependencies: ["KurodeckCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(name: "KurodeckCoreTests", dependencies: ["KurodeckCore"]),
    ]
)
