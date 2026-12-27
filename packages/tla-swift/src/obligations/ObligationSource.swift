import Foundation

private let sourceBuiltins: [String: ObligationBuiltin] = [
  "=>": .implies, "<=>": .equiv, "/\\": .conj, "\\/": .disj, "~": .neg, "=": .eq, "#": .neq,
  "SUBSET": .subset, "UNION": .union, "DOMAIN": .domain, "\\subseteq": .subseteq, "\\in": .mem,
  "\\notin": .notmem, "\\": .setminus, "\\cap": .cap, "\\cup": .cup, "'": .prime,
  "~>": .leadsto, "ENABLED": .enabled, "UNCHANGED": .unchanged, "\\cdot": .cdot,
  "-+->": .actplus, "[]": .boxTrue, "<>": .diamond, "TRUE": .true, "FALSE": .false,
  "BOOLEAN": .boolean, "STRING": .string,
]

private let stepPattern = (try? NSRegularExpression(pattern: "^<(\\d+|\\*|\\+)>([A-Za-z0-9_]*)\\.*$"))!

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

private enum SyntaxSequentStatement {
  case expression(SyntaxExpression)
  case assumeProve(SyntaxAssumeProve)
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

  func getRangeLocus(_ range: SyntaxSourceRange) -> Locus {
    Locus(
      file: file, startLine: range.start.line, startColumn: range.start.column,
      endLine: range.end.line, endColumn: range.end.column + 1)
  }

  func getPointLocus(_ location: SyntaxSourceLocation, _ length: Int) -> Locus {
    Locus(
      file: file, startLine: location.line, startColumn: location.column, endLine: location.line,
      endColumn: location.column + length)
  }

