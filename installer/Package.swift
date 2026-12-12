// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BioShockInstaller",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "BioShockInstaller", path: "Sources/BioShockInstaller")
    ]
)
