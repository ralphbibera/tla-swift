/// tla-ts src/prover/backends.ts

/// The provers tla-swift can run, under the names tlapm gives them. "smt" is the first installed SMT solver, "spass" is SPASS, "tptp" is E and "zipper" is Zipperposition.
typealias Backend = String

let solverNames: [Solver] = [
  "z3",
  "cvc5",
  "verit",
  "yices",
  "zenon",
  "isabelle",
  "ls4",
  "spass",
  "tptp",
  "zipper",
]

typealias Solver = String

enum Verdict: String, Sendable {
  case unsat
  case sat
  case unknown
}

/// `ProcessEnding` of run-process.ts.

struct Decision: Sendable {
  var verdict: Verdict
  var output: String
  var errorOutput: String
  var failure: String?
  var ending: ProcessEnding
  var timeUsedMs: Double
}

struct SolverCommand: Sendable {
  var executable: String
  var getArguments: @Sendable (String, String) -> [String]
  var getEnvironment: (@Sendable (String) -> [String: String])?
}

struct SolverSpec: Sendable {
  var title: String
  var website: String?
  var commands: [SolverCommand]
  var sessionArguments: [String]?
}

private let z3Arguments = ["-smt2", "-v:0", "AUTO_CONFIG=false", "smt.MBQI=true"]

private let cvc5Arguments = ["--lang", "smt2"]

private let isabelleHeaps = ["Pure", "TLA+", "Options"]

private func getIsabelleHome(_ polyPath: String) -> String {
  let suffix = "/poly/poly"
  return polyPath.hasSuffix(suffix) ? String(polyPath.dropLast(suffix.count)) : polyPath
}

private func dropThySuffix(_ path: String) -> String {
  let suffix = ".thy"
  return path.hasSuffix(suffix) ? String(path.dropLast(suffix.count)) : path
}

// The commands of tlapm's src/params.ml, which runs a list of them as a pipeline.
let solvers: [Solver: SolverSpec] = [
  "z3": SolverSpec(
    title: "Z3",
    website: "https://github.com/Z3Prover/z3/releases",
    commands: [SolverCommand(executable: "z3", getArguments: { path, _ in z3Arguments + [path] })],
    sessionArguments: z3Arguments + ["-in"]
  ),
  "cvc5": SolverSpec(
    title: "cvc5",
    website: "https://github.com/cvc5/cvc5/releases",
    commands: [
      SolverCommand(executable: "cvc5", getArguments: { path, _ in cvc5Arguments + [path] })
    ],
    sessionArguments: cvc5Arguments
  ),
  "verit": SolverSpec(
    title: "veriT",
    website: "https://www.verit-solver.org",
    commands: [
      SolverCommand(
        executable: "veriT",
        getArguments: { path, _ in
          [
            "--input=smtlib2",
            "--disable-ackermann",
            "--disable-banner",
            "--disable-print-success",
            path,
          ]
        }
      )
    ]
  ),
  "yices": SolverSpec(
    title: "Yices",
    website: "https://github.com/SRI-CSL/yices2/releases",
    // Deviation from tlapm: it runs yices -tc, an option Yices 2 rejects.
    commands: [SolverCommand(executable: "yices-smt2", getArguments: { path, _ in [path] })]
  ),
  "zenon": SolverSpec(
    title: "Zenon",
    commands: [
      SolverCommand(
        executable: "zenon",
        getArguments: { path, _ in ["-p0", "-x", "tla", "-oisar", "-max-time", "1d", path] }
      )
    ]
  ),
  "isabelle": SolverSpec(
    title: "Isabelle/TLA+",
    commands: [
      SolverCommand(
        executable: "Isabelle-install/poly/poly",
        getArguments: { path, polyPath in
          let home = getIsabelleHome(polyPath)
          let heaps = isabelleHeaps.map { toJsonText("\(home)/heaps/\($0)") }.joined(separator: ",")
          return [
            "--eval",
            "PolyML.SaveState.loadHierarchy [\(heaps)]",
            "--eval",
            "(use_thy \(toJsonText(dropThySuffix(path))); writeln \"((TLAPS SUCCESS))\")",
          ]
        },
        getEnvironment: { polyPath in
          let home = getIsabelleHome(polyPath)
          return [
            "ISABELLE_HOME": home,
            "ML_HOME": "\(home)/poly",
          ]
        }
      )
    ]
  ),
  "ls4": SolverSpec(
    title: "LS4",
    commands: [
      SolverCommand(executable: "ptl_to_trp", getArguments: { path, _ in ["-i", path] }),
      SolverCommand(executable: "ls4", getArguments: { _, _ in [] }),
    ]
  ),
  "spass": SolverSpec(
    title: "SPASS",
    website: "https://www.spass-prover.org",
    commands: [
      SolverCommand(
        executable: "SPASS",
        getArguments: { path, _ in
          [
            "-Auto",
            "-TPTP",
            "-PGiven=0",
            "-PProblem=0",
            "-PStatistic=0",
            path,
          ]
        }
      )
    ]
  ),
  "tptp": SolverSpec(
    title: "E",
    website: "https://www.eprover.org",
    commands: [
      SolverCommand(
        executable: "eprover",
        getArguments: { path, _ in ["--auto", "--tstp-format", "--silent", path] }
      )
    ]
  ),
  "zipper": SolverSpec(
    title: "Zipperposition",
    website: "https://github.com/sneeuwballen/zipperposition/releases",
    commands: [SolverCommand(executable: "zipperposition", getArguments: { path, _ in [path] })]
  ),
]

