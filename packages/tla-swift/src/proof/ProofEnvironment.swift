import Foundation

struct ProofEnvironment {
  private let paths: [String]
  private let backends: [String]
  let manager: String?

  init() {
    let env = ProcessInfo.processInfo.environment
    let directories = (env["PATH"] ?? "").split(separator: ":").map(String.init)
    let managers = directories.map { $0 + "/tlapm" }.filter(FileManager.default.isExecutableFile)
    manager = env["TLAPM"] ?? managers.first
    backends = managers.map {
      URL(fileURLWithPath: $0).resolvingSymlinksInPath().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("lib/tlapm/backends").path
    }
    paths = backends.map { $0 + "/bin" } + directories
  }

  func configuration(_ options: ProofArguments, version: String) -> String {
    let title = "-------------------- tlapm configuration --------------------"
    let solvers: [(String, [String], String?)] = [
      ("Z3", ["z3"], "https://github.com/Z3Prover/z3/releases"),
      ("cvc5", ["cvc5"], "https://github.com/cvc5/cvc5/releases"),
      ("veriT", ["veriT"], "https://www.verit-solver.org"),
      ("Yices", ["yices-smt2"], "https://github.com/SRI-CSL/yices2/releases"),
      ("Zenon", ["zenon"], nil),
      ("Isabelle/TLA+", ["Isabelle-install/poly/poly"], nil),
      ("LS4", ["ptl_to_trp", "ls4"], nil),
      ("SPASS", ["SPASS"], "https://www.spass-prover.org"),
      ("E", ["eprover"], "https://www.eprover.org"),
      (
        "Zipperposition", ["zipperposition"],
        "https://github.com/sneeuwballen/zipperposition/releases"
      ),
    ]
    let env = ProcessInfo.processInfo.environment
    var lines = [title, "version == \"\(version)\"", "max_threads == \(options.workers)"]
    var smt = options.value("--solver") ?? env["TLAPM_SMT_SOLVER"]
    for (index, (name, commands, website)) in solvers.enumerated() {
      let found = commands.compactMap { command in
        (command.contains("/") ? backends : paths).map { $0 + "/" + command }
          .first(where: FileManager.default.isExecutableFile)
      }
      if found.count == commands.count {
        let path = found.joined(separator: " | ")
        lines.append("\(name) == \(String(reflecting: path))")
        if index < 4 && smt == nil { smt = path }
      } else if let website {
        lines.append("\(name) is not installed. Get it from \(website) and put it on the PATH.")
      } else {
        lines.append(
          "\(name) is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH."
        )
      }
    }
    lines.append(smt.map { "SMT == \(String(reflecting: $0))" } ?? lines[3])
    let flatten =
      !options.has("--noflatten") && ["true", "yes"].contains(env["TLAPM_FLATTEN"] ?? "yes")
    lines += [
      "flatten_obligations == \(flatten ? "TRUE" : "FALSE")", "normalize == TRUE",
      String(repeating: "=", count: title.count),
    ]
    return lines.joined(separator: "\n")
  }
}
