/// A value during a call, split into parts that the prover can compare by themselves.
private indirect enum UnfoldedValue {
  case bool(Bool)
  /// A formula, or its negation.
  case truth(String, isNegated: Bool)
  /// A number or a string. `isInteger` only when no other value is possible.
  case atom(String, isInteger: Bool)
  case record([(name: String, value: UnfoldedValue)])
  case tuple([UnfoldedValue])
  /// A field that a trapped call doesn't have. Nothing can use it, only pass it on.
  case missing
}

/// One way through a call: what holds on it, and the names it gives to long numbers.
private struct UnfoldedPath {
  enum Step {
    case assume(String)
    case name(String, isInteger: Bool, text: String)
    /// Any value of a set, or any value at all.
    case any(String, set: String?)
  }
  var facts: [String: Bool] = [:]
  var steps: [Step] = []

  func formula(ending: String) -> String {
    var facts: [String] = []
    var bounded: [String] = []
    var others: [String] = []
    for step in steps {
      switch step {
      case .assume(let fact): facts.append(fact)
      case .name(let name, let isInteger, let text):
        facts.append("(\(name) = \(text))")
        if isInteger { bounded.append("\(name) \\in Int") } else { others.append(name) }
      case .any(let name, let set):
        if let set { bounded.append("\(name) \\in \(set)") } else { others.append(name) }
      }
    }
    let numbers = bounded.isEmpty ? "" : "\\A \(bounded.joined(separator: ", ")) : "
    let values = others.isEmpty ? "" : "\\A \(others.joined(separator: ", ")) : "
    if facts.isEmpty {
      return bounded.isEmpty && others.isEmpty ? ending : "(\(numbers)\(values)\(ending))"
    }
    return "(\(numbers)\(values)\(facts.joined(separator: " /\\ ")) => \(ending))"
  }
}

/// Follows every path through the calls of a theorem, so that the prover sees only what each path
/// computes. A prover that expands the operators itself copies the state at every step.
final class SilProofUnfolder {
  private typealias Values = [String: UnfoldedValue]
  private typealias Outcome = (value: UnfoldedValue, path: UnfoldedPath)

  private let operators: [String: Definition]
  private var usedNames: Set<String> = []
  private var splits = 0
  /// What holds at the start of each turn, by the operator that starts it.
  private let loops: [String: String]
  private let objects: [String: Set<String>]
  /// For each loop that the current path is in, the values that its turns end with.
  private var turns: [String: [[String: UnfoldedValue]]] = [:]
  private var required: [String] = []

  init(
    _ definitions: [Definition], loops: [String: String], objects: [String: Set<String>]
  ) {
    self.loops = loops
    self.objects = objects
    operators = Dictionary(definitions.map { ($0.name, $0) }) { first, _ in first }
  }

  /// `isInRange` keeps each integer that the theorem is about within the limits of `Int`.
  func unfold(_ goal: Expression, isInRange: Bool = false) throws -> String {
    usedNames = []
    splits = 0
    required = []
    var body = goal
    var bounds: [String] = []
    var starts: [(Values, UnfoldedPath)] = [([:], UnfoldedPath())]
    if goal.kind == .forall, let inner = goal.body {
      body = inner
      starts = try makeStart(goal, UnfoldedPath(), &bounds)
    }
    let limits = bounds.filter { isInRange && $0.hasSuffix(" \\in Int") }.flatMap { bound in
      let name = bound.dropLast(" \\in Int".count)
      return [
        "(\(name) >= -(4294967296 * 2147483648))", "(\(name) < 4294967296 * 2147483648)",
      ].map(UnfoldedPath.Step.assume)
    }
    var formulas: [String] = []
    let outcomes = try starts.flatMap { values, path in
      var path = path
      path.steps += limits
      return try evaluate(body, values, path)
    }
    for (value, path) in outcomes {
      switch value {
      case .bool(true): continue
      case .bool, .truth: formulas.append(path.formula(ending: try text(value)))
      default: throw refuse(body)
      }
    }
    formulas = required + formulas
    if formulas.isEmpty { return "TRUE" }
    let formula = formulas.joined(separator: "\n  /\\ ")
    return bounds.isEmpty ? formula : "\\A \(bounds.joined(separator: ", ")) :\n  \(formula)"
  }

