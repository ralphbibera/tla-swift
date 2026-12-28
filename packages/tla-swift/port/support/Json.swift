/// tla-ts src/json.ts

final class FileSystem {
  var readFile: ((String) throws -> [UInt8]?)?
  var writeFile: ((String, [UInt8]) throws -> Void)?
  var appendFile: ((String, String) throws -> Void)?
  var makeDirectory: ((String) throws -> Void)?
}

typealias EvaluateReplaced = (String, ValueArray, Context?) throws -> Value

private let openOptions: Set<String> = [
  "READ", "WRITE", "APPEND", "TRUNCATE_EXISTING", "CREATE", "CREATE_NEW", "DELETE_ON_CLOSE",
  "SPARSE", "SYNC", "DSYNC",
]

private let utf8Names: Set<String> = ["utf-8", "utf8", "unicode-1-1-utf-8"]

private let standardCharsets: Set<String> = [
  "us-ascii", "iso-8859-1", "utf-16", "utf-16be", "utf-16le",
]

private struct FileOptions {
  let charset: String
  let names: [String]
}

private struct TextOperator<Parameters> {
  let name: String
  let fileStage: String
  let getOptions: () throws -> Value
  let getParameters: (Value) throws -> Parameters
  let run: (Parameters) throws -> String
}

private struct WriteParameters {
  let payload: String
  let path: String
  let charset: String
  let names: [String]
}

private struct ReadParameters {
  let path: String
  let charset: String
}

private let hexadecimalDigits = Array("0123456789abcdef")

/// `JSON.stringify` of a text, with U+2028 and U+2029 escaped.
private func toJsonString(_ text: TlaString) -> String {
  var result = "\""
  func escape(_ unit: UInt16) {
    result += "\\u"
    for shift in [12, 8, 4, 0] { result.append(hexadecimalDigits[Int(unit >> shift) & 15]) }
  }
  let units = text.units
  var index = 0
  while index < units.count {
    let unit = units[index]
    index += 1
    switch unit {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x08: result += "\\b"
    case 0x09: result += "\\t"
    case 0x0a: result += "\\n"
    case 0x0c: result += "\\f"
    case 0x0d: result += "\\r"
    case 0..<0x20, 0x2028, 0x2029: escape(unit)
    case 0xd800..<0xdc00 where index < units.count && UTF16.isTrailSurrogate(units[index]):
      result += String(decoding: [unit, units[index]], as: UTF16.self)
      index += 1
    case 0xd800..<0xe000: escape(unit)
    default: result += String(decoding: [unit], as: UTF16.self)
    }
  }
  return result + "\""
}

/// `text.split(/\r\n|\r|\n/)`
func splitLines(_ text: [UInt16]) -> [[UInt16]] {
  var lines: [[UInt16]] = []
  var start = 0
  var index = 0
  while index < text.count {
    let unit = text[index]
    index += 1
    guard unit == 0x0a || unit == 0x0d else { continue }
    lines.append(Array(text[start..<(index - 1)]))
    if unit == 0x0d, index < text.count, text[index] == 0x0a { index += 1 }
    start = index
  }
  lines.append(Array(text[start...]))
  return lines
}

func toRecord(_ value: Value) throws -> FunctionValue? {
  try getJavaClassName(value) == "RecordValue" ? toFiniteFunction(value) : toTlcRecord(value)
}

func createValueCastError(_ value: Value, _ javaClass: String) -> TlaEvaluationError {
  createClassCastError(
    "tlc2.value.impl.\(getJavaClassName(value))", "tlc2.value.impl.\(javaClass)")
}

private func createUnsupportedError(_ value: Value) -> TlaEvaluationError {
  TlaEvaluationError(
    "Cannot convert value: unsupported value type tlc2.value.impl.\(getJavaClassName(value))")
}

private func toArrayJson(_ elements: ValueArray) throws -> String {
  "[\(try elements.items.map(toJson).joined(separator: ","))]"
}

