// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Muesca",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        .executableTarget(name: "Muesca", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/Muesca"),
        .testTarget(name: "MuescaTests", dependencies: ["Muesca"], path: "Tests/MuescaTests")
    ]
)