let tlapsWebsite = "https://github.com/tlaplus/tlapm/releases"

func getMissingMessage(_ backend: Backend) -> String {
  if backend == "smt" {
    return
      "No SMT solver is installed. Get Z3 from \(solvers["z3"]?.website ?? "") and put it on the PATH."
  }
  guard let solver = solvers[backend] else {
    return "\(backend) is not installed."
  }
  return solver.website == nil
    ? "\(solver.title) is not installed. It comes with TLAPS: get TLAPS from \(tlapsWebsite) and put tlapm on the PATH."
    : "\(solver.title) is not installed. Get it from \(solver.website ?? "") and put it on the PATH."
}

struct InstalledSolver {
  var solver: Solver
  var paths: [String]
}

struct MissingSolver {
  var solver: Solver
  var executable: String
  var searchPath: String
}

enum SolverLookup {
  case installed(InstalledSolver)
  case missing(MissingSolver)
}

typealias SolverLookups = [Solver: SolverLookup]

private let smtSolvers: [Solver] = ["z3", "cvc5", "verit", "yices"]

// Deviation from tlapm: its SMT backend is always Z3, even where only another SMT solver is installed.
func findSmtSolver(_ lookups: SolverLookups) -> SolverLookup {
  for solver in smtSolvers {
    if let lookup = lookups[solver], case .installed = lookup { return lookup }
  }
  return lookups["z3"] ?? .missing(MissingSolver(solver: "z3", executable: "z3", searchPath: ""))
}

let backends: [Backend] = ["smt"] + solverNames

func isBackend(_ prover: String) -> Bool {
  backends.contains(prover)
}

private func isJsLineTerminator(_ unit: UInt16) -> Bool {
  unit == 0x0a || unit == 0x0d || unit == 0x2028 || unit == 0x2029
}

