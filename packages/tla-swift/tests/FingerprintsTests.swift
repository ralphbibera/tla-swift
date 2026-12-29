import XCTest

@testable import TLA

final class FingerprintsTests: XCTestCase {
  private func fingerprint(_ value: Value, polynomialIndex: Int = 0) throws -> UInt64 {
    setFingerprintPolynomial(polynomialIndex)
    defer { setFingerprintPolynomial(0) }
    return try getTlcFingerprint(ValueArray([value]))
  }

  func testStateFingerprintMatchesTLC() throws {
    setFingerprintPolynomial(0)
    XCTAssertEqual(
      try getTlcFingerprint(ValueArray([.number(0)])),
      UInt64(bitPattern: -3_406_341_414_084_290_173))
    XCTAssertEqual(
      try getTlcFingerprint(ValueArray([.number(1)])), UInt64(bitPattern: -686_636_423_115_914_061))
    XCTAssertEqual(
      try getTlcFingerprint(ValueArray([.number(2)])),
      UInt64(bitPattern: -7_115_858_903_467_826_205))
  }

  func testValueFingerprintsMatchTLC() throws {
    XCTAssertEqual(
      try fingerprint(.number(42)), UInt64(bitPattern: -2_742_038_087_752_478_854))
    let string = Value.string(TlaString.get("hé"))
    XCTAssertEqual(try fingerprint(string), 6_480_445_753_423_197_341)

    let a = TlaString.get("a")
    let b = TlaString.get("b")
    let record = Value.object(try createRecord([(b, .number(2)), (a, .number(1))]))
    XCTAssertEqual(
      try fingerprint(record), UInt64(bitPattern: -6_303_269_859_057_291_178))
    XCTAssertEqual(
      try fingerprint(record, polynomialIndex: 1),
      5_930_228_241_347_397_981)

    let set = Value.object(try createSet(ValueArray([.number(3), .number(1), .number(2)])))
    XCTAssertEqual(try fingerprint(set), 7_175_557_092_693_787_900)

    let interval = Value.object(IntervalValue(2, 4))
    XCTAssertEqual(
      try fingerprint(interval), UInt64(bitPattern: -5_244_128_873_810_910_680))

    let function = Value.object(
      createUnsortedFunction(
        ValueArray([.number(1), .number(2)]), ValueArray([.number(5), .number(10)])))
    XCTAssertEqual(
      try fingerprint(function), UInt64(bitPattern: -7_623_351_258_951_533_084))
  }

  func testPolynomialChangesFingerprint() throws {
    let value = Value.number(42)
    XCTAssertEqual(
      try fingerprint(value, polynomialIndex: 1), 7_953_738_690_615_361_561)
    XCTAssertNotEqual(try fingerprint(value), try fingerprint(value, polynomialIndex: 1))
  }

  func testModelValueFingerprintIsStable() throws {
    let first = Value.object(try createModelValue("red"))
    let second = Value.object(try createModelValue("red"))
    let third = Value.object(try createModelValue("blue"))
    XCTAssertEqual(try fingerprint(first), try fingerprint(second))
    XCTAssertNotEqual(try fingerprint(first), try fingerprint(third))
  }

  func testUnsupportedValueFailsFingerprinting() throws {
    XCTAssertThrowsError(
      try fingerprint(.object(InfiniteSetValue(.nat)))
    ) { error in
      XCTAssertTrue(error is TlaEvaluationError)
    }
  }
}
