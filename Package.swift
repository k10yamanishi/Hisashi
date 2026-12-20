// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Hisashi",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Hisashi", path: "Sources/Hisashi")
    ]
)
