import XCTest
@testable import TLA

final class SessionTests: XCTestCase {
  func testNestedCheckRestoresStringOrderAndReporter() {
    var output = ""
    let outer = Reporter { output += $0 }
    let inner = Reporter { output += $0 }
    let source = "---- MODULE Session ----\nASSUME TRUE\n===="
    let result = ModelChecker.run(module: "Session", config: "", options: .init(), reporter: outer) {
      _ in
      let first = InternedString.get("first")
      let second = InternedString.get("second")
      XCTAssertLessThan(first.compare(second), 0)
      let nested = ModelChecker.run(module: "Session", config: "", options: .init(), reporter: inner) {
        _ in
        XCTAssertTrue(EvaluationError.reporter === inner)
        let other = InternedString.get("second")
        XCTAssertLessThan(other.compare(InternedString.get("first")), 0)
        return source
      }
      XCTAssertEqual(nested, 0, output)
      XCTAssertTrue(EvaluationError.reporter === outer)
      XCTAssertTrue(first === InternedString.get("first"))
      return source
    }
    XCTAssertEqual(result, 0, output)
  }
}
