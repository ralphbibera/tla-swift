/// tla-ts src/tlc/value-stream.ts, lines 1-720

/// An error of zlib with Node's code, such as Z_BUF_ERROR or Z_DATA_ERROR, and Node's message.
struct ZlibError: Error {
  let code: String
  let message: String
}

/// The zlib calls of Node that this file uses.
struct Zlib {
  /// gzipSync with the options of the TypeScript call at line 641
  let gzipSync: ([UInt8]) throws -> [UInt8]
  /// crc32(data, value); value is 0 where the TypeScript passes none
  let crc32: (_ data: [UInt8], _ value: UInt32) -> UInt32
  /// inflateRawSync with finishFlush Z_SYNC_FLUSH: gives the output of a truncated prefix too
  let inflateRawPrefix: ([UInt8]) throws -> [UInt8]
  /// inflateRawSync with info: true; bytesWritten is engine.bytesWritten, the compressed bytes read
  let inflateRaw: ([UInt8]) throws -> (output: [UInt8], bytesWritten: Int)
}

nonisolated(unsafe) let zlib = nodeZlib

private enum GzipHeader {
  case header(end: Int)
  case malformed(message: String)
  case cutShort
}

private enum Member {
  case complete(output: [UInt8], end: Int)
  case failed(output: [UInt8], failure: TlaEvaluationError)

  var output: [UInt8] {
    switch self {
    case .complete(let output, _), .failed(let output, _): return output
    }
  }
}

private enum Handle {
  case name(name: TlaString)
  case value(value: Value)
}

private struct CompositeFrame {
  let index: Int
  let length: Int
  let values: ValueArray
}

private final class RecordFrame {
  let composite: CompositeFrame
  var names: [TlaString]

  init(_ composite: CompositeFrame, _ names: [TlaString]) {
    self.composite = composite
    self.names = names
  }
}

private struct FunctionFrame {
  let composite: CompositeFrame
  let domain: ValueArray
}

private struct IntervalFrame {
  let composite: CompositeFrame
  let low: Int
  let high: Int
}

private typealias ElementFrame = CompositeFrame

private enum Frame {
  case record(RecordFrame)
  case function(FunctionFrame)
  case interval(IntervalFrame)
  case set(ElementFrame)
  case tuple(ElementFrame)

  var composite: CompositeFrame {
    switch self {
    case .record(let frame): return frame.composite
    case .function(let frame): return frame.composite
    case .interval(let frame): return frame.composite
    case .set(let frame), .tuple(let frame): return frame
    }
  }
}

private let gzipMagic = 0x8b1f

private let gzipFlags: (headerCrc: UInt8, extra: UInt8, name: UInt8, comment: UInt8) =
  (2, 4, 8, 16)

private let gzipBufferSize = 512

private let streamBufferSize = 8192

private let handleTableSize = 16

private let tags = (
  boolean: 0,
  integer: 1,
  string: 3,
  record: 4,
  set: 5,
  tuple: 7,
  function: 9,
  modelValue: 21,
  interval: 23,
  handle: 26
)

private let unsortedDomain = 2

private enum ActionContextStep: Equatable {
  case name(String)
  case index(Int)
}

private let actionContextPath: [ActionContextStep] = [
  .name("counterexample"), .name("action"), .name("element"), .index(1), .name("context"),
]

private func getInnerDepth(_ depth: Int, _ step: ActionContextStep) -> Int {
  depth >= 0 && getItem(actionContextPath, depth) == step ? depth + 1 : -1
}

private struct SerializerOptions {
  let createPickleError: (Value) throws -> any Error
  var checkText: ((String) throws -> Void)? = nil
  let variableNames: [String]
}

