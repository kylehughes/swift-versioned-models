// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "swift-versioned-models",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
        .tvOS(.v16),
        .visionOS(.v1),
        .watchOS(.v9),
    ],
    products: [
        .library(
            name: "VersionedModels",
            targets: ["VersionedModels"]
        )
    ],
    targets: [
        .target(
            name: "VersionedModels",
            swiftSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .testTarget(
            name: "VersionedModelsTests",
            dependencies: ["VersionedModels"],
            swiftSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
    ]
)
