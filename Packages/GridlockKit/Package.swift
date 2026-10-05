// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "GridlockKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "GridlockAX", targets: ["GridlockAX"]),
    .library(name: "GridlockCore", targets: ["GridlockCore"]),
  ],
  targets: [
    .target(name: "GridlockAX", path: "Sources/AX"),
    .target(name: "GridlockCore", path: "Sources/Core"),
    .testTarget(name: "GridlockAXTests", dependencies: ["GridlockAX"], path: "Tests/AXTests"),
    .testTarget(name: "GridlockCoreTests", dependencies: ["GridlockCore"], path: "Tests/CoreTests"),
  ]
)
