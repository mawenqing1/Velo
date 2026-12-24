// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Velo",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "VeloCore", targets: ["VeloCore"]),
        .executable(name: "Velo", targets: ["Velo"])
    ],
    targets: [
        .target(
            name: "VeloCore",
            path: "Sources/VeloCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "Velo",
            dependencies: ["VeloCore"],
            path: "Sources/Velo"
        ),
        .testTarget(
            name: "VeloTests",
            dependencies: ["VeloCore"],
            path: "Tests/VeloTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