private func serializeValue(_ value: Value, _ options: SerializerOptions) throws -> [UInt8] {
  var bytes = [UInt8](repeating: 0, count: streamBufferSize)
  var length = 0
  let objectHandles = OrderedMap<ValueIdentity, Int>()
  let nameHandles = OrderedMap<TlaString, Int>()
  var handleCount = 0
  let modelValues = getModelValues()
  func reserveBytes(_ count: Int) {
    if length + count <= bytes.count { return }
    var grown = [UInt8](repeating: 0, count: max(bytes.count * 2, length + count))
    grown.replaceSubrange(0..<bytes.count, with: bytes)
    bytes = grown
  }
  func writeByte(_ byte: Int) {
    reserveBytes(1)
    bytes[length] = UInt8(truncatingIfNeeded: byte)
    length += 1
  }
  func writeShort(_ short: Int) {
    reserveBytes(2)
    bytes[length] = UInt8(truncatingIfNeeded: short >> 8)
    length += 1
    bytes[length] = UInt8(truncatingIfNeeded: short)
    length += 1
  }
  func writeInt(_ int: Int) {
    reserveBytes(4)
    bytes[length] = UInt8(truncatingIfNeeded: int >> 24)
    length += 1
    bytes[length] = UInt8(truncatingIfNeeded: int >> 16)
    length += 1
    bytes[length] = UInt8(truncatingIfNeeded: int >> 8)
    length += 1
    bytes[length] = UInt8(truncatingIfNeeded: int)
    length += 1
  }
  func writeNat(_ nat: Int) {
    nat > 0x7fff ? writeInt(-nat) : writeShort(nat)
  }
  func writeString(_ text: TlaString) throws {
    try options.checkText?(text.text)
    writeByte(tags.string)
    writeInt(0)
    writeInt(options.variableNames.firstIndex { $0.utf16.elementsEqual(text.units) } ?? -1)
    writeInt(text.length)
    reserveBytes(text.length)
    for index in 0..<text.length {
      bytes[length] = UInt8(truncatingIfNeeded: text.units[index])
      length += 1
    }
  }
  func writeHandle(_ index: Int) {
    writeByte(tags.handle)
    writeNat(index)
  }
  func write(_ inner: Value, _ depth: Int = -1) throws {
    if case .boolean(let boolean) = inner {
      writeByte(tags.boolean)
      writeByte(boolean ? 1 : 0)
      return
    }
    if case .number(let number) = inner {
      writeByte(tags.integer)
      writeInt(number)
      return
    }
    if case .string(let text) = inner {
      handleCount += 1
      try writeString(text)
      return
    }
    if case .object(let object) = inner {
      if object.kind == .modelValue {
        writeByte(tags.modelValue)
        writeShort(modelValues.firstIndex { $0 === object } ?? -1)
        return
      }
      if object.kind == .interval {
        writeByte(tags.interval)
        writeInt(object.asInterval.low)
        writeInt(object.asInterval.high)
        return
      }
      if object.kind == .infiniteSet || object.kind == .sequenceSet || object.kind == .operator {
        throw try options.createPickleError(inner)
      }
      let handle = objectHandles.get(ValueIdentity(inner))
      if let handle {
        writeHandle(handle)
        return
      }
      let index = handleCount
      handleCount += 1
      objectHandles.set(ValueIdentity(inner), index)
      if isSetValue(inner) {
        let elements = try convertAndCacheSet(inner).elements
        writeByte(tags.set)
        // Deviation from TLC: SetEnumValue#write and FcnRcdValue#write mark sorted elements, but TLC orders strings by their first use, so another run that trusts the mark can miss an element.
        writeInt(-elements.length)
        for element in elements { try write(element, getInnerDepth(depth, .name("element"))) }
        return
      }
      let functionValue = try toFiniteFunction(inner)
      let functionClass = getFunctionClass(inner)
      if functionClass == .tuple {
        writeByte(tags.tuple)
        writeNat(functionValue.range.length)
        for (index, element) in functionValue.range.enumerated() {
          try write(element, getInnerDepth(depth, .index(index)))
        }
        return
      }
      if functionClass == .record {
        let isContext = depth == actionContextPath.count
        // Deviation from TLC: _TLCTrace#ioSerialize can't fingerprint an operator a split action binds in its context, so TLC fails _TLCTraceSilent and leaves the trace file empty.
        let fields = functionValue.domain.enumerated().flatMap { index, _ -> [Int] in
          let field = functionValue.range[index]
          return isContext && field.kind == .operator ? [] : [index]
        }
        writeByte(tags.record)
        writeInt(fields.count)
        for index in fields {
          let fieldName: TlaString
          switch functionValue.domain[index] {
          case .boolean(let value): fieldName = TlaString.get(value ? "true" : "false")
          case .number(let value): fieldName = TlaString.get(String(value))
          case .string(let value): fieldName = value
          case .object: fieldName = TlaString.get("[object Object]")
          }
          let nameHandle = nameHandles.get(fieldName)
          switch nameHandle {
          case nil:
            let index = handleCount
            handleCount += 1
            nameHandles.set(fieldName, index)
            try writeString(fieldName)
          case .some(let nameHandle):
            writeHandle(nameHandle)
          }
          try write(functionValue.range[index], getInnerDepth(depth, .name(fieldName.text)))
        }
        return
      }
      writeByte(tags.function)
      writeNat(functionValue.domain.length)
      let interval = getDomainInterval(functionValue.domain)
      if let interval {
        writeByte(0)
        writeInt(interval.low)
        writeInt(interval.high)
        for element in functionValue.range { try write(element) }
        return
      }
      writeByte(unsortedDomain)
      for (index, key) in functionValue.domain.enumerated() {
        try write(key)
        try write(functionValue.range[index])
      }
    }
  }
  try write(value, 0)
  return Array(bytes.prefix(length))
}