private func isJsWhitespace(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func isAsciiWord(_ unit: UInt16) -> Bool {
  (48...57).contains(unit) || (65...90).contains(unit) || (97...122).contains(unit) || unit == 95
}

private func splitJsLines(_ units: [UInt16]) -> [ArraySlice<UInt16>] {
  var lines: [ArraySlice<UInt16>] = []
  var start = 0
  for index in units.indices {
    if isJsLineTerminator(units[index]) {
      lines.append(units[start..<index])
      start = index + 1
    }
  }
  lines.append(units[start...])
  return lines
}

private func containsUnits(_ units: ArraySlice<UInt16>, _ needle: [UInt16]) -> Bool {
  if needle.isEmpty { return true }
  guard units.count >= needle.count else { return false }
  let limit = units.endIndex - needle.count
  var index = units.startIndex
  while index <= limit {
    if units[index..<(index + needle.count)].elementsEqual(needle) { return true }
    index += 1
  }
  return false
}

private let zenonStartUnits = Array("(* PROOF-FOUND *)".utf16)
private let zenonEndUnits = Array("(* END-PROOF *)".utf16)
private let zenonBadUnits = Array("zenon_not_subseteq_cap".utf16)
private let isabelleMarkerUnits = Array("((TLAPS SUCCESS))".utf16)
private let ls4MarkerUnits = Array("UNSAT".utf16)
private let unsatUnits = Array("unsat".utf16)
private let spassMarkerUnits = Array("SPASS beiseite: Proof found".utf16)
private let szsTheoremUnits = Array("SZS status Theorem".utf16)
private let szsContradictoryUnits = Array("SZS status ContradictoryAxioms".utf16)

private func matchesZenonProof(_ units: [UInt16]) -> Bool {
  // Deviation from Zenon: its rule not_subseteq_cap drops one of the two sets, which proves false theorems.
  let lines = splitJsLines(units)
  for (index, line) in lines.enumerated() {
    guard line.elementsEqual(zenonStartUnits) else { continue }
    let restStart = line.endIndex
    if containsUnits(units[restStart...], zenonBadUnits) { continue }
    if lines[(index + 1)...].contains(where: { $0.elementsEqual(zenonEndUnits) }) { return true }
  }
  return false
}

private func matchesSmtProof(_ units: [UInt16], _ lines: [ArraySlice<UInt16>]) -> Bool {
  // Deviation from tlapm: E and Zipperposition have their own status for axioms that contradict each other.
  for line in lines {
    if line.count >= unsatUnits.count
      && line.prefix(unsatUnits.count).elementsEqual(unsatUnits)
      && line.dropFirst(unsatUnits.count).allSatisfy(isJsWhitespace)
    {
      return true
    }
  }
  let full = units[...]
  return containsUnits(full, spassMarkerUnits)
    || containsUnits(full, szsTheoremUnits)
    || containsUnits(full, szsContradictoryUnits)
}

private func matchesSatLine(_ lines: [ArraySlice<UInt16>]) -> Bool {
  for line in lines {
    guard line.count >= 3 else { continue }
    let c0 = line[line.startIndex]
    let c1 = line[line.index(after: line.startIndex)]
    let c2 = line[line.index(line.startIndex, offsetBy: 2)]
    if (c0 == 83 || c0 == 115) && (c1 == 65 || c1 == 97) && (c2 == 84 || c2 == 116) { return true }
  }
  return false
}

func getVerdict(_ backend: Backend, _ output: String) -> Verdict {
  let units = Array(output.utf16)
  let lines = splitJsLines(units)
  let isUnsat: Bool
  switch backend {
  case "zenon":
    isUnsat = matchesZenonProof(units)
  case "isabelle":
    isUnsat = lines.contains { $0.starts(with: isabelleMarkerUnits) }
  case "ls4":
    isUnsat = lines.contains { line in
      guard line.starts(with: ls4MarkerUnits) else { return false }
      return line.count == ls4MarkerUnits.count
        || !isAsciiWord(line[line.index(line.startIndex, offsetBy: ls4MarkerUnits.count)])
    }
  default:
    isUnsat = matchesSmtProof(units, lines)
  }
  if isUnsat { return .unsat }
  return matchesSatLine(lines) ? .sat : .unknown
}