  private func refuse(_ expression: Expression) -> SilError {
    SilError(description: "a proof can't follow a \(expression.kind) in the translated code")
  }

  private func fresh(_ name: String) -> String {
    var made = name
    var count = 1
    while !usedNames.insert(made).inserted {
      count += 1
      made = "\(name)_\(count)"
    }
    return made
  }

  /// The forms that any value of a set can have, with a variable for each part.
  private func makeValues(
    _ name: String, of set: Expression, _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [Outcome] {
    switch set.kind {
    case .identifier where set.name == "Int":
      let made = fresh(name)
      bounds.append("\(made) \\in Int")
      return [(.atom(made, isInteger: true), path)]
    case .identifier where set.name == "BOOLEAN":
      let made = fresh(name)
      bounds.append("\(made) \\in BOOLEAN")
      return [(.truth(made, isNegated: false), path)]
    case .recordSet:
      let parts = set.fields.map { ("\(name)_\($0.name)", $0.value) }
      return try makeParts(parts, path, &bounds).map { items, path in
        (.record(zip(set.fields, items).map { ($0.name, $1) }), path)
      }
    case .apply where set.operatorName == "Tuple":
      let parts = set.args.enumerated().map { ("\(name)_\($0.offset + 1)", $0.element) }
      return try makeParts(parts, path, &bounds).map { (.tuple($0), $1) }
    case .apply where set.operatorName == "Either":
      let form = fresh("\(name)_form")
      bounds.append(
        "\(form) \\in {\(set.args.indices.map { "\"form\($0)\"" }.joined(separator: ", "))}")
      return try set.args.enumerated().flatMap { index, part -> [Outcome] in
        var path = path
        path.steps.append(.assume("(\(form) = \"form\(index)\")"))
        return try makeValues(name, of: part, path, &bounds)
      }
    case .setEnumeration where set.elements.count == 1 && set.elements[0].kind == .number:
      return [(.atom(set.elements[0].text ?? "0", isInteger: true), path)]
    case .setEnumeration:
      let tags = try set.elements.map { element -> String in
        if element.kind == .string { return printerFormatString(element.stringValue ?? "") }
        guard element.kind == .record, element.fields.count == 1, element.fields[0].name == "t",
          let tag = element.fields[0].value.stringValue
        else { throw refuse(element) }
        return printerFormatString(tag)
      }
      let isRecord = set.elements[0].kind == .record
      var value = UnfoldedValue.atom(tags[0], isInteger: false)
      if tags.count > 1 {
        let made = fresh(name)
        bounds.append("\(made) \\in {\(tags.joined(separator: ", "))}")
        value = .atom(made, isInteger: false)
      }
      return [(isRecord ? .record([("t", value)]) : value, path)]
    default: throw refuse(set)
    }
  }

  private func makeParts(
    _ parts: [(name: String, set: Expression)], _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for part in parts {
      var next: [([UnfoldedValue], UnfoldedPath)] = []
      for (items, path) in known {
        for (value, path) in try makeValues(part.name, of: part.set, path, &bounds) {
          next.append((items + [value], path))
        }
      }
      guard next.count <= 4096 else {
        throw SilError(description: "the values of the parameters have too many forms for a proof")
      }
      known = next
    }
    return known
  }

  private func makeStart(
    _ goal: Expression, _ path: UnfoldedPath, _ bounds: inout [String]
  ) throws -> [(Values, UnfoldedPath)] {
    let parts = try goal.bounds.map { bound in
      guard let name = bound.pattern.name else { throw refuse(goal) }
      return (name, bound.set)
    }
    return try makeParts(parts, path, &bounds).map { items, path in
      (Dictionary(zip(parts.map(\.0), items)) { first, _ in first }, path)
    }
  }

  // MARK: Paths

  private func evaluate(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    try checkEngineStack()
    var pending = [(expression, values, path)]
    var found: [Outcome] = []
    while let (expression, values, path) = pending.popLast() {
      switch expression.kind {
      case .identifier where values[expression.name ?? ""] == nil:
        let name = expression.name ?? ""
        if name == "TRUE" || name == "FALSE" {
          found.append((.bool(name == "TRUE"), path))
          continue
        }
        guard let definition = operators[name], definition.params.isEmpty else {
          throw refuse(expression)
        }
        if loops[name] != nil {
          found += try runLoop(definition, [:], path)
        } else {
          pending.append((definition.body, [:], path))
        }
      case .ifThenElse:
        guard let condition = expression.condition, let consequent = expression.consequent,
          let alternative = expression.alternative
        else { throw refuse(expression) }
        for outcome in try evaluate(condition, values, path) {
          for (isTrue, path) in try split(outcome) {
            pending.append((isTrue ? consequent : alternative, values, path))
          }
        }
      case .letIn:
        guard let body = expression.body, expression.instances?.isEmpty ?? true,
          expression.definitions.allSatisfy({ $0.params.isEmpty && $0.kind == .operatorDef })
        else { throw refuse(expression) }
        var known = [(values, path)]
        for definition in expression.definitions {
          known = try known.flatMap { values, path in
            try evaluate(definition.body, values, path).flatMap(share).map { value, path in
              var values = values
              values[definition.name] = value
              return (values, path)
            }
          }
        }
        for (values, path) in known { pending.append((body, values, path)) }
      case .apply where operators[expression.operatorName ?? ""] != nil:
        guard let definition = operators[expression.operatorName ?? ""],
          definition.params.count == expression.args.count
        else { throw refuse(expression) }
        var known: [(Values, UnfoldedPath)] = [([:], path)]
        for (parameter, argument) in zip(definition.params, expression.args) {
          known = try known.flatMap { given, path in
            try evaluate(argument, values, path).flatMap(share).map { value, path in
              var given = given
              given[parameter.name] = value
              return (given, path)
            }
          }
        }
        for (given, path) in known {
          if loops[definition.name] != nil {
            found += try runLoop(definition, given, path)
          } else {
            pending.append((definition.body, given, path))
          }
        }
      case .apply where expression.operatorName == "=>":
        guard expression.args.count == 2 else { throw refuse(expression) }
        for outcome in try evaluate(expression.args[0], values, path) {
          for (isTrue, path) in try split(outcome) {
            if isTrue {
              pending.append((expression.args[1], values, path))
            } else {
              found.append((.bool(true), path))
            }
          }
        }
      default: found += try evaluateValue(expression, values, path)
      }
    }
    return found
  }

  private func evaluateValue(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    switch expression.kind {
    case .number:
      let text = expression.text ?? "\(Int(expression.value))"
      return [(.atom(text, isInteger: true), path)]
    case .string:
      let text = printerFormatString(expression.stringValue ?? "")
      return [(.atom(text, isInteger: false), path)]
    case .identifier:
      guard let known = values[expression.name ?? ""] else { throw refuse(expression) }
      return [(known, path)]
    case .record:
      return try evaluateAll(expression.fields.map(\.value), values, path).map { items, path in
        (.record(zip(expression.fields, items).map { ($0.name, $1) }), path)
      }
    case .tuple:
      return try evaluateAll(expression.elements, values, path).map { (.tuple($0), $1) }
    case .fieldAccess:
      guard let record = expression.record else { throw refuse(expression) }
      return try evaluate(record, values, path).map { value, path in
        switch value {
        case .record(let fields):
          return (fields.first { $0.name == expression.field }?.value ?? .missing, path)
        case .missing: return (.missing, path)
        default: throw refuse(expression)
        }
      }
    case .functionApplication:
      guard let function = expression.function, expression.args.count == 1 else {
        throw refuse(expression)
      }
      return try evaluateAll([function, expression.args[0]], values, path).map { items, path in
        guard case .tuple(let parts) = items[0], let index = number(items[1]),
          parts.indices.contains(index - 1)
        else { throw refuse(expression) }
        return (parts[index - 1], path)
      }
    case .except: return try evaluateExcept(expression, values, path)
    case .and, .or:
      return try evaluateJunction(
        expression.operands[...], isAnd: expression.kind == .and, values, path)
    case .apply: return try evaluateApply(expression, values, path)
    default: throw refuse(expression)
    }
  }

  private func evaluateAll(
    _ expressions: [Expression], _ values: Values, _ path: UnfoldedPath
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for expression in expressions {
      known = try known.flatMap { items, path in
        try evaluate(expression, values, path).map { (items + [$0], $1) }
      }
    }
    return known
  }

  private func evaluateApply(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    let name = expression.operatorName ?? ""
    let args = expression.args
    if name == "/\\" || name == "\\/" {
      return try evaluateJunction(args[...], isAnd: name == "/\\", values, path)
    }
    if name == "\\in" || name == "\\notin" {
      guard args.count == 2, args[1].kind == .setEnumeration else { throw refuse(expression) }
      return try evaluateAll([args[0]] + args[1].elements, values, path).map { items, path in
        let matches = try items.dropFirst().map { try compare(items[0], $0) }
        let isMember = try join(matches, isAnd: false)
        guard let made = name == "\\in" ? isMember : negate(isMember) else {
          throw refuse(expression)
        }
        return (made, path)
      }
    }
    return try evaluateAll(args, values, path).map { items, path in
      guard let made = try combine(name, items) else { throw refuse(expression) }
      return (made, path)
    }
  }

  /// The later operands count only on the paths where the earlier ones don't settle the answer.
  private func evaluateJunction(
    _ operands: ArraySlice<Expression>, isAnd: Bool, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    guard let first = operands.first else { return [(.bool(isAnd), path)] }
    let rest = operands.dropFirst()
    var found: [Outcome] = []
    for outcome in try evaluate(first, values, path) {
      if rest.isEmpty {
        found.append(outcome)
        continue
      }
      if rest.count == 1, let last = rest.first, isSimple(last), case .truth = outcome.value {
        for (value, path) in try evaluate(last, values, outcome.path) {
          found.append((try join([outcome.value, value], isAnd: isAnd), path))
        }
        continue
      }
      for (isTrue, path) in try split(outcome) {
        if isTrue == isAnd {
          found += try evaluateJunction(rest, isAnd: isAnd, values, path)
        } else {
          found.append((.bool(isTrue), path))
        }
      }
    }
    return found
  }

  /// Whether the formula compares values that are already known, without calls or branches.
  private func isSimple(_ expression: Expression) -> Bool {
    switch expression.kind {
    case .number, .string: return true
    case .identifier: return operators[expression.name ?? ""] == nil
    case .apply:
      return ["<", ">", "<=", ">=", "=", "#", "+", "-", "*"].contains(expression.operatorName ?? "")
        && expression.args.allSatisfy(isSimple)
    default: return false
    }
  }

  private func evaluateExcept(
    _ expression: Expression, _ values: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    guard let function = expression.function, expression.updates.count == 1,
      let update = expression.updates.first
    else { throw refuse(expression) }
    let indices = try update.path.filter { $0.kind == .index }.map { step -> Expression in
      guard step.args.count == 1 else { throw refuse(expression) }
      return step.args[0]
    }
    return try evaluateAll([function, update.value] + indices, values, path).map { items, path in
      var numbers = items.dropFirst(2).map(number)[...]
      let steps = update.path.map { step -> (field: String?, index: Int?) in
        step.kind == .field ? (step.name, nil) : (nil, numbers.popFirst() ?? nil)
      }
      guard let made = replace(items[0], steps[...], items[1]) else { throw refuse(expression) }
      return (made, path)
    }
  }

  private func replace(
    _ value: UnfoldedValue, _ steps: ArraySlice<(field: String?, index: Int?)>,
    _ part: UnfoldedValue
  ) -> UnfoldedValue? {
    guard let step = steps.first else { return part }
    switch value {
    case .record(var fields):
      guard let index = fields.firstIndex(where: { $0.name == step.field }),
        let made = replace(fields[index].value, steps.dropFirst(), part)
      else { return nil }
      fields[index].value = made
      return .record(fields)
    case .tuple(var parts):
      guard let index = step.index, parts.indices.contains(index - 1),
        let made = replace(parts[index - 1], steps.dropFirst(), part)
      else { return nil }
      parts[index - 1] = made
      return .tuple(parts)
    case .missing: return .missing
    default: return nil
    }
  }

  /// The path where the condition is true and the one where it is false.
  private func split(_ outcome: Outcome) throws -> [(Bool, UnfoldedPath)] {
    switch outcome.value {
    case .bool(let isTrue): return [(isTrue, outcome.path)]
    case .truth(let text, let isNegated):
      if let known = outcome.path.facts[text] { return [(known != isNegated, outcome.path)] }
      splits += 1
      guard splits < 20_000 else {
        throw SilError(description: "the code has too many paths for a proof")
      }
      return [true, false].map { isTrue in
        var path = outcome.path
        path.facts[text] = isTrue
        path.steps.append(.assume(isTrue ? "(\(text))" : "~(\(text))"))
        return (isTrue != isNegated, path)
      }
    default: throw SilError(description: "a proof can't follow a condition that isn't a formula")
    }
  }

  /// Gives a long number a name, so that using it twice doesn't copy it.
  private func share(_ outcome: Outcome) throws -> [Outcome] {
    var path = outcome.path
    switch outcome.value {
    case .bool, .missing: return [outcome]
    case .truth(let text, _):
      return text.utf8.count > 160 ? try split(outcome).map { (.bool($0), $1) } : [outcome]
    case .atom(let text, let isInteger):
      // A remainder uses its operand several times, and Z3 divides better once.
      let isDivided = text.contains(" \\div ") || text.contains(" % ")
      guard isDivided || text.utf8.count > 60 else { return [outcome] }
      let name = fresh("x")
      path.steps.append(.name(name, isInteger: isInteger, text: text))
      return [(.atom(name, isInteger: isInteger), path)]
    case .tuple(let parts): return try shareAll(parts, path).map { (.tuple($0), $1) }
    case .record(let fields):
      return try shareAll(fields.map(\.value), path).map { items, path in
        (.record(zip(fields, items).map { ($0.name, $1) }), path)
      }
    }
  }

  private func shareAll(
    _ items: [UnfoldedValue], _ path: UnfoldedPath
  ) throws -> [([UnfoldedValue], UnfoldedPath)] {
    var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
    for item in items {
      known = try known.flatMap { made, path in
        try share((item, path)).map { (made + [$0], $1) }
      }
    }
    return known
  }

  // MARK: Loops

  /// Proves what holds at the start of the first turn, and then follows one turn that starts with
  /// any values for which it holds. A path that starts the next turn ends there.
  private func runLoop(
    _ definition: Definition, _ given: Values, _ path: UnfoldedPath
  ) throws -> [Outcome] {
    let name = definition.name
    guard let turn = loops[name].flatMap({ operators[$0] }) else { return [] }
    if turns[name] != nil {
      turns[name]?.append(given)
      try require(turn, given, path)
      return []
    }
    var changed: Set<String> = []
    var unbounded: Set<String> = []
    var forms: [String: [UnfoldedValue]] = [:]
    var isStable = false
    let known = required
    while !isStable {
      let count = unbounded.count + forms.values.map(\.count).reduce(0, +)
      changed = []
      for (start, trial) in try forget(given, definition, nil, unbounded, forms, path) {
        turns[name] = []
        _ = try evaluate(definition.body, start, trial)
        for end in turns.removeValue(forKey: name) ?? [] {
          for parameter in definition.params.map(\.name) {
            guard let before = start[parameter], let after = end[parameter] else { continue }
            try compareTurn(parameter, before, after, &changed, &unbounded, &forms)
          }
        }
      }
      guard objects[name]?.isDisjoint(with: changed) != false else {
        throw SilError(description: "a loop goes from one object to another")
      }
      isStable = count == unbounded.count + forms.values.map(\.count).reduce(0, +)
    }
    required = known
    try require(turn, given, path)
    var found: [Outcome] = []
    turns[name] = []
    for (start, next) in try forget(given, definition, changed, unbounded, forms, path) {
      for outcome in try evaluate(turn.body, start, next) {
        for (holds, path) in try split(outcome) where holds {
          found += try evaluate(definition.body, start, path)
        }
      }
    }
    turns[name] = nil
    return found
  }

  private func require(_ turn: Definition, _ given: Values, _ path: UnfoldedPath) throws {
    for (value, path) in try evaluate(turn.body, given, path) {
      if case .bool(true) = value { continue }
      required.append(path.formula(ending: try text(value)))
    }
  }

  /// Any values in place of those that a turn can change, or in place of all of them. A value that
  /// changes its form, such as an optional, gets a path for each form.
  private func forget(
    _ given: Values, _ definition: Definition, _ changed: Set<String>?, _ unbounded: Set<String>,
    _ forms: [String: [UnfoldedValue]], _ path: UnfoldedPath
  ) throws -> [(Values, UnfoldedPath)] {
    func forgetAll(
      _ parts: [(place: String, value: UnfoldedValue)], _ isGone: Bool, _ path: UnfoldedPath
    ) throws -> [([UnfoldedValue], UnfoldedPath)] {
      var known: [([UnfoldedValue], UnfoldedPath)] = [([], path)]
      for part in parts {
        known = try known.flatMap { items, path in
          try forget(part.value, part.place, isGone, path).map { (items + [$0], $1) }
        }
        guard known.count <= 4096 else {
          throw SilError(description: "the values in a loop have too many forms for a proof")
        }
      }
      return known
    }
    func forget(
      _ value: UnfoldedValue, _ place: String, _ isGone: Bool, _ path: UnfoldedPath
    ) throws -> [Outcome] {
      let isGone = isGone || changed?.contains(place) != false
      let others = forms[place] ?? []
      return try ([value] + others).flatMap { value -> [Outcome] in
        // The form stays, so its tag does too.
        let isGone = isGone || !others.isEmpty
        switch value {
        case .record(let fields):
          let parts = fields.map { ("\(place).\($0.name)", $0.value) }
          let hasTag = Self.tag(value) != nil
          let rest = hasTag ? Array(parts.dropFirst()) : parts
          return try forgetAll(rest, isGone, path).map { items, path in
            let all = hasTag ? [fields[0].value] + items : items
            return (.record(zip(fields, all).map { ($0.name, $1) }), path)
          }
        case .tuple(let parts):
          let named = parts.enumerated().map { ("\(place).\($0.offset)", $0.element) }
          return try forgetAll(named, isGone, path).map { (.tuple($0), $1) }
        case .missing: return [(.missing, path)]
        case .bool, .truth, .atom:
          guard isGone else { return [(value, path)] }
          let name = fresh("any")
          var path = path
          if case .atom(_, let isInteger) = value {
            let isNumber = isInteger && !unbounded.contains(place)
            path.steps.append(.any(name, set: isNumber ? "Int" : nil))
            return [(.atom(name, isInteger: isNumber), path)]
          }
          path.steps.append(.any(name, set: "BOOLEAN"))
          return [(.truth(name, isNegated: false), path)]
        }
      }
    }
    let names = definition.params.map(\.name).filter {
      given[$0] != nil && objects[definition.name]?.contains($0) != true
    }
    let parts = names.compactMap { name in given[name].map { (name, $0) } }
    return try forgetAll(parts, false, path).map { items, path in
      (given.merging(zip(names, items)) { $1 }, path)
    }
  }

  /// The tag that an enum or optional is known to have. It is the first field.
  private static func tag(_ value: UnfoldedValue) -> String? {
    guard case .record(let fields) = value, let first = fields.first, first.name == "t",
      case .atom(let text, false) = first.value, text.hasPrefix("\"")
    else { return nil }
    return text
  }

  private static func hasSameForm(_ left: UnfoldedValue, _ right: UnfoldedValue) -> Bool {
    guard case .record(let fields) = left, case .record(let others) = right else { return true }
    return tag(left) == tag(right) && fields.map(\.name) == others.map(\.name)
  }

  /// Notes the parts that differ at the end of a turn, and the numbers that may not be integers.
  private func compareTurn(
    _ place: String, _ before: UnfoldedValue, _ after: UnfoldedValue,
    _ changed: inout Set<String>, _ unbounded: inout Set<String>,
    _ forms: inout [String: [UnfoldedValue]]
  ) throws {
    let differs = SilError(
      description: "a loop changes the form of a value, which proofs can't follow yet")
    switch (before, after) {
    case (.record, .record) where !Self.hasSameForm(before, after):
      guard case .record(let fields) = before, fields.first?.name == "t" else { throw differs }
      changed.insert(place)
      if let known = forms[place]?.first(where: { Self.hasSameForm($0, after) }) {
        try compareTurn(place, known, after, &changed, &unbounded, &forms)
      } else {
        forms[place, default: []].append(after)
      }
    case (.record(let fields), .record(let others)):
      for field in fields {
        guard let other = others.first(where: { $0.name == field.name }) else { throw differs }
        try compareTurn(
          "\(place).\(field.name)", field.value, other.value, &changed, &unbounded, &forms)
      }
    case (.tuple(let parts), .tuple(let others)) where parts.count == others.count:
      for (index, pair) in zip(parts, others).enumerated() {
        try compareTurn("\(place).\(index)", pair.0, pair.1, &changed, &unbounded, &forms)
      }
    case (.atom(let text, let isInteger), .atom(let other, let isOtherInteger)):
      if text != other { changed.insert(place) }
      if isInteger, !isOtherInteger { unbounded.insert(place) }
    case (.truth(let text, let isNegated), .truth(let other, let isOtherNegated)):
      if text != other || isNegated != isOtherNegated { changed.insert(place) }
    case (.truth, .bool): changed.insert(place)
    case (.missing, .missing): return
    default: throw differs
    }
  }

  // MARK: Examples

  /// Whether some of a few small values make the formula true.
  func findExample(_ formula: Expression) throws -> Bool {
    guard formula.kind == .forall, let body = formula.body else {
      return try isTrue(formula, [:])
    }
    usedNames = []
    var bounds: [String] = []
    let starts = try makeStart(formula, UnfoldedPath(), &bounds)
    let choices = bounds.map { bound -> (name: String, values: [UnfoldedValue]) in
      let parts = bound.components(separatedBy: " \\in ")
      if parts[1] == "BOOLEAN" { return (parts[0], [.bool(true), .bool(false)]) }
      if parts[1] == "Int" {
        return (
          parts[0],
          [0, 1, 2, -1, 3, 10, 100, 1000].map { .atom(silInteger($0), isInteger: true) }
        )
      }
      let tags = parts[1].dropFirst().dropLast().components(separatedBy: ", ")
      return (parts[0], tags.map { .atom($0, isInteger: false) })
    }
    func fill(_ value: UnfoldedValue, _ chosen: Values) -> UnfoldedValue {
      switch value {
      case .atom(let text, _): return chosen[text] ?? value
      case .truth(let text, _): return chosen[text] ?? value
      case .record(let fields):
        return .record(fields.map { ($0.name, fill($0.value, chosen)) })
      case .tuple(let parts): return .tuple(parts.map { fill($0, chosen) })
      default: return value
      }
    }
    for number in 0..<20_000 {
      var rest = number
      var chosen: Values = [:]
      for choice in choices {
        chosen[choice.name] = choice.values[rest % choice.values.count]
        rest /= choice.values.count
      }
      if rest > 0 { return false }
      for (values, _) in starts {
        if try isTrue(body, values.mapValues { fill($0, chosen) }) { return true }
      }
    }
    return false
  }

  private func isTrue(_ formula: Expression, _ values: Values) throws -> Bool {
    splits = 0
    let outcomes = try evaluate(formula, values, UnfoldedPath())
    guard outcomes.count == 1, case .bool(true) = outcomes[0].value else { return false }
    return true
  }

  // MARK: Values

  private func text(_ value: UnfoldedValue) throws -> String {
    switch value {
    case .bool(let isTrue): return isTrue ? "TRUE" : "FALSE"
    case .truth(let text, let isNegated): return isNegated ? "~(\(text))" : "(\(text))"
    case .atom(let text, _): return text
    default: throw SilError(description: "a proof can't follow a record used as a number")
    }
  }

  private func number(_ value: UnfoldedValue) -> Int? {
    guard case .atom(let text, true) = value else { return nil }
    return Int(text.filter { $0 != "(" && $0 != ")" && $0 != " " })
  }

  private func combine(_ name: String, _ items: [UnfoldedValue]) throws -> UnfoldedValue? {
    if name == "~", items.count == 1 { return negate(items[0]) }
    if name == "-" || name == "-.", items.count == 1, case .atom(let text, let isInteger) = items[0]
    {
      return .atom("(-\(text))", isInteger: isInteger)
    }
    guard items.count == 2 else { return nil }
    if name == "=" { return try compare(items[0], items[1]) }
    if name == "#" { return negate(try compare(items[0], items[1])) }
    guard case .atom(let left, let isLeftInteger) = items[0],
      case .atom(let right, let isRightInteger) = items[1]
    else { return nil }
    let isInteger = isLeftInteger && isRightInteger
    if let a = number(items[0]), let b = number(items[1]), ["+", "-", "*"].contains(name) {
      let made =
        name == "+"
        ? a.addingReportingOverflow(b)
        : name == "-" ? a.subtractingReportingOverflow(b) : a.multipliedReportingOverflow(by: b)
      if !made.overflow, made.partialValue.magnitude < 1 << 53 {
        return .atom(silInteger(made.partialValue), isInteger: true)
      }
    }
    switch name {
    case "+", "-", "*": return .atom("(\(left) \(name) \(right))", isInteger: isInteger)
    case "%", "\\div":
      let isPositive = number(items[1]).map { $0 > 0 } ?? false
      return .atom("(\(left) \(name) \(right))", isInteger: isInteger && isPositive)
    case "^": return .atom("(\(left) \(name) \(right))", isInteger: false)
    case "<", "<=", ">", ">=":
      guard let a = number(items[0]), let b = number(items[1]) else {
        return .truth("\(left) \(name) \(right)", isNegated: false)
      }
      return .bool(name == "<" ? a < b : name == "<=" ? a <= b : name == ">" ? a > b : a >= b)
    default: return nil
    }
  }

  private func negate(_ value: UnfoldedValue) -> UnfoldedValue? {
    switch value {
    case .bool(let isTrue): return .bool(!isTrue)
    case .truth(let text, let isNegated): return .truth(text, isNegated: !isNegated)
    default: return nil
    }
  }

  private func compare(_ left: UnfoldedValue, _ right: UnfoldedValue) throws -> UnfoldedValue {
    switch (left, right) {
    case (.bool(let isTrue), .bool(let isOtherTrue)): return .bool(isTrue == isOtherTrue)
    case (.truth(let text, let isNegated), .bool(let isTrue)),
      (.bool(let isTrue), .truth(let text, let isNegated)):
      return .truth(text, isNegated: isNegated == isTrue)
    case (.truth(let text, let isNegated), .truth(let other, let isOtherNegated)):
      if text == other { return .bool(isNegated == isOtherNegated) }
      return .truth("(\(text)) <=> (\(other))", isNegated: isNegated != isOtherNegated)
    case (.atom(let text, let isInteger), .atom(let other, let isOtherInteger)):
      if text == other { return .bool(true) }
      let areNumbers = number(left) != nil && number(right) != nil
      let areStrings =
        !isInteger && !isOtherInteger && text.hasPrefix("\"") && other.hasPrefix("\"")
      if areNumbers || areStrings { return .bool(areNumbers && number(left) == number(right)) }
      return .truth("\(text) = \(other)", isNegated: false)
    case (.tuple(let parts), .tuple(let others)) where parts.count == others.count:
      return try join(try zip(parts, others).map(compare), isAnd: true)
    case (.record(let fields), .record(let others)):
      guard Set(fields.map(\.name)) == Set(others.map(\.name)) else { return .bool(false) }
      return try join(
        try fields.map { field in
          guard let other = others.first(where: { $0.name == field.name }) else {
            return .bool(false)
          }
          return try compare(field.value, other.value)
        }, isAnd: true)
    default: throw SilError(description: "a proof can't compare values of different kinds")
    }
  }

  private func join(_ items: [UnfoldedValue], isAnd: Bool) throws -> UnfoldedValue {
    var parts: [String] = []
    var single: UnfoldedValue?
    for item in items {
      if case .bool(let isTrue) = item {
        if isTrue == isAnd { continue }
        return .bool(isTrue)
      }
      guard case .truth = item else {
        throw SilError(description: "a proof can't follow a condition that isn't a formula")
      }
      single = item
      parts.append(try text(item))
    }
    guard let single else { return .bool(isAnd) }
    if parts.count == 1 { return single }
    return .truth(parts.joined(separator: isAnd ? " /\\ " : " \\/ "), isNegated: false)
  }
}
