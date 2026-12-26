import Foundation

extension TraceExport {
  private func traceModuleName(_ path: String) -> String {
    guard let range = path.range(of: ".tla") else { return path }
    return path.replacingCharacters(in: range, with: "")
  }

  /// The module written by CommunityModules' `_TLAPlusCounterExample`.
  func tlaText(path: String) throws -> String {
    let counterexample = try tlcCounterexampleValue()
    let moduleName = traceModuleName(path)
    return "---- MODULE \(moduleName) ----\n"
      + "LOCAL INSTANCE TLC\n\n"
      + "CounterExample == \n\t\(counterexample.description)\n\n===="
  }

  /// The module written by CommunityModules' `_TLCTracePlain`.
  func tlcPlainText(path: String) throws -> String {
    let moduleName = traceModuleName(path)
    let states = try steps.map { try stateRecordValue($0.state).description }
    return "---- MODULE \(moduleName) ----\n"
      + "LOCAL INSTANCE TLC\n\n"
      + "Trace == \n\t<<\(states.joined(separator: ", "))>>\n\n===="
  }

  private var traceActionEntries: [(sourceLevel: Int, action: Action?)] {
    var entries: [(sourceLevel: Int, action: Action?)] = []
    if steps.count > 1 {
      for index in 1..<steps.count {
        entries.append((index, steps[index].action))
      }
    }
    if loopStart != nil {
      entries.append((steps.count, loopAction ?? steps[0].action))
    }
    return entries
  }

  private var traceExtends: String {
    var modules: [String] = []
    for entry in traceActionEntries {
      let module = entry.action?.expression.location.module ?? "--TLA+ BUILTINS--"
      _ = InternedString.get(module)
      if !modules.contains(module) { modules.append(module) }
    }
    modules.sort { InternedString.get($0).compare(InternedString.get($1)) < 0 }
    return "EXTENDS " + modules.joined(separator: ", ")
  }

  private func traceVariableNames() throws -> [String] {
    guard let first = steps.first else { return module.variables.map { $0.name } }
    guard case .record(let record) = try stateRecordValue(first.state) else { return [] }
    return record.names.map(\.text)
  }

  /// The module written by CommunityModules' `_TLCTESpec`.
  func tlcTESpecText(path: String) throws -> String {
    let moduleName = traceModuleName(path)
    let variables = try traceVariableNames()
    let states = try steps.map { try stateRecordValue($0.state).description }
    let trace = "<<\(states.joined(separator: ", "))>>"
    func conjunct(_ prime: String, _ index: String) -> String {
      variables.map { value in
        "/\\ \(value)\(prime) = Trace[\(index)].\(value)\n"
      }.joined()
    }
    let subVars = variables.joined(separator: ", ")
    return "---- MODULE \(moduleName) ----\n"
      + "\(traceExtends)\n\n"
      + "LOCAL INSTANCE TLC\n\n"
      + "Trace == \n\t\(trace)\n\n"
      + "_init ==\n"
      + conjunct("", "1")
      + "\n"
      + "_next ==\n\\E i,j \\in DOMAIN Trace:\n/\\ i = TLCGet(\"level\")\n/\\ j = i + 1\n"
      + conjunct("", "i")
      + conjunct("'", "j")
      + "\n(* Allow infinite stuttering to prevent deadlock on termination. *)"
      + "\n_terminating ==\n\tUNCHANGED <<\(subVars)>>"
      + "\n\n_spec == \n\t_init /\\ [][_next \\/ _terminating]_<<\(subVars)>>\n"
      + "\n===="
  }
}