private func toObjectJson(_ functionValue: FunctionValue) throws -> String {
  let members = try getPrintedPairs(functionValue).map { pair -> String in
    let key: String
    if case .string(let string) = pair.0 {
      key = toJsonString(string)
    } else {
      key = toJsonString(TlaString.get(try formatValue(pair.0)))
    }
    return "\(key):\(try toJson(pair.1))"
  }
  return "{\(members.joined(separator: ","))}"
}

private func toFunctionJson(_ value: Value) throws -> String {
  let functionValue = try toFiniteFunction(value)
  return try isSortedSequenceDomain(functionValue.domain)
    ? toArrayJson(functionValue.range)
    : toObjectJson(functionValue)
}

private func isFunctionClass(_ className: String) -> Bool {
  className == "FcnRcdValue" || className == "FcnLambdaValue"
}

private func toJson(_ value: Value) throws -> String {
  switch value {
  case .string(let string):
    return toJsonString(string)
  case .number(let number):
    return String(number)
  case .boolean(let boolean):
    return boolean ? "true" : "false"
  case .object(let object):
    if object.kind == .modelValue { return toJsonString(object.asModelValue.name) }
    return try getJavaClassName(value) == "RecordValue"
      ? toObjectJson(try toFiniteFunction(value))
      : toJsonArray(value)
  }
}

private func toJsonArray(_ value: Value) throws -> String {
  let className = getJavaClassName(value)
  if className == "TupleValue" { return try toArrayJson(toFiniteFunction(value).range) }
  if isFunctionClass(className) { return try toFunctionJson(value) }
  if isTlcEnumerable(value) { return try toArrayJson(toChargedFiniteSet(value).elements) }
  throw createUnsupportedError(value)
}

private func toNdJsonLine(_ element: Value) throws -> String {
  "\(try toJson(element))\n"
}

// TLC opens the file before it converts the value, and closing the writer keeps the lines converted before a failure.
private func writeConverted(
  _ write: (String) throws -> Void, _ elements: ValueArray, _ toText: (Value) throws -> String,
  _ toConversionError: (TlaEvaluationError) throws -> TlaEvaluationError = { $0 }
) throws {
  try write("")
  var texts: [String] = []
  do {
    for element in elements {
      texts.append(try toText(element))
    }
  } catch {
    try write(texts.joined())
    if let error = error as? TlaEvaluationError { throw try toConversionError(error) }
    throw error
  }
  try write(texts.joined())
}

private func toJsonObject(_ value: Value) throws -> String {
  let className = getJavaClassName(value)
  if className == "RecordValue" { return try toObjectJson(toFiniteFunction(value)) }
  if className == "TupleValue" {
    let members = try toFiniteFunction(value).range.items.enumerated().map { index, element in
      "\"\(index)\":\(try toJson(element))"
    }
    return "{\(members.joined(separator: ","))}"
  }
  if isFunctionClass(className) { return try toFunctionJson(value) }
  throw createUnsupportedError(value)
}

