/// Swift code that visits every state of a generated program and counts what it finds.

private func literals(of type: String) throws -> [String] {
  switch type {
  case "Int": return (-3...3).map(String.init)
  case "Bool": return ["false", "true"]
  case "String": return [#""""#, #""a""#, #""b""#]
  default: throw ScriptError("No values for a parameter of type \(type)")
  }
}

private func isDictionary(_ type: String) -> Bool {
  type.hasPrefix("[") && type.hasSuffix("]") && type.contains(":")
}

/// An expression that gives equal texts for equal values of `type`.
private func canonicalText(of name: String, type: String) -> String {
  let described = "(\(name)).map { String(describing: $0) }"
  switch type {
  case "Int": return "String(\(name))"
  case "Bool": return #"(\#(name) ? "1" : "0")"#
  case "String": return "String(reflecting: \(name))"
  case _ where isDictionary(type):
    return
      #"(\#(name)).map { canonDictKey($0.key) + ":" + canonDictValue($0.value) }.sorted().joined(separator: ",")"#
  case _ where type.hasPrefix("[") && type.hasSuffix("]"):
    return #"\#(described).joined(separator: ",")"#
  case _ where type.hasPrefix("Set<") && type.hasSuffix(">"):
    return #"\#(described).sorted().joined(separator: ",")"#
  case _ where type.hasSuffix("?"): return #"\#(described) ?? "nil""#
  default: return "String(describing: \(name))"
  }
}

extension GeneratedProgram {
  /// `P<id>.runHarness()`, which prints its counts as JSON.
  func harnessLines() throws -> [String] {
    let names = variables.map(\.name)
    let keys = variables.map { canonicalText(of: "s.\($0.name)", type: $0.type) }
    let holds =
      invariants.isEmpty ? "true" : invariants.map { "\($0.name)()" }.joined(separator: " && ")
    var lines = [
      "extension P\(id) {", "  static func runHarness() -> String {",
      "    func canonDictKey<T>(_ value: T) -> String { String(describing: value) }",
      "    func canonDictValue<T>(_ value: T) -> String { String(describing: value) }",
      "    struct H {",
    ]
    lines += variables.map { "      var \($0.name): \($0.type)" }
    lines += [
      "    }",
      "    func snap() -> H { H(\(names.map { "\($0): \($0)" }.joined(separator: ", "))) }",
      "    func restore(_ s: H) {",
    ]
    lines += names.map { "      \($0) = s.\($0)" }
    lines += [
      "    }",
      #"    func stateKey(_ s: H) -> String { [\#(keys.joined(separator: ", "))].joined(separator: "|") }"#,
      "    let initialState = snap()", "    let initialKey = stateKey(initialState)",
      "    var queue: [H] = [initialState]", "    var depth: [String: Int] = [initialKey: 0]",
      "    var seen: Set<String> = [initialKey]", "    var idx = 0",
      "    var violationDepth: Int? = nil", "    while idx < queue.count {",
      "      let state = queue[idx]", "      idx += 1", "      restore(state)",
      "      let stateKeyValue = stateKey(state)", "      let d = depth[stateKeyValue]!",
      "      if violationDepth == nil && !(\(holds)) { violationDepth = d }",
      "      if violationDepth != nil { break }",
    ]
    for (index, function) in functions.filter({ !$0.isPrivate }).enumerated() {
      lines += try callLines(function, index)
    }
    return lines + [
      "    }", "    let trace = violationDepth.map { $0 + 1 } ?? 0",
      #"    return "{\"states\":\(seen.count),\"violates\":\(violationDepth != nil),\"traceStates\":\(trace)}""#,
      "  }", "}",
    ]
  }

  /// Calls `function` with every combination of argument values.
  private func callLines(_ function: GeneratedFunction, _ index: Int) throws -> [String] {
    var opening: [String] = []
    var closing: [String] = []
    var indent = "      "
    var arguments: [String] = []
    for (position, parameter) in function.parameters.enumerated() {
      let name = "\(index)_\(position)"
      let values = try literals(of: parameter.type).joined(separator: ", ")
      opening.append("\(indent)let vals\(name): [\(parameter.type)] = [\(values)]")
      opening.append("\(indent)for v\(name) in vals\(name) {")
      closing.insert("\(indent)}", at: 0)
      arguments.append("v\(name)")
      indent += "  "
    }
    let call = [
      "do {", "  restore(state)", "  \(function.name)(\(arguments.joined(separator: ", ")))",
      "  let next = snap()", "  let nextKey = stateKey(next)",
      "  if seen.insert(nextKey).inserted { depth[nextKey] = d + 1; queue.append(next) }", "}",
    ]
    return opening + call.map { indent + $0 } + closing
  }
}

/// One Swift file that runs the program whose position is its first argument.
func makeBatchSource(_ programs: [GeneratedProgram]) throws -> String {
  var lines: [String] = []
  for program in programs {
    lines += program.typeLines + [""]
    lines += try program.harnessLines() + [""]
  }
  lines += [
    "let batchArgs = CommandLine.arguments", "let batchIndex = Int(batchArgs[1])!",
    "switch batchIndex {",
  ]
  lines += programs.enumerated().map {
    "  case \($0.offset): print(P\($0.element.id).runHarness())"
  }
  return (lines + ["  default: break", "}"]).joined(separator: "\n") + "\n"
}
