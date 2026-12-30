// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RunLabCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "RunLabCore",
            targets: ["RunLabCore"]
        )
    ],
    targets: [
        .target(
            name: "RunLabCore",
            path: "Sources/RunLabCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "RunLabCoreTests",
            dependencies: ["RunLabCore"],
            path: "Tests/RunLabCoreTests",
            resources: [
                .process("Fixtures")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
