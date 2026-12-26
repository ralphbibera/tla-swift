import Foundation

/// Canonical CBOR encoding of TLC values, as CommunityModules' `CBOR` module writes them.
enum CBORValueEncoder {
  private static let tagModelValue: UInt64 = 39
  private static let tagSet: UInt64 = 258
  private static let tagFunction: UInt64 = 33000

  static func encode(_ value: Value) throws -> [UInt8] {
    var bytes: [UInt8] = []
    try write(value, to: &bytes)
    return bytes
  }

  private static func write(_ value: Value, to bytes: inout [UInt8]) throws {
    switch value {
    case .bool(let flag):
      bytes.append(flag ? 0xf5 : 0xf4)
    case .integer(let number):
      writeInteger(Int64(number), to: &bytes)
    case .string(let string):
      writeText(string.text, to: &bytes)
    case .model(let model):
      writeHead(6, tagModelValue, to: &bytes)
      writeText(model.name.text, to: &bytes)
    case .tuple(let tuple):
      try writeArray(tuple.elements, to: &bytes)
    case .record(let record):
      try writeRecord(record.names.map(\.text), values: record.values, to: &bytes)
    case .function(let function):
      try writeFunction(function, to: &bytes)
    case .lambda(let lambda):
      guard let function = try? lambda.convert() else {
        throw TraceExportError.unsupportedValue("lambda")
      }
      try writeFunction(function, to: &bytes)
    case .set(let set):
      try writeSet(set.elements, to: &bytes)
    case .interval(let interval):
      let elements: [Value] =
        interval.isEmpty
        ? [] : (interval.low...interval.high).map { .integer($0) }
      try writeSet(elements, to: &bytes)
    default:
      if let set = try? value.toEnumeratedSet() {
        try writeSet(set.elements, to: &bytes)
      } else {
        throw TraceExportError.unsupportedValue("\(value)")
      }
    }
  }

  private static func writeInteger(_ number: Int64, to bytes: inout [UInt8]) {
    if number >= 0 {
      writeHead(0, UInt64(number), to: &bytes)
    } else {
      writeHead(1, UInt64(-1 - number), to: &bytes)
    }
  }

  private static func writeText(_ text: String, to bytes: inout [UInt8]) {
    let utf8 = Array(text.utf8)
    writeHead(3, UInt64(utf8.count), to: &bytes)
    bytes.append(contentsOf: utf8)
  }

  private static func writeArray(_ elements: [Value], to bytes: inout [UInt8]) throws {
    writeHead(4, UInt64(elements.count), to: &bytes)
    for element in elements { try write(element, to: &bytes) }
  }

  private static func writeSet(_ elements: [Value], to bytes: inout [UInt8]) throws {
    var items = try elements.map(encode)
    items.sort(by: compareBytes)
    var unique: [[UInt8]] = []
    for item in items where unique.last.map({ !equalBytes($0, item) }) ?? true {
      unique.append(item)
    }
    writeHead(6, tagSet, to: &bytes)
    writeHead(4, UInt64(unique.count), to: &bytes)
    for item in unique { bytes.append(contentsOf: item) }
  }

  private static func writeRecord(
    _ names: [String], values: [Value], to bytes: inout [UInt8]
  ) throws {
    var entries: [(key: [UInt8], value: [UInt8])] = []
    entries.reserveCapacity(names.count)
    for (name, value) in zip(names, values) {
      var key: [UInt8] = []
      writeText(name, to: &key)
      entries.append((key, try encode(value)))
    }
    entries.sort { compareBytes($0.key, $1.key) }
    writeHead(5, UInt64(entries.count), to: &bytes)
    for entry in entries {
      bytes.append(contentsOf: entry.key)
      bytes.append(contentsOf: entry.value)
    }
  }

  private static func writeFunction(_ function: FunctionValue, to bytes: inout [UInt8]) throws {
    let domain = function.domainElements
    if isSequenceDomain(domain, count: function.values.count) {
      try writeArray(function.values, to: &bytes)
      return
    }
    if try domain.allSatisfy(isString) {
      try writeRecord(domain.map(stringValue), values: function.values, to: &bytes)
      return
    }
    var entries: [(key: [UInt8], value: [UInt8])] = []
    entries.reserveCapacity(domain.count)
    for (key, value) in zip(domain, function.values) {
      entries.append((try encode(key), try encode(value)))
    }
    entries.sort { compareBytes($0.key, $1.key) }
    writeHead(6, tagFunction, to: &bytes)
    writeHead(4, UInt64(entries.count), to: &bytes)
    for entry in entries {
      writeHead(4, 2, to: &bytes)
      bytes.append(contentsOf: entry.key)
      bytes.append(contentsOf: entry.value)
    }
  }

  private static func isSequenceDomain(_ domain: [Value], count: Int) -> Bool {
    if domain.isEmpty { return true }
    guard domain.count == count else { return false }
    for (index, value) in domain.enumerated() {
      guard case .integer(let number) = value, Int(number) == index + 1 else { return false }
    }
    return true
  }

  private static func isString(_ value: Value) throws -> Bool {
    if case .string = value { return true }
    return false
  }

  private static func stringValue(_ value: Value) -> String {
    if case .string(let string) = value { return string.text }
    return ""
  }

  private static func writeHead(_ major: UInt8, _ argument: UInt64, to bytes: inout [UInt8]) {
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

  private static func compareBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
    let count = min(left.count, right.count)
    for index in 0..<count where left[index] != right[index] {
      return left[index] < right[index]
    }
    return left.count < right.count
  }

  private static func equalBytes(_ left: [UInt8], _ right: [UInt8]) -> Bool {
    left == right
  }
}
