import Foundation

final class SourceASTLocation {
  var line: Int
  var column: Int
  var range: SourceASTRange?
  init(line: Int, column: Int, range: SourceASTRange? = nil) {
    self.line = line
    self.column = column
    self.range = range
  }
}

final class SourceASTRange {
  var module: String
  var start: SourceASTLocation
  var end: SourceASTLocation
  init(module: String, start: SourceASTLocation, end: SourceASTLocation) {
    self.module = module
    self.start = start
    self.end = end
  }
}

final class SourceASTExpression {
  enum Kind {
    case number(value: Double, text: String?)
    case decimal(text: String)
    case string(String)
    case identifier(String)
    case apply(operator: String, args: [SourceASTExpression], argumentCounts: [Int]?)
    case operatorReference(String)
    case lambda(params: [String], body: SourceASTExpression)
    case junction(isAnd: Bool, operands: [SourceASTExpression], isBulleted: Bool)
    case prime(SourceASTExpression)
    case unchanged(SourceASTExpression)
    case enabled(SourceASTExpression)
    case ifExpr(condition: SourceASTExpression, consequent: SourceASTExpression, alternative: SourceASTExpression)
    case caseExpr(arms: [(condition: SourceASTExpression, body: SourceASTExpression)], other: SourceASTExpression?)
    case letExpr(definitions: [SourceASTDefinition], instances: [SourceASTDefinition], body: SourceASTExpression)
    case quantifier(isForall: Bool, bounds: [SourceASTBound], body: SourceASTExpression)
    case unboundedQuantifier(
      isForall: Bool, names: [String], isTemporal: Bool, body: SourceASTExpression)
    case choose(pattern: SourceASTBoundPattern, set: SourceASTExpression?, body: SourceASTExpression)
    case setEnumeration([SourceASTExpression])
    case setFilter(bound: SourceASTBound, predicate: SourceASTExpression)
    case setMap(expression: SourceASTExpression, bounds: [SourceASTBound])
    case tuple([SourceASTExpression])
    case functionConstruction(bounds: [SourceASTBound], body: SourceASTExpression)
    case functionSet(domain: SourceASTExpression, range: SourceASTExpression)
    case record(isSet: Bool, fields: [(name: String, value: SourceASTExpression)])
    case except(function: SourceASTExpression, updates: [SourceASTExceptUpdate])
    case exceptAt
    case enabledVariable
    case functionApplication(function: SourceASTExpression, args: [SourceASTExpression])
    case bracket
    case fieldAccess(record: SourceASTExpression, field: String)
    case product([SourceASTExpression])
    case always(SourceASTExpression)
    case eventually(SourceASTExpression)
    case boxAction(action: SourceASTExpression, subscript: SourceASTExpression)
    case angleAction(action: SourceASTExpression, subscript: SourceASTExpression)
    case fairness(isWeak: Bool, subscript: SourceASTExpression, action: SourceASTExpression)
    case label(name: String, params: [String], head: SourceASTRange?, body: SourceASTExpression)
    case selection(SourceASTExpression)
    case subexpression(selectors: [SourceASTSelector])
  }

  var kind: Kind
  var location: SourceASTLocation
  init(_ kind: Kind, location: SourceASTLocation) {
    self.kind = kind
    self.location = location
  }
}

enum SourceASTSelector {
  case name(name: String, args: [SourceASTExpression])
  case operand(String)
  case bound(args: [SourceASTExpression])
  case at
  case colon
}

struct SourceASTBoundPattern {
  var isTuple: Bool
  var name: String
  var names: [String]
  var ranges: [SourceASTRange]?
}

struct SourceASTBound {
  var pattern: SourceASTBoundPattern
  var set: SourceASTExpression
}

struct SourceASTOperatorParam {
  var name: String
  var arity: Int
  var location: SourceASTLocation?
}

struct SourceASTExceptUpdate {
  var path: [SourceASTExceptPoint]
  var value: SourceASTExpression
}

enum SourceASTExceptPoint {
  case field(String)
  case index(args: [SourceASTExpression])
}

final class SourceASTDefinition {
  enum Kind {
    case `operator`(params: [SourceASTOperatorParam], body: SourceASTExpression)
    case function(bounds: [SourceASTBound], body: SourceASTExpression)
    case instance(SourceASTInstance)
  }

  var name: String?
  var kind: Kind
  var location: SourceASTLocation
  var isLocal: Bool
  var params: [SourceASTOperatorParam] {
    if case .operator(let params, _) = kind { return params }
    return []
  }
  var body: SourceASTExpression {
    switch kind {
    case .operator(_, let body), .function(_, let body): return body
    case .instance: return SourceASTExpression(.identifier(""), location: location)
    }
  }

  init(
    name: String?, kind: Kind, location: SourceASTLocation, isLocal: Bool = false
  ) {
    self.name = name
    self.kind = kind
    self.location = location
    self.isLocal = isLocal
  }
}

final class SourceASTInstance {
  var name: String?
  var module: String
  var params: [SourceASTOperatorParam]
  var substitutions: [(name: String, nameRange: SourceASTRange, expression: SourceASTExpression)]
  var definitionRange: SourceASTRange?
  var instanceRange: SourceASTRange
  var location: SourceASTLocation
  var isLocal: Bool

