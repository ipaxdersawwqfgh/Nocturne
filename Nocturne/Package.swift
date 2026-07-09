// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Nocturne",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.4.0")
    ],
    targets: [
        .executableTarget(
            name: "Nocturne",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/Nocturne",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
