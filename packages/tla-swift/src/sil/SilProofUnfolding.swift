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
  }
  var facts: [String: Bool] = [:]
  var steps: [Step] = []

  func formula(ending: String) -> String {
    var facts: [String] = []
    var integers: [String] = []
    var others: [String] = []
    for step in steps {
      switch step {
      case .assume(let fact): facts.append(fact)
      case .name(let name, let isInteger, let text):
        facts.append("(\(name) = \(text))")
        if isInteger { integers.append("\(name) \\in Int") } else { others.append(name) }
      }
    }
    if facts.isEmpty { return ending }
    let numbers = integers.isEmpty ? "" : "\\A \(integers.joined(separator: ", ")) : "
    let values = others.isEmpty ? "" : "\\A \(others.joined(separator: ", ")) : "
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

  init(_ definitions: [Definition]) {
    operators = Dictionary(definitions.map { ($0.name, $0) }) { first, _ in first }
  }

  func unfold(_ goal: Expression) throws -> String {
    usedNames = []
    splits = 0
    var body = goal
    var bounds: [String] = []
    var values: Values = [:]
    if goal.kind == .forall, let inner = goal.body {
      body = inner
      for bound in goal.bounds {
        guard let name = bound.pattern.name else { throw refuse(goal) }
        values[name] = try makeValue(name, of: bound.set, &bounds)
      }
    }
    var formulas: [String] = []
    for (value, path) in try evaluate(body, values, UnfoldedPath()) {
      switch value {
      case .bool(true): continue
      case .bool, .truth: formulas.append(path.formula(ending: try text(value)))
      default: throw refuse(body)
      }
    }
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

  /// Any value of a set, with a variable for each part.
  private func makeValue(
    _ name: String, of set: Expression, _ bounds: inout [String]
  ) throws -> UnfoldedValue {
    switch set.kind {
    case .identifier where set.name == "Int":
      let made = fresh(name)
      bounds.append("\(made) \\in Int")
      return .atom(made, isInteger: true)
    case .identifier where set.name == "BOOLEAN":
      let made = fresh(name)
      bounds.append("\(made) \\in BOOLEAN")
      return .truth(made, isNegated: false)
    case .recordSet:
      return .record(
        try set.fields.map {
          ($0.name, try makeValue("\(name)_\($0.name)", of: $0.value, &bounds))
        })
    case .setEnumeration where set.elements.count == 1 && set.elements[0].kind == .number:
      return .atom(set.elements[0].text ?? "0", isInteger: true)
    case .setEnumeration:
      let tags = try set.elements.map { element -> String in
        guard element.kind == .record, element.fields.count == 1, element.fields[0].name == "t",
          let tag = element.fields[0].value.stringValue
        else { throw refuse(element) }
        return printerFormatString(tag)
      }
      let made = fresh(name)
      bounds.append("\(made) \\in {\(tags.joined(separator: ", "))}")
      return .record([("t", .atom(made, isInteger: false))])
    default: throw refuse(set)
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
        pending.append((definition.body, [:], path))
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
        for (given, path) in known { pending.append((definition.body, given, path)) }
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
      guard text.utf8.count > 60 else { return [outcome] }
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
    switch name {
    case "+", "-", "*": return .atom("(\(left) \(name) \(right))", isInteger: isInteger)
    case "%", "\\div", "^": return .atom("(\(left) \(name) \(right))", isInteger: false)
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
