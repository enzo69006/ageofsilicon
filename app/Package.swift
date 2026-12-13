// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgeOfSilicon",
    platforms: [.macOS("14.0")],
    targets: [
        .executableTarget(name: "AgeOfSilicon", path: "Sources/AgeOfSilicon")
    ]
)
