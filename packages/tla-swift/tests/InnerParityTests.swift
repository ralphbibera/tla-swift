import Foundation
import XCTest

@testable import TLA

// Note: Three of the 13 non-V8 inner-function tla-ts unit test files target code in src/cli/,
// which belongs to the `tla` executable target and is not importable from `TLATests`:
// - cli-options.test.ts (src/cli/Options.swift)
// - tlc-simulate-arguments.test.ts (src/cli/TlcArguments.swift)
// - tlc-version.test.ts (src/cli/Run.swift)
// Additionally, `graph-codec` (4 properties in properties.test.ts) is not ported in src/.

private func removeDirectory(_ directory: URL) {
  let manager = FileManager.default
  guard manager.fileExists(atPath: directory.path) else { return }
  do {
    try manager.removeItem(at: directory)
  } catch {
    XCTFail("Failed to remove temporary directory \(directory.path): \(error)")
  }
}

private func makeTempDirectory(_ prefix: String) throws -> URL {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
    "\(prefix)-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  return directory
}

private func joinLines(_ lines: [String]) -> String {
  lines.map { "\($0)\n" }.joined()
}

private func utf16Units(_ text: String) -> [UInt16] {
  Array(text.utf16)
}

private func readUtf16(_ text: String) throws -> JsonElement {
  try readJson(utf16Units(text))
}

private func assertJsonEqual(
  _ actual: JsonElement, _ expected: JsonElement, file: StaticString = #filePath,
  line: UInt = #line
) {
  switch (actual, expected) {
  case (.null, .null):
    return
  case (.boolean(let left), .boolean(let right)):
    XCTAssertEqual(left, right, file: file, line: line)
  case (.string(let left), .string(let right)):
    XCTAssertEqual(
      String(decoding: left, as: UTF16.self),
      String(decoding: right, as: UTF16.self),
      file: file, line: line)
  case (.number(let left), .number(let right)):
    XCTAssertEqual(left, right, file: file, line: line)
  case (.array(let left), .array(let right)):
    XCTAssertEqual(left.count, right.count, file: file, line: line)
    for (leftItem, rightItem) in zip(left, right) {
      assertJsonEqual(leftItem, rightItem, file: file, line: line)
    }
  case (.object(let left), .object(let right)):
    XCTAssertEqual(left.size, right.size, file: file, line: line)
    for (leftEntry, rightEntry) in zip(left.entries, right.entries) {
      XCTAssertEqual(
        String(decoding: leftEntry.key, as: UTF16.self),
        String(decoding: rightEntry.key, as: UTF16.self),
        file: file, line: line)
      assertJsonEqual(leftEntry.value, rightEntry.value, file: file, line: line)
    }
  default:
    XCTFail("JSON mismatch: \(actual) != \(expected)", file: file, line: line)
  }
}

private func jsonObject(_ pairs: [(String, JsonElement)]) -> JsonElement {
  let map = OrderedMap<[UInt16], JsonElement>()
  for (key, value) in pairs { map.set(utf16Units(key), value) }
  return .object(map)
}

private func jsonString(_ text: String) -> JsonElement {
  .string(utf16Units(text))
}

private func assertOcamlEqual(
  _ actual: OcamlValue, _ expected: OcamlValue, file: StaticString = #filePath,
  line: UInt = #line
) {
  switch (actual, expected) {
  case (.number(let left), .number(let right)):
    XCTAssertEqual(left, right, file: file, line: line)
  case (.string(let left), .string(let right)):
    XCTAssertEqual(left, right, file: file, line: line)
  case (.float(let left), .float(let right)):
    XCTAssertEqual(left, right, file: file, line: line)
  case (.block(let left), .block(let right)):
    XCTAssertEqual(left.tag, right.tag, file: file, line: line)
    XCTAssertEqual(left.fields.count, right.fields.count, file: file, line: line)
    for (leftField, rightField) in zip(left.fields, right.fields) {
      assertOcamlEqual(leftField, rightField, file: file, line: line)
    }
  default:
    XCTFail("OCaml value mismatch: \(actual) != \(expected)", file: file, line: line)
  }
}

// MARK: - errors.test.ts

final class InnerParityErrorsTests: XCTestCase {
  func testRecognizesEngineStackOverflow() {
    XCTAssertTrue(isStackOverflow(EngineStackOverflow()))
  }

  func testRejectsNonOverflowErrors() {
    XCTAssertFalse(
      isStackOverflow(TlaSyntaxError("Invalid regular expression: /(/: Unterminated group")))
    XCTAssertFalse(isStackOverflow(TlaEvaluationError("boom")))
    XCTAssertFalse(isStackOverflow(NSError(domain: "test", code: 1)))
  }
}

// MARK: - function-set-order.test.ts

final class InnerParityFunctionSetOrderTests: XCTestCase {
  private func makeFunctionSet(_ low: Int, _ high: Int, _ range: Int) throws -> FunctionSetValue {
    try createFunctionSet(
      .object(IntervalValue(low, high)),
      .object(IntervalValue(0, range - 1)),
      nil)
  }

  func testOrderBySizeWithoutEnumeration() throws {
    let small = try makeFunctionSet(0, 3, 3)
    let large = try makeFunctionSet(0, 7, 3)
    XCTAssertEqual(try compareValues(.object(small), .object(large)), 81 - 6561)
    XCTAssertEqual(try compareValues(.object(large), .object(small)), 6561 - 81)
    XCTAssertNil(small.enumerated)
    XCTAssertNil(large.enumerated)
  }

  func testOrderByFunctionsWhenSizesEqual() throws {
    let first = try makeFunctionSet(0, 1, 2)
    let second = try makeFunctionSet(1, 2, 2)
    XCTAssertLessThan(try compareValues(.object(first), .object(second)), 0)
    XCTAssertGreaterThan(try compareValues(.object(second), .object(first)), 0)
  }

  func testFailsAboveMaxSetSize() throws {
    let small = try makeFunctionSet(1, 2, 2)
    let huge = try makeFunctionSet(1, 30, 2)
    XCTAssertThrowsError(try compareValues(.object(small), .object(huge))) { error in
      guard let evaluationError = error as? TlaEvaluationError else {
        return XCTFail("Expected TlaEvaluationError, got \(error)")
      }
      do {
        let message = try evaluationError.message
        XCTAssertEqual(
          message,
          "Attempted to construct a set with too many elements (>1000000).")
      } catch {
        XCTFail("Failed to read error message: \(error)")
      }
    }
  }
}

// MARK: - json-reader.test.ts

final class InnerParityJsonReaderTests: XCTestCase {
  private let lenientError =
    "Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON"
  private let malformedGuide =
    "\nSee https://github.com/google/gson/blob/main/Troubleshooting.md#malformed-json"

  private func assertJsonThrows(
    _ input: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try readUtf16(input), input, file: file, line: line) { error in
      guard let evaluationError = error as? TlaEvaluationError else {
        return XCTFail("Expected TlaEvaluationError, got \(error)", file: file, line: line)
      }
      do {
        let message = try evaluationError.message
        XCTAssertEqual(message, expected, input, file: file, line: line)
      } catch {
        XCTFail("Failed to read error message: \(error)", file: file, line: line)
      }
    }
  }

  func testReadsLenientJson() throws {
    assertJsonEqual(try readUtf16("{a: 'b'}"), jsonObject([("a", jsonString("b"))]))
    assertJsonEqual(try readUtf16("/* c */ 1"), .number("1"))
    assertJsonEqual(try readUtf16("#x\n3"), .number("3"))
    assertJsonEqual(try readUtf16(")]}'\n[1]"), .array([.number("1")]))
    assertJsonEqual(try readUtf16("{\"a\" => 1}"), jsonObject([("a", .number("1"))]))
    assertJsonEqual(try readUtf16("[1;2]"), .array([.number("1"), .number("2")]))
    assertJsonEqual(try readUtf16("[1,]"), .array([.number("1"), .null]))
    assertJsonEqual(try readUtf16("tRuE"), .boolean(true))
    assertJsonEqual(try readUtf16("00"), jsonString("00"))
    assertJsonEqual(try readUtf16("-"), jsonString("-"))
    let longDigits = String(repeating: "1", count: 1030)
    assertJsonEqual(try readUtf16(longDigits), jsonString(longDigits))
  }

  func testReadsEmptyAndNullWithTrailingDataAsNull() throws {
    assertJsonEqual(try readUtf16(""), .null)
    assertJsonEqual(try readUtf16("  \n"), .null)
    assertJsonEqual(try readUtf16("null 2"), .null)
  }

  func testRejectsDataAfterValueInStrictMode() {
    assertJsonThrows(
      "1 2",
      "com.google.gson.stream.MalformedJsonException: \(lenientError) at line 1 column 4 path $\(malformedGuide)"
    )
    assertJsonThrows(
      "1 // d",
      "com.google.gson.stream.MalformedJsonException: \(lenientError) at line 1 column 4 path $\(malformedGuide)"
    )
    assertJsonThrows(
      "\u{feff} 1 2",
      "com.google.gson.stream.MalformedJsonException: \(lenientError) at line 1 column 5 path $\(malformedGuide)"
    )
    assertJsonThrows(
      ")]}'\n 1 2",
      "com.google.gson.stream.MalformedJsonException: \(lenientError) at line 1 column 10 path $\(malformedGuide)"
    )
  }

  func testReportsWhereMalformedJsonFails() {
    assertJsonThrows(
      "{\"a\":\n",
      "java.io.EOFException: End of input at line 2 column 1 path $.a")
    assertJsonThrows(
      "{\"x\":[1,{\"y\":}]}",
      "com.google.gson.stream.MalformedJsonException: Expected value at line 1 column 14 path $.x[1].y\(malformedGuide)"
    )
    assertJsonThrows(
      "{\"a\":1,}",
      "com.google.gson.stream.MalformedJsonException: Expected name at line 1 column 9 path $.a\(malformedGuide)"
    )
    assertJsonThrows(
      "{,}",
      "com.google.gson.stream.MalformedJsonException: Expected name at line 1 column 2 path $.\(malformedGuide)"
    )
    assertJsonThrows(
      "[1 2]",
      "com.google.gson.stream.MalformedJsonException: Unterminated array at line 1 column 5 path $[1]\(malformedGuide)"
    )
    assertJsonThrows(
      "/*/",
      "com.google.gson.stream.MalformedJsonException: Unterminated comment at line 1 column 3 path $\(malformedGuide)"
    )
    assertJsonThrows(
      "\"\\uZZZZ\"",
      "com.google.gson.stream.MalformedJsonException: Malformed Unicode escape \\uZZZZ at line 1 column 4 path $\(malformedGuide)"
    )
    let nested = String(repeating: "[", count: 256)
    let path = "$" + String(repeating: "[0]", count: 255)
    assertJsonThrows(
      nested,
      "com.google.gson.stream.MalformedJsonException: Nesting limit 255 reached at line 1 column 257 path \(path)"
    )
  }
}

