import Foundation

/// The Json standard module: the CommunityModules Json overrides, which serialize TLA+ values to
/// JSON and deserialize Gson-style JSON documents back into TLA+ values.
enum JSON {
  // MARK: - Encoding

  /// ToJson: records become objects, tuples and sets become arrays, and scalars become primitives.
  static func toJSON(_ value: Value) throws -> String {
    try encodeNode(value)
  }

  /// ToJsonArray: only tuples, sequence functions and enumerable sets can be encoded.
  static func toJSONArray(_ value: Value) throws -> String {
    try encodeArrayNode(value)
  }

  /// ToJsonObject: records, tuples (zero-based keys) and functions can be encoded as objects.
  static func toJSONObject(_ value: Value) throws -> String {
    try encodeObjectNode(value)
  }

  /// ndJsonSerialize: every element of a sequence becomes one JSON line.
  static func ndJSON(_ value: Value) throws -> String {
    guard let elements = try sequenceElements(value) else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", "ndJsonSerialize", "sequence", value.printed)
    }
    var text = ""
    for element in elements { text += (try encodeNode(element)) + "\n" }
    return text
  }

  // MARK: - Decoding

  /// JsonDeserialize: a Gson document becomes a TLA+ value. JSON null is rejected.
  static func fromJSON(_ text: String) throws -> Value {
    var reader = JSONReader(text)
    let element = try reader.read()
    return try value(from: element)
  }

  /// ndJsonDeserialize: blank lines are ignored and every other line is a JSON document.
  static func fromJSONLines(_ text: String) throws -> Value {
    var values: [Value] = []
    for line in lines(text) {
      let trimmed = trimJava(line)
      if !trimmed.isEmpty { values.append(try fromJSON(trimmed)) }
    }
    return .tuple(TupleValue(values))
  }

  // MARK: - Files

  /// JsonSerialize: writes one value to a file, creating missing parent directories.
  static func serialize(_ path: String, _ value: Value) throws -> Value {
    let isSequence = try value.toTuple() != nil
    if !isSequence, try value.toRecord() == nil {
      throw EvaluationError.module(
        Code.moduleArgumentError, "second", "JsonSerialize", "sequence or record", value.printed)
    }
    let text = try encodeNode(value)
    try write(text, to: path)
    return .bool(true)
  }

  /// ndJsonSerialize: writes one JSON line per sequence element.
  static func serializeLines(_ path: String, _ value: Value) throws -> Value {
    let text = try ndJSON(value)
    try write(text, to: path)
    return .bool(true)
  }

  /// JsonDeserialize: reads a JSON document from a file.
  static func deserialize(_ path: String) throws -> Value {
    try fromJSON(try readText(path))
  }

  /// ndJsonDeserialize: reads newline-delimited JSON values from a file.
  static func deserializeLines(_ path: String) throws -> Value {
    try fromJSONLines(try readText(path))
  }

  private static let openOptions: Set<String> = [
    "READ", "WRITE", "APPEND", "TRUNCATE_EXISTING", "CREATE", "CREATE_NEW",
    "DELETE_ON_CLOSE", "SPARSE", "SYNC", "DSYNC",
  ]

  private static let utf8Names: Set<String> = ["utf-8", "utf8", "unicode-1-1-utf-8"]
  private static let standardCharsets: Set<String> = [
    "us-ascii", "iso-8859-1", "utf-16", "utf-16be", "utf-16le",
  ]

  private static let textSerializeSignature =
    "public static synchronized tlc2.value.impl.Value tlc2.module.Json.textSerialize(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"

  private static func argumentError(
    _ position: String, _ name: String, _ expected: String, _ value: Value
  ) -> EvaluationError {
    EvaluationError.module(Code.moduleArgumentError, position, name, expected, value.printed)
  }

  private static func castError(_ value: Value, _ type: String) -> EvaluationError {
    let actual = value.javaClassName
    let expected = "tlc2.value.impl.\(type)"
    return EvaluationError(
      "class \(actual) cannot be cast to class \(expected) (\(actual) and \(expected) are in unnamed module of loader 'app')")
  }

  private static func recordValue(_ options: RecordValue, _ name: String) throws -> Value {
    guard let index = options.names.firstIndex(where: { $0.text == name }) else {
      let printed = try Value.record(options).checkedPrinted()
      throw EvaluationError(
        "Attempted to access nonexistent field '\(name)' of record\n\(printed)")
    }
    return options.values[index]
  }

  private static func stringOption(_ options: RecordValue, _ name: String) throws -> String {
    let value = try recordValue(options, name)
    guard case .string(let string) = value else { throw castError(value, "StringValue") }
    return string.text
  }

  private static func checkCharset(_ charset: String, _ name: String) throws {
    let lower = charset.lowercased()
    if utf8Names.contains(lower) { return }
    if standardCharsets.contains(lower) {
      throw EvaluationError("IOUtils!\(name) does not support the charset \(charset)")
    }
    let isValid = charset.first?.isLetter == true || charset.first?.isNumber == true
    if isValid {
      for scalar in charset.unicodeScalars {
        if !(scalar.properties.isAlphabetic || scalar.value >= 48 && scalar.value <= 57
          || "_:.+-".unicodeScalars.contains(scalar))
        {
          throw EvaluationError("java.nio.charset.IllegalCharsetNameException: \(charset)")
        }
      }
      throw EvaluationError("java.nio.charset.UnsupportedCharsetException: \(charset)")
    }
    throw EvaluationError("java.nio.charset.IllegalCharsetNameException: \(charset)")
  }

  private static func openTextWriter(_ path: String, _ names: [String]) throws -> (Data) throws -> Void {
    if let unknown = names.first(where: { !openOptions.contains($0) }) {
      throw EvaluationError(
        "java.lang.IllegalArgumentException: No enum constant java.nio.file.StandardOpenOption.\(unknown)")
    }
    if names.contains("READ") {
      throw EvaluationError("java.lang.IllegalArgumentException: READ not allowed")
    }
    let options = Set(names.isEmpty ? ["CREATE", "TRUNCATE_EXISTING"] : names)
    if options.contains("APPEND") && options.contains("TRUNCATE_EXISTING") {
      throw EvaluationError(
        "java.lang.IllegalArgumentException: APPEND + TRUNCATE_EXISTING not allowed")
    }
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
    let parent = (path as NSString).deletingLastPathComponent
    if exists && isDirectory.boolValue {
      throw EvaluationError("java.nio.file.FileSystemException: \(path): Is a directory")
    }
    if !parent.isEmpty {
      var parentIsDirectory: ObjCBool = false
      if !FileManager.default.fileExists(atPath: parent, isDirectory: &parentIsDirectory) {
        throw EvaluationError("java.nio.file.NoSuchFileException: \(path)")
      }
      if !parentIsDirectory.boolValue {
        throw EvaluationError(
          "java.nio.file.FileSystemException: \(path): Not a directory")
      }
    }
    let existing = exists ? FileManager.default.contents(atPath: path) : nil
    if existing == nil && !options.contains("CREATE") && !options.contains("CREATE_NEW") {
      throw EvaluationError("java.nio.file.NoSuchFileException: \(path)")
    }
    if existing != nil && options.contains("CREATE_NEW") {
      throw EvaluationError("java.nio.file.FileAlreadyExistsException: \(path)")
    }
    let kept = existing == nil || options.contains("TRUNCATE_EXISTING") ? Data() : existing!
    let offset = options.contains("APPEND") ? kept.count : 0
    return { bytes in
      let length = max(kept.count, offset + bytes.count)
      var content = [UInt8](repeating: 0, count: length)
      if !kept.isEmpty { content.replaceSubrange(0..<kept.count, with: kept) }
      content.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
      let data = Data(content)
      try data.write(to: URL(fileURLWithPath: path))
    }
  }

  private static func serializeNdJson(_ arguments: [Value]) throws -> Value? {
    let third = arguments[2]
    guard let options = try third.toRecord() else {
      throw argumentError("third", "ndJsonSerialize", "sequence", third)
    }
    let formatValue = try recordValue(options, "format")
    guard case .string(let format) = formatValue else { throw castError(formatValue, "StringValue") }
    if format.text != "NDJSON" { return nil }
    let payload = arguments[0]
    guard let elements = try sequenceElements(payload) else {
      throw argumentError("first", "Serialize", "sequence", payload)
    }
    let pathValue = arguments[1]
    guard case .string(let pathString) = pathValue else {
      throw argumentError("second", "ndJsonSerialize", "sequence", pathValue)
    }
    let openValue = try recordValue(options, "openOptions")
    guard case .tuple(let tuple) = openValue else { throw castError(openValue, "TupleValue") }
    var names: [String] = []
    for item in tuple.elements {
      guard case .string(let name) = item else { throw castError(item, "StringValue") }
      names.append(name.text)
    }
    let charset = try stringOption(options, "charset")
    try checkCharset(charset, "Serialize")
    let writer = try openTextWriter(pathString.text, names)
    try writer(Data())
    var text = ""
    for element in elements { text += (try encodeNode(element)) + "\n" }
    try writer(Data(text.utf8))
    return .bool(true)
  }

  private static func evaluateOriginal(
    _ definition: OperatorDefinition, _ arguments: [Value]
  ) throws -> Value {
    var context: Context?
    for (parameter, argument) in zip(definition.parameters, arguments) {
      context = Context(parameter, .value(argument), context)
    }
    return try Evaluator().evaluate(definition.body, context, nil, nil)
  }

  // MARK: - Module overrides

  private struct Operator {
    let signature: String
    let parameters: [String]
    let run: Builtin
  }

  private static let operators: [String: Operator] = [
    "ToJson": Operator(
      signature:
        "public static tlc2.value.impl.StringValue tlc2.module.Json.toJson(tlc2.value.IValue) throws java.io.IOException",
      parameters: ["Value"],
      run: { arguments in Value.string(try toJSON(arguments[0])) }),
    "ToJsonArray": Operator(
      signature:
        "public static tlc2.value.impl.StringValue tlc2.module.Json.toJsonArray(tlc2.value.IValue) throws java.io.IOException",
      parameters: ["Value"],
      run: { arguments in Value.string(try toJSONArray(arguments[0])) }),
    "ToJsonObject": Operator(
      signature:
        "public static tlc2.value.impl.StringValue tlc2.module.Json.toJsonObject(tlc2.value.IValue) throws java.io.IOException",
      parameters: ["Value"],
      run: { arguments in Value.string(try toJSONObject(arguments[0])) }),
    "JsonSerialize": Operator(
      signature:
        "public static synchronized tlc2.value.impl.BoolValue tlc2.module.Json.serialize(tlc2.value.impl.StringValue,tlc2.value.impl.Value) throws java.io.IOException",
      parameters: ["StringValue", "Value"],
      run: { arguments in
        try serialize(stringArgument(arguments[0]), arguments[1])
      }),
    "ndJsonSerialize": Operator(
      signature:
        "public static synchronized tlc2.value.impl.BoolValue tlc2.module.Json.ndSerialize(tlc2.value.impl.StringValue,tlc2.value.impl.Value) throws java.io.IOException",
      parameters: ["StringValue", "Value"],
      run: { arguments in
        try serializeLines(stringArgument(arguments[0]), arguments[1])
      }),
    "JsonDeserialize": Operator(
      signature:
        "public static tlc2.value.IValue tlc2.module.Json.deserialize(tlc2.value.impl.StringValue) throws java.io.IOException",
      parameters: ["StringValue"],
      run: { arguments in try deserialize(stringArgument(arguments[0])) }),
    "ndJsonDeserialize": Operator(
      signature:
        "public static tlc2.value.IValue tlc2.module.Json.ndDeserialize(tlc2.value.impl.StringValue) throws java.io.IOException",
      parameters: ["StringValue"],
      run: { arguments in try deserializeLines(stringArgument(arguments[0])) }),
  ]

  /// Installs the Java overrides of a parsed Json module, exactly as StandardModules does for TLC.
  static func addBuiltins(to module: Module) {
    if module.name == "IOUtils" {
      for symbol in module.definitions {
        guard symbol.name == "Serialize", let definition = symbol.definition,
          definition.parameters.count == 3, definition.module == module.name
        else { continue }
        let signature = textSerializeSignature
        let old = definition.body
        let parameters = definition.parameters
        definition.builtin = { arguments in
          let values = Array(arguments)
          do {
            if let result = try serializeNdJson(values) { return result }
          } catch let error as EvaluationError
            where error.code != Code.moduleValueJavaMethodOverride
          {
            throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
          }
          let fallback = OperatorDefinition(
            name: definition.name, parameters: parameters, body: old,
            location: definition.location, module: definition.module, isLocal: true)
          return try evaluateOriginal(fallback, values)
        }
      }
      return
    }
    guard module.name == "Json" else { return }
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let entry = operators[symbol.name]
      else { continue }
      definition.builtin = wrap(entry)
    }
  }

  private static func wrap(_ entry: Operator) -> Builtin {
    let parameters = entry.parameters
    let signature = entry.signature
    let run = entry.run
    return { arguments in
      do {
        for (type, argument) in zip(parameters, arguments)
        where type != "Value" && argument.javaClassName != "tlc2.value.impl.\(type)" {
          throw EvaluationError(
            "Cannot cast \(argument.javaClassName) to tlc2.value.impl.\(type)")
        }
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  private static func stringArgument(_ value: Value) -> String {
    if case .string(let string) = value { return string.text }
    return ""
  }

  // MARK: - Encoding nodes

  private static func encodeNode(_ value: Value) throws -> String {
    switch value {
    case .string(let string): return quote(string.text)
    case .model(let model): return quote(model.name.text)
    case .integer(let number): return String(number)
    case .bool(let isTrue): return isTrue ? "true" : "false"
    case .record(let record): return try encodeRecord(record)
    default: return try encodeArrayNode(value)
    }
  }

  private static func encodeArrayNode(_ value: Value) throws -> String {
    switch value {
    case .tuple(let tuple): return try encodeArray(tuple.elements)
    case .function(let function): return try encodeFunction(function)
    case .lambda(let lambda): return try encodeFunction(try convertFunction(lambda))
    default:
      if value.isEnumerable { return try encodeArray(try value.enumerateNormalized()) }
      throw unsupported(value)
    }
  }

  private static func encodeObjectNode(_ value: Value) throws -> String {
    switch value {
    case .record(let record): return try encodeRecord(record)
    case .tuple(let tuple):
      var fields: [String] = []
      for (index, element) in tuple.elements.enumerated() {
        fields.append(quote(String(index)) + ":" + (try encodeNode(element)))
      }
      return "{" + fields.joined(separator: ",") + "}"
    case .function(let function): return try encodeFunction(function)
    case .lambda(let lambda): return try encodeFunction(try convertFunction(lambda))
    default: throw unsupported(value)
    }
  }

  private static func encodeRecord(_ record: RecordValue) throws -> String {
    var fields: [String] = []
    for index in record.names.indices {
      fields.append(
        quote(record.names[index].text) + ":" + (try encodeNode(record.values[index])))
    }
    return "{" + fields.joined(separator: ",") + "}"
  }

  private static func encodeArray(_ elements: [Value]) throws -> String {
    var items: [String] = []
    for element in elements { items.append(try encodeNode(element)) }
    return "[" + items.joined(separator: ",") + "]"
  }

  private static func convertFunction(_ lambda: LambdaFunction) throws -> FunctionValue {
    if let nonEnumerable = lambda.domains.first(where: { !$0.isEnumerable }) {
      _ = try nonEnumerable.size()
    }
    return try lambda.convert()
  }

  private static func encodeFunction(_ function: FunctionValue) throws -> String {
    if let interval = function.interval {
      if interval.isEmpty { return "[]" }
      if interval.low == 1 { return try encodeArray(function.values) }
      var fields: [String] = []
      for (offset, element) in function.values.enumerated() {
        let key = String(Int64(interval.low) + Int64(offset))
        fields.append(quote(key) + ":" + (try encodeNode(element)))
      }
      return "{" + fields.joined(separator: ",") + "}"
    }
    if !function.domain.allSatisfy(isIntegerKey) {
      return try encodeFunctionObject(function)
    }
    try function.normalize()
    if isSequenceDomain(function.domain) { return try encodeArray(function.values) }
    return try encodeFunctionObject(function)
  }

  private static func isIntegerKey(_ value: Value) -> Bool {
    if case .integer = value { return true }
    return false
  }

  private static func encodeFunctionObject(_ function: FunctionValue) throws -> String {
    var fields: [String] = []
    for (key, value) in zip(function.domain, function.values) {
      let keyText: String
      if case .string(let string) = key { keyText = string.text } else { keyText = key.description }
      fields.append(quote(keyText) + ":" + (try encodeNode(value)))
    }
    return "{" + fields.joined(separator: ",") + "}"
  }

  private static func isSequenceDomain(_ domain: [Value]) -> Bool {
    if domain.isEmpty { return true }
    for (index, key) in domain.enumerated() {
      guard case .integer(let number) = key, Int(number) == index + 1 else { return false }
    }
    return true
  }

  private static func unsupported(_ value: Value) -> EvaluationError {
    EvaluationError("Cannot convert value: unsupported value type \(value.javaClassName)")
  }

  private static func quote(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar.value {
      case 0x22: result += "\\\""
      case 0x5C: result += "\\\\"
      case 0x08: result += "\\b"
      case 0x0C: result += "\\f"
      case 0x0A: result += "\\n"
      case 0x0D: result += "\\r"
      case 0x09: result += "\\t"
      case 0x2028: result += "\\u2028"
      case 0x2029: result += "\\u2029"
      case 0x00..<0x20:
        let hex = String(scalar.value, radix: 16)
        result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    result += "\""
    return result
  }

  // MARK: - Decoding nodes

  private static func value(from element: JSONElement) throws -> Value {
    switch element {
    case .null:
      throw EvaluationError("Cannot convert value: unsupported JSON value null")
    case .boolean(let isTrue): return .bool(isTrue)
    case .string(let text): return .string(InternedString.get(text))
    case .number(let literal):
      guard let number = parseJSONInt(literal) else {
        throw EvaluationError(
          "Cannot convert value: expected a 32-bit integer JSON number, but found \(literal)")
      }
      return .integer(number)
    case .array(let elements):
      return .tuple(TupleValue(try elements.map { try value(from: $0) }))
    case .object(let members):
      var names: [InternedString] = []
      var values: [Value] = []
      for (name, member) in members {
        names.append(InternedString.get(name))
        values.append(try value(from: member))
      }
      return .record(RecordValue(names: names, values: values, isNormalized: false))
    }
  }

  private static func parseJSONInt(_ literal: String) -> Int32? {
    let bytes = Array(literal.utf8)
    guard !bytes.isEmpty else { return nil }
    var index = 0
    let isNegative = bytes[0] == 0x2D
    if isNegative { index = 1 }
    guard index < bytes.count else { return nil }
    let limit: Int64 = isNegative ? 2_147_483_648 : 2_147_483_647
    var magnitude: Int64 = 0
    while index < bytes.count {
      let byte = bytes[index]
      guard byte >= 0x30, byte <= 0x39 else { return nil }
      magnitude = magnitude * 10 + Int64(byte - 0x30)
      if magnitude > limit { return nil }
      index += 1
    }
    return Int32(isNegative ? -magnitude : magnitude)
  }

  // MARK: - Sequence and line helpers

  private static func sequenceElements(_ value: Value) throws -> [Value]? {
    switch value {
    case .tuple(let tuple): return tuple.elements
    case .function(let function): return try sequenceValues(function)
    case .lambda(let lambda): return try sequenceValues(try convertFunction(lambda))
    default: return nil
    }
  }

  private static func sequenceValues(_ function: FunctionValue) throws -> [Value]? {
    if let interval = function.interval {
      return interval.isEmpty || interval.low == 1 ? function.values : nil
    }
    try function.normalize()
    return isSequenceDomain(function.domain) ? function.values : nil
  }

  private static func lines(_ text: String) -> [String] {
    var result: [String] = []
    var current: [UInt16] = []
    let units = Array(text.utf16)
    var index = 0
    while index < units.count {
      let unit = units[index]
      if unit == 13 {
        result.append(String(decoding: current, as: UTF16.self))
        current = []
        index += 1
        if index < units.count, units[index] == 10 { index += 1 }
      } else if unit == 10 {
        result.append(String(decoding: current, as: UTF16.self))
        current = []
        index += 1
      } else {
        current.append(unit)
        index += 1
      }
    }
    result.append(String(decoding: current, as: UTF16.self))
    return result
  }

  private static func trimJava(_ text: String) -> String {
    let units = Array(text.utf16)
    var start = 0
    var end = units.count
    while start < end, units[start] <= 0x20 { start += 1 }
    while start < end, units[end - 1] <= 0x20 { end -= 1 }
    return String(decoding: units[start..<end], as: UTF16.self)
  }

  // MARK: - File helpers

  private static func readText(_ path: String) throws -> String {
    var isDirectory: ObjCBool = false
    if !FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
      throw EvaluationError("\(path) (No such file or directory)")
    }
    if isDirectory.boolValue { throw EvaluationError("\(path) (Is a directory)") }
    guard let data = FileManager.default.contents(atPath: path) else {
      throw EvaluationError("\(path) (No such file or directory)")
    }
    return String(decoding: data, as: UTF8.self)
  }

  private static func write(_ text: String, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    var isDirectory: ObjCBool = false
    if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
      isDirectory.boolValue
    {
      throw EvaluationError("\(path) (Is a directory)")
    }
    let parent = (path as NSString).deletingLastPathComponent
    if !parent.isEmpty {
      do {
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
      } catch {
        throw EvaluationError("\(path) (\(error.localizedDescription))")
      }
    }
    do {
      try text.write(to: url, atomically: false, encoding: .utf8)
    } catch {
      throw EvaluationError("\(path) (\(error.localizedDescription))")
    }
  }
}

// MARK: - Gson-compatible reader

private enum JSONElement {
  case null
  case boolean(Bool)
  case string(String)
  case number(String)
  case array([JSONElement])
  case object([(String, JSONElement)])
}

/// A port of the lenient Gson JsonReader consumed by CommunityModules' Json module, including its
/// error text and the trailing-document check that switches the reader to strict after the value.
private struct JSONReader {
  private static let bufferSize = 1024
  private static let nestingLimit = 255
  private static let nonExecutePrefix: [UInt16] = Array(")]}'\n".utf16)
  private static let malformedJSONGuide =
    "\nSee https://github.com/google/gson/blob/main/Troubleshooting.md#malformed-json"

  private enum Scope: Int {
    case emptyArray, nonemptyArray, emptyObject, danglingName, nonemptyObject, emptyDocument
    case nonemptyDocument
  }

  private enum Peeked {
    case none, beginObject, endObject, beginArray, endArray, trueValue, falseValue, nullValue
    case singleQuoted, doubleQuoted, unquoted, singleQuotedName, doubleQuotedName, unquotedName
    case number, eof
  }

  private enum NumberChar {
    case none, sign, digit, decimal, fractionDigit, exponentE, exponentSign, exponentDigit
  }

  private let units: [UInt16]
  private var position = 0
  private var lineNumber = 0
  private var lineStart = 0
  private var isLenient = true
  private var peeked = Peeked.none
  private var peekedNumberLength = 0
  private var stack: [Scope] = [.emptyDocument]
  private var pathNames: [String?] = [nil]
  private var pathIndices: [Int] = [0]

  init(_ text: String) {
    let units = Array(text.utf16)
    self.units = units
    if units.first == 0xFEFF {
      position = 1
      lineStart = 1
    }
  }

  private func path() -> String {
    var result = "$"
    for (index, scope) in stack.enumerated() {
      switch scope {
      case .emptyArray, .nonemptyArray: result += "[\(pathIndices[index])]"
      case .emptyDocument, .nonemptyDocument: break
      default: result += ".\(pathNames[index] ?? "")"
      }
    }
    return result
  }

  private func location() -> String {
    " at line \(lineNumber + 1) column \(position - lineStart + 1) path \(path())"
  }

  private func syntaxError(_ message: String) -> EvaluationError {
    EvaluationError(
      "com.google.gson.stream.MalformedJsonException: \(message)\(location())\(Self.malformedJSONGuide)"
    )
  }

  private func endOfInputError() -> EvaluationError {
    EvaluationError("java.io.EOFException: End of input\(location())")
  }

  private func checkLenient() throws {
    if !isLenient {
      throw syntaxError(
        "Use JsonReader.setStrictness(Strictness.LENIENT) to accept malformed JSON")
    }
  }

  private func isLiteral(_ unit: UInt16) throws -> Bool {
    if [0x2F, 0x5C, 0x3B, 0x23, 0x3D].contains(unit) {
      try checkLenient()
      return false
    }
    return ![0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C, 0x20, 0x09, 0x0C, 0x0D, 0x0A].contains(unit)
  }

  private mutating func skipToEndOfLine() {
    while position < units.count {
      let unit = units[position]
      position += 1
      if unit == 0x0A {
        lineNumber += 1
        lineStart = position
        return
      }
      if unit == 0x0D { return }
    }
  }

  private mutating func skipTo(_ target: [UInt16]) -> Bool {
    while position + target.count <= units.count {
      if units[position] == 0x0A {
        lineNumber += 1
        lineStart = position + 1
      } else if Array(units[position..<position + target.count]) == target {
        return true
      }
      position += 1
    }
    return false
  }

  private mutating func nextNonWhitespace() throws -> UInt16? {
    while position < units.count {
      let unit = units[position]
      position += 1
      if unit == 0x0A {
        lineNumber += 1
        lineStart = position
      } else if unit == 0x2F {
        if position == units.count { return unit }
        try checkLenient()
        let next = units[position]
        if next != 0x2A && next != 0x2F { return unit }
        position += 1
        if next == 0x2F {
          skipToEndOfLine()
        } else if skipTo([0x2A, 0x2F]) {
          position += 2
        } else {
          throw syntaxError("Unterminated comment")
        }
      } else if unit == 0x23 {
        try checkLenient()
        skipToEndOfLine()
      } else if unit != 0x20 && unit != 0x0D && unit != 0x09 {
        return unit
      }
    }
    return nil
  }

  private mutating func nextNonWhitespaceBeforeEnd() throws -> UInt16 {
    guard let unit = try nextNonWhitespace() else { throw endOfInputError() }
    return unit
  }

  private mutating func peekKeyword() throws -> Peeked? {
    guard position < units.count else { return nil }
    let lower: [UInt16]
    let upper: [UInt16]
    let token: Peeked
    switch units[position] {
    case 0x74, 0x54:
      lower = Array("true".utf16)
      upper = Array("TRUE".utf16)
      token = .trueValue
    case 0x66, 0x46:
      lower = Array("false".utf16)
      upper = Array("FALSE".utf16)
      token = .falseValue
    case 0x6E, 0x4E:
      lower = Array("null".utf16)
      upper = Array("NULL".utf16)
      token = .nullValue
    default:
      return nil
    }
    let length = lower.count
    for index in 0..<length {
      let at = position + index
      if at >= units.count { return nil }
      let unit = units[at]
      if unit != lower[index] && unit != upper[index] { return nil }
    }
    if position + length < units.count, try isLiteral(units[position + length]) { return nil }
    position += length
    return token
  }

  private mutating func peekNumber() throws -> Peeked? {
    var last = NumberChar.none
    var isLeadingZero = false
    var index = 0
    while position + index < units.count {
      if index == Self.bufferSize { return nil }
      let unit = units[position + index]
      if unit == 0x2D {
        if last == .none {
          last = .sign
        } else if last == .exponentE {
          last = .exponentSign
        } else {
          return nil
        }
      } else if unit == 0x2B {
        if last != .exponentE { return nil }
        last = .exponentSign
      } else if unit == 0x65 || unit == 0x45 {
        if last != .digit && last != .fractionDigit { return nil }
        last = .exponentE
      } else if unit == 0x2E {
        if last != .digit { return nil }
        last = .decimal
      } else if unit < 0x30 || unit > 0x39 {
        if try isLiteral(unit) { return nil }
        break
      } else if last == .sign || last == .none {
        isLeadingZero = unit == 0x30
        last = .digit
      } else if last == .digit {
        if isLeadingZero { return nil }
      } else if last == .decimal {
        last = .fractionDigit
      } else if last == .exponentE || last == .exponentSign {
        last = .exponentDigit
      }
      index += 1
    }
    if index == Self.bufferSize { return nil }
    let isComplete = last == .digit || last == .fractionDigit || last == .exponentDigit
    if !isComplete { return nil }
    peekedNumberLength = index
    return .number
  }

  private mutating func doPeek() throws -> Peeked {
    let top = stack.count - 1
    let peekStack = stack[top]
    if peekStack == .emptyArray {
      stack[top] = .nonemptyArray
    } else if peekStack == .nonemptyArray {
      let unit = try nextNonWhitespaceBeforeEnd()
      if unit == 0x5D { return .endArray }
      if unit == 0x3B {
        try checkLenient()
      } else if unit != 0x2C {
        throw syntaxError("Unterminated array")
      }
    } else if peekStack == .emptyObject || peekStack == .nonemptyObject {
      stack[top] = .danglingName
      if peekStack == .nonemptyObject {
        let separator = try nextNonWhitespaceBeforeEnd()
        if separator == 0x7D { return .endObject }
        if separator == 0x3B {
          try checkLenient()
        } else if separator != 0x2C {
          throw syntaxError("Unterminated object")
        }
      }
      let unit = try nextNonWhitespaceBeforeEnd()
      if unit == 0x22 { return .doubleQuotedName }
      if unit == 0x27 {
        try checkLenient()
        return .singleQuotedName
      }
      if unit == 0x7D {
        if peekStack != .nonemptyObject { return .endObject }
        throw syntaxError("Expected name")
      }
      try checkLenient()
      position -= 1
      if try isLiteral(unit) { return .unquotedName }
      throw syntaxError("Expected name")
    } else if peekStack == .danglingName {
      stack[top] = .nonemptyObject
      let unit = try nextNonWhitespaceBeforeEnd()
      if unit == 0x3D {
        try checkLenient()
        if position < units.count, units[position] == 0x3E { position += 1 }
      } else if unit != 0x3A {
        throw syntaxError("Expected ':'")
      }
    } else if peekStack == .emptyDocument {
      if try nextNonWhitespace() == nil { return .eof }
      position -= 1
      if position + Self.nonExecutePrefix.count <= units.count,
        Array(units[position..<position + Self.nonExecutePrefix.count]) == Self.nonExecutePrefix
      {
        position += Self.nonExecutePrefix.count
      }
      stack[top] = .nonemptyDocument
    } else if peekStack == .nonemptyDocument {
      if try nextNonWhitespace() == nil { return .eof }
      try checkLenient()
      position -= 1
    }

    guard let unit = try nextNonWhitespace() else {
      if peekStack == .emptyDocument { return .eof }
      throw endOfInputError()
    }
    if unit == 0x5D && peekStack == .emptyArray { return .endArray }
    if unit == 0x5D || unit == 0x3B || unit == 0x2C {
      if peekStack != .emptyArray && peekStack != .nonemptyArray {
        throw syntaxError("Unexpected value")
      }
      try checkLenient()
      position -= 1
      return .nullValue
    }
    if unit == 0x27 {
      try checkLenient()
      return .singleQuoted
    }
    if unit == 0x22 { return .doubleQuoted }
    if unit == 0x5B { return .beginArray }
    if unit == 0x7B { return .beginObject }
    position -= 1
    if let keyword = try peekKeyword() { return keyword }
    if let number = try peekNumber() { return number }
    if !(try isLiteral(units[position])) { throw syntaxError("Expected value") }
    try checkLenient()
    return .unquoted
  }

  private mutating func peek() throws -> Peeked {
    if peeked == .none { peeked = try doPeek() }
    return peeked
  }

  private mutating func readEscapeCharacter() throws -> UInt16 {
    if position == units.count { throw syntaxError("Unterminated escape sequence") }
    let escaped = units[position]
    position += 1
    if escaped == 0x75 {
      if position + 4 > units.count { throw syntaxError("Unterminated escape sequence") }
      let digits = units[position..<position + 4]
      let text = String(decoding: digits, as: UTF16.self)
      var value: UInt16 = 0
      for digit in digits {
        let hex: UInt16
        switch digit {
        case 0x30...0x39: hex = digit - 0x30
        case 0x41...0x46: hex = digit - 0x37
        case 0x61...0x66: hex = digit - 0x57
        default: throw syntaxError("Malformed Unicode escape \\u\(text)")
        }
        value = value * 16 + hex
      }
      position += 4
      return value
    }
    switch escaped {
    case 0x74: return 0x09
    case 0x62: return 0x08
    case 0x6E: return 0x0A
    case 0x72: return 0x0D
    case 0x66: return 0x0C
    default: break
    }
    if escaped == 0x0A {
      lineNumber += 1
      lineStart = position
      return escaped
    }
    if escaped == 0x27 || escaped == 0x22 || escaped == 0x5C || escaped == 0x2F {
      return escaped
    }
    throw syntaxError("Invalid escape sequence")
  }

  private mutating func nextQuotedValue(_ quote: UInt16) throws -> String {
    var result: [UInt16] = []
    var start = position
    while position < units.count {
      let unit = units[position]
      position += 1
      if unit == quote {
        result.append(contentsOf: units[start..<position - 1])
        return String(decoding: result, as: UTF16.self)
      }
      if unit == 0x5C {
        result.append(contentsOf: units[start..<position - 1])
        result.append(try readEscapeCharacter())
        start = position
      } else if unit == 0x0A {
        lineNumber += 1
        lineStart = position
      }
    }
    throw syntaxError("Unterminated string")
  }

  private mutating func nextUnquotedValue() throws -> String {
    let start = position
    while position < units.count, try isLiteral(units[position]) { position += 1 }
    return String(decoding: units[start..<position], as: UTF16.self)
  }

  private mutating func push(_ scope: Scope) throws {
    if stack.count - 1 >= Self.nestingLimit {
      throw EvaluationError(
        "com.google.gson.stream.MalformedJsonException: Nesting limit \(Self.nestingLimit) reached\(location())"
      )
    }
    stack.append(scope)
    pathNames.append(nil)
    pathIndices.append(0)
    peeked = .none
  }

  private mutating func pop() {
    stack.removeLast()
    pathNames.removeLast()
    pathIndices.removeLast()
    pathIndices[stack.count - 1] += 1
    peeked = .none
  }

  private mutating func hasNext() throws -> Bool {
    let token = try peek()
    return token != .endObject && token != .endArray && token != .eof
  }

  private mutating func nextName() throws -> String {
    let token = try peek()
    let name: String
    if token == .unquotedName {
      name = try nextUnquotedValue()
    } else {
      name = try nextQuotedValue(token == .singleQuotedName ? 0x27 : 0x22)
    }
    peeked = .none
    pathNames[stack.count - 1] = name
    return name
  }

  private mutating func nextTerminal(_ token: Peeked) throws -> JSONElement {
    switch token {
    case .trueValue: return .boolean(true)
    case .falseValue: return .boolean(false)
    case .nullValue: return .null
    case .number:
      position += peekedNumberLength
      return .number(
        String(decoding: units[position - peekedNumberLength..<position], as: UTF16.self))
    case .unquoted:
      return .string(try nextUnquotedValue())
    default:
      return .string(try nextQuotedValue(token == .singleQuoted ? 0x27 : 0x22))
    }
  }

  private mutating func readElement() throws -> JSONElement {
    let token = try peek()
    if token == .beginArray {
      try push(.emptyArray)
      var elements: [JSONElement] = []
      while try hasNext() { elements.append(try readElement()) }
      pop()
      return .array(elements)
    }
    if token == .beginObject {
      try push(.emptyObject)
      var members: [(String, JSONElement)] = []
      while try hasNext() {
        let name = try nextName()
        let member = try readElement()
        if let index = members.firstIndex(where: { $0.0 == name }) {
          members[index].1 = member
        } else {
          members.append((name, member))
        }
      }
      pop()
      return .object(members)
    }
    let element = try nextTerminal(token)
    peeked = .none
    pathIndices[stack.count - 1] += 1
    return element
  }

  mutating func read() throws -> JSONElement {
    if try peek() == .eof { return .null }
    let element = try readElement()
    isLenient = false
    if case .null = element {} else { _ = try peek() }
    return element
  }
}
