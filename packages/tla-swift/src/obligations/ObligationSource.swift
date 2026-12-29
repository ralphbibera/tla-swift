/// tla-ts src/obligations/source.ts
import Foundation

private let builtins: [String: ProofBuiltin] = [
  "=>": .implies, "<=>": .equiv, "/\\": .conj, "\\/": .disj, "~": .neg,
  "=": .eq, "#": .neq, "SUBSET": .subset, "UNION": .union, "DOMAIN": .domain,
  "\\subseteq": .subseteq, "\\in": .mem, "\\notin": .notmem, "\\": .setminus,
  "\\cap": .cap, "\\cup": .cup, "'": .prime, "~>": .leadsto, "ENABLED": .enabled,
  "UNCHANGED": .unchanged, "\\cdot": .cdot, "-+->": .actplus, "[]": .boxTrue,
  "<>": .diamond, "TRUE": .true, "FALSE": .false, "BOOLEAN": .boolean, "STRING": .string,
]

private func getOperatorDefinition(_ name: String, _ body: Expr, _ location: Locus) -> Defn {
  if case .fcn = body.core {
    return Defn(.operator(name: name, body: body, shouldBindSelf: true), location)
  }
  return Defn(.operator(name: name, body: body, shouldBindSelf: false), location)
}

func obligationSourceGetCanonicalName(_ name: String) -> String { lookupOperator(name).name }

func stepPattern(_ text: String) -> (level: String, label: String)? {
  let bytes = Array(text.utf8)
  guard bytes.first == 60, bytes.count > 2 else { return nil }
  var cursor = 1
  if bytes[cursor] == 42 || bytes[cursor] == 43 {
    cursor += 1
  } else {
    while cursor < bytes.count && (48...57).contains(bytes[cursor]) { cursor += 1 }
  }
  guard cursor > 1, cursor < bytes.count, bytes[cursor] == 62 else { return nil }
  let level = String(decoding: bytes[1..<cursor], as: UTF8.self)
  cursor += 1
  let labelStart = cursor
  while cursor < bytes.count && isStepWord(bytes[cursor]) { cursor += 1 }
  let label = String(decoding: bytes[labelStart..<cursor], as: UTF8.self)
  while cursor < bytes.count && bytes[cursor] == 46 { cursor += 1 }
  return cursor == bytes.count ? (level, label) : nil
}

private func isStepWord<T: BinaryInteger>(_ unit: T) -> Bool {
  (48...57).contains(unit) || (65...90).contains(unit) || unit == 95 || (97...122).contains(unit)
}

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
    endColumn: isLeftLast ? left.endColumn : right.endColumn
  )
}

private let tuplyFailure = "use instead the class`E_visit.iter_concrete`"
private let stepTuplyFailure = "use instead the class `P_visit.map_concrete`"

func createModuleConverter(
  _ pragmas: Pragmas, _ text: String, _ counter: Counter, _ isExpandingTuples: Bool
) -> (Module) throws -> Mule {
  ModuleConverter(pragmas, text, counter, isExpandingTuples).convertModule
}

final class ModuleConverter {
  let pragmas: Pragmas
  let counter: Counter
  private let isExpandingTuples: Bool
  private let file: String
  private let lines: [[UInt16]]

  init(_ pragmas: Pragmas, _ text: String, _ counter: Counter, _ isExpandingTuples: Bool) {
    self.pragmas = pragmas
    self.counter = counter
    self.isExpandingTuples = isExpandingTuples
    file = pragmas.file
    lines = text.utf16.split(separator: 10, omittingEmptySubsequences: false).map(Array.init)
  }

  func getRangeLocus(_ range: SourceRange) -> Locus {
    Locus(
      file: file, startLine: range.start.line, startColumn: range.start.column,
      endLine: range.end.line, endColumn: range.end.column &+ 1
    )
  }