  func getLocus(_ location: SyntaxSourceLocation) -> Locus {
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

  func hasSameSetAsPrevious(_ bounds: [SyntaxBound], _ index: Int) -> Bool {
    index > 0 && bounds[index - 1].set === bounds[index].set
  }

  func convertBounds(_ bounds: [SyntaxBound], _ isExcept: Bool) -> [ObligationBound] {
    bounds.enumerated().map { index, bound in
      if bound.pattern.kind == .tuple {
        obligationFail("Unexpected tuple declaration: use instead the class`E_visit.iter_concrete`")
      }
      let range = bound.pattern.ranges?.first
      return ObligationBound(
        name: bound.pattern.name ?? "", level: .constant,
        domain: hasSameSetAsPrevious(bounds, index)
          ? .ditto : .domain(convertExpression(bound.set, isExcept)),
        location: range.map(getRangeLocus))
    }
  }

  func hasTuple(_ bounds: [SyntaxBound]) -> Bool {
    bounds.contains { $0.pattern.kind == .tuple }
  }

  func getTuplyBounds(_ bounds: [SyntaxBound], _ isExcept: Bool) -> [TuplyBound] {
    bounds.enumerated().map { index, bound in
      let domain = convertExpression(bound.set, isExcept)
      if bound.pattern.kind == .tuple {
        return .tuple(names: bound.pattern.names, domain: domain)
      }
      return .name(
        name: bound.pattern.name ?? "",
        domain: hasSameSetAsPrevious(bounds, index) ? .ditto : .domain(domain))
    }
  }

  func convertStepBounds(_ names: [String], _ bounds: [SyntaxBound]) -> [ObligationBound] {
    if hasTuple(bounds) {
      obligationFail("Unexpected tuple declaration: use instead the class `P_visit.map_concrete`")
    }
    return names.count > 0 ? getUnbounded(names) : convertBounds(bounds, false)
  }

  func expandTuples(_ expanded: Expr, _ location: Locus) -> Expr {
    if !isExpandingTuples {
      obligationFail("Unexpected tuple declaration: use instead the class`E_visit.iter_concrete`")
    }
    expanded.location = location
    return expanded
  }

  func convertExpression(_ expression: SyntaxExpression, _ isExcept: Bool) -> Expr {
    let location = getLocus(expression.location)
    func recurse(_ inner: SyntaxExpression) -> Expr { convertExpression(inner, isExcept) }
    func applyUnary(_ builtin: ObligationBuiltin, _ operand: Expr) -> Expr {
      Expr(.apply(Expr(.internal(builtin)), [operand]), location: location)
    }
    switch expression.kind {
    case .number:
      let numberText: String
      if let text = expression.text {
        numberText = text
      } else if expression.value == expression.value.rounded() {
        numberText = String(Int(expression.value))
      } else {
        numberText = String(expression.value)
      }
      return Expr(.num(numberText, ""), location: location)
    case .decimal:
      let text = expression.text ?? ""
      let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
      return Expr(.num(parts.first ?? "", parts.count > 1 ? parts[1] : ""), location: location)
    case .string:
      return Expr(.string(expression.stringValue ?? ""), location: location)
    case .identifier:
      return convertName(expression.name ?? "", [], location)
    case .apply:
      let op = expression.operatorName ?? expression.name ?? ""
      let converted = expression.args.map(recurse)
      let operatorForm = lookupOperator(op)
      if operatorForm.fixity != .nonfix {
        return Expr(
          .apply(convertOperator(operatorForm.name, nil), converted), location: location)
      }
      return convertName(op, converted, location, expression.argumentCounts)
    case .operatorReference:
      return convertOperator(
        getCanonicalName(expression.operatorName ?? expression.name ?? ""), location)
    case .lambda:
      return Expr(
        .lambda(
          expression.params.map { ObligationParam(name: $0, shape: 0, location: nil) },
          recurse(expression.body!)), location: location)
    case .and, .or:
      let isAnd = expression.kind == .and
      let items = expression.operands.map(recurse)
      if expression.isBulleted == true {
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
    case .prime:
      return applyUnary(.prime, recurse(expression.expression!))
    case .unchanged:
      return applyUnary(.unchanged, recurse(expression.expression!))
    case .enabled:
      return applyUnary(.enabled, recurse(expression.expression!))
    case .ifThenElse:
      return Expr(
        .ifExpr(
          recurse(expression.condition!), recurse(expression.consequent!),
          recurse(expression.alternative!)), location: location)
    case .caseOf:
      return Expr(
        .caseExpr(
          expression.arms.map { (condition: recurse($0.condition), body: recurse($0.body)) },
          expression.other.map(recurse)), location: location)
    case .letIn:
      var converted: [(Locus, Defn)] = []
      for definition in expression.definitions {
        converted.append((getLocus(definition.location), convertDefinition(definition, isExcept)))
      }
      for instance in expression.instances ?? [] {
        converted.append(
          (getLocus(instance.location), convertInstanceDefinition(instance)))
      }
      converted.sort {
        $0.0.startLine < $1.0.startLine
          || ($0.0.startLine == $1.0.startLine && $0.0.startColumn < $1.0.startColumn)
      }
      return Expr(
        .letExpr(converted.map(\.1), recurse(expression.body!)), location: location)
    case .forall, .exists:
      let quantifier: ObligationQuantifier = expression.kind == .forall ? .forall : .exists
      if hasTuple(expression.bounds) {
        let expanded = expandQuant(
          quantifier, getTuplyBounds(expression.bounds, isExcept), recurse(expression.body!))
        return expandTuples(expanded, location)
      }
      return Expr(
        .quant(quantifier, convertBounds(expression.bounds, isExcept), recurse(expression.body!)),
        location: location)
    case .unboundedQuantifier:
      let convertedBody = recurse(expression.body!)
      let quantifier: ObligationQuantifier = expression.quantifier == .forall ? .forall : .exists
      return expression.isTemporal == true
        ? Expr(.tquant(quantifier, expression.names ?? [], convertedBody), location: location)
        : Expr(
          .quant(quantifier, getUnbounded(expression.names ?? []), convertedBody),
          location: location)
    case .choose:
      let pattern = expression.pattern!
      if pattern.kind == .tuple {
        let expanded = expandChoose(
          .choose(domain: expression.set.map(recurse)), pattern.names, recurse(expression.body!))
        return expandTuples(expanded, location)
      }
      return Expr(
        .choose(pattern.name ?? "", expression.set.map(recurse), recurse(expression.body!)),
        location: location)
    case .setEnumeration:
      return Expr(.setEnum(expression.elements.map(recurse)), location: location)
    case .setFilter:
      let bound = expression.bound!
      if bound.pattern.kind == .tuple {
        let expanded = expandChoose(
          .setSt(domain: recurse(bound.set)), bound.pattern.names, recurse(expression.predicate!))
        return expandTuples(expanded, location)
      }
      return Expr(
        .setSt(bound.pattern.name ?? "", recurse(bound.set), recurse(expression.predicate!)),
        location: location)
    case .setMap:
      if hasTuple(expression.bounds) {
        let expanded = expandSetOf(
          recurse(expression.expression!), getTuplyBounds(expression.bounds, isExcept))
        return expandTuples(expanded, location)
      }
      return Expr(
        .setOf(recurse(expression.expression!), convertBounds(expression.bounds, isExcept)),
        location: location)
    case .tuple:
      return Expr(.tuple(expression.elements.map(recurse)), location: location)
    case .functionConstruction:
      if hasTuple(expression.bounds) {
        let expanded = expandFcn(
          getTuplyBounds(expression.bounds, isExcept), recurse(expression.body!))
        return expandTuples(expanded, location)
      }
      return Expr(
        .fcn(convertBounds(expression.bounds, isExcept), recurse(expression.body!)),
        location: location)
    case .functionSet:
      return Expr(
        .arrow(recurse(expression.domain!), recurse(expression.range!)), location: location)
    case .record, .recordSet:
      let converted = expression.fields.map {
        ObligationField(name: $0.name, value: recurse($0.value))
      }
      return expression.kind == .recordSet
        ? Expr(.rect(converted), location: location)
        : Expr(.record(converted), location: location)
    case .except:
      let specs = expression.updates.map { update in
        ExceptSpec(
          trail: update.path.map { point in
            if point.kind == .field {
              return .dot(point.name ?? "")
            }
            return .apply(
              point.args.count == 1
                ? recurse(point.args[0])
                : Expr(.tuple(point.args.map(recurse)), location: location))
          },
          value: convertExpression(update.value, true))
      }
      return Expr(.except(recurse(expression.function!), specs), location: location)
    case .exceptAt:
      return Expr(.at(isExcept), location: location)
    case .enabledVariable:
      obligationFail("Unexpected variable of an instance inside ENABLED")
    case .bracket:
      obligationFail("Unexpected [ without a function or subscript")
    case .functionApplication:
      return Expr(
        .fcnApp(recurse(expression.function!), expression.args.map(recurse)), location: location)
    case .fieldAccess:
      return Expr(.dot(recurse(expression.record!), expression.field ?? ""), location: location)
    case .product:
      return Expr(.product(expression.factors.map(recurse)), location: location)
    case .always, .eventually:
      let isAlways = expression.kind == .always
      let inner = expression.expression!
      if isAlways, inner.kind == .boxAction {
        return Expr(
          .tsub(.box, recurse(inner.action!), recurse(inner.subscript!)), location: location)
      }
      if !isAlways, inner.kind == .angleAction {
        return Expr(
          .tsub(.dia, recurse(inner.action!), recurse(inner.subscript!)), location: location)
      }
      return applyUnary(isAlways ? .boxTrue : .diamond, recurse(inner))
    case .boxAction:
      return Expr(
        .sub(.box, recurse(expression.action!), recurse(expression.subscript!)), location: location)
    case .angleAction:
      return Expr(
        .sub(.dia, recurse(expression.action!), recurse(expression.subscript!)), location: location)
    case .weakFairness, .strongFairness:
      let isWeak = expression.kind == .weakFairness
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
          isWeak ? .weak : .strong, moveGluedStart(recurse(expression.subscript!)),
          recurse(expression.action!)), location: location)
    case .label:
      return Expr(
        .parens(
          recurse(expression.body!),
          .nlabel(
            expression.name ?? "", expression.params,
            expression.head.map(getRangeLocus))),
        location: location)
    case .selection:
      return recurse(expression.expression!)
    case .subexpression:
      guard let head = expression.selectors.first, head.kind == .name else {
        obligationFail("Unexpected subexpression reference")
      }
      let op = Expr(.opaque(head.name ?? ""), location: location)
      let base =
        head.args.isEmpty ? op : Expr(.apply(op, head.args.map(recurse)), location: location)
      let converted: [ObligationSelector] = expression.selectors.dropFirst().map { selector in
        switch selector.kind {
        case .name:
          return .label(getCanonicalName(selector.name ?? ""), selector.args.map(recurse))
        case .operand:
          switch selector.operand {
          case .openTuple: return .left
          case .closeTuple: return .right
          case .number(let value): return .number(value)
          case nil: return .number(0)
          }
        case .bound:
          return .instance(selector.args.map(recurse))
        case .at:
          return .at
        case .colon:
          return .down
        }
      }
      return Expr(.bang(base, converted), location: location)
    }
  }