  init(
    name: String?, module: String, params: [SourceASTOperatorParam],
    substitutions: [(name: String, nameRange: SourceASTRange, expression: SourceASTExpression)],
    definitionRange: SourceASTRange?, instanceRange: SourceASTRange, location: SourceASTLocation,
    isLocal: Bool
  ) {
    self.name = name
    self.module = module
    self.params = params
    self.substitutions = substitutions
    self.definitionRange = definitionRange
    self.instanceRange = instanceRange
    self.location = location
    self.isLocal = isLocal
  }
}

final class SourceASTNewSymbol {
  var name: String
  var arity: Int
  var isVariable: Bool
  var level: ObligationLevel
  var set: SourceASTExpression?
  var location: SourceASTLocation

  init(
    name: String, arity: Int, isVariable: Bool, level: ObligationLevel,
    set: SourceASTExpression?, location: SourceASTLocation
  ) {
    self.name = name
    self.arity = arity
    self.isVariable = isVariable
    self.level = level
    self.set = set
    self.location = location
  }
}

final class SourceASTAssumeProve {
  var label: (name: String, location: SourceASTLocation)?
  var assumptions: [SourceASTAssumption]
  var conclusion: SourceASTExpression
  var location: SourceASTLocation

  init(
    label: (name: String, location: SourceASTLocation)?, assumptions: [SourceASTAssumption],
    conclusion: SourceASTExpression, location: SourceASTLocation
  ) {
    self.label = label
    self.assumptions = assumptions
    self.conclusion = conclusion
    self.location = location
  }
}

enum SourceASTAssumption {
  case newSymbol(SourceASTNewSymbol)
  case expression(SourceASTExpression)
  case assumeProve(SourceASTAssumeProve)
}

enum SourceASTFact {
  case expression(SourceASTExpression)
  case moduleFact(String)
}

final class SourceASTStepBody {
  enum Kind {
    case use(isOnly: Bool, use: SourceASTUseOrHide)
    case hide(SourceASTUseOrHide)
    case instance
    case define([SourceASTDefinition])
    case have(SourceASTExpression)
    case take(names: [String], bounds: [SourceASTBound])
    case witness([SourceASTExpression])
    case pick(names: [String], bounds: [SourceASTBound], body: SourceASTExpression)
    case `case`(SourceASTExpression)
    case assert(statement: SourceASTStatement, isSuffices: Bool)
    case qed
  }
  var kind: Kind
  init(_ kind: Kind) { self.kind = kind }
}

final class SourceASTUseOrHide {
  var isOnly: Bool
  var facts: [SourceASTFact]
  var defs: [SourceASTFact]
  var keywordRange: SourceASTRange
  var defRanges: [SourceASTRange]
  var location: SourceASTLocation

  init(
    isOnly: Bool, facts: [SourceASTFact], defs: [SourceASTFact], keywordRange: SourceASTRange,
    defRanges: [SourceASTRange], location: SourceASTLocation
  ) {
    self.isOnly = isOnly
    self.facts = facts
    self.defs = defs
    self.keywordRange = keywordRange
    self.defRanges = defRanges
    self.location = location
  }
}

final class SourceASTStatement {
  enum Kind {
    case expression(SourceASTExpression)
    case assumeProve(SourceASTAssumeProve)
  }
  var kind: Kind
  init(_ kind: Kind) { self.kind = kind }
}

final class SourceASTProofStep {
  var token: String
  var head: SourceASTRange
  var body: SourceASTStepBody
  var proof: SourceASTProof?
  init(token: String, head: SourceASTRange, body: SourceASTStepBody, proof: SourceASTProof?) {
    self.token = token
    self.head = head
    self.body = body
    self.proof = proof
  }
}

final class SourceASTProof {
  enum Kind {
    case obvious(keyword: SourceASTRange)
    case omitted(keyword: SourceASTRange)
    case by(use: SourceASTUseOrHide)
    case steps([SourceASTProofStep])
  }
  var kind: Kind
  init(_ kind: Kind) { self.kind = kind }
}

struct SourceASTDeclaration {
  var name: String
  var arity: Int
  var location: SourceASTLocation
}

enum SourceASTModuleUnit {
  case constants([SourceASTDeclaration], SourceASTLocation)
  case recursives([SourceASTDeclaration], SourceASTLocation)
  case variables([SourceASTDeclaration], SourceASTLocation)
  case definition(SourceASTDefinition, SourceASTLocation)
  case instance(SourceASTInstance, SourceASTLocation)
  case assumption(name: String?, expression: SourceASTExpression, location: SourceASTLocation)
  case theorem(
    name: String?, statement: SourceASTStatement, proof: SourceASTProof?, location: SourceASTLocation)
  case use(SourceASTUseOrHide)
  case module(SourceASTModule)
}

final class SourceASTModule {
  var name: String
  var extendees: [String]
  var extendeeRanges: [SourceASTRange]
  var units: [SourceASTModuleUnit]
  var location: SourceASTLocation

  init(
    name: String, extendees: [String], extendeeRanges: [SourceASTRange],
    units: [SourceASTModuleUnit], location: SourceASTLocation
  ) {
    self.name = name
    self.extendees = extendees
    self.extendeeRanges = extendeeRanges
    self.units = units
    self.location = location
  }
}

