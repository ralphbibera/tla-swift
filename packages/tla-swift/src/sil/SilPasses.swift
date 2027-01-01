import Foundation

/// Optimizer passes that copy generic functions for the types they are used with, and that load
/// the library functions they call. All others are turned off, so the code stays as written.
private let specializingPasses: Set<String> = [
  "performance-linker", "generic-specializer", "devirtualizer", "late-deadfuncelim",
  "allocbox-to-stack",
]

// A pass is listed when it runs, and some run only on certain code.
private let passProbe = """
  final class Node { var next: Node?; var items = [1] }
  struct Bag<T: Hashable> { var all: Set<T> = []; mutating func add(_ one: T) { all.insert(one) } }
  var total = 0
  func use(_ node: Node, _ names: [String], _ pick: (String) throws -> Int) rethrows -> String {
    var bag = Bag<Int>()
    for name in names { bag.add(try pick(name)); node.items.append(name.count) }
    total += node.items.filter { $0 > 1 }.map { $0 * 2 }.reduce(0, +)
    return "\\(bag.all.count) \\(node.next == nil)"
  }
  """

/// Compiler options for a program whose generic code is copied for each type.
func readSpecializingOptions(in directory: URL) throws -> [String] {
  guard let compiler = silCompiler else { return try probeSpecializingOptions(in: directory) }
  let attributes = try FileManager.default.attributesOfItem(atPath: compiler.path)
  let identity = [
    compiler.path, "\(attributes[.size] ?? 0)",
    "\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)", passProbe,
    specializingPasses.sorted().joined(separator: " "),
  ].joined(separator: "\n")
  let kept = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
    .appendingPathComponent("tla-swift/passes-\(try getTemporaryName(identity)).json")
  if let kept, let data = FileManager.default.contents(atPath: kept.path),
    let options = try? JSONDecoder().decode([String].self, from: data)
  {
    return options
  }
  let options = try probeSpecializingOptions(in: directory)
  if let kept {
    do {
      try FileManager.default.createDirectory(
        at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(options).write(to: kept, options: .atomic)
    } catch {
      // The options are read again next time where the cache can't be written.
    }
  }
  return options
}

/// Finding it takes a third of the time of a compile, and it stays the same while the program runs.
let silCompiler = findCompiler()

/// The compiler behind `swiftc`, or nil where a tool such as swiftly picks one for each folder.
private func findCompiler() -> URL? {
  var path: String?
  for folder in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":") {
    let candidate = "\(folder)/swiftc"
    if FileManager.default.isExecutableFile(atPath: candidate) {
      path = candidate
      break
    }
  }
  #if os(macOS)
    if path == "/usr/bin/swiftc", let found = try? runSwiftTool(["xcrun", "-f", "swiftc"]),
      found.status == 0
    {
      path = String(decoding: found.output, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
  #endif
  guard let path else { return nil }
  let compiler = URL(fileURLWithPath: path).resolvingSymlinksInPath().deletingLastPathComponent()
    .appendingPathComponent("swift-frontend")
  return FileManager.default.isExecutableFile(atPath: compiler.path) ? compiler : nil
}

func probeSpecializingOptions(in directory: URL) throws -> [String] {
  let probe = directory.appendingPathComponent("Probe.swift")
  try Data(passProbe.utf8).write(to: probe)
  func passes(_ mode: String) throws -> Set<String> {
    let listed = try runSwiftTool([
      "swiftc", "-emit-sil", "-wmo", "-parse-as-library", mode, "-Xllvm", "-sil-print-pass-name",
      "-o", directory.appendingPathComponent("probe.sil").path, probe.path,
    ])
    guard listed.status == 0 else {
      throw SilError(description: "the Swift compiler can't list its passes:\n\(listed.errors)")
    }
    let text = String(decoding: listed.output, as: UTF8.self) + listed.errors
    return Set(
      text.split(whereSeparator: { !($0.isLetter || $0.isNumber || "-()".contains($0)) })
        .filter { $0.hasPrefix("(") && $0.hasSuffix(")") }.map { String($0.dropFirst().dropLast()) }
    )
  }
  let extra = try passes("-O").subtracting(passes("-Onone")).subtracting(specializingPasses)
  return ["-O", "-assert-config", "Debug"]
    + extra.sorted().filter { !$0.hasPrefix("ownership") }
    .flatMap { ["-Xllvm", "-sil-disable-pass=\($0)"] }
}
