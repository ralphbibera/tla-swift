import Foundation

struct SilProof {
  let source: String
  /// What the proof leaves out.
  let notes: [String]
}

let proofArithmetic = [
  #"SilTrap(message) == [k |-> "trap"]"#,
  "SilHalf(n) == IF n = 64 THEN 4294967296 * 2147483648 ELSE 2 ^ (n - 1)",
  #"SilChecked(z, n) == LET half == SilHalf(n) overflow == z < -half \/ z >= half IN <<IF overflow THEN ((z + half) % (2 * half)) - half ELSE z, overflow>>"#,
  "SilAddS(a, b, n) == SilChecked(a + b, n)",
  "SilSubS(a, b, n) == SilChecked(a - b, n)",
  "SilMulS(a, b, n) == SilChecked(a * b, n)",
  "SilNarrow(x, n) == IF n = 64 THEN x ELSE SilChecked(x, n)[1]",
  "SilPower(n) == 2 * SilHalf(n)",
  #"SilDiv(a, b) == IF (a < 0) = (b < 0) THEN (IF a < 0 THEN (-a) \div (-b) ELSE a \div b) ELSE LET q == (IF a < 0 THEN -a ELSE a) \div (IF b < 0 THEN -b ELSE b) IN -q"#,
  "SilRem(a, b) == LET q == SilDiv(a, b) IN a - b * q",
  "SilCount(from, to) == [at |-> from, end |-> IF to < from THEN from ELSE to + 1]",
]

/// The values of a type, for the unfolder: `Either` joins the forms that a value can have, and
/// `Tuple` lists the parts of a tuple.
func proofDomain(_ type: String, in module: SilModule, depth: Int = 0) throws -> String {
  let type = canonicalType(type)
  if type == "Int" { return "Int" }
  if type == "Bool" { return "BOOLEAN" }
  if type == "String" { return "STRING" }
  let refused = SilError(description: "a proof for \(type) is not translated yet")
  guard depth < 64 else { throw refused }
  func domain(_ part: String) throws -> String {
    try proofDomain(part, in: module, depth: depth + 1)
  }
  func tagged(_ name: String, _ value: String) -> String { "[t: {\"\(name)\"}, v: \(value)]" }
  if type.hasPrefix("Optional<"), let wrapped = silArguments(type).first {
    return "Either({[t |-> \"none\"]}, \(tagged("some", try domain(wrapped))))"
  }
  if type.hasPrefix("Array<"), let element = silArguments(type).first {
    return "Array(\(try domain(element)))"
  }
  if type.hasPrefix("Set<"), type.hasSuffix(">") {
    return "SetOf(\(try domain(silArguments(type)[0])))"
  }
  if type.hasPrefix("Dictionary<"), type.hasSuffix(">"), silArguments(type).count == 2 {
    let parts = silArguments(type)
    return "MapOf(\(try domain(parts[0])), \(try domain("Optional<\(parts[1])>")))"
  }
  if type.hasPrefix("("), type.hasSuffix(")"), type != "()", !type.contains(" -> ") {
    let parts = try tupleTypes(String(type.dropFirst().dropLast())).map(domain)
    return "Tuple(\(parts.joined(separator: ", ")))"
  }
  guard let nominal = module.nominals[type] else { throw refused }
  switch nominal.kind {
  case .enumeration where !nominal.cases.isEmpty:
    let names = nominal.cases.filter { $0.payload == nil }.map { "[t |-> \"\($0.name)\"]" }
    let plain = names.isEmpty ? [] : ["{\(names.joined(separator: ", "))}"]
    let others = try nominal.cases.compactMap { item in
      try item.payload.map { payload in
        let parts = try tupleTypes(payload).map(domain)
        // SIL keeps a single payload with a label as a tuple.
        let isTuple = parts.count != 1 || labelLength(payload) != nil
        return tagged(
          item.name, isTuple ? "Tuple(\(parts.joined(separator: ", ")))" : parts[0])
      }
    }
    let forms = plain + others
    return forms.count == 1 ? forms[0] : "Either(\(forms.joined(separator: ", ")))"
  case .structure: return try proofRecord(nominal, in: module, depth: depth)
  default: throw refused
  }
}

func proofRecord(_ nominal: SilNominal, in module: SilModule, depth: Int = 0) throws -> String {
  if nominal.fields.isEmpty { return "{0}" }
  let fields = try nominal.fields.map {
    "\($0.name): \(try proofDomain($0.type, in: module, depth: depth + 1))"
  }
  return "[" + fields.joined(separator: ", ") + "]"
}

/// Operators in an order where each comes after those that it uses.
struct ProofOperators {
  private var bodies: [String: String] = [:]
  private var words: [String: Set<String>] = [:]
  private var order: [String] = []