private let sourceBuiltins: [String: ObligationBuiltin] = [
  "=>": .implies, "<=>": .equiv, "/\\": .conj, "\\/": .disj, "~": .neg, "=": .eq, "#": .neq,
  "SUBSET": .subset, "UNION": .union, "DOMAIN": .domain, "\\subseteq": .subseteq, "\\in": .mem,
  "\\notin": .notmem, "\\": .setminus, "\\cap": .cap, "\\cup": .cup, "'": .prime,
  "~>": .leadsto, "ENABLED": .enabled, "UNCHANGED": .unchanged, "\\cdot": .cdot,
  "-+->": .actplus, "[]": .boxTrue, "<>": .diamond, "TRUE": .true, "FALSE": .false,
  "BOOLEAN": .boolean, "STRING": .string,
]

private let stepPattern = try! NSRegularExpression(pattern: "^<(\\d+|\\*|\\+)>([A-Za-z0-9_]*)\\.*$")

func mergeLoci(_ left: Locus?, _ right: Locus?) -> Locus? {
  guard let left, let right else { return left ?? right }
  let isLeftFirst =
    left.startLine < right.startLine
    || (left.startLine == right.startLine && left.startColumn <= right.startColumn)
  let isLeftLast =
    left.endLine > right.endLine
    || (left.endLine == right.endLine && left.endColumn >= right.endColumn)
  return Locus(
    file: left.file,
    startLine: isLeftFirst ? left.startLine : right.startLine,
    startColumn: isLeftFirst ? left.startColumn : right.startColumn,
    endLine: isLeftLast ? left.endLine : right.endLine,
    endColumn: isLeftLast ? left.endColumn : right.endColumn)
}

func getCanonicalName(_ name: String) -> String {
  lookupOperator(name).name
}

private func getOperatorDefinition(_ name: String, _ body: Expr, _ location: Locus) -> Defn {
  if case .fcn = body.kind {
    return Defn(kind: .operator(name, body, true), location: location)
  }
  return Defn(kind: .operator(name, body, false), location: location)
}

private struct SourceConverter {
  let pragmas: Pragmas
  let text: String
  let lines: [String]
  let counter: Counter
  let isExpandingTuples: Bool

  init(_ pragmas: Pragmas, _ text: String, _ counter: Counter, _ isExpandingTuples: Bool) {
    self.pragmas = pragmas
    self.text = text
    self.lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    self.counter = counter
    self.isExpandingTuples = isExpandingTuples
  }

  var file: String { pragmas.file }

  func getRangeLocus(_ range: SourceASTRange) -> Locus {
    Locus(
      file: file, startLine: range.start.line, startColumn: range.start.column,
      endLine: range.end.line, endColumn: range.end.column + 1)
  }

  func getPointLocus(_ location: SourceASTLocation, _ length: Int) -> Locus {
    Locus(
      file: file, startLine: location.line, startColumn: location.column, endLine: location.line,
      endColumn: location.column + length)
  }

  func getLocus(_ location: SourceASTLocation) -> Locus {
    if let range = location.range { return getRangeLocus(range) }
    return getPointLocus(location, 1)
  }

  func convertOperator(_ canonical: String, _ location: Locus?) -> Expr {
    if let builtin = sourceBuiltins[canonical] {
      return Expr(.internal(builtin), location: location)
    }
    return Expr(.opaque(canonical), location: location)
  }

  func convertName(
    _ name: String, _ args: [Expr], _ location: Locus, _ argumentCounts: [Int]? = nil
  ) -> Expr {
    if name.hasPrefix("<") && !name.contains("!") {
      let op = Expr(.opaque(name), location: location)
      return Expr(.bang(op, []), location: location)
    }
    if args.isEmpty, let builtin = sourceBuiltins[name] {
      return Expr(.internal(builtin), location: location)
    }
    let names = name.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
    if names.count == 1 {
      let op = Expr(.opaque(name), location: location)
      return args.isEmpty ? op : Expr(.apply(op, args), location: location)
    }
    let counts =
      argumentCounts
      ?? names.enumerated().map { index, _ in index == names.count - 1 ? args.count : 0 }
    var offsets: [Int] = []
    var total = 0
    for count in counts {
      offsets.append(total)
      total += count
    }
    func getArgs(_ index: Int) -> [Expr] {
      let start = offsets[index]
      let end = start + counts[index]
      return Array(args[start..<end])
    }
    let head = Expr(.opaque(names[0]), location: location)
    let expression =
      counts[0] == 0 ? head : Expr(.apply(head, getArgs(0)), location: location)
    let selectors = names.dropFirst().enumerated().map { index, label in
      ObligationSelector.label(getCanonicalName(label), getArgs(index + 1))
    }
    return Expr(.bang(expression, selectors), location: location)
  }

  func convertBounds(_ bounds: [SourceASTBound], _ isExcept: Bool) -> [ObligationBound] {
    bounds.enumerated().map { index, bound in
      if bound.pattern.isTuple {
        fatalError("Unexpected tuple declaration: use instead the class`E_visit.iter_concrete`")
      }
      let range = bound.pattern.ranges?.first
      return ObligationBound(
        name: bound.pattern.name, level: .constant,
        domain: hasSameSetAsPrevious(bounds, index)
          ? .ditto : .domain(convertExpression(bound.set, isExcept)),
        location: range.map(getRangeLocus))
    }
  }

