/// tla-ts src/typescript/spec/units.ts
import Foundation

indirect enum UnitsCodeNode: Equatable {
  case identifier(String)
  case numeral(Int)
  case string(String)
  case stringUnique(String)
  case codeUnits(String)
  case apply(String, [UnitsCodeNode])
  case tuple([UnitsCodeNode])
  case `subscript`(UnitsCodeNode, [UnitsCodeNode])
  case ifThen(UnitsCodeNode, UnitsCodeNode, UnitsCodeNode)
  case letIn([UnitsCodeNode], UnitsCodeNode)
  case boundIn(String, UnitsCodeNode)
  case functionOf([UnitsCodeNode], UnitsCodeNode)
  case defineOperator(String, [String], UnitsCodeNode)
  case parenthesized(UnitsCodeNode)
}

protocol UnitsCodeBuilder {
  associatedtype Node
  func identifier(_ name: String) -> Node
  func numeral(_ value: Int) -> Node
  func string(_ value: String) -> Node
  func stringUnique(_ value: String) -> Node
  func codeUnits(_ text: String) -> Node
  func apply(_ operatorName: String, _ args: [Node]) -> Node
  func tuple(_ elements: [Node]) -> Node
  func `subscript`(_ value: Node, _ args: [Node]) -> Node
  func ifThen(_ condition: Node, _ consequent: Node, _ alternative: Node) -> Node
  func letIn(_ definitions: [Node], _ body: Node) -> Node
  func boundIn(_ variable: String, _ values: Node) -> Node
  func functionOf(_ bounds: [Node], _ body: Node) -> Node
  func defineOperator(_ name: String, _ params: [String], _ body: Node) -> Node
  func parenthesized(_ operand: Node) -> Node
}

struct UnitsAstCodeBuilder: UnitsCodeBuilder {
  func identifier(_ name: String) -> UnitsCodeNode { .identifier(name) }
  func numeral(_ value: Int) -> UnitsCodeNode { .numeral(value) }
  func string(_ value: String) -> UnitsCodeNode { .string(value) }
  func stringUnique(_ value: String) -> UnitsCodeNode { .stringUnique(value) }
  func codeUnits(_ text: String) -> UnitsCodeNode { .codeUnits(text) }
  func apply(_ operatorName: String, _ args: [UnitsCodeNode]) -> UnitsCodeNode {
    .apply(operatorName, args)
  }
  func tuple(_ elements: [UnitsCodeNode]) -> UnitsCodeNode { .tuple(elements) }
  func `subscript`(_ value: UnitsCodeNode, _ args: [UnitsCodeNode]) -> UnitsCodeNode {
    .subscript(value, args)
  }
  func ifThen(
    _ condition: UnitsCodeNode, _ consequent: UnitsCodeNode, _ alternative: UnitsCodeNode
  ) -> UnitsCodeNode {
    .ifThen(condition, consequent, alternative)
  }
  func letIn(_ definitions: [UnitsCodeNode], _ body: UnitsCodeNode) -> UnitsCodeNode {
    .letIn(definitions, body)
  }
  func boundIn(_ variable: String, _ values: UnitsCodeNode) -> UnitsCodeNode {
    .boundIn(variable, values)
  }
  func functionOf(_ bounds: [UnitsCodeNode], _ body: UnitsCodeNode) -> UnitsCodeNode {
    .functionOf(bounds, body)
  }
  func defineOperator(
    _ name: String, _ params: [String], _ body: UnitsCodeNode
  ) -> UnitsCodeNode {
    .defineOperator(name, params, body)
  }
  func parenthesized(_ operand: UnitsCodeNode) -> UnitsCodeNode { .parenthesized(operand) }
}

final class UnitsCache {
  static let maxSize = 4096
  private var entries: OrderedMap<String, String> = OrderedMap()

  func get(_ text: String) -> String? { entries.get(text) }

  func set(_ text: String, _ encoded: String) {
    if entries.size < Self.maxSize {
      entries.set(text, encoded)
    }
  }
}

