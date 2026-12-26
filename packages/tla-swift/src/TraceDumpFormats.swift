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
}
