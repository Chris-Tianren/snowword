// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "WordsIntoSnow",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "WordsIntoSnow", resources: [
            .copy("Resources/Fonts"),
            .copy("Resources/Branding")
        ]),
        .testTarget(name: "WordsIntoSnowTests", dependencies: ["WordsIntoSnow"])
    ]
)
