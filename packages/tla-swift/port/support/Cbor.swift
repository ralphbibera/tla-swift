/// tla-ts src/cbor.ts

private enum MajorType {
  static let unsigned = 0
  static let negative = 1
  static let bytes = 2
  static let text = 3
  static let array = 4
  static let map = 5
  static let tag = 6
  static let simple = 7
}

private let modelValueTag = 39
private let setTag = 258
private let functionTag = 33000

private func formatForError(_ value: Value) throws -> String {
  prettyPrint(try formatValue(value))
}

private func getFunctionValue(_ functionValue: FunctionValue) throws -> FunctionValue {
  if let elements = try getSequenceElements(.object(functionValue)) { return createTuple(elements) }
  for key in functionValue.domain {
    guard case .string = key else { return functionValue }
  }
  // TLC's CBOR.Encoder converts a record to a function and back, and both conversions count as evaluations.
  let record =
    getFunctionClass(.object(functionValue)) == .record
    ? try toFunctionRecord(functionValue)
    : (try toTlcRecord(.object(functionValue))) ?? functionValue
  return createSortedRecord(record.domain, record.range)
}

private func compareUnsigned(_ left: [UInt8], _ right: [UInt8]) -> Int {
  let length = min(left.count, right.count)
  for index in 0..<length {
    if left[index] != right[index] { return Int(left[index]) - Int(right[index]) }
  }
  return left.count - right.count
}

private func isEqualBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
  compareUnsigned(left, right) == 0
}

private func getSetElements(_ value: Value) throws -> ValueArray {
  if case .object(let object) = value, object.kind == .mixedSet {
    return object.asMixedSet.elements
  }
  return try toChargedFiniteSet(value).elements
}

private final class Encoder {
  private var bytes: [UInt8] = []
  private let operatorName: String

  private init(_ operatorName: String) {
    self.operatorName = operatorName
  }

  static func encode(_ value: Value, _ operatorName: String) throws -> [UInt8] {
    let encoder = Encoder(operatorName)
    try encoder.writeValue(value)
    return encoder.bytes
  }

  private func writeValue(_ value: Value) throws {
    switch value {
    case .number(let number):
      try writeInteger(number)
      return
    case .boolean(let boolean):
      writeBytes([boolean ? 0xf5 : 0xf4])
      return
    case .string(let string):
      return try writeText(string)
    case .object(let object):
      if object.kind == .modelValue {
        writeHead(MajorType.tag, modelValueTag)
        return try writeText(object.asModelValue.name)
      }
      if object.kind == .lazyFunction {
        if try !isFiniteSetLikeTlc(object.asLazyFunction.domain) {
          throw try createCannotEncodeError(
            "a function with the infinite domain", object.asLazyFunction.domain)
        }
        return try writeFunction(try toFunctionRecord(object))
      }
      if object.kind == .function {
        return try getFunctionClass(value) == .tuple
          ? writeArray(object.asFunction.range)
          : writeFunction(try toFunctionRecord(object))
      }
      if try isTlcEnumerable(value) {
        if try !isFiniteSetLikeTlc(value) {
          throw try createCannotEncodeError("an infinite set", value)
        }
        return try writeSet(try getSetElements(value))
      }
      throw try createCannotEncodeError(getKindString(value), value)
    }
  }

  private func writeFunction(_ functionValue: FunctionValue) throws {
    let form = try getFunctionValue(functionValue)
    let functionClass = getFunctionClass(.object(form))
    if functionClass == .tuple { return try writeArray(form.range) }
    let isRecord = functionClass == .record
    let keys = try encodeEach(form.domain)
    let order = try ArraySort.sort(Array(0..<keys.count)) { left, right in
      compareUnsigned(keys[left], keys[right])
    }
    if !isRecord { writeHead(MajorType.tag, functionTag) }
    writeHead(isRecord ? MajorType.map : MajorType.array, keys.count)
    for index in order {
      if !isRecord { writeHead(MajorType.array, 2) }
      writeBytes(keys[index])
      try writeValue(form.range[index])
    }
  }

  private func writeArray(_ elements: ValueArray) throws {
    writeHead(MajorType.array, elements.length)
    for element in elements { try writeValue(element) }
  }

  private func writeSet(_ elements: ValueArray) throws {
    var items = try ArraySort.sort(try encodeEach(elements), compareUnsigned)
    var count = 0
    for item in items {
      if count == 0 || !isEqualBytes(item, items[count - 1]) {
        items[count] = item
        count += 1
      }
    }
    writeHead(MajorType.tag, setTag)
    writeHead(MajorType.array, count)
    for item in items[..<count] { writeBytes(item) }
  }

