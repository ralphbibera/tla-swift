import Foundation

private struct BadReference: Error {
  let message: String
}

private struct ComparedFunction {
  let name: String
  let function: SilFunction
  let translator: SilTranslator
  let parameters: [String]
  let prefix: String

  init(_ reference: String, prefix: String) throws {
    guard let split = reference.lastIndex(of: ":"), split != reference.startIndex,
      reference.index(after: split) != reference.endIndex
    else { throw BadReference(message: "\(reference) isn't a <file>:<function>") }
    let path = URL(fileURLWithPath: String(reference[..<split])).standardizedFileURL.path
    let target = String(reference[reference.index(after: split)...])
    guard FileManager.default.fileExists(atPath: path) else {
      throw BadReference(message: "no such file: \(path)")
    }
    let module = try readSilProgram([path])
    let matches = callableFunctions(module).filter { $0.name.hasPrefix(target + "(") }
    guard let match = matches.first else {
      throw BadReference(message: "no top-level function \(target) in \(path)")
    }
    guard matches.count == 1, !isGeneric(match), !match.isAsync,
      !match.type.contains("@out"), !match.type.contains("@inout")
    else { throw SilError(description: "\(reference) has an unsupported signature") }
    name = target
    self.prefix = prefix
    function = match
    parameters = SilTranslator.parameterTypes(match.type).map { removeAttributes($0).type }
    translator = SilTranslator(module, prefix: prefix)
    guard !translator.usesGlobals(match.symbol), !translator.usesHeap(match.symbol) else {
      throw SilError(description: "\(reference) uses globals or classes")
    }
  }

  func collectNumbers(_ numbers: inout Set<Int>) throws {
    let functions = findReachable([function.symbol], in: translator.module)
    var pending = Set(functions.map(\.symbol))
    while !pending.isEmpty {
      let start = pending.count
      for callee in functions where pending.contains(callee.symbol) {
        let calls = callee.blocks.flatMap(\.instructions).filter { $0.name == "function_ref" }
        if !calls.contains(where: { pending.contains(String($0.text.prefix { $0 != " " })) }) {
          pending.remove(callee.symbol)
        }
      }
      guard pending.count < start else {
        throw SilError(description: "recursive calls in \(name) are not translated yet")
      }
    }
    for callee in functions {
      // The translator has an operator of its own for a library function that calls a closure.
      if silClosureLoop(translator.module.libraryName(callee.symbol)) != nil { continue }
      try callee.requireAcyclicBlocks()
      for instruction in callee.blocks.flatMap(\.instructions)
      where instruction.name == "integer_literal" && !instruction.text.contains("Builtin.Int1,") {
        guard let literal = silSplit(instruction.text).last, let n = Int(literal) else { continue }
        numbers.insert(n)
        if n > Int.min { numbers.insert(n - 1) }
        if n < Int.max { numbers.insert(n + 1) }
      }
    }
  }

  func translate(_ inputs: [String], as label: String) throws -> String {
    let op = translator.operatorName(function.symbol)
    try translator.translateReachable()
    let call = inputs.isEmpty ? op : "\(op)(\(inputs.joined(separator: ", ")))"
    return (translator.declarations + translator.definitions + ["\(label) == \(call)"]).joined(
      separator: "\n")
  }
}

