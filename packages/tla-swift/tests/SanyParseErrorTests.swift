import XCTest

@testable import TLA

final class SanyParseErrorTests: XCTestCase {
  func testValidModuleHasNoParseError() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Init == x = 0
      ====
      """
    XCTAssertNil(getSanyParseError(source))
  }

  func testKeywordRecordFieldDoesNotEndDefinition() {
    let source = """
      ---- MODULE M ----
      Op == [THEOREM |-> 3].THEOREM
      Next == 1
      ====
      """
    XCTAssertNil(getSanyParseError(source))
  }

  func testMissingEqualsReportsSanyMessage() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      Init == x 0
      ====
      """
    let message = getSanyParseError(source)
    XCTAssertNotNil(message)
    XCTAssertTrue(message?.contains("***Parse Error***") == true, message ?? "")
    XCTAssertTrue(message?.contains("Was expecting") == true, message ?? "")
  }

  func testSetEnumerationsWithInAreAccepted() {
    for set in ["{a, e \\in S}", "{<<1, 2>> \\in S}"] {
      let source = """
        ---- MODULE M ----
        CONSTANTS a, e, S
        X == \(set)
        ====
        """
      XCTAssertNil(getSanyParseError(source), set)
    }
  }

  func testFunctionDefinitionsWithLetBoundsAreAccepted() {
    let sources = [
      "---- MODULE M ----\nf[v \\in LET N == 1 IN {N}] == v\n====\n",
      "---- MODULE M ----\nD == LET f[v \\in {LET N == 1 IN N}] == v IN f[1]\n====\n",
    ]
    for source in sources {
      XCTAssertNotNil(try? parse(source, .sany), source)
    }
  }

  func testKeywordFieldSelectorsAreAccepted() {
    let source = """
      ---- MODULE M ----
      r == [a |-> 1]
      F == r.THEOREM
      G == [r EXCEPT !.AXIOM = 1]
      H == r.DOMAIN
      I == 1
      ====
      """
    XCTAssertNotNil(try? parse(source, .sany))
  }
}

extension SanyParseErrorTests {
  private func runSource(_ source: String) -> (Int, String) {
    var output = ""
    var options = CheckOptions(source: .text(source), config: .text("INIT Init\nNEXT Next"))
    options.onPrint = { output += $0 }
    do {
      let result = try checkSequentially(options, 0, Clock { 0 })
      let code = result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error
      if let message = result.failure?.message { output += message }
      return (code, output)
    } catch let error as TlaError {
      let code =
        getExitCode(error)
        ?? (error is TlaSyntaxError ? ExitStatus.specParseError : ExitStatus.error)
      return (code, output + ((try? error.message) ?? "\(error)"))
    } catch {
      return (ExitStatus.error, output + "\(error)")
    }
  }

  func testAcceptedSanyExtensionsParse() {
    let forms = [
      "Test == [y \\in LET S == {1} IN S |-> y]",
      "Test == {1}.DOMAIN",
      "Test == x.THEOREM",
    ]
    for form in forms {
      let source = """
        ---- MODULE M ----
        VARIABLE x
        \(form)
        Init == x = 0
        Next == x' = x
        ====
        """
      do {
        _ = try parse(source, .sany)
      } catch {
        XCTFail("\(form): \(error)")
      }
    }
  }

  func testSanyExtensionFormsInCommentDoNotHideSyntaxError() {
    let source = """
      ---- MODULE M ----
      (* [y \\in LET S == {1} IN S |-> y] {1}.DOMAIN x.THEOREM *)
      VARIABLE x
      Init == x =
      Next == x' = x
      ====
      """
    let (code, output) = runSource(source)
    XCTAssertEqual(code, 150, output)
  }

  func testChainedEqualityIsRejected() {
    let source = """
      ---- MODULE M ----
      VARIABLE x
      A == 1 = 2 = 3
      Init == x = 0
      Next == x' = x
      ====
      """
    let (code, output) = runSource(source)
    XCTAssertEqual(code, 150, output)
  }
}
