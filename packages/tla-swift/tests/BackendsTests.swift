import XCTest
@testable import TLA

final class BackendsTests: XCTestCase {
  func testVerdicts() {
    XCTAssertEqual(getVerdict(.smt, "unsat\n"), .unsat)
    XCTAssertEqual(getVerdict(.z3, "sat\n"), .sat)
    XCTAssertEqual(getVerdict(.z3, "unknown\n"), .unknown)
    XCTAssertEqual(getVerdict(.tptp, "SPASS beiseite: Proof found\n"), .unsat)
    XCTAssertEqual(getVerdict(.tptp, "SZS status Theorem\n"), .unsat)
    XCTAssertEqual(getVerdict(.tptp, "SZS status ContradictoryAxioms\n"), .unsat)
    XCTAssertEqual(getVerdict(.zenon, "(* PROOF-FOUND *)\nbody\n(* END-PROOF *)\n"), .unsat)
    XCTAssertEqual(
      getVerdict(.zenon, "(* PROOF-FOUND *)\nzenon_not_subseteq_cap\n(* END-PROOF *)\n"),
      .unknown)
    XCTAssertEqual(getVerdict(.isabelle, "((TLAPS SUCCESS))\n"), .unsat)
    XCTAssertEqual(getVerdict(.ls4, "UNSAT\n"), .unsat)
    XCTAssertEqual(getVerdict(.ls4, "UNSATISFIABLE\n"), .unknown)
    XCTAssertEqual(getVerdict(.z3, "satisfiable\n"), .sat)
  }

  func testMissingMessagesAndBackendNames() {
    XCTAssertEqual(
      getMissingMessage(.smt),
      "No SMT solver is installed. Get Z3 from https://github.com/Z3Prover/z3/releases and put it on the PATH."
    )
    XCTAssertEqual(
      getMissingMessage(.zenon),
      "Zenon is not installed. It comes with TLAPS: get TLAPS from https://github.com/tlaplus/tlapm/releases and put tlapm on the PATH."
    )
    XCTAssertTrue(getMissingMessage(.cvc5).contains("https://github.com/cvc5/cvc5/releases"))
    XCTAssertTrue(isBackend("smt"))
    XCTAssertTrue(isBackend("z3"))
    XCTAssertFalse(isBackend("unknown"))
    XCTAssertEqual(BACKENDS.first, .smt)
    XCTAssertEqual(BACKENDS.count, 11)
  }

  func testSmtSolverSelection() {
    let missingZ3 = SolverLookup.missing(
      MissingSolver(solver: .z3, executable: "z3", searchPath: "/bin"))
    let installedCvc5 = SolverLookup.installed(
      InstalledSolver(solver: .cvc5, paths: ["/usr/bin/cvc5"]))
    let missing = SolverName.allCases.reduce(into: SolverLookups()) { result, solver in
      result[solver] = .missing(
        MissingSolver(solver: solver, executable: solver.rawValue, searchPath: "/bin"))
    }
    var lookups = missing
    lookups[.z3] = missingZ3
    XCTAssertEqual(findSmtSolver(lookups).kind, "missing")
    lookups[.cvc5] = installedCvc5
    XCTAssertEqual(findSmtSolver(lookups).kind, "installed")
    XCTAssertEqual(findSmtSolver(lookups).solver, .cvc5)
  }
}
