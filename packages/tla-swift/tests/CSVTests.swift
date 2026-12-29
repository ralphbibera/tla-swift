import Foundation
import XCTest

@testable import TLA

final class CSVTests: XCTestCase {
  private let files: FileSystem = {
    let fs = FileSystem()
    fs.readFile = { path in
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
        return nil
      }
      if isDirectory.boolValue {
        throw TlaFileError(path, "EISDIR", "Is a directory")
      }
      return try Array(Data(contentsOf: URL(fileURLWithPath: path)))
    }
    fs.writeFile = { path, bytes in
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
        isDirectory.boolValue
      {
        throw TlaFileError(path, "EISDIR", "Is a directory")
      }
      try Data(bytes).write(to: URL(fileURLWithPath: path))
    }
    fs.appendFile = { path, text in
      let url = URL(fileURLWithPath: path)
      if FileManager.default.fileExists(atPath: path) {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
      } else {
        try Data(text.utf8).write(to: url)
      }
    }
    fs.makeDirectory = { path in
      try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }
    return fs
  }()

  private lazy var operators: [String: Builtin] = Dictionary(
    uniqueKeysWithValues: createCsvOperators(files).map { ($0.name, $0) })

  private func int(_ value: Int) -> Value { .number(value) }
  private func str(_ value: String) -> Value { .string(TlaString.get(value)) }
  private func tuple(_ values: [Value]) -> Value { .object(createTuple(ValueArray(values))) }
  private func record(_ fields: [(String, Value)], isNormalized: Bool = false) throws -> Value {
    let value = try createRecord(fields.map { (TlaString.get($0.0), $0.1) })
    if !isNormalized { value.flags &= ~valueDeeplyNormalized }
    return .object(value)
  }

  private func call(_ name: String, _ args: [Value]) throws -> Value {
    guard let builtin = operators[name] else {
      XCTFail("Missing CSV operator \(name)")
      return .boolean(false)
    }
    return try builtin.evaluate(ValueArray(args), nil)
  }

  private func temporaryPath(_ name: String = "rows.csv") throws -> String {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("csv-parity-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    return directory.appendingPathComponent(name).path
  }

  private func writeFile(_ text: String, to path: String) throws {
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
  }

  private func fileText(_ path: String) -> String {
    (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
  }

  private func assertTrue(_ value: Value, file: StaticString = #filePath, line: UInt = #line) {
    guard case .boolean(true) = value else {
      XCTFail("Expected TRUE, got \(value)", file: file, line: line)
      return
    }
  }

  private func assertThrows(
    _ expression: @autoclosure () throws -> Value, contains expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    do {
      _ = try expression()
      XCTFail("Expected error containing \(expected)", file: file, line: line)
    } catch let error as TlaError {
      do {
        let message = try error.message
        XCTAssertTrue(
          message.contains(expected),
          "Expected \(expected) in \(message)", file: file, line: line)
      } catch {
        XCTFail("Unexpected message error: \(error)", file: file, line: line)
      }
    } catch {
      XCTFail("Expected TlaError, got \(error)", file: file, line: line)
    }
  }

  private func captureStdout(_ body: () throws -> Int) throws -> (Int, String) {
    fflush(stdout)
    let pipe = Pipe()
    let saved = dup(STDOUT_FILENO)
    dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    let status: Int
    do {
      status = try body()
    } catch {
      fflush(stdout)
      dup2(saved, STDOUT_FILENO)
      close(saved)
      try? pipe.fileHandleForWriting.close()
      throw error
    }
    fflush(stdout)
    dup2(saved, STDOUT_FILENO)
    close(saved)
    try? pipe.fileHandleForWriting.close()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return (status, String(decoding: data, as: UTF8.self))
  }

  func testWriteFormatsValuesAndKeepsStringQuotes() throws {
    let path = try temporaryPath()
    assertTrue(try call("CSVWrite", [str("%1$s,%2$s"), tuple([int(1), str("b")]), str(path)]))
    XCTAssertEqual(fileText(path), "1,\"b\"\n")
  }

  func testWriteTemplateConversionsAndPadding() throws {
    let path = try temporaryPath()
    assertTrue(
      try call(
        "CSVWrite",
        [
          str("%5s|%-5s|%.2s|%S|%b|%B|%h"),
          tuple([
            int(3), int(4), str("abcdef"), str("ab"), int(1), int(2), str("x"),
          ]),
          str(path),
        ]))
    XCTAssertEqual(fileText(path), "    3|4    |\"a|\"AB\"|true|TRUE|8e4c\n")

    let second = try temporaryPath("second.csv")
    assertTrue(try call("CSVWrite", [str("a%%b%nc%-5%"), tuple([]), str(second)]))
    XCTAssertEqual(fileText(second), "a%b\nc%    \n")

    let third = try temporaryPath("third.csv")
    assertTrue(try call("CSVWrite", [str("%2$s %<s %s"), tuple([int(1), int(2)]), str(third)]))
    XCTAssertEqual(fileText(third), "2 2 1\n")
  }

  func testWriteRelativeWithoutPreviousArgumentFails() throws {
    let path = try temporaryPath()
    assertThrows(
      try call("CSVWrite", [str("%<s"), tuple([int(1)]), str(path)]),
      contains: "Format specifier '%<s'")
  }

  func testWriteRecordWithHeadersDelimiterAndAppend() throws {
    let path = try temporaryPath()
    let first = try record([("b", int(1)), ("a", str("z"))], isNormalized: true)
    assertTrue(
      try call("CSVWriteRecord", [first, str(";"), .boolean(true), str(path)]))
    XCTAssertEqual(fileText(path), "a;b\n\"z\";1\n")

    let second = try record([("b", int(3)), ("a", int(2))], isNormalized: true)
    assertTrue(
      try call("CSVWriteRecord", [second, str(";"), .boolean(false), str(path)]))
    XCTAssertEqual(fileText(path), "a;b\n\"z\";1\n2;3\n")
  }

  func testWriteRecordEmptyRecordWritesTwoBlankLines() throws {
    let path = try temporaryPath()
    let empty = try record([])
    assertTrue(try call("CSVWriteRecord", [empty, str(","), .boolean(true), str(path)]))
    XCTAssertEqual(fileText(path), "\n\n")
  }

  func testReadKeepsTrailingEmptyCellsAndMissingFields() throws {
    let path = try temporaryPath()
    try writeFile("1#\n#2\n##\n", to: path)
    let value = try call("CSVRead", [tuple([str("x"), str("y")]), str("#"), str(path)])
    XCTAssertEqual(
      try formatValue(value),
      "<<[x |-> \"1\", y |-> \"\"], [x |-> \"\", y |-> \"2\"], [x |-> \"\", y |-> \"\"]>>")

    let shortPath = try temporaryPath("short.csv")
    try writeFile("1\n", to: shortPath)
    let short = try call("CSVRead", [tuple([str("x"), str("y")]), str("#"), str(shortPath)])
    guard case .object(let outerObj) = short, outerObj.kind == .function,
      let first = outerObj.asFunction.range.items.first
    else {
      return XCTFail("Expected a sequence")
    }
    guard case .object(let fieldsObj) = first, fieldsObj.kind == .function else {
      return XCTFail("Expected a record")
    }
    XCTAssertEqual(try fieldsObj.asFunction.domain.items.map { try formatValue($0) }, ["\"x\""])
    assertThrows(
      try applyFunction(first, str("y")),
      contains: "Attempted to access nonexistent field 'y' of record")
  }

  func testReadSplitsCRLFCRLFAndFinalLineWithoutNewline() throws {
    let path = try temporaryPath()
    try writeFile("a#1\r\nb#2\rc#3\nd#4", to: path)
    let value = try call("CSVRead", [tuple([str("x"), str("y")]), str("#"), str(path)])
    guard case .object(let outerObj) = value, outerObj.kind == .function else {
      return XCTFail("Expected a sequence")
    }
    XCTAssertEqual(outerObj.asFunction.range.length, 4)
    XCTAssertEqual(
      try formatValue(value),
      "<<[x |-> \"a\", y |-> \"1\"], [x |-> \"b\", y |-> \"2\"], [x |-> \"c\", y |-> \"3\"], [x |-> \"d\", y |-> \"4\"]>>"
    )
  }

  func testReadAndRecordsHandleEmptyAndMissingFiles() throws {
    let missing = try temporaryPath("missing.csv")
    XCTAssertEqual(
      try formatValue(try call("CSVRead", [tuple([str("x"), str("y")]), str("#"), str(missing)])),
      "<<>>")
    guard case .number(let records) = try call("CSVRecords", [str(missing)]) else {
      return XCTFail("Expected an integer")
    }
    XCTAssertEqual(records, 0)

    let empty = try temporaryPath("empty.csv")
    try writeFile("", to: empty)
    XCTAssertEqual(
      try formatValue(try call("CSVRead", [tuple([str("x")]), str("#"), str(empty)])), "<<>>")
    guard case .number(let emptyRecords) = try call("CSVRecords", [str(empty)]) else {
      return XCTFail("Expected an integer")
    }
    XCTAssertEqual(emptyRecords, 0)

    let blank = try temporaryPath("blank.csv")
    try writeFile("\n", to: blank)
    guard case .number(let blankRecords) = try call("CSVRecords", [str(blank)]) else {
      return XCTFail("Expected an integer")
    }
    XCTAssertEqual(blankRecords, 1)
  }

  func testRecordsCountsBlankRowsIncludingTrailingBlankRow() throws {
    let path = try temporaryPath()
    try writeFile("\n\n1#2\n\n", to: path)
    guard case .number(let count) = try call("CSVRecords", [str(path)]) else {
      return XCTFail("Expected an integer")
    }
    XCTAssertEqual(count, 4)
  }

  func testReadSupportsLiteralAndEscapedDelimiters() throws {
    let tabPath = try temporaryPath("tab.csv")
    try writeFile("1\t2\n", to: tabPath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("\t"), str(tabPath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedTabPath = try temporaryPath("escaped-tab.csv")
    try writeFile("1\t2\n", to: escapedTabPath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("\\t"), str(escapedTabPath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let doublePipePath = try temporaryPath("double-pipe.csv")
    try writeFile("1||2\n", to: doublePipePath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("\\|\\|"), str(doublePipePath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedPipePath = try temporaryPath("escaped-pipe.csv")
    try writeFile("1|2\n", to: escapedPipePath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("\\|"), str(escapedPipePath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let escapedDotPath = try temporaryPath("escaped-dot.csv")
    try writeFile("1.2\n", to: escapedDotPath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("\\."), str(escapedDotPath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")

    let literalPath = try temporaryPath("literal.csv")
    try writeFile("1::2\n", to: literalPath)
    XCTAssertEqual(
      try formatValue(
        try call("CSVRead", [tuple([str("x"), str("y")]), str("::"), str(literalPath)])),
      "<<[x |-> \"1\", y |-> \"2\"]>>")
  }

  func testReadRawPipeUsesReferenceAlternationBehavior() throws {
    let path = try temporaryPath()
    try writeFile("1|2\n", to: path)
    XCTAssertEqual(
      try formatValue(try call("CSVRead", [tuple([str("x"), str("y")]), str("|"), str(path)])),
      "<<[x |-> \"1\", y |-> \"|\"]>>")
  }

  func testReadRejectsUnsupportedRegexDelimiterUnlessFileIsEmpty() throws {
    let path = try temporaryPath()
    try writeFile("1\n", to: path)
    assertThrows(
      try call("CSVRead", [tuple([str("x")]), str("a{1}"), str(path)]),
      contains: "CSVRead does not support the regular expression a{1} as a delimiter")

    let missing = try temporaryPath("missing.csv")
    XCTAssertEqual(
      try formatValue(try call("CSVRead", [tuple([str("x")]), str("a{1}"), str(missing)])), "<<>>")
  }

  func testReadValidatesColumnNamesAfterEmptyFileCheck() throws {
    let path = try temporaryPath()
    try writeFile("1#2\n", to: path)
    assertThrows(
      try call("CSVRead", [tuple([int(1)]), str("#"), str(path)]),
      contains:
        "class tlc2.value.impl.IntValue cannot be cast to class tlc2.value.impl.StringValue")
    assertThrows(
      try call("CSVRead", [tuple([str("x"), str("x")]), str("#"), str(path)]),
      contains: "Field name x occurs multiple times in record.")

    let empty = try temporaryPath("empty.csv")
    try writeFile("", to: empty)
    XCTAssertEqual(
      try formatValue(try call("CSVRead", [tuple([str("x"), str("x")]), str("#"), str(empty)])),
      "<<>>")
  }

  func testReadRejectsMalformedUTF8() throws {
    let path = try temporaryPath()
    try Data([0xC3, 0x28]).write(to: URL(fileURLWithPath: path))
    assertThrows(
      try call("CSVRead", [tuple([str("x")]), str("#"), str(path)]),
      contains: "Input length = 1")
    assertThrows(
      try call("CSVRecords", [str(path)]),
      contains: "java.nio.charset.MalformedInputException: Input length = 1")
  }

  func testDirectoryPathsUseJavaFileErrors() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("csv-parity-dir-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let path = directory.path
    assertThrows(
      try call("CSVRead", [tuple([str("x")]), str("#"), str(path)]), contains: "Is a directory")
    assertThrows(
      try call("CSVRecords", [str(path)]),
      contains: "java.io.IOException: Is a directory")
  }

  func testArgumentErrorsMatchModuleAndCastMessages() throws {
    let path = try temporaryPath()
    assertThrows(
      try call("CSVWrite", [str("%s"), int(5), str(path)]),
      contains: "The argument of CSVWrite should be a sequence, but instead it is:\n5")
    assertThrows(
      try call("CSVWriteRecord", [int(5), str(","), .boolean(true), str(path)]),
      contains: "The argument of CSVWriteRecord should be a record, but instead it is:\n5")
    assertThrows(
      try call("CSVRead", [int(5), str("#"), str(path)]),
      contains: "The argument of CSVRead should be a sequence, but instead it is:\n5")
    assertThrows(
      try call("CSVWrite", [str("%s"), tuple([int(1)]), int(5)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try call("CSVWrite", [int(1), tuple([int(1)]), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try call("CSVWriteRecord", [record([]), int(1), .boolean(false), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.StringValue")
    assertThrows(
      try call("CSVWriteRecord", [record([]), str(","), int(1), str(path)]),
      contains: "Cannot cast tlc2.value.impl.IntValue to tlc2.value.impl.BoolValue")
  }

  func testBuiltinOperatorsWrapJavaMethodErrors() throws {
    let path = try temporaryPath()
    guard let builtin = operators["CSVWrite"] else {
      return XCTFail("Missing CSVWrite builtin")
    }
    do {
      _ = try builtin.evaluate(ValueArray([str("%d"), tuple([int(1)]), str(path)]), nil)
      XCTFail("expected error")
    } catch let error as TlaEvaluationError {
      let message = try error.message
      XCTAssertTrue(
        message.contains("tlc2.overrides.CSV.write("), message)
      XCTAssertTrue(message.contains("d != java.lang.String"), message)
    }
    do {
      _ = try builtin.evaluate(ValueArray([str("%s"), int(5), str(path)]), nil)
      XCTFail("expected error")
    } catch let error as TlaEvaluationError {
      XCTAssertEqual(
        try error.message,
        "The argument of CSVWrite should be a sequence, but instead it is:\n5")
    }
  }

  func testBundledCSVModuleRunsThroughReadModuleFallback() throws {
    let path = try temporaryPath()
    let dir = (path as NSString).deletingLastPathComponent
    let source = """
      ---- MODULE CSVLoad ----
      EXTENDS Integers, CSV
      ASSUME CSVWrite("%1$s %2$s", <<7, "ok">>, "\(path)")
      ====
      """
    let specPath = (dir as NSString).appendingPathComponent("CSVLoad.tla")
    let cfgPath = (dir as NSString).appendingPathComponent("CSVLoad.cfg")
    try source.write(toFile: specPath, atomically: true, encoding: .utf8)
    try "".write(toFile: cfgPath, atomically: true, encoding: .utf8)
    let modulesDir = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("modules").path
    let java = JavaProperties(
      systemProperties: OrderedMap(), libraries: [dir, modulesDir],
      overriddenModules: OrderedSet(["CSV"]))
    let (result, output) = try captureStdout {
      try checkSpecs(["-config", cfgPath, specPath], java)
    }
    XCTAssertEqual(result, 0, output)
    XCTAssertEqual(fileText(path), "7 \"ok\"\n")
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: (modulesDir as NSString).appendingPathComponent("Functions.tla")))
    XCTAssertTrue(
      FileManager.default.fileExists(
        atPath: (modulesDir as NSString).appendingPathComponent("SequencesExt.tla")))
  }

  func testWriteFormattingErrorsMatchJavaFormat() throws {
    let path = try temporaryPath()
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
        try call("CSVWrite", [str(template), tuple(arguments), str(path)]),
        contains: expected)
    }
  }
}
