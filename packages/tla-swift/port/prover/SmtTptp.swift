/// tla-ts src/prover/smt/tptp.ts

private enum SExpression: Equatable {
  case atom(String)
  case list([SExpression])
  case undefined
}

private func getItem(_ items: [SExpression], _ index: Int) -> SExpression {
  index < items.count ? items[index] : .undefined
}

private final class SmtTptpScope {
  var bindings: [String: SmtTptpBinding]

  init(_ bindings: [String: SmtTptpBinding] = [:]) {
    self.bindings = bindings
  }

  var count: Int { bindings.count }
  subscript(key: String) -> SmtTptpBinding? {
    get { bindings[key] }
    set { bindings[key] = newValue }
  }
  func remove(_ key: String) { bindings.removeValue(forKey: key) }
}

private indirect enum SmtTptpBinding {
  case variable(name: String)
  case value(expression: SExpression, scope: SmtTptpScope)
}

private struct TptpDefinition {
  var value: String
  var axiom: String
}

private final class Translation {
  var names: [String: String] = [:]
  var predicates = Set<String>()
  let definitions = OrderedMap<String, TptpDefinition>()
  var variableCount = 0
  var undoKeys: [String] = []
  var undoPrev: [SmtTptpBinding?] = []
}

private let connectives: Set<String> = [
  "true", "false", "not", "and", "or", "=>", "=", "distinct",
]

private let emptyScope = SmtTptpScope()
private let trueBinding: SmtTptpBinding = .value(expression: .atom("true"), scope: emptyScope)
private let falseBinding: SmtTptpBinding = .value(expression: .atom("false"), scope: emptyScope)

private func tptpUnits(_ text: String) -> [UInt16] { Array(text.utf16) }
private func tptpSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  if start >= end || start < 0 || start >= units.count { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}
private func tptpIndexOfUnit(_ units: [UInt16], _ value: UInt16, _ start: Int) -> Int {
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i < units.count {
    if units[i] == value { return i }
    i += 1
  }
  return -1
}
private func tptpStartsWith(_ units: [UInt16], _ text: String, _ start: Int) -> Bool {
  let target = Array(text.utf16)
  if start < 0 || start + target.count > units.count { return false }
  return Array(units[start..<(start + target.count)]) == target
}
private func skipBalanced(_ units: [UInt16], _ startPos: Int) -> Int {
  var i = startPos
  var depth = 1
  while i < units.count && depth > 0 {
    let c = units[i]
    if c == 40 {
      depth += 1
      i += 1
    } else if c == 41 {
      depth -= 1
      i += 1
    } else if c == 124 {
      let close = tptpIndexOfUnit(units, 124, i + 1)
      i = close != -1 ? close + 1 : i + 1
    } else if c == 59 {
      let nl = tptpIndexOfUnit(units, 10, i + 1)
      i = nl == -1 ? units.count : nl + 1
    } else {
      i += 1
    }
  }
  return i
}

private enum SmtTptpNext {
  case `assert`(formula: SExpression, nextPos: Int)
  case done
}