  func hasSameSetAsPrevious(_ bounds: [SourceASTBound], _ index: Int) -> Bool {
    index > 0 && bounds[index - 1].set === bounds[index].set
  }

  func getTuplyBounds(_ bounds: [SourceASTBound], _ isExcept: Bool) -> [TuplyBound] {
    bounds.enumerated().map { index, bound in
      let domain = convertExpression(bound.set, isExcept)
      if bound.pattern.isTuple {
        return .tuple(names: bound.pattern.names, domain: domain)
      }
      return .name(
        name: bound.pattern.name,
        domain: hasSameSetAsPrevious(bounds, index) ? .ditto : .domain(domain))
    }
  }

  func hasTuple(_ bounds: [SourceASTBound]) -> Bool {
    bounds.contains { $0.pattern.isTuple }
  }

  func convertStepBounds(_ names: [String], _ bounds: [SourceASTBound]) -> [ObligationBound] {
    if hasTuple(bounds) {
      fatalError("Unexpected tuple declaration: use instead the class `P_visit.map_concrete`")
    }
    return names.count > 0 ? getUnbounded(names) : convertBounds(bounds, false)
  }

  func expandTuples(_ expanded: Expr, _ location: Locus) -> Expr {
    if !isExpandingTuples {
      fatalError("Unexpected tuple declaration: use instead the class`E_visit.iter_concrete`")
    }
    expanded.location = location
    return expanded
  }

