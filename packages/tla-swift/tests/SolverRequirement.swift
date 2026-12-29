import XCTest

@testable import TLA

private struct RequiredSolverMissing: Error, CustomStringConvertible {
  let name: String
  var description: String { "\(name) is not installed" }
}

func requireSolver(_ solver: Solver = "z3") throws {
  let lookup = findSolvers(ProcessInfo.processInfo.environment)[solver]
  if case .installed? = lookup { return }
  let name = solver
  if ProcessInfo.processInfo.environment["TLA_REQUIRE_SOLVERS"] == "1" {
    throw RequiredSolverMissing(name: name)
  }
  throw XCTSkip("\(name) not installed")
}
