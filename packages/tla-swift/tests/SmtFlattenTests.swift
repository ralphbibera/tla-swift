import XCTest

@testable import TLA

final class SmtFlattenTests: XCTestCase {
  func testFlattenDedupAndLines() {
    let flattener = createFlattener()
    let entry = axiom("SetExt", [], "body", "Lbl")
    let getAxioms: (String, Set<String>) -> [Axiom] = { _, _ in [entry] }
    let site = Site(depth: 2, isOmitted: false)
    let s1 = flattener.flatten("Int", "x#2 y#3", site, getAxioms, ["Idv", "Idv"])
    let s2 = flattener.flatten("Int", "x#2 y#3", site, getAxioms, ["Idv", "Idv"])
    let s3 = flattener.flatten(
      "Int", "x#2 y#3", Site(depth: 1, isOmitted: false), getAxioms, ["Idv"])
    let s4 = flattener.flatten("Bool", "p", Site(depth: 0, isOmitted: true), getAxioms, [])
    XCTAssertEqual(s1, "smt__TLA____Int__flatnd__1")
    XCTAssertEqual(s2, s1)
    XCTAssertEqual(s3, "smt__TLA____Int__flatnd__3")
    XCTAssertEqual(s4, "smt__TLA____Bool__omitted__2")
    XCTAssertEqual(flattener.flattened.size, 3)
    let introduced = flattener.takeIntroduced()
    XCTAssertEqual(introduced.map(\.symbol), [s1, s3])
    XCTAssertEqual(introduced[0].kind, "Int")
    XCTAssertEqual(introduced[0].visit, "x#2 y#3")
    XCTAssertEqual(
      introduced[0].getLines(["x"]),
      [
        "(declare-fun smt__TLA____Int__flatnd__1 (Idv Idv) Idv)",
        "(assert (! body :named |Lbl TLA__Int_flatnd_1|))",
      ])
    XCTAssertEqual(
      introduced[1].getLines(["x"]).first, "(declare-fun smt__TLA____Int__flatnd__3 (Idv) Idv)")
    XCTAssertTrue(flattener.takeIntroduced().isEmpty)
  }

  func testUnprimableAndDepth() {
    XCTAssertEqual(removeUnprimable("A (?unprimable (f x)) B"), "A (f x) B")
    XCTAssertEqual(getDepth("x#2"), 2)
    XCTAssertEqual(getDepth("x#12"), 12)
  }
}