  func convertExpression(_ expression: SourceASTExpression, _ isExcept: Bool) -> Expr {
    let location = getLocus(expression.location)
    func recurse(_ inner: SourceASTExpression) -> Expr { convertExpression(inner, isExcept) }
    func applyUnary(_ builtin: ObligationBuiltin, _ operand: Expr) -> Expr {
      Expr(
        .apply(Expr(.internal(builtin)), [operand]), location: location)
    }
    switch expression.kind {
    case .number(_, let text):
      return Expr(.num(text ?? "", ""), location: location)
    case .decimal(let text):
      let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
      return Expr(
        .num(parts.first ?? "", parts.count > 1 ? parts[1] : ""), location: location)
    case .string(let value):
      return Expr(.string(value), location: location)
    case .identifier(let name):
      return convertName(name, [], location)
    case .apply(let op, let args, let counts):
      let converted = args.map(recurse)
      let operatorForm = lookupOperator(op)
      if operatorForm.fixity != .nonfix {
        return Expr(
          .apply(convertOperator(operatorForm.name, nil), converted), location: location)
      }
      return convertName(op, converted, location, counts)
    case .operatorReference(let op):
      return convertOperator(getCanonicalName(op), location)
    case .lambda(let params, let body):
      return Expr(
        .lambda(params.map { ObligationParam(name: $0, shape: 0, location: nil) }, recurse(body)),
        location: location)
    case .junction(let isAnd, let operands, let isBulleted):
      let items = operands.map(recurse)
      if isBulleted {
        return Expr(.list(isAnd ? .and : .or, items), location: location)
      }
      let builtin: ObligationBuiltin = isAnd ? .conj : .disj
      if let first = items.first {
        return items.dropFirst().reduce(first) { left, right in
          Expr(
            .apply(Expr(.internal(builtin)), [left, right]),
            location: mergeLoci(left.location, right.location) ?? location)
        }
      }
      return Expr(.internal(builtin), location: location)
    case .prime(let inner):
      return applyUnary(.prime, recurse(inner))
    case .unchanged(let inner):
      return applyUnary(.unchanged, recurse(inner))
    case .enabled(let inner):
      return applyUnary(.enabled, recurse(inner))
    case .ifExpr(let condition, let consequent, let alternative):
      return Expr(
        .ifExpr(recurse(condition), recurse(consequent), recurse(alternative)),
        location: location)
    case .caseExpr(let arms, let other):
      return Expr(
        .caseExpr(
          arms.map { (condition: recurse($0.condition), body: recurse($0.body)) },
          other.map(recurse)),
        location: location)
    case .letExpr(let definitions, let instances, let body):
      let all = (definitions + instances).sorted {
        $0.location.line < $1.location.line
          || ($0.location.line == $1.location.line && $0.location.column < $1.location.column)
      }
      return Expr(
        .letExpr(all.map { convertDefinition($0, isExcept) }, recurse(body)),
        location: location)
    case .quantifier(let isForall, let bounds, let body):
      let quantifier: ObligationQuantifier = isForall ? .forall : .exists
      if hasTuple(bounds) {
        let expanded = expandQuant(
          quantifier, getTuplyBounds(bounds, isExcept), recurse(body))
        return expandTuples(expanded, location)
      }
      return Expr(
        .quant(quantifier, convertBounds(bounds, isExcept), recurse(body)),
        location: location)
    case .unboundedQuantifier(let isForall, let names, let isTemporal, let body):
      let convertedBody = recurse(body)
      let quantifier: ObligationQuantifier = isForall ? .forall : .exists
      return isTemporal
        ? Expr(.tquant(quantifier, names, convertedBody), location: location)
        : Expr(.quant(quantifier, getUnbounded(names), convertedBody), location: location)
    case .choose(let pattern, let set, let body):
      if pattern.isTuple {
        let expanded = expandChoose(
          .choose(domain: set.map(recurse)), pattern.names, recurse(body))
        return expandTuples(expanded, location)
      }
      return Expr(
        .choose(pattern.name, set.map(recurse), recurse(body)), location: location)
    case .setEnumeration(let elements):
      return Expr(.setEnum(elements.map(recurse)), location: location)
    case .setFilter(let bound, let predicate):
      if bound.pattern.isTuple {
        let expanded = expandChoose(
          .setSt(domain: recurse(bound.set)), bound.pattern.names, recurse(predicate))
        return expandTuples(expanded, location)
      }
      return Expr(
        .setSt(bound.pattern.name, recurse(bound.set), recurse(predicate)), location: location)
    case .setMap(let element, let bounds):
      if hasTuple(bounds) {
        let expanded = expandSetOf(recurse(element), getTuplyBounds(bounds, isExcept))
        return expandTuples(expanded, location)
      }
      return Expr(
        .setOf(recurse(element), convertBounds(bounds, isExcept)), location: location)
    case .tuple(let elements):
      return Expr(.tuple(elements.map(recurse)), location: location)
    case .functionConstruction(let bounds, let body):
      if hasTuple(bounds) {
        let expanded = expandFcn(getTuplyBounds(bounds, isExcept), recurse(body))
        return expandTuples(expanded, location)
      }
      return Expr(.fcn(convertBounds(bounds, isExcept), recurse(body)), location: location)
    case .functionSet(let domain, let range):
      return Expr(.arrow(recurse(domain), recurse(range)), location: location)
    case .record(let isSet, let fields):
      let converted = fields.map {
        ObligationField(name: $0.name, value: recurse($0.value))
      }
      return isSet
        ? Expr(.rect(converted), location: location)
        : Expr(.record(converted), location: location)
    case .except(let function, let updates):
      let specs = updates.map { update in
        ExceptSpec(
          trail: update.path.map { point in
            switch point {
            case .field(let name): return .dot(name)
            case .index(let args):
              return .apply(
                args.count == 1
                  ? recurse(args[0]) : Expr(.tuple(args.map(recurse)), location: location))
            }
          },
          value: convertExpression(update.value, true))
      }
      return Expr(.except(recurse(function), specs), location: location)
    case .exceptAt:
      return Expr(.at(isExcept), location: location)
    case .enabledVariable:
      fatalError("Unexpected variable of an instance inside ENABLED")
    case .bracket:
      fatalError("Unexpected [ without a function or subscript")
    case .functionApplication(let function, let args):
      return Expr(.fcnApp(recurse(function), args.map(recurse)), location: location)
    case .fieldAccess(let record, let field):
      return Expr(.dot(recurse(record), field), location: location)
    case .product(let factors):
      return Expr(.product(factors.map(recurse)), location: location)
    case .always(let inner), .eventually(let inner):
      let isAlways: Bool
      if case .always = expression.kind { isAlways = true } else { isAlways = false }
      if isAlways, case .boxAction(let action, let subscriptExpr) = inner.kind {
        return Expr(
          .tsub(.box, recurse(action), recurse(subscriptExpr)), location: location)
      }
      if !isAlways, case .angleAction(let action, let subscriptExpr) = inner.kind {
        return Expr(
          .tsub(.dia, recurse(action), recurse(subscriptExpr)), location: location)
      }
      return applyUnary(isAlways ? .boxTrue : .diamond, recurse(inner))
    case .boxAction(let action, let subscriptExpr):
      return Expr(.sub(.box, recurse(action), recurse(subscriptExpr)), location: location)
    case .angleAction(let action, let subscriptExpr):
      return Expr(.sub(.dia, recurse(action), recurse(subscriptExpr)), location: location)
    case .fairness(let isWeak, let subscriptExpr, let action):
      let index = location.startColumn + 2
      let characters = Array(lines[location.startLine - 1])
      let isGlued: Bool = {
        guard index >= 0, index < characters.count else { return false }
        return characters[index].isLetter || characters[index].isNumber || characters[index] == "_"
      }()
      func moveGluedStart(_ inner: Expr) -> Expr {
        if isGlued, let innerLocation = inner.location,
          innerLocation.startLine == location.startLine,
          innerLocation.startColumn == location.startColumn + 3
        {
          var adjusted = innerLocation
          adjusted.startColumn = location.startColumn
          inner.location = adjusted
          return mapChildren(inner, moveGluedStart)
        }
        return inner
      }
      return Expr(
        .fair(
          isWeak ? .weak : .strong, moveGluedStart(recurse(subscriptExpr)),
          recurse(action)),
        location: location)
    case .label(let name, let params, let head, let body):
      return Expr(
        .parens(
          recurse(body),
          .nlabel(name, params, head.map(getRangeLocus))),
        location: location)
    case .selection(let inner):
      return recurse(inner)
    case .subexpression(let selectors):
      guard let head = selectors.first, case .name(let headName, let headArgs) = head else {
        fatalError("Unexpected subexpression reference")
      }
      let op = Expr(.opaque(headName), location: location)
      let base = headArgs.isEmpty ? op : Expr(.apply(op, headArgs.map(recurse)), location: location)
      let converted: [ObligationSelector] = selectors.dropFirst().map { selector in
        switch selector {
        case .name(let name, let args):
          return .label(getCanonicalName(name), args.map(recurse))
        case .operand(let operand):
          if operand == "<<" { return .left }
          if operand == ">>" { return .right }
          return .number(Int(operand) ?? 0)
        case .bound(let args):
          return .instance(args.map(recurse))
        case .at:
          return .at
        case .colon:
          return .down
        }
      }
      return Expr(.bang(base, converted), location: location)
    }
  }

