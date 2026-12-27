// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GummyDiceEngine",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "GummyDiceEngine",
            targets: ["GummyDiceEngine"]
        ),
    ],
    targets: [
        .target(
            name: "GummyDiceEngine",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "GummyDiceEngineTests",
            dependencies: ["GummyDiceEngine"],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