// Deviation from TLC: GZIPInputStream and BufferedDataInputStream throw an EOFException without a message, so TLC prints its stack trace.
private func createCutShortError(_ source: String) -> TlaCorruptTraceError {
  TlaCorruptTraceError("The \(source) is cut short.")
}

private func readUShort(_ bytes: [UInt8], _ position: Int) -> Int {
  Int(getItem(bytes, position) ?? 0) | (Int(getItem(bytes, position + 1) ?? 0) << 8)
}

private func readUInt(_ bytes: [UInt8], _ position: Int) -> Int {
  readUShort(bytes, position) | (readUShort(bytes, position + 2) << 16)
}

private func readGzipHeader(_ bytes: [UInt8], _ start: Int) -> GzipHeader {
  let cutShort = GzipHeader.cutShort
  if start + 2 > bytes.count { return cutShort }
  if readUShort(bytes, start) != gzipMagic {
    return .malformed(message: "Not in GZIP format")
  }
  if start + 3 > bytes.count { return cutShort }
  if bytes[start + 2] != 8 {
    return .malformed(message: "Unsupported compression method")
  }
  if start + 10 > bytes.count { return cutShort }
  let flags = bytes[start + 3]
  var end = start + 10
  if flags & gzipFlags.extra != 0 {
    if end + 2 > bytes.count { return cutShort }
    end += 2 + readUShort(bytes, end)
    if end > bytes.count { return cutShort }
  }
  for flag in [gzipFlags.name, gzipFlags.comment] {
    if flags & flag != 0 {
      let terminator = bytes[end...].firstIndex(of: 0) ?? -1
      if terminator == -1 { return cutShort }
      end = terminator + 1
    }
  }
  if flags & gzipFlags.headerCrc != 0 {
    if end + 2 > bytes.count { return cutShort }
    if readUShort(bytes, end) != Int(zlib.crc32(Array(bytes[start..<end]), 0) & 0xffff) {
      return .malformed(message: "Corrupt GZIP header")
    }
    end += 2
  }
  return .header(end: end)
}

private func isZlibError(_ error: Any, _ code: String) -> Bool {
  (error as? ZlibError)?.code == code
}

private func inflatePrefix(_ bytes: [UInt8], _ start: Int, _ end: Int) throws -> [UInt8] {
  try zlib.inflateRawPrefix(Array(bytes[start..<end]))
}

private func hasDataError(_ bytes: [UInt8], _ start: Int, _ end: Int) throws -> Bool {
  do {
    _ = try inflatePrefix(bytes, start, end)
    return false
  } catch {
    if isZlibError(error, "Z_DATA_ERROR") { return true }
    throw error
  }
}