  func withExpressionMethod(_ expression: Expr, _ owner: AnyObject) -> Expr {
    guard let method = pragmas.methods.get(owner) else { return expression }
    return Expr(.with(expression, method: method), expression.props)
  }

  func getPointLocus(_ location: SourceLocation, _ length: Int) -> Locus {
    Locus(
      file: file, startLine: location.line, startColumn: location.column,
      endLine: location.line, endColumn: location.column &+ length
    )
  }

  func getLocus(_ location: SourceLocation) -> Locus {
    location.range.map(getRangeLocus) ?? getPointLocus(location, 1)
  }

  private func convertOperator(_ canonical: String, _ location: Locus?) -> Expr {
    let core = builtins[canonical].map(ExprCore.internal) ?? .opaque(canonical)
    return Expr(core, ExprProps(location: location))
  }

  private func convertName(
    _ name: String, _ args: [Expr], _ location: Locus, _ argumentCounts: [Int]? = nil
  ) -> Expr {
    let props = ExprProps(location: location)
    if name.hasPrefix("<") && !name.utf8.contains(33) {
      let op = Expr(.opaque(name), props)
      return Expr(.bang(op, selectors: []), props)
    }
    if let builtin = builtins[name], args.isEmpty { return Expr(.internal(builtin), props) }
    let names = name.components(separatedBy: "!")
    if names.count == 1 {
      let op = Expr(.opaque(name), props)
      return args.isEmpty ? op : Expr(.apply(operator: op, args: args), props)
    }
    let counts = argumentCounts ?? names.indices.map { $0 == names.count - 1 ? args.count : 0 }
    let offsets = counts.indices.map { counts.prefix($0).reduce(0, &+) }
    func getArgs(_ index: Int) -> [Expr] {
      guard offsets.indices.contains(index) else { return [] }
      let start = offsets[index]
      let end = start &+ counts[index]
      return Array(args.dropFirst(max(0, start)).prefix(max(0, end &- start)))
    }
    let head = Expr(.opaque(names[0]), props)
    let base = counts.first == 0 ? head : Expr(.apply(operator: head, args: getArgs(0)), props)
    let selectors: [ProofSelector] = names.dropFirst().enumerated().map { index, label in
      .label(obligationSourceGetCanonicalName(label), args: getArgs(index + 1))
    }
    return Expr(.bang(base, selectors: selectors), props)
  }

  private func convertBounds(_ bounds: [Bound], _ isExcept: Bool) throws -> [ProofBound] {
    try bounds.enumerated().map { index, bound in
      if bound.pattern.kind == .tuple {
        throw TlaProofError("Unexpected tuple declaration", failure: tuplyFailure)
      }
      let range = bound.pattern.ranges?.first
      let domain: BoundDomain =
        hasSameSetAsPrevious(bounds, index)
        ? .ditto : .domain(try convertExpression(bound.set, isExcept))
      return ProofBound(
        name: try required(bound.pattern.name), level: .constant, domain: domain,
        location: range.map(getRangeLocus)
      )
    }
  }

  private func getTuplyBounds(_ bounds: [Bound], _ isExcept: Bool) throws -> [TuplyBound] {
    try bounds.enumerated().map { index, bound in
      let domain = try convertExpression(bound.set, isExcept)
      if bound.pattern.kind == .tuple { return .tuple(names: bound.pattern.names, domain: domain) }
      return .name(
        name: try required(bound.pattern.name),
        domain: hasSameSetAsPrevious(bounds, index) ? .ditto : .domain(domain)
      )
    }
  }

  private func hasTuple(_ bounds: [Bound]) -> Bool {
    bounds.contains { $0.pattern.kind == .tuple }
  }

  func convertStepBounds(_ body: StepBody) throws -> [ProofBound] {
    if hasTuple(body.bounds) {
      throw TlaProofError("Unexpected tuple declaration", failure: stepTuplyFailure)
    }
    return !body.names.isEmpty ? getUnbounded(body.names) : try convertBounds(body.bounds, false)
  }