  init(_ definitions: [String], loops: Set<String>) throws {
    var names: [String] = []
    for body in definitions {
      let found = try Self.readNames(body)
      guard let head = found.first, bodies[head] == nil else {
        throw SilError(description: "missing or repeated proof operator")
      }
      names.append(head)
      bodies[head] = body
      words[head] = Set(found.dropFirst())
    }
    try checkWords(names)
    order = try sortOperators(names, loops)
  }

  private func checkWords(_ names: [String]) throws {
    for name in names {
      for word in (words[name] ?? []).sorted() where word.hasPrefix("Sil") || word == "Assert" {
        guard bodies[word] == nil, word != "SilStringLess",
          !SilProofUnfolder.mapOperators.contains(word)
        else { continue }
        // The unfolder refuses it if a closure ever comes to it.
        if word == "Assert", name.contains(#/_pure\d+$/#) { continue }
        let place = name.drop { $0 != "_" }.dropFirst().prefix { $0 != "_" }
        let reason = bodies[name].flatMap { silBetween($0, "can't model ", "\")") }
        throw SilError(
          description: reason ?? "\(word) in \(place) is not translated for proofs yet")
      }
    }
  }

  private func sortOperators(_ names: [String], _ loops: Set<String>) throws -> [String] {
    var order: [String] = []
    var pending = names
    var defined: Set<String> = []
    while !pending.isEmpty {
      let start = pending.count
      for name in pending {
        let needed = uses(of: name).filter { !SilProofUnfolder.isElementLoop($0) }
        guard needed.subtracting(loops).isSubset(of: defined) else { continue }
        order.append(name)
        defined.insert(name)
      }
      pending.removeAll(where: defined.contains)
      guard pending.count < start else {
        throw SilError(description: "recursive calls are not translated for proofs yet")
      }
    }
    return order
  }

  var text: String { order.compactMap { bodies[$0] }.joined(separator: "\n\n") }

  private func uses(of name: String) -> Set<String> {
    (words[name] ?? []).filter { bodies[$0] != nil }
  }

  /// The operators that each loop goes through, by the one that starts a turn.
  /// Calls of the `cut` operators don't count, because contracts stand for them.
  static func findLoops(
    _ definitions: [String], cut: Set<String> = []
  ) throws -> [String: Set<String>] {
    let names = try definitions.map(readNames)
    let heads = names.compactMap(\.first)
    let known = Set(heads).subtracting(cut)
    let next = Dictionary(
      names.compactMap { list in
        list.first.map { ($0, list.dropFirst().filter(known.contains)) }
      }
    ) { $1 }
    let loops = try findLoopSteps(heads, next, start: nil, in: "the code")
    for (head, loop) in loops {
      let function = head.components(separatedBy: "_bb")[0]
      guard loop.count == 1 || loop.allSatisfy({ $0.components(separatedBy: "_bb")[0] == function })
      else { throw SilError(description: "recursive calls are not translated for proofs yet") }
    }
    return loops
  }

  private static func readNames(_ body: String) throws -> [String] {
    try tokenize("---- MODULE Operators ----\n\(body)\n====").filter {
      $0.line > 1 && $0.kind == .identifier
    }.map(\.text)
  }
}

func makeSilProof(_ paths: [String], name: String) throws -> SilProof {
  var tags = SilTags()
  for path in paths {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    try tags.read(source)
    // SIL shows it as a fatal error, but a release build goes on after it.
    for word in ["assertionFailure", "_isDebugAssertConfiguration"] where source.contains(word) {
      throw SilError(
        description:
          "\(word) does nothing in a release build: use preconditionFailure or fatalError")
    }
  }
  // The other rules only limit the search of the checker.
  let temporal = tags.rules.filter { tags.properties[$0]?.isTemporal == true }
  var unproved = temporal.map { "not proved: \($0), a property of behaviors, which tla checks" }
  if let type = tags.linearizable {
    unproved.append("not proved: @linearizable \(type), a property of behaviors, which tla checks")
  }
  let isProvable = tags.rules.contains {
    switch tags.properties[$0] {
    case .always, .contract: true
    default: false
    }
  }
  guard isProvable || (tags.rules.isEmpty && unproved.isEmpty) else {
    throw SilError(
      description:
        "a proof needs an @always or @contract rule\(unproved.isEmpty ? "" : ", and tla checks the others")"
    )
  }
  var module = try readSilProgram(paths, prepare: { tags.prepare($0) })
  if let name = tags.initial.keys.min() {
    throw SilError(description: "\(name) has no initial value, which a proof starts from")
  }
  addStaticStarts(to: &module)
  let maker = try SilProofMaker(module, tags)
  maker.notes += unproved
  do { return try withLargeStack { try maker.makeProof(name) } } catch is EngineStackOverflow {
    throw SilError(description: "the code is nested too deeply for a proof")
  }
}

/// Refuses names that stand for more than one type, and code that runs when a value goes away.
private func requireClearTypes(_ module: SilModule, _ functions: [SilFunction]) throws {
  if let type = module.repeatedTypes.min() {
    throw SilError(description: "two types are named \(type), which proofs can't tell apart yet")
  }
  let scalars = ["Int", "Bool", "Optional", "String"]
  for (type, _) in module.nominals.declared
  where scalars.contains(type.components(separatedBy: ".").last ?? "") {
    throw SilError(description: "\(type) has the name of a library type")
  }
  let known: Set<String> = ["debug_value", "unchecked_ref_cast", "return"]
  for function in functions
  where function.name.hasSuffix(".deinit") && !function.isLibrary {
    guard function.blocks.flatMap(\.instructions).allSatisfy({ known.contains($0.name) }) else {
      throw SilError(
        description: "\(function.name) runs code, and proofs don't follow when it runs")
    }
  }
}

/// Writes the theorems that together say that the rules hold after every completed call.
final class SilProofMaker {
  let module: SilModule
  let translator: SilTranslator
  let coverage: SilProofCoverage
  let rules: [SilFunction]
  private let contracts: [(rule: SilFunction, contract: SilContract)]
  /// The rules without parameters, and the rules that also take the variables before a call.
  private(set) var globalRules: [SilFunction] = []
  private var stepRules: [(rule: SilFunction, before: [String])] = []
  /// What says that the rules about a type hold for a value.
  var holdsNames: [String: String] = [:]
  /// For each contract, whether some call gets past its guards.
  var silent: [(rule: String, formula: String)] = []
  let loopInvariants: [(invariant: SilFunction, function: SilFunction)]
  let assumptions: [(condition: SilFunction, function: SilFunction?)]
  var loops: [String: (function: SilFunction, invariant: SilFunction)] = [:]
  var loopFunctions: Set<String> = []
  /// The loops that have no invariant of their own.
  var plainLoops: [String: SilFunction] = [:]
  /// The contracts that can stand for calls, and the functions that need theirs to.
  var callees: [String: SilCalleeContract] = [:]
  private(set) var recursive: Set<String> = []
  var definitions: [String] = []
  var goals: [String] = []
  var contractGoals: Set<Int> = []
  var notes = [
    "Note: Swift proofs cover completed calls. They do not prove that calls never trap."
  ]
  var usedAssumptions: Set<Int> = []
  /// What the theorems of a function assume, to find values that meet it.
  var examples: [(function: String, formula: String)] = []

