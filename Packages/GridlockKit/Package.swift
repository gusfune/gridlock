// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "GridlockKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "GridlockAX", targets: ["GridlockAX"]),
    .library(name: "GridlockCore", targets: ["GridlockCore"]),
    .library(name: "GridlockEngine", targets: ["GridlockEngine"]),
    .library(name: "GridlockHotkeys", targets: ["GridlockHotkeys"]),
  ],
  targets: [
    .target(name: "GridlockAX", path: "Sources/AX"),
    .target(name: "GridlockCore", path: "Sources/Core"),
    .target(name: "GridlockEngine", dependencies: ["GridlockCore", "GridlockAX"], path: "Sources/Engine"),
    .target(name: "GridlockHotkeys", dependencies: ["GridlockCore"], path: "Sources/Hotkeys"),
    .executableTarget(
      name: "GridlockIntegration",
      dependencies: ["GridlockCore", "GridlockAX", "GridlockEngine", "GridlockHotkeys"],
      path: "Sources/Integration"),
    .testTarget(name: "GridlockAXTests", dependencies: ["GridlockAX"], path: "Tests/AXTests"),
    .testTarget(name: "GridlockCoreTests", dependencies: ["GridlockCore"], path: "Tests/CoreTests"),
    .testTarget(
      name: "GridlockEngineTests", dependencies: ["GridlockEngine", "GridlockCore"], path: "Tests/EngineTests"
    ),
    .testTarget(
      name: "GridlockHotkeysTests", dependencies: ["GridlockHotkeys", "GridlockCore"],
      path: "Tests/HotkeysTests"
    ),
  ]
)
