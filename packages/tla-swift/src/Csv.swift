/// tla-ts src/csv.ts

private let value = "tlc2.value.impl.Value"
private let stringValue = "tlc2.value.impl.StringValue"

/// The alternatives of the regular expression that a delimiter stands for, each a literal text.
private typealias DelimiterPattern = [[Unicode.Scalar]]

private let patternCharacters = Set("\\[](){}*+?^$.|".unicodeScalars)

private func createDelimiterPattern(_ delimiter: String) throws -> DelimiterPattern {
  let characters = Array(delimiter.unicodeScalars)
  var pattern: DelimiterPattern = [[]]
  var index = 0
  while index < characters.count {
    var character = characters[index]
    index += 1
    if character == "|" {
      pattern.append([])
      continue
    }
    if character == "\\", index < characters.count {
      character = characters[index]
      index += 1
      if character == "t" {
        character = "\t"
      } else if ("a"..."z").contains(character) || ("A"..."Z").contains(character)
        || ("0"..."9").contains(character)
      {
        throw createDelimiterError(delimiter)
      }
    } else if patternCharacters.contains(character) {
      throw createDelimiterError(delimiter)
    }
    pattern[pattern.count - 1].append(character)
  }
  return pattern
}

private func createDelimiterError(_ delimiter: String) -> TlaUnsupportedError {
  TlaUnsupportedError(
    "CSVRead does not support the regular expression \(delimiter) as a delimiter")
}

private func splitLine(_ line: [UInt16], _ pattern: DelimiterPattern) -> [String] {
  let characters = Array(String(decoding: line, as: UTF16.self).unicodeScalars)
  func getText(_ start: Int, _ end: Int) -> String {
    var text = String.UnicodeScalarView()
    text.append(contentsOf: characters[start..<end])
    return String(text)
  }
  var cells: [String] = []
  var position = 0
  var index = 0
  while index <= characters.count {
    guard let match = pattern.first(where: { characters[index...].starts(with: $0) }) else {
      index += 1
      continue
    }
    if index != 0 || !match.isEmpty {
      cells.append(getText(position, index))
      position = index + match.count
    }
    index += max(match.count, 1)
  }
  cells.append(getText(position, characters.count))
  return cells
}

private func readLines(
  _ files: FileSystem, _ path: String,
  _ createError: @escaping (String, String) -> TlaEvaluationError
) throws -> [[UInt16]] {
  let bytes: [UInt8]?
  do {
    bytes = try files.readFile.flatMap { try $0(path) }
  } catch let error as TlaFileError {
    throw error.code == "EISDIR"
      ? createError("java.io.IOException", error.reason)
      : TlaEvaluationError(getNioMessage(error))
  }
  guard let bytes else { return [] }
  let text = try decodeJavaUtf8(bytes) { _ in
    createError("java.nio.charset.MalformedInputException", "Input length = 1")
  }
  var lines = splitLines(text)
  if lines.last == [] { lines.removeLast() }
  return lines
}

private func appendLine(_ files: FileSystem, _ path: String, _ line: String) throws {
  do {
    try files.appendFile?(path, "\(line)\n")
  } catch let error as TlaFileError {
    throw TlaEvaluationError(getNioMessage(error))
  }
}

private func createArgumentError(
  _ name: String, _ expected: String, _ value: Value
) throws -> TlaModuleError {
  TlaModuleError(
    "The argument of \(name) should be a \(expected), but instead it is:\n\(prettyPrint(try formatValue(value)))"
  )
}

private func getElements(_ value: Value, _ name: String) throws -> ValueArray {
  guard let elements = try getSequenceElements(value) else {
    throw try createArgumentError(name, "sequence", value)
  }
  return elements
}

private func getColumnNames(_ columns: ValueArray) throws -> [TlaString] {
  var names: [TlaString] = []
  for column in columns {
    guard case .string(let name) = column else {
      throw createValueCastError(column, "StringValue")
    }
    names.append(name)
  }
  for (index, name) in names.enumerated() where names[..<index].contains(name) {
    throw TlaEvaluationError("Field name \(name.text) occurs multiple times in record.")
  }
  return names
}

private func csvWriteRecord(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getPath(try getValue(args, 3, "CSVWriteRecord"))
  let hasHeaders = try getFlag(try getValue(args, 2, "CSVWriteRecord"))
  let delimiter = try getPath(try getValue(args, 1, "CSVWriteRecord"))
  let written = try getValue(args, 0, "CSVWriteRecord")
  guard let record = try toRecord(written) else {
    throw try createArgumentError("CSVWriteRecord", "record", written)
  }
  try normalizeDeeply(.object(record))
  let pairs = getPrintedPairs(record)
  if hasHeaders {
    try appendLine(
      files, path, try pairs.map { try getPath($0.0) }.joined(separator: delimiter))
  }
  try appendLine(
    files, path, try pairs.map { try formatValue($0.1) }.joined(separator: delimiter))
  return .boolean(true)
}

private func csvWrite(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getPath(try getValue(args, 2, "CSVWrite"))
  let parameter = try getValue(args, 1, "CSVWrite")
  let template = try getPath(try getValue(args, 0, "CSVWrite"))
  let elements = try getElements(parameter, "CSVWrite")
  for element in elements {
    try normalizeDeeply(element)
  }
  let texts = try elements.items.map { Array(try formatValue($0).utf16) }
  let line = try formatJavaText(Array(template.utf16), texts)
  try appendLine(files, path, String(decoding: line, as: UTF16.self))
  return .boolean(true)
}

private func csvRead(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getPath(try getValue(args, 2, "CSVRead"))
  let delimiter = try getPath(try getValue(args, 1, "CSVRead"))
  let columns = try getElements(try getValue(args, 0, "CSVRead"), "CSVRead")
  let lines = try readLines(files, path) { _, message in TlaEvaluationError(message) }
  if lines.isEmpty { return .object(createTuple(ValueArray())) }
  let names = try getColumnNames(columns)
  let pattern = try createDelimiterPattern(delimiter)
  let rows = ValueArray()
  for line in lines {
    // Deviation from TLC: Java's split drops the empty cells that end a row, and TLC crashes when it reads a missing cell, where tla-ts keeps "" for an empty cell and leaves out the field of a missing one.
    let cells = splitLine(line, pattern).prefix(names.count)
    let fields: [(TlaString, Value)] = try cells.enumerated().map { index, cell in
      (names[index], .string(rankString(TlaString.get(cell))))
    }
    rows.push(.object(try createTlcRecord(fields)))
  }
  return .object(createTuple(rows))
}

private func csvRecords(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let lines = try readLines(
    files, try getPath(try getValue(args, 0, "CSVRecords"))
  ) { javaClass, message in TlaEvaluationError("\(javaClass): \(message)") }
  return .number(lines.count)
}

func createCsvOperators(_ files: FileSystem) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("CSVWriteRecord", 4) { args in try csvWriteRecord(files, args) },
      "public static \(value) tlc2.overrides.CSV.writeRecord(\(value),\(stringValue),tlc2.value.impl.BoolValue,\(stringValue)) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("CSVWrite", 3) { args in try csvWrite(files, args) },
      "public static \(value) tlc2.overrides.CSV.write(\(stringValue),\(value),\(stringValue)) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("CSVRead", 3) { args in try csvRead(files, args) },
      "public static \(value) tlc2.overrides.CSV.read(\(value),\(stringValue),\(stringValue)) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("CSVRecords", 1) { args in try csvRecords(files, args) },
      "public static \(value) tlc2.overrides.CSV.records(\(stringValue)) throws java.io.IOException"
    ),
  ]
}