private func compareSil(_ references: [String]) throws -> (Int, String) {
  guard references.count == 2 else {
    throw BadReference(message: "Usage: tla same <file>:<function> <file>:<function>")
  }
  let left = try ComparedFunction(references[0], prefix: "Left")
  let right = try ComparedFunction(references[1], prefix: "Right")
  let labels = left.name == right.name ? references : [left.name, right.name]
  let pair = labels.joined(separator: " and ")
  guard left.parameters == right.parameters,
    returnedType(left.function) == returnedType(right.function)
  else { throw SilError(description: "\(pair) have different types") }
  var numbers = Set(-3...3)
  // A difference in how two functions overflow shows only near the limits.
  let limits = [Int.min, Int.min + 1, Int.max / 2 + 1, Int.max - 1, Int.max]
  try left.collectNumbers(&numbers)
  try right.collectNumbers(&numbers)
  let hasFewInputs = left.parameters.count <= 3
  if hasFewInputs { numbers.formUnion(limits) }
  var isComplete = true
  func domain(_ type: String, depth: Int = 0) throws -> String {
    let type = canonicalType(type)
    func tuple(_ types: [String]) throws -> String {
      let sets = try types.map { try domain($0, depth: depth + 1) }
      let names = sets.indices.map { "part\(depth)_\($0)" }
      let choices = zip(names, sets).map { "\($0) \\in \($1)" }.joined(separator: ", ")
      return "{<<\(names.joined(separator: ", "))>> : \(choices)}"
    }
    if type == "Bool" { return "BOOLEAN" }
    if type == "Int" {
      isComplete = false
      return "{" + numbers.sorted().map(silInteger).joined(separator: ", ") + "}"
    }
    if depth < 64, type.hasPrefix("Optional<"), let wrapped = silArguments(type).first {
      return "SilOptionals(\(try domain(wrapped, depth: depth + 1)))"
    }
    if depth < 64, type.hasPrefix("Array<"), let element = silArguments(type).first {
      let set = try domain(element, depth: depth + 1)
      isComplete = false
      let (a, b) = ("first\(depth)", "second\(depth)")
      return
        "({<<>>} \\cup {<<\(a)>> : \(a) \\in \(set)} \\cup {<<\(a), \(b)>> : \(a), \(b) \\in SilTake(\(set), 5)})"
    }
    if depth < 64, type.hasPrefix("("), type != "()", !type.contains(" -> ") {
      return try tuple(tupleTypes(String(type.dropFirst().dropLast())))
    }
    guard depth < 64, let a = left.translator.module.nominals[type],
      let b = right.translator.module.nominals[type], a.kind == b.kind,
      a.fields.elementsEqual(b.fields, by: ==), a.cases.elementsEqual(b.cases, by: ==)
    else { throw SilError(description: "cannot compare values of type \(type)") }
    if a.kind == .enumeration, !a.cases.isEmpty {
      return try "("
        + a.cases.map { item in
          guard let payload = item.payload else { return "{[t |-> \"\(item.name)\"]}" }
          let types = tupleTypes(payload)
          let isTuple = types.count != 1 || labelLength(payload) != nil
          let set = try isTuple ? tuple(types) : domain(types[0], depth: depth + 1)
          return "{[t |-> \"\(item.name)\", v |-> value\(depth)] : value\(depth) \\in \(set)}"
        }.joined(separator: " \\cup ") + ")"
    }
    guard a.kind == .structure else { throw SilError(description: "\(type) is not translated yet") }
    if a.fields.isEmpty { return "{0}" }
    let fields = try a.fields.map { "\($0.name): \(try domain($0.type, depth: depth + 1))" }
    return "[" + fields.joined(separator: ", ") + "]"
  }
  let result = returnedType(left.function)
  let thrown = Set(
    try [left, right].flatMap { side in
      findReachable([side.function.symbol], in: side.translator.module).flatMap(\.blocks)
        .flatMap(\.instructions).filter { $0.name == "alloc_existential_box" }.compactMap {
          silSplit($0.text).last.map { String($0.dropFirst()) }
        }
    })
  for type in thrown.sorted() where !isSameType(type, left, right) {
    throw SilError(description: "both throw \(type), which isn't the same type in both")
  }
  if result != "()" { _ = try domain(result) }
  isComplete = true
  let inputs = left.parameters.indices.map { "arg\($0)" }
  let domains = try left.parameters.map { try domain($0) }
  let source = """
    ---- MODULE Comparison ----
    EXTENDS SwiftLibrary
    \(inputs.isEmpty ? "" : "VARIABLES " + inputs.joined(separator: ", "))
    SilTrap(message) == [k |-> "skip", r |-> 0]
    \(try left.translate(inputs, as: "First"))
    \(try right.translate(inputs, as: "Second"))
    \(domains.enumerated().map { "Inputs\($0.offset) == \($0.element)" }.joined(separator: "\n"))
    Equal == IF First.k # Second.k THEN FALSE ELSE IF First.k = "throw" /\\ "t" \\in DOMAIN First.r /\\ First.r.t # Second.r.t THEN FALSE ELSE First.r = Second.r
    FirstThrow == First.k = "throw"
    SecondThrow == Second.k = "throw"
    FirstCrash == First.k = "skip"
    SecondCrash == Second.k = "skip"
    FirstValue == First.r
    SecondValue == Second.r
    ====
    """
  let previous = allowsWideIntegers
  allowsWideIntegers = true
  defer { allowsWideIntegers = previous }
  let library: (String) -> String? = { $0 == silLibraryModuleName ? silLibraryModule : nil }
  let order = try createTlcOrder(.text(source), library)
  let config = try parseConfig("", .master)
  // Strings inside records are compared by identity, so equal ones must be shared first.
  try order.collectStringOrder(config, [], [], resetStringOrder())
  let spec = try createEnvironment(
    config,
    EnvironmentOptions(
      source: .text(source), loadModule: library, order: order, print: { _ in },
      files: FileSystem()))
  let env = spec.environment
  func read(_ name: String, _ state: State) throws -> Value {
    guard let key = env.rootKeys.get(name), let definition = env.definitions.get(key) else {
      throw SilError(description: "missing operator \(name)")
    }
    return try evaluate(
      definition.body, Context(environment: env, scope: nil, state: state, next: nil))
  }
  func distance(_ value: Value) -> Double {
    if case .number(let number) = value { return Double(number.magnitude) }
    guard case .object(let object) = value, object.kind == .function else { return 0 }
    let parts = object.asFunction.range
    return (0..<parts.length).reduce(0) { $0 + distance(parts[$1]) }
  }
  // Small numbers first, because they make the clearest example.
  let samples = try inputs.indices.map {
    try enumerateSet(read("Inputs\($0)", emptyState)).items.enumerated().sorted {
      (distance($0.element), $0.offset) < (distance($1.element), $1.offset)
    }.map(\.element)
  }
  guard samples.allSatisfy({ !$0.isEmpty }) else {
    throw SilError(description: "empty input domain")
  }
  var indices = inputs.map { _ in 0 }
  while true {
    let values = inputs.indices.map { samples[$0][indices[$0]] }
    let state = ValueArray(values)
    let equal: Bool
    do {
      guard case .boolean(let answer) = try read("Equal", state) else {
        throw SilError(description: "comparison did not return a Boolean")
      }
      equal = answer
    } catch is TlaEvaluationError where !isComplete {
      // The evaluator can't compute some values near the limits. The proof still covers them.
      equal = true
    }
    if !equal {
      func outcome(_ label: String, _ side: ComparedFunction) throws -> String {
        if case .boolean(true) = try read(label + "Crash", state) { return "traps" }
        let value = try read(label + "Value", state)
        let module = side.translator.module
        if case .boolean(true) = try read(label + "Throw", state) {
          let thrown = silBetween(side.function.type + ")", "@error ", ")") ?? "any Error"
          return "throws \(try describe(value, as: silSplit(thrown)[0], in: module))"
        }
        return "returns \(try describe(value, as: result, in: module))"
      }
      let given = try zip(values, left.parameters).map {
        try describe($0, as: $1, in: left.translator.module)
      }.joined(separator: ", ")
      return (
        12,
        """
        different: \(pair) differ for (\(given))
          \(labels[0]) \(try outcome("First", left))
          \(labels[1]) \(try outcome("Second", right))
        """
      )
    }
    guard let i = indices.indices.last(where: { indices[$0] + 1 < samples[$0].count }) else {
      break
    }
    indices[i] += 1
    for j in indices.indices where j > i { indices[j] = 0 }
  }
  let assumptions = try requireComparable(left, right)
  let answer = "same: \(pair) do the same for every input\(assumptions)"
  if isComplete { return (0, answer) }
  let tried =
    "no difference found for \(pair) on Int from -3 to 3, \(hasFewInputs ? "near its limits " : "")and literal samples\(left.parameters.contains { $0.contains("Array<") } ? " and arrays of up to 2 elements" : "")"
  let proof = try proveSame(left, right)
  if case .missing? = findSolvers(ProcessInfo.processInfo.environment)["z3"] {
    throw SilError(
      description: "\(tried), and the proof for every input needs Z3, which is not installed")
  }
  let isProved = try waitForAsync {
    var options = ProveOptions(source: proof)
    options.cache = .disabled
    options.isTyped = true
    let result = try await prove(options)
    return !result.obligations.isEmpty
      && result.obligations.allSatisfy { $0.status == .proved || $0.status == .trivial }
  }
  guard isProved else {
    throw SilError(description: "\(tried), and Z3 found no proof for every input")
  }
  return (0, answer)
}

