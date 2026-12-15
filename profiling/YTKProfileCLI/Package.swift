// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "YTKProfileCLI",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../vendor/YouTubeKit")],
    targets: [
        .executableTarget(name: "ytk-profile", dependencies: [.product(name: "YouTubeKit", package: "YouTubeKit")]),
    ]
)