  func convertInstance(_ instance: SourceASTInstance) -> InstanceDefinition {
    InstanceDefinition(
      args: instance.params.map(\.name), module: instance.module,
      substitutions: instance.substitutions.map { substitution in
        InstanceSubstitution(
          name: getCanonicalName(substitution.name),
          expression: convertExpression(substitution.expression, false),
          location: getRangeLocus(substitution.nameRange))
      },
      location: getRangeLocus(instance.definitionRange ?? instance.instanceRange),
      instanceLocation: getRangeLocus(instance.instanceRange))
  }

  func convertDefinition(_ definition: SourceASTDefinition, _ isExcept: Bool = false) -> Defn {
    let location = getLocus(definition.location)
    if case .instance(let instance) = definition.kind {
      guard let name = definition.name else {
        fatalError("Unexpected keyword INSTANCE")
      }
      return Defn(kind: .instance(name, convertInstance(instance)), location: location)
    }
    let rawName: String
    switch definition.kind {
    case .operator(_, _), .function(_, _):
      rawName = definition.name ?? ""
    case .instance:
      rawName = ""
    }
    var isOperator = false
    if case .operator = definition.kind { isOperator = true }
    let name =
      isOperator && definition.params.count == 1 && rawName == "-"
      ? "-." : getCanonicalName(rawName)
    let body = convertExpression(definition.body, isExcept)
    if case .function(let bounds, _) = definition.kind {
      if hasTuple(bounds) {
        let expanded = expandTuples(
          expandFcn(getTuplyBounds(bounds, isExcept), body), location)
        return getOperatorDefinition(name, expanded, location)
      }
      return getOperatorDefinition(
        name, Expr(.fcn(convertBounds(bounds, isExcept), body), location: location), location)
    }
    let operatorBody: Expr
    if definition.params.isEmpty {
      operatorBody = body
    } else {
      operatorBody = Expr(
        .lambda(
          definition.params.map { param in
            ObligationParam(
              name: getCanonicalName(param.name), shape: param.arity,
              location: param.location.map { getPointLocus($0, param.name.count) })
          }, body),
        location: location)
    }
    if let methods = pragmas.settings[ObjectIdentifier(definition)] {
      return Defn(kind: .bpragma(name, operatorBody, methods), location: location)
    }
    return getOperatorDefinition(name, operatorBody, location)
  }

  func convertNewSymbol(_ symbol: SourceASTNewSymbol) -> Hyp {
    let location = getLocus(symbol.location)
    if symbol.isVariable {
      return Hyp(kind: .flex(symbol.name), location: location)
    }
    return Hyp(
      kind: .fresh(
        name: symbol.name, shape: symbol.arity, level: symbol.level,
        domain: symbol.set.map { convertExpression($0, false) },
        domainVisibility: .visible),
      location: location)
  }

  func convertSequent(_ statement: SourceASTStatement) -> Sequent {
    guard case .assumeProve(let assumeProve) = statement.kind else {
      if case .expression(let expression) = statement.kind {
        return Sequent(context: [], active: convertExpression(expression, false))
      }
      return Sequent(context: [], active: Expr(.internal(.true)))
    }
    return Sequent(
      context: assumeProve.assumptions.map { assumption in
        switch assumption {
        case .newSymbol(let symbol): return convertNewSymbol(symbol)
        case .assumeProve(let nested):
          let expression = getLabeled(
            Expr(
              .sequent(convertSequent(SourceASTStatement(.assumeProve(nested)))),
              location: getLocus(nested.location)),
            nested.label)
          return getFact(expression, .visible, .now, expression.location)
        case .expression(let expression):
          let converted = convertFactLabel(expression)
          return getFact(converted, .visible, .now, converted.location)
        }
      },
      active: convertExpression(assumeProve.conclusion, false))
  }

  func getLabeled(
    _ expression: Expr, _ label: (name: String, location: SourceASTLocation)?
  ) -> Expr {
    guard let label else { return expression }
    return Expr(
      .parens(expression, .xlabel(label.name, [])),
      location: getLocus(label.location))
  }

  func convertFactLabel(_ expression: SourceASTExpression) -> Expr {
    if case .label(let name, let params, _, let body) = expression.kind, params.isEmpty {
      return getLabeled(
        convertExpression(body, false),
        (name, expression.location))
    }
    return convertExpression(expression, false)
  }

  func convertFact(_ fact: SourceASTFact) -> Expr {
    switch fact {
    case .moduleFact:
      fatalError("MODULE facts in proof obligations are not supported")
    case .expression(let expression):
      let converted = convertExpression(expression, false)
      if case .bang(let inner, let selectors) = converted.kind, selectors.isEmpty {
        return inner
      }
      return converted
    }
  }