// TLC reads through GZIPInputStream, whose read that meets bad data returns none of it.
private func getOutputBeforeDataError(
  _ bytes: [UInt8], _ start: Int, _ bufferStart: Int
) throws -> [UInt8] {
  var low = start
  var high = bytes.count
  while high - low > 1 {
    let middle = Int((Double(low + high) / 2).rounded(.down))
    if try hasDataError(bytes, start, middle) { high = middle } else { low = middle }
  }
  let chunkStart = max(
    start,
    bufferStart + gzipBufferSize
      * Int((Double(low - bufferStart) / Double(gzipBufferSize)).rounded(.down))
  )
  let chunkOutput = try inflatePrefix(bytes, start, chunkStart).count
  let output = try inflatePrefix(bytes, start, low)
  return Array(
    output.prefix(
      chunkOutput + streamBufferSize
        * Int((Double(output.count - chunkOutput) / Double(streamBufferSize)).rounded(.down))
    )
  )
}

private func inflateMember(_ bytes: [UInt8], _ start: Int, _ bufferStart: Int) throws -> Member {
  do {
    let member = try zlib.inflateRaw(Array(bytes.dropFirst(start)))
    return .complete(output: member.output, end: start + member.bytesWritten)
  } catch let error as ZlibError {
    if isZlibError(error, "Z_BUF_ERROR") {
      return .failed(
        output: try inflatePrefix(bytes, start, bytes.count),
        failure: TlaEvaluationError("Unexpected end of ZLIB input stream")
      )
    }
    if !isZlibError(error, "Z_DATA_ERROR") { throw error }
    return .failed(
      output: try getOutputBeforeDataError(bytes, start, bufferStart),
      failure: TlaEvaluationError(error.message)
    )
  }
}

private struct ValueStream {
  let data: [UInt8]
  let failure: TlaEvaluationError?
}

private func gunzipLikeJava(_ bytes: [UInt8], _ source: String) throws -> ValueStream {
  let header = readGzipHeader(bytes, 0)
  let headerEnd: Int
  switch header {
  case .cutShort: throw createCutShortError(source)
  case .malformed(let message): throw TlaEvaluationError(message)
  case .header(let end): headerEnd = end
  }
  var members: [[UInt8]] = []
  func finish(_ failure: TlaEvaluationError?) -> ValueStream {
    var total = 0
    for member in members { total += member.count }
    var data = [UInt8](repeating: 0, count: total)
    var offset = 0
    for member in members {
      data.replaceSubrange(offset..<(offset + member.count), with: member)
      offset += member.count
    }
    return ValueStream(data: data, failure: failure)
  }
  var start = headerEnd
  var bufferStart = headerEnd
  while true {
    let member = try inflateMember(bytes, start, bufferStart)
    members.append(member.output)
    let trailer: Int
    switch member {
    case .failed(_, let failure): return finish(failure)
    case .complete(_, let end): trailer = end
    }
    if trailer + 4 > bytes.count { return finish(createCutShortError(source)) }
    if readUInt(bytes, trailer) != Int(zlib.crc32(member.output, 0)) {
      return finish(TlaEvaluationError("Corrupt GZIP trailer"))
    }
    if trailer + 8 > bytes.count { return finish(createCutShortError(source)) }
    if readUInt(bytes, trailer + 4) != member.output.count % (1 << 32) {
      return finish(TlaEvaluationError("Corrupt GZIP trailer"))
    }
    let next = readGzipHeader(bytes, trailer + 8)
    guard case .header(let end) = next else { return finish(nil) }
    let bufferEnd = min(
      bytes.count,
      bufferStart + gzipBufferSize
        * Int((Double(trailer - bufferStart) / Double(gzipBufferSize)).rounded(.up))
    )
    if bufferEnd <= end { bufferStart = end }
    start = end
  }
}

