// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AirDockCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "AirDockCore", targets: ["AirDockCore"]),
        .executable(name: "airdock-dev-server", targets: ["airdock-dev-server"]),
    ],
    targets: [
        .target(name: "AirDockCore"),
        .executableTarget(name: "airdock-dev-server", dependencies: ["AirDockCore"]),
        .testTarget(name: "AirDockCoreTests", dependencies: ["AirDockCore"]),
    ],
    swiftLanguageModes: [.v5]
)
