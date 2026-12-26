import Foundation

enum SelectorOp: Equatable {
  case number(Int)
  case name
  case null
  case openTuple
  case closeTuple
  case colon
  case at
}

struct SelectorItem {
  var op: SelectorOp
  var name: String
  var args: [SyntaxExpression]?
  var location: SanyLocation? = nil
  var argsLocation: SanyLocation? = nil
}

struct SelectorGenerator {
  var version: String? = nil
  var resolveSymbol: (String) -> SymbolNode?
  var resolveSynonym: (String) -> String
  var generateExpression: (SyntaxExpression) -> ExprNode
  var generateArgument: (SymbolNode, Int, SyntaxExpression, SanyLocation) -> ExprOrOpArgNode
  var createOpAppl: (SymbolNode, [ExprOrOpArgNode], SanyLocation) -> OpApplNode
  var createOpArg: (SymbolNode, SanyLocation) -> OpArgNode
  var createFormalParam: (String, Int, SanyLocation?) -> FormalParamNode
  var createLambda: ([FormalParamNode], ExprNode, SanyLocation) -> OpDefNode
  var copySubstIn: (SubstInNode, ExprNode) -> SubstInNode
  var getBuiltin: (String) -> OpDefNode
  var addError: (SanyLocation, String) -> OpApplNode
  var isOutOfLabelScope: (LabelNode) -> Bool
  var isOutOfClauseScope: (AssumeProveNode, Int) -> Bool
}

private let proofStepOperators: [String: String] = [
  "$Qed": "QED step", "$Pfcase": "CASE", "$Have": "HAVE", "$Take": "TAKE",
  "$Pick": "PICK", "$Witness": "WITNESS", "$Suffices": "SUFFICES",
]

private func selectorGetNameParts(_ name: String) -> [String] {
  if name.count > 3 && name.hasSuffix("!!!") {
    return selectorGetNameParts(String(name.dropLast(3))) + ["!!"]
  }
  let parts = name.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
  return parts.contains(where: \.isEmpty) ? [name] : parts
}

func getSelectorItems(_ expression: SyntaxExpression) -> [SelectorItem]? {
  switch expression.kind {
  case .identifier:
    return selectorGetNameParts(expression.name ?? "").map {
      SelectorItem(op: .name, name: $0, args: nil)
    }
  case .apply:
    let parts = selectorGetNameParts(expression.operatorName ?? "")
    let counts = expression.argumentCounts
      ?? parts.enumerated().map { index, _ in index == parts.count - 1 ? expression.args.count : 0 }
    var cursor = 0
    var items: [SelectorItem] = []
    for (index, name) in parts.enumerated() {
      let count = index < counts.count ? counts[index] : 0
      let end = min(cursor + count, expression.args.count)
      let args = cursor < end ? Array(expression.args[cursor..<end]) : []
      cursor = end
      items.append(SelectorItem(op: .name, name: name, args: args.isEmpty ? nil : args))
    }
    return items
  case .subexpression:
    let ranges = expression.selectorRanges ?? []
    let argRanges = expression.argumentRanges ?? []
    return expression.selectors.enumerated().map { index, selector in
      let location = index < ranges.count ? selectorLocation(ranges[index]) : nil
      let argsLocation = index < argRanges.count ? argRanges[index].flatMap(selectorLocation) : nil
      switch selector.kind {
      case .name:
        return SelectorItem(
          op: .name, name: selector.name ?? "",
          args: selector.args.isEmpty ? nil : selector.args,
          location: location, argsLocation: argsLocation)
      case .operand:
        let name: String
        let op: SelectorOp
        switch selector.operand {
        case .number(let value): name = String(value); op = .number(value)
        case .openTuple: name = "<<"; op = .openTuple
        case .closeTuple: name = ">>"; op = .closeTuple
        case nil: name = ""; op = .number(0)
        }
        return SelectorItem(
          op: op, name: name, args: nil, location: location, argsLocation: argsLocation)
      case .bound:
        return SelectorItem(
          op: .null, name: "!(...)", args: selector.args,
          location: location, argsLocation: argsLocation)
      case .at:
        return SelectorItem(
          op: .at, name: "@", args: nil, location: location, argsLocation: argsLocation)
      case .colon:
        return SelectorItem(
          op: .colon, name: ":", args: nil, location: location, argsLocation: argsLocation)
      }
    }
  default:
    return nil
  }
}

