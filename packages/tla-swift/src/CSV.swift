import Foundation

/// The CommunityModules CSV operators, matching the reference implementation's quoting,
/// separators, line splitting and error messages.
enum CSV {
  private static let signatures: [String: String] = [
    "CSVWriteRecord":
      "public static tlc2.value.impl.Value tlc2.overrides.CSV.writeRecord(tlc2.value.impl.Value,tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue,tlc2.value.impl.StringValue) throws java.io.IOException",
    "CSVWrite":
      "public static tlc2.value.impl.Value tlc2.overrides.CSV.write(tlc2.value.impl.StringValue,tlc2.value.impl.Value,tlc2.value.impl.StringValue) throws java.io.IOException",
    "CSVRead":
      "public static tlc2.value.impl.Value tlc2.overrides.CSV.read(tlc2.value.impl.Value,tlc2.value.impl.StringValue,tlc2.value.impl.StringValue) throws java.io.IOException",
    "CSVRecords":
      "public static tlc2.value.impl.Value tlc2.overrides.CSV.records(tlc2.value.impl.StringValue) throws java.io.IOException",
  ]

  static let operators: [String: Builtin] = [
    "CSVWriteRecord": overriding("CSVWriteRecord") { try writeRecord($0) },
    "CSVWrite": overriding("CSVWrite") { try write($0) },
    "CSVRead": overriding("CSVRead") { try read($0) },
    "CSVRecords": overriding("CSVRecords") { try records($0) },
  ]