  private func expandTuples(_ expanded: Expr, _ location: Locus) throws -> Expr {
    if !isExpandingTuples {
      throw TlaProofError("Unexpected tuple declaration", failure: tuplyFailure)
    }
    return Expr(expanded.core, ExprProps(location: location, isAtomic: expanded.isAtomic))
  }

  func convertExpression(_ expression: Expression, _ isExcept: Bool) throws -> Expr {
    let location = getLocus(expression.location)
    let props = ExprProps(location: location)
    func recurse(_ inner: Expression) throws -> Expr { try convertExpression(inner, isExcept) }
    func applyUnary(_ builtin: ProofBuiltin, _ operand: Expr) -> Expr {
      Expr(.apply(operator: Expr(.internal(builtin)), args: [operand]), props)
    }
    switch expression.kind {
    case .number:
      return Expr(
        .num(integer: expression.text ?? getNumberText(expression.value), fraction: ""), props)
    case .decimal:
      let parts = try required(expression.text).components(separatedBy: ".")
      return Expr(.num(integer: parts[0], fraction: try required(parts.dropFirst().first)), props)
    case .string:
      return Expr(.string(try required(expression.stringValue)), props)
    case .identifier:
      return convertName(try required(expression.name), [], location)
    case .apply:
      return try convertApply(expression, location, recurse)
    case .operatorReference:
      return convertOperator(
        obligationSourceGetCanonicalName(try required(expression.operatorName)), location)
    case .lambda:
      let params = expression.params.map { ProofParam(name: $0, shape: 0) }
      return Expr(.lambda(params: params, body: try recurse(required(expression.body))), props)
    case .and, .or:
      return try convertJunction(expression, props, recurse)
    case .prime:
      return applyUnary(.prime, try recurse(required(expression.expression)))
    case .unchanged:
      return applyUnary(.unchanged, try recurse(required(expression.expression)))
    case .enabled:
      return applyUnary(.enabled, try recurse(required(expression.expression)))
    case .ifThenElse:
      let condition = try recurse(required(expression.condition))
      let consequent = try recurse(required(expression.consequent))
      let alternative = try recurse(required(expression.alternative))
      return Expr(
        .ifThenElse(condition: condition, consequent: consequent, alternative: alternative), props)
    case .caseOf:
      let arms = try expression.arms.map {
        ProofCaseArm(condition: try recurse($0.condition), body: try recurse($0.body))
      }
      return Expr(.caseOf(arms: arms, other: try expression.other.map(recurse)), props)
    case .letIn:
      return try convertLet(expression, props, isExcept, recurse)
    case .forall, .exists:
      return try convertQuantifier(expression, location, isExcept, recurse)
    case .unboundedQuantifier:
      let body = try recurse(required(expression.body))
      let quantifier: ProofQuantifier =
        try required(expression.quantifier) == .forall ? .forall : .exists
      let names = try required(expression.names)
      return expression.isTemporal == true
        ? Expr(.tquant(quantifier, names: names, body: body), props)
        : Expr(.quant(quantifier, bounds: getUnbounded(names), body: body), props)
    case .choose:
      return try convertChoose(expression, location, recurse)
    case .setEnumeration:
      return Expr(.setEnum(try expression.elements.map(recurse)), props)
    case .setFilter:
      return try convertSetFilter(expression, location, recurse)
    case .setMap:
      return try convertSetMap(expression, location, isExcept, recurse)
    case .tuple:
      return Expr(.tuple(try expression.elements.map(recurse)), props)
    case .functionConstruction:
      if hasTuple(expression.bounds) {
        return try expandTuples(
          expandFcn(
            getTuplyBounds(expression.bounds, isExcept), recurse(required(expression.body))),
          location
        )
      }
      let bounds = try convertBounds(expression.bounds, isExcept)
      return Expr(.fcn(bounds: bounds, body: try recurse(required(expression.body))), props)
    case .functionSet:
      let domain = try recurse(required(expression.domain))
      return Expr(.arrow(domain: domain, range: try recurse(required(expression.range))), props)
    case .record, .recordSet:
      let fields = try expression.fields.map {
        ProofField(name: $0.name, value: try recurse($0.value))
      }
      return Expr(expression.kind == .record ? .record(fields) : .rect(fields), props)
    case .except:
      return try convertExcept(expression, props, recurse)
    case .exceptAt:
      return Expr(.at(isExcept: isExcept), props)
    case .enabledVariable:
      throw TlaProofError("Unexpected variable of an instance inside ENABLED")
    case .bracket:
      throw TlaProofError("Unexpected [ without a function or subscript")
    case .functionApplication:
      let function = try recurse(required(expression.function))
      return Expr(.fcnApp(function: function, args: try expression.args.map(recurse)), props)
    case .fieldAccess:
      return Expr(
        .dot(try recurse(required(expression.record)), field: try required(expression.field)), props
      )
    case .product:
      return Expr(.product(try expression.factors.map(recurse)), props)
    case .always, .eventually:
      let inner = try required(expression.expression)
      let isAlways = expression.kind == .always
      if (isAlways && inner.kind == .boxAction) || (!isAlways && inner.kind == .angleAction) {
        let action = try recurse(required(inner.action))
        let sub = try recurse(required(inner.subscript))
        return Expr(.tsub(isAlways ? .box : .dia, action: action, subscript: sub), props)
      }
      return applyUnary(isAlways ? .boxTrue : .diamond, try recurse(inner))
    case .boxAction, .angleAction:
      let action = try recurse(required(expression.action))
      let sub = try recurse(required(expression.subscript))
      return Expr(
        .sub(expression.kind == .boxAction ? .box : .dia, action: action, subscript: sub), props)
    case .weakFairness, .strongFairness:
      return try convertFairness(expression, location, recurse)
    case .label:
      let body = try recurse(required(expression.body))
      let form = ParenForm.nlabel(
        label: try required(expression.name), names: expression.params,
        location: expression.head.map(getRangeLocus)
      )
      return Expr(.parens(body, form: form), props)
    case .selection:
      return try recurse(required(expression.expression))
    case .subexpression:
      return try convertSubexpression(expression, props, recurse)
    }
  }

