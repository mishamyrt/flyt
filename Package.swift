// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Flyt",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Flyt", resources: [.copy("../../Assets")]),
        .testTarget(name: "FlytTests", dependencies: ["Flyt"]),
    ]
)
