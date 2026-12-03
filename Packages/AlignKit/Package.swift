// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AlignKit",
    products: [.library(name: "AlignKit", targets: ["AlignKit"])],
    targets: [.target(name: "AlignKit"), .testTarget(name: "AlignKitTests", dependencies: ["AlignKit"])]
)
