import Foundation

/// Recorded or deliberately odd Swift, which formatting would change.
private let unformattedFolders = [
  "scripts/audit-cases/", "packages/tla-swift/tests/fixtures/", "packages/conformance/test/",
  "packages/conformance/swift-packages/", "examples/",
]

/// Formats the repository's Swift files with swift-format. Returns the files that weren't formatted.
func formatSources(isCheck: Bool) throws -> [String] {
  let listed = try runCommand(["git", "ls-files", "*.swift"])
  guard listed.exitCode == 0 else { throw ScriptError("git ls-files: \(listed.errorOutput)") }
  let files = listed.output.split(separator: "\n").map(String.init).filter { file in
    !unformattedFolders.contains(where: file.hasPrefix)
  }
  let scratch = FileManager.default.temporaryDirectory
    .appendingPathComponent("tla-format-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: scratch) }
  for file in files + [".swift-format"] {
    let copy = scratch.appendingPathComponent(file)
    try FileManager.default.createDirectory(
      at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: file), to: copy)
  }
  let result = try runCommand(["swift", "format", "--in-place", "--parallel"] + files, in: scratch)
  guard result.exitCode == 0 else { throw ScriptError("swift format: \(result.errorOutput)") }
  let changed = try files.filter { file in
    try readText(URL(fileURLWithPath: file)) != readText(scratch.appendingPathComponent(file))
  }
  if !isCheck {
    for file in changed {
      try writeText(
        readText(scratch.appendingPathComponent(file)), to: URL(fileURLWithPath: file))
    }
  }
  return changed
}