  init(_ parsed: SilModule, _ tags: SilTags) throws {
    var module = parsed
    for function in callableFunctions(parsed) where !function.name.contains(".") {
      guard case .contract = tags.properties[SilTranslator.identifier(function.name)] else {
        continue
      }
      let copy = makeSpokenCopy(function)
      module.functions[copy.symbol] = copy
    }
    self.module = module
    notes += tags.neverThrowing.sorted().map {
      "NOT COVERED by this result: @neverThrows on \($0)"
    }
    let tagged = tags.rules.filter { tags.properties[$0] == .always }
    translator = SilTranslator(module)
    coverage = SilProofCoverage(module)
    try requireClearTypes(module, coverage.functions)
    let candidates = callableFunctions(module).filter {
      !$0.name.contains(".") && $0.type.contains("@convention(thin)")
    }
    let named = tagged.map { tag in
      candidates.filter { SilTranslator.identifier($0.name) == tag }
    }
    contracts = try tags.rules.compactMap { name in
      guard case .contract(let contract) = tags.properties[name] else { return nil }
      return (try findCondition(name, in: module), contract)
    }
    loopInvariants = try tags.loopInvariants.map {
      (
        try findCondition($0.name, in: module), try findNamedFunction($0.function, in: module)
      )
    }
    assumptions = try tags.assumptions.map {
      (
        try findCondition($0.name, in: module),
        try $0.function.map { try findNamedFunction($0, in: module) }
      )
    }
    let statements = [
      loopInvariants.map(\.invariant), assumptions.map(\.condition), contracts.map(\.rule),
    ]
    for condition in statements.joined() { try requireReadOnly(condition, in: module) }
    let stated = Set(statements.joined().map(\.symbol))
    rules =
      tags.rules.isEmpty
      ? candidates.filter {
        returnedType($0) == "Bool" && SilTranslator.parameterTypes($0.type).isEmpty
          && !stated.contains($0.symbol)
      } : named.flatMap { $0 }
    guard !rules.isEmpty || !contracts.isEmpty, named.allSatisfy({ $0.count == 1 }),
      rules.allSatisfy({ returnedType($0) == "Bool" })
    else {
      throw SilError(
        description: "a proof needs a top-level function that returns Bool as its rule")
    }
    for rule in rules {
      let types = SilTranslator.parameterTypes(rule.type)
      guard !isGeneric(rule), !rule.isAsync, !rule.type.contains("@error"),
        !types.contains(where: { removeAttributes($0).isInout })
      else {
        throw SilError(
          description: "the rule \(rule.name) can't be generic, async, throwing or take inout")
      }
    }
  }

