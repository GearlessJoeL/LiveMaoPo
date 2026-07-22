// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LiveMaoPo",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .target(
            name: "SafetyCore",
            path: "Sources/SafetyCore"
        ),
        .executableTarget(
            name: "LiveMaoPo",
            dependencies: ["SafetyCore"],
            path: "Sources",
            exclude: ["SafetyCore"]
        ),
        .testTarget(
            name: "LiveMaoPoTests",
            dependencies: ["SafetyCore"],
            path: "Tests/LiveMaoPoTests"
        )
    ]
)
