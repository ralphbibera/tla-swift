import Foundation
import CZlib

/// Reads and writes TLC's binary value stream and gzip-wrapped trace files.
enum ValueStream {
  static let tags = (
    boolean: 0, integer: 1, string: 3, record: 4, set: 5, tuple: 7, function: 9,
    modelValue: 21, interval: 23, handle: 26
  )
  static let unsortedDomain = 2
  static let streamBufferSize = 8192

  /// A decoded gzip stream and an optional failure encountered after its readable prefix.
  struct InflatedStream {
    let data: [UInt8]
    let failure: EvaluationError?
  }

  private static let actionContextPath: [Any] = ["counterexample", "action", "element", 1, "context"]

  private enum Step {
    case name(String)
    case index(Int)

    func equals(_ other: Any) -> Bool {
      switch self {
      case .name(let name): return (other as? String) == name
      case .index(let index): return (other as? Int) == index
      }
    }
  }

  private static func innerDepth(_ depth: Int, _ step: Step) -> Int {
    guard depth >= 0, depth < actionContextPath.count, step.equals(actionContextPath[depth])
    else { return -1 }
    return depth + 1
  }

  static func pickleError(_ value: Value) -> EvaluationError {
    EvaluationError("ValueOutputStream: Can not pickle the value\n\(value.printed)")
  }

  static func checkLatinText(_ text: String) throws {
    if text.unicodeScalars.contains(where: { $0.value > 0xff }) {
      throw EvaluationError(
        message: "IOUtils!IOSerialize does not support the characters of \(Value.string(text).printed)",
        isFromModule: true)
    }
  }

  /// Serializes one value into TLC's value stream format.
  static func serialize(
    _ value: Value, variableNames: [String] = [],
    checkText: ((String) throws -> Void)? = nil,
    createPickleError: ((Value) -> Error)? = nil
  ) throws -> [UInt8] {
    let serializer = Serializer(
      variableNames: variableNames, checkText: checkText,
      createPickleError: createPickleError ?? { pickleError($0) },
      modelValues: CheckSession.current.registeredModelValues)
    try serializer.write(value, depth: 0)
    return serializer.bytes
  }

  private final class Serializer {
    var bytes: [UInt8] = []
    private let variableNames: [String]
    private let checkText: ((String) throws -> Void)?
    private let createPickleError: (Value) -> Error
    private let modelValues: [ModelValue]
    private var objectHandles: [ObjectIdentifier: Int] = [:]
    private var nameHandles: [String: Int] = [:]
    private var handleCount = 0

    init(
      variableNames: [String], checkText: ((String) throws -> Void)?,
      createPickleError: @escaping (Value) -> Error, modelValues: [ModelValue]
    ) {
      self.variableNames = variableNames
      self.checkText = checkText
      self.createPickleError = createPickleError
      self.modelValues = modelValues
      bytes.reserveCapacity(ValueStream.streamBufferSize)
    }

    private func writeByte(_ byte: UInt8) {
      bytes.append(byte)
    }

    private func writeShort(_ short: Int16) {
      let bits = UInt16(bitPattern: short)
      bytes.append(UInt8(bits >> 8))
      bytes.append(UInt8(bits & 0xff))
    }

    private func writeInt(_ value: Int32) {
      bytes.append(UInt8((value >> 24) & 0xff))
      bytes.append(UInt8((value >> 16) & 0xff))
      bytes.append(UInt8((value >> 8) & 0xff))
      bytes.append(UInt8(value & 0xff))
    }

    private func writeNat(_ nat: Int) {
      if nat > 0x7fff {
        writeInt(-Int32(nat))
      } else {
        writeShort(Int16(nat))
      }
    }

    private func writeString(_ text: String) throws {
      try checkText?(text)
      writeByte(UInt8(ValueStream.tags.string))
      writeInt(0)
      writeInt(Int32(variableNames.firstIndex(of: text) ?? -1))
      let units = Array(text.utf16)
      writeInt(Int32(units.count))
      for unit in units { bytes.append(UInt8(truncatingIfNeeded: unit)) }
    }

    private func writeHandle(_ index: Int) {
      writeByte(UInt8(ValueStream.tags.handle))
      writeNat(index)
    }