  func convertDef(_ fact: SourceASTFact) -> UseDef {
    switch fact {
    case .moduleFact(let name):
      return UseDef(kind: .dvar(name), location: nil)
    case .expression(let expression):
      let location = getLocus(expression.location)
      switch expression.kind {
      case .identifier(let name):
        return UseDef(kind: .dvar(getCanonicalName(name)), location: location)
      case .operatorReference(let op):
        return UseDef(kind: .dvar(getCanonicalName(op)), location: location)
      default:
        fatalError("This DEF clause in proof obligations is not supported")
      }
    }
  }

  func convertUsable(_ use: SourceASTUseOrHide) -> Usable {
    Usable(facts: use.facts.map(convertFact), defs: use.defs.map(convertDef))
  }

  func getStepNumber(_ token: NSTextCheckingResult?, _ source: String, _ level: Int) -> StepNumber {
    guard let token else { return .unnamed(level: level, id: getUnique(counter)) }
    let ns = source as NSString
    let labelRange = token.range(at: 2)
    let label = labelRange.location != NSNotFound ? ns.substring(with: labelRange) : ""
    if !label.isEmpty {
      return .named(level: level, label: label, isAnonymous: false)
    }
    return .unnamed(level: level, id: getUnique(counter))
  }

  func convertProof(
    _ proof: SourceASTProof?, _ level: Int, _ enclosing: Locus?
  ) -> Proof {
    guard let proof else {
      return Proof(.omitted(.implicit), props: ProofProps(location: enclosing))
    }
    switch proof.kind {
    case .obvious(let keyword):
      return Proof(
        .obvious,
        props: ProofProps(
          location: getRangeLocus(keyword),
          method: pragmas.methods[ObjectIdentifier(proof)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(proof)] != nil))
    case .omitted(let keyword):
      return Proof(.omitted(.explicit), props: ProofProps(location: getRangeLocus(keyword)))
    case .by(let use):
      return Proof(
        .by(usable: convertUsable(use), isOnly: use.isOnly),
        props: ProofProps(
          location: getRangeLocus(use.keywordRange),
          step: .unnamed(level: level, id: 0),
          method: pragmas.methods[ObjectIdentifier(proof)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(proof)] != nil))
    case .steps(let proofSteps):
      let tokens = proofSteps.map { step -> NSTextCheckingResult? in
        stepPattern.firstMatch(
          in: step.token, range: NSRange(location: 0, length: step.token.utf16.count))
      }
      var stepLevel = level
      if let first = tokens.first, let regex = first,
        let firstRange = Optional(proofSteps[0].token as NSString).map({ $0.substring(with: regex.range(at: 1)) }),
        firstRange != "*" && firstRange != "+"
      {
        stepLevel = Int(firstRange) ?? level
      }
      var steps: [Step] = []
      if proofSteps.count > 1 {
        for index in 0..<(proofSteps.count - 1) {
          steps.append(
            convertStep(
              proofSteps[index],
              getStepNumber(tokens[index], proofSteps[index].token, stepLevel), stepLevel))
        }
      }
      if let last = proofSteps.last {
        let number = getStepNumber(tokens.last ?? nil, last.token, stepLevel)
        let head = getRangeLocus(last.head)
        let qedProof = convertProof(last.proof, stepLevel + 1, head)
        let qed = QedStep(
          proof: qedProof, location: mergeLoci(head, qedProof.location), step: number)
        let location = steps.reduce(qed.location) { mergeLoci($0, $1.location) }
        return Proof(
          .steps(steps: steps, qed: qed),
          props: ProofProps(location: location, step: qed.step))
      }
      return Proof(.omitted(.implicit), props: ProofProps(location: enclosing))
    }
  }

  func getUseLocus(_ use: SourceASTUseOrHide) -> Locus? {
    mergeLoci(
      getRangeLocus(use.keywordRange),
      use.defRanges.last.map(getRangeLocus))
  }

