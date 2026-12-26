import XCTest
@testable import TLA

final class SmtTypesTests: XCTestCase {
  func testTypeNamesKeysAndSorts() {
    let record = SmtType.record([
      SmtRecordFieldType(name: "a", type: INT), SmtRecordFieldType(name: "b", type: BOOL),
    ])
    XCTAssertEqual(
      [
        getTypeName(IDV), getTypeName(.set(INT)), getTypeName(.fun(BOOL, STRING)),
        getTypeName(.product([IDV, INT])), getTypeName(record),
      ],
      ["Idv", "Set$Int$", "Fun$BoolString$", "Prd$IdvInt$", "Rec!aInt!bBool$"])
    XCTAssertEqual(getTypeKey(IDV), .array([.number(1), .number(0)]))
    XCTAssertEqual(getTypeKey(.set(INT)), .array([.number(2), .array([.number(1), .number(2)])]))
    XCTAssertEqual(
      getTypeKey(.record([SmtRecordFieldType(name: "a", type: INT)])),
      .array([.number(6), .array([.array([.string("a"), .array([.number(1), .number(2)])])])]))
    XCTAssertEqual(getSort(INT), "Int")
    XCTAssertEqual(getSort(BOOL), "Bool")
    XCTAssertEqual(getSort(IDV), "Idv")
    XCTAssertEqual(getSort(nil), "Idv")
  }
}