    private func objectIdentifier(of value: Value) -> ObjectIdentifier? {
      switch value {
      case .set(let set): return ObjectIdentifier(set)
      case .tuple(let tuple): return ObjectIdentifier(tuple)
      case .record(let record): return ObjectIdentifier(record)
      case .function(let function): return ObjectIdentifier(function)
      case .lambda(let lambda): return ObjectIdentifier(lambda)
      case .functionSet(let set): return ObjectIdentifier(set)
      case .recordSet(let set): return ObjectIdentifier(set)
      case .tupleSet(let set): return ObjectIdentifier(set)
      case .powerset(let set): return ObjectIdentifier(set)
      case .filtered(let set): return ObjectIdentifier(set)
      case .union(let set): return ObjectIdentifier(set)
      case .intersection(let set): return ObjectIdentifier(set)
      case .difference(let set): return ObjectIdentifier(set)
      case .bigUnion(let set): return ObjectIdentifier(set)
      default: return nil
      }
    }

    func write(_ inner: Value, depth: Int) throws {
      switch inner {
      case .bool(let isTrue):
        writeByte(UInt8(ValueStream.tags.boolean))
        writeByte(isTrue ? 1 : 0)
        return
      case .integer(let number):
        writeByte(UInt8(ValueStream.tags.integer))
        writeInt(number)
        return
      case .string(let string):
        handleCount += 1
        try writeString(string.text)
        return
      case .model(let model):
        writeByte(UInt8(ValueStream.tags.modelValue))
        let index = modelValues.firstIndex { $0.name.text == model.name.text } ?? -1
        writeShort(Int16(truncatingIfNeeded: index))
        return
      case .interval(let interval):
        writeByte(UInt8(ValueStream.tags.interval))
        writeInt(interval.low)
        writeInt(interval.high)
        return
      case .infinite, .operation:
        throw createPickleError(inner)
      default:
        break
      }

      let identifier = objectIdentifier(of: inner)
      if let identifier {
        if let handle = objectHandles[identifier] {
          writeHandle(handle)
          return
        }
        objectHandles[identifier] = handleCount
        handleCount += 1
      }

      switch inner {
      case .set, .functionSet, .recordSet, .tupleSet, .powerset, .filtered, .union, .intersection,
        .difference, .bigUnion:
        let elements = try inner.convertToCachedSet().elements
        writeByte(UInt8(ValueStream.tags.set))
        writeInt(Int32(-elements.count))
        for element in elements {
          try write(element, depth: ValueStream.innerDepth(depth, .name("element")))
        }
      case .tuple(let tuple):
        writeByte(UInt8(ValueStream.tags.tuple))
        writeNat(tuple.elements.count)
        for (index, element) in tuple.elements.enumerated() {
          try write(element, depth: ValueStream.innerDepth(depth, .index(index)))
        }
      case .record(let record):
        let isContext = depth == ValueStream.actionContextPath.count
        var fields: [Int] = []
        for index in record.values.indices {
          if isContext {
            if case .operation = record.values[index] { continue }
          }
          fields.append(index)
        }
        writeByte(UInt8(ValueStream.tags.record))
        writeInt(Int32(fields.count))
        for index in fields {
          let fieldName = record.names[index].text
          if let handle = nameHandles[fieldName] {
            writeHandle(handle)
          } else {
            nameHandles[fieldName] = handleCount
            handleCount += 1
            try writeString(fieldName)
          }
          try write(
            record.values[index], depth: ValueStream.innerDepth(depth, .name(fieldName)))
        }
      case .function(let function):
        try writeFunction(function, depth: depth)
      case .lambda(let lambda):
        try writeFunction(try lambda.convert(), depth: depth)
      default:
        break
      }
    }

    private func writeFunction(_ function: FunctionValue, depth: Int) throws {
      writeByte(UInt8(ValueStream.tags.function))
      if let interval = function.interval {
        writeNat(function.values.count)
        writeByte(0)
        writeInt(interval.low)
        writeInt(interval.high)
        for element in function.values { try write(element, depth: -1) }
        return
      }
      writeNat(function.values.count)
      writeByte(UInt8(ValueStream.unsortedDomain))
      for (key, value) in zip(function.domain, function.values) {
        try write(key, depth: -1)
        try write(value, depth: -1)
      }
    }
  }

