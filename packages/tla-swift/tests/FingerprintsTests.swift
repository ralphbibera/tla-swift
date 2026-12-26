import XCTest
@testable import TLA

final class FingerprintsTests: XCTestCase {
  private func inSession<Result>(_ body: () throws -> Result) rethrows -> Result {
    try CheckSession.$current.withValue(CheckSession(reporter: Reporter { _ in })) {
      try body()
    }
  }

  private func state(_ values: [Value]) -> State {
    let state = State(count: values.count)
    let variables = (0..<values.count).map { Symbol("v\($0)", .variable, at: .unknown) }
    for (index, value) in values.enumerated() {
      variables[index].index = index
      state.assign(value, to: variables[index])
    }
    return state
  }

  func testStateFingerprintMatchesTLC() throws {
    XCTAssertEqual(try state([.integer(0)]).getFingerprint(), UInt64(bitPattern: -3406341414084290173))
    XCTAssertEqual(try state([.integer(1)]).getFingerprint(), UInt64(bitPattern: -686636423115914061))
    XCTAssertEqual(try state([.integer(2)]).getFingerprint(), UInt64(bitPattern: -7115858903467826205))
  }

  func testValueFingerprintsMatchTLC() throws {
    try inSession {
      XCTAssertEqual(
        try FP64.valueFingerprint(.integer(42)), UInt64(bitPattern: -2742038087752478854))
      let string = Value.string("hé")
      XCTAssertEqual(try FP64.valueFingerprint(string), 6480445753423197341)

      let a = InternedString.get("a")
      let b = InternedString.get("b")
      let record = Value.record(
        RecordValue(names: [b, a], values: [.integer(2), .integer(1)], isNormalized: false))
      XCTAssertEqual(
        try FP64.valueFingerprint(record), UInt64(bitPattern: -6303269859057291178))
      XCTAssertEqual(
        try FP64.valueFingerprint(record, polynomialIndex: 1),
        5930228241347397981)

      let set = Value.set(EnumeratedSet([.integer(3), .integer(1), .integer(2)], isNormalized: false))
      XCTAssertEqual(try FP64.valueFingerprint(set), 7175557092693787900)

      let interval = Value.interval(Interval(2, 4))
      XCTAssertEqual(
        try FP64.valueFingerprint(interval), UInt64(bitPattern: -5244128873810910680))

      let function = Value.function(
        FunctionValue(
          domain: [.integer(1), .integer(2)], values: [.integer(5), .integer(10)],
          isNormalized: false))
      XCTAssertEqual(
        try FP64.valueFingerprint(function), UInt64(bitPattern: -7623351258951533084))
    }
  }

  func testPolynomialChangesFingerprint() throws {
    let value = Value.integer(42)
    XCTAssertEqual(
      try FP64.valueFingerprint(value, polynomialIndex: 1), 7953738690615361561)
    XCTAssertNotEqual(try FP64.valueFingerprint(value), try FP64.valueFingerprint(value, polynomialIndex: 1))
  }

  func testModelValueFingerprintIsStable() throws {
    try inSession {
      let first = Value.model(ModelValue("red"))
      let second = Value.model(ModelValue("red"))
      let third = Value.model(ModelValue("blue"))
      XCTAssertEqual(try FP64.valueFingerprint(first), try FP64.valueFingerprint(second))
      XCTAssertNotEqual(try FP64.valueFingerprint(first), try FP64.valueFingerprint(third))
    }
  }

  func testUnsupportedValueFailsFingerprinting() throws {
    XCTAssertThrowsError(
      try FP64.valueFingerprint(.infinite(InfiniteSet(.naturals)))
    ) { error in
      XCTAssertTrue(error is EvaluationError)
    }
  }
}