private func fromJson(_ element: JsonElement) throws -> Value {
  switch element {
  case .null:
    throw TlaEvaluationError("Cannot convert value: unsupported JSON value null")
  case .boolean(let value):
    return .boolean(value)
  case .string(let element):
    return .string(rankString(TlaString.get(element)))
  case .array(let elements):
    return .object(createTuple(ValueArray(try elements.map(fromJson))))
  case .object(let members):
    // TLC's Json#getRecordValue builds an unnormalized RecordValue, which prints its fields in the order the JSON object lists them.
    return .object(
      try createTlcRecord(
        try members.entries.map { member in
          (rankString(TlaString.get(member.key)), try fromJson(member.value))
        }))
  case .number(let literal):
    // Deviation from TLC: CommunityModules' Json class reads 4294967297 and 1.5 as 1, where tla-ts reports the number as TLC's own class does.
    guard literal.wholeMatch(of: #/-?[0-9]+/#) != nil, let value = Int(literal),
      !isOutOfRange(value)
    else {
      throw TlaEvaluationError(
        "Cannot convert value: expected a 32-bit integer JSON number, but found \(literal)")
    }
    return .number(value)
  }
}

func getPath(_ value: Value) throws -> String {
  guard case .string(let string) = value else {
    throw TlaEvaluationError(
      "Cannot cast tlc2.value.impl.\(getJavaClassName(value)) to tlc2.value.impl.StringValue")
  }
  return string.text
}

func getFlag(_ value: Value) throws -> Bool {
  guard case .boolean(let boolean) = value else {
    throw TlaEvaluationError(
      "Cannot cast tlc2.value.impl.\(getJavaClassName(value)) to tlc2.value.impl.BoolValue")
  }
  return boolean
}

private func toStringValue(_ value: Value) throws -> String {
  guard case .string(let string) = value else { throw createValueCastError(value, "StringValue") }
  return string.text
}

private func getStringOption(_ options: Value, _ field: String) throws -> String {
  try toStringValue(applyFunction(options, .string(TlaString.get(field))))
}

private func getFileOptions(_ options: Value) throws -> FileOptions {
  let openOptions = try applyFunction(options, .string(TlaString.get("openOptions")))
  if getJavaClassName(openOptions) != "TupleValue" {
    throw createValueCastError(openOptions, "TupleValue")
  }
  let charset = try getStringOption(options, "charset")
  return FileOptions(
    charset: charset, names: try toFiniteFunction(openOptions).range.items.map(toStringValue))
}

private func checkCharset(_ charset: String, _ name: String) throws {
  if utf8Names.contains(charset.lowercased()) { return }
  if standardCharsets.contains(charset.lowercased()) {
    throw TlaUnsupportedError("IOUtils!\(name) does not support the charset \(charset)")
  }
  throw TlaEvaluationError(
    charset.wholeMatch(of: #/[a-zA-Z0-9][a-zA-Z0-9_.:+\-]*/#) != nil
      ? "java.nio.charset.UnsupportedCharsetException: \(charset)"
      : "java.nio.charset.IllegalCharsetNameException: \(charset)")
}

private func getJavaExceptionClass(_ error: TlaEvaluationError) throws -> String {
  if error is TlaSetBoundError { return "util.WrongInvocationException" }
  if try isEvalException(error) { return "tlc2.tool.EvalException" }
  let message = try error.message
  if message.hasPrefix("Cannot convert value:") { return "java.io.IOException" }
  if message.hasPrefix("class tlc2.value.impl.") { return "java.lang.ClassCastException" }
  return message.firstMatch(
    of: #/\nline [0-9]+, col [0-9]+ to line [0-9]+, col [0-9]+ of module [^\s]+$/#
  ) != nil
    ? "util.Assert$TLCDetailedRuntimeException" : "util.Assert$TLCRuntimeException"
}

private func formatJavaException(_ error: TlaEvaluationError) throws -> String {
  "\(try getJavaExceptionClass(error)): \(try error.message)"
}

func getNioMessage(_ error: TlaFileError) -> String {
  error.code == "ENOENT" || error.code == "EACCES"
    ? error.path : "\(error.path): \(error.reason)"
}

func getNioException(_ error: TlaFileError) -> String {
  "java.nio.file.\(error.code == "ENOENT" ? "NoSuchFile" : error.code == "EACCES" ? "AccessDenied" : "FileSystem")Exception: \(getNioMessage(error))"
}

private func openLikeNio<Result>(_ open: () throws -> Result) throws -> Result {
  do {
    return try open()
  } catch let error as TlaFileError {
    throw TlaEvaluationError(getNioException(error))
  }
}

// TLC writes over the start of a file that it neither truncates nor appends to.
private func openWithOptions(_ files: FileSystem, _ path: String, _ names: [String]) throws
  -> (String) throws -> Void
{
  let unknown = names.first { !openOptions.contains($0) }
  if unknown != nil {
    throw TlaEvaluationError(
      "java.lang.IllegalArgumentException: No enum constant java.nio.file.StandardOpenOption.\(unknown!)"
    )
  }
  if names.contains("READ") {
    throw TlaEvaluationError("java.lang.IllegalArgumentException: READ not allowed")
  }
  let options = Set(names.count == 0 ? ["CREATE", "TRUNCATE_EXISTING"] : names)
  if options.contains("APPEND") && options.contains("TRUNCATE_EXISTING") {
    throw TlaEvaluationError(
      "java.lang.IllegalArgumentException: APPEND + TRUNCATE_EXISTING not allowed")
  }
  if options.contains("DELETE_ON_CLOSE") {
    throw TlaUnsupportedError("IOUtils!Serialize does not support DELETE_ON_CLOSE")
  }
  let existing = try openLikeNio { try files.readFile?(path) }
  if existing == nil && !options.contains("CREATE") && !options.contains("CREATE_NEW") {
    throw TlaEvaluationError("java.nio.file.NoSuchFileException: \(path)")
  }
  if existing != nil && options.contains("CREATE_NEW") {
    throw TlaEvaluationError("java.nio.file.FileAlreadyExistsException: \(path)")
  }
  let kept = existing == nil || options.contains("TRUNCATE_EXISTING") ? [UInt8]() : existing!
  let offset = options.contains("APPEND") ? kept.count : 0
  return { text in
    let bytes = Array(text.utf8)
    var content = [UInt8](repeating: 0, count: max(kept.count, offset + bytes.count))
    content.replaceSubrange(0..<kept.count, with: kept)
    content.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
    try openLikeNio { try files.writeFile?(path, content) }
  }
}

func makeParentDirectory(_ files: FileSystem, _ path: String) throws {
  if path.contains("/") { try files.makeDirectory?(getParentDirectory(path)) }
}

func readBytes(_ files: FileSystem, _ path: String) throws -> [UInt8] {
  let bytes = try files.readFile?(path)
  if bytes == nil { throw TlaEvaluationError("\(path) (No such file or directory)") }
  return bytes!
}

private func readText(_ files: FileSystem, _ path: String) throws -> [UInt16] {
  try decodeJavaUtf8(readBytes(files, path))
}

func createJsonOperators(_ files: FileSystem, _ javaClass: String) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("ToJson", 1) { args in
        .string(rankString(TlaString.get(try toJson(try getValue(args, 0, "ToJson")))))
      },
      "public static tlc2.value.impl.StringValue \(javaClass).toJson(tlc2.value.IValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("ToJsonArray", 1) { args in
        .string(rankString(TlaString.get(try toJsonArray(try getValue(args, 0, "ToJsonArray")))))
      },
      "public static tlc2.value.impl.StringValue \(javaClass).toJsonArray(tlc2.value.IValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("ToJsonObject", 1) { args in
        .string(rankString(TlaString.get(try toJsonObject(try getValue(args, 0, "ToJsonObject")))))
      },
      "public static tlc2.value.impl.StringValue \(javaClass).toJsonObject(tlc2.value.IValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("JsonSerialize", 2) { args in try jsonSerialize(files, args) },
      "public static synchronized tlc2.value.impl.BoolValue \(javaClass).serialize(tlc2.value.impl.StringValue,tlc2.value.impl.Value) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("ndJsonSerialize", 2) { args in try ndJsonSerialize(files, args) },
      "public static synchronized tlc2.value.impl.BoolValue \(javaClass).ndSerialize(tlc2.value.impl.StringValue,tlc2.value.impl.Value) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("JsonDeserialize", 1) { args in try jsonDeserialize(files, args) },
      "public static tlc2.value.IValue \(javaClass).deserialize(tlc2.value.impl.StringValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("ndJsonDeserialize", 1) { args in try ndJsonDeserialize(files, args) },
      "public static tlc2.value.IValue \(javaClass).ndDeserialize(tlc2.value.impl.StringValue) throws java.io.IOException"
    ),
  ]
}

