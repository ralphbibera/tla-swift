/// tla-ts src/java-overrides.ts, lines 5-341
import Foundation

private final class PoolEntry {
  let tag: UInt8
  var text = ""
  var value = 0
  var first = 0
  var second = 0

  init(_ tag: UInt8) {
    self.tag = tag
  }
}

private struct JavaMethod {
  let name: String
  let arity: Int
  let signature: String
  let code: [UInt8]?
}

struct JavaOverride {
  let module: String
  let `operator`: String
  let signature: String
  let isMatched: Bool
}

struct ModuleOverrides {
  let values: OrderedMap<String, Value>
  let overrides: [JavaOverride]
}

private struct LiteralValue {
  let literal: Value
}

private final class ObjectReference {
  let className: String
  var literal: Value?

  init(_ className: String, _ literal: Value?) {
    self.className = className
    self.literal = literal
  }
}

private enum StackItem {
  case number(Int)
  case string(String)
  case literalValue(LiteralValue)
  case objectReference(ObjectReference)
}

private let classMagic = 0xcafe_babe
private let accessPublic = 0x0001
private let accessStatic = 0x0008
private let valuePackage = "tlc2/value/impl/"

private let poolTag = (
  utf8: UInt8(1),
  integer: UInt8(3),
  float: UInt8(4),
  long: UInt8(5),
  double: UInt8(6),
  class: UInt8(7),
  string: UInt8(8),
  methodHandle: UInt8(15),
  methodType: UInt8(16),
  module: UInt8(19),
  package: UInt8(20)
)

private let opcode = (
  iconstM1: UInt8(0x02),
  iconst0: UInt8(0x03),
  iconst5: UInt8(0x08),
  bipush: UInt8(0x10),
  sipush: UInt8(0x11),
  ldc: UInt8(0x12),
  ldcW: UInt8(0x13),
  dup: UInt8(0x59),
  areturn: UInt8(0xb0),
  getstatic: UInt8(0xb2),
  invokespecial: UInt8(0xb7),
  invokestatic: UInt8(0xb8),
  new: UInt8(0xbb)
)

private struct JavaClassFileError: Error {
  static let truncated = JavaClassFileError()
}

private final class JavaClassReader {
  private let bytes: [UInt8]
  private var offset = 0

  init(_ bytes: [UInt8]) {
    self.bytes = bytes
  }

  private func advance(_ length: Int) -> Int {
    let start = offset
    offset += length
    return start
  }

  func readUint8() throws -> UInt8 {
    guard let value = getItem(bytes, advance(1)) else { throw JavaClassFileError.truncated }
    return value
  }

  func readUint16() throws -> Int {
    let start = advance(2)
    guard let first = getItem(bytes, start), let second = getItem(bytes, start + 1) else {
      throw JavaClassFileError.truncated
    }
    return (Int(first) << 8) | Int(second)
  }

  func readUint32() throws -> Int {
    let start = advance(4)
    guard let first = getItem(bytes, start), let second = getItem(bytes, start + 1),
      let third = getItem(bytes, start + 2), let fourth = getItem(bytes, start + 3)
    else {
      throw JavaClassFileError.truncated
    }
    return (Int(first) << 24) | (Int(second) << 16) | (Int(third) << 8) | Int(fourth)
  }

  func readInt32() throws -> Int {
    Int(Int32(bitPattern: UInt32(try readUint32())))
  }

  func readBytes(_ length: Int) -> [UInt8] {
    let start = advance(length)
    return Array(bytes[min(start, bytes.count)..<min(offset, bytes.count)])
  }
}

private func createReader(_ bytes: [UInt8]) -> JavaClassReader {
  JavaClassReader(bytes)
}

// Read-only lookup table initialized once at startup.
nonisolated(unsafe) private let primitiveTypes = OrderedMap<String, String>([
  (key: "B", value: "byte"),
  (key: "C", value: "char"),
  (key: "D", value: "double"),
  (key: "F", value: "float"),
  (key: "I", value: "int"),
  (key: "J", value: "long"),
  (key: "S", value: "short"),
  (key: "Z", value: "boolean"),
  (key: "V", value: "void"),
])