  /// For the checks and the translation of one function, without rules.
  init(_ module: SilModule, prefix: String) throws {
    self.module = module
    translator = SilTranslator(module, prefix: prefix)
    coverage = SilProofCoverage(module)
    (rules, contracts, loopInvariants, assumptions) = ([], [], [], [])
    try requireClearTypes(module, coverage.functions)
  }

  func makeProof(_ name: String) throws -> SilProof {
    var typed: [(nominal: SilNominal, rules: [SilFunction])] = []
    var plain: [SilFunction] = []
    for rule in rules {
      let types = SilTranslator.parameterTypes(rule.type).map { removeAttributes($0).type }
      guard let first = types.first else {
        globalRules.append(rule)
        continue
      }
      if let before = try previousState(
        declaredParameters(rule, in: module).last, globalFields, in: module)
      {
        guard before.types.count == types.count else {
          throw SilError(description: "\(rule.name) must take only `before`")
        }
        stepRules.append((rule, before.values))
        continue
      }
      guard types.count <= 2, types.allSatisfy({ $0 == first }),
        let nominal = module.nominals[first], nominal.kind != .enumeration
      else {
        plain.append(rule)
        continue
      }
      if let index = typed.firstIndex(where: { $0.nominal.name == first }) {
        typed[index].rules.append(rule)
      } else {
        typed.append((nominal, [rule]))
      }
    }
    callees = try findCalleeContracts(contracts)
    recursive = findRecursive(coverage.functions).intersection(callees.keys)
    for function in coverage.functions where recursive.contains(function.symbol) {
      try requireBase(function, completedBodies(of: function))
    }
    if !globalRules.isEmpty || !stepRules.isEmpty { try proveGlobals(globalRules) }
    for (index, item) in typed.enumerated() {
      try proveType(item.nominal, item.rules, number: index + 1)
    }
    for rule in plain { try provePlain(rule) }
    for item in contracts { try proveContract(item.rule, item.contract) }
    guard usedAssumptions.count == assumptions.count else {
      let unused = assumptions.indices.filter { !usedAssumptions.contains($0) }
      throw SilError(
        description:
          "no call in the proof assumes \(unused.map { assumptions[$0].condition.name }.joined(separator: ", "))"
      )
    }
    try translator.translateReachable()
    let turns = try defineLoops()
    let cut = Set(recursive.map(translator.operatorName))
    let guessed = definePlainLoops(
      Set(try ProofOperators.findLoops(translatedOperators, cut: cut).keys))
    try translator.translateReachable()
    definitions += try defineCallees()
    let operators = try ProofOperators(
      proofArithmetic + translatedOperators + definitions,
      loops: Set(loops.keys).union(guessed.keys).union(cut))
    if !loops.isEmpty { notes.append("assumed: each loop that has a @loopInvariant ends") }
    let written = guessed.keys.filter { !SilProofUnfolder.isElementLoop($0) }
    let formulas =
      (examples.map(\.formula) + silent.map(\.formula)).enumerated()
      .map { "Example\($0) == \($1)" }
      + goals.enumerated().map { "Goal\($0) == \($1)" }
    let parsed = try parseModule(
      "---- MODULE \(name) ----\nEXTENDS Integers\n\n\(operators.text)\n\n\(formulas.joined(separator: "\n\n"))\n====\n"
    )
    let all = turns.merging(guessed) { first, _ in first }
    let objects = try findObjectNames()
    let contracts = try readCallees(parsed.definitions)
    let needed = contracts.filter { cut.contains($0.key) }
    let unfolder = SilProofUnfolder(
      parsed.definitions, loops: all, objects: objects, contracts: needed)
    let follower = SilProofUnfolder(
      parsed.definitions, loops: all, objects: objects,
      unrolled: UnrolledLoops(names: Set(written), most: 32, mustEnd: true), contracts: needed)
    let shortener = SilProofUnfolder(
      parsed.definitions, loops: all, objects: objects, contracts: contracts)
    var isGuessed = false
    func prove(_ goal: Expression, isInRange: Bool) throws -> String {
      if !written.isEmpty {
        do { return try follower.unfold(goal, isInRange: isInRange) } catch is SilError {
          // Its loops can take any number of turns.
          isGuessed = true
        }
      }
      let plain = Result { try unfolder.unfold(goal, isInRange: isInRange) }
      if case .failure(is SilError) = plain, contracts.count > needed.count {
        // The code can't be followed, but the contracts of its calls may do.
        if case .success(let text) = Result(catching: {
          try shortener.unfold(goal, isInRange: isInRange)
        }) {
          return text
        }
      }
      return try plain.get()
    }
    let first = parsed.definitions.count - formulas.count
    for (definition, item) in zip(parsed.definitions.dropFirst(first + examples.count), silent) {
      guard try unfolder.findExample(definition.body, isPossible: true) else {
        throw SilError(
          description:
            "\(item.rule) says nothing about the values that the proof tries, because it returns true early or no call finishes"
        )
      }
    }
    for (definition, example) in zip(parsed.definitions.dropFirst(first), examples) {
      guard try unfolder.findExample(definition.body) else {
        throw SilError(
          description:
            "none of the values that the proof tries meets what \(example.function) assumes, so a proof could say nothing"
        )
      }
    }
    let theorems = try zip(parsed.definitions.suffix(goals.count), goals.indices).map {
      goal, index in
      "THEOREM\n  \(try prove(goal.body, isInRange: contractGoals.contains(index)))\n  BY Z3"
    }
    if isGuessed {
      let names = Set(plainLoops.values.map(\.name)).sorted().joined(separator: ", ")
      notes.append(
        "Note: without a @loopInvariant, each turn of a loop in \(names) must keep the rules, and the proof knows nothing else about its variables"
      )
      notes.append("assumed: each loop in \(names) ends")
    }
    let replaced = [unfolder, follower, shortener].flatMap(\.usedContracts)
    if !replaced.isEmpty {
      let names = Set(replaced).sorted().joined(separator: ", ")
      notes.append("Note: contracts that are proved here stand for calls of \(names)")
    }
    let source = """
      ---- MODULE \(name) ----
      EXTENDS Integers, TLAPS

      \(theorems.joined(separator: "\n\n"))
      ====

      """
    return SilProof(source: source, notes: notes)
  }