  static func attach(to module: Module) {
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let builtin = operators[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }

  private static func overriding(_ name: String, _ run: @escaping Builtin) -> Builtin {
    let signature = signatures[name]!
    return { arguments in
      do {
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  static func writeRecord(_ arguments: [Value]) throws -> Value {
    try writeRecord(BuiltinArguments(arguments))
  }

  static func writeRecord(_ arguments: BuiltinArguments) throws -> Value {
    let path = try stringArgument(arguments[3])
    let headers = try boolArgument(arguments[2])
    let delimiter = try stringArgument(arguments[1])
    let value = arguments[0]
    guard let record = try value.toRecord() else {
      throw argumentError("CSVWriteRecord", "record", value)
    }
    try Value.record(record).normalizeDeeply()
    if headers {
      try appendLine(
        to: path, record.names.map(\.text).joined(separator: delimiter))
    }
    try appendLine(
      to: path, record.values.map(\.description).joined(separator: delimiter))
    return .bool(true)
  }

  static func write(_ arguments: [Value]) throws -> Value {
    try write(BuiltinArguments(arguments))
  }

  static func write(_ arguments: BuiltinArguments) throws -> Value {
    let path = try stringArgument(arguments[2])
    let parameter = arguments[1]
    let template = try stringArgument(arguments[0])
    let elements = try sequenceElements(parameter, name: "CSVWrite")
    for element in elements { try element.normalizeDeeply() }
    let line = try formatJavaText(template, elements.map(\.description))
    try appendLine(to: path, line)
    return .bool(true)
  }

  static func read(_ arguments: [Value]) throws -> Value {
    try read(BuiltinArguments(arguments))
  }

  static func read(_ arguments: BuiltinArguments) throws -> Value {
    let path = try stringArgument(arguments[2])
    let delimiter = try stringArgument(arguments[1])
    let columns = try sequenceElements(arguments[0], name: "CSVRead")
    let lines = try readLines(path: path, recordsStyle: false)
    if lines.isEmpty { return .emptyTuple }
    let names = try columnNames(columns)
    let alternatives = try delimiterAlternatives(delimiter)
    let fields = names.map { InternedString.get($0) }
    var records: [Value] = []
    for line in lines {
      let cells = splitLine(line, alternatives: alternatives).prefix(names.count)
      var namesSlice: [InternedString] = []
      var values: [Value] = []
      for (index, cell) in cells.enumerated() {
        namesSlice.append(fields[index])
        values.append(.string(InternedString.get(cell)))
      }
      records.append(.record(RecordValue(names: namesSlice, values: values, isNormalized: false)))
    }
    return .tuple(TupleValue(records))
  }

  static func records(_ arguments: [Value]) throws -> Value {
    try records(BuiltinArguments(arguments))
  }

  static func records(_ arguments: BuiltinArguments) throws -> Value {
    let path = try stringArgument(arguments[0])
    let lines = try readLines(path: path, recordsStyle: true)
    guard let count = Int32(exactly: lines.count) else {
      throw EvaluationError.module(Code.moduleOverflow, String(lines.count))
    }
    return .integer(count)
  }

  private static func stringArgument(_ value: Value) throws -> String {
    guard case .string(let string) = value else {
      throw EvaluationError(
        "Cannot cast \(value.javaClassName) to tlc2.value.impl.StringValue")
    }
    return string.text
  }

  private static func boolArgument(_ value: Value) throws -> Bool {
    guard case .bool(let flag) = value else {
      throw EvaluationError("Cannot cast \(value.javaClassName) to tlc2.value.impl.BoolValue")
    }
    return flag
  }

  private static func sequenceElements(_ value: Value, name: String) throws -> [Value] {
    guard let tuple = try value.toTuple() else {
      throw argumentError(name, "sequence", value)
    }
    return tuple.elements
  }

  private static func argumentError(_ name: String, _ expected: String, _ value: Value)
    -> EvaluationError
  {
    EvaluationError(
      Code.moduleOneArgumentError, [name, expected, value.printed], isFromModule: true)
  }

  private static func columnNames(_ columns: [Value]) throws -> [String] {
    var names: [String] = []
    for column in columns {
      guard case .string(let name) = column else {
        throw EvaluationError(
          "class \(column.javaClassName) cannot be cast to class tlc2.value.impl.StringValue (\(column.javaClassName) and tlc2.value.impl.StringValue are in unnamed module of loader 'app')"
        )
      }
      names.append(name.text)
    }
    var seen = Set<String>()
    for name in names {
      if !seen.insert(name).inserted {
        throw EvaluationError("Field name \(name) occurs multiple times in record.")
      }
    }
    return names
  }

  private static func readLines(path: String, recordsStyle: Bool) throws -> [String] {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
      return []
    }
    if isDirectory.boolValue {
      throw EvaluationError(
        recordsStyle ? "java.io.IOException: Is a directory" : "Is a directory")
    }
    let data: Data
    do {
      data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
      throw EvaluationError(fileErrorMessage(path: path, error: error))
    }
    guard String(data: data, encoding: .utf8) != nil else {
      throw EvaluationError(
        recordsStyle
          ? "java.nio.charset.MalformedInputException: Input length = 1"
          : "Input length = 1")
    }
    let bytes = Array(data)
    var lines: [String] = []
    var start = 0
    var index = 0
    while index < bytes.count {
      if bytes[index] == 13 {
        lines.append(String(decoding: bytes[start..<index], as: UTF8.self))
        index += index + 1 < bytes.count && bytes[index + 1] == 10 ? 2 : 1
        start = index
      } else if bytes[index] == 10 {
        lines.append(String(decoding: bytes[start..<index], as: UTF8.self))
        index += 1
        start = index
      } else {
        index += 1
      }
    }
    lines.append(String(decoding: bytes[start..<bytes.count], as: UTF8.self))
    if lines.last == "" { lines.removeLast() }
    return lines
  }

  private static func appendLine(to path: String, _ line: String) throws {
    var isDirectory: ObjCBool = false
    if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
      isDirectory.boolValue
    {
      throw EvaluationError("\(path): Is a directory")
    }
    if !FileManager.default.fileExists(atPath: path) {
      guard FileManager.default.createFile(atPath: path, contents: nil) else {
        throw EvaluationError(path)
      }
    }
    do {
      let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
      defer { try? handle.close() }
      _ = try handle.seekToEnd()
      try handle.write(contentsOf: Data((line + "\n").utf8))
    } catch {
      throw EvaluationError(fileErrorMessage(path: path, error: error))
    }
  }

  private static func fileErrorMessage(path: String, error: Error) -> String {
    let failure = error as NSError
    if failure.domain == NSPOSIXErrorDomain && failure.code == 13 { return path }
    return "\(path): \(failure.localizedDescription)"
  }

  private static func delimiterAlternatives(_ delimiter: String) throws -> [[Unicode.Scalar]] {
    let excluded: Set<UInt32> = Set("\\[](){}*+?^$.|".unicodeScalars.map(\.value))
    let scalars = Array(delimiter.unicodeScalars)
    var alternatives: [[Unicode.Scalar]] = [[]]
    var index = 0
    while index < scalars.count {
      let scalar = scalars[index]
      if scalar.value == 92 {
        guard index + 1 < scalars.count else { throw unsupportedDelimiter(delimiter) }
        let next = scalars[index + 1]
        if next.value == 116 {
          let tab: Unicode.Scalar = "\t"
          alternatives[alternatives.count - 1].append(tab)
          index += 2
        } else if isASCIIAlphanumeric(next) {
          throw unsupportedDelimiter(delimiter)
        } else {
          alternatives[alternatives.count - 1].append(next)
          index += 2
        }
      } else if scalar.value == 124 {
        alternatives.append([])
        index += 1
      } else if excluded.contains(scalar.value) {
        throw unsupportedDelimiter(delimiter)
      } else {
        alternatives[alternatives.count - 1].append(scalar)
        index += 1
      }
    }
    return alternatives
  }

  private static func unsupportedDelimiter(_ delimiter: String) -> EvaluationError {
    EvaluationError(
      "CSVRead does not support the regular expression \(delimiter) as a delimiter")
  }

  private static func isASCIIAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
    let value = scalar.value
    return (value >= 48 && value <= 57) || (value >= 65 && value <= 90)
      || (value >= 97 && value <= 122)
  }

  private static func splitLine(_ line: String, alternatives: [[Unicode.Scalar]]) -> [String] {
    let scalars = Array(line.unicodeScalars)
    var cells: [String] = []
    var position = 0
    var searchIndex = 0
    while searchIndex <= scalars.count {
      guard let match = firstMatch(in: scalars, from: searchIndex, alternatives: alternatives)
      else { break }
      let (matchIndex, length) = match
      if matchIndex == 0 && length == 0 {
        if searchIndex >= scalars.count { break }
        searchIndex = 1
        continue
      }
      cells.append(scalarString(scalars[position..<matchIndex]))
      position = matchIndex + length
      if length == 0 {
        if matchIndex >= scalars.count { break }
        searchIndex = matchIndex + 1
      } else {
        searchIndex = matchIndex + length
      }
    }
    cells.append(scalarString(scalars[position..<scalars.count]))
    return cells
  }

  private static func firstMatch(
    in scalars: [Unicode.Scalar], from start: Int, alternatives: [[Unicode.Scalar]]
  ) -> (Int, Int)? {
    var position = start
    while position <= scalars.count {
      for alternative in alternatives {
        let end = position + alternative.count
        if end <= scalars.count, scalars[position..<end].elementsEqual(alternative) {
          return (position, alternative.count)
        }
      }
      position += 1
    }
    return nil
  }

  private static func scalarString(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars)
    return String(view)
  }

  private static func scalarString(_ scalars: [Unicode.Scalar]) -> String {
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars)
    return String(view)
  }

