// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AgentShelf",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AgentShelf", targets: ["AgentShelf"])],
    targets: [
        .executableTarget(name: "AgentShelf"),
        .testTarget(name: "AgentShelfTests", dependencies: ["AgentShelf"])
    ]
)
