import Foundation

/// A function or init as the compiler prints its declaration.
struct SilDeclaration {
  let owner: String
  let text: String

  private var words: [Substring] { text.split(separator: " ") }
  var isPublic: Bool { words.contains("public") || words.contains("open") }
  var isPrivate: Bool { words.contains("private") || words.contains("fileprivate") }
}

/// Swift that calls each function of a generic type with the types that the rule uses, so that the
/// compiler makes a copy of everything they need.
struct SilDriver {
  struct Call {
    /// The name in the driver, such as `tlaCall3`.
    let name: String
    /// The function it calls, such as `Queue.push(_:)`.
    let target: String
    let text: String
  }

  var calls: [Call] = []
  /// What could not be called, with the reason.
  var leftOut: [String] = []
  private(set) var asyncFunction: String?
  private let head: String

  init?(state: String, module: SilModule, isPublicOnly: Bool) {
    guard let open = state.firstIndex(of: "<"), state.hasSuffix(">") else { return nil }
    let base = String(state[..<open])
    let arguments = silSplit(String(state[state.index(after: open)...].dropLast()))
    guard let generics = module.nominals[base]?.generics, generics.count == arguments.count else {
      return nil
    }
    let holdsObjects = module.nominals.canHoldObjects(state)
    head =
      "extension \(base) where "
      + zip(generics, arguments).map { "\($0) == \($1)" }.joined(separator: ", ") + " {"
    for declaration in module.declarations where declaration.owner == base {
      if declaration.isPrivate || (isPublicOnly && !declaration.isPublic) { continue }
      guard let parts = SilSignature(declaration.text) else { continue }
      let isStatic = declaration.text.split(separator: " ").contains("static")
      let result = String(parts.result.dropFirst(4).prefix { $0 != "<" && $0 != "?" })
      let isReturningState = result == base || result == "Self"
      guard
        parts.isMutating || parts.name == "init" || isReturningState || (holdsObjects && !isStatic)
      else { continue }
      let target =
        "\(isStatic ? "static " : "")\(base).\(parts.name)(\(parts.labels.map { "\($0):" }.joined()))"
      let number = calls.count + 1
      if parts.isAsync { asyncFunction = asyncFunction ?? target }
      if let reason = parts.reasonNotToCall {
        leftOut.append("\(target) \(reason)")
      } else if parts.name == "init" {
        let name = "tlaInit\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "static func \(name)\(parts.parameters)\(parts.effects) -> \(state) "
              + "{ \(parts.attempt)\(state)(\(parts.arguments)) }"))
      } else if isStatic {
        let name = "tlaMake\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "static func \(name)\(parts.parameters)\(parts.effects)\(parts.result) "
              + "{ \(parts.attempt)\(state).\(parts.name)(\(parts.arguments)) }"))
      } else {
        let modifier = parts.isMutating ? "mutating " : ""
        let name = "tlaCall\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "@discardableResult \(modifier)func \(name)\(parts.parameters)\(parts.effects)"
              + "\(parts.result) { \(parts.attempt)self.\(parts.name)(\(parts.arguments)) }"))
      }
    }
  }

  var source: String {
    ([head] + calls.map { "  \($0.text)" } + ["}"]).joined(separator: "\n") + "\n"
  }

  /// Takes out the calls that the compiler refused. Returns false when it refused something else.
  mutating func remove(refusedIn errors: String, file: String) -> Bool {
    var reasons: [Int: String] = [:]
    for line in errors.split(separator: "\n") {
      guard let mark = line.range(of: ": error: ") else { continue }
      let place = line[..<mark.lowerBound].split(separator: ":")
      guard place.count >= 3, place[place.count - 3].hasSuffix(file),
        let number = Int(place[place.count - 2]), calls.indices.contains(number - 2)
      else { return false }
      reasons[number - 2] = reasons[number - 2] ?? String(line[mark.upperBound...])
    }
    guard !reasons.isEmpty else { return false }
    for (index, reason) in reasons.sorted(by: { $0.key < $1.key }) {
      leftOut.append("\(calls[index].target) can't be called with the types of the rule: \(reason)")
    }
    calls = calls.enumerated().filter { reasons[$0.offset] == nil }.map(\.element)
    return true
  }
}

/// The parts of a printed declaration such as `mutating func push<S>(_ all: S) throws -> Int where …`.
private struct SilSignature {
  let name: String
  let isMutating: Bool
  private(set) var labels: [String] = []
  private(set) var parameters = ""
  private(set) var arguments = ""
  let effects: String
  let result: String
  let isAsync: Bool
  private(set) var reasonNotToCall: String?

  var attempt: String { effects.isEmpty ? "" : "try " }

  init?(_ text: String) {
    let isInit = !text.contains("func ")
    guard let start = text.range(of: isInit ? "init" : "func ") else { return nil }
    let from = isInit ? start.lowerBound : start.upperBound
    guard let open = text[from...].firstIndex(of: "("), let close = findClosing(open, in: text)
    else {
      return nil
    }
    let head = text[from..<open]
    name = String(head.prefix { $0 != "<" && $0 != "?" && $0 != "!" })
    isMutating = text[..<start.lowerBound].split(separator: " ").contains("mutating")
    // Each generic parameter of its own is tried as an array of the type's elements.
    let own =
      head.contains("<")
      ? silSplit(
        String(head[head.index(after: head.firstIndex(of: "<") ?? head.startIndex)...].dropLast())
      )
      .map { String($0.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) } : []
    func concrete(_ type: String) -> String {
      silReplaceNames(type, Dictionary(own.map { ($0, "[Element]") }) { first, _ in first })
    }
    var rest = String(text[text.index(after: close)...])
    if let mark = rest.range(of: " where ") { rest = String(rest[..<mark.lowerBound]) }
    let arrow = rest.range(of: " -> ")
    let before = arrow.map { rest[..<$0.lowerBound] } ?? rest[...]
    effects = before.contains("throws") ? " throws" : ""
    result = arrow.map { " -> \(concrete(String(rest[$0.upperBound...])))" } ?? ""
    isAsync = before.contains("async")
    if head.contains("?") || head.contains("!") { reasonNotToCall = "can fail" }
    var declared: [String] = []
    var passed: [String] = []
    for (index, item) in silSplit(String(text[text.index(after: open)..<close])).enumerated() {
      guard let colon = item.range(of: ": ") else { return nil }
      let label = String(item[..<colon.lowerBound].prefix { $0 != " " })
      var type = String(item[colon.upperBound...])
      if let value = type.range(of: " = ") { type = String(type[..<value.lowerBound]) }
      if type.hasPrefix("inout ") { reasonNotToCall = "takes an inout parameter" }
      if type.hasSuffix("...") { reasonNotToCall = "takes any number of values" }
      labels.append(label)
      declared.append("_ p\(index): \(concrete(type))")
      passed.append(label == "_" ? "p\(index)" : "\(label): p\(index)")
    }
    parameters = "(\(declared.joined(separator: ", ")))"
    arguments = passed.joined(separator: ", ")
  }
}

func findClosing(_ open: String.Index, in text: String) -> String.Index? {
  var depth = 0
  for index in text[open...].indices {
    if text[index] == "(" { depth += 1 }
    if text[index] == ")" { depth -= 1 }
    if depth == 0 { return index }
  }
  return nil
}