// MARK: - lexer-comments.test.ts

final class InnerParityLexerCommentsTests: XCTestCase {
  private func getTexts(_ body: String) throws -> [String] {
    let tokens = try tokenize("---- MODULE Comments ----\n\(body)\n====")
    return tokens.dropFirst(4).dropLast(2).map(\.text)
  }

  func testSkipsNestedComments() throws {
    XCTAssertEqual(
      try getTexts("A == 1 (* a (* b *) c *) + 2"),
      ["A", "==", "1", "+", "2"])
  }

  func testOpensCommentWhenCloseParenFollows() throws {
    XCTAssertEqual(
      try getTexts("A == 3 (*)*) + 4"),
      ["A", "==", "3", "+", "4"])
  }

  func testReadsStrayCloseCommentAsTwoOperators() throws {
    XCTAssertEqual(
      try getTexts("A == 1 *) + 2"),
      ["A", "==", "1", "*", ")", "+", "2"])
  }

  func testRejectsUnterminatedComment() {
    XCTAssertThrowsError(try getTexts("A == 1 (* a (* b *)")) { error in
      XCTAssertTrue(error is TlaSyntaxError, "Expected TlaSyntaxError, got \(error)")
    }
  }
}

// MARK: - properties.test.ts (JsonReader, JavaHash, JavaString; graph-codec not ported)

final class InnerParityPropertiesTests: XCTestCase {
  func testJsonReaderRoundTripsEncodedJson() throws {
    let samples: [JsonElement] = [
      .null,
      .boolean(true),
      .boolean(false),
      .number("0"),
      .number("-42"),
      .number("3.5"),
      jsonString("hello\nworld"),
      .array([]),
      jsonObject([]),
      jsonObject([
        ("a", .number("1")),
        (
          "b",
          .array([
            .boolean(true),
            .null,
            jsonString("x"),
            jsonObject([("c", .number("-7.25"))]),
          ])
        ),
      ]),
    ]
    for sample in samples {
      let encoded = try encodeJsonElement(sample)
      for indent in 0...3 {
        let formatted =
          indent == 0
          ? encoded
          : "\(String(repeating: " ", count: indent))\(encoded)\(String(repeating: "\n", count: indent))"
        assertJsonEqual(try readUtf16(formatted), sample)
      }
    }
  }

  private func encodeJsonElement(_ element: JsonElement) throws -> String {
    switch element {
    case .null:
      return "null"
    case .boolean(let flag):
      return flag ? "true" : "false"
    case .number(let literal):
      return literal
    case .string(let units):
      let data = try JSONSerialization.data(
        withJSONObject: [String(decoding: units, as: UTF16.self)])
      let arrayText = String(decoding: data, as: UTF8.self)
      return String(arrayText.dropFirst().dropLast())
    case .array(let items):
      return "[\(try items.map(encodeJsonElement).joined(separator: ","))]"
    case .object(let map):
      let entries = try map.entries.map { entry in
        let key = try encodeJsonElement(.string(entry.key))
        let value = try encodeJsonElement(entry.value)
        return "\(key):\(value)"
      }
      return "{\(entries.joined(separator: ","))}"
    }
  }

  func testHashMapResizeCollisionOrder() {
    var keys = [32, -16, 0, 1, 16, -1, 17, -32, 1, 9, 10, 11, 12]
    XCTAssertEqual(
      getHashMapOrder(keys, { Int32($0) }),
      [32, 0, 16, -1, 1, 17, 9, 10, 11, 12, -16, -32])
    keys.append(13)
    XCTAssertEqual(
      getHashMapOrder(keys, { Int32($0) }),
      [32, 0, -1, 1, 9, 10, 11, 12, 13, -16, 16, 17, -32])
  }

  func testJavaHashConcatenationPolynomial() {
    let pairs = [
      ("", ""),
      ("", "abc"),
      ("abc", ""),
      ("Foo", "Bar"),
      ("tla", "swift"),
      ("\u{1F600}", "xyz"),
    ]
    for (left, right) in pairs {
      var power: Int32 = 1
      for _ in right.utf16 { power = power &* 31 }
      let expected =
        (getJavaHashCode(TlaString.get(left)) &* power) &+ getJavaHashCode(TlaString.get(right))
      XCTAssertEqual(getJavaHashCode(TlaString.get(left + right)), expected, "\(left)+\(right)")
    }
  }

  func testLongHashFoldsHalves() {
    let values: [Int64] = [
      0,
      1,
      -1,
      0x1234_5678_90ab_cdef,
      Int64.min,
      Int64.max,
      -0x0000_0001_0000_0000,
    ]
    for value in values {
      let low = Int32(truncatingIfNeeded: value)
      let high = Int32(truncatingIfNeeded: value >> 32)
      XCTAssertEqual(getLongHash(value), low ^ high, "\(value)")
    }
  }

  func testHashMapOrdersDistinctKeysOnceAndIsIdempotent() {
    let cases = [
      [Int](),
      [5, 5, 5],
      [3, -1, 19, 3, -17, 0, 32, -32, 16, 1, 2, 15, 16],
      Array(-25...25).reversed(),
    ]
    for keys in cases {
      let ordered = getHashMapOrder(keys, { Int32($0) })
      XCTAssertEqual(ordered.sorted(), Array(Set(keys)).sorted())
      XCTAssertEqual(getHashMapOrder(ordered, { Int32($0) }), ordered)
    }
  }

  func testTrimJavaMatchesPaddingContract() {
    let paddings = ["", " ", "\t\n", "\0\u{1f} "]
    let values = ["", "a", " hello ", "x\u{00a0}y", "中"]
    for value in values {
      let trimmed = trimJava(utf16Units(value))
      for before in paddings {
        for after in paddings {
          let padded = utf16Units("\(before)\(value)\(after)")
          XCTAssertEqual(trimJava(padded), trimmed)
        }
      }
      if let first = trimmed.first, let last = trimmed.last {
        XCTAssertGreaterThan(first, 0x20)
        XCTAssertGreaterThan(last, 0x20)
      }
      XCTAssertTrue(trimmed.isEmpty || value.contains(String(decoding: trimmed, as: UTF16.self)))
    }
  }

  func testParseJavaDoubleDecimalAndHex() {
    let values: [Double] = [0, -0.0, 1, -1, 3.14159, 1e-100, 1e100]
    let suffixes = ["", "d", "D", "f"]
    let prefixes = ["", " ", "\t\u{1f}"]
    for value in values {
      let printed = value == 0 && value.sign == .minus ? "-0.0" : String(value)
      for prefix in prefixes {
        for suffix in suffixes {
          let parsed = parseJavaDouble(utf16Units("\(prefix)\(printed)\(suffix)"))
          XCTAssertEqual(parsed?.bitPattern, value.bitPattern, "\(prefix)\(printed)\(suffix)")
        }
      }
    }
    let hexCases: [(Int, Int, Bool)] = [
      (0, 0, false),
      (1, 0, false),
      (0x1a3, -4, false),
      (0x1a3, 4, true),
      (0xfffff, -20, false),
      (0xabcde, 20, true),
    ]
    for (mantissa, exponent, isNegative) in hexCases {
      let text = "\(isNegative ? "-" : "")0x\(String(mantissa, radix: 16))p\(exponent)"
      let expected = (isNegative ? -1.0 : 1.0) * Double(mantissa) * pow(2.0, Double(exponent))
      XCTAssertEqual(parseJavaDouble(utf16Units(text)), expected, text)
    }
    XCTAssertEqual(parseJavaDouble(utf16Units("Infinity")), .infinity)
    XCTAssertEqual(parseJavaDouble(utf16Units("-Infinity")), -.infinity)
    XCTAssertTrue(parseJavaDouble(utf16Units("NaN"))?.isNaN == true)
    XCTAssertNil(parseJavaDouble(utf16Units("not-a-double")))
  }

  private func isWellFormedUtf16(_ units: [UInt16]) -> Bool {
    var index = 0
    while index < units.count {
      let unit = units[index]
      if unit >= 0xd800 && unit <= 0xdbff {
        guard index + 1 < units.count else { return false }
        let low = units[index + 1]
        guard low >= 0xdc00 && low <= 0xdfff else { return false }
        index += 2
      } else if unit >= 0xdc00 && unit <= 0xdfff {
        return false
      } else {
        index += 1
      }
    }
    return true
  }

