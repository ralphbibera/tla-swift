import XCTest

@testable import TLA

final class SmtFormatTests: XCTestCase {
  func testFormattingAndSymbols() {
    XCTAssertEqual(
      ["foo", "foo_bar", "a_b_c", "TLA__foo", "a+b", "π", "a~,b"].map(formatName),
      [
        "smt__foo", "smt__foo__bar", "smt__a__b__c", "smt__TLA____foo", "smt__aplussign__b",
        "smt__u3c0__", "smt__a~,b",
      ])
    XCTAssertEqual(
      ["hello", "a|b", "a\\b", "a_b"].map(formatLabel),
      ["hello", "averticalbar_b", "abackslash_b", "a_b"])
    XCTAssertEqual(tla("Mem"), "smt__TLA____Mem")
    XCTAssertEqual(tla("a b"), "smt__TLA____aspace__b")
    XCTAssertEqual(getTlaName(tla("a b")), "a b")
    XCTAssertEqual(tla("x/y"), "smt__TLA____xslash__y")
    XCTAssertEqual(getTlaName(tla("x/y")), "x/y")
    XCTAssertEqual(
      ["abc", "a b", "x~,9", "π"].map(tlaStrLit),
      [
        "smt__TLA____StrLit__abc", "smt__TLA____StrLit__aspace__b",
        "smt__TLA____StrLit__x~,9", "smt__TLA____!StrLit.5f..3c0.",
      ])
    XCTAssertEqual(mem, "smt__TLA____Mem")
    XCTAssertEqual(trigEq, "smt__TLA____TrigEq__Setdollarsign__Idvdollarsign__")
    XCTAssertEqual(
      Array(tupleSyms.prefix(3)),
      [
        "smt__TLA____Tuple__0", "smt__TLA____Tuple__1", "smt__TLA____Tuple__2",
      ])
    XCTAssertEqual(
      Array(setEnumSyms.prefix(3)),
      [
        "smt__TLA____SetEnum__0", "smt__TLA____SetEnum__1", "smt__TLA____SetEnum__2",
      ])
    XCTAssertEqual(
      Array(productSyms.prefix(3)),
      [
        "smt__TLA____Product__0", "smt__TLA____Product__1", "smt__TLA____Product__2",
      ])
    XCTAssertEqual(builtinSymbols[.subset], subset)
    XCTAssertEqual(builtinSymbols[.range], intRange)
  }

  func testTermsAndTokens() {
    XCTAssertEqual(getVariable("x", 2), "x#2")
    XCTAssertEqual(getVariable("y", 3, "Int"), "y:Int#3")
    XCTAssertEqual(getVariableSort("x:Int#3"), "Int")
    XCTAssertNil(getVariableSort("x#2"))
    XCTAssertEqual(getBinders(["x#1", "y:Int#2"]), "(x#1 Idv) (y:Int#2 Int)")
    XCTAssertEqual(forall(["x#1", "y:Int#2"], "body"), "(forall ((x#1 Idv) (y:Int#2 Int)) body)")
    XCTAssertEqual(
      forall(["x#1"], "(P x)", [["x"]]),
      "(forall ((x#1 Idv)) (! (P x) :pattern (x)))")
    XCTAssertEqual(conjoin([]), "true")
    XCTAssertEqual(conjoin(["a"]), "a")
    XCTAssertEqual(conjoin(["a", "b"]), "(and a b)")
    XCTAssertEqual(disjoin([]), "false")
    XCTAssertEqual(disjoin(["a"]), "a")
    XCTAssertEqual(call("f", []), "f")
    XCTAssertEqual(call("f", ["a", "b"]), "(f a b)")
    XCTAssertEqual(declare("f", 0), "(declare-fun f () Idv)")
    XCTAssertEqual(declare("f", 2), "(declare-fun f (Idv Idv) Idv)")
    XCTAssertEqual(declare("f", 2, "Int", "Bool"), "(declare-fun f (Bool Bool) Int)")
    XCTAssertEqual(declare("f", 5), "(declare-fun f (Idv Idv Idv Idv Idv) Idv)")
    XCTAssertEqual(getClosing("(a (b) c) d", 0), 8)
    XCTAssertEqual(
      replaceTokens("(f x y) fz", OrderedMap([(key: "f", value: "g"), (key: "x", value: "q")])),
      "(g q y) fz")
    XCTAssertEqual(
      replaceTokens("(f x fz) f", OrderedMap([(key: "f", value: "g")]), "f"),
      "(g x fz) g")
    XCTAssertEqual(replaceToken("(a b)", "b", "c"), "(a c)")
  }
}