private func selectorLocation(_ range: SyntaxSourceRange) -> SanyLocation {
  SanyLocation(
    file: range.module, beginLine: range.start.line, beginColumn: range.start.column,
    endLine: range.end.line, endColumn: range.end.column)
}

func isGeneralId(_ items: [SelectorItem]) -> Bool {
  guard let last = items.last else { return false }
  return last.op != .name || last.args == nil
}

private func getSelectorItemName(_ item: SelectorItem) -> String {
  if case .number = item.op { return "argument selector \(item.name)" }
  return item.name
}

private func getArgNumber(_ selector: SelectorOp, _ arity: Int) -> Int {
  switch selector {
  case .number(let number): return number > 0 && number <= arity ? number : -1
  case .openTuple: return arity > 0 ? 1 : -1
  case .closeTuple: return arity == 2 ? 2 : -1
  default: return -1
  }
}

private enum SelectorMode {
  case findingOpName
  case followingLabels
  case findingSubExpr
}

private struct SelectorWalk {
  var name: String? = nil
  var nameLocation: SanyLocation? = nil
  var node: SemanticNode? = nil
  var index: Int = 0
  var mode: SelectorMode = .findingOpName
  var previousMode: SelectorMode? = nil
  var letInContext: SanyContext? = nil
  var definitionArityFound: Int = 0
  var definitionArgs: [ExprOrOpArgNode] = []
  var isInSuffices: Bool = false
}

private func isDeclarationLike(_ node: SymbolNode) -> Bool {
  switch node {
  case .opDecl, .formalParam: return true
  case .opDef(let definition):
    return definition.defKind == .builtIn || definition.defKind == .numberedProofStep
  default: return false
  }
}

private func isSelectorSymbol(_ node: SemanticNode) -> Bool {
  if case .symbol = node { return true }
  return false
}

private func selectorSymbol(_ node: SemanticNode) -> SymbolNode? {
  if case .symbol(let symbol) = node { return symbol }
  return nil
}

private func getQuantifierSymbols(_ node: OpApplNode) -> [FormalParamNode] {
  if let bounded = node.bounded, !bounded.isEmpty { return bounded.flatMap { $0 } }
  return node.unbounded ?? []
}

private func extendSelectorLocation(
  _ name: SanyLocation?, _ part: SanyLocation
) -> SanyLocation {
  guard let name else { return part }
  return SanyLocation(
    file: name.file, beginLine: name.beginLine, beginColumn: name.beginColumn,
    endLine: part.endLine, endColumn: part.endColumn)
}

private func selectorNodeLocation(_ node: SemanticNode) -> SanyLocation {
  switch node {
  case .symbol(let symbol): return symbolMessageLocation(symbol).sanyLocation ?? BUILTIN_LOCATION
  case .levelNode(let level): return levelNodeLocation(level)
  case .topLevel, .proofPart: return BUILTIN_LOCATION
  }
}

private extension SanyMessageLocation {
  var sanyLocation: SanyLocation? {
    if case .location(let value) = self { return value }
    return nil
  }
}

private func levelNodeLocation(_ node: LevelNode) -> SanyLocation {
  switch node {
  case .expr(.expr(let expr)): return exprNodeLocation(expr)
  case .expr(.opArg(let arg)): return arg.location
  case .assumeProve(let node): return node.location
  case .newSymb(let node): return node.location
  }
}

private func exprNodeLocation(_ node: ExprNode) -> SanyLocation {
  switch node {
  case .opAppl(let node): return node.location
  case .numeral(let node): return node.location
  case .string(let node): return node.location
  case .decimal(let node): return node.location
  case .letIn(let node): return node.location
  case .label(let node): return node.location
  case .at(let node): return node.location
  case .substIn(let node): return node.location
  }
}

