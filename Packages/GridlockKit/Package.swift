// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "GridlockKit",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "GridlockAX", targets: ["GridlockAX"])
  ],
  targets: [
    .target(name: "GridlockAX", path: "Sources/AX"),
    .testTarget(name: "GridlockAXTests", dependencies: ["GridlockAX"], path: "Tests/AXTests"),
  ]
)