/// Whether both programs declare the type in the same way, with everything inside it.
private func isSameType(
  _ type: String, _ left: ComparedFunction, _ right: ComparedFunction, within: Set<String> = []
) -> Bool {
  let type = canonicalType(type)
  if SilTranslator.isScalar(type) || type == "String" || within.contains(type) { return true }
  if ["Optional<", "Array<"].contains(where: type.hasPrefix) {
    return silArguments(type).allSatisfy { isSameType($0, left, right, within: within) }
  }
  guard let a = left.translator.module.nominals[type],
    let b = right.translator.module.nominals[type], a.kind == b.kind, a.kind != .object,
    a.fields.elementsEqual(b.fields, by: ==), a.cases.elementsEqual(b.cases, by: ==)
  else { return false }
  let parts = a.fields.map(\.type) + a.cases.compactMap(\.payload).flatMap(silSplit)
  return parts.allSatisfy { part in
    let plain = part.components(separatedBy: ": ").last ?? part
    return isSameType(plain, left, right, within: within.union([type]))
  }
}

private func readText(_ value: Value) throws -> String {
  String(try formatValue(value).dropFirst().dropLast())
}

/// A value about as Swift writes it, such as `nil`, `[1, 2]` or `.pay(3)`.
private func describe(_ value: Value, as type: String, in module: SilModule) throws -> String {
  let type = canonicalType(type)
  if case .boolean(let flag) = value { return String(flag) }
  guard case .object(let object) = value, object.kind == .function else {
    return type == "()" ? "()" : try formatValue(value)
  }
  let function = object.asFunction
  let parts = (0..<function.range.length).map { function.range[$0] }
  func list(_ types: [String]) throws -> String {
    try zip(parts, types).map { try describe($0, as: $1, in: module) }.joined(separator: ", ")
  }
  if type.hasPrefix("Array<"), let element = silArguments(type).first {
    return "[\(try list(parts.map { _ in element }))]"
  }
  if type.hasPrefix("("), type.hasSuffix(")") {
    return "(\(try list(tupleTypes(String(type.dropFirst().dropLast())))))"
  }
  var fields: [String: Value] = [:]
  for (index, part) in parts.enumerated() where function.domain.length == parts.count {
    guard case .string = function.domain[index] else { return try formatValue(value) }
    fields[try readText(function.domain[index])] = part
  }
  let tag = try fields["t"].map(readText)
  if type.hasPrefix("Optional<"), let wrapped = silArguments(type).first {
    guard tag == "some", let inside = fields["v"] else { return "nil" }
    return try describe(inside, as: wrapped, in: module)
  }
  if type == "any Error", let tag, let inside = fields["v"] {
    let text = try describe(inside, as: tag, in: module)
    return text.hasPrefix(".") ? tag + text : text
  }
  guard let nominal = module.nominals[type] else { return try formatValue(value) }
  if nominal.kind == .structure {
    let shown = try nominal.fields.compactMap { field in
      try fields[field.name].map {
        "\(field.name): \(try describe($0, as: field.type, in: module))"
      }
    }
    return "\(type)(\(shown.joined(separator: ", ")))"
  }
  guard let tag else { return try formatValue(value) }
  guard let payload = nominal.cases.first(where: { $0.name == tag })?.payload,
    let inside = fields["v"]
  else { return ".\(tag)" }
  let types = tupleTypes(payload)
  let isTuple = types.count != 1 || labelLength(payload) != nil
  let text = try describe(
    inside, as: isTuple ? "(\(types.joined(separator: ", ")))" : types[0], in: module)
  return isTuple && text.hasPrefix("(") ? ".\(tag)\(text)" : ".\(tag)(\(text))"
}