private let methodModifiers: [(Int, String)] = [
  (0x0001, "public"),
  (0x0004, "protected"),
  (0x0002, "private"),
  (0x0400, "abstract"),
  (0x0008, "static"),
  (0x0010, "final"),
  (0x0020, "synchronized"),
  (0x0100, "native"),
  (0x0800, "strictfp"),
]

private func getTypeNames(_ descriptor: String) -> [String] {
  descriptor.matches(of: #/(\[*)(?:L([^;]*);|([BCDFIJSZV]))/#.matchingSemantics(.unicodeScalar)).map
  {
    match in
    let type =
      match.output.2.map { $0.replacingOccurrences(of: "/", with: ".", options: .literal) }
      ?? match.output.3.flatMap { primitiveTypes.get(String($0)) }
    return "\(type ?? "undefined")\(String(repeating: "[]", count: match.output.1.utf16.count))"
  }
}

private func getClassName(_ pool: [PoolEntry?], _ index: Int) throws -> String {
  guard let entry = getItem(pool, index) ?? nil else {
    throw NSError(
      domain: "TypeError", code: 0,
      userInfo: [
        NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'first')"
      ])
  }
  guard let text = (getItem(pool, entry.first) ?? nil)?.text else {
    throw NSError(
      domain: "TypeError", code: 0,
      userInfo: [
        NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
      ])
  }
  return text
}

private func javaOverridesGetJavaClassName(_ pool: [PoolEntry?], _ index: Int) throws -> String {
  try getClassName(pool, index).replacingOccurrences(of: "/", with: ".", options: .literal)
}

private func readClassFile(_ bytes: [UInt8]) throws -> (pool: [PoolEntry?], methods: [JavaMethod]) {
  let reader = createReader(bytes)
  if try reader.readUint32() != classMagic {
    throw TlaSyntaxError("A module override is not a class file")
  }
  _ = try reader.readUint16()
  _ = try reader.readUint16()
  var pool: [PoolEntry?] = []
  let poolSize = try reader.readUint16()
  let decoder: ([UInt8]) -> String = { bytes in
    String(
      decoding: bytes.starts(with: [0xef, 0xbb, 0xbf]) ? bytes.dropFirst(3) : bytes[...],
      as: UTF8.self
    )
  }
  var index = 1
  while index < poolSize {
    let tag = try reader.readUint8()
    let entry = PoolEntry(tag)
    pool += Array(repeating: nil, count: index - pool.count) + [entry]
    if tag == poolTag.utf8 {
      entry.text = try decoder(reader.readBytes(reader.readUint16()))
    } else if tag == poolTag.integer {
      entry.value = try reader.readInt32()
    } else if tag == poolTag.float {
      _ = try reader.readUint32()
    } else if tag == poolTag.long || tag == poolTag.double {
      _ = reader.readBytes(8)
      index += 1
    } else if tag == poolTag.class || tag == poolTag.string || tag == poolTag.methodType
      || tag == poolTag.module || tag == poolTag.package
    {
      entry.first = try reader.readUint16()
    } else if tag == poolTag.methodHandle {
      _ = try reader.readUint8()
      entry.first = try reader.readUint16()
    } else {
      entry.first = try reader.readUint16()
      entry.second = try reader.readUint16()
    }
    index += 1
  }
  _ = try reader.readUint16()
  let className = try javaOverridesGetJavaClassName(pool, reader.readUint16())
  _ = try reader.readUint16()
  _ = try reader.readBytes(reader.readUint16() * 2)
  var fields = try reader.readUint16()
  while fields > 0 {
    _ = reader.readBytes(6)
    var attributes = try reader.readUint16()
    while attributes > 0 {
      _ = try reader.readUint16()
      _ = try reader.readBytes(reader.readUint32())
      attributes -= 1
    }
    fields -= 1
  }
  var methods: [JavaMethod] = []
  var remaining = try reader.readUint16()
  while remaining > 0 {
    let access = try reader.readUint16()
    guard let name = (getItem(pool, try reader.readUint16()) ?? nil)?.text else {
      throw NSError(
        domain: "TypeError", code: 0,
        userInfo: [
          NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
        ])
    }
    guard
      let descriptor = (getItem(pool, try reader.readUint16()) ?? nil).map({ Array($0.text.utf16) })
    else {
      throw NSError(
        domain: "TypeError", code: 0,
        userInfo: [
          NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
        ])
    }
    let parametersEnd = descriptor.firstIndex(of: 41) ?? -1
    let parameters = getTypeNames(
      String(
        decoding: descriptor.prefix(
          parametersEnd == -1 ? max(0, descriptor.count - 1) : parametersEnd
        ).dropFirst(),
        as: UTF16.self
      ))
    let attributes = try (0..<reader.readUint16()).map { _ in
      guard let name = (getItem(pool, try reader.readUint16()) ?? nil)?.text else {
        throw NSError(
          domain: "TypeError", code: 0,
          userInfo: [
            NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
          ])
      }
      return (name: name, reader: createReader(try reader.readBytes(reader.readUint32())))
    }
    let isOverride = (access & accessPublic) != 0 && (access & accessStatic) != 0
    if !isOverride {
      remaining -= 1
      continue
    }
    let code = attributes.first(where: { $0.name == "Code" })?.reader
    _ = code?.readBytes(4)
    let thrown = attributes.first(where: { $0.name == "Exceptions" })?.reader
    let exceptions =
      try thrown.map { thrown in
        try (0..<thrown.readUint16()).map { _ in
          try javaOverridesGetJavaClassName(pool, thrown.readUint16())
        }
      } ?? []
    let modifiers = methodModifiers.filter { (access & $0.0) != 0 }.map { $0.1 }
    let returnType = getItem(
      getTypeNames(String(decoding: descriptor.dropFirst(parametersEnd + 1), as: UTF16.self)), 0
    )
    let throwsClause = exceptions.isEmpty ? "" : " throws \(exceptions.joined(separator: ","))"
    let methodCode = try code.map { try $0.readBytes($0.readUint32()) }
    methods.append(
      JavaMethod(
        name: name,
        arity: parameters.count,
        signature:
          "\(modifiers.joined(separator: " ")) \(returnType ?? "undefined") \(className).\(name)(\(parameters.joined(separator: ",")))\(throwsClause)",
        code: methodCode
      ))
    remaining -= 1
  }
  return (pool: pool, methods: methods)
}