private func deserializeValue(_ stream: ValueStream, _ source: String) throws -> Value {
  let data = stream.data
  let failure = stream.failure
  let failureEnd =
    streamBufferSize * max(0, Int((Double(data.count) / Double(streamBufferSize)).rounded(.up)) - 1)
  if let failure, failureEnd == 0 { throw failure }
  let modelValues = getModelValues()
  var handles: [Handle?] = []
  var frames: [Frame] = []
  var capacity = handleTableSize
  var position = 0
  func readUnsignedByte() throws -> UInt8 {
    if position == data.count { throw createCutShortError(source) }
    let byte = data[position]
    position += 1
    if let failure, position == failureEnd { throw failure }
    return byte
  }
  func readByte() throws -> Int {
    Int(Int8(bitPattern: try readUnsignedByte()))
  }
  func readShort() throws -> Int {
    try (readByte() << 8) | Int(readUnsignedByte())
  }
  func readInt() throws -> Int {
    try (readShort() << 16) | (readShort() & 0xffff)
  }
  func readNat() throws -> Int {
    let first = try readShort()
    return first >= 0 ? first : Int(try 0 &- Int32((first << 16) | (readShort() & 0xffff)))
  }
  // Deviation from TLC: createFromExternal allocates an array of the length the file gives before it reads the elements, so a length too large for the heap throws an OutOfMemoryError.
  func checkLength(_ length: Int) throws -> Int {
    if length < 0 { throw TlaEvaluationError(String(length)) }
    return length
  }
  func getIndex() -> Int {
    if handles.count >= capacity { capacity = handles.count * 2 }
    handles.append(nil)
    return handles.count - 1
  }
  func getHandle(_ index: Int) throws -> Handle {
    if index < 0 || index >= capacity {
      throw TlaEvaluationError("Index \(index) out of bounds for length \(capacity)")
    }
    let handle = getItem(handles, index) ?? nil
    // Deviation from TLC: HandleTable#getValue gives null for a value it hasn't read, and TLC fails on it later with a NullPointerException.
    guard let handle else {
      throw TlaCorruptTraceError(
        "The \(source) refers to value \(index) before it defines that value."
      )
    }
    return handle
  }
  func readUniqueString() throws -> TlaString {
    _ = try readInt()
    _ = try readInt()
    let length = try checkLength(readInt())
    var text: [UInt16] = []
    // Deviation from TLC: BufferedDataInputStream#readString sign-extends each byte, so TLC reads a character from U+0080 to U+00FF that its writer kept, such as é, as U+FF80 to U+FFFF.
    for _ in 0..<length { text.append(UInt16(try readUnsignedByte())) }
    return rankString(TlaString.get(text))
  }
  func readFieldName() throws -> TlaString {
    if try readByte() == tags.handle {
      let handle = try getHandle(readNat())
      switch handle {
      case .value(let value):
        throw createClassCastError(
          "tlc2.value.impl.\(getJavaClassName(value))", "util.UniqueString")
      case .name(let name):
        return name
      }
    }
    let index = getIndex()
    let name = try readUniqueString()
    handles[index] = .name(name: name)
    return name
  }
  func openValue() throws -> Value? {
    let kind = try readByte()
    if kind == tags.boolean { return .boolean(try readByte() != 0) }
    if kind == tags.integer { return .number(try readInt()) }
    if kind == tags.string {
      let text = try readUniqueString()
      let index = getIndex()
      handles[index] = .value(value: .string(text))
      return .string(text)
    }
    if kind == tags.modelValue {
      let index = try readShort()
      if index < 0 || index >= modelValues.count {
        throw TlaEvaluationError("Index \(index) out of bounds for length \(modelValues.count)")
      }
      return .object(modelValues[index])
    }
    if kind == tags.interval { return .object(try IntervalValue(readInt(), readInt())) }
    if kind == tags.record {
      let index = getIndex()
      let length = try checkLength(Int(Int32(truncatingIfNeeded: abs(readInt()))))
      frames.append(
        .record(RecordFrame(CompositeFrame(index: index, length: length, values: ValueArray()), []))
      )
      return nil
    }
    if kind == tags.function {
      let index = getIndex()
      let nat = try readNat()
      let isInterval = try readByte() == 0
      let length = try checkLength(nat)
      if !isInterval {
        frames.append(
          .function(
            FunctionFrame(
              composite: CompositeFrame(index: index, length: length, values: ValueArray()),
              domain: ValueArray()
            )))
        return nil
      }
      let low = try readInt()
      let high = try readInt()
      frames.append(
        .interval(
          IntervalFrame(
            composite: CompositeFrame(index: index, length: length, values: ValueArray()),
            low: low,
            high: high
          )))
      return nil
    }
    if kind == tags.set {
      let index = getIndex()
      let length = try checkLength(Int(Int32(truncatingIfNeeded: abs(readInt()))))
      frames.append(.set(ElementFrame(index: index, length: length, values: ValueArray())))
      return nil
    }
    if kind == tags.tuple {
      let index = getIndex()
      let length = try checkLength(readNat())
      frames.append(.tuple(ElementFrame(index: index, length: length, values: ValueArray())))
      return nil
    }
    if kind == tags.handle {
      let handle = try getHandle(readNat())
      switch handle {
      case .name:
        throw createClassCastError("util.UniqueString", "tlc2.value.IValue")
      case .value(let value):
        return value
      }
    }
    throw TlaEvaluationError("ValueInputStream: Can not unpickle a value of kind \(kind)")
  }
  func createComposite(_ frame: Frame) throws -> Value {
    if case .record(let frame) = frame {
      let repeatedName = try getRepeatedKey(ValueArray(frame.names.map(Value.string)))
      // Deviation from TLC: RecordValue#createFromExternal keeps a repeated field, which TLC prints and fails on only where it first sorts the record, such as to fingerprint it.
      if case .string(let repeatedName)? = repeatedName {
        throw TlaCorruptTraceError(
          "Field name \(repeatedName.text) occurs multiple times in record."
        )
      }
      return .object(
        try createRecord(
          frame.names.enumerated().map { offset, name in (name, frame.composite.values[offset]) }
        ))
    }
    if case .function(let frame) = frame {
      let repeatedKey = try getRepeatedKey(frame.domain)
      // Deviation from TLC: FcnRcdValue#createFromExternal keeps the keys as written, so TLC fails on a repeated key only where it first sorts a function marked unnormalized, and matches no state with a function marked normalized whose keys repeat or are out of order.
      if let repeatedKey {
        throw TlaCorruptTraceError(
          try
            "The value\n\(formatValue(repeatedKey))\noccurs multiple times in the function domain."
        )
      }
      return .object(
        try createFunction(
          frame.domain.enumerated().map { offset, key in (key, frame.composite.values[offset]) }
        ))
    }
    if case .interval(let frame) = frame {
      // Deviation from TLC: FcnRcdValue#createFromExternal pairs an interval domain with however many values follow it.
      if max(frame.high - frame.low + 1, 0) != frame.composite.length {
        throw TlaCorruptTraceError(
          "The \(source) holds a function from \(frame.low)..\(frame.high) with \(frame.composite.length) values."
        )
      }
      return .object(
        createSortedFunction(
          getDomainOfInterval(IntervalValue(frame.low, frame.high)),
          frame.composite.values
        ))
    }
    // Deviation from TLC: SetEnumValue#createFromExternal trusts the order of a set marked normalized, so TLC prints one written out of order or with a repeated element as written and matches no state with it.
    if case .set(let frame) = frame { return .object(try createSet(frame.values)) }
    return .object(createTuple(frame.composite.values))
  }
  func addValue(_ frame: Frame, _ value: Value) {
    if case .function(let function) = frame,
      function.domain.length == function.composite.values.length
    {
      function.domain.push(value)
      return
    }
    frame.composite.values.push(value)
  }
  // Deviation from TLC: ValueInputStream#readExternal recurses into each nested value, so a trace nested 10,000 deep overflows TLC's stack and leaks the StackOverflowError's stack trace.
  let value = try openValue()
  if let value { return value }
  while true {
    let frame = frames[frames.count - 1]
    if frame.composite.values.length < frame.composite.length {
      if case .record(let record) = frame { record.names.append(try readFieldName()) }
      let element = try openValue()
      if let element { addValue(frame, element) }
      continue
    }
    _ = frames.popLast()
    let composite = try createComposite(frame)
    handles[frame.composite.index] = .value(value: composite)
    if frames.count == 0 { return composite }
    addValue(frames[frames.count - 1], composite)
  }
}

