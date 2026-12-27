import XCTest

@testable import TLA

final class TypedTierTests: XCTestCase {
  private func run(_ definitions: String, config: String = "INIT Init\nNEXT Next") -> (Int32, String) {
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLE x, y
      \(definitions)
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let options = CheckOptions()
    let code = ModelChecker.run(
      module: "M", config: config, options: options, reporter: reporter
    ) { $0 == "M" ? source : nil }
    return (code, output)
  }

  func testDuplicateAssignmentIsEquality() {
    let (code, output) = run(
      """
      Init == x = 0 /\\ y = 0
      Next == x' = x + 1 /\\ x' = 1 /\\ y' = 0
      Inv == TRUE
      """,
      config: "INIT Init\nNEXT Next\nINVARIANT Inv\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("2 states generated, 2 distinct states found"), output)
  }

  func testVerifyTypedTierMatchesGeneralOnRepresentativeSpecs() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let cases: [(String, String, Int32)] = [
      (
        "Init == x = 0 /\\ y = 0\nNext == x' = 1 /\\ y' = 1",
        "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE", 0
      ),
      (
        "Init == x = 0 /\\ y = 0\nNext == x' = x + 1 /\\ y' = y\nInv == x <= 2",
        "INIT Init\nNEXT Next\nINVARIANT Inv", 12
      ),
      (
        "Init == x = 0 /\\ y = 0\nNext == x' = (x + 1) % 3 /\\ y' = y",
        "INIT Init\nNEXT Next", 0
      ),
      (
        "Init == x = 0 /\\ y = 0\nNext == x' = (x - 1) \\div 2 /\\ y' = y",
        "INIT Init\nNEXT Next", 0
      ),
      (
        "Init == x = y /\\ y = 0\nNext == x' = x /\\ y' = y",
        "INIT Init\nNEXT Next", 75
      ),
    ]
    for (body, config, expected) in cases {
      let (code, output) = run(body, config: config)
      XCTAssertEqual(code, expected, output)
    }
  }

  func testBooleanVariables() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES flag, count
      Init == flag = TRUE /\\ count = 0
      Next == /\\ flag' = ~flag
              /\\ count' = IF flag THEN count + 1 ELSE count
      Bound == count <= 2
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 12)
  }

  func testStringVariables() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES x, y
      Init == x = "a" /\\ y = 0
      Next == /\\ x' = IF x = "a" THEN "b" ELSE "a"
              /\\ y' = y + 1
      Bound == y <= 1
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 12)
  }

  func testModelValueVariables() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      CONSTANT M
      VARIABLES x, y
      Init == x = M /\\ y = "a"
      Next == /\\ x' = x /\\ y' = IF y = "a" THEN "b" ELSE "a"
      Bound == y /= "c"
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound\nCONSTANT M = m1",
      options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 0)
  }

  func testRecordAndTupleVariables() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES r, t
      Init == /\\ r = [a |-> 0, b |-> "x"]
              /\\ t = <<TRUE, "y">>
      Next == /\\ r' = [a |-> r.a + 1, b |-> r.b]
              /\\ t' = <<~t[1], t[2]>>
      Bound == r.a <= 1
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 12)
  }

  func testFunctionVariables() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES r, f
      Init == /\\ r = [a |-> 0]
              /\\ f = [i \\in 0..2 |-> 0]
      Next == /\\ r' = [r EXCEPT !.a = r.a + 1]
              /\\ f' = [f EXCEPT ![1] = (f[1] + 1) % 2]
      Bound == /\\ r.a <= 1
               /\\ f[1] <= 1
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 12)
  }

  func testSetVariablesAndQuantifiedActions() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES s, n
      Init == /\\ s = {} /\\ n = 0
      Next == \\E x \\in 0..1:
                /\\ x \\notin s
                /\\ s' = s \\cup {x}
                /\\ n' = n + 1
      Bound == /\\ s \\subseteq 0..1
               /\\ (\\A x \\in s: x \\in 0..1)
               /\\ n <= 2
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound\nCHECK_DEADLOCK FALSE", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 0)
  }

  func testBoundedChooseInFunctionUpdate() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES f
      Init == f = [i \\in 0..1 |-> 0]
      Next == \\E i \\in 0..1:
                f' = [f EXCEPT ![i] = CHOOSE v \\in 0..1 : v = (f[i] + 1) % 2]
      Bound == /\\ f[0] \\in 0..1
               /\\ f[1] \\in 0..1
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "INIT Init\nNEXT Next\nINVARIANT Bound", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 0)
  }

  func testInitialSetEnumerationAndUnchanged() {
    setenv("TLA_VERIFY_FAST", "1", 1)
    defer { unsetenv("TLA_VERIFY_FAST") }
    let source = """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLES active, tpos
      Init == /\\ active \\in [0..1 -> BOOLEAN]
              /\\ tpos \\in 0..1
      Next == /\\ active' = [active EXCEPT ![0] = ~active[0]]
              /\\ UNCHANGED tpos
      vars == <<active, tpos>>
      Spec == Init /\\ [][Next]_vars
      ====
      """
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: "SPECIFICATION Spec", options: CheckOptions(),
      reporter: reporter
    ) { $0 == "M" ? source : nil }
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("16 states generated, 8 distinct states found"), output)
  }

  private func runSource(
    _ source: String, config: String = "INIT Init\nNEXT Next"
  ) -> (Int32, String) {
    var output = ""
    let reporter = Reporter { output += $0 }
    let code = ModelChecker.run(
      module: "M", config: config, options: CheckOptions(), reporter: reporter
    ) { $0 == "M" ? source : nil }
    return (code, output)
  }

  func testPrintTInAssumptionIsEvaluatedOnce() {
    let (code, output) = runSource(
      """
      ---- MODULE M ----
      EXTENDS Naturals, TLC
      VARIABLE x
      ASSUME PrintT("TYPED_ASSUME_MARK")
      Init == x = 0
      Next == x' = x
      ====
      """, config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertEqual(output.components(separatedBy: "TYPED_ASSUME_MARK").count - 1, 1, output)
  }

  func testFalsePostconditionIsReported() {
    let (code, output) = runSource(
      """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Post == FALSE
      ====
      """, config: "INIT Init\nNEXT Next\nPOSTCONDITION Post")
    XCTAssertNotEqual(code, 0)
    XCTAssertTrue(output.contains("post condition"), output)
  }

  func testTLCGetInNextFallsBack() {
    let (code, output) = runSource(
      """
      ---- MODULE M ----
      EXTENDS Integers, TLC
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Inv == TLCGet("level") >= 0
      ====
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("1 distinct state"), output)
  }

  func testEnabledFallsBack() {
    let (code, output) = runSource(
      """
      ---- MODULE M ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = x
      Inv == ~ENABLED (x = 1)
      ====
      """, config: "INIT Init\nNEXT Next\nINVARIANT Inv\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("Model checking completed"), output)
  }

  func testRandomElementFallsBack() {
    let (code, output) = runSource(
      """
      ---- MODULE M ----
      EXTENDS Integers, TLC
      VARIABLE x
      Init == x = 0
      Next == x' = RandomElement({1, 2})
      ====
      """, config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("Model checking completed"), output)
  }

  func testEmptyInitialSetReportsZeroDepth() {
    let (code, output) = run(
      """
      Init == x \\in 2..1 /\\ y = 0
      Next == UNCHANGED <<x, y>>
      """, config: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE")
    XCTAssertEqual(code, 0)
    XCTAssertTrue(output.contains("0 states generated, 0 distinct states found"), output)
    XCTAssertTrue(output.contains("The depth of the complete state graph search is 0"), output)
  }
}
