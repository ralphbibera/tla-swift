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
    .target(
      name: "TLA", path: "packages/tla-swift",
      exclude: ["src/cli", "tests", "modules"], sources: ["src"],
      swiftSettings: [
        .swiftLanguageMode(.v5),
        .unsafeFlags(
          ["-no-whole-module-optimization"], .when(configuration: .release)),
      ]),
    .executableTarget(
      name: "tla", dependencies: ["TLA"], path: "packages/tla-swift/src/cli",
      swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(name: "conformance", path: "packages/conformance/scripts"),
    .executableTarget(name: "scripts", path: "scripts/src"),
    .testTarget(
      name: "TLATests", dependencies: ["TLA"], path: "packages/tla-swift/tests",
      exclude: ["fixtures"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "ConformanceTests", dependencies: ["conformance"], path: "packages/conformance/tests"),
    .testTarget(name: "ScriptsTests", dependencies: ["scripts"], path: "scripts/tests/swift")
  ]
)
