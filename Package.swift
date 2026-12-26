// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "tla-swift",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "TLA", targets: ["TLA"]),
    .executable(name: "tla", targets: ["tla"])
  ],
  targets: [
    .systemLibrary(name: "CZlib", path: "packages/CZlib"),
    .target(
      name: "TLA", dependencies: ["CZlib"], path: "packages/tla-swift",
      exclude: ["src/cli", "tests"], sources: ["src"],
      resources: [.copy("modules")],
      swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(
      name: "tla", dependencies: ["TLA"], path: "packages/tla-swift/src/cli",
      swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(name: "conformance", path: "packages/conformance/scripts"),
    .testTarget(
      name: "TLATests", dependencies: ["TLA"], path: "packages/tla-swift/tests",
      swiftSettings: [.swiftLanguageMode(.v5)])
  ]
)