  /// The unfolder refuses a name without a definition, if a path ever comes to it.
  var translatedOperators: [String] {
    translator.definitions.map {
      $0.replacingOccurrences(
        of: "Assert(FALSE, \"tla-swift can't resume this accessor\")", with: "NoSuchYield")
    }
  }

  func call(
    _ function: SilFunction, _ arguments: [String], _ state: String, heap: String = "<<>>"
  ) -> String {
    let inputs =
      arguments + (translator.usesGlobals(function.symbol) ? [state] : [])
      + (translator.usesHeap(function.symbol) ? [heap] : [])
    let op = translator.operatorName(function.symbol)
    return inputs.isEmpty ? op : "\(op)(\(inputs.joined(separator: ", ")))"
  }

  /// A rule about every value of its parameters.
  private func provePlain(_ rule: SilFunction) throws {
    let parameters = try readParameters(rule)
    let constants = try readConstants(rule)
    for body in try checkBodies(of: rule, allowsLoops: true)
    where completedInstructions(body).isEmpty {
      throw SilError(description: "\(body.name) never returns, so a proof would say nothing")
    }
    let bounds = parameters.domains.joined(separator: ", ")
    let result = call(rule, parameters.arguments, constants)
    goals.append("\\A \(bounds) : LET done == \(result) IN done.k = \"ret\" => done.r")
  }

  /// The global constants that a function reads, as the record that it takes them in.
  func readConstants(_ function: SilFunction) throws -> String {
    let fields = try usedGlobals(function).map { global in
      guard global.isConstant, let start = module.functions[staticStart(global)] else {
        throw SilError(
          description:
            "\(function.name) uses the global variable \(global.name), and a rule about a value covers only the value"
        )
      }
      return "\(translator.globalField(global.symbol)) |-> \(call(start, [], "")).r"
    }
    return "[" + fields.joined(separator: ", ") + "]"
  }

  // MARK: Global state

