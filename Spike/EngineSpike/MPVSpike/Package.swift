// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MPVSpike",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/mpvkit/MPVKit.git", exact: "1.1.1")
    ],
    targets: [
        .executableTarget(
            name: "MPVSpikeRunner",
            dependencies: [
                .product(name: "MPVKit", package: "MPVKit")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "MPVWindowPoC",
            dependencies: [
                .product(name: "MPVKit", package: "MPVKit")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