  func testDecodeJavaUtf8ValidAndTrailingBytes() throws {
    let validTexts = ["", "ascii", "café", "日本語", "\u{1F600}🚀"]
    for text in validTexts {
      let decoded = try decodeJavaUtf8(Array(text.utf8))
      XCTAssertEqual(String(decoding: decoded, as: UTF16.self), text)
    }
    let tailCases: [(String, [UInt8])] = [
      ("a", [0xff]),
      ("café", [0xc3]),
      ("ok", [0xe0, 0x80, 0xaf]),
      ("\u{1F600}", [0xf0, 0x80, 0x80, 0x80]),
      ("x", [0xed, 0xa0, 0x80]),
      ("z", [0x80, 0xbf, 0xfe]),
    ]
    for (headText, tailBytes) in tailCases {
      let headUnits = utf16Units(headText)
      let decoded = try decodeJavaUtf8(Array(headText.utf8) + tailBytes)
      XCTAssertEqual(Array(decoded.prefix(headUnits.count)), headUnits)
      XCTAssertLessThanOrEqual(decoded.count - headUnits.count, tailBytes.count)
      XCTAssertTrue(isWellFormedUtf16(decoded))
    }
  }
}

// MARK: - sany-parse-error.test.ts

final class InnerParitySanyParseErrorTests: XCTestCase {
  private func formatParseError(_ lines: [String]) -> String {
    "***Parse Error***\n" + joinLines(lines)
  }

