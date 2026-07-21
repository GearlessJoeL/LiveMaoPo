// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OPPO-LivePhoto-Importer",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .target(
            name: "SafetyCore",
            path: "Sources/SafetyCore"
        ),
        .executableTarget(
            name: "OPPO-LivePhoto-Importer",
            dependencies: ["SafetyCore"],
            path: "Sources",
            exclude: ["SafetyCore"],
            resources: [
                .copy("../Resources/adb")
            ]
        ),
        .testTarget(
            name: "OPPOLivePhotoImporterTests",
            dependencies: ["SafetyCore"],
            path: "Tests/OPPOLivePhotoImporterTests"
        )
    ]
)