private func makeUnitsCharacters() -> [Int: String] {
  var map: [Int: String] = [:]
  map[9] = "\\t"
  map[10] = "\\n"
  map[12] = "\\f"
  map[13] = "\\r"
  for index in 0..<95 {
    let code = index + 32
    let text: String
    if code == 34 {
      text = "\\\""
    } else if code == 92 {
      text = "\\\\"
    } else if let scalar = UnicodeScalar(code) {
      text = String(scalar)
    } else {
      continue
    }
    map[code] = text
  }
  return map
}

let unitCharacters: [Int: String] = makeUnitsCharacters()

func isTlaString(_ text: String) -> Bool {
  let units = Array(text.utf16)
  for index in 0..<units.count {
    let code = units[index]
    if code < 0x20 {
      if code != 9 && code != 10 && code != 12 && code != 13 { return false }
    } else if code > 0x7e {
      return false
    }
  }
  return true
}

private func codePointAtUtf16(_ units: [UInt16], _ offset: Int) throws -> Int {
  guard offset >= 0 && offset < units.count else {
    throw TlaInvariantError("A value that must be present is missing")
  }
  let first = Int(units[offset])
  if first >= 0xd800 && first <= 0xdbff && offset + 1 < units.count {
    let second = Int(units[offset + 1])
    if second >= 0xdc00 && second <= 0xdfff {
      return 0x10000 + ((first - 0xd800) << 10) + (second - 0xdc00)
    }
  }
  return first
}

private func getUnitRuns<B: UnitsCodeBuilder>(_ text: String, _ builder: B) throws -> B.Node? {
  let units = Array(text.utf16)
  var starts: [Int] = []
  var ends: [Int] = []
  var previous = -2
  var offset = 0
  while offset < units.count {
    let point = try codePointAtUtf16(units, offset)
    offset += point < 0x10000 ? 1 : 2
    if point == previous + 1 && point != 0x10000 && !ends.isEmpty {
      ends[ends.count - 1] = offset
    } else {
      if (starts.count + 1) * 16 > units.count { return nil }
      starts.append(point)
      ends.append(offset)
    }
    previous = point
  }
  return builder.apply(
    "CodeUnitsOfRuns",
    [
      builder.tuple(starts.map(builder.numeral)),
      builder.tuple(ends.map(builder.numeral)),
    ])
}

private func joinRange<Item>(
  _ items: [Item],
  _ start: Int,
  _ end: Int,
  _ join: (Item, Item) -> Item
) -> Item {
  if end - start == 1 { return items[start] }
  let middle = start + ((end - start) >> 1)
  return join(joinRange(items, start, middle, join), joinRange(items, middle, end, join))
}

func joinInHalves<Item>(_ items: [Item], _ join: (Item, Item) -> Item) -> Item? {
  items.isEmpty ? nil : joinRange(items, 0, items.count, join)
}

func getPatches<B: UnitsCodeBuilder>(_ patches: [[Int]], _ builder: B) -> B.Node {
  let nodes = patches.compactMap { patch -> B.Node? in
    guard patch.count >= 2 else { return nil }
    return builder.parenthesized(
      builder.apply(":>", [builder.numeral(patch[0]), builder.numeral(patch[1])]))
  }
  return joinInHalves(nodes) { left, right in
    builder.parenthesized(builder.apply("@@", [left, right]))
  } ?? builder.tuple([])
}