  private struct FormatSpecifier {
    let text: String
    let index: Int?
    let isRelative: Bool
    let flags: String
    let width: Int?
    let precision: Int?
    let conversion: String
    let isDate: Bool
    let isUpperCase: Bool
  }

  private enum FormatPart {
    case literal(String)
    case specifier(FormatSpecifier)
  }

  private static let conversions = "bBhHsScCdoxXeEfgGaA%n"
  private static let dateConversions = "HIklMNLQpsSTzZaAbBCdehjmyYrRcDF"
  private static let flagOrder = "-#+ 0,(<"
  private static let rejectedNumberFlags: [String: String] = [
    "d": "#", "o": ",", "x": ",", "e": ",", "g": "#", "a": ",(",
  ]

  private static func formatJavaText(_ template: String, _ arguments: [String]) throws -> String {
    var result = ""
    var ordinary = 0
    var last: Int?
    for part in try parseTemplate(template) {
      switch part {
      case .literal(let text):
        result += text
      case .specifier(let specifier):
        if specifier.conversion == "n" && !specifier.isDate {
          result += "\n"
          continue
        }
        if specifier.conversion == "%" {
          result += justify(specifier, "%")
          continue
        }
        if specifier.isRelative {
          // `last` is kept from the previous argument.
        } else if let index = specifier.index {
          last = index - 1
        } else {
          last = ordinary
          ordinary += 1
        }
        guard let selected = last, selected >= 0, selected < arguments.count else {
          throw EvaluationError("Format specifier '\(specifier.text)'")
        }
        let converted = try convertText(specifier, arguments[selected])
        let sliced = sliceText(converted, precision: specifier.precision)
        let text = specifier.isUpperCase ? sliced.uppercased() : sliced
        result += justify(specifier, text)
      }
    }
    return result
  }

  private static func parseTemplate(_ template: String) throws -> [FormatPart] {
    let scalars = Array(template.unicodeScalars)
    var parts: [FormatPart] = []
    var position = 0
    while position < scalars.count {
      var start = position
      while start < scalars.count && scalars[start].value != 37 { start += 1 }
      if start >= scalars.count {
        parts.append(.literal(scalarString(scalars[position..<scalars.count])))
        break
      }
      if start > position {
        parts.append(.literal(scalarString(scalars[position..<start])))
      }
      let (specifier, next) = try parseSpecifier(scalars, at: start)
      parts.append(.specifier(specifier))
      position = next
    }
    return parts
  }

