import Foundation

/// CommunityModules' CBOR operators, matching the reference encoder and decoder byte for byte.
enum Cbor {
  private static let tagModelValue: UInt64 = 39
  private static let tagSet: UInt64 = 258
  private static let tagFunction: UInt64 = 33000
  private static let maximumInteger: UInt64 = 2147483647

  static func attach(to module: Module) {
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        let builtin = operators[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }

  private static let operators: [String: Builtin] = [
    "ToCBOR": { try toCBOR($0[0]) },
    "FromCBOR": { try fromCBOR($0[0]) },
    "CBORSerialize": { try serialize($0[0], $0[1]) },
    "CBORDeserialize": { try deserialize($0[0]) },
  ]

  private static func moduleError(_ message: String) -> EvaluationError {
    EvaluationError(message: message, isFromModule: true)
  }

  private static func pretty(_ value: Value) -> String {
    value.printed
  }

  private static func cannotEncode(_ operatorName: String, _ kind: String, _ value: Value)
    -> EvaluationError
  {
    moduleError("\(operatorName) cannot encode \(kind):\n\(pretty(value))")
  }

  static func toCBOR(_ value: Value) throws -> Value {
    .tuple(TupleValue(try encode(value, operatorName: "ToCBOR").map { .integer(Int32($0)) }))
  }

  static func fromCBOR(_ value: Value) throws -> Value {
    guard let tuple = try value.toTuple() else { throw notBytesError(value) }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(tuple.elements.count)
    for element in tuple.elements {
      guard case .integer(let byte) = element, byte >= 0, byte <= 255 else {
        throw notBytesError(value)
      }
      bytes.append(UInt8(byte))
    }
    var decoder = Decoder(bytes: bytes, prefix: "FromCBOR")
    return try decoder.readDocument()
  }

  static func serialize(_ pathValue: Value, _ value: Value) throws -> Value {
    guard case .string(let pathString) = pathValue else {
      throw moduleError(
        "The first argument of CBORSerialize should be a string, but instead it is:\n\(pretty(pathValue))")
    }
    let path = pathString.text
    let bytes = try encode(value, operatorName: "CBORSerialize")
    do {
      let directory = (path as NSString).deletingLastPathComponent
      if !directory.isEmpty {
        try FileManager.default.createDirectory(
          atPath: directory, withIntermediateDirectories: true)
      }
      try Data(bytes).write(to: URL(fileURLWithPath: path))
    } catch {
      let reason = (error as NSError).localizedDescription
      throw moduleError("CBORSerialize could not write \(path): \(reason).")
    }
    return .bool(true)
  }

  static func deserialize(_ pathValue: Value) throws -> Value {
    guard case .string(let pathString) = pathValue else {
      throw moduleError(
        "The argument of CBORDeserialize should be a string, but instead it is:\n\(pretty(pathValue))")
    }
    let path = pathString.text
    guard FileManager.default.fileExists(atPath: path) else {
      throw moduleError("CBORDeserialize could not read \(path): the file does not exist.")
    }
    let data: Data
    do {
      data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
      throw moduleError(
        "CBORDeserialize could not read \(path): \((error as NSError).localizedDescription).")
    }
    var decoder = Decoder(bytes: Array(data), prefix: "CBORDeserialize could not read \(path)")
    return try decoder.readDocument()
  }

  private static func notBytesError(_ value: Value) -> EvaluationError {
    moduleError(
      "The argument of FromCBOR should be a sequence of integers in 0..255, but instead it is:\n\(pretty(value))")
  }

  private static func encode(_ value: Value, operatorName: String) throws -> [UInt8] {
    var encoder = Encoder(operatorName: operatorName)
    try encoder.write(value)
    return encoder.bytes
  }

  private struct Encoder {
    let operatorName: String
    var bytes: [UInt8] = []

    mutating func write(_ value: Value) throws {
      switch value {
      case .bool(let flag):
        bytes.append(flag ? 0xf5 : 0xf4)
      case .integer(let number):
        writeInteger(Int64(number))
      case .string(let string):
        try writeText(string.text)
      case .model(let model):
        writeHead(6, tagModelValue)
        try writeText(model.name.text)
      case .tuple(let tuple):
        try writeArray(tuple.elements)
      case .record(let record):
        if record.values.isEmpty {
          try writeArray([])
        } else {
          try writeRecord(names: record.names.map(\.text), values: record.values)
        }
      case .function(let function):
        try writeFunction(function)
      case .lambda(let lambda):
        let domain = lambda.domain
        guard domain.isEnumerable, (try? domain.size()) != nil else {
          throw cannotEncode(operatorName, "a function with the infinite domain", domain)
        }
        do {
          try writeFunction(lambda.convert())
        } catch let error as EvaluationError {
          throw error
        } catch {
          throw cannotEncode(operatorName, "a function with the infinite domain", domain)
        }
      case .infinite:
        throw cannotEncode(operatorName, "a special set constant", value)
      case .interval(let interval):
        let elements: [Value] =
          interval.isEmpty ? [] : (interval.low...interval.high).map { .integer($0) }
        try writeSet(elements)
      case .set, .filtered, .union, .intersection, .difference, .bigUnion, .powerset,
        .functionSet, .recordSet, .tupleSet, .kSubset:
        if let set = try? value.toEnumeratedSet() {
          try writeSet(set.elements)
        } else if value.isEnumerable {
          throw cannotEncode(operatorName, "an infinite set", value)
        } else {
          throw cannotEncode(operatorName, value.kindDescription, value)
        }
      case .operation:
        throw cannotEncode(operatorName, "an operator", value)
      }
    }

    private mutating func writeInteger(_ number: Int64) {
      if number >= 0 {
        writeHead(0, UInt64(number))
      } else {
        writeHead(1, UInt64(-1 - number))
      }
    }

    private mutating func writeText(_ text: String) throws {
      if text.unicodeScalars.contains(where: { $0.value == 0xFFFD })
        || !text.unicodeScalars.allSatisfy({ $0.value < 0xD800 || $0.value > 0xDFFF })
      {
        throw moduleError(
          "\(operatorName) cannot encode a string that contains an unpaired UTF-16 surrogate.")
      }
      let utf8 = Array(text.utf8)
      writeHead(3, UInt64(utf8.count))
      bytes.append(contentsOf: utf8)
    }

    private mutating func writeArray(_ elements: [Value]) throws {
      writeHead(4, UInt64(elements.count))
      for element in elements { try write(element) }
    }

    private mutating func writeSet(_ elements: [Value]) throws {
      var items = try elements.map { try Cbor.encode($0, operatorName: operatorName) }
      items.sort(by: compareBytes)
      var unique: [[UInt8]] = []
      for item in items where unique.last.map({ !equalBytes($0, item) }) ?? true {
        unique.append(item)
      }
      writeHead(6, tagSet)
      writeHead(4, UInt64(unique.count))
      for item in unique { bytes.append(contentsOf: item) }
    }

    private mutating func writeRecord(names: [String], values: [Value]) throws {
      var entries: [(key: [UInt8], value: [UInt8])] = []
      entries.reserveCapacity(names.count)
      for (name, value) in zip(names, values) {
        var key: [UInt8] = []
        var encoder = Encoder(operatorName: operatorName)
        try encoder.writeText(name)
        key = encoder.bytes
        entries.append((key, try Cbor.encode(value, operatorName: operatorName)))
      }
      entries.sort { compareBytes($0.key, $1.key) }
      writeHead(5, UInt64(entries.count))
      for entry in entries {
        bytes.append(contentsOf: entry.key)
        bytes.append(contentsOf: entry.value)
      }
    }

    private mutating func writeFunction(_ function: FunctionValue) throws {
      let domain = function.domainElements
      if isSequenceDomain(domain, count: function.values.count) {
        try writeArray(function.values)
        return
      }
      if domain.allSatisfy({ if case .string = $0 { return true } else { return false } }) {
        try writeRecord(
          names: domain.map { if case .string(let string) = $0 { return string.text } else { return "" } },
          values: function.values)
        return
      }
      var entries: [(key: [UInt8], value: [UInt8])] = []
      entries.reserveCapacity(domain.count)
      for (key, value) in zip(domain, function.values) {
        entries.append((
          try Cbor.encode(key, operatorName: operatorName),
          try Cbor.encode(value, operatorName: operatorName)
        ))
      }
      entries.sort { compareBytes($0.key, $1.key) }
      writeHead(6, tagFunction)
      writeHead(4, UInt64(entries.count))
      for entry in entries {
        writeHead(4, 2)
        bytes.append(contentsOf: entry.key)
        bytes.append(contentsOf: entry.value)
      }
    }

    private func isSequenceDomain(_ domain: [Value], count: Int) -> Bool {
      if domain.isEmpty { return true }
      guard domain.count == count else { return false }
      for (index, value) in domain.enumerated() {
        guard case .integer(let number) = value, Int(number) == index + 1 else { return false }
      }
      return true
    }

    private mutating func writeHead(_ major: UInt8, _ argument: UInt64) {
      let initial = major << 5
      if argument < 24 {
        bytes.append(initial | UInt8(argument))
      } else if argument <= 0xff {
        bytes.append(initial | 24)
        bytes.append(UInt8(argument))
      } else if argument <= 0xffff {
        bytes.append(initial | 25)
        bytes.append(UInt8((argument >> 8) & 0xff))
        bytes.append(UInt8(argument & 0xff))
      } else if argument <= 0xffff_ffff {
        bytes.append(initial | 26)
        bytes.append(UInt8((argument >> 24) & 0xff))
        bytes.append(UInt8((argument >> 16) & 0xff))
        bytes.append(UInt8((argument >> 8) & 0xff))
        bytes.append(UInt8(argument & 0xff))
      } else {
        bytes.append(initial | 27)
        for shift in stride(from: 56, through: 0, by: -8) {
          bytes.append(UInt8((argument >> UInt64(shift)) & 0xff))
        }
      }
    }

    private func compareBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
      let count = min(left.count, right.count)
      for index in 0..<count where left[index] != right[index] {
        return left[index] < right[index]
      }
      return left.count < right.count
    }

    private func equalBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
      left == right
    }
  }

  private struct Decoder {
    let bytes: [UInt8]
    let prefix: String
    var position = 0
    var owed = 0

    init(bytes: [UInt8], prefix: String) {
      self.bytes = bytes
      self.prefix = prefix
    }

    mutating func readDocument() throws -> Value {
      let value = try readItem()
      if position != bytes.count {
        throw cborError(position, "there are bytes after the first CBOR data item")
      }
      return value
    }

    private mutating func readItem() throws -> Value {
      let start = position
      let initial = try readInitial()
      let major = initial >> 5
      if major == 7 { return try readSimple(start, initial & 0x1f) }
      let argument = try readArgument(start, major, initial & 0x1f)
      switch major {
      case 0, 1:
        return try readInteger(start, argument, isNegative: major == 1)
      case 2:
        throw cborError(start, "a byte string has no TLA+ counterpart")
      case 3:
        return .string(InternedString.get(try readText(start, argument)))
      case 4:
        let count = try checkCount(start, argument, 1)
        return .tuple(TupleValue(try readItems(count)))
      case 5:
        let count = try checkCount(start, argument, 2)
        var keys: [Value] = []
        var values: [Value] = []
        owed += 2 * count
        for _ in 0..<count {
          keys.append(try readMember())
          values.append(try readMember())
        }
        return try buildFunction(start, keys, values)
      default:
        return try readTagged(start, argument)
      }
    }

    private func readSimple(_ start: Int, _ additional: UInt8) throws -> Value {
      switch additional {
      case 20: return .bool(false)
      case 21: return .bool(true)
      case 22: throw cborError(start, "null has no TLA+ counterpart")
      case 23: throw cborError(start, "undefined has no TLA+ counterpart")
      case 25, 26, 27: throw cborError(start, "TLC cannot represent a floating-point number")
      case 28, 29, 30, 31: throw notWellFormedError(start)
      default: throw cborError(start, "a CBOR simple value has no TLA+ counterpart")
      }
    }

    private mutating func readTagged(_ start: Int, _ tag: UInt64) throws -> Value {
      if tag == tagModelValue {
        let textStart = position
        let initial = try readInitial()
        if initial >> 5 != 3 {
          throw cborError(start, "tag 39 must enclose a text string")
        }
        let argument = try readArgument(textStart, 3, initial & 0x1f)
        return try getModelValue(start, try readText(textStart, argument))
      }
      if tag == tagSet {
        let count = try readArrayHead(start, "tag 258 must enclose an array")
        return try buildSet(start, try readItems(count))
      }
      if tag == tagFunction {
        let complaint = "tag 33000 must enclose an array of [key, value] arrays"
        let count = try readArrayHead(start, complaint)
        var keys: [Value] = []
        var values: [Value] = []
        owed += count
        for _ in 0..<count {
          owed -= 1
          guard try readArrayHead(start, complaint) == 2 else {
            throw cborError(start, complaint)
          }
          owed += 2
          keys.append(try readMember())
          values.append(try readMember())
        }
        return try buildFunction(start, keys, values)
      }
      throw cborError(start, "tag \(tag) has no TLA+ counterpart")
    }

    private mutating func readArrayHead(_ start: Int, _ complaint: String) throws -> Int {
      let headStart = position
      let initial = try readInitial()
      if initial >> 5 != 4 { throw cborError(start, complaint) }
      let argument = try readArgument(headStart, 4, initial & 0x1f)
      return try checkCount(headStart, argument, 1)
    }

    private mutating func buildFunction(_ start: Int, _ keys: [Value], _ values: [Value])
      throws -> Value
    {
      let order = try getDistinctOrder(start, keys, what: "key")
      let sortedKeys = order.map { keys[$0] }
      let sortedValues = order.map { values[$0] }
      if !sortedKeys.isEmpty,
        sortedKeys.allSatisfy({ if case .string = $0 { return true } else { return false } })
      {
        let names = sortedKeys.map { key -> InternedString in
          if case .string(let string) = key { return string }
          return InternedString.get("")
        }
        return .record(RecordValue(names: names, values: sortedValues, isNormalized: true))
      }
      return .function(
        FunctionValue(domain: sortedKeys, values: sortedValues, isNormalized: true))
    }

    private mutating func buildSet(_ start: Int, _ elements: [Value]) throws -> Value {
      let order = try getDistinctOrder(start, elements, what: "element")
      return .set(EnumeratedSet(order.map { elements[$0] }, isNormalized: true))
    }

    private func getDistinctOrder(_ start: Int, _ items: [Value], what: String) throws -> [Int] {
      var order = Array(0..<items.count)
      for index in 1..<max(order.count, 1) where order.count > 1 {
        let item = order[index]
        var cursor = index
        while cursor > 0 {
          let difference: Int
          do {
            difference = try items[order[cursor - 1]].compare(items[item])
          } catch {
            let left = min(order[cursor - 1], item)
            let right = max(order[cursor - 1], item)
            throw cborError(
              start,
              "TLC cannot compare the \(what)s \(pretty(items[left])) and \(pretty(items[right]))")
          }
          if difference <= 0 { break }
          order[cursor] = order[cursor - 1]
          cursor -= 1
        }
        order[cursor] = item
      }
      if order.count > 1 {
        for index in 1..<order.count {
          do {
            if try items[order[index - 1]].compare(items[order[index]]) == 0 {
              throw cborError(
                start, "the \(what) \(pretty(items[order[index]])) occurs twice")
            }
          } catch let failure as EvaluationError {
            throw failure
          } catch {
            let left = min(order[index - 1], order[index])
            let right = max(order[index - 1], order[index])
            throw cborError(
              start,
              "TLC cannot compare the \(what)s \(pretty(items[left])) and \(pretty(items[right]))")
          }
        }
      }
      return order
    }

    private func readInteger(_ start: Int, _ argument: UInt64, isNegative: Bool) throws -> Value {
      if argument > maximumInteger {
        let shown: String
        if isNegative {
          shown = argument == UInt64.max ? "-18446744073709551616" : "-\(argument + 1)"
        } else {
          shown = "\(argument)"
        }
        throw cborError(
          start,
          "the integer \(shown) is outside TLC's range -2147483648..2147483647")
      }
      let value = Int64(argument)
      return .integer(Int32(isNegative ? -1 - value : value))
    }

    private mutating func readText(_ start: Int, _ length: UInt64) throws -> String {
      let count = try checkCount(start, length, 1)
      let slice = bytes[position..<(position + count)]
      guard let text = String(data: Data(slice), encoding: .utf8) else {
        throw cborError(start, "a text string is not valid UTF-8")
      }
      position += count
      return text
    }

    private func getModelValue(_ start: Int, _ name: String) throws -> Value {
      if let model = CheckSession.current.registeredModelValues.first(where: {
        $0.name.text == name
      }) {
        return .model(model)
      }
      throw moduleError(
        "\(getMessage(start, "the model value \(name) is not defined in the model")) Declare it in the .cfg or create it with TLCExt!TLCModelValue(\"\(name)\")."
      )
    }

    private mutating func readItems(_ count: Int) throws -> [Value] {
      owed += count
      var items: [Value] = []
      items.reserveCapacity(min(count, 1024))
      for _ in 0..<count { items.append(try readMember()) }
      return items
    }

    private mutating func readMember() throws -> Value {
      owed -= 1
      return try readItem()
    }

    private mutating func readInitial() throws -> UInt8 {
      if position == bytes.count {
        throw cborError(position, "the input ends inside a CBOR data item")
      }
      let byte = bytes[position]
      position += 1
      return byte
    }

    private mutating func readArgument(_ start: Int, _ major: UInt8, _ additional: UInt8)
      throws -> UInt64
    {
      if additional < 24 { return UInt64(additional) }
      if additional == 31 && major >= 2 && major <= 5 {
        throw cborError(start, "indefinite-length items are not supported")
      }
      if additional > 27 { throw notWellFormedError(start) }
      let size = 1 << Int(additional - 24)
      if bytes.count - position < size {
        throw cborError(start, "the input ends inside a CBOR data item")
      }
      var argument: UInt64 = 0
      for _ in 0..<size {
        argument = (argument << 8) | UInt64(bytes[position])
        position += 1
      }
      return argument
    }

    private func checkCount(_ start: Int, _ count: UInt64, _ minimumBytesPerItem: Int) throws
      -> Int
    {
      let available = (bytes.count - position - owed) / minimumBytesPerItem
      if available < 0 || count > UInt64(available) {
        throw cborError(start, "the input ends inside a CBOR data item")
      }
      return Int(count)
    }

    private func notWellFormedError(_ start: Int) -> EvaluationError {
      let byte = bytes[start]
      let hex = String(byte, radix: 16)
      let padded = hex.count == 1 ? "0" + hex : hex
      return cborError(start, "the initial byte 0x\(padded) is not well-formed")
    }

    private func cborError(_ offset: Int, _ problem: String) -> EvaluationError {
      moduleError(getMessage(offset, problem))
    }

    private func getMessage(_ offset: Int, _ problem: String) -> String {
      "\(prefix): \(problem) at byte \(offset)."
    }
  }
}
