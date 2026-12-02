// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "windowd",
  platforms: [.macOS(.v13)],
  targets: [
    .target(name: "WindowdCore"),
    .executableTarget(name: "windowd", dependencies: ["WindowdCore"]),
    .testTarget(name: "WindowdCoreTests", dependencies: ["WindowdCore"]),
  ]
)
