import XCTest

@testable import TLA

final class SanyLintCleanTests: XCTestCase {
  private func source(
    _ text: String, extendees: [String] = [], instancees: [String] = []
  ) throws -> ParsedSanySource {
    ParsedSanySource(
      text: text,
      module: try parseModule(text),
      tokens: try tokenize(text),
      dependencies: SanyDependencies(extendees: extendees, instancees: instancees))
  }

  func testCleanWithoutClashingField() throws {
    let module = try source(
      """
      ---- MODULE M ----
      field == 1
      R == [other |-> 1]
      ====
      """)
    XCTAssertTrue(isLintClean([module], ["M"]))
  }

  func testUncleanWhenFieldNameMatchesDefinition() throws {
    let module = try source(
      """
      ---- MODULE M ----
      field == 1
      R == [field |-> field]
      ====
      """)
    XCTAssertFalse(isLintClean([module], ["M"]))
  }

  func testUncleanWhenFieldNameMatchesVariable() throws {
    let module = try source(
      """
      ---- MODULE M ----
      VARIABLE x
      R == [x |-> 1]
      ====
      """)
    XCTAssertFalse(isLintClean([module], ["M"]))
  }

  func testCleanWhenRecordValueIsDeclaration() throws {
    let module = try source(
      """
      ---- MODULE M ----
      VARIABLE x
      field == x
      R == [field |-> x]
      ====
      """)
    XCTAssertTrue(isLintClean([module], ["M"]))
  }

  func testCleanWhenExtendeeDeclaresFieldValue() throws {
    let base = try source(
      """
      ---- MODULE Base ----
      VARIABLE x
      ====
      """)
    let module = try source(
      """
      ---- MODULE M ----
      EXTENDS Base
      field == x
      R == [field |-> x]
      ====
      """, extendees: ["Base"])
    XCTAssertTrue(isLintClean([base, module], ["Base", "M"]))
  }

  func testCleanWhenModuleIsNotLinted() throws {
    let module = try source(
      """
      ---- MODULE M ----
      field == 1
      R == [field |-> field]
      ====
      """)
    XCTAssertTrue(isLintClean([module], []))
  }

  func testUncleanRecordInsideTheorem() throws {
    let module = try source(
      """
      ---- MODULE M ----
      field == 1
      THEOREM [field |-> field] = [field |-> field]
      ====
      """)
    XCTAssertFalse(isLintClean([module], ["M"]))
  }

  func testCleanRecordInsideTheoremBuiltFromDeclaration() throws {
    let module = try source(
      """
      ---- MODULE M ----
      VARIABLE x
      field == x
      THEOREM [field |-> x] = [field |-> x]
      ====
      """)
    XCTAssertTrue(isLintClean([module], ["M"]))
  }
}