  private func encodeEach(_ values: ValueArray) throws -> [[UInt8]] {
    try values.items.map { try Encoder.encode($0, operatorName) }
  }

  private func writeInteger(_ value: Int) {
    if value >= 0 { return writeHead(MajorType.unsigned, value) }
    writeHead(MajorType.negative, -1 - value)
  }

  private func writeText(_ text: TlaString) throws {
    if Array(text.text.utf16) != text.units {
      throw TlaModuleError(
        "\(operatorName) cannot encode a string that contains an unpaired UTF-16 surrogate.")
    }
    let utf8 = Array(text.text.utf8)
    writeHead(MajorType.text, utf8.count)
    writeBytes(utf8)
  }

  private func writeHead(_ major: Int, _ argument: Int) {
    let initial = major << 5
    if argument < 24 {
      bytes.append(UInt8(initial | argument))
      return
    }
    if argument <= 0xff {
      bytes.append(UInt8(initial | 24))
      bytes.append(UInt8(argument))
      return
    }
    if argument <= 0xffff {
      bytes.append(UInt8(initial | 25))
      bytes.append(UInt8(argument >> 8))
      bytes.append(UInt8(argument & 0xff))
      return
    }
    bytes.append(UInt8(initial | 26))
    bytes.append(UInt8(argument >> 24))
    bytes.append(UInt8((argument >> 16) & 0xff))
    bytes.append(UInt8((argument >> 8) & 0xff))
    bytes.append(UInt8(argument & 0xff))
  }

  private func writeBytes(_ bytes: [UInt8]) {
    for byte in bytes { self.bytes.append(byte) }
  }

  private func createCannotEncodeError(_ kind: String, _ value: Value) throws -> TlaModuleError {
    TlaModuleError("\(operatorName) cannot encode \(kind):\n\(try formatForError(value))")
  }
}

private final class Decoder {
  private let input: [UInt8]
  private let prefix: String
  private var position = 0
  private var owed = 0
  private var modelValues: [TlaString: ModelValue]?

  init(_ input: [UInt8], _ prefix: String) {
    self.input = input
    self.prefix = prefix
  }

  func readDocument() throws -> Value {
    let value = try readItem()
    if position != input.count {
      throw createError(position, "there are bytes after the first CBOR data item")
    }
    return value
  }

  private func readItem() throws -> Value {
    let start = position
    let initial = try readInitial()
    let major = initial >> 5
    if major == MajorType.simple { return try readSimple(start, initial & 0x1f) }
    let argument = try readArgument(start, major, initial & 0x1f)
    switch major {
    case MajorType.unsigned, MajorType.negative:
      return try readInteger(start, argument, major == MajorType.negative)
    case MajorType.bytes:
      throw createError(start, "a byte string has no TLA+ counterpart")
    case MajorType.text:
      return .string(rankString(try readText(start, argument)))
    case MajorType.array:
      return .object(createTuple(try readItems(try checkCount(start, argument, 1))))
    case MajorType.map:
      let count = try checkCount(start, argument, 2)
      let keys = ValueArray()
      let values = ValueArray()
      owed += 2 * count
      for _ in 0..<count {
        keys.push(try readMember())
        values.push(try readMember())
      }
      return try buildFunction(start, keys, values)
    default:
      return try readTagged(start, argument)
    }
  }

  private func readSimple(_ start: Int, _ additional: Int) throws -> Value {
    switch additional {
    case 20:
      return .boolean(false)
    case 21:
      return .boolean(true)
    case 22:
      throw createError(start, "null has no TLA+ counterpart")
    case 23:
      throw createError(start, "undefined has no TLA+ counterpart")
    case 25, 26, 27:
      throw createError(start, "TLC cannot represent a floating-point number")
    case 28, 29, 30, 31:
      throw createNotWellFormedError(start)
    default:
      throw createError(start, "a CBOR simple value has no TLA+ counterpart")
    }
  }

