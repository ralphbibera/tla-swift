import XCTest

@testable import TLA

final class SmtContextTests: XCTestCase {
  func testPreResolvedFormulas() {
    let first = preResolveStaticFormula("(forall ((x Idv)) (= x x))")
    XCTAssertEqual(first.resolved, "(forall ((smt__x Idv)) (= smt__x smt__x))")
    XCTAssertEqual(first.boundNames, ["smt__x"])
    let second = preResolveStaticFormula(
      "(exists ((x Idv) (y:Int#2 Int)) (and (= x y) (forall ((z Int)) (= z x))))")
    XCTAssertEqual(
      second.resolved,
      "(exists ((smt__x Idv) (smt__y Int)) (and (= smt__x y) (forall ((smt__z Int)) (= smt__z smt__x))))"
    )
    XCTAssertEqual(second.boundNames, ["smt__z", "smt__x", "smt__y"])
    let third = preResolveStaticFormula("(=> (smt__TLA____Mem x y) (smt__TLA____TIntPlus x y))")
    XCTAssertEqual(third.resolved, "(=> (smt__TLA____Mem x y) (+ x y))")
    XCTAssertEqual(third.boundNames, [])
    let entry = axiom("FunExt", [], "(forall ((x Idv)) (= x x))")
    XCTAssertEqual(entry.resolvedFormula, "(forall ((smt__x Idv)) (= smt__x smt__x))")
    XCTAssertEqual(entry.boundNames, ["smt__x"])
  }

  func testIdentifiers() {
    let context = smtCreateContext()
    let id1 = context.adjoin("x")
    let id2 = context.adjoin("x")
    let id3 = context.adjoin("x#2")
    let id4 = context.adjoinPermanent("x")
    XCTAssertEqual(id1, id2)
    XCTAssertEqual(id1.name, "smt__x")
    XCTAssertEqual(id3.name, "smt__xpound__2")
    XCTAssertEqual(id4.name, "smt__x")
    let restore = context.enter(id4)
    let id5 = context.adjoin("x")
    XCTAssertEqual(id5.name, "smt__x_1")
    restore()
    let id6 = context.adjoin("x")
    XCTAssertEqual(id6.name, "smt__x_1")
    XCTAssertTrue(context.names.isEmpty)
    XCTAssertEqual(context.salts["smt__x"], 0)
  }

  func testPrinter() {
    let printer = createPrinter(OrderedMap())
    XCTAssertEqual(
      printer.callAsFunction("(assert (forall ((x Idv)) (Mem x y)))"),
      "(assert (forall ((smt__x Idv)) (Mem smt__x y)))")
    XCTAssertEqual(
      printer.callAsFunction(
        "(assert (forall ((x Idv)) (! (smt__TLA____Mem x y) :pattern ((smt__TLA____Mem x y)))))"),
      "(assert (forall ((smt__x Idv)) (! (smt__TLA____Mem smt__x y) :pattern ((smt__TLA____Mem smt__x y)))))"
    )
    XCTAssertEqual(
      printer.callAsFunction("(declare-fun smt__TLA____Mem (Idv Idv) Bool)"),
      "(declare-fun smt__TLA____Mem (Idv Idv) Bool)")
    XCTAssertEqual(
      printer.callAsFunction("(declare-fun TLA__Foo (Idv) Idv)"),
      "(declare-fun TLA__Foo (Idv) Idv)")
    XCTAssertEqual(
      printer.callAsFunction("(assert (let ((a (+ 1 2))) (= a 3)))"),
      "(assert (let ((smt__a (+ 1 2))) (= smt__a 3)))")
    XCTAssertTrue(printer.canUsePreResolved(["smt__x"]))
    XCTAssertTrue(printer.canUsePreResolved(["other"]))
    let declaredPrinter = createPrinter(
      OrderedMap([
        ("foo", Identifier(base: "smt__foo", salt: 0, name: "smt__foo"))
      ]))
    XCTAssertEqual(
      declaredPrinter.callAsFunction("(declare-fun foo (Idv) Idv)"),
      "(declare-fun smt__foo (Idv) Idv)")
    XCTAssertEqual(declaredPrinter.callAsFunction("(assert (foo x))"), "(assert (smt__foo x))")
  }
}
