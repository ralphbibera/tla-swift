import Foundation

private let proofArithmetic = [
  #"SilTrap(message) == [k |-> "trap"]"#,
  #"SilChecked(z, n) == LET half == 2 ^ (n - 1) overflow == z < -half \/ z >= half IN <<IF overflow THEN ((z + half) % (2 * half)) - half ELSE z, overflow>>"#,
  "SilAddS(a, b, n) == SilChecked(a + b, n)",
  "SilSubS(a, b, n) == SilChecked(a - b, n)",
  "SilMulS(a, b, n) == SilChecked(a * b, n)",
]

private func proofDomain(_ type: String, in module: SilModule, depth: Int = 0) throws -> String {
  if type == "Int" { return "Int" }
  if type == "Bool" { return "BOOLEAN" }
  if depth < 64, let nominal = module.nominals[type] {
    switch nominal.kind {
    case .enumeration
    where !nominal.cases.isEmpty && nominal.cases.allSatisfy({ $0.payload == nil }):
      return "{" + nominal.cases.map { "[t |-> \"\($0.name)\"]" }.joined(separator: ", ") + "}"
    case .structure:
      if nominal.fields.isEmpty { return "{0}" }
      let fields = try nominal.fields.map {
        "\($0.name): \(try proofDomain($0.type, in: module, depth: depth + 1))"
      }
      return "[" + fields.joined(separator: ", ") + "]"
    default: break
    }
  }
  throw SilError(description: "a proof for \(type) is not translated yet")
}

private func orderProofOperators(_ bodies: [String]) throws -> (text: String, names: String) {
  let operators = try bodies.map { body in
    try tokenize("---- MODULE Operators ----\n\(body)\n====").filter {
      $0.line > 1 && $0.kind == .identifier
    }.map(\.text)
  }
  let names = Set(operators.compactMap(\.first))
  var pending = Array(bodies.indices)
  var ordered: [Int] = []
  var defined: Set<String> = []
  while !pending.isEmpty {
    let start = pending.count
    for index in pending {
      let words = operators[index]
      guard let head = words.first else { throw SilError(description: "missing proof operator") }
      for word in words where (word.hasPrefix("Sil") || word == "Assert") && !names.contains(word) {
        throw SilError(description: "\(word) is not translated for proofs yet")
      }
      if names.intersection(words.dropFirst()).isSubset(of: defined) {
        ordered.append(index)
        defined.insert(head)
      }
    }
    pending.removeAll { defined.contains(operators[$0][0]) }
    guard pending.count < start else {
      throw SilError(description: "recursive calls are not translated for proofs yet")
    }
  }
  return (
    ordered.map { bodies[$0] }.joined(separator: "\n\n"),
    ordered.map { operators[$0][0] }.joined(separator: ", ")
  )
}

