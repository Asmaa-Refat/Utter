// swift-tools-version: 6.0
import Foundation
import PackageDescription

/// Absolute path of this package, used to embed an Info.plist into the benchmark CLI
/// (macOS privacy frameworks such as Speech want a bundle description even for tools).
let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

let package = Package(
    name: "UtterKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "UtterKit", targets: ["UtterKit"]),
        .executable(name: "utter-bench", targets: ["utter-bench"]),
    ],
    dependencies: [
        // Pinned to an exact release so builds are reproducible.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.1"),
    ],
    targets: [
        .target(
            name: "UtterKit",
            dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]
        ),
        .executableTarget(
            name: "utter-bench",
            dependencies: ["UtterKit"],
            exclude: ["Info.plist"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "\(packageDirectory)/Sources/utter-bench/Info.plist",
                ]),
            ]
        ),
        .testTarget(name: "UtterKitTests", dependencies: ["UtterKit"]),
    ]
)