  private func readTagged(_ start: Int, _ tag: UInt64) throws -> Value {
    if tag == UInt64(modelValueTag) {
      let textStart = position
      let initial = try readInitial()
      if initial >> 5 != MajorType.text {
        throw createError(start, "tag 39 must enclose a text string")
      }
      return .object(
        try getModelValue(
          start,
          try readText(textStart, try readArgument(textStart, MajorType.text, initial & 0x1f))))
    }
    if tag == UInt64(setTag) {
      return try buildSet(
        start,
        try readItems(try readArrayHead(start, "tag 258 must enclose an array")))
    }
    if tag == UInt64(functionTag) {
      let complaint = "tag \(functionTag) must enclose an array of [key, value] arrays"
      let count = try readArrayHead(start, complaint)
      let keys = ValueArray()
      let values = ValueArray()
      owed += count
      for _ in 0..<count {
        owed -= 1
        if try readArrayHead(start, complaint) != 2 {
          throw createError(start, complaint)
        }
        owed += 2
        keys.push(try readMember())
        values.push(try readMember())
      }
      return try buildFunction(start, keys, values)
    }
    throw createError(start, "tag \(tag) has no TLA+ counterpart")
  }

  private func readArrayHead(_ start: Int, _ complaint: String) throws -> Int {
    let headStart = position
    let initial = try readInitial()
    if initial >> 5 != MajorType.array { throw createError(start, complaint) }
    return try checkCount(
      headStart, try readArgument(headStart, MajorType.array, initial & 0x1f), 1)
  }

  private func buildFunction(_ start: Int, _ keys: ValueArray, _ values: ValueArray) throws
    -> Value
  {
    let order = try getDistinctOrder(start, keys, "key")
    return .object(
      try getFunctionValue(
        createSortedFunction(
          ValueArray(order.map { keys[$0] }),
          ValueArray(order.map { values[$0] }))))
  }

  private func buildSet(_ start: Int, _ elements: ValueArray) throws -> Value {
    let order = try getDistinctOrder(start, elements, "element")
    return .object(createSortedSet(ValueArray(order.map { elements[$0] })))
  }

  private func getDistinctOrder(_ start: Int, _ items: ValueArray, _ what: String) throws
    -> [Int]
  {
    let order = try ArraySort.sort(Array(0..<items.length)) { left, right in
      do {
        return try compareValues(items[left], items[right])
      } catch is TlaEvaluationError {
        throw createError(
          start,
          "TLC cannot compare the \(what)s \(try formatForError(items[min(left, right)])) and \(try formatForError(items[max(left, right)]))"
        )
      }
    }
    var index = 1
    while index < order.count {
      if try compareValues(items[order[index - 1]], items[order[index]]) == 0 {
        throw createError(
          start,
          "the \(what) \(try formatForError(items[order[index]])) occurs twice")
      }
      index += 1
    }
    return order
  }

  private func readInteger(_ start: Int, _ argument: UInt64, _ isNegative: Bool) throws -> Value {
    if argument > 2_147_483_647 {
      let number =
        !isNegative
        ? "\(argument)"
        : argument == UInt64.max ? "-18446744073709551616" : "-\(argument + 1)"
      throw createError(
        start,
        "the integer \(number) is outside TLC's range -2147483648..2147483647")
    }
    let value = Int(argument)
    return .number(isNegative ? -1 - value : value)
  }

  private func readText(_ start: Int, _ length: UInt64) throws -> TlaString {
    let count = try checkCount(start, length, 1)
    let units = try decodeJavaUtf8(Array(input[position..<(position + count)])) { _ in
      self.createError(start, "a text string is not valid UTF-8")
    }
    position += count
    return TlaString.get(units)
  }

  private func getModelValue(_ start: Int, _ name: TlaString) throws -> ModelValue {
    if modelValues == nil {
      modelValues = Dictionary(uniqueKeysWithValues: getModelValues().map { ($0.name, $0) })
    }
    let modelValue = modelValues![name]
    if modelValue == nil {
      throw TlaModuleError(
        "\(getMessage(start, "the model value \(name.text) is not defined in the model")) Declare it in the .cfg or create it with TLCExt!TLCModelValue(\"\(name.text)\")."
      )
    }
    return modelValue!
  }

  private func readItems(_ count: Int) throws -> ValueArray {
    owed += count
    let items = ValueArray()
    for _ in 0..<count { items.push(try readMember()) }
    return items
  }

  private func readMember() throws -> Value {
    owed -= 1
    return try readItem()
  }

  private func readInitial() throws -> Int {
    if position == input.count {
      throw createError(position, "the input ends inside a CBOR data item")
    }
    let initial = Int(input[position])
    position += 1
    return initial
  }

  private func readArgument(_ start: Int, _ major: Int, _ additional: Int) throws -> UInt64 {
    if additional < 24 { return UInt64(additional) }
    if additional == 31 && MajorType.bytes <= major && major <= MajorType.map {
      throw createError(start, "indefinite-length items are not supported")
    }
    if additional > 27 { throw createNotWellFormedError(start) }
    let size = 1 << (additional - 24)
    if input.count - position < size {
      throw createError(start, "the input ends inside a CBOR data item")
    }
    var argument: UInt64 = 0
    for _ in 0..<size {
      argument = (argument << 8) | UInt64(input[position])
      position += 1
    }
    return argument
  }

