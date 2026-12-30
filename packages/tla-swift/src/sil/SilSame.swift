import Foundation

private struct BadReference: Error {
  let message: String
}

private struct ComparedFunction {
  let name: String
  let function: SilFunction
  let translator: SilTranslator
  let parameters: [String]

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
    guard matches.count == 1, !isGeneric(match), !match.type.contains("@error"),
      !match.type.contains("@out"), !match.type.contains("@inout")
    else { throw SilError(description: "\(reference) has an unsupported signature") }
    name = target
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
  try left.collectNumbers(&numbers)
  try right.collectNumbers(&numbers)
  var isComplete = true
  func domain(_ type: String, depth: Int = 0) throws -> String {
    if type == "Bool" { return "BOOLEAN" }
    if type == "Int" {
      isComplete = false
      return "{" + numbers.sorted().map(silInteger).joined(separator: ", ") + "}"
    }
    guard depth < 64, let a = left.translator.module.nominals[type],
      let b = right.translator.module.nominals[type], a.kind == b.kind,
      a.fields.elementsEqual(b.fields, by: ==), a.cases.elementsEqual(b.cases, by: ==)
    else { throw SilError(description: "cannot compare values of type \(type)") }
    if a.kind == .enumeration, !a.cases.isEmpty, a.cases.allSatisfy({ $0.payload == nil }) {
      return "{" + a.cases.map { "[t |-> \"\($0.name)\"]" }.joined(separator: ", ") + "}"
    }
    guard a.kind == .structure else { throw SilError(description: "\(type) is not translated yet") }
    if a.fields.isEmpty { return "{0}" }
    let fields = try a.fields.map { "\($0.name): \(try domain($0.type, depth: depth + 1))" }
    return "[" + fields.joined(separator: ", ") + "]"
  }
  let result = returnedType(left.function)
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
    Equal == IF First.k # Second.k THEN FALSE ELSE First.r = Second.r
    FirstCrash == First.k = "skip"
    SecondCrash == Second.k = "skip"
    FirstValue == First.r
    SecondValue == Second.r
    ====
    """
  let previous = allowsWideIntegers
  allowsWideIntegers = true
  defer { allowsWideIntegers = previous }
  let spec = try createEnvironment(
    try parseConfig("", .master),
    EnvironmentOptions(
      source: .text(source), loadModule: { $0 == silLibraryModuleName ? silLibraryModule : nil },
      print: { _ in }, files: FileSystem()))
  let env = spec.environment
  func read(_ name: String, _ state: State) throws -> Value {
    guard let key = env.rootKeys.get(name), let definition = env.definitions.get(key) else {
      throw SilError(description: "missing operator \(name)")
    }
    return try evaluate(
      definition.body, Context(environment: env, scope: nil, state: state, next: nil))
  }
  let samples = try inputs.indices.map { try enumerateSet(read("Inputs\($0)", emptyState)).items }
  guard samples.allSatisfy({ !$0.isEmpty }) else {
    throw SilError(description: "empty input domain")
  }
  var indices = inputs.map { _ in 0 }
  while true {
    let values = inputs.indices.map { samples[$0][indices[$0]] }
    let state = ValueArray(values)
    guard case .boolean(let equal) = try read("Equal", state) else {
      throw SilError(description: "comparison did not return a Boolean")
    }
    if !equal {
      func display(_ value: Value) throws -> String {
        if case .boolean(let flag) = value { return String(flag) }
        return try formatValue(value)
      }
      func outcome(_ label: String) throws -> String {
        if case .boolean(true) = try read(label + "Crash", state) { return "traps" }
        return "returns " + (try display(read(label + "Value", state)))
      }
      let given = try values.map { try display($0) }.joined(separator: ", ")
      return (
        12,
        """
        different: \(pair) differ for (\(given))
          \(labels[0]) \(try outcome("First"))
          \(labels[1]) \(try outcome("Second"))
        """
      )
    }
    guard let i = indices.indices.last(where: { indices[$0] + 1 < samples[$0].count }) else {
      break
    }
    indices[i] += 1
    for j in indices.indices where j > i { indices[j] = 0 }
  }
  guard isComplete else {
    throw SilError(
      description:
        "no difference found for \(pair) on Int from -3 to 3 and literal samples, but that is not every input"
    )
  }
  return (0, "same: \(pair) do the same for every input")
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
    writeStderr("TlaComparisonError: cannot tell: \(error)\n")
    return 75
  }
}
