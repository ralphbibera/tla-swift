import Foundation

#if os(Windows)
private let executableSuffix = ".exe"
#else
private let executableSuffix = ""
#endif

private func isExecutable(_ path: String) -> Bool {
  var isDirectory: ObjCBool = false
  guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
    !isDirectory.boolValue
  else { return false }
  return FileManager.default.isExecutableFile(atPath: path)
}

private func pathDirectories(_ environment: [String: String]) -> [String] {
  (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { !$0.isEmpty }
}

private func findTlapmPaths(_ environment: [String: String]) -> [String] {
  pathDirectories(environment)
    .map { ($0 as NSString).appendingPathComponent("tlapm\(executableSuffix)") }
    .filter(isExecutable)
}

func findTlapm(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
  findTlapmPaths(environment).first
}

func findTlapsDirectories(
  _ environment: [String: String] = ProcessInfo.processInfo.environment
) -> [String] {
  findTlapmPaths(environment).map { tlapm in
    let resolved = URL(fileURLWithPath: tlapm).resolvingSymlinksInPath()
    return resolved.deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("lib").appendingPathComponent("tlapm").path
  }
}

func findSolvers(
  _ environment: [String: String] = ProcessInfo.processInfo.environment
) -> SolverLookups {
  let backends = findTlapsDirectories(environment).map {
    ($0 as NSString).appendingPathComponent("backends")
  }
  let directories =
    backends.map { ($0 as NSString).appendingPathComponent("bin") }
    + pathDirectories(environment)

  func find(_ solver: SolverName) -> SolverLookup {
    let spec = SOLVERS[solver]!
    var paths: [String] = []
    for command in spec.commands {
      let searched = command.executable.contains("/") ? backends : directories
      var found: String?
      for directory in searched {
        let path = (directory as NSString).appendingPathComponent(
          "\(command.executable)\(executableSuffix)")
        if isExecutable(path) {
          found = path
          break
        }
      }
      guard let path = found else {
        return .missing(
          MissingSolver(
            solver: solver, executable: command.executable,
            searchPath: searched.joined(separator: ":")))
      }
      paths.append(path)
    }
    return .installed(InstalledSolver(solver: solver, paths: paths))
  }

  var lookups: SolverLookups = [:]
  for solver in SolverName.allCases {
    lookups[solver] = find(solver)
  }
  return lookups
}
