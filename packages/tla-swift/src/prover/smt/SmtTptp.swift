import Foundation

final class SmtTptpScope {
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

indirect enum SmtTptpBinding {
  case variable(name: String)
  case value(expression: SmtSexp, scope: SmtTptpScope)
}

private struct SmtTptpDefinition {
  var value: String
  var axiom: String
}

private final class SmtTptpTranslation {
  var names: [String: String] = [:]
  var predicates = Set<String>()
  var definitions: [String: SmtTptpDefinition] = [:]
  var definitionOrder: [String] = []
  var variableCount = 0
  var undoKeys: [String] = []
  var undoPrev: [SmtTptpBinding?] = []
}

private let CONNECTIVES: Set<String> = [
  "true", "false", "not", "and", "or", "=>", "=", "distinct",
]

private let VAR_BINDINGS: [SmtTptpBinding] = (0..<256).map { .variable(name: "X\($0)") }
private let EMPTY_SCOPE = SmtTptpScope()
private let TRUE_BINDING: SmtTptpBinding = .value(expression: .atom("true"), scope: EMPTY_SCOPE)
private let FALSE_BINDING: SmtTptpBinding = .value(expression: .atom("false"), scope: EMPTY_SCOPE)

private func tptpUnits(_ text: String) -> [UInt16] { Array(text.utf16) }
private func tptpSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  if start >= end || start < 0 || start >= units.count { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}
private func tptpIndexOfUnit(_ units: [UInt16], _ value: UInt16, from start: Int) -> Int {
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i < units.count {
    if units[i] == value { return i }
    i += 1
  }
  return -1
}
private func tptpStartsWith(_ units: [UInt16], _ text: String, at start: Int) -> Bool {
  let target = Array(text.utf16)
  if start < 0 || start + target.count > units.count { return false }
  return Array(units[start..<(start + target.count)]) == target
}
private func tptpIndexOfString(_ units: [UInt16], _ text: String, from start: Int) -> Int {
  let target = Array(text.utf16)
  if target.isEmpty { return start }
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i + target.count <= units.count {
    if Array(units[i..<(i + target.count)]) == target { return i }
    i += 1
  }
  return -1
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
      let close = tptpIndexOfUnit(units, 124, from: i + 1)
      i = close != -1 ? close + 1 : i + 1
    } else if c == 59 {
      let nl = tptpIndexOfUnit(units, 10, from: i + 1)
      i = nl == -1 ? units.count : nl + 1
    } else {
      i += 1
    }
  }
  return i
}

private enum SmtTptpNext {
  case assertFormula(SmtSexp, Int)
  case done
}