private func levelNodeIsAbsent(_ node: SemanticNode?) -> Bool {
  guard let node else { return true }
  switch node {
  case .levelNode(let level): return isAbsent(level)
  case .symbol(let symbol):
    if case .opDef(let definition) = symbol { return isAbsent(definition.body) }
    return false
  default: return false
  }
}

private func isSymbolNode(_ node: SemanticNode) -> Bool {
  if case .symbol = node { return true }
  return false
}

private func semanticSymbolKind(_ node: SemanticNode) -> SymbolNode? {
  if case .symbol(let symbol) = node { return symbol }
  return nil
}

private func selectorBodyOf(_ node: SemanticNode) -> SemanticNode? {
  switch node {
  case .levelNode(let level):
    return .levelNode(level)
  case .symbol(let symbol):
    switch symbol {
    case .opDef(let definition):
      return definition.body.map { .levelNode(.expr(.expr($0))) }
    case .thmOrAssumpDef(let definition):
      return .levelNode(definition.body)
    default: return nil
    }
  default: return nil
  }
}

private func symbolLabels(_ node: SemanticNode) -> [String: LabelNode] {
  guard let symbol = semanticSymbolKind(node) else { return [:] }
  switch symbol {
  case .opDef(let definition): return definition.labels
  case .thmOrAssumpDef(let definition): return definition.labels
  default: return [:]
  }
}

private func symbolParams(_ node: SemanticNode) -> [FormalParamNode]? {
  guard let symbol = semanticSymbolKind(node) else { return nil }
  switch symbol {
  case .opDef(let definition): return definition.params
  case .thmOrAssumpDef(let definition): return definition.params
  default: return nil
  }
}

private func nodeIsAssumeProve(_ node: SemanticNode) -> AssumeProveNode? {
  if case .levelNode(.assumeProve(let assume)) = node { return assume }
  return nil
}

private func nodeIsNewSymb(_ node: SemanticNode) -> NewSymbNode? {
  if case .levelNode(.newSymb(let new)) = node { return new }
  return nil
}