func makeSilProof(_ paths: [String], name: String) throws -> String {
  var tags = SilTags()
  for path in paths { try tags.read(String(contentsOfFile: path, encoding: .utf8)) }
  let tagged = tags.rules
  for rule in tagged where tags.properties[rule] != .always {
    throw SilError(description: "only @always is translated for proofs yet (in \(rule))")
  }
  var module = try readSilProgram(paths)
  addStaticStarts(to: &module)
  let translator = SilTranslator(module)
  let starts = try findGlobalStarts(nil, in: module, translator)
  guard !starts.isEmpty else {
    throw SilError(
      description: "tla-swift finds no state to prove: declare the state with a top-level var")
  }
  let functions = callableFunctions(module).filter {
    !$0.name.contains(".") && $0.type.contains("@convention(thin)")
  }
  let rules = functions.filter {
    returnedType($0) == "Bool" && SilTranslator.parameterTypes($0.type).isEmpty
      && (tagged.isEmpty || tagged.contains(SilTranslator.identifier($0.name)))
  }
  guard !rules.isEmpty,
    tagged.allSatisfy({ tag in rules.filter { SilTranslator.identifier($0.name) == tag }.count == 1
    })
  else {
    throw SilError(description: "a proof needs a top-level Boolean rule without parameters")
  }
  let actions = functions.filter { f in !rules.contains { $0 === f } }
  let reachable = findReachable((functions + starts.map(\.function)).map(\.symbol), in: module)
  for function in reachable {
    try function.requireAcyclicBlocks()
    if function.lines.contains(where: { $0.contains("Array<") }) {
      throw SilError(description: "arrays in \(function.name) are not translated for proofs yet")
    }
  }
  for function in functions + starts.map(\.function) {
    guard !translator.usesHeap(function.symbol), !isGeneric(function),
      !function.type.contains("@error"),
      !function.type.contains("@out"), !function.type.contains("@inout")
    else {
      throw SilError(description: "\(function.name) is not translated for proofs yet")
    }
  }
  func call(_ function: SilFunction, _ arguments: [String], _ state: String) -> String {
    let inputs = arguments + (translator.usesGlobals(function.symbol) ? [state] : [])
    let op = translator.operatorName(function.symbol)
    return inputs.isEmpty ? op : "\(op)(\(inputs.joined(separator: ", ")))"
  }
  var fields: [String] = []
  var initial = "[" + starts.map { "\($0.field) |-> 0" }.joined(separator: ", ") + "]"
  var bindings: [String] = []
  var completed: [String] = []
  for (index, start) in starts.enumerated() {
    guard
      let global = module.globals.first(where: { translator.globalField($0.symbol) == start.field })
    else {
      throw SilError(description: "unknown global \(start.field)")
    }
    fields.append("\(start.field): \(try proofDomain(global.type, in: module))")
    let isStatic = start.function.symbol == staticStart(global)
    let result = call(start.function, isStatic ? [] : ["0"], initial)
    bindings.append("start\(index) == \(result)")
    completed.append("start\(index).k = \"ret\"")
    let next =
      isStatic ? "[\(initial) EXCEPT !.\(start.field) = start\(index).r]" : "start\(index).g"
    bindings.append("state\(index) == \(next)")
    initial = "state\(index)"
  }
  let stateDomain = "[" + fields.joined(separator: ", ") + "]"
  let conditions = rules.map { rule in
    let result = call(rule, [], "state")
    let unchanged = translator.usesGlobals(rule.symbol) ? " /\\ \(result).g = state" : ""
    return "(\(result).k = \"ret\" /\\ \(result).r\(unchanged))"
  }
  let invariant = "Inv(state) == " + conditions.joined(separator: " /\\ ")
  completed.append("Inv(\(initial))")
  var goals = ["LET \(bindings.joined(separator: " ")) IN \(completed.joined(separator: " /\\ "))"]
  for action in actions {
    let types = SilTranslator.parameterTypes(action.type).map { removeAttributes($0).type }
    let arguments = types.indices.map { "arg\($0)" }
    var bounds = ["state \\in \(stateDomain)"]
    for (arg, type) in zip(arguments, types) {
      bounds.append("\(arg) \\in \(try proofDomain(type, in: module))")
    }
    let result = call(action, arguments, "state")
    let after = translator.usesGlobals(action.symbol) ? "done.g" : "state"
    goals.append(
      "\\A \(bounds.joined(separator: ", ")) : LET done == \(result) IN (Inv(state) /\\ done.k = \"ret\") => Inv(\(after))"
    )
  }
  try translator.translateReachable()
  let ordered = try orderProofOperators(proofArithmetic + translator.definitions + [invariant])
  let theorems = goals.map { "THEOREM \($0)\n  BY Z3 DEF \(ordered.names)" }
  return """
    ---- MODULE \(name) ----
    EXTENDS Integers, TLAPS

    \(ordered.text)

    \(theorems.joined(separator: "\n\n"))
    ====

    """
}