private func getMemberReference(_ pool: [PoolEntry?], _ index: Int) throws -> (
  className: String, name: String
) {
  let reference = getItem(pool, index) ?? nil
  guard let reference else {
    throw NSError(
      domain: "TypeError", code: 0,
      userInfo: [
        NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'second')"
      ])
  }
  let nameAndType = getItem(pool, reference.second) ?? nil
  let className = try getClassName(pool, reference.first)
  guard let nameAndType else {
    throw NSError(
      domain: "TypeError", code: 0,
      userInfo: [
        NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'first')"
      ])
  }
  guard let name = (getItem(pool, nameAndType.first) ?? nil)?.text else {
    throw NSError(
      domain: "TypeError", code: 0,
      userInfo: [
        NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
      ])
  }
  return (className: className, name: name)
}

private func getReturnedValue(_ method: JavaMethod, _ pool: [PoolEntry?], _ className: String)
  throws -> Value
{
  let createUnsupportedError = {
    TlaUnsupportedError(
      "The Java override \(className).\(method.name) computes its value, which tla-swift cannot run"
    )
  }
  let code = method.code
  guard let code else { throw createUnsupportedError() }
  var stack: [StackItem] = []
  func pop() throws -> StackItem {
    let item = stack.popLast()
    guard let item else { throw createUnsupportedError() }
    return item
  }
  let getConstant = { (index: Int?) throws -> StackItem in
    guard let index, let entry = getItem(pool, index) ?? nil else {
      throw NSError(
        domain: "TypeError", code: 0,
        userInfo: [
          NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'tag')"
        ])
    }
    if entry.tag == poolTag.integer { return .number(entry.value) }
    if entry.tag == poolTag.string {
      guard let text = (getItem(pool, entry.first) ?? nil)?.text else {
        throw NSError(
          domain: "TypeError", code: 0,
          userInfo: [
            NSLocalizedDescriptionKey: "Cannot read properties of undefined (reading 'text')"
          ])
      }
      return .string(text)
    }
    throw createUnsupportedError()
  }
  var offset = 0
  while offset < code.count {
    let operation = code[offset]
    let getIndex = {
      (Int(getItem(code, offset + 1) ?? 0) << 8) | Int(getItem(code, offset + 2) ?? 0)
    }
    if operation >= opcode.iconstM1 && operation <= opcode.iconst5 {
      stack.append(.number(Int(operation) - Int(opcode.iconst0)))
      offset += 1
    } else if operation == opcode.bipush {
      stack.append(.number(Int(Int8(bitPattern: getItem(code, offset + 1) ?? 0))))
      offset += 2
    } else if operation == opcode.sipush {
      stack.append(.number(Int(Int16(bitPattern: UInt16(getIndex())))))
      offset += 3
    } else if operation == opcode.ldc {
      stack.append(try getConstant(getItem(code, offset + 1).map(Int.init)))
      offset += 2
    } else if operation == opcode.ldcW {
      stack.append(try getConstant(getIndex()))
      offset += 3
    } else if operation == opcode.dup {
      let top = try pop()
      stack.append(contentsOf: [top, top])
      offset += 1
    } else if operation == opcode.getstatic {
      let field = try getMemberReference(pool, getIndex())
      if field.className != "\(valuePackage)BoolValue" { throw createUnsupportedError() }
      if field.name != "ValTrue" && field.name != "ValFalse" { throw createUnsupportedError() }
      stack.append(.literalValue(LiteralValue(literal: .boolean(field.name == "ValTrue"))))
      offset += 3
    } else if operation == opcode.invokestatic {
      let callee = try getMemberReference(pool, getIndex())
      let value = try pop()
      if callee.className != "\(valuePackage)IntValue" || callee.name != "gen" {
        throw createUnsupportedError()
      }
      guard case .number(let number) = value else { throw createUnsupportedError() }
      stack.append(.literalValue(LiteralValue(literal: .number(number))))
      offset += 3
    } else if operation == opcode.new {
      stack.append(.objectReference(ObjectReference(try getClassName(pool, getIndex()), nil)))
      offset += 3
    } else if operation == opcode.invokespecial {
      let constructor = try getMemberReference(pool, getIndex())
      let text = try pop()
      let instance = try pop()
      let isStringValue =
        constructor.className == "\(valuePackage)StringValue" && constructor.name == "<init>"
      guard isStringValue, case .string(let text) = text,
        case .objectReference(let instance) = instance
      else {
        throw createUnsupportedError()
      }
      instance.literal = .string(TlaString.get(text))
      offset += 3
    } else if operation == opcode.areturn {
      let returned = try pop()
      let literal: Value? =
        switch returned {
        case .literalValue(let value): value.literal
        case .objectReference(let reference): reference.literal
        case .number, .string: nil
        }
      guard let literal else { throw createUnsupportedError() }
      return literal
    } else {
      throw createUnsupportedError()
    }
  }
  throw createUnsupportedError()
}

func getModuleOverrides(
  _ module: Module, _ bytes: [UInt8], _ isVisibleInRoot: (String) throws -> Bool
) throws -> ModuleOverrides {
  let classFile = try readClassFile(bytes)
  let arities = try OrderedMap(
    module.definitions
      .filter { try isVisibleInRoot($0.name) }
      .map { (key: Array($0.name.utf16), value: $0.kind == .operatorDef ? $0.params.count : 0) }
  )
  let isMatched = { (method: JavaMethod) in arities.get(Array(method.name.utf16)) == method.arity }
  let values = try OrderedMap(
    module.definitions.flatMap { definition -> [(key: String, value: Value)] in
      if definition.kind != .operatorDef { return [] }
      let method = classFile.methods.first {
        Array($0.name.utf16) == Array(definition.name.utf16) && isMatched($0)
      }
      return try method.map {
        [(key: definition.name, value: try getReturnedValue($0, classFile.pool, module.name))]
      } ?? []
    }
  )
  return ModuleOverrides(
    values: values,
    overrides: classFile.methods.map {
      JavaOverride(
        module: module.name, operator: $0.name, signature: $0.signature, isMatched: isMatched($0))
    }
  )
}
