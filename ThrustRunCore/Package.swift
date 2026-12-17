// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ThrustRunCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ThrustRunCore", targets: ["ThrustRunCore"])
    ],
    targets: [
        .target(name: "ThrustRunCore"),
        .testTarget(name: "ThrustRunCoreTests", dependencies: ["ThrustRunCore"])
    ],
    swiftLanguageModes: [.v6]
)