func createSelectorResolver(
  _ generator: SelectorGenerator
) -> ([SelectorItem], Int, Bool, Bool, SanyLocation) -> SemanticNode {
  { items, expectedArity, isFact, isDef, location in
    var substInPrefix: [SubstInNode] = []
    var params: [FormalParamNode] = []
    var allArgs: [ExprOrOpArgNode] = []
    var walk = SelectorWalk()

    func getItemLocation() -> SanyLocation {
      items[walk.index].location ?? location
    }
    func getArgs(_ item: SelectorItem) -> [SyntaxExpression] {
      item.args ?? []
    }
    func error(_ message: String, at errorLocation: SanyLocation? = nil) -> SemanticNode {
      return .levelNode(.expr(.expr(.opAppl(generator.addError(errorLocation ?? getItemLocation(), message)))))
    }
    func nodeLevel(_ node: SemanticNode) -> LevelNode? {
      if case .levelNode(let level) = node { return level }
      return nil
    }
    func nodeOpAppl(_ node: SemanticNode) -> OpApplNode? {
      if case .levelNode(.expr(.expr(.opAppl(let app)))) = node { return app }
      return nil
    }
    func nodeOpArg(_ node: SemanticNode) -> OpArgNode? {
      if case .levelNode(.expr(.opArg(let arg))) = node { return arg }
      return nil
    }
    func nodeLabel(_ node: SemanticNode) -> LabelNode? {
      if case .levelNode(.expr(.expr(.label(let label)))) = node { return label }
      return nil
    }
    func nodeOpDef(_ node: SemanticNode) -> OpDefNode? {
      if case .symbol(.opDef(let definition)) = node { return definition }
      return nil
    }
    func nodeThmOrAssump(_ node: SemanticNode) -> ThmOrAssumpDefNode? {
      if case .symbol(.thmOrAssumpDef(let definition)) = node { return definition }
      return nil
    }
    func nodeModule(_ node: SemanticNode) -> ModuleNode? {
      if case .symbol(.module(let module)) = node { return module }
      return nil
    }
    func setNode(_ node: LevelNode) { walk.node = .levelNode(node) }
    func setNode(_ symbol: SymbolNode) { walk.node = .symbol(symbol) }
    func setNode(_ node: SemanticNode) { walk.node = node }

    while walk.index < items.count {
      let item = items[walk.index]
      if ((item.op != .name && item.op != .null) || expectedArity != 0),
        item.args != nil
      {
        return error("Selector `\(item.name)' should not have argument(s).")
      }
      switch walk.mode {
      case .findingOpName:
        var symbol: SymbolNode? = nil
        var newName: String? = nil
        var collectedArgs: [SyntaxExpression] = []
        while symbol == nil && walk.index < items.count {
          let current = items[walk.index]
          let synonym = current.op == .name ? generator.resolveSynonym(current.name) : ""
          newName =
            current.op == .name
            ? (walk.name == nil ? synonym : "\(walk.name!)!\(synonym)") : nil
          if walk.name == nil && current.op != .name {
            return error("Need name or step number here, not `\(current.name)'.")
          }
          if let newName {
            symbol =
              walk.letInContext == nil
              ? generator.resolveSymbol(newName)
              : getContextSymbol(walk.letInContext!, newName)
          }
          if symbol == nil {
            if let newName {
              walk.name = newName
              walk.nameLocation = extendSelectorLocation(walk.nameLocation, getItemLocation())
            }
            collectedArgs.append(contentsOf: getArgs(current))
            walk.index += 1
          }
        }
        if symbol == nil && generator.version == "1.7.4" {
          let lastIndex = items.count - 1
          return error(
            "Unknown operator: `\(getSelectorItemName(items[lastIndex]))'.",
            at: items[lastIndex].location ?? location)
        }
        guard let foundSymbol = symbol else {
          return error(
            "Unknown operator: `\(walk.name ?? "")'.",
            at: walk.nameLocation ?? location)
        }
        if nodeModule(.symbol(foundSymbol)) != nil {
          return error("Module name (\(items[walk.index].name)) not allowed here.")
        }
        setNode(foundSymbol)
        walk.nameLocation = extendSelectorLocation(walk.nameLocation, getItemLocation())
        walk.name = newName
        if isDeclarationLike(foundSymbol) && items.count != 1 {
          return error("Cannot take subexpression of `\(walk.name ?? "")'.")
        }
        let nodeArity = getSymbolArity(foundSymbol)
        if expectedArity == 0 {
          collectedArgs.append(contentsOf: getArgs(items[walk.index]))
          if walk.definitionArityFound + collectedArgs.count != nodeArity {
            return error(
              "The operator \(walk.name ?? "") requires \(nodeArity - walk.definitionArityFound) arguments.",
              at: items[walk.index].argsLocation ?? location)
          }
          for (argumentIndex, argument) in collectedArgs.enumerated() {
            walk.definitionArgs.append(
              generator.generateArgument(
                foundSymbol, argumentIndex + walk.definitionArityFound, argument,
                getItemLocation()))
          }
        }
        walk.definitionArityFound = nodeArity
        if case .opDef(let definition) = foundSymbol, definition.defKind == .moduleInstance {
          if walk.index == items.count - 1 && !(isDef || isFact) {
            return error("Operator name \(walk.name ?? "") is incomplete.")
          }
        } else {
          let isDefinition: Bool = {
            if case .opDef(let node) = foundSymbol {
              return node.defKind == .userDefined
            }
            if case .thmOrAssumpDef = foundSymbol { return true }
            return false
          }()
          if case .opDef(let node) = foundSymbol, node.defKind == .userDefined,
            !node.isDefined, items.count != 1
          {
            return error("Subexpression of  `\(walk.name ?? "")' used inside the operator's definition.")
          }
          if walk.index != items.count - 1 && isDefinition {
            params.append(contentsOf: symbolParams(walk.node!) ?? [])
            walk.name = nil
            walk.nameLocation = nil
            walk.mode = items[walk.index + 1].op == .name ? .followingLabels : .findingSubExpr
            allArgs.append(contentsOf: walk.definitionArgs)
            walk.definitionArityFound = 0
            walk.definitionArgs = []
            var body = selectorBodyOf(walk.node!)
            while let level = nodeLevel(body ?? .levelNode(.expr(.opArg(OpArgNode(id: 0, op: foundSymbol, location: location))))),
              case .expr(.expr(.substIn(let subst))) = level
            {
              substInPrefix.append(subst)
              body = .levelNode(subst.body)
            }
            if walk.mode == .findingSubExpr { walk.node = body }
          }
        }
        walk.previousMode = .findingOpName
      case .followingLabels:
        let owner = walk.node
        var label: LabelNode? = nil
        if let owner {
          label = symbolLabels(owner)[item.name]
          if label == nil {
            label = nodeLabel(owner)?.labels[item.name]
          }
        }
        guard let label else {
          return error("Cannot find label `\(item.name)'.")
        }
        walk.node = .levelNode(.expr(.expr(.label(label))))
        if generator.isOutOfLabelScope(label) {
          return error(
            "Accessing subexpression labeled `\(item.name)' of ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope.")
        }
        if expectedArity == 0 {
          if label.params.count != getArgs(item).count {
            return error("Label `\(item.name)' used with wrong number of arguments.")
          }
          for argument in getArgs(item).map(generator.generateExpression) {
            allArgs.append(.expr(argument))
          }
        }
        params.append(contentsOf: label.params)
        if walk.index < items.count - 1 && items[walk.index + 1].op != .name {
          walk.mode = .findingSubExpr
        }
        if walk.mode == .findingSubExpr { setNode(label.body) }
        walk.previousMode = .followingLabels
      case .findingSubExpr:
        let node = walk.node
        func addNonexistentError() -> SemanticNode {
          error("Nonexistent operand specified by `\(getSelectorItemName(item))'.")
        }
        if item.op == .colon {
          let isAllowed =
            walk.previousMode != .findingSubExpr
            && ((walk.index == items.count - 1 && walk.previousMode == .findingOpName)
              || (walk.index < items.count - 1 && items[walk.index + 1].op == .name))
          if !isAllowed {
            return error(
              "`!:' can be used only after a name and either at the end after an\noperator name or before an operator name.")
          }
        } else if node == nil || levelNodeIsAbsent(node!) {
          return error(
            "Subexpression selection failed, probably due to an error in the selected expression.")
        } else if let letIn = node.flatMap(selectorLetBody) {
          if getArgNumber(item.op, 1) != 1 {
            return error("A LET/IN expression has only one operand.")
          }
          walk.node = .levelNode(.expr(.expr(letIn.body)))
        } else if let app = nodeOpAppl(node!) {
          let `operator` = app.operator
          let operands = app.operands
          var isUserOperator = false
          switch `operator` {
          case .formalParam: isUserOperator = true
          case .opDecl(let declaration):
            isUserOperator = declaration.declKind == CONSTANT_DECL_KIND
          case .opDef(let definition):
            isUserOperator = definition.defKind == .userDefined
          default: break
          }
          let isPair: (ExprOrOpArgNode?) -> OpApplNode? = { operand in
            if case .expr(.opAppl(let pair)) = operand, pair.operator.name == "$Pair" {
              return pair
            }
            return nil
          }
          let operandNumber = getArgNumber(item.op, operands.count)
          if isUserOperator {
            let number = getArgNumber(item.op, getSymbolArity(`operator`))
            if number == -1 { return addNonexistentError() }
            walk.node = operands[number - 1].map { semanticNode($0) }
          } else if case .opDef(let definition) = `operator`,
            definition.defKind == .builtIn, app.nullKind != .null
          {
            if definition.name == "$RcdConstructor" || definition.name == "$SetOfRcds" {
              if operandNumber == -1 { return addNonexistentError() }
              let operand = operands[operandNumber - 1]
              guard let pair = isPair(operand) else {
                return error("Internal error: Expecting $Pair and didn't find it.")
              }
              walk.node = pair.operands[1].map { semanticNode($0) }
            } else if definition.name == "$Case" {
              if walk.index == items.count - 1 {
                return error("Subexpression of CASE must have form !i!j.")
              }
              if operandNumber == -1 { return addNonexistentError() }
              let operand = operands[operandNumber - 1]
              guard let pair = isPair(operand) else {
                return error("Internal error: Expecting $Pair and didn't find it.")
              }
              walk.index += 1
              let number = getArgNumber(items[walk.index].op, 2)
              if number == -1 {
                return error(
                  "Second selector for CASE subexpression must specify  one of two operands.")
              }
              walk.node = pair.operands[number - 1].map { semanticNode($0) }
              if walk.node == nil || levelNodeIsAbsent(walk.node) {
                return error("Selecting OTHER in a CASE statement.")
              }
            } else if definition.name == "$Except" {
              if operandNumber > 1 {
                return error("Selecting subexpression of an EXCEPT not yet implemented.")
              }
              if operandNumber == -1 { return addNonexistentError() }
              walk.node = operands[operandNumber - 1].map { semanticNode($0) }
            } else if (app.bounded?.isEmpty ?? true) && (app.unbounded?.isEmpty ?? true) {
              if operandNumber == -1 { return addNonexistentError() }
              walk.node = operands[operandNumber - 1].map { semanticNode($0) }
            } else if item.op == .null || item.op == .at {
              let symbols = getQuantifierSymbols(app)
              params.append(contentsOf: symbols)
              if item.op == .null {
                if getArgs(item).count != symbols.count {
                  return error(
                    "Selector with \(getArgs(item).count) argument(s) used for quantifier with \(symbols.count) bound identifier(s).")
                }
                for argument in getArgs(item).map(generator.generateExpression) {
                  allArgs.append(.expr(argument))
                }
              }
              walk.node = operands.first.flatMap { $0 }.map { semanticNode($0) }
            } else {
              let number = getArgNumber(item.op, app.ranges.count)
              if number == -1 { return addNonexistentError() }
              walk.node = .levelNode(.expr(.expr(.opAppl(app))))
              walk.node = semanticNode(app.ranges[number - 1])
            }
          } else {
            return error(
              "Choosing operand `\(getSelectorItemName(item))' of subexpression with no operands.")
          }
        } else if let assume = node.flatMap(nodeIsAssumeProve) {
          if assume.isSuffices && !walk.isInSuffices {
            if getArgNumber(item.op, 1) != 1 {
              return error("Accessing non-existent subexpression of a SUFFICES")
            }
            walk.isInSuffices = true
          } else {
            walk.isInSuffices = false
            let number = getArgNumber(item.op, 1 + assume.assumptions.count)
            if number == -1 { return addNonexistentError() }
            if generator.isOutOfClauseScope(assume, number) {
              return error(
                "Accessing ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope.")
            }
            if number <= assume.assumptions.count {
              walk.node = .levelNode(assume.assumptions[number - 1])
              if nodeIsNewSymb(walk.node!) != nil && walk.index != items.count - 1 {
                return error("Selected a subexpression of a NEW clause of an ASSUME.")
              }
            } else {
              walk.node = .levelNode(.expr(.expr(assume.goal)))
            }
          }
        } else if let arg = node.flatMap(nodeOpArg) {
          guard case .opDef(let lambda) = arg.op, lambda.name == "LAMBDA" else {
            return error("Trying to select subexpression of an operator argument.")
          }
          if item.op != .null && item.op != .at {
            return error("Cannot use !\(item.name) to select subexpression of a LAMBDA.")
          }
          if item.op == .null {
            if lambda.arity != getArgs(item).count {
              return error(
                "Selector with \(getArgs(item).count) arguments used for LAMBDA expression taking \(lambda.arity) arguments.")
            }
            for argument in getArgs(item).map(generator.generateExpression) {
              allArgs.append(.expr(argument))
            }
          }
          params.append(contentsOf: lambda.params ?? [])
          walk.node = lambda.body.map { .levelNode(.expr(.expr($0))) }
        } else if let label = node.flatMap(nodeLabel) {
          walk.node = .levelNode(label.body)
          walk.index -= 1
        } else {
          return error("Selecting subexpression of expression that has none.")
        }
        if walk.node == nil || levelNodeIsAbsent(walk.node) {
          return error(
            "An unexpected null node specified by '\(getSelectorItemName(items[walk.index]))'.\nThis is probably due to a previous error.")
        }
        if walk.index != items.count - 1 {
          let next = items[walk.index + 1]
          if next.op == .name {
            while let label = walk.node.flatMap(nodeLabel) {
              walk.node = .levelNode(label.body)
            }
            guard let letIn = walk.node.flatMap({ nodeOpAppl($0) }),
              let body = selectorLetBody(walk.node!),
              let letContext = selectorLetContext(walk.node!)
            else {
              return error("A name selector here must be from a LET clause.")
            }
            walk.letInContext = letContext
            walk.mode = .findingOpName
          } else if next.op == .colon {
            return error("!: should not follow an operand selector.")
          }
        }
        walk.previousMode = .findingSubExpr
      }
      walk.index += 1
    }

    guard let node = walk.node else {
      return error(
        "Subexpression selection failed, probably due to an error in the selected expression.",
        at: location)
    }
    if nodeIsAssumeProve(node) != nil || nodeIsNewSymb(node) != nil {
      if isFact { return node }
      let message =
        nodeIsAssumeProve(node) != nil
        ? "Selected ASSUME/PROVE instead of expression."
        : "Selected a NEW declaration as an expression or operator."
      return error(message, at: location)
    }
    if expectedArity < 0 {
      let isDefinition = nodeOpDef(node)?.defKind == .userDefined
      let isThm = nodeThmOrAssump(node) != nil
      let isDefNode: Bool = {
        if case .symbol(.opDef(let definition)) = node {
          return definition.defKind == .userDefined
            || definition.defKind == .numberedProofStep
            || (definition.defKind == .moduleInstance && isDef)
        }
        return false
      }()
      if walk.previousMode != .findingOpName || !(isDefNode || isThm) {
        return error("DEF clause entry should describe a defined operator.", at: location)
      }
      if let definition = isDefinition ? nodeOpDef(node) : nil, definition.step != nil {
        return error("DEF clause entry refers to a non-definition step.", at: location)
      }
      return node
    }
    if let definition = nodeOpDef(node), definition.defKind == .numberedProofStep {
      return error(
        isFact
          ? "Step number of non-fact used as a fact"
          : "Step number of non-expression step used as an expression.",
        at: location)
    }
    if expectedArity > 0 {
      let symbol = semanticSymbolKind(node)
      let nodeArity: Int = {
        if let arg = nodeOpArg(node) { return getSymbolArity(arg.op) }
        if walk.previousMode == .findingOpName, let symbol { return getSymbolArity(symbol) }
        return 0
      }()
      let found = params.count + nodeArity
      if expectedArity != found {
        return error(
          "Expected arity \(expectedArity) but found operator of arity \(found).", at: location)
      }
    }
    var current = node
    if walk.previousMode == .findingOpName && params.count + substInPrefix.count > 0 {
      guard let symbol = semanticSymbolKind(current),
        case .opDef = symbol
      else {
        if nodeThmOrAssump(current) == nil {
          return error(
            "Internal Error: Found unexpected node kind after FindingOpName",
            at: items[items.count - 1].location ?? location)
        }
        fatalError("Unsupported ThmOrAssump current")
      }
      allArgs.append(contentsOf: walk.definitionArgs)
      let operands: [ExprOrOpArgNode] = (symbolParams(current) ?? []).map { param in
        let copy = generator.createFormalParam(param.name, param.arity, param.location)
        params.append(copy)
        return param.arity == 0
          ? .expr(.opAppl(generator.createOpAppl(.formalParam(copy), [], location)))
          : .opArg(generator.createOpArg(.formalParam(copy), location))
      }
      current = .levelNode(.expr(.expr(.opAppl(generator.createOpAppl(symbol, operands, location)))))
    }
    if let arg = nodeOpArg(current) {
      if expectedArity == 0 {
        return error("Selected operator argument when expression expected.", at: location)
      }
      if params.count + substInPrefix.count > 0 {
        let `operator` = arg.op
        let newParams = (0..<getSymbolArity(`operator`)).map { paramIndex in
          generator.createFormalParam("NewParam\(paramIndex)", 0, nil)
        }
        params.append(contentsOf: newParams)
        current = .levelNode(
          .expr(.expr(
            .opAppl(
              generator.createOpAppl(
                `operator`,
                newParams.map {
                  .expr(.opAppl(generator.createOpAppl(.formalParam($0), [], location)))
                }, location)))))
      }
    }
    if !isFact {
      if let thm = nodeThmOrAssump(current), case .assumeProve = thm.body {
        return error("ASSUME/PROVE used where an expression is required.", at: location)
      }
      if let label = nodeLabel(current), label.isAssumeProve {
        return error("ASSUME/PROVE used where an expression is required.", at: location)
      }
      if let thm = nodeThmOrAssump(current), case .expr(.expr(.opAppl(let app))) = thm.body,
        let step = proofStepOperators[app.operator.name]
      {
        return error("\(step) proof step selected instead of expression.", at: location)
      }
    }
    if let symbol = semanticSymbolKind(current) {
      let shouldReturn: Bool = {
        switch symbol {
        case .formalParam, .opDecl, .thmOrAssumpDef: return true
        case .opDef(let definition):
          return definition.defKind == .userDefined || definition.defKind == .builtIn
        default: return false
        }
      }()
      if shouldReturn {
        return expectedArity > 0
          ? .levelNode(.expr(.opArg(generator.createOpArg(symbol, location))))
          : .levelNode(.expr(.expr(.opAppl(generator.createOpAppl(symbol, walk.definitionArgs, location)))))
      }
    }
    if nodeOpArg(current) != nil { return current }
    if let symbol = semanticSymbolKind(current), case .opDef = symbol {
      if (isFact || isDef) { return current }
      return error("Module instantiation selected instead of expression.", at: location)
    }
    if nodeModule(current) != nil {
      return error("Module instantiation selected instead of expression.", at: location)
    }
    var expression: ExprNode? = nil
    if let level = nodeLevel(current) {
      switch level {
      case .expr(.expr(let expr)): expression = expr
      case .expr(.opArg): return current
      case .assumeProve, .newSymb: break
      }
    }
    guard var expression else {
      return error("Selecting subexpression of expression that has none.", at: location)
    }
    for prefix in substInPrefix.reversed() {
      expression = .substIn(generator.copySubstIn(prefix, expression))
    }
    let lambda = params.count > 0 ? generator.createLambda(params, expression, location) : nil
    if expectedArity > 0 {
      guard let lambda, params.count == expectedArity else {
        return error(
          "Expected operator argument with arity \(expectedArity) but found one of arity \(params.count).",
          at: location)
      }
      return .levelNode(.expr(.opArg(generator.createOpArg(.opDef(lambda), location))))
    }
    if params.count != allArgs.count {
      return error("Expected \(params.count) arguments but found \(allArgs.count).", at: location)
    }
    let builtin = generator.getBuiltin("$Nop")
    let application =
      lambda == nil
      ? generator.createOpAppl(.opDef(builtin), [.expr(expression)], location)
      : generator.createOpAppl(.opDef(lambda!), allArgs, location)
    return .levelNode(.expr(.expr(.opAppl(application))))
  }
}

private func semanticNode(_ node: ExprOrOpArgNode) -> SemanticNode {
  switch node {
  case .expr(let expr): return .levelNode(.expr(.expr(expr)))
  case .opArg(let arg): return .levelNode(.expr(.opArg(arg)))
  }
}

private func semanticNode(_ node: ExprNode) -> SemanticNode {
  .levelNode(.expr(.expr(node)))
}

private func selectorLetBody(_ node: SemanticNode) -> LetInNode? {
  if case .levelNode(.expr(.expr(.letIn(let letIn)))) = node { return letIn }
  return nil
}

private func selectorLetContext(_ node: SemanticNode) -> SanyContext? {
  selectorLetBody(node)?.context
}
