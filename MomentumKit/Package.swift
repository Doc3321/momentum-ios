// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MomentumKit",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "MomentumKit", targets: ["MomentumKit"]),
    ],
    targets: [
        .target(name: "MomentumKit"),
        .testTarget(
            name: "MomentumKitTests",
            dependencies: ["MomentumKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
