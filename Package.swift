// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HexVoicePipe",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "HexVoicePipeCore",
            targets: ["HexVoicePipeCore"]
        ),
        .executable(
            name: "HexVoicePipe",
            targets: ["HexVoicePipe"]
        ),
        .executable(
            name: "hex-voice-pipe",
            targets: ["HexVoicePipeCLI"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "1.15.0")
    ],
    targets: [
        .target(
            name: "HexVoicePipeCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "HexVoicePipe",
            dependencies: [
                "HexVoicePipeCore",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts")
            ],
            resources: [
                .process("Resources")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "HexVoicePipeCLI",
            dependencies: ["HexVoicePipeCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "HexVoicePipeCoreTests",
            dependencies: ["HexVoicePipeCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
