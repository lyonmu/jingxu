// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Jingxu",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Jingxu"),
        .testTarget(name: "JingxuTests", dependencies: ["Jingxu"])
    ]
)