  func testRecordConstructorWithExpressionFieldName() {
    let source = """
      ---- MODULE definition_parse_error ----
      EXTENDS Integers
      CONSTANT Limit
      VARIABLE x
      Bad == [a/b |-> 1]
      Derived == Bad.a
      Init == x = 0
      Next == x < Limit /\\ x' = x + 1
      Small == x <= Limit
      ====

      """
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Encountered \"|->\" at line 5, column 13 and token \"b\" ",
        "",
        "Residual stack trace follows:",
        "Some [] Form starting at line 5, column 8.",
        "ExtendableExpr starting at line 5, column 8.",
        "Expression starting at line 5, column 8.",
        "Definition starting at line 5, column 1.",
        "Module body starting at line 3, column 1.",
      ]))
  }

  func testStepLevelPastInt32Max() {
    let cases: [(String, String?)] = [
      ("4294967296", nil),
      (
        "4294967297",
        formatParseError([
          "Was expecting \"Step number\"",
          "line 6, col 1 to line 6, col 5 of module M: QED step's number has bad level.",
          "",
          "Residual stack trace follows:",
          "QED step starting at line 6, column 1.",
          "Proof starting at line 4, column 3.",
          "Step starting at line 3, column 1.",
          "Proof starting at line 3, column 1.",
          "Theorem starting at line 2, column 1.",
        ])
      ),
    ]
    for (sibling, expected) in cases {
      let source =
        "---- MODULE M ----\nTHEOREM TRUE\n<1>1. TRUE\n  <4294967296>1. TRUE\n  <\(sibling)>2. QED\n<1>2. QED\n====\n"
      XCTAssertEqual(getSanyParseError(source), expected, sibling)
    }
  }

  func testLambdaOutsideOperatorArgument() {
    let source = """
      ---- MODULE lambda ----
      EXTENDS Naturals

      VARIABLES x

      Init == x = 0

      double == LAMBDA n : n * 2

      Next == x' = double[x] /\\ x < 5

      Inv == x <= 10 /\\ x >= 0

      ====

      """
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Was expecting \"Expression or Instance\"",
        "Encountered \"LAMBDA\" at line 8, column 11 and token \"==\" ",
        "",
        "Residual stack trace follows:",
        "Definition starting at line 8, column 1.",
        "Module body starting at line 4, column 1.",
        "Module definition starting at line 1, column 1.",
      ]))
  }

  func testUnboundedDeclarationInFunctionConstructor() {
    let source = """
      -------------------- MODULE FunctionConstructorOnlyBoundeds --------------------
      (* Test that function constructors allow only bounded declarations. *)
      f == [x \\in TRUE, y |-> TRUE]
      ================================================================================

      """
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Encountered \"|->\" at line 3, column 21 and token \"y\" ",
        "",
        "Residual stack trace follows:",
        "Quant Bound starting at line 3, column 19.",
        "Some [] Form starting at line 3, column 6.",
        "ExtendableExpr starting at line 3, column 6.",
        "Expression starting at line 3, column 6.",
        "Definition starting at line 3, column 1.",
      ]))
  }

  func testOperatorAsByDefItem() {
    let source = """
      --------------- MODULE Operators_test -------------
      z - y == z
      z + y == z
      THEOREM (z - y) = z
      BY DEF - , +
      =============================================================================

      """
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Encountered \",\" at line 5, column 10 and token \"-\" ",
        "",
        "Residual stack trace follows:",
        "ExtendableExpr starting at line 5, column 10.",
        "Expression starting at line 5, column 8.",
        "UseOrHideOrBy starting at line 5, column 1.",
        "Proof starting at line 5, column 1.",
        "Theorem starting at line 4, column 1.",
      ]))
  }

  func testFailedTwoTokenLookahead() {
    let source = "---- MODULE Github1417Local ----\nLOCAL hidden hidden == 42\n====\n"
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Was expecting \"LOCAL, INSTANCE, PROOF, ASSUMPTION, THEOREM, RECURSIVE, declaration, or definition\"",
        "Encountered \"LOCAL hidden\" at line 2, column 1 and token \"----\" ",
        "",
        "Residual stack trace follows:",
        "Module body starting at line 2, column 1.",
        "Module definition starting at line 1, column 1.",
      ]))
  }

  func testSkipsTextBeforeModuleHeader() {
    let source = """
      CAUSES the translator to throw an exception

      last modified on Sun 11 Dec 2005 at  0:30:16 UT by lamport

      ---------------------------- MODULE bug-05-12-10 ----------------------------
      EXTENDS Naturals, Sequences, FiniteSets , TLC

      """
    XCTAssertEqual(
      getSanyParseError(source),
      formatParseError([
        "Was expecting \"----\"",
        "Encountered \"-\" at line 5, column 40 and token \"bug\" ",
        "",
        "Residual stack trace follows:",
        "Begin module starting at line 5, column 1.",
        "Module definition starting at line 5, column 1.",
      ]))
  }

  func testLexesTripleDashArrowInModule() {
    XCTAssertEqual(
      getSanyParseError("---- MODULE P ----\nA == 1\n--->\nB == 2\n====\n"),
      formatParseError([
        "Encountered \"->\" at line 3, column 3 and token \"--\" ",
        "",
        "Residual stack trace follows:",
        "ExtendableExpr starting at line 3, column 3.",
        "ExtendableExpr starting at line 2, column 6.",
        "Expression starting at line 2, column 6.",
        "Definition starting at line 2, column 1.",
        "Module body starting at line 2, column 1.",
      ]))
  }

  func testReportsFileWithoutModuleHeaderAtLastCharacter() {
    XCTAssertEqual(
      getSanyParseError("CAUSES the translator to throw an exception\n"),
      formatParseError([
        "Was expecting \"---- MODULE (beginning of module)\"",
        "Encountered \"<EOF>\" at line 1, column 44 and token \"\" ",
        "",
        "Residual stack trace follows:",
        "Begin module starting at line 1, column 44.",
        "Module definition starting at line 1, column 44.",
      ]))
  }

  func testReportsParseErrorTable() {
    let cases: [(String, String, [String])] = [
      (
        "precedence conflict",
        "F == a = b = c",
        [
          "",
          "  Precedence conflict between ops = in block line 2, col 8 to line 2, col 8 of module Test and =.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 10.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
      (
        "precedence conflict with prefix minus",
        "F == x ^ -y",
        [
          "",
          "  Precedence conflict between ops ^ in block line 2, col 8 to line 2, col 8 of module Test and -..",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "precedence conflict with postfix operator",
        "F == ENABLED x'",
        [
          "Precedence conflict between ops ENABLED in block line 2, col 15 to line 2, col 15 of module Test and '.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 14.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "expressions without intervening operator",
        "F == f[x \\in S |-> 1]",
        [
          "Expression at location line 2, col 6 to line 2, col 6 of module Test and expression at location line 2, col 7 to line 2, col 21 of module Test follow each other without any intervening operator.",
          "",
          "Residual stack trace follows:",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "expression after postfix operator",
        "F == a' [b -> c]",
        [
          "",
          " Error following expression at  line 2, col 7 to line 2, col 7 of module Test, missing operator or separator.",
          "",
          "Residual stack trace follows:",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "mistyped ==",
        "F == a'\n  [b -> c] = 1",
        [
          "",
          "  *** Hint *** You may have mistyped ==",
          "  Illegal combination of operators ' in block line 2, col 7 to line 2, col 7 of module Test and =.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "junction item not indented",
        "F == /\\ x = [a |-> 1,\nb |-> 2]\n     /\\ y",
        [
          "Item at line 3, col 1 to line 3, col 7 of module Test is not properly indented inside conjunction or  disjunction list item at line 2, col 6 to line 3, col 8 of module Test",
          "",
          "Residual stack trace follows:",
          "AND-OR Junction starting at line 2, column 6.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
      (
        "junction item whose ! is not indented",
        "F == /\\ x = A\n ! b",
        [
          "Item at line 3, col 2 to line 3, col 2 of module Test is not properly indented inside conjunction or  disjunction list item at line 2, col 6 to line 3, col 4 of module Test",
          "",
          "Residual stack trace follows:",
          "AND-OR Junction starting at line 2, column 6.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
      (
        "junction item whose second ! is not indented",
        "F == /\\ x = A!b(1)\n ! c",
        [
          "Item at line 3, col 2 to line 3, col 2 of module Test is not properly indented inside conjunction or  disjunction list item at line 2, col 6 to line 3, col 4 of module Test",
          "",
          "Residual stack trace follows:",
          "AND-OR Junction starting at line 2, column 6.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
      (
        ":: after non-label",
        "F == x' :: y",
        [
          "`::' at line 2, col 9 to line 2, col 10 of module Test does not follow a label.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        ":: after prefixed label",
        "F == A!lbl(x) :: x",
        [
          "`::' at line 2, col 15 to line 2, col 16 of module Test does not follow a label.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        ":: after operator symbol",
        "F == + :: 1",
        [
          "`::' at line 2, col 8 to line 2, col 9 of module Test does not follow a label.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "label removal changes parse",
        "F == a * l(u, v) :: b + c",
        [
          "Removing label at line 2, col 10 to line 2, col 16 of module Test would change expression parsing.",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 2, column 10.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
      (
        "declared operator with domain",
        "THEOREM ASSUME NEW F(_, _) \\in S PROVE TRUE",
        [
          "declared symbol with arguments before \\in at line 2, col 20 to line 2, col 26 of module Test",
          "",
          "Residual stack trace follows:",
          "NEW symbol declaration starting at line 2, column 16.",
          "Assume-Prove starting at line 2, column 9.",
          "Theorem starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "proof of HAVE step",
        "THEOREM TRUE\n<1>1. HAVE TRUE\n  OBVIOUS\n<1>2. QED",
        [
          "line 3, col 7 to line 3, col 15 of module Test: proof of step that does not take a proof.",
          "",
          "Residual stack trace follows:",
          "Step starting at line 3, column 1.",
          "Proof starting at line 3, column 1.",
          "Theorem starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]
      ),
      (
        "decimal structural term",
        "F == y!1.5",
        [
          "Illegal structural term at line 2, col 8 to line 2, col 10 of module Test",
          "",
          "Residual stack trace follows:",
          "Bang Extension starting at line 2, column 7.",
          "Primitive expression starting at line 2, column 6.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
        ]
      ),
      (
        "set of all whose expression is a membership",
        "S == {1 \\in x : x \\in T}",
        [
          "Form {a \\in b : c \\in d }, at line 2, is not allowed",
          "",
          "Residual stack trace follows:",
          "Some { } form starting at line 2, column 6.",
          "ExtendableExpr starting at line 2, column 6.",
          "Expression starting at line 2, column 6.",
          "Definition starting at line 2, column 1.",
          "Module body starting at line 2, column 1.",
        ]
      ),
    ]
    for (name, body, report) in cases {
      XCTAssertEqual(
        getSanyParseError("---- MODULE Test ----\n\(body)\n====\n"),
        formatParseError(report),
        name)
    }
  }

  func testReportsLexicalErrors() {
    let cases: [(String, String, String)] = [
      (
        "character no token starts with",
        "x == 1 ; 2\n====\n",
        "Lexical error at line 2, column 8.  Encountered: \";\" (59), after : \"\""
      ),
      (
        "token prefix",
        "x == \"a\" ?\n====\n",
        "Lexical error at line 2, column 11.  Encountered: \"\\n\" (10), after : \"?\""
      ),
      (
        "invalid escape",
        "x == \"a\\qb\"\n====\n",
        "Lexical error at line 2, column 9.  Encountered: \"q\" (113), after : \"\\\"a\\\\\""
      ),
      (
        "string at EOF",
        "x == \"abc",
        "Lexical error at line 2, column 10.  Encountered: <EOF> after : \"\\\"abc\""
      ),
      (
        "comment ending last line",
        "(* abc\n",
        "Lexical error at line 3, column 0.  Encountered: <EOF> after : \"\""
      ),
      (
        "EOL comment at EOF",
        "x == 1 \\* abc",
        "Lexical error at line 2, column 14.  Encountered: <EOF> after : \"\""
      ),
      (
        "comment open over lines",
        "(* abc\n\n",
        "Lexical {error: EOF reached, possibly open comment starting around line 2"
      ),
      (
        "comment open after nested comment",
        "(* \n(* \n *) abc\n\n",
        "Lexical {error: EOF reached, possibly open comment starting around line 4"
      ),
    ]
    for (name, body, message) in cases {
      XCTAssertEqual(getSanyParseError("---- MODULE M ----\n\(body)"), message, name)
    }
  }

  func testReportsParseErrorForCommentEndingWithBracket() {
    let error = getSanyParseError("---- MODULE M ----\nx == 1\n(* abc (* d *)")
    XCTAssertTrue(error?.hasPrefix("***Parse Error***\n") == true, error ?? "")
  }

  func testReportsParseErrorBeforeUnreachedLexicalError() {
    XCTAssertEqual(
      getSanyParseError("---- MODULE M ----\nOp == LET a == 1\n====\n\\* abc"),
      formatParseError([
        "Encountered \"====\" at line 3, column 1 and token \"1\" ",
        "",
        "Residual stack trace follows:",
        "Case Other Arm starting at line 2, column 7.",
        "Expression starting at line 2, column 7.",
        "Definition starting at line 2, column 1.",
        "Module body starting at line 2, column 1.",
        "Module definition starting at line 1, column 1.",
      ]))
  }

  func testReportsFairnessSubscriptErrors() {
    XCTAssertEqual(
      getSanyParseError(
        "---- MODULE M ----\nOp(a, b) == a\nC == WF_Op(1, 2) /\\ SF_Op(1, 2, 3)\nD == WF_Op\n====\n"
      ),
      "Error in fairness expression at 3: 6\n\nError in fairness expression at 3: 21\n\n"
        + formatParseError([
          "Ill-structured fairness expression at line 4, column 6",
          "",
          "Residual stack trace follows:",
          "ExtendableExpr starting at line 4, column 6.",
          "Expression starting at line 4, column 6.",
          "Definition starting at line 4, column 1.",
          "Module body starting at line 2, column 1.",
          "Module definition starting at line 1, column 1.",
        ]))
  }

  func testReportsNothingForPostParseError() {
    XCTAssertNil(getSanyParseError("---- MODULE Infix ----\nVARIABLE x\nOp == x @@ x\n====\n"))
  }
}

// MARK: - sany-report.test.ts

final class InnerParitySanyReportTests: XCTestCase {
  private var directories: [URL] = []

  override func tearDown() {
    for directory in directories { removeDirectory(directory) }
    directories = []
    super.tearDown()
  }

  private func getReport(
    _ modules: [(String, String)], _ options: SanyReportOptions = SanyReportOptions()
  ) throws -> (text: String, isFailed: Bool) {
    let directory = try makeTempDirectory("inner-parity-sany-report")
    directories.append(directory)
    var moduleMap: [String: String] = [:]
    for (name, source) in modules {
      moduleMap[name] = source
      try Data(source.utf8).write(to: directory.appendingPathComponent("\(name).tla"))
    }
    let rootPath = directory.appendingPathComponent("\(modules[0].0).tla").path
    let report = try getSanyReport(
      rootPath,
      { name in
        guard moduleMap[name] != nil else { return nil }
        return String(
          decoding: try Data(contentsOf: directory.appendingPathComponent("\(name).tla")),
          as: UTF8.self)
      },
      options
    ).analyze()
    return (report.text, report.isFailed)
  }

  private let counterSource = """
    ---- MODULE Counter ----
    EXTENDS Naturals
    (* --algorithm Counter
    variables x = 0;
    begin
      while x < 3 do
        x := x + 1;
      end while;
    end algorithm; *)
    \\* BEGIN TRANSLATION (chksum(pcal) = "f3520a51" /\\ chksum(tla) = "5821f1e4")
    VARIABLES pc, x

    vars == << pc, x >>

    Init == (* Global variables *)
            /\\ x = 0
            /\\ pc = "Lbl_1"

    Lbl_1 == /\\ pc = "Lbl_1"
             /\\ IF x < 3
                   THEN /\\ x' = x + 1
                        /\\ pc' = "Lbl_1"
                   ELSE /\\ pc' = "Done"
                        /\\ x' = x

    (* Allow infinite stuttering to prevent deadlock on termination. *)
    Terminating == pc = "Done" /\\ UNCHANGED vars

    Next == Lbl_1
               \\/ Terminating

    Spec == Init /\\ [][Next]_vars

    Termination == <>(pc = "Done")

    \\* END TRANSLATION
    ====

    """

  func testValidSpecificationReportsNothing() throws {
    let report = try getReport([
      (
        "Fine",
        """
        ---- MODULE Fine ----
        EXTENDS Naturals
        VARIABLE x
        Init == x = 0
        Next == x' = x + 1
        Spec == Init /\\ [][Next]_x
        ====

        """
      )
    ])
    XCTAssertEqual(report.text, "")
    XCTAssertFalse(report.isFailed)
  }

  func testStandalonePrime() throws {
    let report = try getReport([
      (
        "M",
        "---- MODULE M ----\nEXTENDS Naturals\nf == {'} /\\ <<', 1>> /\\ 1 + ' = 2 /\\ '(1, 2) /\\ ''\n====\n"
      )
    ])
    let ranges = [
      "line 3, col 7 to line 3, col 7",
      "line 3, col 15 to line 3, col 15",
      "line 3, col 29 to line 3, col 29",
      "line 3, col 39 to line 3, col 44",
      "line 3, col 49 to line 3, col 49",
    ]
    let lines =
      ["Semantic errors:", "", "*** Errors: 5", ""]
      + ranges.flatMap {
        ["\($0) of module M", "", "The operator ' requires 1 arguments.", "", ""]
      }
    XCTAssertEqual(report.text, joinLines(lines))
  }

  func testSelectorAfterOperatorSymbol() throws {
    let report = try getReport([
      (
        "M",
        "---- MODULE M ----\nf == '!x /\\ ^#!x /\\ \\cup!x /\\ -.!x /\\ ^+!x /\\ ^#(1)!x /\\ \\union!1 /\\ '(1)!1 /\\ \\X!1\n====\n"
      )
    ])
    let expected: [(String, String)] = [
      ("line 2, col 6 to line 2, col 6", "Cannot take subexpression of `''."),
      ("line 2, col 13 to line 2, col 16", "Unknown operator: `^#!x'."),
      ("line 2, col 21 to line 2, col 24", "Cannot take subexpression of `\\union'."),
      ("line 2, col 31 to line 2, col 34", "Unknown operator: `-.!x'."),
      ("line 2, col 39 to line 2, col 42", "Unknown operator: `^+!x'."),
      ("line 2, col 47 to line 2, col 53", "Unknown operator: `^#!x'."),
      ("line 2, col 58 to line 2, col 63", "Cannot take subexpression of `\\union'."),
      ("line 2, col 70 to line 2, col 70", "Cannot take subexpression of `''."),
      ("line 2, col 80 to line 2, col 81", "Cannot take subexpression of `\\times'."),
    ]
    let lines =
      ["Semantic errors:", "", "*** Errors: 9", ""]
      + expected.flatMap { ["\($0.0) of module M", "", $0.1, "", ""] }
    XCTAssertEqual(report.text, joinLines(lines))
  }

  func testAtFactReportedAsUnknownOperator() throws {
    let report = try getReport([
      ("M", "---- MODULE M ----\nUSE @\nTHEOREM TRUE\nBY @\n====\n")
    ])
    XCTAssertEqual(
      report.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 2",
        "",
        "line 2, col 5 to line 2, col 5 of module M",
        "",
        "Unknown operator: `@'.",
        "",
        "",
        "line 4, col 4 to line 4, col 4 of module M",
        "",
        "Unknown operator: `@'.",
        "",
        "",
      ]))
  }

  func testLoneCarriageReturnEndsLine() throws {
    let report = try getReport([
      ("M", "---- MODULE M ----\rVARIABLE x\rA == y\rB ==\r  /\\ x = 1\r  /\\ z\r====\r")
    ])
    XCTAssertEqual(
      report.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 2",
        "",
        "line 3, col 6 to line 3, col 6 of module M",
        "",
        "Unknown operator: `y'.",
        "",
        "",
        "line 6, col 6 to line 6, col 6 of module M",
        "",
        "Unknown operator: `z'.",
        "",
        "",
      ]))
  }

  func testRecursiveArityMismatch() throws {
    let report = try getReport([
      ("M", "---- MODULE M ----\nRECURSIVE R(_, _)\nR == 1\nL(P(_, _)) == 1\nA == L(R)\n====\n")
    ])
    XCTAssertEqual(
      report.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 1",
        "",
        "line 3, col 1 to line 3, col 6 of module M",
        "",
        "Definition of R has different arity than its RECURSIVE declaration.",
        "",
        "",
      ]))
  }

  func testLocalRecursiveDefinitionHiddenFromExtendingModule() throws {
    let base =
      "---- MODULE Base ----\nRECURSIVE F(_), G\nLOCAL F(n) == n\nLOCAL G[n \\in {0}] == 0\n====\n"
    let used = try getReport([
      ("Use", "---- MODULE Use ----\nEXTENDS Base\nA == F(3)\nB == G\n====\n"),
      ("Base", base),
    ])
    let redefined = try getReport([
      ("Redefine", "---- MODULE Redefine ----\nEXTENDS Base\nF(n) == n\nG == 0\n====\n"),
      ("Base", base),
    ])
    XCTAssertEqual(
      used.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 2",
        "",
        "line 3, col 6 to line 3, col 6 of module Use",
        "",
        "Unknown operator: `F'.",
        "",
        "",
        "line 4, col 6 to line 4, col 6 of module Use",
        "",
        "Unknown operator: `G'.",
        "",
        "",
      ]))
    XCTAssertTrue(used.isFailed)
    XCTAssertEqual(redefined.text, "")
    XCTAssertFalse(redefined.isFailed)
  }

  func testGetSanyModuleNameWithSemanticErrors() throws {
    let text = "---- MODULE Named ----\nCONSTANT C\nTHEOREM TRUE BY DEF C\n====\n"
    XCTAssertEqual(try getSanyModuleName(text), "Named")
  }

  func testPlusCalUncommentFailureReportsUnexpectedProblem() throws {
    let report = try getReport([
      (
        "Quote",
        """
        ---- MODULE Quote ----
        (* --algorithm Quote
        begin
          a: print "abc;
        end algorithm; *)
        \\* BEGIN TRANSLATION
        \\* END TRANSLATION
        ====

        """
      )
    ])
    XCTAssertTrue(report.isFailed)
    XCTAssertEqual(
      report.text,
      joinLines([
        "",
        "Unrecoverable error:",
        " -- Unterminated string in line 4.",
        "",
        "*** Errors: 1",
        "",
        "In module Quote",
        "",
        "An unexpected problem was encountered attempting to validate the specification for Quote",
        "",
        "",
        "",
      ]))
  }

  func testTlc174MixedErrorsAndWarnings() throws {
    let report = try getReport(
      [("Twice", "---- MODULE Twice ----\nOp == 1\nOp == 2\nUnknown == Missing\n====\n")],
      SanyReportOptions(version: .v174))
    XCTAssertTrue(report.isFailed)
    XCTAssertEqual(
      report.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 2",
        "",
        "line 3, col 1 to line 3, col 7 of module Twice",
        "",
        "Operator Op already defined or declared.",
        "",
        "",
        "line 4, col 12 to line 4, col 18 of module Twice",
        "",
        "Unknown operator: `Missing'.",
        "",
        "",
        "*** Warnings: 1",
        "",
        "line 3, col 1 to line 3, col 7 of module Twice",
        "",
        "Multiple declarations or definitions for symbol Op.  ",
        "This duplicates the one at line 2, col 1 to line 2, col 7 of module Twice.",
        "",
        "",
        "",
      ]))
  }

  func testTlc174SelectorLastItem() throws {
    let options = SanyReportOptions(version: .v174)
    func getError(_ expression: String) throws -> String {
      let text = try getReport(
        [("U", "---- MODULE U ----\nOp == \(expression)\n====\n")], options
      ).text
      return text.components(separatedBy: "\n")[4...6].joined(separator: "\n")
    }
    XCTAssertEqual(
      try getError("M!Init"),
      "line 2, col 9 to line 2, col 12 of module U\n\nUnknown operator: `Init'.")
    XCTAssertEqual(
      try getError("M!Init!1"),
      "line 2, col 14 to line 2, col 14 of module U\n\nUnknown operator: `argument selector 1'.")
    XCTAssertEqual(
      try getError("M!Init!(1)"),
      "line 2, col 14 to line 2, col 16 of module U\n\nUnknown operator: `!(...)'.")
  }

  func testTlc174StringHighCodePointHandling() throws {
    let options = SanyReportOptions(version: .v174)
    let ok = try getReport([("Shapes", "---- MODULE Shapes ----\nX == \"ǩ ●\"\n====\n")], options)
    XCTAssertEqual(ok.text, "")
    XCTAssertFalse(ok.isFailed)
    let bad = try getReport([("Checked", "---- MODULE Checked ----\nX == \"✓\"\n====\n")], options)
    XCTAssertTrue(bad.isFailed)
    XCTAssertEqual(
      bad.text,
      joinLines([
        "Lexical error at line 2, column 7.  Encountered: \"\\u2713\" (10003), after : \"\\\"\"",
        "",
        "Fatal errors while parsing TLA+ spec in file Checked",
        "",
        "tla2sany.semantic.AbortException",
        "*** Abort messages: 1",
        "",
        "In module Checked",
        "",
        "Could not parse module Checked from file Checked.tla",
        "",
        "",
      ]))
  }

  func testTlc174PlusCalFilenameTypoAndMissingModuleAbort() throws {
    let options = SanyReportOptions(version: .v174)
    let diverged = try getReport(
      [("Counter", counterSource.replacingOccurrences(of: "x < 3", with: "x < 4"))], options)
    XCTAssertEqual(
      diverged.text,
      joinLines([
        "Labels added.",
        "!! WARNING: The PlusCal algorithm and its TLA+ translation in module Counter filename since the last translation.",
      ]))
    let missing = try getReport(
      [("Lonely", "---- MODULE Lonely ----\nEXTENDS Absent\n====\n")], options)
    XCTAssertEqual(
      missing.text,
      joinLines([
        "",
        "Fatal errors while parsing TLA+ spec in file Lonely",
        "",
        "tla2sany.semantic.AbortException",
        "*** Abort messages: 1",
        "",
        "Unknown location",
        "",
        "Cannot find source file for module Absent imported in module Lonely.",
        "",
        "",
      ]))
  }

  func testTlc174PlusCalDescribeFileOrder() throws {
    let options = SanyReportOptions(
      describeFile: { name, _ in "\(name).tla" },
      version: .v174)
    let report = try getReport(
      [("Counter", counterSource.replacingOccurrences(of: "x := x + 1", with: "x := x + 2"))],
      options)
    XCTAssertFalse(report.isFailed)
    XCTAssertEqual(
      report.text,
      joinLines([
        "Parsing file Counter.tla",
        "Labels added.",
        "!! WARNING: The PlusCal algorithm in module Counter has changed since its last translation.",
        "Parsing file Naturals.tla",
        "Semantic processing of module Naturals",
        "Semantic processing of module Counter",
      ]))
  }

  func testLocalInstanceInRecursiveSection() throws {
    let report = try getReport([
      (
        "M",
        "---- MODULE M ----\nEXTENDS Naturals\nVARIABLE x\nRECURSIVE W(_)\nLOCAL INSTANCE P\nW(k) == IF k = 0 THEN x' = x ELSE W(k - 1)\nG == (H)'\nInit == x = 0\nNext == x' = x\n===="
      ),
      ("P", "---- MODULE P ----\nH == TRUE\n===="),
    ])
    XCTAssertTrue(report.isFailed)
    XCTAssertEqual(
      report.text,
      joinLines([
        "Semantic errors:",
        "",
        "*** Errors: 1",
        "",
        "line 7, col 6 to line 7, col 9 of module M",
        "",
        "Level error in applying operator ':",
        "The level of argument 1 exceeds the maximum level allowed by the operator.",
        "",
        "",
      ]))
  }
}

// MARK: - sany-xml.test.ts

final class InnerParitySanyXmlTests: XCTestCase {
  private let counterSteps = """
    ---- MODULE CounterSteps ----
    EXTENDS Naturals
    CONSTANT Limit
    VARIABLE count
    Step == count < Limit /\\ count' = count + 1
    ====
    """

  private let spec = """
    ---- MODULE Spec ----
    EXTENDS Naturals
    CONSTANTS N, F(_)
    VARIABLES x, y
    \\* The first state.
    Init == x = 0 /\\ y = N
    Next == x' = x + 1 /\\ UNCHANGED y
    Spec == Init /\\ [][Next]_<<x, y>>
    Same(a) == a
    Primed(a) == a'
    Sum(a, b) == LET Twice(c) == c + c IN Twice(a) + b
    Steps == INSTANCE CounterSteps WITH Limit <- N, count <- x
    ====
    """

  private let subexpressions = """
    ---- MODULE Subexpressions ----
    EXTENDS Naturals
    VARIABLE x
    Inv == x > 0 /\\ x < 9
    Op(a) == lab :: a + 1
    Ex == \\E y \\in {1} : y = x
    Second == Inv!2
    Labeled == Op(2)!lab
    Bound == Ex!(3)
    ====
    """

  private let higherOrder = """
    ---- MODULE HigherOrder ----
    VARIABLE v
    ---- MODULE Inner ----
    CONSTANT C(_)
    D(w) == C(w)
    ====
    NotLeibniz(p) == ENABLED p
    Apply(F(_), y) == F(y)
    Direct(a) == Apply(NotLeibniz, a)
    Passed(G(_), b) == Apply(G, b)
    Indirect(c) == Passed(NotLeibniz, c)
    Let(d) == LET H(z) == ENABLED z IN Apply(H, d)
    I(K(_)) == INSTANCE Inner WITH C <- K
    Instantiated(e) == I(NotLeibniz)!D(e)
    Lambda(f) == Apply(LAMBDA z : ENABLED z, f)
    ====
    """

  private func loadModule(_ name: String, _ version: TlcVersion = .master) -> String? {
    name == "CounterSteps" ? counterSteps : getSanyStandardModuleText(name, version)
  }

  private func generate(_ source: String? = nil, version: TlcVersion = .master) throws
    -> SanySpecification
  {
    let text = source ?? spec
    let parsed = try parseSanySpecification(
      text,
      { name in self.loadModule(name, version) },
      SanyParseOptions(version: version))
    let parsedSources = parsed.map {
      ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens)
    }
    let specification = try generateSanySpecification(
      parsedSources, SanyGenerationOptions(version: version))
    let check = SanyLevelCheck(messages: SanyMessageList(), isTlc174: version == .v174)
    for module in specification.modules {
      checkSanyModuleLevels(module, check)
    }
    return specification
  }

  private func getDefinition(_ module: ModuleNode, _ name: String) throws -> OpDefNode {
    guard let definition = getOpDefs(module).first(where: { $0.name == name }) else {
      throw TlaInvariantError("No definition \(name)")
    }
    return definition
  }

  private func isRejected(_ source: String) throws -> Bool {
    try generate(source).messages.contains { !$0.isWarning }
  }

  private func export174(_ source: String) throws -> String {
    let parsed = try parseSanySpecification(
      source,
      { name in self.loadModule(name, .v174) },
      SanyParseOptions(version: .v174))
    let parsedSources = parsed.map {
      ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens)
    }
    let specification = try generateSanySpecification(
      parsedSources, SanyGenerationOptions(version: .v174))
    return try exportSanyXml(
      specification,
      XmlExportOptions(version: .v174, isRestricted: false, isUncommented: false, isTerse: false))
  }

  private let definitionFrames = [
    "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1392)",
    "semantic.SymbolNode.exportDefinition(SymbolNode.java:138)",
    "xml.SymbolContext.put(SymbolContext.java:60)",
    "semantic.SymbolNode.export(SymbolNode.java:177)",
    "semantic.ModuleNode.getSymbolElement(ModuleNode.java:1244)",
    "semantic.SymbolNode.exportDefinition(SymbolNode.java:138)",
    "xml.SymbolContext.put(SymbolContext.java:60)",
    "semantic.SymbolNode.export(SymbolNode.java:177)",
    "xml.XMLExporter.main(XMLExporter.java:145)",
  ]

  private let operandFrames = [
    "semantic.OpApplNode.getLevelElement(OpApplNode.java:1326)",
    "semantic.LevelNode.getSemanticElement(LevelNode.java:333)",
    "semantic.SemanticNode.export(SemanticNode.java:379)",
  ]

  private func formatFrames(_ frames: [String]) -> [String] {
    frames.map { "\tat tla2sany.\($0)" }
  }

  private func getUnwound(_ stackTrace: String, _ nodes: [String]) -> String {
    nodes.map {
      "failed for node.toString(): \($0)\n with error \n\(stackTrace)\n"
    }.joined()
  }

  private func countOccurrences(of target: String, in text: String) -> Int {
    text.components(separatedBy: target).count - 1
  }

  func testModuleOrderDeclarationsLevelsAndLeibniz() throws {
    let specification = try generate()
    XCTAssertEqual(specification.modules.map(\.name), ["Naturals", "CounterSteps", "Spec"])
    let root = specification.root
    let declarations =
      getDeclarations(root, constantDeclKind) + getDeclarations(root, variableDeclKind)
    XCTAssertEqual(declarations.map(\.name), ["F", "N", "x", "y"])
    XCTAssertEqual(declarations.map(\.declKind), [2, 2, 3, 3])
    XCTAssertEqual(declarations.map(\.fields.level), [0, 0, 1, 1])
    XCTAssertEqual(declarations.map(\.arity), [1, 0, 0, 0])
    XCTAssertEqual(
      try ["Init", "Next", "Spec", "Same", "Primed", "Sum"].map {
        try getDefinition(root, $0).fields.level
      },
      [1, 2, 3, 0, 2, 0])
    XCTAssertEqual(try getDefinition(root, "Same").isLeibnizArg, [true])
    XCTAssertEqual(try getDefinition(root, "Primed").isLeibnizArg, [false])
    XCTAssertEqual(try getDefinition(root, "Primed").weights, [0])
  }

  func testLetInNamedInstanceAndXmlOutput() throws {
    let specification = try generate()
    let root = specification.root
    guard case .letIn(let letIn)? = try getDefinition(root, "Sum").body else {
      return XCTFail("Expected LetIn body for Sum")
    }
    XCTAssertEqual(
      letIn.opDefs.map { definition in
        switch definition {
        case .opDef(let node): return node.name
        case .thmOrAssumpDef(let node): return node.name
        }
      },
      ["Twice"])
    XCTAssertEqual(letIn.fields.level, 0)
    XCTAssertEqual(
      letIn.location,
      SanyLocation(file: "Spec", beginLine: 11, beginColumn: 14, endLine: 11, endColumn: 50))
    let step = try getDefinition(root, "Steps!Step")
    XCTAssertTrue(step.module === root)
    XCTAssertEqual(step.source?.module?.name, "CounterSteps")
    guard case .substIn(let substIn)? = step.body else {
      return XCTFail("Expected SubstIn body for Steps!Step")
    }
    XCTAssertEqual(step.fields.level, 2)
    XCTAssertEqual(substIn.substs.map(\.op.name).sorted(), ["Limit", "count"])
    let xml = try exportSanyXml(specification)
    let lines = xml.components(separatedBy: "\n")
    XCTAssertEqual(
      Array(lines.prefix(3)),
      [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>",
        "<modules>",
        "  <RootModule>Spec</RootModule>",
      ])
    XCTAssertTrue(xml.contains("<pre-comments><![CDATA[\\* The first state.]]></pre-comments>"))
    XCTAssertGreaterThanOrEqual(countOccurrences(of: "<ModuleNodeRef>", in: xml), 3)
    XCTAssertEqual(Array(lines.suffix(2)), ["</modules>", ""])
  }

  func testSubexpressionReferences() throws {
    let root = try generate(subexpressions).root
    func getBody(_ name: String) throws -> OpApplNode {
      guard case .opAppl(let node)? = try getDefinition(root, name).body else {
        throw TlaInvariantError("\(name) is not an application")
      }
      return node
    }
    let second = try getBody("Second")
    let inv = try getBody("Inv")
    XCTAssertEqual(second.operator.name, "$Nop")
    if case .opAppl(let left)? = second.operands[0], case .opAppl(let right)? = inv.operands[1] {
      XCTAssertTrue(left === right)
    } else {
      XCTFail("Expected Second operand 0 to match Inv operand 1")
    }
    let labeled = try getBody("Labeled")
    if case .opDef(let opDef) = labeled.operator, case .label? = opDef.body {
      XCTAssertEqual(opDef.name, "LAMBDA")
    } else {
      XCTFail("Expected LAMBDA with Label body")
    }
    let bound = try getBody("Bound")
    if case .opDef(let opDef) = bound.operator {
      XCTAssertEqual(opDef.params?.map(\.name), ["y"])
    } else {
      XCTFail("Expected OpDef operator for Bound")
    }
    XCTAssertEqual(bound.operands.count, 1)
    if case .numeral? = bound.operands[0] {
    } else {
      XCTFail("Expected Numeral operand for Bound")
    }
  }

  func testHigherOrderAndLetNonLeibniz() throws {
    let root = try generate(higherOrder).root
    XCTAssertEqual(
      try ["Apply", "Direct", "Passed", "Indirect", "Instantiated", "Lambda"].map {
        try getDefinition(root, $0).isLeibnizArg
      },
      [[true, true], [false], [true, true], [false], [false], [false]])
    XCTAssertEqual(try getDefinition(root, "Apply").opLevelCond, [[[false], [true]], [[], []]])
    XCTAssertEqual(try getDefinition(root, "Let").isLeibnizArg, [false])
  }

  func testRecursiveFoldArguments() throws {
    let cases: [(String, Bool)] = [
      ("F(Op(_, _), n) == IF n = 0 THEN 0 ELSE Op(n, F(Op, n - 1))", false),
      ("F(Op(_, _), n) == IF n = 0 THEN 0 ELSE Op(n, F(n - 1, Op))", true),
      ("F(n, Op(_, _)) == IF n = 0 THEN 0 ELSE Op(n, F(n - 1, Op))", true),
    ]
    for (definition, invalid) in cases {
      let source = "---- MODULE Fold ----\nEXTENDS Naturals\nRECURSIVE F(_, _)\n\(definition)\n===="
      XCTAssertEqual(try isRejected(source), invalid, definition)
    }
  }

  func testDefineStepXmlFailureAndDuplicateExtends() throws {
    func proofSource(_ reference: String) -> String {
      "---- MODULE Steps ----\nF == 1\nTHEOREM TRUE\n<1>1. DEFINE G == 2\n<1>2. USE DEF F\n<1>3. G = 2\n  BY \(reference)\n<1> QED\n===="
    }
    XCTAssertTrue(try exportSanyXml(generate(proofSource("DEF F"))).contains("<DefStepNode>"))
    XCTAssertThrowsError(try exportSanyXml(generate(proofSource("DEF <1>1")))) { error in
      guard let unsupported = error as? TlaUnsupportedError else {
        return XCTFail("Expected TlaUnsupportedError, got \(error)")
      }
      do {
        let message = try unsupported.message
        XCTAssertEqual(
          message,
          "java.lang.IllegalArgumentException: unsupported kind: 37 in xml export")
      } catch {
        XCTFail("Failed to read message: \(error)")
      }
    }
    XCTAssertTrue(try isRejected(proofSource("<1>2")))
    let twiceXml = try exportSanyXml(
      generate("---- MODULE Twice ----\nEXTENDS Naturals, Naturals\n====\n"))
    XCTAssertTrue(
      twiceXml.contains(
        "<uniquename>Twice</uniquename>\n        <extends>\n          <uniquename>Naturals</uniquename>\n        </extends>"
      ))
  }

  func testTlc174XmlExporterExceptions() {
    let unsupportedTrace =
      ([
        "java.lang.IllegalArgumentException: unsupported kind: 0 in xml export"
      ]
      + formatFrames(
        [
          "semantic.OpDefNode.getSymbolElement(OpDefNode.java:1424)",
          "semantic.SymbolNode.exportDefinition(SymbolNode.java:138)",
          "xml.SymbolContext.put(SymbolContext.java:60)",
          "semantic.SymbolNode.export(SymbolNode.java:177)",
          "semantic.OpApplNode.getLevelElement(OpApplNode.java:1315)",
          "semantic.LevelNode.getSemanticElement(LevelNode.java:333)",
          "semantic.SemanticNode.export(SemanticNode.java:379)",
        ] + operandFrames + definitionFrames)).joined(separator: "\n")
    XCTAssertThrowsError(
      try export174("---- MODULE Broken ----\nVARIABLE x\nNext == x' = y\n====")
    ) { error in
      guard let javaError = error as? TlaJavaException else {
        return XCTFail("Expected TlaJavaException, got \(error)")
      }
      do {
        let message = try javaError.message
        XCTAssertEqual(message, unsupportedTrace)
      } catch {
        XCTFail("Failed to read message: \(error)")
      }
      XCTAssertEqual(
        javaError.unwound,
        getUnwound(
          unsupportedTrace,
          [
            "In module --TLA+ BUILTINS--",
            "In module --TLA+ BUILTINS--",
            "line 3, col 9 to line 3, col 14 of module Broken",
            "line 3, col 1 to line 3, col 14 of module Broken",
            "line 1, col 1 to line 4, col 4 of module Broken",
          ]))
    }

    let nullOperandTrace =
      ([
        "java.lang.NullPointerException: Cannot invoke \"tla2sany.semantic.ExprOrOpArgNode.export(org.w3c.dom.Document, tla2sany.xml.SymbolContext)\" because \"this.operands[i]\" is null"
      ] + formatFrames(operandFrames + operandFrames + definitionFrames)).joined(separator: "\n")
    XCTAssertThrowsError(try export174("---- MODULE Nested ----\nOp == <<{1 + 2}>>\n====")) {
      error in
      guard let javaError = error as? TlaJavaException else {
        return XCTFail("Expected TlaJavaException, got \(error)")
      }
      do {
        let message = try javaError.message
        XCTAssertEqual(message, nullOperandTrace)
      } catch {
        XCTFail("Failed to read message: \(error)")
      }
      XCTAssertEqual(
        javaError.unwound,
        getUnwound(
          nullOperandTrace,
          [
            "line 2, col 9 to line 2, col 15 of module Nested",
            "line 2, col 7 to line 2, col 17 of module Nested",
            "line 2, col 1 to line 2, col 17 of module Nested",
            "line 1, col 1 to line 3, col 4 of module Nested",
          ]))
    }

    let nullBodyTrace =
      ([
        "java.lang.NullPointerException: Cannot invoke \"tla2sany.semantic.ExprNode.export(org.w3c.dom.Document, tla2sany.xml.SymbolContext)\" because \"this.body\" is null"
      ] + formatFrames(definitionFrames)).joined(separator: "\n")
    XCTAssertThrowsError(
      try export174("---- MODULE Undefined ----\nRECURSIVE Op(_)\nNext == Op(1)\n====")
    ) { error in
      guard let javaError = error as? TlaJavaException else {
        return XCTFail("Expected TlaJavaException, got \(error)")
      }
      do {
        let message = try javaError.message
        XCTAssertEqual(message, nullBodyTrace)
      } catch {
        XCTFail("Failed to read message: \(error)")
      }
      XCTAssertEqual(
        javaError.unwound,
        getUnwound(
          nullBodyTrace,
          [
            "line 2, col 11 to line 2, col 15 of module Undefined",
            "line 1, col 1 to line 4, col 4 of module Undefined",
          ]))
    }
  }

  func testTlc174OtherNullNewSetAndUncheckedAssume() throws {
    let otherXml = try export174(
      "---- MODULE Other ----\nA == CASE TRUE -> 1 [] OTHER -> 2\nOp == <<{1 + 2}>>\n====")
    XCTAssertEqual(countOccurrences(of: "<StringNode>$Other</StringNode>", in: otherXml), 2)

    let newSetXml = try export174(
      "---- MODULE NewSet ----\nTHEOREM ASSUME NEW i \\in 1 + 2 PROVE TRUE\n====")
    XCTAssertNotNil(
      newSetXml.range(
        of: #"<OpDeclNodeRef>\s*<UID>156</UID>\s*</OpDeclNodeRef>\s*</NewSymbNode>"#,
        options: .regularExpression))

    let uncheckedXml = try export174(
      "---- MODULE Unchecked ----\nRECURSIVE F\nASSUME TRUE\nF == 1\n====")
    XCTAssertNotNil(
      uncheckedXml.range(
        of: #"<AssumeNode>\s*<location>[\s\S]*?</location>\s*<body>"#,
        options: .regularExpression))
  }

  func testBoxedAssumeProveAndStringsAndFormFeed() throws {
    func theoremSource(_ statement: String) -> String {
      "---- MODULE Boxed ----\nVARIABLE x\nTHEOREM \(statement)\n===="
    }
    let boxedXml = try exportSanyXml(
      generate(theoremSource("T == []ASSUME x = 1 []PROVE x = 1")))
    XCTAssertTrue(boxedXml.contains("<boxed/>"))
    XCTAssertTrue(boxedXml.contains("<begin>14</begin>"))

    func getErrors(_ source: String) throws -> [String] {
      try generate(source).messages.filter { !$0.isWarning }.map(\.text)
    }
    XCTAssertEqual(
      try getErrors(theoremSource("[]ASSUME x = 1 PROVE x = 1")),
      ["[]ASSUME matched by PROVE instead of []PROVE"])
    XCTAssertEqual(
      try getErrors(theoremSource("ASSUME x = 1, []ASSUME x = 2 []PROVE x = 2 PROVE x = 1")),
      ["[]ASSUME used within the scope of an ordinary ASSUME's assumptions"])
    XCTAssertThrowsError(
      try generate("---- MODULE Boxed ----\nASSUME TRUE\n[]ASSUME TRUE\n====")
    ) { error in
      XCTAssertTrue(error is TlaSyntaxError, "Expected TlaSyntaxError, got \(error)")
    }

    let stringsXml = try exportSanyXml(
      generate("---- MODULE Strings ----\nS == <<\"\", \"\u{1F600}\">>\n===="))
    XCTAssertTrue(stringsXml.contains("<StringValue/>"))
    XCTAssertTrue(stringsXml.contains("<StringValue>&#128512;</StringValue>"))

    XCTAssertThrowsError(
      try exportSanyXml(generate("---- MODULE FormFeed ----\nS == \"a\\fb\"\n===="))
    ) { error in
      XCTAssertEqual(getExitCode(error), XmlExportExitCode.unrepresentableCharacter)
      guard let unsupported = error as? TlaUnsupportedError else {
        return XCTFail("Expected TlaUnsupportedError, got \(error)")
      }
      do {
        let message = try unsupported.message
        XCTAssertTrue(message.contains("U+000C in the StringValue element"))
      } catch {
        XCTFail("Failed to read message: \(error)")
      }
    }
  }
}

// MARK: - tlapm-cache.test.ts

final class InnerParityTlapmCacheTests: XCTestCase {
  private func readValues(_ path: String) throws -> (OcamlValue, OcamlValue) {
    let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: path)))
    let magic = try readMarshaled(bytes, 0)
    let contents = try readMarshaled(bytes, magic.next).value
    return (magic.value, contents)
  }

  private func getProvers(_ path: String, isSafe: Bool) throws -> [String] {
    let table = TlapmCacheFingerprintTable()
    _ = try loadFingerprints(table, path, isSafe)
    let known = getKnownResults(table)
    return known.results.entries.flatMap { _, attempts in
      attempts.entries.map(\.key)
    }.sorted()
  }

  private func rewriteVersion(_ value: OcamlValue, from old: String, to replacement: String)
    -> OcamlValue
  {
    switch value {
    case .string(let text):
      return .string(text == old ? replacement : text)
    case .block(let block):
      return .block(
        createBlock(
          block.tag,
          block.fields.map { rewriteVersion($0, from: old, to: replacement) }))
    case .number, .float:
      return value
    }
  }

  private func writeSampleFingerprints(to path: String, version: String = "tla-swift") throws {
    let table = TlapmCacheFingerprintTable()
    table.set("fp-1", Array(repeating: OcamlValue.number(0), count: 23))
    let known = getKnownResults(table)
    let attempts = OrderedMap<String, ProofAttempt>()
    attempts.set(
      "zenon",
      .decided(
        method: Method(prover: "zenon", timeLimitMs: 10_000),
        verdict: .unsat, ending: .complete, timeUsedMs: 1, proof: nil, note: nil, errorOutput: ""))
    attempts.set(
      "isabelle",
      .decided(
        method: Method(prover: "isabelle", timeLimitMs: 30_000, tactic: "auto"),
        verdict: .unsat, ending: .complete, timeUsedMs: 1, proof: nil, note: nil, errorOutput: ""))
    attempts.set(
      "smt",
      .decided(
        method: Method(prover: "smt", timeLimitMs: 5_000),
        verdict: .unsat, ending: .complete, timeUsedMs: 1, proof: nil, note: nil, errorOutput: ""))
    known.results.set("fp-1", attempts)
    try known.save(path)
    if version != "tla-swift" {
      let (magic, contents) = try readValues(path)
      let rewritten = rewriteVersion(contents, from: "tla-swift", to: version)
      let payload = writeMarshaled(magic) + writeMarshaled(rewritten)
      try Data(payload).write(to: URL(fileURLWithPath: path))
    }
  }

  func testRoundTripProversAndSafeFp() throws {
    let directory = try makeTempDirectory("inner-parity-tlapm-cache")
    defer { removeDirectory(directory) }
    let firstPath = directory.appendingPathComponent("first.fingerprints").path
    let secondPath = directory.appendingPathComponent("second.fingerprints").path
    try writeSampleFingerprints(to: firstPath, version: "other-version")

    let table = TlapmCacheFingerprintTable()
    XCTAssertNil(try loadFingerprints(table, firstPath, false))
    try getKnownResults(table).save(secondPath)
    let firstValues = try readValues(firstPath)
    let secondValues = try readValues(secondPath)
    assertOcamlEqual(secondValues.0, firstValues.0)
    assertOcamlEqual(secondValues.1, firstValues.1)

    XCTAssertEqual(try getProvers(firstPath, isSafe: false), ["isabelle", "smt", "zenon"])
    XCTAssertEqual(try getProvers(firstPath, isSafe: true), ["smt"])
  }

  func testOlderMagicFallsBackToHistory() throws {
    let directory = try makeTempDirectory("inner-parity-tlapm-history")
    defer { removeDirectory(directory) }
    let path = directory.appendingPathComponent("older").path
    let historyDir = directory.appendingPathComponent("older.history/2026-01-01_00_00_00")
    try FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
    let previous = historyDir.appendingPathComponent("fingerprints").path
    try writeSampleFingerprints(to: previous)
    try Data(writeMarshaled(.number(20_101_013))).write(to: URL(fileURLWithPath: path))

    let table = TlapmCacheFingerprintTable()
    let message = try loadFingerprints(table, path, false)
    XCTAssertEqual(
      message,
      "Cannot load fingerprints file: fingerprint file with an older magic number, so moved fingerprints file by appending `.old` (\(path) -> \(path).old)\nprevious fingerprints file (\(previous)) loaded (i.e., one with current magic number)\n"
    )
    XCTAssertTrue(FileManager.default.fileExists(atPath: "\(path).old"))
    XCTAssertGreaterThan(table.size, 0)
  }

  func testRejectsCorruptedMarshalValues() {
    let cases: [(String, [UInt8])] = [
      ("cut short", [0x91]),
      ("out-of-range shared ref", [0x90, 0x04, 0x05]),
      ("self-referential block", [0x90, 0x04, 0x01]),
    ]
    for (name, body) in cases {
      var header: [UInt8] = [0x84, 0x95, 0xa6, 0xbe]
      let length = UInt32(body.count)
      header.append(contentsOf: [
        UInt8((length >> 24) & 0xff),
        UInt8((length >> 16) & 0xff),
        UInt8((length >> 8) & 0xff),
        UInt8(length & 0xff),
      ])
      header.append(contentsOf: Array(repeating: 0, count: 12))
      let bytes = header + body
      XCTAssertThrowsError(try readMarshaled(bytes, 0), name) { error in
        guard let proofError = error as? TlaProofError else {
          return XCTFail("Expected TlaProofError, got \(error)")
        }
        do {
          let message = try proofError.message
          XCTAssertEqual(message, "corrupted fingerprint file", name)
        } catch {
          XCTFail("Failed to read message: \(error)")
        }
      }
    }
  }
}

// MARK: - tlc-summary.test.ts

final class InnerParityTlcSummaryTests: XCTestCase {
  private func makeBuckets(_ degrees: [Int]) -> [Int] {
    var buckets = Array(repeating: 0, count: outDegreeBuckets)
    for degree in degrees {
      buckets[min(degree, outDegreeBuckets - 1)] += 1
    }
    return buckets
  }

  func testFormatsProbabilities() throws {
    let probabilities: [(Double, String)] = [
      (0, "0.0"),
      (3.1e-8, "3.1E-8"),
      (1.234e-5, "1.2E-5"),
      (0.00095, "9.5E-4"),
      (0.5, ".5"),
      (0.0123, ".012"),
      (0.999, "1.00"),
      (1, "1.0"),
      (9.96e-4, "10.0E-4"),
      (2.5e-10, "2.5E-10"),
      (1.95e-7, "2.0E-7"),
      (0.007, ".007"),
      (0.0995, ".100"),
    ]
    for (value, expected) in probabilities {
      XCTAssertEqual(try formatProbability(value), expected, "\(value)")
    }
  }

  func testEstimatesActualProbability() throws {
    let distances: [(Int64, Double)] = [
      (1, 1),
      (3, 0.33),
      (7, 0.14),
      (15, 0.067),
      (95, 0.011),
      (142_355_914, 7.0e-9),
      (250_000_001, 4.0e-9),
      (666_666_667, 1.5e-9),
      (0x7fff_ffff_ffff_ffff, 1.1e-19),
    ]
    for (distance, expected) in distances {
      XCTAssertEqual(try getActualProbability(distance), expected, "\(distance)")
    }
  }

  func testFingerprintDistanceHalfRunAndThreshold() throws {
    var fingerprints: [Int64] = [-9, -2, 4, 20, 0x7fff_ffff_ffff_fff0]
    let getDistance = { () throws -> Int64? in
      try getFingerprintDistance(100_000, 200_000) { visit in
        var copy = fingerprints
        try visit(&copy)
      }
    }
    XCTAssertEqual(try getDistance(), 7)
    fingerprints.append(1)
    XCTAssertEqual(try getDistance(), 3)

    let runs: [[Int64]] = [[-9, -20], [], [-2], [20, 4], [0x7fff_ffff_ffff_fff0]]
    let acrossRuns = try getFingerprintDistance(100_000, 200_000) { visit in
      for run in runs {
        var copy = run
        try visit(&copy)
      }
    }
    XCTAssertEqual(acrossRuns, 7)

    let belowThreshold = try getFingerprintDistance(10, 20) { visit in
      var copy: [Int64] = [1, 2]
      try visit(&copy)
    }
    XCTAssertNil(belowThreshold)
  }

  func testOutDegreeSummary() {
    XCTAssertNil(getOutDegreeSummary(makeBuckets([])))
    XCTAssertEqual(
      getOutDegreeSummary(makeBuckets([0, 1, 1, 2, 40])),
      "The average outdegree of the complete state graph is 7 (minimum is 0, the maximum 31 and the 95th percentile is 31)."
    )
    XCTAssertEqual(
      getOutDegreeSummary(makeBuckets(Array(repeating: 1, count: 19) + [5])),
      "The average outdegree of the complete state graph is 1 (minimum is 1, the maximum 5 and the 95th percentile is 5)."
    )
  }
}