private func jsonSerialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getPath(try getValue(args, 0, "JsonSerialize"))
  let value = try getValue(args, 1, "JsonSerialize")
  if try getSequenceElements(value) == nil, try toRecord(value) == nil {
    throw try createModuleArgumentError("second", "JsonSerialize", "sequence or record", value)
  }
  try makeParentDirectory(files, path)
  try writeConverted({ try files.writeFile?(path, Array($0.utf8)) }, ValueArray([value]), toJson)
  return .boolean(true)
}

private func ndJsonSerialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getPath(try getValue(args, 0, "ndJsonSerialize"))
  let value = try getValue(args, 1, "ndJsonSerialize")
  let elements = try getSequenceElements(value)
  if elements == nil {
    throw try createModuleArgumentError("second", "ndJsonSerialize", "sequence", value)
  }
  try makeParentDirectory(files, path)
  try writeConverted(
    { try files.writeFile?(path, Array($0.utf8)) }, elements!, toNdJsonLine)
  return .boolean(true)
}

private func jsonDeserialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  try fromJson(
    readJson(readText(files, try getPath(try getValue(args, 0, "JsonDeserialize")))))
}

private func ndJsonDeserialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let lines = splitLines(
    try readText(files, try getPath(try getValue(args, 0, "ndJsonDeserialize")))
  ).map(trimJava).filter { !$0.isEmpty }
  let elements = ValueArray()
  for line in lines {
    elements.push(try fromJson(try readJson(line)))
  }
  return .object(createTuple(elements))
}

