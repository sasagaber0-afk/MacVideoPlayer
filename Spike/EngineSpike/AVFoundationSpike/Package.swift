// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AVFoundationSpike",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "AVFoundationSpikeRunner",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
