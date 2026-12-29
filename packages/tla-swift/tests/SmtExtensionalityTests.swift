import XCTest

@testable import TLA

final class SmtExtensionalityTests: XCTestCase {
  func testEqualityTriggers() {
    let setTerm = tla("SetEnum_1")
    let trig = "smt__TLA____TrigEq__Setdollarsign__Idvdollarsign__"
    XCTAssertEqual(smtGetEquality("x", "y", nil, false), "(= x y)")
    XCTAssertEqual(
      smtGetEquality("x", setTerm, .positive, false), "(\(trig) x \(setTerm))")
    XCTAssertEqual(
      smtGetEquality("x", setTerm, .negative, false),
      "(?trigger (\(trig) x \(setTerm)) (= x \(setTerm)))")
    XCTAssertEqual(
      smtGetEquality("x", setTerm, .positive, true),
      "(?trigger (not (\(trig) x \(setTerm))) (distinct x \(setTerm)))")
    XCTAssertEqual(
      smtGetEquality("x", "y", .positive, false, tla("SetExtTrigger")),
      "(\(setExtTrigger) x y)")
    XCTAssertEqual(
      smtGetEquality("x", setTerm, .neither, false), "(\(trig) x \(setTerm))")
  }

  func testResolveTriggers() {
    XCTAssertEqual(resolveTriggers("a (?trigger (t x) (k x)) b", true), "a (t x) b")
    XCTAssertEqual(resolveTriggers("a (?trigger (t x) (k x)) b", false), "a (k x) b")
  }
}
