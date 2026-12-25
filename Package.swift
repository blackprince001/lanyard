// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lanyard",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Lanyard", path: "Sources"),
        .testTarget(name: "LanyardTests", dependencies: ["Lanyard"], path: "Tests"),
    ]
)