/// Refuses code whose effects the comparison doesn't see, and says what it takes for granted.
private func requireComparable(_ left: ComparedFunction, _ right: ComparedFunction) throws
  -> String
{
  var hasNumbers = false
  var hasCrash = false
  for side in [left, right] {
    let maker = try SilProofMaker(side.translator.module, prefix: side.prefix)
    try maker.checkBodies(of: side.function)
    for function in findReachable([side.function.symbol], in: side.translator.module)
    where !function.isLibrary {
      let instructions = function.blocks.flatMap(\.instructions)
      if instructions.contains(where: { $0.text.hasPrefix("@$ss5print_") }) {
        throw SilError(description: "\(function.name) prints, which the comparison doesn't see")
      }
      // A call that never returns can crash, end the program or wait forever.
      let completed = maker.completedInstructions(function).count
      for instruction in instructions where completed < instructions.count {
        guard instruction.name == "function_ref" else { continue }
        let symbol = String(instruction.text.prefix { $0 != " " })
        guard side.translator.module.functions[symbol] == nil,
          instruction.text.contains(" -> Never"), !symbol.hasPrefix("@$ss17_assertionFailure")
        else { continue }
        throw SilError(
          description:
            "\(function.name) calls \(side.translator.module.externalNames[symbol] ?? symbol), which never returns"
        )
      }
      if instructions.contains(where: { $0.text.contains("Builtin.Int64") }) { hasNumbers = true }
      if instructions.contains(where: { ["cond_fail", "unreachable"].contains($0.name) }) {
        hasCrash = true
      }
    }
  }
  let assumed = [
    hasNumbers ? "Int has 64 bits" : nil, hasCrash ? "two crashes are the same" : nil,
  ].compactMap { $0 }
  return assumed.isEmpty ? "" : "\n  Assumed: \(assumed.joined(separator: ", and "))."
}