  private func proveGlobals(_ rules: [SilFunction]) throws {
    let used = try findUsedGlobals(rules + stepRules.map(\.rule), stepRules.flatMap(\.before))
    let globals = module.globals.filter { used.contains($0.symbol) }
    guard globals.contains(where: { !$0.isConstant }) else {
      throw SilError(
        description: "tla-swift finds no state to prove: declare the state with a top-level var")
    }
    for global in globals where !global.isConstant && !isProtected(global) {
      notes.append(
        "NOT COVERED by this result: code outside that sets \(global.name) directly")
    }
    let starts = try findGlobalStarts(used, in: module, translator)
    var fields: [String] = []
    var constants: [String] = []
    var values = starts.map { _ in "0" }
    func record(_ values: [String]) -> String {
      let items = zip(starts, values).map { "\($0.field) |-> \($1)" }
      return "[" + items.joined(separator: ", ") + "]"
    }
    var bindings: [String] = []
    var completed: [String] = []
    for (index, start) in starts.enumerated() {
      guard
        let global = globals.first(where: { translator.globalField($0.symbol) == start.field })
      else {
        throw SilError(description: "unknown global \(start.field)")
      }
      try checkStart(start.function, of: global)
      fields.append("\(start.field): \(try proofDomain(global.type, in: module))")
      let isStatic = start.function.symbol == staticStart(global)
      let result = call(start.function, isStatic ? [] : ["0"], record(values))
      bindings.append("start\(index) == \(result)")
      completed.append("start\(index).k = \"ret\"")
      values[index] = "start\(index).\(isStatic ? "r" : "g.\(start.field)")"
      if global.isConstant, isStatic { constants.append("state.\(start.field) = \(result).r") }
    }
    let stateDomain = "[" + fields.joined(separator: ", ") + "]"
    let conditions = try rules.map { rule in
      let symbols = Set(globals.map(\.symbol))
      if try checkBodies(of: rule).contains(where: { coverage.writesGlobal(symbols, $0) }) {
        throw SilError(description: "the rule \(rule.name) changes the state")
      }
      let result = call(rule, [], "state")
      return "(\(result).k = \"ret\" /\\ \(result).r)"
    }
    let all = constants + conditions
    definitions.append("Inv(state) == \(all.isEmpty ? "TRUE" : all.joined(separator: " /\\ "))")
    let symbols = Set(globals.map(\.symbol))
    for step in stepRules
    where try checkBodies(of: step.rule).contains(where: { coverage.writesGlobal(symbols, $0) }) {
      throw SilError(description: "the rule \(step.rule.name) changes the state")
    }
    completed.append("Inv(\(record(values)))")
    goals.append(
      "LET \(bindings.joined(separator: " ")) IN \(completed.joined(separator: " /\\ "))")
    for function in functionsToCover(used, rules + stepRules.map(\.rule)) {
      let parameters = try readParameters(function)
      try checkBodies(of: function, allowsLoops: true)
      let bounds = ["state \\in \(stateDomain)"] + parameters.domains
      let assumed = try assume(
        function, parameters, state: "state", bounds: bounds, holding: "Inv(state)")
      let result = enter(function, parameters.arguments, "state")
      let after = translator.usesGlobals(function.symbol) ? "done.g" : "state"
      let steps = stepRules.map { step in
        " /\\ (\(after) = state \\/ \(ask(step.rule, readPrevious(step.before), after)))"
      }.joined()
      goals.append(
        "\\A \(bounds.joined(separator: ", ")) : (\(assumed)) => (LET done == \(result) IN done.k \\in {\"ret\", \"throw\"} => (Inv(\(after))\(steps)))"
      )
    }
  }

  private func isProtected(_ global: SilGlobal) -> Bool {
    // Files can each have a variable of the same name, and the names don't say which is protected.
    let isOnly = module.globals.filter { shortName($0) == shortName(global) }.count == 1
    return global.isPrivate || (isOnly && module.protectedGlobals.contains(shortName(global)))
  }

  private func shortName(_ global: SilGlobal) -> String {
    global.name.components(separatedBy: " in ")[0]
  }

  /// The global variables that the rules read, and those that the calls that change them use.
  private func findUsedGlobals(
    _ rules: [SilFunction], _ previous: [String]
  ) throws -> Set<String> {
    var used = Set(previousGlobals(previous).map(\.symbol))
    var count = -1
    while count != used.count {
      count = used.count
      let functions = rules + functionsToCover(used, rules)
      let conditions =
        loopInvariants.filter { stated in functions.contains { $0 === stated.function } }
        .map(\.invariant)
        + assumptions.filter { stated in
          stated.function.map { function in functions.contains { $0 === function } }
            ?? SilTranslator.parameterTypes(stated.condition.type).isEmpty
        }.map(\.condition)
      for function in functions + conditions {
        used.formUnion(try usedGlobals(function).map(\.symbol))
      }
    }
    return used
  }