  private func convertApply(
    _ expression: Expression, _ location: Locus, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let args = try expression.args.map(recurse)
    let name = try required(expression.operatorName)
    let op = lookupOperator(name)
    if op.fixity != .nonfix {
      return Expr(
        .apply(operator: convertOperator(op.name, nil), args: args), ExprProps(location: location))
    }
    return convertName(name, args, location, expression.argumentCounts)
  }

  private func convertJunction(
    _ expression: Expression, _ props: ExprProps, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let items = try expression.operands.map(recurse)
    let isAnd = expression.kind == .and
    if expression.isBulleted == true { return Expr(.list(isAnd ? .and : .or, items: items), props) }
    let builtin: ProofBuiltin = isAnd ? .conj : .disj
    return try items.dropFirst().reduce(required(items.first)) { left, right in
      Expr(
        .apply(operator: Expr(.internal(builtin)), args: [left, right]),
        ExprProps(location: mergeLoci(left.location, right.location))
      )
    }
  }

  private func convertLet(
    _ expression: Expression, _ props: ExprProps, _ isExcept: Bool,
    _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let items =
      expression.definitions.map(DefineItem.definition)
      + (expression.instances ?? []).map(DefineItem.instance)
    let ordered = try ArraySort.sort(items) { left, right in
      let left = getDefinitionLocation(left)
      let right = getDefinitionLocation(right)
      let line = left.line &- right.line
      return line != 0 ? line : left.column &- right.column
    }
    let definitions = try ordered.map { try convertDefinition($0, isExcept) }
    return Expr(
      .letIn(definitions: definitions, body: try recurse(required(expression.body))), props)
  }