func serializeNdJson(_ files: FileSystem, _ args: ValueArray) throws -> Value? {
  let third = try getThunk(args, 2, "Serialize")()
  let options = try toRecord(third)
  if options == nil {
    throw try createModuleArgumentError("third", "ndJsonSerialize", "sequence", third)
  }
  if try getStringOption(.object(options!), "format") != "NDJSON" { return nil }
  let payload = try getThunk(args, 0, "Serialize")()
  let elements = try getSequenceElements(payload)
  if elements == nil {
    throw try createModuleArgumentError("first", "Serialize", "sequence", payload)
  }
  let path = try getThunk(args, 1, "Serialize")()
  guard case .string(let pathString) = path else {
    throw try createModuleArgumentError("second", "ndJsonSerialize", "sequence", path)
  }
  let fileOptions = try getFileOptions(.object(options!))
  try checkCharset(fileOptions.charset, "Serialize")
  try writeConverted(
    try openWithOptions(files, pathString.text, fileOptions.names),
    elements!,
    toNdJsonLine,
    { error in TlaEvaluationError(try formatJavaException(error)) })
  return .boolean(true)
}

private func createProcessResult(_ exitValue: Int, _ stdout: String, _ stderr: String) throws
  -> FunctionValue
{
  try createTlcRecord([
    (TlaString.get("exitValue"), .number(exitValue)),
    (TlaString.get("stdout"), .string(rankString(TlaString.get(stdout)))),
    (TlaString.get("stderr"), .string(rankString(TlaString.get(stderr)))),
  ])
}

private func getParameterFailureCause(_ error: any Error) throws -> String {
  if isStackOverflow(error) || error is TlaStackOverflowError {
    return "java.lang.StackOverflowError"
  }
  if let error = error as? TlaEvaluationError { return try formatJavaException(error) }
  throw error
}

private func swallowParameterFailure(_ name: String, _ error: any Error, _ mark: TraceMark?) throws
  -> FunctionValue
{
  let cause = try getParameterFailureCause(error)
  dropFingerprint(mark)
  return try createProcessResult(1, "", "\(name) error invalid parameters: \(cause)")
}