private func readNextCommand(
  _ units: [UInt16], _ startPos: Int, _ translation: SmtTptpTranslation
) throws -> SmtTptpNext {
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
        let nl = tptpIndexOfUnit(units, 10, from: i + 1)
        i = nl == -1 ? len : nl + 1
        continue
      }
      break
    }
    if i >= len { return .done }
    let first = units[i]
    if first != 40 {
      if first == 124 {
        let close = tptpIndexOfUnit(units, 124, from: i + 1)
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
    if ch0 == 97 && tptpStartsWith(units, "assert", at: j) && j + 6 < len
      && (units[j + 6] <= 32 || units[j + 6] == 40)
    {
      var stack: [[SmtSexp]] = [[]]
      i = j + 6
      while i < len && !stack.isEmpty {
        let c = units[i]
        if c <= 32 {
          i += 1
          continue
        }
        if c == 59 {
          let nl = tptpIndexOfUnit(units, 10, from: i + 1)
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
            let formula: SmtSexp = done.first ?? .list([])
            return .assertFormula(formula, i + 1)
          }
          stack[stack.count - 1].append(.list(done))
          i += 1
          continue
        }
        if c == 124 {
          let close = tptpIndexOfUnit(units, 124, from: i + 1)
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
      let formula: SmtSexp = stack.first?.first ?? .list([])
      return .assertFormula(formula, i)
    }
    if ch0 == 100 && tptpStartsWith(units, "declare-fun", at: j) && j + 11 < len
      && units[j + 11] <= 32
    {
      var k = j + 11
      while k < len && units[k] <= 32 { k += 1 }
      var name: String?
      if k < len && units[k] == 124 {
        let close = tptpIndexOfUnit(units, 124, from: k + 1)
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
        if let name, tptpStartsWith(units, "Bool", at: k),
          (k + 4 >= len || units[k + 4] <= 32 || units[k + 4] == 41)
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

private func getSymbol(_ expression: SmtSexp) throws -> String {
  if case .atom(let name) = expression { return name }
  throw TlaUnsupportedError("an indexed SMT-LIB symbol")
}

private func getItems(_ expression: SmtSexp) throws -> [SmtSexp] {
  if case .list(let items) = expression { return items }
  if case .atom(let token) = expression {
    throw TlaUnsupportedError("the SMT-LIB token \(token)")
  }
  throw TlaUnsupportedError("the SMT-LIB token")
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

private func getName(_ translation: SmtTptpTranslation, _ symbol: String) -> String {
  if let known = translation.names[symbol] { return known }
  var clean = ""
  if isAllWord(symbol) {
    clean = symbol
  } else {
    for unit in symbol.utf16 {
      let isWord = (unit >= 97 && unit <= 122) || (unit >= 65 && unit <= 90)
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

private func bindLet(_ bindingsExpr: SmtSexp, _ scope: SmtTptpScope) throws -> SmtTptpScope {
  let outerSnapshot = SmtTptpScope(scope.bindings)
  var inner = scope.bindings
  let bindings = try getItems(bindingsExpr)
  for binding in bindings {
    let items = try getItems(binding)
    let symbol = try getSymbol(items[0])
    inner[symbol] = .value(expression: items[1], scope: outerSnapshot)
  }
  return SmtTptpScope(inner)
}

private func isFormula(
  _ expression: SmtSexp, _ translation: SmtTptpTranslation, _ scope: SmtTptpScope
) throws -> Bool {
  let isAtom: Bool
  let head: String
  if case .atom(let name) = expression {
    isAtom = true
    head = name
  } else {
    isAtom = false
    let items = try getItems(expression)
    head = try getSymbol(items[0])
  }
  if scope.count > 0, let bound = scope[head], case .value(let inner, let innerScope) = bound {
    return try isFormula(inner, translation, innerScope)
  }
  if !isAtom {
    let items = try getItems(expression)
    if head == "ite" { return try isFormula(items[2], translation, scope) }
    if head == "let" {
      return try isFormula(items[2], translation, try bindLet(items[1], scope))
    }
    if head == "!" { return try isFormula(items[1], translation, scope) }
  }
  return CONNECTIVES.contains(head) || head == "forall" || head == "exists"
    || translation.predicates.contains(head)
}

private func getFreeVariables(_ text: String) -> [String] {
  guard let binderRegex = try? NSRegularExpression(pattern: "[!?] \\[([^\\]]*)\\]"),
        let variableRegex = try? NSRegularExpression(pattern: "\\bX\\d+\\b") else { return [] }
  let ns = text as NSString
  var bound = Set<String>()
  for match in binderRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
    let list = ns.substring(with: match.range(at: 1))
    for part in list.split(separator: ",", omittingEmptySubsequences: false) {
      bound.insert(String(part))
    }
  }
  var seen = Set<String>()
  var result: [String] = []
  for match in variableRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
    let token = ns.substring(with: match.range)
    if !bound.contains(token) && !seen.contains(token) {
      seen.insert(token)
      result.append(token)
    }
  }
  return result
}

private func defineConditional(
  _ translation: SmtTptpTranslation, _ condition: String, _ consequent: String,
  _ alternative: String
) -> String {
  func getBody(_ value: String) -> String {
    "((\(condition) => (\(value) = \(consequent))) & ((~ \(condition)) => (\(value) = \(alternative))))"
  }
  let key = getBody("")
  if let known = translation.definitions[key] { return known.value }
  let variables = getFreeVariables(key)
  let value = applyName("d\(translation.definitions.count)", variables)
  translation.definitions[key] = SmtTptpDefinition(
    value: value, axiom: quantify(variables, getBody(value)))
  translation.definitionOrder.append(key)
  return value
}

private func printTerm(
  _ expression: SmtSexp, _ translation: SmtTptpTranslation, _ scope: SmtTptpScope
) throws -> String {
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
  let head = try getSymbol(items[0])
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
      items[2], translation, try bindLet(items[1], scope))
  }
  if head == "!" { return try printTerm(items[1], translation, scope) }
  if head == "ite" {
    return defineConditional(
      translation, try printFormula(items[1], translation, scope),
      try printTerm(items[2], translation, scope),
      try printTerm(items[3], translation, scope))
  }
  if head == CAST_BOOL {
    let condition = try printFormula(items[1], translation, scope)
    if condition == "$true" { return "true_value" }
    if condition == "$false" { return "false_value" }
    return defineConditional(translation, condition, "true_value", "false_value")
  }
  let name = getName(translation, head)
  let argCount = items.count - 1
  if argCount == 0 { return name }
  if argCount == 1 { return "\(name)(\(try printTerm(items[1], translation, scope)))" }
  if argCount == 2 {
    let a0 = try printTerm(items[1], translation, scope)
    let a1 = try printTerm(items[2], translation, scope)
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
  _ quantifier: String, _ bindersExpr: SmtSexp, _ bodyExpr: SmtSexp,
  _ translation: SmtTptpTranslation, _ scope: SmtTptpScope
) throws -> String {
  let binders = try getItems(bindersExpr)
  let undoStart = translation.undoKeys.count
  var v0: String?
  var v1: String?
  var variables: [String]?
  var varCount = 0
  var boolNames: [String]?
  for binder in binders {
    let binderItems = try getItems(binder)
    let name = try getSymbol(binderItems[0])
    let sort = try getSymbol(binderItems[1])
    if sort == "Bool" {
      if boolNames == nil {
        boolNames = [name]
      } else {
        boolNames!.append(name)
      }
      continue
    }
    if sort != "Idv" { throw TlaUnsupportedError("the SMT-LIB sort \(sort)") }
    let varIdx = translation.variableCount
    translation.variableCount += 1
    let binding: SmtTptpBinding = varIdx < VAR_BINDINGS.count
      ? VAR_BINDINGS[varIdx] : .variable(name: "X\(varIdx)")
    guard case .variable(let bindingName) = binding else { continue }
    if varCount == 0 {
      v0 = bindingName
    } else if varCount == 1 {
      v1 = bindingName
    } else {
      if variables == nil { variables = [v0!, v1!] }
      variables!.append(bindingName)
    }
    varCount += 1
    translation.undoKeys.append(name)
    translation.undoPrev.append(scope[name])
    scope[name] = binding
  }
  let qSym = quantifier == "forall" ? "!" : "?"
  let body: String
  if let boolNames {
    var bodies: [String] = []
    func expandBools(_ index: Int) throws {
      if index == boolNames.count {
        bodies.append(try printFormula(bodyExpr, translation, scope))
        return
      }
      let name = boolNames[index]
      let previous = scope[name]
      scope[name] = TRUE_BINDING
      try expandBools(index + 1)
      scope[name] = FALSE_BINDING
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
  if varCount == 0 { return body }
  if varCount == 1 { return "(\(qSym) [\(v0!)] : \(body))" }
  if varCount == 2 { return "(\(qSym) [\(v0!),\(v1!)] : \(body))" }
  return "(\(qSym) [\(variables!.joined(separator: ","))] : \(body))"
}

private func printRelation(
  _ expression: [SmtSexp], _ translation: SmtTptpTranslation, _ scope: SmtTptpScope
) throws -> (operator: String, sides: [String]) {
  let count = expression.count - 1
  var sides: [String] = []
  sides.reserveCapacity(count)
  if try isFormula(expression[1], translation, scope) {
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
  _ expression: SmtSexp, _ translation: SmtTptpTranslation, _ scope: SmtTptpScope
) throws -> String {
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
  let head = try getSymbol(items[0])
  if scope.count > 0, let bound = scope[head], case .value(let inner, let innerScope) = bound {
    return try printFormula(inner, translation, innerScope)
  }
  switch head {
  case "true":
    return "$true"
  case "false":
    return "$false"
  case "!":
    return try printFormula(items[1], translation, scope)
  case "let":
    return try printFormula(items[2], translation, try bindLet(items[1], scope))
  case "not":
    return "(~ \(try printFormula(items[1], translation, scope)))"
  case "and", "or":
    let count = items.count - 1
    let op = head == "and" ? "&" : "|"
    if count == 2 {
      let a = try printFormula(items[1], translation, scope)
      let b = try printFormula(items[2], translation, scope)
      return "(\(a) \(op) \(b))"
    }
    if count == 1 { return try printFormula(items[1], translation, scope) }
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
      let a = try printFormula(items[1], translation, scope)
      let b = try printFormula(items[2], translation, scope)
      return "(\(a) => \(b))"
    }
    var formulas: [String] = []
    formulas.reserveCapacity(count)
    for i in 0..<count {
      formulas.append(try printFormula(items[i + 1], translation, scope))
    }
    if formulas.isEmpty { return "$false" }
    var acc = formulas[count - 1]
    var i = count - 2
    while i >= 0 {
      acc = "(\(formulas[i]) => \(acc))"
      i -= 1
    }
    return acc
  case "ite":
    let condition = try printFormula(items[1], translation, scope)
    let consequent = try printFormula(items[2], translation, scope)
    let alternative = try printFormula(items[3], translation, scope)
    return "((\(condition) => \(consequent)) & ((~ \(condition)) => \(alternative)))"
  case "=":
    if items.count == 3 {
      if try isFormula(items[1], translation, scope) {
        let a = try printFormula(items[1], translation, scope)
        let b = try printFormula(items[2], translation, scope)
        return "(\(a) <=> \(b))"
      }
      let a = try printTerm(items[1], translation, scope)
      let b = try printTerm(items[2], translation, scope)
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
      if try isFormula(items[1], translation, scope) {
        let a = try printFormula(items[1], translation, scope)
        let b = try printFormula(items[2], translation, scope)
        return "(~ (\(a) <=> \(b)))"
      }
      let a = try printTerm(items[1], translation, scope)
      let b = try printTerm(items[2], translation, scope)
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
    return try printQuantifier(head, items[1], items[2], translation, scope)
  default:
    if !translation.predicates.contains(head) {
      throw TlaUnsupportedError("the SMT-LIB formula \(head)")
    }
    let name = getName(translation, head)
    let argCount = items.count - 1
    if argCount == 0 { return name }
    if argCount == 1 { return "\(name)(\(try printTerm(items[1], translation, scope)))" }
    if argCount == 2 {
      let a0 = try printTerm(items[1], translation, scope)
      let a1 = try printTerm(items[2], translation, scope)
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
  let translation = SmtTptpTranslation()
  let scope = SmtTptpScope()
  var axioms: [String] = []
  var goal: String?
  let units = tptpUnits(script)
  var pos = 0
  while true {
    let next = try readNextCommand(units, pos, translation)
    switch next {
    case .done:
      break
    case .assertFormula(let formula, let nextPos):
      pos = nextPos
      if case .list(let items) = formula, items.count > 3,
        items[0] == .atom("!"), items[3] == .atom("|Goal|")
      {
        let notItems = try getItems(items[1])
        goal = try printFormula(notItems[1], translation, scope)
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
  for key in translation.definitionOrder {
    if let definition = translation.definitions[key] {
      parts.append("fof(hypothesis_\(index), axiom, \(definition.axiom)).\n")
      index += 1
    }
  }
  parts.append("fof(goal, conjecture, \(goal ?? "$false")).\n")
  return parts.joined()
}