  private func convertQuantifier(
    _ expression: Expression, _ location: Locus, _ isExcept: Bool,
    _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let kind: ProofQuantifier = expression.kind == .forall ? .forall : .exists
    if hasTuple(expression.bounds) {
      return try expandTuples(
        expandQuant(
          kind, getTuplyBounds(expression.bounds, isExcept), recurse(required(expression.body))),
        location
      )
    }
    let bounds = try convertBounds(expression.bounds, isExcept)
    let body = try recurse(required(expression.body))
    return Expr(.quant(kind, bounds: bounds, body: body), ExprProps(location: location))
  }

  private func convertChoose(
    _ expression: Expression, _ location: Locus, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let pattern = try required(expression.pattern)
    if pattern.kind == .tuple {
      return try expandTuples(
        expandChoose(
          .choose(domain: expression.set.map(recurse)), pattern.names,
          recurse(required(expression.body))),
        location
      )
    }
    let name = try required(pattern.name)
    let domain = try expression.set.map(recurse)
    let body = try recurse(required(expression.body))
    return Expr(.choose(name: name, domain: domain, body: body), ExprProps(location: location))
  }

  private func convertSetFilter(
    _ expression: Expression, _ location: Locus, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let bound = try required(expression.bound)
    if bound.pattern.kind == .tuple {
      return try expandTuples(
        expandChoose(
          .setSt(domain: recurse(bound.set)), bound.pattern.names,
          recurse(required(expression.predicate))),
        location
      )
    }
    let name = try required(bound.pattern.name)
    let domain = try recurse(bound.set)
    let body = try recurse(required(expression.predicate))
    return Expr(.setSt(name: name, domain: domain, body: body), ExprProps(location: location))
  }

  private func convertSetMap(
    _ expression: Expression, _ location: Locus, _ isExcept: Bool,
    _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    if hasTuple(expression.bounds) {
      return try expandTuples(
        expandSetOf(
          recurse(required(expression.expression)), getTuplyBounds(expression.bounds, isExcept)),
        location
      )
    }
    let element = try recurse(required(expression.expression))
    return Expr(
      .setOf(element: element, bounds: try convertBounds(expression.bounds, isExcept)),
      ExprProps(location: location)
    )
  }

  private func convertExcept(
    _ expression: Expression, _ props: ExprProps, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    let function = try recurse(required(expression.function))
    let specs = try expression.updates.map { update in
      let trail: [ExceptPoint] = try update.path.map { point in
        if point.kind == .field { return .dot(field: try required(point.name)) }
        if point.args.count == 1, let arg = point.args.first { return .apply(try recurse(arg)) }
        return .apply(Expr(.tuple(try point.args.map(recurse))))
      }
      return ExceptSpec(trail: trail, value: try convertExpression(update.value, true))
    }
    return Expr(.except(function: function, specs: specs), props)
  }

  private func convertFairness(
    _ expression: Expression, _ location: Locus, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    // tlapm lexes WF_vars as WF_ and vars, both located at the whole word.
    let line = location.startLine &- 1
    let column = location.startColumn &+ 2
    let isGlued =
      lines.indices.contains(line) && lines[line].indices.contains(column)
      && isStepWord(lines[line][column])
    let mover = GluedStart(location, isGlued)
    let sub = try mover.moveGluedStart(recurse(required(expression.subscript)))
    let action = try recurse(required(expression.action))
    let fairness: Fairness = expression.kind == .weakFairness ? .weak : .strong
    return Expr(.fair(fairness, subscript: sub, action: action), ExprProps(location: location))
  }

