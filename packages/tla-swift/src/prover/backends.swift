import Foundation

enum SolverName: String, CaseIterable {
  case z3
  case cvc5
  case verit
  case yices
  case zenon
  case isabelle
  case ls4
  case spass
  case tptp
  case zipper
}

public enum Backend: String, CaseIterable, Sendable {
  case smt
  case z3
  case cvc5
  case verit
  case yices
  case zenon
  case isabelle
  case ls4
  case spass
  case tptp
  case zipper

  var solver: SolverName? {
    self == .smt ? nil : SolverName(rawValue: rawValue)
  }
}

enum Verdict: String, Equatable {
  case unsat
  case sat
  case unknown
}

struct Decision {
  let verdict: Verdict
  let output: String
  let errorOutput: String
  let failure: String?
  let ending: ProcessEnding
  let timeUsedMs: Double
}

struct SolverCommandSpec {
  let executable: String
  let getArguments: (String, String) -> [String]
  let getEnvironment: ((String) -> [String: String])?

  init(
    executable: String, getArguments: @escaping (String, String) -> [String],
    getEnvironment: ((String) -> [String: String])? = nil
  ) {
    self.executable = executable
    self.getArguments = getArguments
    self.getEnvironment = getEnvironment
  }
}

struct SolverSpec {
  let title: String
  let website: String?
  let commands: [SolverCommandSpec]
  let sessionArguments: [String]?
}

private let z3Arguments = ["-smt2", "-v:0", "AUTO_CONFIG=false", "smt.MBQI=true"]
private let cvc5Arguments = ["--lang", "smt2"]
private let isabelleHeaps = ["Pure", "TLA+", "Options"]