  func convertInstance(_ instance: SyntaxInstance) -> InstanceDefinition {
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

  func convertInstanceDefinition(_ instance: SyntaxInstance, _ isExcept: Bool = false) -> Defn {
    let location = getLocus(instance.location)
    let name = instance.name ?? ""
    return Defn(kind: .instance(name, convertInstance(instance)), location: location)
  }

  func convertDefinition(_ definition: SyntaxDefinition, _ isExcept: Bool = false) -> Defn {
    let location = getLocus(definition.location)
    let name =
      definition.kind == .operatorDef && definition.params.count == 1 && definition.name == "-"
      ? "-." : getCanonicalName(definition.name)
    let body = convertExpression(definition.body, isExcept)
    if definition.kind == .function {
      if hasTuple(definition.bounds) {
        let expanded = expandTuples(
          expandFcn(getTuplyBounds(definition.bounds, isExcept), body), location)
        return getOperatorDefinition(name, expanded, location)
      }
      return getOperatorDefinition(
        name, Expr(.fcn(convertBounds(definition.bounds, isExcept), body), location: location),
        location)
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

  func convertNewSymbol(_ symbol: SyntaxNewSymbol) -> Hyp {
    let location = getLocus(symbol.location)
    if symbol.level == .variable {
      return Hyp(kind: .flex(symbol.name), location: location)
    }
    let level: ObligationLevel
    switch symbol.level {
    case .constant: level = .constant
    case .state: level = .state
    case .action: level = .action
    case .temporal: level = .temporal
    case .variable: level = .constant
    }
    return Hyp(
      kind: .fresh(
        name: symbol.name, shape: symbol.arity, level: level,
        domain: symbol.set.map { convertExpression($0, false) },
        domainVisibility: .visible),
      location: location)
  }

  func convertSequent(_ statement: SyntaxSequentStatement) -> Sequent {
    switch statement {
    case .expression(let expression):
      return Sequent(context: [], active: convertExpression(expression, false))
    case .assumeProve(let assumeProve):
      return Sequent(
        context: assumeProve.assumptions.map { assumption in
          switch assumption {
          case .newSymbol(let symbol):
            return convertNewSymbol(symbol)
          case .assumeProve(let nested):
            let expression = getLabeled(
              Expr(
                .sequent(convertSequent(.assumeProve(nested))),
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
  }

  func getLabeled(_ expression: Expr, _ label: SyntaxAssumeProveLabel?) -> Expr {
    guard let label else { return expression }
    return Expr(
      .parens(expression, .xlabel(label.name, [])),
      location: getLocus(label.location))
  }

  func convertFactLabel(_ expression: SyntaxExpression) -> Expr {
    if expression.kind == .label, expression.params.isEmpty {
      return getLabeled(
        convertExpression(expression.body!, false),
        SyntaxAssumeProveLabel(name: expression.name ?? "", location: expression.location))
    }
    return convertExpression(expression, false)
  }

  func convertFact(_ fact: SyntaxFact) -> Expr {
    switch fact {
    case .moduleFact:
      obligationFail("MODULE facts in proof obligations are not supported")
    case .expression(let expression):
      let converted = convertExpression(expression, false)
      if case .bang(let inner, let selectors) = converted.kind, selectors.isEmpty {
        return inner
      }
      return converted
    }
  }

  func convertDef(_ fact: SyntaxFact) -> UseDef {
    switch fact {
    case .moduleFact(let name, _):
      return UseDef(kind: .dvar(name), location: nil)
    case .expression(let expression):
      let location = getLocus(expression.location)
      if expression.kind == .identifier {
        return UseDef(kind: .dvar(getCanonicalName(expression.name ?? "")), location: location)
      }
      if expression.kind == .operatorReference {
        return UseDef(
          kind: .dvar(getCanonicalName(expression.operatorName ?? expression.name ?? "")),
          location: location)
      }
      obligationFail("This DEF clause in proof obligations is not supported")
    }
  }

  func convertUsable(_ use: SyntaxUseOrHide) -> Usable {
    Usable(facts: use.facts.map(convertFact), defs: use.defs.map(convertDef))
  }

  func getStepNumber(
    _ token: NSTextCheckingResult?, _ source: String, _ level: Int
  ) -> StepNumber {
    guard let token else { return .unnamed(level: level, id: getUnique(counter)) }
    let ns = source as NSString
    let labelRange = token.range(at: 2)
    let label = labelRange.location != NSNotFound ? ns.substring(with: labelRange) : ""
    if !label.isEmpty {
      return .named(level: level, label: label, isAnonymous: false)
    }
    return .unnamed(level: level, id: getUnique(counter))
  }

  func convertProof(_ proof: SyntaxProof?, _ level: Int, _ enclosing: Locus?) -> Proof {
    guard let proof else {
      return Proof(.omitted(.implicit), props: ProofProps(location: enclosing))
    }
    switch proof.kind {
    case .obvious:
      let location = proof.keyword.map(getRangeLocus) ?? getLocus(proof.location)
      return Proof(
        .obvious,
        props: ProofProps(
          location: location,
          method: pragmas.methods[ObjectIdentifier(proof)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(proof)] != nil))
    case .omitted:
      let location = proof.keyword.map(getRangeLocus) ?? getLocus(proof.location)
      return Proof(.omitted(.explicit), props: ProofProps(location: location))
    case .by:
      let use = SyntaxUseOrHide(
        kind: .use, isOnly: proof.isOnly, facts: proof.facts, defs: proof.defs,
        keyword: proof.keyword!, location: proof.location)
      return Proof(
        .by(usable: convertUsable(use), isOnly: proof.isOnly),
        props: ProofProps(
          location: getRangeLocus(proof.keyword!),
          step: .unnamed(level: level, id: 0),
          method: pragmas.methods[ObjectIdentifier(proof)],
          isSuppressed: pragmas.suppressions[ObjectIdentifier(proof)] != nil))
    case .steps:
      let proofSteps = proof.steps
      let tokens = proofSteps.map { step -> NSTextCheckingResult? in
        stepPattern.firstMatch(
          in: step.token, range: NSRange(location: 0, length: step.token.utf16.count))
      }
      var stepLevel = level
      if let first = tokens.first, let regex = first {
        let ns = proofSteps[0].token as NSString
        let firstText = regex.range(at: 1).location != NSNotFound
          ? ns.substring(with: regex.range(at: 1)) : ""
        if !firstText.isEmpty && firstText != "*" && firstText != "+" {
          stepLevel = Int(firstText) ?? level
        }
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

  func getFactLocation(_ fact: SyntaxFact) -> SyntaxSourceLocation? {
    switch fact {
    case .expression(let expression): return expression.location
    case .moduleFact(_, let location): return location
    }
  }

  func getUseLocus(_ use: SyntaxUseOrHide) -> Locus? {
    mergeLoci(
      getRangeLocus(use.keyword),
      use.defs.last.flatMap(getFactLocation).map(getLocus))
  }

  func convertStep(_ step: SyntaxProofStep, _ number: StepNumber, _ level: Int) -> Step {
    let head = getRangeLocus(step.head)
    let body = step.body
    func withProof(_ make: (Proof) -> StepKind) -> Step {
      let proof = convertProof(step.proof, level + 1, head)
      return Step(
        make(proof),
        props: ProofProps(location: mergeLoci(head, proof.location), step: number))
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
    case .useOrHide:
      let use = body.useOrHide!
      let location = mergeLoci(
        getRangeLocus(use.keyword), getUseLocus(use))
      if use.kind == .use {
        return Step(
          .use(usable: convertUsable(use), isOnly: use.isOnly),
          props: ProofProps(
            location: location,
            step: number,
            method: pragmas.methods[ObjectIdentifier(body)],
            isSuppressed: pragmas.suppressions[ObjectIdentifier(body)] != nil))
      }
      return Step(
        .hide(usable: convertUsable(use)), props: ProofProps(location: location, step: number))
    case .instance:
      obligationFail("Unexpected keyword INSTANCE")
    case .define:
      let definitions: [Defn] = body.definitions.map { item in
        switch item {
        case .definition(let definition): return convertDefinition(definition)
        case .instance(let instance): return convertInstanceDefinition(instance)
        }
      }
      return Step(
        .define(definitions: definitions), props: ProofProps(location: head, step: number))
    case .have:
      return withStepMethod(.have(expression: convertExpression(body.expression!, false)))
    case .take:
      return withStepMethod(.take(bounds: convertStepBounds(body.names, body.bounds)))
    case .witness:
      return withStepMethod(
        .witness(expressions: body.expressions.map { convertExpression($0, false) }))
    case .pick:
      let convertedBounds = convertStepBounds(body.names, body.bounds)
      let expression = convertExpression(body.body!, false)
      return withProof { .pick(bounds: convertedBounds, expression: expression, proof: $0) }
    case .caseOf:
      let converted = convertExpression(body.expression!, false)
      return withProof { .pcase(expression: converted, proof: $0) }
    case .assertion:
      let statement: SyntaxSequentStatement
      switch body.statement! {
      case .expression(let expression): statement = .expression(expression)
      case .assumeProve(let assumeProve): statement = .assumeProve(assumeProve)
      }
      let sequent = convertSequent(statement)
      return withProof {
        body.isSuffices
          ? .suffices(sequent: sequent, proof: $0)
          : .assert(sequent: sequent, proof: $0)
      }
    case .qed:
      obligationFail("QED in the middle of a proof")
    }
  }

  func convertModule(_ module: SyntaxModule) -> Mule {
    Mule(
      name: module.name,
      extendees: module.extends,
      extendeeLocations: module.extendsRanges.map(getRangeLocus),
      body: module.units.map(convertUnit),
      isImportant: false,
      isStandard: nil,
      depth: nil,
      location: getLocus(module.location))
  }

  func convertUnit(_ unit: SyntaxModuleUnit) -> ModuleUnit {
    switch unit.kind {
    case .constants:
      let location =
        unit.declarations.first?.location ?? unit.location
      return ModuleUnit(
        kind: .constants(
          unit.declarations.map { (name: getCanonicalName($0.name), shape: $0.arity) }),
        location: getLocus(location))
    case .recursive:
      return ModuleUnit(
        kind: .recursives(
          unit.declarations.map { (name: getCanonicalName($0.name), shape: $0.arity) }),
        location: getLocus(unit.location))
    case .variables:
      let location = unit.declarations.first?.location ?? unit.location
      return ModuleUnit(
        kind: .variables(unit.declarations.map(\.name)), location: getLocus(location))
    case .definition:
      let definition = unit.definition!
      return ModuleUnit(
        kind: .definition(
          definition: convertDefinition(definition), whereDefined: .user, visibility: .hidden,
          isLocal: definition.isLocal),
        location: getLocus(definition.location))
    case .instance:
      let instance = unit.instance!
      let location = getLocus(instance.location)
      if instance.name == nil {
        return ModuleUnit(
          kind: .anoninst(instance: convertInstance(instance), isLocal: instance.isLocal),
          location: location)
      }
      return ModuleUnit(
        kind: .definition(
          definition: convertInstanceDefinition(instance), whereDefined: .user,
          visibility: .hidden, isLocal: instance.isLocal),
        location: getRangeLocus(instance.instanceRange))
    case .assumption:
      let assumption = unit.assumption!
      var converted = convertExpression(assumption.expression, false)
      if let method = pragmas.methods[ObjectIdentifier(assumption.expression)] {
        converted = placeAt(.with(converted, method), from: converted)
      }
      return ModuleUnit(
        kind: .axiom(name: assumption.name, expression: converted),
        location: getLocus(assumption.location))
    case .theorem:
      let theorem = unit.theorem!
      let location = getLocus(theorem.location)
      let statement: SyntaxSequentStatement
      switch theorem.statement {
      case .expression(let expression): statement = .expression(expression)
      case .assumeProve(let assumeProve): statement = .assumeProve(assumeProve)
      }
      var sequent = convertSequent(statement)
      if let method = pragmas.methods[ObjectIdentifier(theorem.statement.statementOwner)] {
        sequent.active = placeAt(.with(sequent.active, method), from: sequent.active)
      }
      let proofLocation = Locus(
        file: location.file, startLine: location.endLine, startColumn: location.endColumn,
        endLine: location.endLine, endColumn: location.endColumn)
      return ModuleUnit(
        kind: .theorem(
          name: theorem.name, sequent: sequent, axiomCount: 0,
          proof: convertProof(theorem.proof, 0, proofLocation)),
        location: location)
    case .use:
      let use = unit.use!
      let suppressPragma = pragmas.suppressions[ObjectIdentifier(use)]
      let location = mergeLoci(
        suppressPragma?.location, getUseLocus(use))
      return ModuleUnit(
        kind: .mutate(
          mode: use.kind == .use ? .use : .hide,
          usable: convertUsable(use)),
        location: location)
    case .module:
      var converted = convertModule(unit.module!)
      converted.isImportant = true
      return ModuleUnit(kind: .submod(converted), location: nil)
    }
  }
}

private extension SyntaxTheoremStatement {
  var statementOwner: AnyObject {
    switch self {
    case .expression(let expression): return expression
    case .assumeProve(let assumeProve): return assumeProve
    }
  }
}

func createModuleConverter(
  _ pragmas: Pragmas, _ text: String, _ counter: Counter, _ isExpandingTuples: Bool
) -> (SyntaxModule) -> Mule {
  let converter = SourceConverter(pragmas, text, counter, isExpandingTuples)
  return converter.convertModule
}

func unsafeShiftExpr(_ amount: Int, _ expression: Expr) -> Expr {
  (try? shiftExpr(amount, expression)) ?? expression
}
func unsafeSubstituteExpr(_ substitution: Substitution, _ expression: Expr) -> Expr {
  (try? substituteExpr(substitution, expression)) ?? expression
}
func unsafeSubstituteExprs(_ substitution: Substitution, _ expressions: [Expr]) -> [Expr] {
  (try? substituteExprs(substitution, expressions)) ?? expressions
}
func unsafeSubstituteDefn(_ substitution: Substitution, _ definition: Defn) -> Defn {
  (try? substituteDefn(substitution, definition)) ?? definition
}
func unsafeSubstituteSequent(_ substitution: Substitution, _ sequent: Sequent) -> Sequent {
  (try? substituteSequent(substitution, sequent)) ?? sequent
}
func unsafeIsEqualExpr(_ left: Expr, _ right: Expr) -> Bool {
  (try? isEqualExpr(left, right)) ?? false
}
func unsafeGetExprLevel(_ scope: ObligationScope?, _ expression: Expr) -> Int {
  (try? getExprLevel(scope, expression)) ?? 0
}