  private func convertSubexpression(
    _ expression: Expression, _ props: ExprProps, _ recurse: (Expression) throws -> Expr
  ) throws -> Expr {
    guard let head = expression.selectors.first, head.kind == .name else {
      throw TlaProofError("Unexpected subexpression reference")
    }
    let op = Expr(.opaque(try required(head.name)), props)
    let base =
      head.args.isEmpty
      ? op : Expr(.apply(operator: op, args: try head.args.map(recurse)), props)
    let selectors: [ProofSelector] = try expression.selectors.dropFirst().map { selector in
      switch selector.kind {
      case .name:
        return .label(
          obligationSourceGetCanonicalName(try required(selector.name)),
          args: try selector.args.map(recurse)
        )
      case .operand:
        switch try required(selector.operand) {
        case .openTuple: return .left
        case .closeTuple: return .right
        case .number(let number): return .number(number)
        }
      case .bound: return .instance(args: try selector.args.map(recurse))
      case .at: return .at
      case .colon: return .down
      }
    }
    return Expr(.bang(base, selectors: selectors), props)
  }

  func convertInstance(_ instance: Instance) throws -> InstanceDefinition {
    let location = getRangeLocus(instance.definitionRange ?? instance.instanceRange)
    let instanceLocation = getRangeLocus(instance.instanceRange)
    let substitutions = try instance.substitutions.map {
      ProofSubstitution(
        name: obligationSourceGetCanonicalName($0.name),
        expression: try convertExpression($0.expression, false),
        location: getRangeLocus($0.nameRange)
      )
    }
    return InstanceDefinition(
      args: instance.params.map(\.name), module: instance.module, substitutions: substitutions,
      location: location, instanceLocation: instanceLocation
    )
  }

  func convertDefinition(_ item: DefineItem, _ isExcept: Bool = false) throws -> Defn {
    let location = getLocus(getDefinitionLocation(item))
    switch item {
    case .instance(let instance):
      guard let name = instance.name else { throw TlaProofError("Unexpected keyword INSTANCE") }
      return Defn(.instance(name: name, try convertInstance(instance)), location)
    case .definition(let definition):
      let name =
        definition.kind == .operatorDef && definition.params.count == 1 && definition.name == "-"
        ? "-." : obligationSourceGetCanonicalName(definition.name)
      let body = try convertExpression(definition.body, isExcept)
      if definition.kind == .function {
        let expanded =
          hasTuple(definition.bounds)
          ? try expandTuples(expandFcn(getTuplyBounds(definition.bounds, isExcept), body), location)
          : Expr(
            .fcn(bounds: try convertBounds(definition.bounds, isExcept), body: body),
            ExprProps(location: location))
        return getOperatorDefinition(name, expanded, location)
      }
      let operatorBody =
        definition.params.isEmpty
        ? body
        : Expr(
          .lambda(
            params: definition.params.map { param in
              ProofParam(
                name: obligationSourceGetCanonicalName(param.name), shape: param.arity,
                location: param.location.map { getPointLocus($0, param.name.utf16.count) }
              )
            },
            body: body
          ),
          ExprProps(location: location)
        )
      if let methods = pragmas.settings.get(definition) {
        return Defn(.bpragma(name: name, body: operatorBody, methods: methods), location)
      }
      return getOperatorDefinition(name, operatorBody, location)
    }
  }
}

private final class GluedStart {
  private let location: Locus
  private let isGlued: Bool

  init(_ location: Locus, _ isGlued: Bool) {
    self.location = location
    self.isGlued = isGlued
  }

  func moveGluedStart(_ inner: Expr) throws -> Expr {
    guard isGlued, var locus = inner.location, locus.startLine == location.startLine,
      locus.startColumn == location.startColumn &+ 3
    else { return inner }
    locus.startColumn = location.startColumn
    var props = inner.props
    props.location = locus
    return try mapChildren(Expr(inner.core, props), moveGluedStart)
  }
}

private func getDefinitionLocation(_ item: DefineItem) -> SourceLocation {
  switch item {
  case .definition(let definition): return definition.location
  case .instance(let instance): return instance.location
  }
}

func required<T>(_ value: T?) throws -> T {
  guard let value else { throw TlapmBugError() }
  return value
}