  func convertStep(_ step: SourceASTProofStep, _ number: StepNumber, _ level: Int) -> Step {
    let head = getRangeLocus(step.head)
    let body = step.body
    func withProof(_ make: (Proof) -> StepKind) -> Step {
      let proof = convertProof(step.proof, level + 1, head)
      return Step(
        make(proof),
        props: ProofProps(
          location: mergeLoci(head, proof.location), step: number))
    }
    func withStepMethod(_ kind: StepKind) -> Step {
      Step(
        kind,
        props: ProofProps(
          location: head,
          step: number,
          method: pragmas.methods[ObjectIdentifier(body)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(body)] != nil))
    }
    switch body.kind {
    case .use(let isOnly, let use):
      let location = mergeLoci(getRangeLocus(use.keywordRange), getUseLocus(use))
      return Step(
        .use(usable: convertUsable(use), isOnly: isOnly),
        props: ProofProps(
          location: location,
          step: number,
          method: pragmas.methods[ObjectIdentifier(body)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(body)] != nil))
    case .hide(let use):
      let location = mergeLoci(getRangeLocus(use.keywordRange), getUseLocus(use))
      return Step(.hide(usable: convertUsable(use)), props: ProofProps(location: location, step: number))
    case .instance:
      fatalError("Unexpected keyword INSTANCE")
    case .define(let definitions):
      return Step(
        .define(definitions: definitions.map { convertDefinition($0) }),
        props: ProofProps(location: head, step: number))
    case .have(let expression):
      return withStepMethod(.have(expression: convertExpression(expression, false)))
    case .take(let names, let bounds):
      return withStepMethod(.take(bounds: convertStepBounds(names, bounds)))
    case .witness(let expressions):
      return withStepMethod(
        .witness(expressions: expressions.map { convertExpression($0, false) }))
    case .pick(let names, let bounds, let bodyExpr):
      let convertedBounds = convertStepBounds(names, bounds)
      let expression = convertExpression(bodyExpr, false)
      return withProof { .pick(bounds: convertedBounds, expression: expression, proof: $0) }
    case .case(let expression):
      let converted = convertExpression(expression, false)
      return withProof { .pcase(expression: converted, proof: $0) }
    case .assert(let statement, let isSuffices):
      let sequent = convertSequent(statement)
      return withProof {
        isSuffices
          ? .suffices(sequent: sequent, proof: $0)
          : .assert(sequent: sequent, proof: $0)
      }
    case .qed:
      fatalError("QED in the middle of a proof")
    }
  }

  func convertModule(_ module: SourceASTModule) -> Mule {
    Mule(
      name: module.name,
      extendees: module.extendees,
      extendeeLocations: module.extendeeRanges.map(getRangeLocus),
      body: module.units.map(convertUnit),
      isImportant: false,
      isStandard: nil,
      depth: nil,
      location: getLocus(module.location))
  }

  func convertUnit(_ unit: SourceASTModuleUnit) -> ModuleUnit {
    switch unit {
    case .constants(let declarations, let location):
      return ModuleUnit(
        kind: .constants(declarations.map { (name: getCanonicalName($0.name), shape: $0.arity) }),
        location: getLocus(location))
    case .recursives(let declarations, let location):
      return ModuleUnit(
        kind: .recursives(declarations.map { (name: getCanonicalName($0.name), shape: $0.arity) }),
        location: getLocus(location))
    case .variables(let declarations, let location):
      return ModuleUnit(
        kind: .variables(declarations.map(\.name)), location: getLocus(location))
    case .definition(let definition, let location):
      return ModuleUnit(
        kind: .definition(
          definition: convertDefinition(definition), whereDefined: .user, visibility: .hidden,
          isLocal: definition.isLocal),
        location: getLocus(location))
    case .instance(let instance, let location):
      let locus = getLocus(instance.location)
      if instance.name == nil {
        return ModuleUnit(
          kind: .anoninst(instance: convertInstance(instance), isLocal: instance.isLocal),
          location: locus)
      }
      let definition = SourceASTDefinition(
        name: instance.name, kind: .instance(instance), location: instance.location,
        isLocal: instance.isLocal)
      return ModuleUnit(
        kind: .definition(
          definition: convertDefinition(definition), whereDefined: .user, visibility: .hidden,
          isLocal: instance.isLocal),
        location: getRangeLocus(instance.instanceRange))
    case .assumption(let name, let expression, let location):
      let converted = convertExpression(expression, false)
      let owner = ObjectIdentifier(expression)
      let withMethod: Expr
      if let method = pragmas.methods[owner] {
        withMethod = placeAt(.with(converted, method), from: converted)
      } else {
        withMethod = converted
      }
      return ModuleUnit(
        kind: .axiom(name: name, expression: withMethod), location: getLocus(location))
    case .theorem(let name, let statement, let proof, let location):
      let locus = getLocus(location)
      var sequent = convertSequent(statement)
      let owner: ObjectIdentifier
      if case .assumeProve(let ap) = statement.kind {
        owner = ObjectIdentifier(ap)
      } else {
        owner = ObjectIdentifier(statement)
      }
      if let method = pragmas.methods[owner] {
        sequent.active = placeAt(.with(sequent.active, method), from: sequent.active)
      }
      let proofLocation = Locus(
        file: locus.file, startLine: locus.endLine, startColumn: locus.endColumn,
        endLine: locus.endLine, endColumn: locus.endColumn)
      return ModuleUnit(
        kind: .theorem(
          name: name, sequent: sequent, axiomCount: 0,
          proof: convertProof(proof, 0, proofLocation)),
        location: locus)
    case .use(let use):
      let suppressPragma = pragmas.suppressions[ObjectIdentifier(use)]
      let location = mergeLoci(
        suppressPragma?.location, getUseLocus(use))
      return ModuleUnit(
        kind: .mutate(
          mode: use.isOnly ? .use : .use,
          usable: convertUsable(use)),
        location: location)
    case .module(let nested):
      var converted = convertModule(nested)
      converted.isImportant = true
      return ModuleUnit(kind: .submod(converted), location: nil)
    }
  }
}

func createModuleConverter(
  _ pragmas: Pragmas, _ text: String, _ counter: Counter, _ isExpandingTuples: Bool
) -> (SourceASTModule) -> Mule {
  let converter = SourceConverter(pragmas, text, counter, isExpandingTuples)
  return converter.convertModule
}
