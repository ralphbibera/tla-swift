import XCTest

@testable import TLA

final class SmtTableTests: XCTestCase {
  func testAxioms() {
    let simple = groundAxiom("FunApp", [.string("f"), .number(2)], "body")
    XCTAssertEqual(simple.label, "FunApp f 2")
    XCTAssertEqual(simple.key, "FunApp [\"f\",2]")
    XCTAssertEqual(simple.rank, 77)
    XCTAssertEqual(simple.resolvedFormula, "body")
    XCTAssertEqual(simple.boundNames, [])
    XCTAssertEqual(getAxiomKey(simple), "FunApp [\"f\",2]")
    let nested = axiom(
      "FunApp", [.array([.string("f"), .number(2)]), .string("x")], "body", nil, false)
    XCTAssertEqual(nested.label, "FunApp f 2 x")
    XCTAssertEqual(nested.key, "FunApp [[\"f\",2],\"x\"]")
    let noArgs = axiom("SetExt", [], "formula", "label")
    XCTAssertEqual(noArgs.label, "label")
    XCTAssertEqual(noArgs.key, "SetExt []")
    XCTAssertEqual(noArgs.rank, 2)
    XCTAssertEqual(noArgs.resolvedFormula, "formula")
    XCTAssertEqual(noArgs.boundNames, [])
    let choose = axiom("ChooseDef", [], nil, nil, false)
    let setExt = axiom("SetExt", [], nil, nil, false)
    XCTAssertEqual(compareAxioms(choose, setExt), -2)
    let left = axiom("FunApp", [.string("a")], nil, nil, false)
    let right = axiom("FunApp", [.string("b")], nil, nil, false)
    XCTAssertEqual(compareAxioms(left, right), -1)
  }
}