private func readNextCommand(
  _ units: [UInt16], _ startPos: Int, _ translation: Translation
) -> SmtTptpNext {
  let len = units.count
  var i = startPos
  while true {
    while i < len {
      let c = units[i]
      if c <= 32 {
        i += 1
        continue
      }
      if c == 59 {
        let nl = tptpIndexOfUnit(units, 10, i + 1)
        i = nl == -1 ? len : nl + 1
        continue
      }
      break
    }
    if i >= len { return .done }
    let first = units[i]
    if first != 40 {
      if first == 124 {
        let close = tptpIndexOfUnit(units, 124, i + 1)
        i = close != -1 ? close + 1 : i + 1
      } else {
        i += 1
        while i < len {
          let ch = units[i]
          if ch <= 32 || ch == 40 || ch == 41 || ch == 124 { break }
          i += 1
        }
      }
      continue
    }
    var j = i + 1
    while j < len && units[j] <= 32 { j += 1 }
    let ch0 = j < len ? units[j] : 0
    if ch0 == 97 && tptpStartsWith(units, "assert", j) && j + 6 < len
      && (units[j + 6] <= 32 || units[j + 6] == 40)
    {
      var stack: [[SExpression]] = [[]]
      i = j + 6
      while i < len && !stack.isEmpty {
        let c = units[i]
        if c <= 32 {
          i += 1
          continue
        }
        if c == 59 {
          let nl = tptpIndexOfUnit(units, 10, i + 1)
          i = nl == -1 ? len : nl + 1
          continue
        }
        if c == 40 {
          stack.append([])
          i += 1
          continue
        }
        if c == 41 {
          let done = stack.removeLast()
          if stack.isEmpty {
            let formula: SExpression = done.first ?? .undefined
            return .assert(formula: formula, nextPos: i + 1)
          }
          stack[stack.count - 1].append(.list(done))
          i += 1
          continue
        }
        if c == 124 {
          let close = tptpIndexOfUnit(units, 124, i + 1)
          if close != -1 {
            stack[stack.count - 1].append(.atom(tptpSlice(units, i, close + 1)))
            i = close + 1
            continue
          }
          i += 1
          continue
        }
        let start = i
        i += 1
        while i < len {
          let ch = units[i]
          if ch <= 32 || ch == 40 || ch == 41 || ch == 124 { break }
          i += 1
        }
        stack[stack.count - 1].append(.atom(tptpSlice(units, start, i)))
      }
      while stack.count > 1 {
        let partial = stack.removeLast()
        stack[stack.count - 1].append(.list(partial))
      }
      return .assert(formula: stack.first?.first ?? .undefined, nextPos: i)
    }
    if ch0 == 100 && tptpStartsWith(units, "declare-fun", j) && j + 11 < len
      && units[j + 11] <= 32
    {
      var k = j + 11
      while k < len && units[k] <= 32 { k += 1 }
      var name: String?
      if k < len && units[k] == 124 {
        let close = tptpIndexOfUnit(units, 124, k + 1)
        if close != -1 {
          name = tptpSlice(units, k, close + 1)
          k = close + 1
        }
      } else if k < len && units[k] != 40 {
        let start = k
        k += 1
        while k < len {
          let ch = units[k]
          if ch <= 32 || ch == 40 || ch == 41 || ch == 124 { break }
          k += 1
        }
        name = tptpSlice(units, start, k)
      }
      while k < len && units[k] <= 32 { k += 1 }
      if k < len && units[k] == 40 {
        k = skipBalanced(units, k + 1)
        while k < len && units[k] <= 32 { k += 1 }
        if let name, tptpStartsWith(units, "Bool", k),
          k + 4 >= len || units[k + 4] <= 32 || units[k + 4] == 41
        {
          translation.predicates.insert(name)
        }
      }
      i = skipBalanced(units, k)
      continue
    }
    i = skipBalanced(units, i + 1)
  }
}

private func getSymbol(_ expression: SExpression) throws -> String {
  if case .atom(let name) = expression { return name }
  throw TlaUnsupportedError("an indexed SMT-LIB symbol")
}

private func getItems(_ expression: SExpression) throws -> [SExpression] {
  if case .list(let items) = expression { return items }
  if case .atom(let token) = expression {
    throw TlaUnsupportedError("the SMT-LIB token \(token)")
  }
  throw TlaUnsupportedError("the SMT-LIB token undefined")
}

private func isAllWord(_ text: String) -> Bool {
  for unit in text.utf16 {
    if !((unit >= 97 && unit <= 122) || (unit >= 65 && unit <= 90)
      || (unit >= 48 && unit <= 57) || unit == 95)
    {
      return false
    }
  }
  return true
}

private func getName(_ translation: Translation, _ symbol: String) -> String {
  if let known = translation.names[symbol] { return known }
  var clean = ""
  if isAllWord(symbol) {
    clean = symbol
  } else {
    for unit in symbol.utf16 {
      let isWord =
        (unit >= 97 && unit <= 122) || (unit >= 65 && unit <= 90)
        || (unit >= 48 && unit <= 57) || unit == 95
      clean += isWord ? String(decoding: [unit], as: UTF16.self) : "_"
    }
  }
  let name = "f\(translation.names.count)_\(clean)"
  translation.names[symbol] = name
  return name
}