  private static func readUShort(_ bytes: [UInt8], _ position: Int) -> Int {
    Int(bytes[position]) | (Int(bytes[position + 1]) << 8)
  }

  private static func readUInt(_ bytes: [UInt8], _ position: Int) -> UInt32 {
    UInt32(readUShort(bytes, position)) | (UInt32(readUShort(bytes, position + 2)) << 16)
  }

  private enum GzipHeader {
    case header(Int)
    case malformed(String)
    case cutShort
  }

  private static func crc32(_ bytes: [UInt8]) -> UInt32 {
    var copy = bytes
    return copy.withUnsafeMutableBufferPointer { buffer in
      UInt32(CZlib.crc32(0, buffer.baseAddress, uInt(buffer.count)))
    }
  }

  private static func readGzipHeader(_ bytes: [UInt8], _ start: Int) -> GzipHeader {
    guard start + 2 <= bytes.count else { return .cutShort }
    guard readUShort(bytes, start) == 0x8b1f else { return .malformed("Not in GZIP format") }
    guard start + 3 <= bytes.count else { return .cutShort }
    guard bytes[start + 2] == 8 else { return .malformed("Unsupported compression method") }
    guard start + 10 <= bytes.count else { return .cutShort }
    let flags = bytes[start + 3]
    var end = start + 10
    if flags & 4 != 0 {
      guard end + 2 <= bytes.count else { return .cutShort }
      end += 2 + readUShort(bytes, end)
      guard end <= bytes.count else { return .cutShort }
    }
    for flag in [UInt8(8), UInt8(16)] where flags & flag != 0 {
      guard let terminator = bytes[end...].firstIndex(of: 0) else { return .cutShort }
      end = terminator + 1
    }
    if flags & 2 != 0 {
      guard end + 2 <= bytes.count else { return .cutShort }
      let actual = readUShort(bytes, end)
      let expected = Int(crc32(Array(bytes[start..<end])) & 0xffff)
      if actual != expected { return .malformed("Corrupt GZIP header") }
      end += 2
    }
    return .header(end)
  }

  private struct RawMember {
    let output: [UInt8]
    let consumed: Int
    let failure: String?
  }

