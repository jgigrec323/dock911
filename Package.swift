// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Dock911",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Dock911", path: "Sources/Dock911")
    ]
)
