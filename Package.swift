// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "MulticaProxyHelper", platforms: [.macOS(.v13)],
  products: [.executable(name: "MulticaProxyHelper", targets: ["MPHMac"])],
  targets: [
    .target(name: "MPHCore", path: "Sources/Core"),
    .executableTarget(name: "MPHMac", dependencies: ["MPHCore"], path: "Sources/macOS"),
  ])