private func applyName(_ name: String, _ args: [String]) -> String {
  args.isEmpty ? name : "\(name)(\(args.joined(separator: ",")))"
}

private func joinFormulas(_ formulas: [String], _ op: String) -> String {
  if formulas.isEmpty { return op == "&" ? "$true" : "$false" }
  if formulas.count == 1 { return formulas[0] }
  return "(\(formulas.joined(separator: " \(op) ")))"
}

private func quantify(_ variables: [String], _ body: String, _ quantifier: String = "!") -> String {
  variables.isEmpty ? body : "(\(quantifier) [\(variables.joined(separator: ","))] : \(body))"
}

private func bindLet(_ bindingsExpr: SExpression, _ scope: SmtTptpScope) throws -> SmtTptpScope {
  let outerSnapshot = SmtTptpScope(scope.bindings)
  var inner = scope.bindings
  let bindings = try getItems(bindingsExpr)
  for binding in bindings {
    let items = try getItems(binding)
    let symbol = try getSymbol(getItem(items, 0))
    inner[symbol] = .value(expression: getItem(items, 1), scope: outerSnapshot)
  }
  return SmtTptpScope(inner)
}

private func isFormula(
  _ expression: SExpression, _ translation: Translation, _ scope: SmtTptpScope
) throws -> Bool {
  if case .undefined = expression {
    throw TlaError("Cannot read properties of undefined (reading '0')")
  }
  let isAtom: Bool
  let head: String
  if case .atom(let name) = expression {
    isAtom = true
    head = name
  } else {
    isAtom = false
    let items = try getItems(expression)
    head = try getSymbol(getItem(items, 0))
  }
  if scope.count > 0, let bound = scope[head], case .value(let inner, let innerScope) = bound {
    return try isFormula(inner, translation, innerScope)
  }
  if !isAtom {
    let items = try getItems(expression)
    if head == "ite" { return try isFormula(getItem(items, 2), translation, scope) }
    if head == "let" {
      return try isFormula(getItem(items, 2), translation, try bindLet(getItem(items, 1), scope))
    }
    if head == "!" { return try isFormula(getItem(items, 1), translation, scope) }
  }
  return connectives.contains(head) || head == "forall" || head == "exists"
    || translation.predicates.contains(head)
}

private func getFreeVariables(_ text: String) -> [String] {
  let units = Array(text.utf16)
  var bound = Set<String>()
  var i = 0
  while i + 2 < units.count {
    if (units[i] == 33 || units[i] == 63) && units[i + 1] == 32 && units[i + 2] == 91,
      let end = units[(i + 3)...].firstIndex(of: 93)
    {
      var start = i + 3
      for j in start..<end where units[j] == 44 {
        bound.insert(tptpSlice(units, start, j))
        start = j + 1
      }
      bound.insert(tptpSlice(units, start, end))
      i = end + 1
    } else {
      i += 1
    }
  }
  func isWord(_ unit: UInt16) -> Bool {
    (unit >= 97 && unit <= 122) || (unit >= 65 && unit <= 90) || (unit >= 48 && unit <= 57)
      || unit == 95
  }
  let found = OrderedSet<String>()
  i = 0
  while i + 1 < units.count {
    if units[i] == 88 && (i == 0 || !isWord(units[i - 1])) {
      var end = i + 1
      while end < units.count && units[end] >= 48 && units[end] <= 57 { end += 1 }
      if end > i + 1 && (end == units.count || !isWord(units[end])) {
        found.add(tptpSlice(units, i, end))
        i = end
        continue
      }
    }
    i += 1
  }
  return found.filter { !bound.contains($0) }
}

private func defineConditional(
  _ translation: Translation, _ condition: String, _ consequent: String,
  _ alternative: String
) -> String {
  func getBody(_ value: String) -> String {
    "((\(condition) => (\(value) = \(consequent))) & ((~ \(condition)) => (\(value) = \(alternative))))"
  }
  let key = getBody("")
  if let known = translation.definitions.get(key) { return known.value }
  let variables = getFreeVariables(key)
  let value = applyName("d\(translation.definitions.size)", variables)
  translation.definitions.set(
    key,
    TptpDefinition(
      value: value, axiom: quantify(variables, getBody(value))))
  return value
}

