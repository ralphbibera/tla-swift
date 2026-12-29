import XCTest

@testable import TLA

final class SmtTypesTests: XCTestCase {
  func testTypeNamesKeysAndSorts() {
    let record = Type.record([
      SmtRecordFieldType(name: "a", type: int), SmtRecordFieldType(name: "b", type: bool),
    ])
    XCTAssertEqual(
      [
        getTypeName(idv), getTypeName(.set(int)), getTypeName(.fun(bool, string)),
        getTypeName(.product([idv, int])), getTypeName(record),
      ],
      ["Idv", "Set$Int$", "Fun$BoolString$", "Prd$IdvInt$", "Rec!aInt!bBool$"])
    XCTAssertEqual(getTypeKey(idv), .array([.number(1), .number(0)]))
    XCTAssertEqual(getTypeKey(.set(int)), .array([.number(2), .array([.number(1), .number(2)])]))
    XCTAssertEqual(
      getTypeKey(.record([SmtRecordFieldType(name: "a", type: int)])),
      .array([.number(6), .array([.array([.string("a"), .array([.number(1), .number(2)])])])]))
    XCTAssertEqual(getSort(int), "Int")
    XCTAssertEqual(getSort(bool), "Bool")
    XCTAssertEqual(getSort(idv), "Idv")
    XCTAssertEqual(getSort(nil), "Idv")
  }
}
