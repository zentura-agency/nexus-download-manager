// swift-tools-version:6.0
// Nexus Download Manager — Swift Package manifest.
//
// The package is built with SwiftPM only (no Xcode project is required). The
// release script (scripts/build-release.sh) assembles the .app bundle from the
// products produced here.
import PackageDescription
import Foundation

let packageDir = Context.packageDirectory
let vendorInclude = packageDir + "/Vendor/libtorrent/include"
let vendorLib = packageDir + "/Vendor/libtorrent/lib"

let strictSwift: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
]

let package = Package(
    name: "NexusDownloadManager",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "NexusDownloadManager", targets: ["NexusDownloadManager"]),
        .executable(name: "nexus-native-host", targets: ["NexusNativeHost"]),
        .executable(name: "nexus-bench", targets: ["NexusBench"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1"),
        // Optional auto-updates; inert unless a feed URL + EdDSA key are configured at build time.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1"),
    ],
    targets: [
        // MARK: Domain
        .target(name: "NexusCore", swiftSettings: strictSwift),

        // MARK: Infrastructure
        .target(
            name: "NexusPersistence",
            dependencies: ["NexusCore", .product(name: "GRDB", package: "GRDB.swift")],
            swiftSettings: strictSwift
        ),
        .target(name: "NexusNetworking", dependencies: ["NexusCore"], swiftSettings: strictSwift),
        .target(name: "NexusFileSystem", dependencies: ["NexusCore"], swiftSettings: strictSwift),
        .target(
            name: "NexusDownloadEngine",
            dependencies: ["NexusCore", "NexusNetworking", "NexusFileSystem"],
            swiftSettings: strictSwift
        ),
        .target(
            name: "CLibtorrentBridge",
            path: "Sources/CLibtorrentBridge",
            cxxSettings: [
                .unsafeFlags([
                    "-I", vendorInclude,
                    "-std=c++17", "-fexceptions",
                    "-DBOOST_ASIO_ENABLE_CANCELIO", "-DBOOST_ASIO_NO_DEPRECATED",
                    "-DTORRENT_NO_DEPRECATE", "-DTORRENT_DISABLE_LOGGING",
                    "-DTORRENT_USE_OPENSSL", "-DTORRENT_USE_LIBCRYPTO", "-DTORRENT_SSL_PEERS",
                    "-DOPENSSL_NO_SSL2", "-DOPENSSL_NO_SSL3", "-DOPENSSL_NO_TLS1",
                    "-DOPENSSL_NO_TLS1_1", "-DOPENSSL_NO_DTLS1",
                    "-Wno-deprecated-declarations",
                ]),
            ],
            linkerSettings: [
                .unsafeFlags(["-L", vendorLib]),
                .linkedLibrary("torrent-rasterbar"),
                .linkedLibrary("ssl"),
                .linkedLibrary("crypto"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("Security"),
            ]
        ),
        .target(
            name: "NexusTorrent",
            dependencies: ["NexusCore", "CLibtorrentBridge"],
            swiftSettings: strictSwift
        ),
        .target(name: "NexusMedia", dependencies: ["NexusCore"], swiftSettings: strictSwift),
        // Site videos (YouTube, Dailymotion, Facebook, Instagram, X): runs the separately downloaded
        // yt-dlp as a hardened child process. Depends on NexusCore only (nothing GPL is linked).
        .target(name: "NexusSiteMedia", dependencies: ["NexusCore"], swiftSettings: strictSwift),
        .target(name: "NexusBrowserBridge", dependencies: ["NexusCore"], swiftSettings: strictSwift),

        // MARK: Presentation
        .target(name: "NexusUI", dependencies: ["NexusCore"], swiftSettings: strictSwift),

        // MARK: Executables
        .executableTarget(
            name: "NexusDownloadManager",
            dependencies: [
                "NexusCore", "NexusPersistence", "NexusNetworking", "NexusFileSystem",
                "NexusDownloadEngine", "NexusTorrent", "NexusMedia", "NexusBrowserBridge", "NexusUI",
                "NexusSiteMedia",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            swiftSettings: strictSwift,
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(
            name: "NexusNativeHost",
            dependencies: ["NexusCore", "NexusBrowserBridge"],
            swiftSettings: strictSwift
        ),
        .executableTarget(
            name: "NexusBench",
            dependencies: [
                "NexusCore", "NexusPersistence", "NexusNetworking", "NexusFileSystem",
                "NexusDownloadEngine", "NexusTestSupport",
            ],
            swiftSettings: strictSwift
        ),

        // MARK: Test support & tests
        .target(name: "NexusTestSupport", dependencies: ["NexusCore"], swiftSettings: strictSwift),
        .testTarget(name: "NexusCoreTests", dependencies: ["NexusCore"]),
        .testTarget(name: "NexusPersistenceTests", dependencies: ["NexusCore", "NexusPersistence"]),
        .testTarget(name: "NexusNetworkingTests", dependencies: ["NexusCore", "NexusNetworking", "NexusTestSupport"]),
        .testTarget(name: "NexusFileSystemTests", dependencies: ["NexusCore", "NexusFileSystem"]),
        .testTarget(
            name: "NexusDownloadEngineTests",
            dependencies: ["NexusCore", "NexusDownloadEngine", "NexusNetworking", "NexusFileSystem", "NexusPersistence", "NexusTestSupport"]
        ),
        .testTarget(name: "NexusTorrentTests", dependencies: ["NexusCore", "NexusTorrent", "NexusTestSupport"]),
        .testTarget(name: "NexusMediaTests", dependencies: ["NexusCore", "NexusMedia", "NexusTestSupport"]),
        .testTarget(
            name: "NexusSiteMediaTests",
            dependencies: ["NexusCore", "NexusSiteMedia", "NexusMedia", "NexusTestSupport"],
            exclude: ["Fixtures"]
        ),
        .testTarget(name: "NexusBrowserBridgeTests", dependencies: ["NexusCore", "NexusBrowserBridge"]),
        .testTarget(name: "NexusUITests", dependencies: ["NexusCore", "NexusUI"]),
    ]
)