private func jsonQuoted(_ text: String) -> String {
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

private func isabelleHome(_ polyPath: String) -> String {
  polyPath.hasSuffix("/poly/poly") ? String(polyPath.dropLast("/poly/poly".count)) : polyPath
}

let SOLVERS: [SolverName: SolverSpec] = [
  .z3: SolverSpec(
    title: "Z3", website: "https://github.com/Z3Prover/z3/releases",
    commands: [
      SolverCommandSpec(executable: "z3", getArguments: { path, _ in z3Arguments + [path] })
    ],
    sessionArguments: z3Arguments + ["-in"]),
  .cvc5: SolverSpec(
    title: "cvc5", website: "https://github.com/cvc5/cvc5/releases",
    commands: [
      SolverCommandSpec(
        executable: "cvc5", getArguments: { path, _ in cvc5Arguments + [path] })
    ],
    sessionArguments: cvc5Arguments),
  .verit: SolverSpec(
    title: "veriT", website: "https://www.verit-solver.org",
    commands: [
      SolverCommandSpec(
        executable: "veriT",
        getArguments: { path, _ in
          [
            "--input=smtlib2", "--disable-ackermann", "--disable-banner",
            "--disable-print-success", path,
          ]
        })
    ], sessionArguments: nil),
  .yices: SolverSpec(
    title: "Yices", website: "https://github.com/SRI-CSL/yices2/releases",
    commands: [SolverCommandSpec(executable: "yices-smt2", getArguments: { path, _ in [path] })],
    sessionArguments: nil),
  .zenon: SolverSpec(
    title: "Zenon", website: nil,
    commands: [
      SolverCommandSpec(
        executable: "zenon",
        getArguments: { path, _ in ["-p0", "-x", "tla", "-oisar", "-max-time", "1d", path] })
    ],
    sessionArguments: nil),
  .isabelle: SolverSpec(
    title: "Isabelle/TLA+", website: nil,
    commands: [
      SolverCommandSpec(
        executable: "Isabelle-install/poly/poly",
        getArguments: { path, polyPath in
          let home = isabelleHome(polyPath)
          let heaps = isabelleHeaps.map { jsonQuoted("\(home)/heaps/\($0)") }
            .joined(separator: ",")
          let thyPath = path.hasSuffix(".thy") ? String(path.dropLast(4)) : path
          return [
            "--eval", "PolyML.SaveState.loadHierarchy [\(heaps)]",
            "--eval",
            "(use_thy \(jsonQuoted(thyPath)); writeln \"((TLAPS SUCCESS))\")",
          ]
        },
        getEnvironment: { polyPath in
          let home = isabelleHome(polyPath)
          return ["ISABELLE_HOME": home, "ML_HOME": "\(home)/poly"]
        })
    ], sessionArguments: nil),
  .ls4: SolverSpec(
    title: "LS4", website: nil,
    commands: [
      SolverCommandSpec(executable: "ptl_to_trp", getArguments: { path, _ in ["-i", path] }),
      SolverCommandSpec(executable: "ls4", getArguments: { _, _ in [] }),
    ], sessionArguments: nil),
  .spass: SolverSpec(
    title: "SPASS", website: "https://www.spass-prover.org",
    commands: [
      SolverCommandSpec(
        executable: "SPASS",
        getArguments: { path, _ in
          ["-Auto", "-TPTP", "-PGiven=0", "-PProblem=0", "-PStatistic=0", path]
        })
    ], sessionArguments: nil),
  .tptp: SolverSpec(
    title: "E", website: "https://www.eprover.org",
    commands: [
      SolverCommandSpec(
        executable: "eprover",
        getArguments: { path, _ in ["--auto", "--tstp-format", "--silent", path] })
    ], sessionArguments: nil),
  .zipper: SolverSpec(
    title: "Zipperposition", website: "https://github.com/sneeuwballen/zipperposition/releases",
    commands: [
      SolverCommandSpec(executable: "zipperposition", getArguments: { path, _ in [path] })
    ], sessionArguments: nil),
]

let TLAPS_WEBSITE = "https://github.com/tlaplus/tlapm/releases"

func getMissingMessage(_ backend: Backend) -> String {
  if backend == .smt {
    return "No SMT solver is installed. Get Z3 from \(SOLVERS[.z3]!.website!) and put it on the PATH."
  }
  let solver = SOLVERS[backend.solver!]!
  if let website = solver.website {
    return "\(solver.title) is not installed. Get it from \(website) and put it on the PATH."
  }
  return
    "\(solver.title) is not installed. It comes with TLAPS: get TLAPS from \(TLAPS_WEBSITE) and put tlapm on the PATH."
}

struct InstalledSolver {
  let solver: SolverName
  let paths: [String]
}

struct MissingSolver {
  let solver: SolverName
  let executable: String
  let searchPath: String
}

enum SolverLookup {
  case installed(InstalledSolver)
  case missing(MissingSolver)

  var kind: String {
    switch self {
    case .installed: return "installed"
    case .missing: return "missing"
    }
  }

  var solver: SolverName {
    switch self {
    case .installed(let value): return value.solver
    case .missing(let value): return value.solver
    }
  }

  var paths: [String]? {
    if case .installed(let value) = self { return value.paths }
    return nil
  }

  var executable: String? {
    if case .missing(let value) = self { return value.executable }
    return nil
  }

  var searchPath: String? {
    if case .missing(let value) = self { return value.searchPath }
    return nil
  }
}

typealias SolverLookups = [SolverName: SolverLookup]

let SMT_SOLVERS: [SolverName] = [.z3, .cvc5, .verit, .yices]

func findSmtSolver(_ lookups: SolverLookups) -> SolverLookup {
  for solver in SMT_SOLVERS {
    if case .installed(let installed) = lookups[solver] { return .installed(installed) }
  }
  return lookups[.z3]!
}

let BACKENDS: [Backend] = Backend.allCases

func isBackend(_ prover: String) -> Bool {
  Backend(rawValue: prover) != nil
}

private func regexMatches(_ text: String, _ pattern: String, caseInsensitive: Bool = false) -> Bool {
  var options: NSRegularExpression.Options = [.anchorsMatchLines]
  if caseInsensitive { options.insert(.caseInsensitive) }
  guard let expression = try? NSRegularExpression(pattern: pattern, options: options) else {
    return false
  }
  return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
}

private let zenonProofPattern =
  "^\\(\\* PROOF-FOUND \\*\\)(?![\\s\\S]*zenon_not_subseteq_cap)[\\s\\S]*^\\(\\* END-PROOF \\*\\)$"
private let isabelleProofPattern = "^\\(\\(TLAPS SUCCESS\\)\\)"
private let ls4ProofPattern = "^UNSAT\\b"
private let smtProofPattern =
  "^unsat\\s*$|SPASS beiseite: Proof found|SZS status (?:Theorem|ContradictoryAxioms)"

func getVerdict(_ backend: Backend, _ output: String) -> Verdict {
  let matched: Bool
  switch backend {
  case .zenon:
    matched = regexMatches(output, zenonProofPattern)
  case .isabelle:
    matched = regexMatches(output, isabelleProofPattern)
  case .ls4:
    matched = regexMatches(output, ls4ProofPattern)
  default:
    matched = regexMatches(output, smtProofPattern)
  }
  if matched { return .unsat }
  return regexMatches(output, "^sat", caseInsensitive: true) ? .sat : .unknown
}