private func printTerm(
  _ expression: SExpression, _ translation: Translation, _ scope: SmtTptpScope
) throws -> String {
  if case .undefined = expression {
    throw TlaError("Cannot read properties of undefined (reading '0')")
  }
  if case .atom(let name) = expression {
    if scope.count > 0, let bound = scope[name] {
      switch bound {
      case .variable(let boundName):
        return boundName
      case .value(let inner, let innerScope):
        return try printTerm(inner, translation, innerScope)
      }
    }
    return getName(translation, name)
  }
  let items = try getItems(expression)
  let head = try getSymbol(getItem(items, 0))
  if scope.count > 0, let bound = scope[head] {
    switch bound {
    case .variable(let boundName):
      return boundName
    case .value(let inner, let innerScope):
      return try printTerm(inner, translation, innerScope)
    }
  }
  if head == "let" {
    return try printTerm(
      getItem(items, 2), translation, try bindLet(getItem(items, 1), scope))
  }
  if head == "!" { return try printTerm(getItem(items, 1), translation, scope) }
  if head == "ite" {
    return defineConditional(
      translation, try printFormula(getItem(items, 1), translation, scope),
      try printTerm(getItem(items, 2), translation, scope),
      try printTerm(getItem(items, 3), translation, scope))
  }
  if head == castBool {
    let condition = try printFormula(getItem(items, 1), translation, scope)
    if condition == "$true" { return "true_value" }
    if condition == "$false" { return "false_value" }
    return defineConditional(translation, condition, "true_value", "false_value")
  }
  let name = getName(translation, head)
  let argCount = items.count - 1
  if argCount == 0 { return name }
  if argCount == 1 { return "\(name)(\(try printTerm(getItem(items, 1), translation, scope)))" }
  if argCount == 2 {
    let a0 = try printTerm(getItem(items, 1), translation, scope)
    let a1 = try printTerm(getItem(items, 2), translation, scope)
    return "\(name)(\(a0),\(a1))"
  }
  var printedArgs: [String] = []
  printedArgs.reserveCapacity(argCount)
  for i in 0..<argCount {
    printedArgs.append(try printTerm(items[i + 1], translation, scope))
  }
  return "\(name)(\(printedArgs.joined(separator: ",")))"
}

private func printQuantifier(
  _ quantifier: String, _ bindersExpr: SExpression, _ bodyExpr: SExpression,
  _ translation: Translation, _ scope: SmtTptpScope
) throws -> String {
  let binders = try getItems(bindersExpr)
  let undoStart = translation.undoKeys.count
  var variables: [String] = []
  var boolNames: [String] = []
  for binder in binders {
    let binderItems = try getItems(binder)
    let name = try getSymbol(getItem(binderItems, 0))
    let sort = try getSymbol(getItem(binderItems, 1))
    if sort == "Bool" {
      boolNames.append(name)
      continue
    }
    if sort != "Idv" { throw TlaUnsupportedError("the SMT-LIB sort \(sort)") }
    let varIdx = translation.variableCount
    translation.variableCount += 1
    let bindingName = "X\(varIdx)"
    let binding = SmtTptpBinding.variable(name: bindingName)
    variables.append(bindingName)
    translation.undoKeys.append(name)
    translation.undoPrev.append(scope[name])
    scope[name] = binding
  }
  let qSym = quantifier == "forall" ? "!" : "?"
  let body: String
  if !boolNames.isEmpty {
    var bodies: [String] = []
    func expandBools(_ index: Int) throws {
      if index == boolNames.count {
        bodies.append(try printFormula(bodyExpr, translation, scope))
        return
      }
      let name = boolNames[index]
      let previous = scope[name]
      scope[name] = trueBinding
      try expandBools(index + 1)
      scope[name] = falseBinding
      try expandBools(index + 1)
      if let previous {
        scope[name] = previous
      } else {
        scope.remove(name)
      }
    }
    try expandBools(0)
    body = joinFormulas(bodies, quantifier == "forall" ? "&" : "|")
  } else {
    body = try printFormula(bodyExpr, translation, scope)
  }
  if translation.undoKeys.count > undoStart {
    for u in stride(from: translation.undoKeys.count - 1, through: undoStart, by: -1) {
      if let previous = translation.undoPrev[u] {
        scope[translation.undoKeys[u]] = previous
      } else {
        scope.remove(translation.undoKeys[u])
      }
    }
  }
  translation.undoKeys.removeLast(translation.undoKeys.count - undoStart)
  translation.undoPrev.removeLast(translation.undoPrev.count - undoStart)
  return quantify(variables, body, qSym)
}

