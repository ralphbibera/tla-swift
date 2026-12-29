/// tla-ts src/prover/find-solvers.ts
import Foundation

#if os(Windows)
  private let executableSuffix = ".exe"
  private let pathDelimiter = ";"
#else
  private let executableSuffix = ""
  private let pathDelimiter = ":"
#endif

private func isExecutable(_ path: String) -> Bool {
  var isDirectory: ObjCBool = false
  guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
    !isDirectory.boolValue
  else { return false }
  return FileManager.default.isExecutableFile(atPath: path)
}

private func getPathDirectories(_ environment: [String: String]) -> [String] {
  (environment["PATH"] ?? "").split(separator: pathDelimiter).map(String.init).filter {
    !$0.isEmpty
  }
}

private func findTlapmPaths(_ environment: [String: String]) -> [String] {
  getPathDirectories(environment)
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
  // tlapm looks in its own backends/bin before the PATH.
  let directories =
    backends.map { ($0 as NSString).appendingPathComponent("bin") }
    + getPathDirectories(environment)

  func find(_ solver: Solver) -> SolverLookup {
    guard let spec = solvers[solver] else {
      return .missing(
        MissingSolver(
          solver: solver, executable: solver,
          searchPath: directories.joined(separator: pathDelimiter)))
    }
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
            searchPath: searched.joined(separator: pathDelimiter)))
      }
      paths.append(path)
    }
    return .installed(InstalledSolver(solver: solver, paths: paths))
  }

  var lookups: SolverLookups = [:]
  for solver in solverNames {
    lookups[solver] = find(solver)
  }
  return lookups
}
