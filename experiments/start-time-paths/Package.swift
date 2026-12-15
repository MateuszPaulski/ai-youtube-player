// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ytprobe",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/alexeichhorn/YouTubeKit", exact: "0.4.12"),
    ],
    targets: [
        .executableTarget(name: "ytprobe", dependencies: ["YouTubeKit"]),
    ]
)