  private static func parseSpecifier(_ scalars: [Unicode.Scalar], at start: Int) throws
    -> (FormatSpecifier, Int)
  {
    let count = scalars.count
    var index = start + 1
    var indexDigits: [Unicode.Scalar]?
    var scan = index
    while scan < count && isASCIIDigit(scalars[scan]) { scan += 1 }
    if scan > index && scan < count && scalars[scan].value == 36 {
      indexDigits = Array(scalars[index..<scan])
      index = scan + 1
    }
    var written = ""
    while index < count, let flag = asciiCharacter(scalars[index]), flagOrder.contains(flag) {
      written.append(flag)
      index += 1
    }
    let widthStart = index
    while index < count && isASCIIDigit(scalars[index]) { index += 1 }
    let widthDigits = widthStart < index ? Array(scalars[widthStart..<index]) : nil
    var precisionDigits: [Unicode.Scalar]?
    if index + 1 < count && scalars[index].value == 46 && isASCIIDigit(scalars[index + 1]) {
      index += 1
      let precisionStart = index
      while index < count && isASCIIDigit(scalars[index]) { index += 1 }
      precisionDigits = Array(scalars[precisionStart..<index])
    }
    var dateCharacter: Unicode.Scalar?
    if index < count && (scalars[index].value == 116 || scalars[index].value == 84) {
      dateCharacter = scalars[index]
      index += 1
    }
    var conversionCharacter: Unicode.Scalar?
    if index < count && isASCIILetterOrPercent(scalars[index]) {
      conversionCharacter = scalars[index]
      index += 1
    }
    guard let conversionCharacter else {
      let next = start + 1 < count ? scalarString([scalars[start + 1]]) : "%"
      throw EvaluationError("Conversion = '\(next)'")
    }
    let parsedIndex = try parseIndex(indexDigits, flags: written)
    var seen = Set<Unicode.Scalar>()
    for scalar in written.unicodeScalars {
      if !seen.insert(scalar).inserted {
        throw EvaluationError("Flags = '\(scalarString([scalar]))'")
      }
    }
    let flags = flagOrder.filter { written.contains($0) }
    let width = try parseFormatNumber(widthDigits)
    let precision = try parseFormatNumber(precisionDigits)
    let isDate = dateCharacter != nil
    let writtenConversion = scalarString([conversionCharacter])
    if !isDate && !conversions.contains(writtenConversion) {
      throw EvaluationError("Conversion = '\(writtenConversion)'")
    }
    let conversion = isDate ? writtenConversion : writtenConversion.lowercased()
    let text =
      "%" + flags
      + (parsedIndex.index != nil && conversionCharacter.value != 37
        ? "\(parsedIndex.index!)$" : "")
      + (width.map { String($0) } ?? "")
      + (precision.map { ".\($0)" } ?? "")
      + (dateCharacter.map { scalarString([$0]) } ?? "")
      + writtenConversion
    let specifier = FormatSpecifier(
      text: text, index: parsedIndex.index, isRelative: parsedIndex.isRelative,
      flags: flags, width: width, precision: precision, conversion: conversion,
      isDate: isDate, isUpperCase: conversion != writtenConversion)
    try checkSpecifier(specifier)
    return (specifier, index)
  }

  private static func parseIndex(_ digits: [Unicode.Scalar]?, flags: String) throws
    -> (index: Int?, isRelative: Bool)
  {
    let isRelative = flags.contains("<")
    guard let digits else { return (nil, isRelative) }
    guard let value = parseASCIIInt(digits) else {
      throw EvaluationError("Format argument index: (not representable as int)")
    }
    if value == 0 { throw EvaluationError("Illegal format argument index = 0") }
    if isRelative { return (nil, true) }
    return (value, false)
  }

  private static func parseFormatNumber(_ digits: [Unicode.Scalar]?) throws -> Int? {
    guard let digits else { return nil }
    guard let value = parseASCIIInt(digits) else { throw EvaluationError("-2147483648") }
    return value
  }

  private static func parseASCIIInt(_ scalars: [Unicode.Scalar]) -> Int? {
    guard !scalars.isEmpty else { return nil }
    var result = 0
    for scalar in scalars {
      guard scalar.value >= 48 && scalar.value <= 57 else { return nil }
      result = result * 10 + Int(scalar.value - 48)
      if result > Int(Int32.max) { return nil }
    }
    return result
  }

