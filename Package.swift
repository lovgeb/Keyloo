// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Keyloo",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "KeylooCore",
            targets: ["KeylooCore"]
        ),
        .library(
            name: "KeylooEngine",
            targets: ["KeylooEngine"]
        ),
        .executable(
            name: "Keyloo",
            targets: ["Keyloo"]
        )
    ],
    targets: [
        .target(
            name: "KeylooCore",
            path: "Sources/KeylooCore"
        ),
        .target(
            name: "KeylooEngine",
            dependencies: ["KeylooCore"],
            path: "Sources/KeylooEngine"
        ),
        .executableTarget(
            name: "Keyloo",
            dependencies: ["KeylooCore", "KeylooEngine"],
            path: "Sources/Keyloo"
        ),
        .testTarget(
            name: "KeylooCoreTests",
            dependencies: ["KeylooCore", "KeylooEngine", "Keyloo"],
            path: "Tests/KeylooCoreTests"
        )
    ]
)
