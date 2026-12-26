import XCTest
@testable import TLA

final class SubexpressionsTests: XCTestCase {
  func testTrailingOperandSelectorSplitsQualifiedName() {
    let location = Location(
      module: "Sub", beginLine: 1, beginColumn: 1, endLine: 1, endColumn: 10)
    let parts = [
      NamePart(name: "L", arguments: [], location: location),
      NamePart(name: "G", arguments: [], location: location),
      NamePart(name: "1", arguments: [], location: location),
    ]
    let selection = Subexpressions.trailingOperand(parts)
    XCTAssertEqual(selection?.base.map(\.name), ["L", "G"])
    XCTAssertEqual(selection?.index, 1)
  }

  func testOperandSelectionPreservesSubstitutionWrapper() {
    let location = Location(
      module: "Sub", beginLine: 2, beginColumn: 1, endLine: 2, endColumn: 5)
    let first = Expression(.numeral, [], at: location)
    let second = Expression(.numeral, [], at: location)
    let body = Expression(.apply, [first, second], at: location)
    let wrapper = Expression(.substitution, [body], at: location)
    let selected = Subexpressions.operand(of: wrapper, index: 1)
    XCTAssertEqual(selected?.operation, .substitution)
    XCTAssertTrue(selected?.arguments.first === first)
  }
}
