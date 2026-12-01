// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kuromado",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KuromadoCore"),
        .executableTarget(
            name: "Kuromado",
            dependencies: ["KuromadoCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(name: "KuromadoCoreTests", dependencies: ["KuromadoCore"]),
    ]
)