  /// The variables that the values of a `before` parameter name.
  private func previousGlobals(_ values: [String]) -> [SilGlobal] {
    let words = Set(
      values.flatMap { value in
        value.components(separatedBy: "G.").dropFirst().map { part in
          String(part.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        }
      })
    return module.globals.filter { words.contains(translator.globalField($0.symbol)) }
  }

  func usedGlobals(of functions: [SilFunction], _ previous: [String]) throws -> [SilGlobal] {
    let used = try functions.flatMap(usedGlobals) + previousGlobals(previous)
    let symbols = Set(used.map(\.symbol))
    return module.globals.filter { symbols.contains($0.symbol) }
  }

  /// Any values of the variables, and what is known about the constants.
  func makeGlobalState(_ globals: [SilGlobal]) throws -> (domain: String, constants: [String]) {
    let fields = try globals.map {
      "\(translator.globalField($0.symbol)): \(try proofDomain($0.type, in: module))"
    }
    let constants = globals.filter(\.isConstant).compactMap { global in
      module.functions[staticStart(global)].map {
        "state.\(translator.globalField(global.symbol)) = \(call($0, [], "")).r"
      }
    }
    return ("[\(fields.joined(separator: ", "))]", constants)
  }

  /// The global variables and constants that a completed call can use.
  private func usedGlobals(_ function: SilFunction) throws -> [SilGlobal] {
    let bodies = try completedBodies(of: function)
    let symbols = Set(
      bodies.flatMap(completedInstructions).filter {
        $0.name == "global_addr"
      }.map { String($0.text.prefix { $0 != " " }) })
    // A contract can read more than the code of its function.
    let promised = Set(bodies.flatMap { callees[$0.symbol]?.needed ?? [] })
    return module.globals.filter {
      promised.contains(translator.globalField($0.symbol))
        || symbols.contains($0.symbol) && $0.symbol != silEmptyArray
          && !$0.name.hasPrefix("one-time initialization token")
    }
  }

  private func functionsToCover(_ used: Set<String>, _ rules: [SilFunction]) -> [SilFunction] {
    let variables = module.globals.filter { used.contains($0.symbol) && !$0.isConstant }
    let symbols = Set(variables.map(\.symbol))
    // Code outside uses these to set the variable, which a note says.
    let outside = Set(
      variables.filter { !isProtected($0) }.flatMap { global in
        [".setter", ".modify"].map { shortName(global) + $0 }
      })
    return coverage.functionsToCover(uncovered: outside, assuming: assumingFunctions()) {
      coverage.writesGlobal(symbols, $0)
    }
    .filter { function in !rules.contains { $0 === function } }
  }

  /// Swift runs the initial value when the variable is first used, which can be after other calls.
  private func checkStart(_ start: SilFunction, of global: SilGlobal) throws {
    let variables = Set(try usedGlobals(start).filter { !$0.isConstant }.map(\.symbol))
    for body in try checkBodies(of: start) {
      for instruction in completedInstructions(body) where instruction.name == "global_addr" {
        let symbol = String(instruction.text.prefix { $0 != " " })
        guard symbol == global.symbol || !variables.contains(symbol) else {
          throw SilError(
            description:
              "the initial value of \(global.name) uses another variable, which can change before Swift computes it"
          )
        }
      }
    }
  }

  // MARK: Checks

  /// The arguments to call the function with, and the values that each takes.
  func readParameters(_ function: SilFunction, state: SilNominal? = nil) throws -> (
    arguments: [String], types: [(type: String, isInout: Bool)], domains: [String]
  ) {
    let once = "one-time initialization function for "
    if function.name.hasPrefix(once) {
      throw SilError(
        description:
          "the initial value of \(function.name.dropFirst(once.count)) changes what the proof is about, and proofs can't tell when Swift computes it"
      )
    }
    let types = SilTranslator.parameterTypes(function.type).map(removeAttributes)
    if function.isAsync {
      throw SilError(
        description:
          "\(function.name) is async: other calls can run while it waits, which a proof doesn't cover. Check it with tla instead"
      )
    }
    guard !isGeneric(function), !function.type.contains("@yields "),
      function.blocks.first?.parameters.count == types.count
    else { throw SilError(description: "\(function.name) is not translated for proofs yet") }
    var arguments: [String] = []
    var domains: [String] = []
    for (index, parameter) in types.enumerated() {
      if parameter.type.hasSuffix(".Type") {
        arguments.append("0")
        continue
      }
      arguments.append("arg\(index)")
      if let state, parameter.type == state.name {
        domains.append("arg\(index) \\in \(try proofRecord(state, in: module))")
        continue
      }
      guard !parameter.isInout else {
        throw SilError(
          description:
            "\(function.name) takes \(parameter.type) as inout, which proofs don't follow yet"
        )
      }
      do {
        domains.append("arg\(index) \\in \(try proofDomain(parameter.type, in: module))")
      } catch let error as SilError {
        throw SilError(description: "\(function.name): \(error.description)")
      }
    }
    return (arguments, types, domains)
  }

  /// The instructions of the blocks that a completed call can run.
  func completedInstructions(_ function: SilFunction) -> [SilInstruction] {
    completedBlocks(function).flatMap(\.instructions)
  }

  func completedBlocks(_ function: SilFunction) -> [SilBlock] {
    let blocks = function.blocks
    let ends: Set<String> = ["return", "throw", "throw_addr"]
    var found = Set(
      blocks.filter { ends.contains($0.instructions.last?.name ?? "") }.map(\.label))
    var count = -1
    while count != found.count {
      count = found.count
      for block in blocks
      where !found.isDisjoint(with: function.targets(block, in: blocks)) {
        found.insert(block.label)
      }
    }
    return blocks.filter { found.contains($0.label) }
  }

  /// The functions that a completed call can run.
  func completedBodies(of root: SilFunction) throws -> [SilFunction] {
    var seen: Set<String> = []
    var found: [SilFunction] = []
    var pending = [root.symbol]
    while let symbol = pending.popLast() {
      // The translator has an operator of its own for a library function that calls a closure.
      let base = module.libraryName(symbol)
      guard seen.insert(symbol).inserted, !module.isDescribed(symbol), silClosureLoop(base) == nil,
        let function = module.functions[symbol]
      else { continue }
      found.append(function)
      pending += calledFunctions(function)
    }
    return found
  }

  func calledFunctions(_ function: SilFunction) -> [String] {
    completedInstructions(function).flatMap { instruction in
      instruction.name == "function_ref"
        ? [String(instruction.text.prefix { $0 != " " })]
        : module.dispatch.targets(instruction).map(\.symbol)
    }
  }

  /// Refuses what the translation leaves out or only approximates.
  @discardableResult
  func checkBodies(
    of root: SilFunction, allowsObject: Bool = false, allowsLoops: Bool = false,
    needsInvariants: Bool = true
  ) throws -> [SilFunction] {
    let bodies = try completedBodies(of: root)
    try requireNoRecursion(bodies)
    if allowsLoops, needsInvariants { try addLoops(of: bodies.filter { !$0.isGlobalAccessor }) }
    try checkSilConcurrency(bodies)
    for function in bodies {
      func refuse(_ reason: String) -> SilError {
        SilError(description: "\(function.name): \(reason)")
      }
      if function.isGlobalAccessor { continue }
      if !allowsLoops { try function.requireAcyclicBlocks() }
      // Only a debug build stops here.
      if function.blocks.flatMap(\.instructions).contains(where: {
        $0.name == "string_literal" && $0.text.hasSuffix("\"Assertion failed\"")
      }) {
        throw refuse("assert does nothing in a release build: use precondition")
      }
      for instruction in completedInstructions(function) {
        try checkNames(instruction, refuse)
        let words = instruction.text.split {
          !($0.isLetter || $0.isNumber || $0 == "_")
        }.map(String.init)
        let inexact = ["Double", "Float", "Float16", "Float80", "CGFloat", "Date"]
        if words.contains(where: { inexact.contains($0) || $0.contains("FPIEEE") }) {
          throw refuse("floating-point numbers are not translated for proofs yet")
        }
        switch instruction.name {
        case "abort_apply":
          throw refuse("an error thrown while a property is lent out skips its observers")
        case "alloc_ref":
          throw refuse("making an object is not translated for proofs yet")
        case "ref_element_addr" where !allowsObject:
          throw refuse("classes are not translated for proofs yet")
        default: break
        }
      }
    }
    return bodies
  }

  /// A field or case that the declaration doesn't show would be missing from the values tried.
  private func checkNames(_ instruction: SilInstruction, _ refuse: (String) -> SilError) throws {
    let isField = ["struct_extract", "struct_element_addr", "ref_element_addr"].contains(
      instruction.name)
    for part in instruction.text.components(separatedBy: "#").dropFirst() {
      let path = part.prefix { !" ,:!)".contains($0) }
      guard isField || part.dropFirst(path.count).hasPrefix("!enumelt"),
        let dot = path.lastIndex(of: "."), let nominal = module.nominals[String(path[..<dot])]
      else { continue }
      let name = path[path.index(after: dot)...]
      let isKnown =
        isField
        ? nominal.fields.contains { $0.name == name } : nominal.cases.contains { $0.name == name }
      guard isKnown else { throw refuse("\(path) is not in the declaration of its type") }
    }
  }
}
