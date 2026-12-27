import XCTest
@testable import TLA

private struct RequiredSolverMissing: Error, CustomStringConvertible {
  let name: String
  var description: String { "\(name) is not installed" }
}

func requireSolver(_ solver: SolverName = .z3) throws {
  let lookup = findSolvers(ProcessInfo.processInfo.environment)[solver]
  if let lookup, lookup.kind == "installed" { return }
  let name = solver == .z3 ? "z3" : "\(solver)"
  if ProcessInfo.processInfo.environment["TLA_REQUIRE_SOLVERS"] == "1" {
    throw RequiredSolverMissing(name: name)
  }
  throw XCTSkip("\(name) not installed")
}
