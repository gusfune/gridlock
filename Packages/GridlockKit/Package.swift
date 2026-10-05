// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "GridlockKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "GridlockAX", targets: ["GridlockAX"]),
    .library(name: "GridlockCore", targets: ["GridlockCore"]),
    .library(name: "GridlockEngine", targets: ["GridlockEngine"]),
  ],
  targets: [
    .target(name: "GridlockAX", path: "Sources/AX"),
    .target(name: "GridlockCore", path: "Sources/Core"),
    .target(name: "GridlockEngine", dependencies: ["GridlockCore", "GridlockAX"], path: "Sources/Engine"),
    .executableTarget(
      name: "GridlockIntegration", dependencies: ["GridlockCore", "GridlockAX", "GridlockEngine"],
      path: "Sources/Integration"),
    .testTarget(name: "GridlockAXTests", dependencies: ["GridlockAX"], path: "Tests/AXTests"),
    .testTarget(name: "GridlockCoreTests", dependencies: ["GridlockCore"], path: "Tests/CoreTests"),
    .testTarget(
      name: "GridlockEngineTests", dependencies: ["GridlockEngine", "GridlockCore"], path: "Tests/EngineTests"
    ),
  ]
)
