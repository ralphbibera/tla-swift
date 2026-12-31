// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "tla-swift",
  platforms: [.macOS(.v13)],
  products: [
    .library(name: "TLA", targets: ["TLA"]),
    .executable(name: "tla", targets: ["TlaCommand"]),
  ],
  targets: [
    .target(
      name: "TLA", path: "packages/tla-swift",
      exclude: ["src/cli/main.swift", "tests", "modules"], sources: ["src"],
      swiftSettings: [
        .swiftLanguageMode(.v5)
      ]),
    // Not named "tla": older SwiftPM would mix up its build folder with that of TLA on a Mac.
    .executableTarget(
      name: "TlaCommand", dependencies: ["TLA"], path: "packages/tla-swift/src/cli",
      exclude: [
        "Cli.swift", "JavaLaunch.swift", "Options.swift",
        "Run.swift", "RuntimeInvariants.swift", "Shared.swift",
        "Tlapm.swift", "TlapmConfig.swift", "Tlc.swift", "TlcArguments.swift",
        "TlcOutput.swift", "TlcOutputProgress.swift", "TlcRun.swift", "TlcUsage.swift",
        "TraceFile.swift", "XmlExporter.swift",
      ],
      sources: ["main.swift"],
      swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(
      name: "conformance", path: "packages/conformance/scripts",
      exclude: ["apply-corrections.sh", "fetch-tlapm.sh"]),
    .executableTarget(name: "scripts", path: "scripts/src"),
    .testTarget(
      name: "TLATests", dependencies: ["TLA"], path: "packages/tla-swift/tests",
      exclude: ["fixtures"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "ConformanceTests", dependencies: ["conformance"], path: "packages/conformance/tests"),
    .testTarget(name: "ScriptsTests", dependencies: ["scripts"], path: "scripts/tests/swift"),
  ]
)