func getPatchedUnits<B: UnitsCodeBuilder>(_ text: String, _ builder: B) -> B.Node {
  let sourceUnits = Array(text.utf16)
  var patches: [[Int]] = []
  var plainUnits: [UInt16] = []
  plainUnits.reserveCapacity(sourceUnits.count)
  for index in 0..<sourceUnits.count {
    let code = sourceUnits[index]
    let isPlain =
      code == 9 || code == 10 || code == 12 || code == 13 || (code >= 0x20 && code <= 0x7e)
    if isPlain {
      plainUnits.append(code)
    } else {
      patches.append([index + 1, Int(code)])
      plainUnits.append(0x3f)
    }
  }
  let plain = String(decoding: plainUnits, as: UTF16.self)
  let unitsNode = builder.apply(
    "StringUnits",
    [plainUnits.count >= 256 ? builder.stringUnique(plain) : builder.string(plain)])
  if patches.isEmpty { return unitsNode }
  return builder.letIn(
    [
      builder.defineOperator("u", [], unitsNode),
      builder.defineOperator("p", [], getPatches(patches, builder)),
    ],
    builder.functionOf(
      [builder.boundIn("i", builder.apply("DOMAIN", [builder.identifier("u")]))],
      builder.ifThen(
        builder.apply(
          "\\in", [builder.identifier("i"), builder.apply("DOMAIN", [builder.identifier("p")])]),
        builder.subscript(builder.identifier("p"), [builder.identifier("i")]),
        builder.subscript(builder.identifier("u"), [builder.identifier("i")]))))
}

func getUnitsText(_ value: Value) throws -> String {
  guard let elements = try getSequenceElements(value) else { return "" }
  var units: [UInt16] = []
  units.reserveCapacity(elements.length)
  for index in 0..<elements.length {
    let element = elements[index]
    let code: Int
    switch element {
    case .number(let number):
      code = number
    case .boolean(let flag):
      code = flag ? 1 : 0
    case .string(let text):
      code = Int(text.text) ?? 0
    case .object:
      code = 0
    }
    units.append(UInt16(truncatingIfNeeded: code))
  }
  return String(decoding: units, as: UTF16.self)
}

private let unitHexBytes = Array("0123456789abcdef".utf8)

private func getHexUnits<B: UnitsCodeBuilder>(_ text: String, _ builder: B) -> B.Node {
  let units = Array(text.utf16)
  var digits = [UInt8](repeating: 0, count: units.count * 4)
  for index in 0..<units.count {
    let unit = Int(units[index])
    for digit in 0..<4 {
      let nibble = (unit >> (12 - digit * 4)) & 15
      digits[index * 4 + digit] = unitHexBytes[nibble]
    }
  }
  let decoded = String(decoding: digits, as: UTF8.self)
  return builder.apply(
    "HexUnits",
    [digits.count >= 256 ? builder.stringUnique(decoded) : builder.string(decoded)])
}

func getEncodedUnits<B: UnitsCodeBuilder>(_ text: String, _ builder: B) throws -> B.Node {
  text.utf16.count < 4096 && !isTlaString(text)
    ? builder.codeUnits(text)
    : try getSourceUnits(text, builder)
}

func getSourceUnits<B: UnitsCodeBuilder>(_ text: String, _ builder: B) throws -> B.Node {
  let units = Array(text.utf16)
  if isTlaString(text) {
    return builder.apply(
      "StringUnits",
      [units.count >= 256 ? builder.stringUnique(text) : builder.string(text)])
  }
  if units.count < 4096 { return getHexUnits(text, builder) }
  if let runs = try getUnitRuns(text, builder) { return runs }
  let maxPatches = Double(units.count) / 32.0
  var patches = 0
  for index in 0..<units.count {
    if unitCharacters[Int(units[index])] != nil { continue }
    patches += 1
    if Double(patches) > maxPatches { return getHexUnits(text, builder) }
  }
  return getPatchedUnits(text, builder)
}

func getUnitsOf(_ text: String, _ cache: UnitsCache? = nil) -> String {
  let units = Array(text.utf16)
  let length = units.count
  if length == 0 { return "<<>>" }
  if length <= 64, let cached = cache?.get(text) {
    return cached
  }
  var out = "<<\(units[0])"
  for index in 1..<length {
    out += ", \(units[index])"
  }
  out += ">>"
  if length <= 64 {
    cache?.set(text, out)
  }
  return out
}
