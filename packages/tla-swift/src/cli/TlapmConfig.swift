/// tla-ts src/cli/tlapm-config.ts

private let configTitle = "-------------------- tlapm configuration --------------------"

struct TlapmConfig {
  let solvers: SolverLookups
  let smtCommand: String?
  let workers: Int
  let isFlattened: Bool
}

private func formatLookup(_ title: String, _ lookup: SolverLookup) -> String {
  switch lookup {
  case .missing(let missing):
    return getMissingMessage(missing.solver)
  case .installed(let installed):
    return "\(title) == \(toJsonText(installed.paths.joined(separator: " | ")))"
  }
}

func formatTlapmConfig(_ config: TlapmConfig) -> String {
  var lines = [
    configTitle,
    "version == \(toJsonText(tlapmVersion))",
    "max_threads == \(config.workers)",
  ]
  for solver in solverNames {
    guard let lookup = config.solvers[solver], let spec = solvers[solver] else { continue }
    lines.append(formatLookup(spec.title, lookup))
  }
  lines.append(
    config.smtCommand.map { "SMT == \(toJsonText($0))" }
      ?? formatLookup("SMT", findSmtSolver(config.solvers)))
  lines.append("flatten_obligations == \(config.isFlattened ? "TRUE" : "FALSE")")
  lines.append("normalize == TRUE")
  lines.append(String(repeating: "=", count: configTitle.count))
  return lines.joined(separator: "\n")
}