private func gzip(_ bytes: [UInt8]) throws -> [UInt8] {
  try zlib.gzipSync(bytes)
}

private func createPickleError(_ value: Value) throws -> TlaEvaluationError {
  TlaEvaluationError(
    try "ValueOutputStream: Can not pickle the value\n\(prettyPrint(try formatValue(value)))"
  )
}

private func checkLatinText(_ text: String) throws {
  // Deviation from TLC: BufferedDataOutputStream#writeString keeps the low byte of each character, so TLC reads back another string.
  if text.utf16.contains(where: { $0 > 0xff }) {
    throw TlaUnsupportedError(
      try
        "IOUtils!IOSerialize does not support the characters of \(formatValue(.string(TlaString.get(text))))"
    )
  }
}

func createValueFileOperators(_ files: FileSystem) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("IOSerialize", 3) { args in
        let isCompressed = try getFlag(getValue(args, 2, "IOSerialize"))
        let path = try getPath(getValue(args, 1, "IOSerialize"))
        // Deviation from TLC: IOUtils#ioSerialize opens the file before it converts the value, so a value it can't convert leaves the file cut short.
        let bytes = try serializeValue(
          getValue(args, 0, "IOSerialize"),
          SerializerOptions(
            createPickleError: createPickleError, checkText: checkLatinText, variableNames: [])
        )
        _ = try files.writeFile?(path, isCompressed ? gzip(bytes) : bytes)
        return .boolean(true)
      },
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioSerialize(tlc2.value.IValue,tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineOperator("IODeserialize", 2) { args in
        let isCompressed = try getFlag(getValue(args, 1, "IODeserialize"))
        let path = try getPath(getValue(args, 0, "IODeserialize"))
        let bytes = try readBytes(files, path)
        let source = "file \(path)"
        return try deserializeValue(
          isCompressed ? gunzipLikeJava(bytes, source) : ValueStream(data: bytes, failure: nil),
          source
        )
      },
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioDeserialize(tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException"
    ),
  ]
}

