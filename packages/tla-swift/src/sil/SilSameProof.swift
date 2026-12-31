import Foundation

/// The claim that two functions return the same, throw the same or both crash.
struct SilSameGoal {
  private let definitions: [Definition]
  private let goal: Expression
  private let loops: [String: Set<String>]
  /// Whether some loop isn't one of a library function that goes over an array.
  let hasOwnLoops: Bool

  init(operators: [String], calls: [String], domains: [String]) throws {
    let ends = #"{"ret", "throw"}"#
    let same =
      #"(left.k = "ret" /\ right.k = "ret" /\ left.r = right.r) \/ (left.k = "throw" /\ right.k = "throw" /\ left.r = right.r)"#
      + " \\/ (left.k \\notin \(ends) /\\ right.k \\notin \(ends))"
    let bounds = domains.isEmpty ? "" : "\\A \(domains.joined(separator: ", ")) : "
    loops = try ProofOperators.findLoops(operators)
    hasOwnLoops = loops.keys.contains { !SilProofUnfolder.isElementLoop($0) }
    let text = try ProofOperators(proofArithmetic + operators, loops: Set(loops.keys)).text
    definitions = try parseModule(
      """
      ---- MODULE Comparison ----
      EXTENDS Integers

      \(text)

      Goal == \(bounds)LET left == \(calls[0]) right == \(calls[1]) IN \(same)
      ====

      """
    ).definitions
    guard let last = definitions.last else { throw SilError(description: "missing proof goal") }
    goal = last.body
  }

  private func makeUnfolder(
    _ lockstep: SilLockstep? = nil, unrolled: UnrolledLoops? = nil
  ) -> SilProofUnfolder {
    SilProofUnfolder(
      definitions, loops: [:], objects: [:], lockstep: lockstep, unrolled: unrolled)
  }

  // MARK: Proof

  func isProved() throws -> Bool {
    try withLargeStack {
      if !hasOwnLoops {
        do {
          let formula = try makeUnfolder().unfold(goal, isInRange: true)
          if try decide([formula]) == [true] { return true }
        } catch is SilError where !loops.isEmpty {
          // The turns of the loops can still be compared one by one.
        }
        if loops.isEmpty { return false }
      }
      let paired = Result { try isProvedByTurns(mostFused: 0) }
      if case .success(true) = paired { return true }
      if loops.keys.filter(SilProofUnfolder.isElementLoop).count > 1 {
        for mostFused in [1, .max] {
          let fused = Result { try isProvedByTurns(mostFused: mostFused) }
          if case .success(true) = fused { return true }
        }
      }
      return try paired.get()
    }
  }

  private func isProvedByTurns(mostFused: Int) throws -> Bool {
    let lockstep = SilLockstep(loops: loops, mostFused: mostFused) { $0.hasPrefix("Right") }
    while true {
      lockstep.start()
      let unfolder = makeUnfolder(lockstep)
      let formula = try unfolder.unfold(goal, isInRange: true)
      try lockstep.requireEnds()
      var keys: [String] = []
      var guesses: [String: [String]] = [:]
      for guess in lockstep.guesses {
        if guesses[guess.key] == nil { keys.append(guess.key) }
        guesses[guess.key, default: []].append(guess.formula)
      }
      let answers = try decide(
        keys.map { unfolder.bounded(guesses[$0, default: []].joined(separator: "\n  /\\ ")) })
      let refused = zip(keys, answers).filter { !$0.1 }.map(\.0)
      if refused.isEmpty { return try decide([formula]) == [true] }
      lockstep.dropped.formUnion(refused)
    }
  }

