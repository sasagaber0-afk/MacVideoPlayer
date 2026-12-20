// swift-tools-version: 6.2
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let vendorLibDir = "\(packageDir)/Vendor/libmpv/lib"
let vendorIncludeDir = "\(packageDir)/Vendor/libmpv/include"

let libmpvLinkerSettings: [LinkerSetting] = [
    .unsafeFlags([
        "-L", vendorLibDir,
        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        "-Xlinker", "-rpath", "-Xlinker", vendorLibDir
    ]),
    .linkedFramework("AppKit"),
    .linkedFramework("OpenGL"),
    .linkedFramework("CoreVideo"),
    .linkedFramework("VideoToolbox"),
    .linkedFramework("CoreMedia"),
    .linkedFramework("CoreAudio"),
    .linkedFramework("AudioToolbox")
]

let package = Package(
    name: "MacVideoPlayer",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "MacVideoPlayer", targets: ["MacVideoPlayer"]),
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "Persistence", targets: ["Persistence"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "Playback", targets: ["Playback"]),
        .library(name: "PlayerUI", targets: ["PlayerUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1")
    ],
    targets: [
        .systemLibrary(
            name: "CLibmpv",
            path: "Sources/CLibmpv"
        ),
        .target(
            name: "Domain",
            dependencies: [],
            path: "Sources/Domain",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "Persistence",
            dependencies: [
                "Domain",
                .product(name: "GRDB", package: "GRDB.swift")
            ],
            path: "Sources/Persistence",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "MediaServices",
            dependencies: ["Domain"],
            path: "Sources/MediaServices",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "DesignSystem",
            dependencies: ["Domain"],
            path: "Sources/DesignSystem",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .target(
            name: "Playback",
            dependencies: ["Domain", "CLibmpv"],
            path: "Sources/Playback",
            cSettings: [
                .unsafeFlags(["-I", vendorIncludeDir])
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: libmpvLinkerSettings
        ),
        .target(
            name: "PlayerUI",
            dependencies: ["Domain", "Persistence", "MediaServices", "Playback", "DesignSystem"],
            path: "Sources/PlayerUI",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("WebKit")
            ]
        ),
        .executableTarget(
            name: "MacVideoPlayer",
            dependencies: ["Domain", "Persistence", "MediaServices", "Playback", "DesignSystem", "PlayerUI"],
            path: "Sources/App",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: libmpvLinkerSettings
        ),
        .executableTarget(
            name: "Phase1Bench",
            dependencies: ["Domain", "Persistence", "Playback"],
            path: "Sources/Phase1Bench",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: libmpvLinkerSettings
        ),
        .testTarget(
            name: "DomainAndPersistenceTests",
            dependencies: ["Domain", "Persistence", "MediaServices"],
            path: "Tests/DomainAndPersistenceTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "LibmpvIntegrationTests",
            dependencies: ["Domain", "Playback", "MediaServices"],
            path: "Tests/LibmpvIntegrationTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: libmpvLinkerSettings
        ),
        .testTarget(
            name: "AppPresentationTests",
            dependencies: ["Domain", "Persistence", "MediaServices", "Playback", "DesignSystem", "PlayerUI"],
            path: "Tests/AppPresentationTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: libmpvLinkerSettings
        )
    ]
)
