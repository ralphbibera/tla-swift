import Foundation

/// A function or init as the compiler prints its declaration.
struct SilDeclaration {
  let owner: String
  let text: String

  private var words: [Substring] { text.split(separator: " ") }
  var isPublic: Bool { words.contains("public") || words.contains("open") }
  var isPrivate: Bool { words.contains("private") || words.contains("fileprivate") }
}

extension SilFunction {
  /// Written for the check, to call a function of the program with certain types.
  var isForwarding: Bool { symbol.contains("tlaSwiftCall") }
}

/// Swift that calls each function of a generic type with the types that the rule uses, so that the
/// compiler makes a copy of everything they need.
struct SilDriver {
  struct Call {
    /// The name in the driver, such as `tlaSwiftCall3`.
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
    let isObject = module.nominals[state]?.kind == .object
    head =
      "extension \(base) where "
      + zip(generics, arguments).map { "\($0) == \($1)" }.joined(separator: ", ") + " {"
    for declaration in module.declarations where declaration.owner == base {
      if declaration.isPrivate || (isPublicOnly && !declaration.isPublic) { continue }
      if let setter = SilSubscript(declaration.text) {
        let name = "tlaSwiftCall\(calls.count + 1)"
        calls.append(
          Call(
            name: name, target: "\(base).subscript.setter",
            text: "\(isObject ? "" : "mutating ")func \(name)\(setter.parameters) "
              + "{ self[\(setter.arguments)] = value }"))
        continue
      }
      guard let parts = SilSignature(declaration.text) else { continue }
      let isStatic = declaration.text.split(separator: " ").contains("static")
      let result = String(parts.result.dropFirst(4).prefix { $0 != "<" && $0 != "?" })
      let isReturningState = result == base || result == "Self"
      guard !isStatic || isReturningState else { continue }
      let target =
        "\(isStatic ? "static " : "")\(base).\(parts.name)(\(parts.labels.map { "\($0):" }.joined()))"
      let number = calls.count + 1
      if parts.isAsync { asyncFunction = asyncFunction ?? target }
      if let reason = parts.reasonNotToCall {
        leftOut.append("\(target) \(reason)")
      } else if parts.name == "init" {
        let name = "tlaSwiftCallInit\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "static func \(name)\(parts.parameters)\(parts.effects) -> \(state) "
              + "{ \(parts.attempt)\(state)(\(parts.arguments)) }"))
      } else if isStatic {
        let name = "tlaSwiftCallMake\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "static func \(name)\(parts.parameters)\(parts.effects)\(parts.result) "
              + "{ \(parts.attempt)\(state).\(parts.name)(\(parts.arguments)) }"))
      } else {
        let modifier = parts.isMutating ? "mutating " : ""
        let name = "tlaSwiftCall\(number)"
        calls.append(
          Call(
            name: name, target: target,
            text: "@discardableResult \(modifier)func \(name)\(parts.parameters)\(parts.effects)"
              + "\(parts.result) { \(parts.attempt)self.\(parts.name)(\(parts.arguments)) }"))
      }
    }
    for getter in module.getters where getter.owner == base && !getter.isPrivate {
      guard !isPublicOnly || getter.isPublic, let parts = SilSignature(getter.text),
        !getter.text.split(separator: " ").contains("static")
      else { continue }
      let number = calls.count + 1
      let access = parts.name == "subscript" ? "[\(parts.arguments)]" : ".\(parts.name)"
      calls.append(
        Call(
          name: "tlaSwiftCallRead\(number)", target: "\(base).\(parts.name).getter",
          text: "func tlaSwiftCallRead\(number)\(parts.parameters)\(parts.result) { self\(access) }"
        ))
    }
  }

  var source: String {
    ([head] + calls.map { "  \($0.text)" } + ["}"]).joined(separator: "\n") + "\n"
  }

  /// Takes out the calls that the compiler refused. Returns false when it refused something else.
  mutating func remove(refusedIn errors: String, file: String) -> Bool {
    guard let reasons = silRefusedLines(errors, file: file, count: calls.count, first: 2) else {
      return false
    }
    for (index, reason) in reasons.sorted(by: { $0.key < $1.key }) {
      leftOut.append("\(calls[index].target) can't be called with the types of the rule: \(reason)")
    }
    calls = calls.enumerated().filter { reasons[$0.offset] == nil }.map(\.element)
    return true
  }
}

/// The calls that the compiler refused, by their place, when `file` has one on each line from
/// `first` on. Nil when it refused something else.
func silRefusedLines(
  _ errors: String, file: String, count: Int, first: Int = 1
) -> [Int: String]? {
  var reasons: [Int: String] = [:]
  for line in errors.split(separator: "\n") {
    guard let mark = line.range(of: ": error: ") else { continue }
    let place = line[..<mark.lowerBound].split(separator: ":")
    guard place.count >= 3, place[place.count - 3].hasSuffix(file),
      let number = Int(place[place.count - 2]), (0..<count).contains(number - first)
    else { return nil }
    reasons[number - first] = reasons[number - first] ?? String(line[mark.upperBound...])
  }
  return reasons.isEmpty ? nil : reasons
}

/// The parts of a declaration such as `subscript(_ i: Int) -> T? { get set }`.
private struct SilSubscript {
  let parameters: String
  let arguments: String

  init?(_ text: String) {
    let words = text.split(separator: " ")
    guard !words.contains("func"), !words.contains("static"),
      !words.contains(where: { $0.hasSuffix("(set)") }), text.hasSuffix("{ get set }"),
      let start = text.range(of: "subscript("),
      let close = findClosing(text.index(before: start.upperBound), in: text)
    else { return nil }
    // A parameter of a subscript has a label only when it is written with two names.
    let items = silSplit(String(text[start.upperBound..<close])).map {
      $0.prefix { $0 != ":" }.contains(" ") ? $0 : "_ " + $0
    }
    let result = text[text.index(after: close)...].dropLast(" { get set }".count)
    let method = "mutating func subscript(\(items.joined(separator: ", ")))\(result)"
    guard let parts = SilSignature(method), parts.reasonNotToCall == nil else { return nil }
    parameters = "(_ value: \(parts.result.dropFirst(4)), \(parts.parameters.dropFirst())"
    arguments = parts.arguments
  }
}

/// The parts of a printed declaration such as `mutating func push<S>(_ all: S) throws -> Int where …`.
struct SilSignature {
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

  /// `add(_:)` in its type, such as `Canvas.add(_:)`.
  func name(in owner: String) -> String {
    (owner.isEmpty ? "" : owner + ".") + "\(name)(\(labels.map { "\($0):" }.joined()))"
  }

  /// `types` are for its own generic parameters, and the last ones for each parameter that is a
  /// `some`. Without them, each generic parameter becomes an array.
  init?(_ text: String, types: [String]? = nil) {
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
    let own =
      head.contains("<")
      ? silSplit(
        String(head[head.index(after: head.firstIndex(of: "<") ?? head.startIndex)...].dropLast())
      )
      .map { String($0.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) } : []
    let chosen = zip(own, types ?? own.map { _ in "[Element]" }).map { ($0, $1) }
    var opaque = (types ?? []).dropFirst(own.count)
    func concrete(_ type: String) -> String {
      var type = silReplaceNames(type, Dictionary(chosen) { first, _ in first })
      while !opaque.isEmpty, let start = type.range(of: "some ") {
        let end = type[start.upperBound...].firstIndex { ",)]>".contains($0) } ?? type.endIndex
        type.replaceSubrange(start.lowerBound..<end, with: opaque.removeFirst())
      }
      return type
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
