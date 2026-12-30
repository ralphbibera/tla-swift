import Foundation

enum PackageResult: String, Codable {
  /// Every function that changes the state was checked.
  case covered
  /// Some functions were left out, and the run names them.
  case partial
  /// A call that crashes the program was found.
  case trap
  /// A rule was broken.
  case violated
  case refused
}

struct PackageCase: Codable {
  let name: String
  let repository: String
  let commit: String
  let file: String
  /// How many calls in a row are tried, 3 unless given.
  let calls: Int?
  let result: PackageResult
}

func packageResult(_ result: CommandResult) -> PackageResult {
  switch result.exitCode {
  case 0: return result.allOutput.contains("NOT COVERED by this result") ? .partial : .covered
  case 12: return .violated
  case 14 where result.allOutput.contains("\"Swift traps: "): return .trap
  default: return .refused
  }
}

/// Checks one file of each open-source package, at a fixed commit, and compares with the recorded result.
func checkPackages(
  in directory: URL, checkouts: URL, checker: [String], filter: String?
) throws -> Bool {
  let cases = try JSONDecoder().decode(
    [PackageCase].self,
    from: try Data(contentsOf: directory.appendingPathComponent("packages.json"))
  ).filter { filter.map($0.name.contains) ?? true }
  guard !cases.isEmpty else { throw ScriptError("No package matches \(filter ?? "")") }
  var isSame = true
  var working = 0
  for item in cases {
    let checkout = checkouts.appendingPathComponent("\(item.commit)")
    try fetch(item, to: checkout)
    let rule = directory.appendingPathComponent("rules/\(item.name).swift").path
    let run = try runCommand(
      checker + [
        "-calls", "\(item.calls ?? 3)", "-noGenerateSpecTE",
        checkout.appendingPathComponent(item.file).path, rule,
      ],
      timeout: 600)
    let result = packageResult(run)
    if result != .refused { working += 1 }
    let reason =
      result == .refused || result != item.result
      ? run.allOutput.split(separator: "\n").first { $0.contains("rror") }.map {
        " \($0.prefix(300))"
      } ?? "" : ""
    let change = result == item.result ? "" : " (recorded: \(item.result.rawValue))"
    print("\(result.rawValue)\(change) \(item.name) \(Int(run.seconds))s\(reason)")
    if result != item.result { isSame = false }
  }
  print("SUMMARY working=\(working) of \(cases.count)")
  return isSame
}

private func fetch(_ item: PackageCase, to checkout: URL) throws {
  if isDirectory(checkout) { return }
  let partial = checkout.appendingPathExtension("partial")
  if isDirectory(partial) { try FileManager.default.removeItem(at: partial) }
  try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
  for arguments in [
    ["init", "--quiet"], ["fetch", "--quiet", "--depth", "1", item.repository, item.commit],
    ["checkout", "--quiet", "FETCH_HEAD"],
  ] {
    let result = try runCommand(["git", "-C", partial.path] + arguments, timeout: 600)
    guard result.exitCode == 0 else {
      throw ScriptError("Can't fetch \(item.repository) at \(item.commit): \(result.allOutput)")
    }
  }
  try FileManager.default.moveItem(at: partial, to: checkout)
}