/// A theorem that says that both functions return the same, throw the same or both crash.
private func proveSame(_ left: ComparedFunction, _ right: ComparedFunction) throws -> String {
  var operators: [String] = []
  var calls: [String] = []
  var domains: [String] = []
  for side in [left, right] {
    let maker = try SilProofMaker(side.translator.module, prefix: side.prefix)
    let parameters = try maker.readParameters(side.function)
    domains = parameters.domains
    calls.append(maker.call(side.function, parameters.arguments, ""))
    try maker.translator.translateReachable()
    operators += maker.translatedOperators
  }
  let ends = #"{"ret", "throw"}"#
  let same =
    #"(left.k = "ret" /\ right.k = "ret" /\ left.r = right.r) \/ (left.k = "throw" /\ right.k = "throw" /\ left.r = right.r)"#
    + " \\/ (left.k \\notin \(ends) /\\ right.k \\notin \(ends))"
  let bounds = domains.isEmpty ? "" : "\\A \(domains.joined(separator: ", ")) : "
  return try withLargeStack {
    let text = try ProofOperators(proofArithmetic + operators, loops: []).text
    let parsed = try parseModule(
      """
      ---- MODULE Comparison ----
      EXTENDS Integers

      \(text)

      Goal == \(bounds)LET left == \(calls[0]) right == \(calls[1]) IN \(same)
      ====

      """)
    guard let goal = parsed.definitions.last else {
      throw SilError(description: "missing proof goal")
    }
    let unfolder = SilProofUnfolder(parsed.definitions, loops: [:], objects: [:])
    return """
      ---- MODULE Comparison ----
      EXTENDS Integers, TLAPS

      THEOREM
        \(try unfolder.unfold(goal.body, isInRange: true))
        BY Z3
      ====

      """
  }
}

func runSame(_ args: [String]) -> Int {
  do {
    let (status, message) = try compareSil(args)
    writeStdout(message + "\n")
    return status
  } catch let error as BadReference {
    writeStderr("\(error.message)\n")
    return 255
  } catch {
    let reason = (error as? TlaError).map(describeEngineError) ?? "\(error)"
    writeStderr("TlaComparisonError: cannot tell: \(reason)\n")
    return 75
  }
}
