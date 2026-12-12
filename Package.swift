// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AlmostHuman",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AlmostHumanCore", targets: ["AlmostHumanCore"]),
        .executable(name: "almost-human-cli", targets: ["AlmostHumanCLI"]),
        .executable(name: "AlmostHuman", targets: ["AlmostHuman"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", from: "1.1.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio", from: "0.7.0"),
    ],
    targets: [
        .target(name: "AlmostHumanCore"),
        .target(name: "AlmostHumanMac", dependencies: [
            "AlmostHumanCore",
            .product(name: "WhisperKit", package: "argmax-oss-swift"),
            .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        .executableTarget(name: "AlmostHumanCLI", dependencies: ["AlmostHumanCore", "AlmostHumanMac"]),
        .executableTarget(name: "AlmostHuman", dependencies: ["AlmostHumanMac"]),
        .testTarget(name: "AlmostHumanCoreTests", dependencies: ["AlmostHumanCore"]),
        .testTarget(name: "AlmostHumanMacTests", dependencies: ["AlmostHumanMac"]),
    ]
)