  /// Whether Z3 proves each formula.
  private func decide(_ formulas: [String]) throws -> [Bool] {
    if formulas.isEmpty { return [] }
    var lines = ["---- MODULE Comparison ----", "EXTENDS Integers, TLAPS"]
    var starts: [Int] = []
    for formula in formulas {
      starts.append(lines.count + 1)
      lines += ["THEOREM"] + formula.components(separatedBy: "\n") + ["  BY Z3"]
    }
    let source = (lines + ["===="]).joined(separator: "\n") + "\n"
    let result = try waitForAsync {
      var options = ProveOptions(source: source)
      options.cache = .disabled
      options.isTyped = true
      return try await prove(options)
    }
    var isProved = formulas.map { _ in false }
    var isRefused = isProved
    for obligation in result.obligations {
      guard let line = Int(obligation.location.prefix { $0 != ":" }) else {
        throw SilError(description: "an obligation has no line")
      }
      guard let index = starts.lastIndex(where: { $0 <= line }) else { continue }
      if obligation.status == .proved || obligation.status == .trivial {
        isProved[index] = true
      } else {
        isRefused[index] = true
      }
    }
    return zip(isProved, isRefused).map { $0 && !$1 }
  }

  // MARK: Search

  /// Whether both do the same for these arguments. Nil when a call takes too many turns or its
  /// numbers get too large to tell.
  func compare(_ arguments: [UnfoldedValue]) throws -> Bool? {
    let unfolder = makeUnfolder(unrolled: UnrolledLoops(names: Set(loops.keys), most: 40))
    return try withLargeStack { try unfolder.compute(goal, arguments) }
  }

  /// Arguments for which Z3 says that the functions differ, as TLA+. Loops run for a few turns only,
  /// and arrays have a few elements, so what isn't found here says nothing.
  func findCandidate(_ isReal: ([String]) throws -> Bool) throws -> [String]? {
    guard case .installed(let solver)? = findSolvers(ProcessInfo.processInfo.environment)["z3"]
    else { return nil }
    let unfolder = makeUnfolder(unrolled: UnrolledLoops(names: Set(loops.keys), most: 16))
    let arrays = goal.bounds.filter { $0.set.operatorName == "Array" }.count
    let failures = try withLargeStack {
      try unfolder.findFailures(goal, mostElements: arrays == 1 ? 3 : 2)
    }
    let workspace = try openWorkspace()
    defer { workspace.close() }
    for failure in failures.prefix(200) {
      guard let query = try SilModelQuery(failure) else { continue }
      for isSmall in [true, false] {
        let file = try workspace.writeFile("query.smt2", query.script(isSmall: isSmall))
        let commands = getCommands(.installed(solver), path: file)
        let options = ProcessOptions(signal: workspace.signal)
        let result = try waitForAsync { try await runPipeline(commands, options) }
        guard let arguments = query.readArguments(result.output) else { continue }
        if try isReal(arguments) { return arguments }
        break
      }
    }
    return nil
  }
}

/// A path on which two functions differ, as a question for the values that take it.
struct SilModelQuery {
  private let arguments: [UnfoldedValue]
  private var sorts: [(name: String, sort: String)] = []
  private var assertions: [String] = []
  /// Strings are numbers here, which is enough to tell them apart.
  private var texts: [String] = []

  /// Nil when the path uses something that the question can't express.
  init?(_ failure: UnfoldedFailure) throws {
    arguments = failure.arguments
    var formulas = ["~(\(failure.ending))"]
    for (name, set) in failure.bounds { add(name, set, &formulas) }
    for step in failure.path.steps {
      switch step {
      case .assume(let fact): formulas.append(fact)
      case .name(let name, _, let text):
        sorts.append((name, "Int"))
        formulas.append("(\(name) = \(text))")
      case .any(let name, let set): add(name, set, &formulas)
      }
    }
    let definitions = formulas.enumerated().map { "Fact\($0) == \($1)" }
    let parsed = try parseModule(
      "---- MODULE Query ----\nEXTENDS Integers\n\(definitions.joined(separator: "\n"))\n====\n")
    for definition in parsed.definitions {
      guard let text = write(definition.body) else { return nil }
      assertions.append(text)
    }
  }

  private mutating func add(_ name: String, _ set: String?, _ formulas: inout [String]) {
    sorts.append((name, set == "BOOLEAN" ? "Bool" : "Int"))
    if let set, set.hasPrefix("{") { formulas.append("(\(name) \\in \(set))") }
  }

