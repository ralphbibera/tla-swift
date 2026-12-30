import XCTest

@testable import TLA

final class SmtLayoutTests: XCTestCase {
  func testLayoutCommands() {
    XCTAssertEqual(
      layOutCommand("(declare-fun smt__f (Idv Int) Int)"),
      "(declare-fun smt__f (Idv Int) Int)")
    XCTAssertEqual(
      layOutCommand("(assert (forall ((x Idv)) (> x 0)))"),
      "(assert (forall ((x Idv)) (> x 0)))")
    XCTAssertEqual(
      layOutCommand("(assert (! (exists ((y Int)) (= y 1)) :pattern ((f y)) :named foo))"),
      "(assert (! (exists ((y Int)) (= y 1)) :pattern ((f y)) :named foo))")
    XCTAssertEqual(
      layOutCommand("(assert (let ((a (+ 1 2))) (= a 3)))"),
      "(assert (let ((a (+ 1 2))) (= a 3)))")
    XCTAssertEqual(layOutCommand("unknown"), "unknown")
  }
}
