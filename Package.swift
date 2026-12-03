// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KunkunCore",
    platforms: [.macOS(.v12), .iOS(.v16)],
    products: [.library(name: "KunkunCore", targets: ["KunkunCore"])],
    targets: [
        .target(name: "KunkunCore"),
        .testTarget(name: "KunkunCoreTests", dependencies: ["KunkunCore"])
    ]
)
