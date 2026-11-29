// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "apfel-leitstelle",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ApfelLeitstelle", targets: ["ApfelLeitstelle"])],
    targets: [
        .executableTarget(name: "ApfelLeitstelle"),
        .testTarget(name: "ApfelLeitstelleTests", dependencies: ["ApfelLeitstelle"])
    ]
)
