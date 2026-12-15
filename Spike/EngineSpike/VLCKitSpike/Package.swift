// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VLCKitSpike",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://code.videolan.org/videolan/VLCKit.git", revision: "84c293abe04ffdbeba8a2de9cab5f199be2cbebd")
    ],
    targets: [
        .executableTarget(
            name: "VLCKitSpikeRunner",
            dependencies: [
                .product(name: "VLCKit", package: "VLCKit")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
