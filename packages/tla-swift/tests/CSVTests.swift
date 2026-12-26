import Foundation
import XCTest
@testable import TLA

final class CSVTests: XCTestCase {
  private func int(_ value: Int32) -> Value { .integer(value) }
  private func str(_ value: String) -> Value { .string(value) }
  private func tuple(_ values: [Value]) -> Value { .tuple(TupleValue(values)) }
  private func record(_ fields: [(String, Value)], isNormalized: Bool = false) -> Value {
    .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map { $0.1 },
        isNormalized: isNormalized))
  }

  private func temporaryPath(_ name: String = "rows.csv") -> String {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("csv-parity-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory.appendingPathComponent(name).path
  }

  private func writeFile(_ text: String, to path: String) {
    try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
  }

  private func fileText(_ path: String) -> String {
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
  }

  private func assertTrue(_ value: Value, file: StaticString = #filePath, line: UInt = #line) {
    guard case .bool(true) = value else {
      XCTFail("Expected TRUE, got \(value)", file: file, line: line)
      return
    }
  }

  private func assertThrows(
    _ expression: @autoclosure () throws -> Value, contains expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertThrowsError(try expression(), file: file, line: line) { error in
      guard let evaluation = error as? EvaluationError else {
        XCTFail("Expected EvaluationError, got \(error)", file: file, line: line)
        return
      }
      XCTAssertTrue(
        evaluation.message.contains(expected),
        "Expected \(expected) in \(evaluation.message)", file: file, line: line)
    }
  }

  func testWriteFormatsValuesAndKeepsStringQuotes() throws {
    let path = temporaryPath()
    assertTrue(try CSV.write([str("%1$s,%2$s"), tuple([int(1), str("b")]), str(path)]))
    XCTAssertEqual(fileText(path), "1,\"b\"\n")
  }

  func testWriteTemplateConversionsAndPadding() throws {
    let path = temporaryPath()
    assertTrue(
      try CSV.write([
        str("%5s|%-5s|%.2s|%S|%b|%B|%h"),
        tuple([
          int(3), int(4), str("abcdef"), str("ab"), int(1), int(2), str("x"),
        ]),
        str(path),
      ]))
    XCTAssertEqual(fileText(path), "    3|4    |\"a|\"AB\"|true|TRUE|8e4c\n")

    let second = temporaryPath("second.csv")
    assertTrue(try CSV.write([str("a%%b%nc%-5%"), tuple([]), str(second)]))
    XCTAssertEqual(fileText(second), "a%b\nc%    \n")

    let third = temporaryPath("third.csv")
    assertTrue(try CSV.write([str("%2$s %<s %s"), tuple([int(1), int(2)]), str(third)]))
    XCTAssertEqual(fileText(third), "2 2 1\n")
  }

  func testWriteRelativeWithoutPreviousArgumentFails() {
    let path = temporaryPath()
    assertThrows(
      try CSV.write([str("%<s"), tuple([int(1)]), str(path)]),
      contains: "Format specifier '%<s'")
  }

  func testWriteRecordWithHeadersDelimiterAndAppend() throws {
    let path = temporaryPath()
    let first = record([("b", int(1)), ("a", str("z"))], isNormalized: true)
    assertTrue(
      try CSV.writeRecord([first, str(";"), .bool(true), str(path)]))
    XCTAssertEqual(fileText(path), "b;a\n1;\"z\"\n")

    let second = record([("b", int(3)), ("a", int(2))], isNormalized: true)
    assertTrue(
      try CSV.writeRecord([second, str(";"), .bool(false), str(path)]))
    XCTAssertEqual(fileText(path), "b;a\n1;\"z\"\n3;2\n")
  }

  func testWriteRecordEmptyRecordWritesTwoBlankLines() throws {
    let path = temporaryPath()
    let empty = record([])
    assertTrue(try CSV.writeRecord([empty, str(","), .bool(true), str(path)]))
    XCTAssertEqual(fileText(path), "\n\n")
  }

  func testReadKeepsTrailingEmptyCellsAndMissingFields() throws {
    let path = temporaryPath()
    writeFile("1#\n#2\n##\n", to: path)
    let value = try CSV.read([tuple([str("x"), str("y")]), str("#"), str(path)])
    XCTAssertEqual(
      value.description,
      "<<[x |-> \"1\", y |-> \"\"], [x |-> \"\", y |-> \"2\"], [x |-> \"\", y |-> \"\"]>>")

    let shortPath = temporaryPath("short.csv")
    writeFile("1\n", to: shortPath)
    let short = try CSV.read([tuple([str("x"), str("y")]), str("#"), str(shortPath)])
    guard case .tuple(let outer) = short, let first = outer.elements.first else {
      XCTFail("Expected a sequence")
      return
    }
    guard case .record(let fields) = first else {
      XCTFail("Expected a record")
      return
    }
    XCTAssertEqual(fields.names.map(\.text), ["x"])
    XCTAssertThrowsError(try first.apply(str("y"))) { error in
      XCTAssertTrue(
        (error as? EvaluationError)?.message.contains(
          "Attempted to access nonexistent field 'y' of record") == true)
    }
  }

  func testReadSplitsCRLFCRLFAndFinalLineWithoutNewline() throws {
    let path = temporaryPath()
    writeFile("a#1\r\nb#2\rc#3\nd#4", to: path)
    let value = try CSV.read([tuple([str("x"), str("y")]), str("#"), str(path)])
    guard case .tuple(let outer) = value else {
      XCTFail("Expected a sequence")
      return
    }
    XCTAssertEqual(outer.elements.count, 4)
    XCTAssertEqual(
      value.description,
      "<<[x |-> \"a\", y |-> \"1\"], [x |-> \"b\", y |-> \"2\"], [x |-> \"c\", y |-> \"3\"], [x |-> \"d\", y |-> \"4\"]>>")
  }

  func testReadAndRecordsHandleEmptyAndMissingFiles() throws {
    let missing = temporaryPath("missing.csv")
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("#"), str(missing)]).description,
      "<<>>")
    guard case .integer(let records) = try CSV.records([str(missing)]) else {
      XCTFail("Expected an integer")
      return
    }
    XCTAssertEqual(records, 0)

    let empty = temporaryPath("empty.csv")
    writeFile("", to: empty)
    XCTAssertEqual(
      try CSV.read([tuple([str("x")]), str("#"), str(empty)]).description, "<<>>")
    guard case .integer(let emptyRecords) = try CSV.records([str(empty)]) else {
      XCTFail("Expected an integer")
      return
    }
    XCTAssertEqual(emptyRecords, 0)

    let blank = temporaryPath("blank.csv")
    writeFile("\n", to: blank)
    guard case .integer(let blankRecords) = try CSV.records([str(blank)]) else {
      XCTFail("Expected an integer")
      return
    }
    XCTAssertEqual(blankRecords, 1)
  }

  func testRecordsCountsBlankRowsIncludingTrailingBlankRow() throws {
    let path = temporaryPath()
    writeFile("\n\n1#2\n\n", to: path)
    guard case .integer(let count) = try CSV.records([str(path)]) else {
      XCTFail("Expected an integer")
      return
    }
    XCTAssertEqual(count, 4)
  }

  func testReadSupportsLiteralAndEscapedDelimiters() throws {
    let tabPath = temporaryPath("tab.csv")
    writeFile("1\t2\n", to: tabPath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("\t"), str(tabPath)]).description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedTabPath = temporaryPath("escaped-tab.csv")
    writeFile("1\t2\n", to: escapedTabPath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("\\t"), str(escapedTabPath)])
        .description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let doublePipePath = temporaryPath("double-pipe.csv")
    writeFile("1||2\n", to: doublePipePath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("\\|\\|"), str(doublePipePath)])
        .description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedPipePath = temporaryPath("escaped-pipe.csv")
    writeFile("1|2\n", to: escapedPipePath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("\\|"), str(escapedPipePath)])
        .description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedDotPath = temporaryPath("escaped-dot.csv")
    writeFile("1.2\n", to: escapedDotPath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("\\."), str(escapedDotPath)])
        .description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let literalPath = temporaryPath("literal.csv")
    writeFile("1::2\n", to: literalPath)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("::"), str(literalPath)])
        .description,
      "<<[x |-> \"1\", y |-> \"2\"]>>")
  }

  func testReadRawPipeUsesReferenceAlternationBehavior() throws {
    let path = temporaryPath()
    writeFile("1|2\n", to: path)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("y")]), str("|"), str(path)]).description,
      "<<[x |-> \"1\", y |-> \"|\"]>>")
  }

  func testReadRejectsUnsupportedRegexDelimiterUnlessFileIsEmpty() throws {
    let path = temporaryPath()
    writeFile("1\n", to: path)
    assertThrows(
      try CSV.read([tuple([str("x")]), str("a{1}"), str(path)]),
      contains: "CSVRead does not support the regular expression a{1} as a delimiter")

    let missing = temporaryPath("missing.csv")
    XCTAssertEqual(
      try CSV.read([tuple([str("x")]), str("a{1}"), str(missing)]).description, "<<>>")
  }

  func testReadValidatesColumnNamesAfterEmptyFileCheck() throws {
    let path = temporaryPath()
    writeFile("1#2\n", to: path)
    assertThrows(
      try CSV.read([tuple([int(1)]), str("#"), str(path)]),
      contains:
        "class tlc2.value.impl.IntValue cannot be cast to class tlc2.value.impl.StringValue")
    assertThrows(
      try CSV.read([tuple([str("x"), str("x")]), str("#"), str(path)]),
      contains: "Field name x occurs multiple times in record.")

    let empty = temporaryPath("empty.csv")
    writeFile("", to: empty)
    XCTAssertEqual(
      try CSV.read([tuple([str("x"), str("x")]), str("#"), str(empty)]).description,
      "<<>>")
  }

  func testReadRejectsMalformedUTF8() throws {
    let path = temporaryPath()
    try! Data([0xC3, 0x28]).write(to: URL(fileURLWithPath: path))
    assertThrows(
      try CSV.read([tuple([str("x")]), str("#"), str(path)]),
      contains: "Input length = 1")
    assertThrows(
      try CSV.records([str(path)]),
      contains: "java.nio.charset.MalformedInputException: Input length = 1")
  }

  func testDirectoryPathsUseJavaFileErrors() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("csv-parity-dir-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let path = directory.path
    assertThrows(
      try CSV.read([tuple([str("x")]), str("#"), str(path)]), contains: "Is a directory")
    assertThrows(
      try CSV.records([str(path)]),
      contains: "java.io.IOException: Is a directory")
  }

  func testArgumentErrorsMatchModuleAndCastMessages() {
    let path = temporaryPath()
    assertThrows(
      try CSV.write([str("%s"), int(5), str(path)]),
      contains: "The argument of CSVWrite should be a sequence, but instead it is:\n5")
    assertThrows(
      try CSV.writeRecord([int(5), str(","), .bool(true), str(path)]),
      contains: "The argument of CSVWriteRecord should be a record, but instead it is:\n5")
    assertThrows(
      try CSV.read([int(5), str("#"), str(path)]),
      contains: "The argument of CSVRead should be a sequence, but instead it is:\n5")
    assertThrows(
      try CSV.write([str("%s"), tuple([int(1)]), int(5)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try CSV.write([int(1), tuple([int(1)]), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try CSV.writeRecord([record([]), int(1), .bool(false), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try CSV.writeRecord([record([]), str(","), int(1), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.BoolValue")
  }

  func testBuiltinOperatorsWrapJavaMethodErrors() {
    let path = temporaryPath()
    guard let builtin = CSV.operators["CSVWrite"] else {
      XCTFail("Missing CSVWrite builtin")
      return
    }
    XCTAssertThrowsError(try builtin(BuiltinArguments([str("%d"), tuple([int(1)]), str(path)]))) { error in
      let message = (error as? EvaluationError)?.message ?? ""
      XCTAssertTrue(
        message.contains(
          "Attempted to apply the operator overridden by the Java method\npublic static tlc2.value.impl.Value tlc2.overrides.CSV.write("
        ), message)
      XCTAssertTrue(message.contains("d != java.lang.String"), message)
    }
    XCTAssertThrowsError(try builtin(BuiltinArguments([str("%s"), int(5), str(path)]))) { error in
      let message = (error as? EvaluationError)?.message ?? ""
      XCTAssertEqual(
        message, "The argument of CSVWrite should be a sequence, but instead it is:\n5")
    }
  }

  func testBundledCSVModuleRunsThroughReadModuleFallback() throws {
    let path = temporaryPath()
    let source = """
      ---- MODULE CSVLoad ----
      EXTENDS Integers, CSV
      ASSUME CSVWrite("%1$s %2$s", <<7, "ok">>, "\(path)")
      ====
      """
    var output = ""
    let result = ModelChecker.run(
      module: "CSVLoad", config: "", options: .init(), reporter: Reporter { output += $0 }
    ) { name in
      name == "CSVLoad" ? source : nil
    }
    XCTAssertEqual(result, 0, output)
    XCTAssertEqual(fileText(path), "7 \"ok\"\n")
    XCTAssertNotNil(try ModuleLoader { StandardModules.read($0) }.load("Functions"))
    XCTAssertNotNil(try ModuleLoader { StandardModules.read($0) }.load("SequencesExt"))
  }

  func testWriteFormattingErrorsMatchJavaFormat() {
    let path = temporaryPath()
    let cases: [(String, [Value], String)] = [
      ("%d", [int(1)], "d != java.lang.String"),
      ("%.2f", [int(1)], "f != java.lang.String"),
      ("%.1d", [int(1)], "1"),
      ("%s %s", [int(1)], "Format specifier '%s'"),
      ("%3$s", [int(1)], "Format specifier '%3$s'"),
      ("%0$s", [int(1)], "Illegal format argument index = 0"),
      ("%99999999999$s", [int(1)], "Format argument index: (not representable as int)"),
      ("%99999999999s", [int(1)], "-2147483648"),
      ("%q", [int(1)], "Conversion = 'q'"),
      ("%", [int(1)], "Conversion = '%'"),
      ("%-s", [int(1)], "%-s"),
      ("%--5s", [int(1)], "Flags = '-'"),
      ("%#s", [int(1)], "Conversion = s, Flags = #"),
      ("%05s", [int(1)], "Conversion = s, Flags = 0"),
      ("%5n", [int(1)], "5"),
    ]
    for (template, arguments, expected) in cases {
      assertThrows(
        try CSV.write([str(template), tuple(arguments), str(path)]),
        contains: expected)
    }
  }
}
