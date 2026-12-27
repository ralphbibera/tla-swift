import Foundation

let TLAPM_VERSION = "b91fb6c"

struct TlapmConfig {
  let solvers: SolverLookups
  let smtCommand: String?
  let workers: Int
  let isFlattened: Bool
}

private let tlapmConfigTitle = "-------------------- tlapm configuration --------------------"

private func tlapmConfigQuoted(_ text: String) -> String {
  var result = "\""
  for character in text {
    switch character {
    case "\\": result += "\\\\"
    case "\"": result += "\\\""
    case "\n": result += "\\n"
    case "\r": result += "\\r"
    case "\t": result += "\\t"
    default: result.append(character)
    }
  }
  return result + "\""
}

private func formatTlapmLookup(_ title: String, _ lookup: SolverLookup) -> String {
  switch lookup {
  case .installed(let installed):
    return "\(title) == \(tlapmConfigQuoted(installed.paths.joined(separator: " | ")))"
  case .missing(let missing):
    return getMissingMessage(Backend(rawValue: missing.solver.rawValue)!)
  }
}

func formatTlapmConfig(_ config: TlapmConfig) -> String {
  var lines = [
    tlapmConfigTitle,
    "version == \(tlapmConfigQuoted(TLAPM_VERSION))",
    "max_threads == \(config.workers)",
  ]
  for solver in SolverName.allCases {
    let lookup = config.solvers[solver]!
    lines.append(formatTlapmLookup(SOLVERS[solver]!.title, lookup))
  }
  let smt =
    config.smtCommand.map { "SMT == \(tlapmConfigQuoted($0))" }
    ?? formatTlapmLookup("SMT", findSmtSolver(config.solvers))
  lines.append(smt)
  lines.append("flatten_obligations == \(config.isFlattened ? "TRUE" : "FALSE")")
  lines.append("normalize == TRUE")
  lines.append(String(repeating: "=", count: tlapmConfigTitle.count))
  return lines.joined(separator: "\n")
}
