// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PikaRaco",
    defaultLocalization: "zh-Hant",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PikaRacoCore", targets: ["PikaRacoCore"]),
        .executable(name: "PikaRaco", targets: ["PikaRaco"])
    ],
    targets: [
        .target(
            name: "PikaRacoCore",
            path: "Sources/PikaRacoCore"
        ),
        .executableTarget(
            name: "PikaRaco",
            dependencies: ["PikaRacoCore"],
            path: "Sources/PikaRaco"
        ),
        .testTarget(
            name: "PikaRacoTests",
            dependencies: ["PikaRacoCore"],
            path: "Tests/PikaRacoTests"
        )
    ]
)