  private mutating func write(_ expression: Expression) -> String? {
    func all(_ items: [Expression], _ name: String, _ query: inout SilModelQuery) -> String? {
      let parts = items.compactMap { query.write($0) }
      return parts.count == items.count ? "(\(name) \(parts.joined(separator: " ")))" : nil
    }
    switch expression.kind {
    case .number: return expression.text ?? "\(Int(expression.value))"
    case .string: return code(printerFormatString(expression.stringValue ?? ""))
    case .identifier:
      let name = expression.name ?? ""
      return ["TRUE": "true", "FALSE": "false"][name] ?? "|\(name)|"
    case .and: return all(expression.operands, "and", &self)
    case .or: return all(expression.operands, "or", &self)
    case .apply:
      let name = expression.operatorName ?? ""
      if name == "\\in", expression.args.count == 2, expression.args[1].kind == .setEnumeration,
        let item = write(expression.args[0])
      {
        let items = expression.args[1].elements.compactMap { write($0) }.map { "(= \(item) \($0))" }
        return "(or false \(items.joined(separator: " ")))"
      }
      if name == "#" { return all(expression.args, "=", &self).map { "(not \($0))" } }
      let names = [
        "+": "+", "-": "-", "-.": "-", "*": "*", "\\div": "div", "%": "mod", "=": "=", "<": "<",
        "<=": "<=", ">": ">", ">=": ">=", "~": "not", "/\\": "and", "\\/": "or", "=>": "=>",
        "<=>": "=",
      ]
      return names[name].flatMap { all(expression.args, $0, &self) }
    default: return nil
    }
  }

  private mutating func code(_ text: String) -> String {
    if let index = texts.firstIndex(of: text) { return "\(index)" }
    texts.append(text)
    return "\(texts.count - 1)"
  }

  func script(isSmall: Bool) -> String {
    let declared = sorts.map { "(declare-const |\($0.name)| \($0.sort))" }
    let small = sorts.filter { isSmall && $0.sort == "Int" && $0.name.hasPrefix("arg") }.map {
      "(assert (<= (- 100) |\($0.name)| 100))"
    }
    // tla-ts limits the steps of Z3 too.
    var lines = ["(set-option :rlimit 2000000)"]
    lines.append(contentsOf: declared)
    lines.append(contentsOf: assertions.map { "(assert \($0))" })
    lines.append(contentsOf: small)
    lines.append("(check-sat)")
    lines.append(contentsOf: sorts.map { "(get-value (|\($0.name)|))" })
    return lines.joined(separator: "\n") + "\n"
  }

  /// The arguments of the answer as TLA+, or nil without one.
  func readArguments(_ output: String) -> [String]? {
    guard output.hasPrefix("sat") else { return nil }
    var values: [String: String] = [:]
    for match in output.matches(of: #/\(\(\|?([A-Za-z0-9_]+)\|? (.+)\)\)/#) {
      let digits = match.2.filter { $0.isNumber || $0 == "-" }
      values[String(match.1)] =
        ["true": "TRUE", "false": "FALSE"][String(match.2)] ?? String(digits)
    }
    let made = arguments.compactMap { write($0, values) }
    return made.count == arguments.count ? made : nil
  }

  private func write(_ value: UnfoldedValue, _ values: [String: String]) -> String? {
    func all(_ items: [UnfoldedValue]) -> [String]? {
      let made = items.compactMap { write($0, values) }
      return made.count == items.count ? made : nil
    }
    switch value {
    case .bool(let isTrue): return isTrue ? "TRUE" : "FALSE"
    case .truth(let text, _): return values[text]
    case .atom(let text, let isInteger):
      if text.hasPrefix("\"") { return text }
      if isInteger { return (values[text].flatMap { Int($0) } ?? Int(text)).map(silInteger) }
      guard let code = values[text].flatMap({ Int($0) }) else { return nil }
      return texts.indices.contains(code) ? texts[code] : "\"text \(code)\""
    case .tuple(let parts): return all(parts).map { "<<\($0.joined(separator: ", "))>>" }
    case .record(let fields):
      return all(fields.map(\.value)).map { items in
        "[\(zip(fields, items).map { "\($0.name) |-> \($1)" }.joined(separator: ", "))]"
      }
    case .missing, .array, .map: return nil
    }
  }
}
