// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LilacCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "LilacCore", targets: ["LilacCore"])],
    targets: [
        .target(name: "LilacCore"),
        .testTarget(name: "LilacCoreTests", dependencies: ["LilacCore"]),
    ]
)