  private static func checkFlags(_ specifier: FormatSpecifier, rejected: String) throws {
    let found = specifier.flags.filter { rejected.contains($0) }
    if !found.isEmpty {
      throw EvaluationError("Conversion = \(specifier.conversion), Flags = \(found)")
    }
  }

  private static func checkWidth(_ specifier: FormatSpecifier, paddingFlags: String) throws {
    let isPadded = paddingFlags.contains { specifier.flags.contains($0) }
    if isPadded && specifier.width == nil {
      throw EvaluationError(specifier.text)
    }
  }

  private static func checkPrecision(_ specifier: FormatSpecifier) throws {
    if let precision = specifier.precision {
      throw EvaluationError(String(precision))
    }
  }

  private static func flagsError(_ specifier: FormatSpecifier) -> EvaluationError {
    var flags = specifier.flags
    if specifier.isUpperCase {
      if flags.hasPrefix("-") {
        flags = "-^" + flags.dropFirst()
      } else {
        flags = "^" + flags
      }
    }
    return EvaluationError("Flags = '\(flags)'")
  }

  private static func checkSpecifier(_ specifier: FormatSpecifier) throws {
    let conversion = specifier.conversion
    let flags = specifier.flags
    if specifier.isDate {
      try checkPrecision(specifier)
      if !dateConversions.contains(conversion) {
        throw EvaluationError("Conversion = 't\(conversion)'")
      }
      try checkFlags(specifier, rejected: "#+ 0,(")
      try checkWidth(specifier, paddingFlags: "-")
      return
    }
    if "bhs".contains(conversion) {
      if conversion != "s" { try checkFlags(specifier, rejected: "#") }
      try checkWidth(specifier, paddingFlags: "-")
      try checkFlags(specifier, rejected: "+ 0,(")
      return
    }
    if conversion == "c" {
      try checkPrecision(specifier)
      try checkFlags(specifier, rejected: "#+ 0,(")
      try checkWidth(specifier, paddingFlags: "-")
      return
    }
    if conversion == "%" {
      try checkPrecision(specifier)
      if !flags.isEmpty && flags != "-" { throw flagsError(specifier) }
      try checkWidth(specifier, paddingFlags: "-")
      return
    }
    if conversion == "n" {
      try checkPrecision(specifier)
      if let width = specifier.width { throw EvaluationError(String(width)) }
      if !flags.isEmpty { throw flagsError(specifier) }
      return
    }
    try checkWidth(specifier, paddingFlags: "-0")
    if (flags.contains("+") && flags.contains(" ")) || (flags.contains("-") && flags.contains("0"))
    {
      throw flagsError(specifier)
    }
    if "dox".contains(conversion) { try checkPrecision(specifier) }
    try checkFlags(specifier, rejected: rejectedNumberFlags[conversion] ?? "")
  }

  private static func convertText(_ specifier: FormatSpecifier, _ text: String) throws -> String {
    if !specifier.isDate {
      if specifier.conversion == "b" { return "true" }
      if specifier.conversion == "h" {
        return String(UInt32(bitPattern: javaHashCode(text)), radix: 16)
      }
      if specifier.conversion == "s" {
        try checkFlags(specifier, rejected: "#")
        return text
      }
    }
    throw EvaluationError("\(specifier.conversion) != java.lang.String")
  }

  private static func javaHashCode(_ text: String) -> Int32 {
    var hash: Int32 = 0
    for unit in text.utf16 {
      hash = hash &* 31 &+ Int32(truncatingIfNeeded: unit)
    }
    return hash
  }

  private static func justify(_ specifier: FormatSpecifier, _ text: String) -> String {
    let width = specifier.width ?? 0
    let length = text.utf16.count
    if length >= width { return text }
    let padding = String(repeating: " ", count: width - length)
    return specifier.flags.contains("-") ? text + padding : padding + text
  }

  private static func sliceText(_ text: String, precision: Int?) -> String {
    guard let precision else { return text }
    if precision <= 0 { return "" }
    return String(decoding: Array(text.utf16.prefix(precision)), as: UTF16.self)
  }

  private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
    scalar.value >= 48 && scalar.value <= 57
  }

  private static func isASCIILetterOrPercent(_ scalar: Unicode.Scalar) -> Bool {
    let value = scalar.value
    return (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || value == 37
  }

  private static func asciiCharacter(_ scalar: Unicode.Scalar) -> Character? {
    guard scalar.value >= 32 && scalar.value <= 126 else { return nil }
    return Character(scalar)
  }
}