private func printRelation(
  _ expression: [SExpression], _ translation: Translation, _ scope: SmtTptpScope
) throws -> (operator: String, sides: [String]) {
  let count = expression.count - 1
  var sides: [String] = []
  sides.reserveCapacity(count)
  if try isFormula(getItem(expression, 1), translation, scope) {
    for i in 0..<count {
      sides.append(try printFormula(expression[i + 1], translation, scope))
    }
    return ("<=>", sides)
  }
  for i in 0..<count {
    sides.append(try printTerm(expression[i + 1], translation, scope))
  }
  return ("=", sides)
}

private func printFormula(
  _ expression: SExpression, _ translation: Translation, _ scope: SmtTptpScope
) throws -> String {
  if case .undefined = expression {
    throw TlaError("Cannot read properties of undefined (reading '0')")
  }
  if case .atom(let name) = expression {
    if scope.count > 0, let bound = scope[name], case .value(let inner, let innerScope) = bound {
      return try printFormula(inner, translation, innerScope)
    }
    if name == "true" { return "$true" }
    if name == "false" { return "$false" }
    if !translation.predicates.contains(name) {
      throw TlaUnsupportedError("the SMT-LIB formula \(name)")
    }
    return getName(translation, name)
  }
  let items = try getItems(expression)
  let head = try getSymbol(getItem(items, 0))
  if scope.count > 0, let bound = scope[head], case .value(let inner, let innerScope) = bound {
    return try printFormula(inner, translation, innerScope)
  }
  switch head {
  case "true":
    return "$true"
  case "false":
    return "$false"
  case "!":
    return try printFormula(getItem(items, 1), translation, scope)
  case "let":
    return try printFormula(getItem(items, 2), translation, try bindLet(getItem(items, 1), scope))
  case "not":
    return "(~ \(try printFormula(getItem(items, 1), translation, scope)))"
  case "and", "or":
    let count = items.count - 1
    let op = head == "and" ? "&" : "|"
    if count == 2 {
      let a = try printFormula(getItem(items, 1), translation, scope)
      let b = try printFormula(getItem(items, 2), translation, scope)
      return "(\(a) \(op) \(b))"
    }
    if count == 1 { return try printFormula(getItem(items, 1), translation, scope) }
    if count == 0 { return head == "and" ? "$true" : "$false" }
    var formulas: [String] = []
    formulas.reserveCapacity(count)
    for i in 0..<count {
      formulas.append(try printFormula(items[i + 1], translation, scope))
    }
    return "(\(formulas.joined(separator: " \(op) ")))"
  case "=>":
    let count = items.count - 1
    if count == 2 {
      let a = try printFormula(getItem(items, 1), translation, scope)
      let b = try printFormula(getItem(items, 2), translation, scope)
      return "(\(a) => \(b))"
    }
    var formulas: [String] = []
    formulas.reserveCapacity(count)
    for i in 0..<count {
      formulas.append(try printFormula(items[i + 1], translation, scope))
    }
    if formulas.isEmpty { return "undefined" }
    var acc = formulas[count - 1]
    var i = count - 2
    while i >= 0 {
      acc = "(\(formulas[i]) => \(acc))"
      i -= 1
    }
    return acc
  case "ite":
    let condition = try printFormula(getItem(items, 1), translation, scope)
    let consequent = try printFormula(getItem(items, 2), translation, scope)
    let alternative = try printFormula(getItem(items, 3), translation, scope)
    return "((\(condition) => \(consequent)) & ((~ \(condition)) => \(alternative)))"
  case "=":
    if items.count == 3 {
      if try isFormula(getItem(items, 1), translation, scope) {
        let a = try printFormula(getItem(items, 1), translation, scope)
        let b = try printFormula(getItem(items, 2), translation, scope)
        return "(\(a) <=> \(b))"
      }
      let a = try printTerm(getItem(items, 1), translation, scope)
      let b = try printTerm(getItem(items, 2), translation, scope)
      return "(\(a) = \(b))"
    }
    let relation = try printRelation(items, translation, scope)
    let sides = relation.sides
    var pairs: [String] = []
    if sides.count > 1 {
      for i in 1..<sides.count {
        pairs.append("(\(sides[i - 1]) \(relation.operator) \(sides[i]))")
      }
    }
    return joinFormulas(pairs, "&")
  case "distinct":
    if items.count == 3 {
      if try isFormula(getItem(items, 1), translation, scope) {
        let a = try printFormula(getItem(items, 1), translation, scope)
        let b = try printFormula(getItem(items, 2), translation, scope)
        return "(~ (\(a) <=> \(b)))"
      }
      let a = try printTerm(getItem(items, 1), translation, scope)
      let b = try printTerm(getItem(items, 2), translation, scope)
      return "(~ (\(a) = \(b)))"
    }
    let relation = try printRelation(items, translation, scope)
    let sides = relation.sides
    var pairs: [String] = []
    for i in 0..<sides.count {
      var j = i + 1
      while j < sides.count {
        pairs.append("(~ (\(sides[i]) \(relation.operator) \(sides[j])))")
        j += 1
      }
    }
    return joinFormulas(pairs, "&")
  case "forall", "exists":
    return try printQuantifier(head, getItem(items, 1), getItem(items, 2), translation, scope)
  default:
    if !translation.predicates.contains(head) {
      throw TlaUnsupportedError("the SMT-LIB formula \(head)")
    }
    let name = getName(translation, head)
    let argCount = items.count - 1
    if argCount == 0 { return name }
    if argCount == 1 { return "\(name)(\(try printTerm(getItem(items, 1), translation, scope)))" }
    if argCount == 2 {
      let a0 = try printTerm(getItem(items, 1), translation, scope)
      let a1 = try printTerm(getItem(items, 2), translation, scope)
      return "\(name)(\(a0),\(a1))"
    }
    var printedArgs: [String] = []
    printedArgs.reserveCapacity(argCount)
    for i in 0..<argCount {
      printedArgs.append(try printTerm(items[i + 1], translation, scope))
    }
    return "\(name)(\(printedArgs.joined(separator: ",")))"
  }
}

func convertToTptp(_ script: String) throws -> String {
  let translation = Translation()
  let scope = SmtTptpScope()
  var axioms: [String] = []
  var goal: String?
  let units = tptpUnits(script)
  var pos = 0
  while true {
    let next = readNextCommand(units, pos, translation)
    switch next {
    case .done:
      break
    case .assert(let formula, let nextPos):
      pos = nextPos
      if case .list(let items) = formula, items.count > 3,
        getItem(items, 0) == .atom("!"), getItem(items, 3) == .atom("|Goal|")
      {
        let notItems = try getItems(getItem(items, 1))
        goal = try printFormula(getItem(notItems, 1), translation, scope)
      } else {
        axioms.append(try printFormula(formula, translation, scope))
      }
    }
    if case .done = next { break }
  }
  var parts: [String] = []
  var index = 0
  for axiom in axioms {
    parts.append("fof(hypothesis_\(index), axiom, \(axiom)).\n")
    index += 1
  }
  for (_, definition) in translation.definitions.entries {
    parts.append("fof(hypothesis_\(index), axiom, \(definition.axiom)).\n")
    index += 1
  }
  parts.append("fof(goal, conjecture, \(goal ?? "$false")).\n")
  return parts.joined()
}
