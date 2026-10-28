// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "GridlockKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "GridlockAX", targets: ["GridlockAX"]),
    .library(name: "GridlockConfig", targets: ["GridlockConfig"]),
    .library(name: "GridlockCore", targets: ["GridlockCore"]),
    .library(name: "GridlockEngine", targets: ["GridlockEngine"]),
    .library(name: "GridlockHotkeys", targets: ["GridlockHotkeys"]),
    .library(name: "GridlockIPC", targets: ["GridlockIPC"]),
  ],
  targets: [
    .target(name: "GridlockAX", path: "Sources/AX"),
    .target(name: "GridlockCore", path: "Sources/Core"),
    .target(name: "GridlockEngine", dependencies: ["GridlockCore", "GridlockAX"], path: "Sources/Engine"),
    .target(name: "GridlockHotkeys", dependencies: ["GridlockCore"], path: "Sources/Hotkeys"),
    .target(name: "GridlockIPC", dependencies: ["GridlockCore"], path: "Sources/IPC"),
    .target(
      name: "GridlockConfig", dependencies: ["GridlockCore", "GridlockEngine", "GridlockHotkeys"],
      path: "Sources/Config"),
    .executableTarget(
      name: "GridlockIntegration",
      dependencies: ["GridlockCore", "GridlockAX", "GridlockConfig", "GridlockEngine", "GridlockHotkeys"],
      path: "Sources/Integration"),
    .testTarget(name: "GridlockAXTests", dependencies: ["GridlockAX"], path: "Tests/AXTests"),
    .testTarget(
      name: "GridlockConfigTests", dependencies: ["GridlockConfig", "GridlockCore", "GridlockEngine"],
      path: "Tests/ConfigTests"),
    .testTarget(name: "GridlockCoreTests", dependencies: ["GridlockCore"], path: "Tests/CoreTests"),
    .testTarget(
      name: "GridlockEngineTests", dependencies: ["GridlockEngine", "GridlockCore", "GridlockAX"],
      path: "Tests/EngineTests"
    ),
    .testTarget(
      name: "GridlockIPCTests", dependencies: ["GridlockIPC", "GridlockCore"], path: "Tests/IPCTests"),
    .testTarget(
      name: "GridlockHotkeysTests", dependencies: ["GridlockHotkeys", "GridlockCore"],
      path: "Tests/HotkeysTests"
    ),
  ]
)
