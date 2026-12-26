// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "tla-swift",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "TLA", targets: ["TLA"])
  ],
  targets: [
    .target(
      name: "TLA", path: "packages/tla-swift",
      exclude: ["src/cli", "src/contracts", "src/tlc/LICENSE-tlaplus", "tests"], sources: ["src"],
      resources: [.copy("modules")],
      swiftSettings: [.swiftLanguageMode(.v5)])
  ]
)
