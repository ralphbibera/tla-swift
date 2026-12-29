import XCTest
@testable import TLA

final class OrderTests: XCTestCase {
  func testHashtableOrderUsesJavaHashtableBuckets() {
    XCTAssertEqual(getHashtableOrder(["x", "y", "z"]), ["x", "z", "y"])
    XCTAssertEqual(getHashtableOrder(["b", "a"]), ["b", "a"])
  }

  func testParsedTextsSkipModuleKeywordAndEscapeStrings() throws {
    let source = "---- MODULE M ----\nVARIABLE x\nA == x = \"b\\n\"\n====\n"
    let texts = getTokenTexts(TokenList(try tokenize(source)))
    XCTAssertTrue(texts.contains("----"), texts.debugDescription)
    XCTAssertFalse(texts.contains("MODULE"), texts.debugDescription)
    XCTAssertTrue(texts.contains("\"b\\n\""), texts.debugDescription)
  }

  func testUnitTextsAreDistinctInFirstSeenOrder() throws {
    let source = "---- MODULE M ----\nA == \"b\" /\\ \"a\" /\\ \"b\"\n====\n"
    let tokens = TokenList(try tokenize(source))
    let strings = OrderedSet(getStrings(tokens)).items
    let parsed = getTokenTexts(tokens)
    XCTAssertEqual(strings, ["b", "a"])
    let firstB = try XCTUnwrap(parsed.firstIndex(of: "\"b\""))
    let firstA = try XCTUnwrap(parsed.firstIndex(of: "\"a\""))
    XCTAssertLessThan(firstB, firstA)
  }

  func testCollectStringOrderRanksConfigAndStartupStrings() throws {
    let source = """
      ---- MODULE M ----
      EXTENDS TLC
      CONSTANT mv = mv
      Test == PrintT({"b", "a", mv})
      ====
      """
    let config = try parseConfig("CONSTANT mv = mv")
    let order = try createTlcOrder(.text(source), nil)
    let strings = try order.getStringOrder(config, [], [])
    XCTAssertEqual(strings.first, "mv")
    XCTAssertLessThan(
      try XCTUnwrap(strings.firstIndex(of: "STRING")),
      try XCTUnwrap(strings.firstIndex(of: "\"b\"")))
    XCTAssertLessThan(
      try XCTUnwrap(strings.firstIndex(of: "\"b\"")),
      try XCTUnwrap(strings.firstIndex(of: "\"a\"")))
    XCTAssertLessThan(
      try XCTUnwrap(strings.firstIndex(of: "\"a\"")),
      try XCTUnwrap(strings.firstIndex(of: "b")))
  }

  func testCollectStringOrderFollowsExtends() throws {
    let base = """
      ---- MODULE Base ----
      B == "base"
      ====
      """
    let root = """
      ---- MODULE Root ----
      EXTENDS Base
      A == "root"
      ====
      """
    let order = try createTlcOrder(.text(root), { $0 == "Base" ? base : nil })
    let strings = try order.getStringOrder(try parseConfig(""), [], [])
    XCTAssertLessThan(
      try XCTUnwrap(strings.firstIndex(of: "base")),
      try XCTUnwrap(strings.firstIndex(of: "root")))
  }

  func testDeclarationOrderUsesHashtableOrder() throws {
    let source = """
      ---- MODULE M ----
      VARIABLE b, a
      ====
      """
    let order = try createTlcOrder(.text(source), nil)
    XCTAssertEqual(try order.getDeclarationOrder(.variable), ["a", "b"])
  }

  func testDeclarationOrderIncludesExtendedModuleVariables() throws {
    let base = """
      ---- MODULE Base ----
      VARIABLE b
      ====
      """
    let root = """
      ---- MODULE Root ----
      EXTENDS Base
      VARIABLE a
      ====
      """
    let order = try createTlcOrder(.text(root), { $0 == "Base" ? base : nil })
    XCTAssertEqual(try order.getDeclarationOrder(.variable), ["a", "b"])
  }
}
