// swift-tools-version: 5.10
import PackageDescription
let package = Package(name: "Blackrim", platforms: [.macOS(.v14)], targets: [
    .executableTarget(name: "Blackrim"),
    .testTarget(name: "BlackrimTests", dependencies: ["Blackrim"])
])