  private func checkCount(_ start: Int, _ count: UInt64, _ minimumBytesPerItem: Int) throws
    -> Int
  {
    let available = (input.count - position - owed) / minimumBytesPerItem
    if available < 0 || count > UInt64(available) {
      throw createError(start, "the input ends inside a CBOR data item")
    }
    return Int(count)
  }

  private func createNotWellFormedError(_ start: Int) -> TlaModuleError {
    let hexadecimal = String(input[start], radix: 16)
    return createError(
      start,
      "the initial byte 0x\((hexadecimal.count < 2 ? "0" : "") + hexadecimal) is not well-formed")
  }

  private func createError(_ offset: Int, _ problem: String) -> TlaModuleError {
    TlaModuleError(getMessage(offset, problem))
  }

  private func getMessage(_ offset: Int, _ problem: String) -> String {
    "\(prefix): \(problem) at byte \(offset)."
  }
}

private func createNotBytesError(_ value: Value) throws -> TlaModuleError {
  TlaModuleError(
    "The argument of FromCBOR should be a sequence of integers in 0..255, but instead it is:\n\(try formatForError(value))"
  )
}

private func toCbor(_ args: ValueArray) throws -> Value {
  let bytes = try Encoder.encode(try getValue(args, 0, "ToCBOR"), "ToCBOR")
  return .object(createTuple(ValueArray(bytes.map { .number(Int($0)) })))
}

private func fromCbor(_ args: ValueArray) throws -> Value {
  let bytes = try getValue(args, 0, "FromCBOR")
  guard let elements = try getSequenceElements(bytes) else {
    throw try createNotBytesError(bytes)
  }
  var input: [UInt8] = []
  for element in elements {
    var byte = -1
    if case .number(let number) = element { byte = number }
    if byte < 0 || byte > 255 { throw try createNotBytesError(bytes) }
    input.append(UInt8(byte))
  }
  return try Decoder(input, "FromCBOR").readDocument()
}

private func cborSerialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getValue(args, 0, "CBORSerialize")
  guard case .string(let string) = path else {
    throw try createModuleArgumentError("first", "CBORSerialize", "string", path)
  }
  let text = string.text
  let bytes = try Encoder.encode(try getValue(args, 1, "CBORSerialize"), "CBORSerialize")
  do {
    try makeParentDirectory(files, text)
    try files.writeFile?(text, bytes)
  } catch let error as TlaFileError {
    throw TlaModuleError(
      "CBORSerialize could not write \(text): \(getNioException(error)).")
  }
  return .boolean(true)
}

private func cborDeserialize(_ files: FileSystem, _ args: ValueArray) throws -> Value {
  let path = try getValue(args, 0, "CBORDeserialize")
  guard case .string(let string) = path else {
    throw TlaModuleError(
      "The argument of CBORDeserialize should be a string, but instead it is:\n\(try formatForError(path))"
    )
  }
  let text = string.text
  let bytes: [UInt8]?
  do {
    bytes = try files.readFile.flatMap { try $0(text) }
  } catch let error as TlaFileError {
    throw TlaModuleError(
      "CBORDeserialize could not read \(text): \(getNioException(error)).")
  }
  guard let bytes else {
    throw TlaModuleError(
      "CBORDeserialize could not read \(text): the file does not exist.")
  }
  return try Decoder(bytes, "CBORDeserialize could not read \(text)").readDocument()
}

func createCborOperators(_ files: FileSystem) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("ToCBOR", 1) { args in try toCbor(args) },
      "public static tlc2.value.impl.TupleValue tlc2.overrides.CBOR.toCBOR(tlc2.value.impl.Value)"
    ),
    overrideWithJava(
      defineOperator("FromCBOR", 1) { args in try fromCbor(args) },
      "public static tlc2.value.impl.Value tlc2.overrides.CBOR.fromCBOR(tlc2.value.impl.Value)"
    ),
    overrideWithJava(
      defineOperator("CBORSerialize", 2) { args in try cborSerialize(files, args) },
      "public static tlc2.value.impl.BoolValue tlc2.overrides.CBOR.serialize(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ),
    overrideWithJava(
      defineOperator("CBORDeserialize", 1) { args in try cborDeserialize(files, args) },
      "public static tlc2.value.impl.Value tlc2.overrides.CBOR.deserialize(tlc2.value.impl.Value)"
    ),
  ]
}
