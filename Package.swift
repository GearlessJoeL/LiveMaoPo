// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OPPO-LivePhoto-Importer",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "OPPO-LivePhoto-Importer",
            path: "Sources",
            resources: [
                .copy("../../Resources/adb")
            ]
        )
    ]
)
