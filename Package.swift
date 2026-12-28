// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TokenPulse",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TokenPulseCore", targets: ["TokenPulseCore"]),
        .executable(name: "TokenPulse", targets: ["TokenPulseApp"]),
        .executable(name: "tokenpulse-cli", targets: ["TokenPulseCLI"])
    ],
    targets: [
        .target(
            name: "TokenPulseCore",
            path: "Sources/TokenPulseCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Foundation"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "TokenPulseCLI",
            dependencies: ["TokenPulseCore"],
            path: "Sources/TokenPulseCLI"
        ),
        .executableTarget(
            name: "TokenPulseApp",
            dependencies: ["TokenPulseCore"],
            path: "Sources/TokenPulseApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "TokenPulseCoreTests",
            dependencies: ["TokenPulseCore"],
            path: "Tests/TokenPulseCoreTests"
        )
    ]
)