  private static func inflateRaw(_ bytes: [UInt8], start: Int) -> RawMember {
    var stream = z_stream()
    let status = inflateInit2_(
      &stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    guard status == Z_OK else {
      return RawMember(output: [], consumed: 0, failure: "Corrupt GZIP trailer")
    }
    defer { inflateEnd(&stream) }
    var input = Array(bytes[start...])
    var output: [UInt8] = []
    var failure: String?
    var consumed = 0
    input.withUnsafeMutableBufferPointer { inputBuffer in
      stream.next_in = inputBuffer.baseAddress
      stream.avail_in = uInt(inputBuffer.count)
      while true {
        var chunk = [UInt8](repeating: 0, count: 65536)
        var done = false
        chunk.withUnsafeMutableBufferPointer { outputBuffer in
          stream.next_out = outputBuffer.baseAddress
          stream.avail_out = uInt(outputBuffer.count)
          let result = inflate(&stream, Z_NO_FLUSH)
          let produced = outputBuffer.count - Int(stream.avail_out)
          if produced > 0 { output.append(contentsOf: outputBuffer[0..<produced]) }
          switch result {
          case Z_STREAM_END:
            done = true
          case Z_OK:
            break
          case Z_BUF_ERROR:
            if produced == 0 {
              failure = "Unexpected end of ZLIB input stream"
              done = true
            }
          default:
            if let message = stream.msg {
              failure = String(cString: message)
            } else {
              failure = "Corrupt GZIP trailer"
            }
            done = true
          }
        }
        if done { break }
      }
      consumed = inputBuffer.count - Int(stream.avail_in)
    }
    return RawMember(output: output, consumed: consumed, failure: failure)
  }

  /// Decompresses gzip bytes the way Java's GZIPInputStream does, including its
  /// treatment of concatenated members and trailing bytes.
  static func gunzipLikeJava(_ bytes: [UInt8], source: String) throws -> InflatedStream {
    let header = readGzipHeader(bytes, 0)
    switch header {
    case .cutShort: throw EvaluationError("The \(source) is cut short.")
    case .malformed(let message): throw EvaluationError(message)
    case .header(let end):
      var output: [UInt8] = []
      var start = end
      while true {
        let member = inflateRaw(bytes, start: start)
        output.append(contentsOf: member.output)
        if let failure = member.failure {
          return InflatedStream(data: output, failure: EvaluationError(failure))
        }
        let trailer = start + member.consumed
        guard trailer + 4 <= bytes.count else {
          return InflatedStream(
            data: output, failure: EvaluationError("The \(source) is cut short."))
        }
        guard readUInt(bytes, trailer) == crc32(member.output) else {
          return InflatedStream(
            data: output, failure: EvaluationError("Corrupt GZIP trailer"))
        }
        guard trailer + 8 <= bytes.count else {
          return InflatedStream(
            data: output, failure: EvaluationError("The \(source) is cut short."))
        }
        guard readUInt(bytes, trailer + 4) == UInt32(member.output.count) else {
          return InflatedStream(
            data: output, failure: EvaluationError("Corrupt GZIP trailer"))
        }
        let next = readGzipHeader(bytes, trailer + 8)
        guard case .header(let nextEnd) = next else {
          return InflatedStream(data: output, failure: nil)
        }
        start = nextEnd
      }
    }
  }

  /// Compresses bytes into a standard gzip member.
  static func gzip(_ input: [UInt8]) throws -> [UInt8] {
    var stream = z_stream()
    let status = deflateInit2_(
      &stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY,
      ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    guard status == Z_OK else {
      throw EvaluationError("java.io.IOException: gzip initialization failed")
    }
    defer { deflateEnd(&stream) }
    var inputCopy = input
    let bound = Int(deflateBound(&stream, UInt(input.count))) + 64
    var output = [UInt8](repeating: 0, count: max(bound, 64))
    var written = 0
    let result = inputCopy.withUnsafeMutableBufferPointer { inputBuffer in
      output.withUnsafeMutableBufferPointer { outputBuffer in
        stream.next_in = inputBuffer.baseAddress
        stream.avail_in = uInt(inputBuffer.count)
        stream.next_out = outputBuffer.baseAddress
        stream.avail_out = uInt(outputBuffer.count)
        return deflate(&stream, Z_FINISH)
      }
    }
    guard result == Z_STREAM_END else {
      throw EvaluationError("java.io.IOException: gzip compression failed")
    }
    written = Int(stream.total_out)
    return Array(output.prefix(written))
  }

  /// Deserializes one value from an inflated value stream.
  static func deserialize(_ stream: InflatedStream, source: String) throws -> Value {
    try Deserializer(stream: stream, source: source).read()
  }

  private final class Deserializer {
    private enum Handle {
      case name(String)
      case value(Value)
    }

    private enum FrameKind {
      case record
      case function
      case interval(low: Int32, high: Int32)
      case set
      case tuple
    }

    private final class Frame {
      let index: Int
      let length: Int
      let kind: FrameKind
      var names: [String] = []
      var domain: [Value] = []
      var values: [Value] = []

      init(index: Int, length: Int, kind: FrameKind) {
        self.index = index
        self.length = length
        self.kind = kind
      }
    }

    private let data: [UInt8]
    private let failure: EvaluationError?
    private let failureEnd: Int
    private let source: String
    private let modelValues: [ModelValue]
    private var handles: [Handle?] = []
    private var capacity = 16
    private var position = 0

    init(stream: InflatedStream, source: String) {
      data = stream.data
      failure = stream.failure
      failureEnd = ValueStream.streamBufferSize
        * max(0, (stream.data.count + ValueStream.streamBufferSize - 1)
          / ValueStream.streamBufferSize - 1)
      self.source = source
      modelValues = CheckSession.current.registeredModelValues
    }

    private func cutShort() -> EvaluationError {
      EvaluationError("The \(source) is cut short.")
    }

    private func readUnsignedByte() throws -> UInt8 {
      guard position < data.count else { throw cutShort() }
      let byte = data[position]
      position += 1
      if let failure, position == failureEnd { throw failure }
      return byte
    }

    private func readByte() throws -> Int8 {
      Int8(bitPattern: try readUnsignedByte())
    }

    private func readShort() throws -> Int16 {
      let high = Int(try readByte())
      let low = Int(try readUnsignedByte())
      return Int16(truncatingIfNeeded: (high << 8) | low)
    }

    private func readInt() throws -> Int32 {
      let high = Int(try readShort())
      let low = Int(UInt16(bitPattern: try readShort()))
      return Int32(truncatingIfNeeded: (high << 16) | low)
    }

    private func readNat() throws -> Int {
      let first = try readShort()
      if first >= 0 { return Int(first) }
      let low = UInt32(UInt16(bitPattern: try readShort()))
      let combined = Int32(
        bitPattern: (UInt32(bitPattern: Int32(first)) << 16) | low)
      return Int(-Int(combined))
    }

    private func checkLength(_ length: Int) throws -> Int {
      if length < 0 { throw EvaluationError(String(length)) }
      return length
    }

    private func getIndex() -> Int {
      if handles.count >= capacity { capacity = handles.count * 2 }
      handles.append(nil)
      return handles.count - 1
    }

    private func getHandle(_ index: Int) throws -> Handle {
      if index < 0 || index >= capacity {
        throw EvaluationError("Index \(index) out of bounds for length \(capacity)")
      }
      guard index < handles.count, let handle = handles[index] else {
        throw EvaluationError("The \(source) refers to value \(index) before it defines that value.")
      }
      return handle
    }

    private func readUniqueString() throws -> InternedString {
      _ = try readInt()
      _ = try readInt()
      let length = try checkLength(Int(try readInt()))
      var text = ""
      for _ in 0..<length {
        let byte = try readUnsignedByte()
        text.unicodeScalars.append(UnicodeScalar(byte))
      }
      return InternedString.get(text)
    }

    private func classCastError(_ from: String, _ to: String) -> EvaluationError {
      EvaluationError(
        "class \(from) cannot be cast to class \(to) (\(from) and \(to) are in unnamed module of loader 'app')"
      )
    }

    private func readFieldName() throws -> String {
      if Int(try readByte()) == ValueStream.tags.handle {
        let handle = try getHandle(try readNat())
        switch handle {
        case .name(let name): return name
        case .value(let value):
          throw classCastError(value.javaClassName, "util.UniqueString")
        }
      }
      let index = getIndex()
      let name = try readUniqueString()
      handles[index] = .name(name.text)
      return name.text
    }

    private func openValue() throws -> Value? {
      let kind = Int(try readByte())
      switch kind {
      case ValueStream.tags.boolean:
        return .bool(try readByte() != 0)
      case ValueStream.tags.integer:
        return .integer(try readInt())
      case ValueStream.tags.string:
        let text = try readUniqueString()
        let value = Value.string(InternedString.get(text.text))
        handles[getIndex()] = .value(value)
        return value
      case ValueStream.tags.modelValue:
        let index = Int(try readShort())
        guard index >= 0, index < modelValues.count else {
          throw EvaluationError("Index \(index) out of bounds for length \(modelValues.count)")
        }
        return .model(modelValues[index])
      case ValueStream.tags.interval:
        let low = try readInt()
        let high = try readInt()
        return .interval(Interval(low, high))
      case ValueStream.tags.record:
        let index = getIndex()
        let length = try checkLength(abs(Int(try readInt())))
        frames.append(Frame(index: index, length: length, kind: .record))
        return nil
      case ValueStream.tags.function:
        let index = getIndex()
        let nat = try readNat()
        let isInterval = try readByte() == 0
        let length = try checkLength(nat)
        if !isInterval {
          frames.append(Frame(index: index, length: length, kind: .function))
          return nil
        }
        let low = try readInt()
        let high = try readInt()
        frames.append(
          Frame(index: index, length: length, kind: .interval(low: low, high: high)))
        return nil
      case ValueStream.tags.set:
        let index = getIndex()
        let length = try checkLength(abs(Int(try readInt())))
        frames.append(Frame(index: index, length: length, kind: .set))
        return nil
      case ValueStream.tags.tuple:
        let index = getIndex()
        let length = try checkLength(try readNat())
        frames.append(Frame(index: index, length: length, kind: .tuple))
        return nil
      case ValueStream.tags.handle:
        let handle = try getHandle(try readNat())
        switch handle {
        case .name:
          throw classCastError("util.UniqueString", "tlc2.value.IValue")
        case .value(let value):
          return value
        }
      default:
        throw EvaluationError(
          "ValueInputStream: Can not unpickle a value of kind \(kind)")
      }
    }

    private func createComposite(_ frame: Frame) throws -> Value {
      switch frame.kind {
      case .record:
        var seen = Set<String>()
        for name in frame.names {
          guard seen.insert(name).inserted else {
            throw EvaluationError("Field name \(name) occurs multiple times in record.")
          }
        }
        let record = RecordValue(
          names: frame.names.map { InternedString.get($0) }, values: frame.values,
          isNormalized: false)
        record.normalize()
        return .record(record)
      case .function:
        let function = FunctionValue(
          domain: frame.domain, values: frame.values, isNormalized: false)
        try function.normalize()
        return .function(function)
      case .interval(let low, let high):
        let count = max(Int(high) - Int(low) + 1, 0)
        guard count == frame.length else {
          throw EvaluationError(
            "The \(source) holds a function from \(low)..\(high) with \(frame.length) values.")
        }
        return .function(
          FunctionValue(interval: Interval(low, high), values: frame.values))
      case .set:
        let set = EnumeratedSet(frame.values, isNormalized: false)
        try set.normalize()
        return .set(set)
      case .tuple:
        return .tuple(TupleValue(frame.values))
      }
    }

    private func addValue(_ frame: Frame, _ value: Value) {
      if case .function = frame.kind, frame.domain.count == frame.values.count {
        frame.domain.append(value)
      } else {
        frame.values.append(value)
      }
    }

    func read() throws -> Value {
      if let failure, failureEnd == 0 { throw failure }
      if let value = try openValue() { return value }
      while true {
        let frame = frames[frames.count - 1]
        if frame.values.count < frame.length {
          if case .record = frame.kind {
            frame.names.append(try readFieldName())
          }
          if let element = try openValue() { addValue(frame, element) }
          continue
        }
        frames.removeLast()
        let composite = try createComposite(frame)
        handles[frame.index] = .value(composite)
        if frames.isEmpty { return composite }
        addValue(frames[frames.count - 1], composite)
      }
    }

    private var frames: [Frame] = []
  }
}

extension ValueStream {
  /// Writes a serialized value, optionally gzip-compressed.
  static func writeFile(
    _ value: Value, path: String, compress: Bool, variableNames: [String] = [],
    checkText: ((String) throws -> Void)? = nil,
    createPickleError: ((Value) -> Error)? = nil
  ) throws {
    let raw = try serialize(
      value, variableNames: variableNames, checkText: checkText,
      createPickleError: createPickleError)
    let bytes = compress ? try gzip(raw) : raw
    do {
      try Data(bytes).write(to: URL(fileURLWithPath: path), options: .atomic)
    } catch {
      throw EvaluationError(message: fileErrorMessage(path: path, error: error), isFromModule: true)
    }
  }

  static func readFile(
    path: String, compress: Bool, sourcePrefix: String = "file "
  ) throws -> Value {
    let data: Data
    do {
      data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
      throw EvaluationError(message: fileErrorMessage(path: path, error: error), isFromModule: true)
    }
    let bytes = [UInt8](data)
    let source = "\(sourcePrefix)\(path)"
    let stream = compress
      ? try gunzipLikeJava(bytes, source: source)
      : InflatedStream(data: bytes, failure: nil)
    return try deserialize(stream, source: source)
  }

  /// Reads a TLC trace file, or returns the empty record when it does not exist.
  static func readTraceFile(path: String) throws -> Value {
    guard FileManager.default.fileExists(atPath: path) else { return emptyRecord() }
    return try readFile(path: path, compress: true, sourcePrefix: "trace file ")
  }

  private static func emptyRecord() -> Value {
    .record(RecordValue(names: [], values: [], isNormalized: true))
  }

  private static func fileErrorMessage(path: String, error: Error) -> String {
    let nsError = error as NSError
    let detail = nsError.localizedDescription
    if nsError.code == NSFileReadNoSuchFileError {
      return "\(path) (No such file or directory)"
    }
    return detail
  }
}