private func evaluateText<Parameters>(_ operator: TextOperator<Parameters>) throws
  -> FunctionValue?
{
  let mark = markTrace()
  let options: Value
  do {
    options = try `operator`.getOptions()
    if getJavaClassName(options) != "RecordValue" {
      throw createValueCastError(options, "RecordValue")
    }
  } catch {
    return try swallowParameterFailure(`operator`.name, error, mark)
  }
  if try getStringOption(options, "format") != "TXT" { return nil }
  let parameters: Parameters
  do {
    parameters = try `operator`.getParameters(options)
  } catch {
    return try swallowParameterFailure(`operator`.name, error, mark)
  }
  do {
    return try createProcessResult(0, `operator`.run(parameters), "")
  } catch let error as TlaEvaluationError {
    return try createProcessResult(
      1, "", "\(`operator`.name) error \(`operator`.fileStage): \(try error.message)")
  }
}

func serializeText(_ files: FileSystem, _ args: ValueArray) throws -> FunctionValue? {
  let getOptions = try getThunk(args, 2, "Serialize")
  return try evaluateText(
    TextOperator<WriteParameters>(
      name: "Serialize",
      fileStage: "writing to the file",
      getOptions: getOptions,
      getParameters: { options in
        let payload = try toStringValue(try getThunk(args, 0, "Serialize")())
        let path = try toStringValue(try getThunk(args, 1, "Serialize")())
        let fileOptions = try getFileOptions(options)
        return WriteParameters(
          payload: payload, path: path, charset: fileOptions.charset, names: fileOptions.names)
      },
      run: { parameters in
        try checkCharset(parameters.charset, "Serialize")
        try openWithOptions(files, parameters.path, parameters.names)(parameters.payload)
        return "Finish writing to the file with success!"
      }))
}

private func createMalformedInputError(_ length: Int) -> TlaEvaluationError {
  TlaEvaluationError("java.nio.charset.MalformedInputException: Input length = \(length)")
}

private func readLikeNio(_ files: FileSystem, _ path: String) throws -> [UInt8]? {
  do {
    return try files.readFile?(path)
  } catch let error as TlaFileError where error.code == "EISDIR" {
    throw TlaEvaluationError("java.io.IOException: \(error.reason)")
  }
}

func deserializeText(_ files: FileSystem, _ args: ValueArray) throws -> FunctionValue? {
  let getOptions = try getThunk(args, 1, "Deserialize")
  return try evaluateText(
    TextOperator<ReadParameters>(
      name: "Deserialize",
      fileStage: "reading from the file",
      getOptions: getOptions,
      getParameters: { options in
        ReadParameters(
          path: try toStringValue(try getThunk(args, 0, "Deserialize")()),
          charset: try getStringOption(options, "charset"))
      },
      run: { parameters in
        try checkCharset(parameters.charset, "Deserialize")
        let bytes = try openLikeNio { try readLikeNio(files, parameters.path) }
        if bytes == nil {
          throw TlaEvaluationError("java.nio.file.NoSuchFileException: \(parameters.path)")
        }
        return String(
          decoding: try decodeJavaUtf8(bytes!, createMalformedInputError), as: UTF16.self)
      }))
}

private let textParameters =
  "tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel"

func createDeserializeOperator(_ evaluate: @escaping (ValueArray, Context?) throws -> Value)
  -> Builtin
{
  let builtin = defineLazyOperator("Deserialize", 2, evaluate)
  builtin.isStateLevel = false
  return overrideWithJava(
    builtin,
    "public static synchronized tlc2.value.impl.Value tlc2.overrides.IOUtils.textDeserialize(\(textParameters))"
  )
}

func createSerializeOperator(
  _ javaClass: String, _ evaluate: @escaping (ValueArray, Context?) throws -> Value
) -> Builtin {
  let builtin = defineLazyOperator("Serialize", 3, evaluate)
  builtin.isStateLevel = false
  return overrideWithJava(
    builtin,
    "public static synchronized tlc2.value.impl.Value \(javaClass).textSerialize(\(textParameters))"
  )
}

func createIoUtilsOperators(_ files: FileSystem, _ evaluateReplaced: @escaping EvaluateReplaced)
  -> [Builtin]
{
  [
    createSerializeOperator("tlc2.module.Json") { args, context in
      try serializeNdJson(files, args) ?? evaluateReplaced("Serialize", args, context)
    }
  ]
}