func createTlcTraceOperators(
  _ files: FileSystem, _ getVariableNames: @escaping () throws -> [String]
) -> [Builtin] {
  [
    overrideWithJava(
      defineOperator("_TLCTraceDeserialize", 1) { args in
        let path = try getPath(getValue(args, 0, "_TLCTraceDeserialize"))
        let bytes = try files.readFile?(path)
        let source = "trace file \(path)"
        switch bytes {
        case nil:
          return .object(try createRecord([]))
        case .some(let bytes):
          return try deserializeValue(gunzipLikeJava(bytes, source), source)
        }
      },
      "public static final tlc2.value.IValue tlc2.module._TLCTrace.ioDeserialize(tlc2.value.impl.StringValue) throws java.io.IOException"
    ),
    overrideWithJava(
      defineStateOperator("_TLCTraceSerialize", 2) { args, _ in
        let path = try getPath(getValue(args, 1, "_TLCTraceSerialize"))
        // Deviation from TLC: _TLCTrace#ioSerialize opens the trace file before it fingerprints the value, so a value it can't fingerprint leaves a 20-byte file.
        _ = try files.writeFile?(
          path,
          gzip(
            serializeValue(
              getValue(args, 0, "_TLCTraceSerialize"),
              SerializerOptions(
                createPickleError: createUnfingerprintableError, variableNames: getVariableNames())
            )
          )
        )
        return .boolean(true)
      },
      "public static final tlc2.value.IValue tlc2.module._TLCTrace.ioSerialize(tlc2.value.IValue,tlc2.value.impl.StringValue) throws java.io.IOException"
    ),
  ]
}
