/// tla-ts src/sany/selectors.ts, lines 1-728

enum SelectorOp: Equatable {
  case number(Int)
  case name
  case null
  case closeTuple
  case openTuple
  case colon
  case at
}

struct SelectorItem {
  var op: SelectorOp
  var name: String
  var args: [Expression]?
  var location: SanyLocation?
  var argsLocation: SanyLocation?
}

struct SelectorGenerator {
  var version: TlcVersion?
  var resolveSymbol: (String) -> SymbolNode?
  var resolveSynonym: (String) -> String
  var generateExpression: (Expression) throws -> ExprNode
  var generateArgument: (SymbolNode, Int, Expression, SanyLocation) throws -> ExprOrOpArgNode
  var createOpAppl: (SymbolNode, [ExprOrOpArgNode], SanyLocation) -> OpApplNode
  var createOpArg: (SymbolNode, SanyLocation) -> OpArgNode
  var createFormalParam: (String, Int, SanyLocation?) -> FormalParamNode
  var createLambda: ([FormalParamNode], ExprNode, SanyLocation) -> OpDefNode
  var copySubstIn: (SubstInNode, ExprNode) -> SubstInNode
  var getBuiltin: (String) throws -> OpDefNode
  var addError: (SanyLocation, String) throws -> OpApplNode
  var isOutOfLabelScope: (LabelNode) -> Bool
  var isOutOfClauseScope: (AssumeProveNode, Int) -> Bool
}

private nonisolated(unsafe) let proofStepOperators = OrderedMap<String, String>([
  (key: "$Qed", value: "QED step"),
  (key: "$Pfcase", value: "CASE"),
  (key: "$Have", value: "HAVE"),
  (key: "$Take", value: "TAKE"),
  (key: "$Pick", value: "PICK"),
  (key: "$Witness", value: "WITNESS"),
  (key: "$Suffices", value: "SUFFICES"),
])

private func getNameParts(_ name: String) -> [String] {
  if name.utf16.count > 3 && name.utf16.suffix(3).elementsEqual("!!!".utf16) {
    return getNameParts(String(decoding: name.utf16.dropLast(3), as: UTF16.self)) + ["!!"]
  }
  let parts = splitName(name)
  return parts.contains(where: { $0.utf16.count == 0 }) ? [name] : parts
}

func getSelectorItems(_ expression: Expression) -> [SelectorItem]? {
  switch expression.kind {
  case .identifier:
    return getNameParts(expression.name!).map { SelectorItem(op: .name, name: $0, args: nil) }
  case .apply:
    let parts = getNameParts(expression.operatorName!)
    let counts =
      expression.argumentCounts
      ?? parts.enumerated().map { index, _ in index == parts.count - 1 ? expression.args.count : 0 }
    var cursor: Double = 0
    return parts.enumerated().map { index, name in
      let count = getItem(counts, index).map { Double($0) } ?? .nan
      let end = cursor + count
      let length = Double(expression.args.count)
      let startIndex =
        cursor.isNaN ? 0 : Int(cursor < 0 ? max(length + cursor, 0) : min(cursor, length))
      let endIndex = end.isNaN ? 0 : Int(end < 0 ? max(length + end, 0) : min(end, length))
      let args = Array(expression.args.prefix(endIndex).dropFirst(startIndex))
      cursor += count
      return SelectorItem(op: .name, name: name, args: args.count > 0 ? args : nil)
    }
  case .subexpression:
    return expression.selectors.map { selector in
      switch selector.kind {
      case .name:
        return SelectorItem(
          op: .name, name: selector.name!, args: selector.args.count > 0 ? selector.args : nil)
      case .operand:
        // Deviation from SANY: Generator#selectorToNode reads the number with Integer.parseInt, so a selector past 2147483647 throws NumberFormatException; tla-swift reports a nonexistent operand.
        switch selector.operand! {
        case .number(let number):
          return SelectorItem(op: .number(number), name: getNumberText(Double(number)), args: nil)
        case .openTuple:
          return SelectorItem(op: .openTuple, name: "<<", args: nil)
        case .closeTuple:
          return SelectorItem(op: .closeTuple, name: ">>", args: nil)
        }
      case .bound:
        return SelectorItem(op: .null, name: "!(...)", args: selector.args)
      case .at:
        return SelectorItem(op: .at, name: "@", args: nil)
      case .colon:
        return SelectorItem(op: .colon, name: ":", args: nil)
      }
    }
  default:
    return nil
  }
}

func isGeneralId(_ items: [SelectorItem]) -> Bool {
  let last = items.last!
  return last.op != .name || last.args == nil
}

private func getSelectorItemName(_ item: SelectorItem) -> String {
  if case .number = item.op { return "argument selector \(item.name)" }
  return item.name
}

private func getArgNumber(_ selector: SelectorOp, _ arity: Int) -> Int {
  if case .number(let number) = selector { return number > 0 && number <= arity ? number : -1 }
  if selector == .openTuple { return arity > 0 ? 1 : -1 }
  if selector == .closeTuple { return arity == 2 ? 2 : -1 }
  return -1
}

private enum Mode: String {
  case findingOpName = "FindingOpName"
  case followingLabels = "FollowingLabels"
  case findingSubExpr = "FindingSubExpr"
}

private struct SelectorWalk {
  var name: String?
  var nameLocation: SanyLocation?
  var node: LevelOrSymbolNode?
  var index: Int
  var mode: Mode
  var previousMode: Mode?
  var letInContext: SanyContext?
  var definitionArityFound: Int
  var definitionArgs: [ExprOrOpArgNode]
  var isInSuffices: Bool
}

private func isDeclarationLike(_ node: SymbolNode) -> Bool {
  switch node {
  case .opDecl, .formalParam: return true
  case .opDef(let definition):
    return definition.defKind == .builtIn || definition.defKind == .numberedProofStep
  default: return false
  }
}

private func isSymbol(_ node: LevelOrSymbolNode) -> Bool {
  switch node {
  case .formalParam, .opDecl, .opDef, .thmOrAssumpDef, .module: return true
  default: return false
  }
}

private func getQuantifierSymbols(_ node: OpApplNode) -> [FormalParamNode] {
  return (node.bounded?.count ?? 0) > 0 ? (node.bounded ?? []).flatMap { $0 } : node.unbounded ?? []
}

private func extendLocation(_ name: SanyLocation?, _ part: SanyLocation) -> SanyLocation {
  guard let name else { return part }
  return SanyLocation(
    file: name.file, beginLine: name.beginLine, beginColumn: name.beginColumn,
    endLine: part.endLine, endColumn: part.endColumn)
}

enum SelectorResult {
  case fact(FactNode)
  case thmOrAssumpDef(ThmOrAssumpDefNode)
}

func createSelectorResolver(
  _ generator: SelectorGenerator
) -> ([SelectorItem], Int, Bool, Bool, SanyLocation) throws -> SelectorResult {
  return { items, expectedArity, isFact, isDef, location in
    var substInPrefix: [SubstInNode] = []
    var params: [FormalParamNode] = []
    var allArgs: [ExprOrOpArgNode] = []
    var walk = SelectorWalk(
      name: nil, nameLocation: nil, node: nil, index: 0, mode: .findingOpName, previousMode: nil,
      letInContext: nil, definitionArityFound: 0, definitionArgs: [], isInSuffices: false)
    let getItemLocation = { getItem(items, walk.index)!.location ?? location }
    let getArgs = { (item: SelectorItem) in item.args ?? [] }

    while walk.index < items.count {
      let item = items[walk.index]
      if ((item.op != .name && item.op != .null) || expectedArity != 0) && item.args != nil {
        return try .fact(
          .opAppl(
            generator.addError(
              getItemLocation(),
              "Selector `\(item.name)' should not have argument(s)."
            )))
      }
      switch walk.mode {
      case .findingOpName:
        var symbol: SymbolNode?
        var newName: String?
        var collectedArgs: [Expression] = []
        while symbol == nil && walk.index < items.count {
          let current = items[walk.index]
          newName =
            current.op == .name
            ? (walk.name == nil
              ? generator.resolveSynonym(current.name)
              : "\(walk.name ?? "undefined")!\(generator.resolveSynonym(current.name))")
            : nil
          if walk.name == nil && current.op != .name {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Need name or step number here, not `\(current.name)'."
                )))
          }
          if let newName {
            if let letInContext = walk.letInContext {
              symbol = getContextSymbol(letInContext, newName)
            } else {
              symbol = generator.resolveSymbol(newName)
            }
          }
          if symbol == nil {
            if let newName {
              walk.name = newName
              walk.nameLocation = extendLocation(walk.nameLocation, getItemLocation())
            }
            for argument in getArgs(current) { collectedArgs.append(argument) }
            walk.index += 1
          }
        }
        if symbol == nil && generator.version == .v174 {
          let lastIndex = items.count - 1
          return try .fact(
            .opAppl(
              generator.addError(
                items[lastIndex].location ?? location,
                "Unknown operator: `\(getSelectorItemName(items[lastIndex]))'."
              )))
        }
        guard let symbol else {
          return try .fact(
            .opAppl(
              generator.addError(
                walk.nameLocation ?? location,
                "Unknown operator: `\(walk.name ?? "undefined")'."
              )))
        }
        if case .module = symbol {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Module name (\(items[walk.index].name)) not allowed here."
              )))
        }
        walk.node =
          switch symbol {
          case .formalParam(let node): .formalParam(node)
          case .opDecl(let node): .opDecl(node)
          case .opDef(let node): .opDef(node)
          case .thmOrAssumpDef(let node): .thmOrAssumpDef(node)
          case .module(let node): .module(node)
          }
        walk.nameLocation = extendLocation(walk.nameLocation, getItemLocation())
        walk.name = newName
        if isDeclarationLike(symbol) && items.count != 1 {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Cannot take subexpression of `\(walk.name ?? "undefined")'."
              )))
        }
        let nodeArity = getSymbolArity(symbol)
        if expectedArity == 0 {
          for argument in getArgs(items[walk.index]) { collectedArgs.append(argument) }
          if walk.definitionArityFound + collectedArgs.count != nodeArity {
            return try .fact(
              .opAppl(
                generator.addError(
                  items[walk.index].argsLocation ?? location,
                  "The operator \(walk.name ?? "undefined") requires \(nodeArity - walk.definitionArityFound) arguments."
                )))
          }
          for argumentIndex in 0..<collectedArgs.count {
            let argument = collectedArgs[argumentIndex]
            walk.definitionArgs.append(
              try generator.generateArgument(
                symbol,
                argumentIndex + walk.definitionArityFound,
                argument,
                getItemLocation()
              )
            )
          }
        }
        walk.definitionArityFound = nodeArity
        if case .opDef(let definition) = symbol, definition.defKind == .moduleInstance {
          if walk.index == items.count - 1 && !(isDef || isFact) {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Operator name \(walk.name ?? "undefined") is incomplete."
                )))
          }
        } else {
          let definition: AnyDefNode? =
            switch symbol {
            case .opDef(let node) where node.defKind == .userDefined: .opDef(node)
            case .thmOrAssumpDef(let node): .thmOrAssumpDef(node)
            default: nil
            }
          if case .opDef(let node) = symbol,
            node.defKind == .userDefined && !node.isDefined && items.count != 1
          {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Subexpression of  `\(walk.name ?? "undefined")' used inside the operator's definition."
                )))
          }
          if walk.index != items.count - 1, let definition {
            let definitionParams: [FormalParamNode]
            switch definition {
            case .opDef(let node): definitionParams = node.params ?? []
            case .thmOrAssumpDef(let node): definitionParams = node.params
            }
            params.append(contentsOf: definitionParams)
            walk.name = nil
            walk.nameLocation = nil
            walk.mode = items[walk.index + 1].op == .name ? .followingLabels : .findingSubExpr
            for argument in walk.definitionArgs { allArgs.append(argument) }
            walk.definitionArityFound = 0
            walk.definitionArgs = []
            // Deviation from SANY: Generator#selectorToNode throws NullPointerException on an instance's substitutions around a definition whose body failed; tla-swift fails the selection as SANY does without the instance.
            var body: LevelOrSymbolNode? =
              switch definition {
              case .opDef(let node):
                node.body.map { body in
                  switch body {
                  case .opAppl(let node): .opAppl(node)
                  case .numeral(let node): .numeral(node)
                  case .string(let node): .string(node)
                  case .decimal(let node): .decimal(node)
                  case .letIn(let node): .letIn(node)
                  case .label(let node): .label(node)
                  case .at(let node): .at(node)
                  case .substIn(let node): .substIn(node)
                  case .apSubstIn(let node): .apSubstIn(node)
                  }
                }
              case .thmOrAssumpDef(let node):
                Optional(node.body).map { body in
                  switch body {
                  case .opAppl(let node): .opAppl(node)
                  case .numeral(let node): .numeral(node)
                  case .string(let node): .string(node)
                  case .decimal(let node): .decimal(node)
                  case .letIn(let node): .letIn(node)
                  case .label(let node): .label(node)
                  case .at(let node): .at(node)
                  case .substIn(let node): .substIn(node)
                  case .apSubstIn(let node): .apSubstIn(node)
                  case .opArg(let node): .opArg(node)
                  case .assumeProve(let node): .assumeProve(node)
                  case .newSymb(let node): .newSymb(node)
                  }
                }
              }
            while case .substIn(let prefix) = body {
              substInPrefix.append(prefix)
              body =
                switch prefix.body {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                case .assumeProve(let node): .assumeProve(node)
                case .newSymb(let node): .newSymb(node)
                }
            }
            while case .apSubstIn(let prefix) = body {
              substInPrefix.append(prefix)
              body =
                switch prefix.body {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                case .assumeProve(let node): .assumeProve(node)
                case .newSymb(let node): .newSymb(node)
                }
            }
            if walk.mode == .findingSubExpr { walk.node = body }
          }
        }
        walk.previousMode = .findingOpName
        break
      case .followingLabels:
        let owner = walk.node
        let label: LabelNode?
        switch owner {
        case .opDef(let node): label = node.labels.get(item.name)
        case .thmOrAssumpDef(let node): label = node.labels.get(item.name)
        case .label(let node): label = node.labels.get(item.name)
        default: label = nil
        }
        guard let label else {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(), "Cannot find label `\(item.name)'."
              )))
        }
        walk.node = .label(label)
        if generator.isOutOfLabelScope(label) {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Accessing subexpression labeled `\(item.name)' of ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope."
              )))
        }
        if expectedArity == 0 {
          if label.params.count != getArgs(item).count {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Label `\(item.name)' used with wrong number of arguments."
                )))
          }
          for argument in try getArgs(item).map(generator.generateExpression) {
            switch argument {
            case .opAppl(let node): allArgs.append(.opAppl(node))
            case .numeral(let node): allArgs.append(.numeral(node))
            case .string(let node): allArgs.append(.string(node))
            case .decimal(let node): allArgs.append(.decimal(node))
            case .letIn(let node): allArgs.append(.letIn(node))
            case .label(let node): allArgs.append(.label(node))
            case .at(let node): allArgs.append(.at(node))
            case .substIn(let node): allArgs.append(.substIn(node))
            case .apSubstIn(let node): allArgs.append(.apSubstIn(node))
            }
          }
        }
        params.append(contentsOf: label.params)
        if walk.index < items.count - 1 && items[walk.index + 1].op != .name {
          walk.mode = .findingSubExpr
        }
        if walk.mode == .findingSubExpr {
          walk.node =
            switch label.body {
            case .opAppl(let node): .opAppl(node)
            case .numeral(let node): .numeral(node)
            case .string(let node): .string(node)
            case .decimal(let node): .decimal(node)
            case .letIn(let node): .letIn(node)
            case .label(let node): .label(node)
            case .at(let node): .at(node)
            case .substIn(let node): .substIn(node)
            case .apSubstIn(let node): .apSubstIn(node)
            case .opArg(let node): .opArg(node)
            case .assumeProve(let node): .assumeProve(node)
            case .newSymb(let node): .newSymb(node)
            }
        }
        walk.previousMode = .followingLabels
        break
      case .findingSubExpr:
        let node = walk.node
        let addNonexistentError = {
          try SelectorResult.fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Nonexistent operand specified by `\(getSelectorItemName(item))'."
              )))
        }
        if item.op == .colon {
          let isAllowed =
            walk.previousMode != .findingSubExpr
            && ((walk.index == items.count - 1 && walk.previousMode == .findingOpName)
              || (walk.index < items.count - 1 && items[walk.index + 1].op == .name))
          if !isAllowed {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "`!:' can be used only after a name and either at the end after an\noperator name or before an operator name."
                )))
          }
        } else if node == nil || isAbsent(node) {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Subexpression selection failed, probably due to an error in the selected expression."
              )))
        } else if case .letIn(let node) = node {
          if getArgNumber(item.op, 1) != 1 {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "A LET/IN expression has only one operand."
                )))
          }
          walk.node =
            switch node.body {
            case .opAppl(let node): .opAppl(node)
            case .numeral(let node): .numeral(node)
            case .string(let node): .string(node)
            case .decimal(let node): .decimal(node)
            case .letIn(let node): .letIn(node)
            case .label(let node): .label(node)
            case .at(let node): .at(node)
            case .substIn(let node): .substIn(node)
            case .apSubstIn(let node): .apSubstIn(node)
            }
        } else if case .opAppl(let node) = node {
          let `operator` = node.operator
          let operands = node.operands
          let isUserOperator =
            switch `operator` {
            case .formalParam: true
            case .opDecl(let node): node.declKind == constantDeclKind
            case .opDef(let node): node.defKind == .userDefined
            default: false
            }
          let addNotPairError = {
            try SelectorResult.fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Internal error: Expecting $Pair and didn't find it."
                )))
          }
          let isPair = { (pair: ExprOrOpArgNode?) -> OpApplNode? in
            if case .opAppl(let node) = pair, node.operator.name == "$Pair" { return node }
            return nil
          }
          let operandNumber = getArgNumber(item.op, operands.count)
          if isUserOperator {
            let number = getArgNumber(item.op, getSymbolArity(`operator`))
            if number == -1 { return try addNonexistentError() }
            walk.node = (getItem(operands, number - 1) ?? nil).map { operand in
              switch operand {
              case .opAppl(let node): .opAppl(node)
              case .numeral(let node): .numeral(node)
              case .string(let node): .string(node)
              case .decimal(let node): .decimal(node)
              case .letIn(let node): .letIn(node)
              case .label(let node): .label(node)
              case .at(let node): .at(node)
              case .substIn(let node): .substIn(node)
              case .apSubstIn(let node): .apSubstIn(node)
              case .opArg(let node): .opArg(node)
              }
            }
          } else if case .opDef(let `operator`) = `operator`,
            `operator`.defKind == .builtIn && node.nullKind != .null
          {
            if `operator`.name == "$RcdConstructor" || `operator`.name == "$SetOfRcds" {
              if operandNumber == -1 { return try addNonexistentError() }
              let pair = operands[operandNumber - 1]
              guard let pair = isPair(pair) else { return try addNotPairError() }
              walk.node = (getItem(pair.operands, 1) ?? nil).map { operand in
                switch operand {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                }
              }
            } else if `operator`.name == "$Case" {
              if walk.index == items.count - 1 {
                return try .fact(
                  .opAppl(
                    generator.addError(
                      getItemLocation(),
                      "Subexpression of CASE must have form !i!j."
                    )))
              }
              if operandNumber == -1 { return try addNonexistentError() }
              let pair = operands[operandNumber - 1]
              guard let pair = isPair(pair) else { return try addNotPairError() }
              walk.index += 1
              let number = getArgNumber(items[walk.index].op, 2)
              if number == -1 {
                return try .fact(
                  .opAppl(
                    generator.addError(
                      getItemLocation(),
                      "Second selector for CASE subexpression must specify  one of two operands."
                    )))
              }
              walk.node = (getItem(pair.operands, number - 1) ?? nil).map { operand in
                switch operand {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                }
              }
              if walk.node == nil || isAbsent(walk.node) {
                return try .fact(
                  .opAppl(
                    generator.addError(
                      getItemLocation(),
                      "Selecting OTHER in a CASE statement."
                    )))
              }
            } else if `operator`.name == "$Except" {
              if operandNumber > 1 {
                return try .fact(
                  .opAppl(
                    generator.addError(
                      getItemLocation(),
                      "Selecting subexpression of an EXCEPT not yet implemented."
                    )))
              }
              if operandNumber == -1 { return try addNonexistentError() }
              walk.node = operands[operandNumber - 1].map { operand in
                switch operand {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                }
              }
            } else if (node.bounded?.count ?? 0) == 0 && (node.unbounded?.count ?? 0) == 0 {
              if operandNumber == -1 { return try addNonexistentError() }
              walk.node = operands[operandNumber - 1].map { operand in
                switch operand {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                }
              }
            } else if item.op == .null || item.op == .at {
              let symbols = getQuantifierSymbols(node)
              params.append(contentsOf: symbols)
              if item.op == .null {
                if getArgs(item).count != symbols.count {
                  return try .fact(
                    .opAppl(
                      generator.addError(
                        getItemLocation(),
                        "Selector with \(getArgs(item).count) argument(s) used for quantifier with \(symbols.count) bound identifier(s)."
                      )))
                }
                for argument in try getArgs(item).map(generator.generateExpression) {
                  switch argument {
                  case .opAppl(let node): allArgs.append(.opAppl(node))
                  case .numeral(let node): allArgs.append(.numeral(node))
                  case .string(let node): allArgs.append(.string(node))
                  case .decimal(let node): allArgs.append(.decimal(node))
                  case .letIn(let node): allArgs.append(.letIn(node))
                  case .label(let node): allArgs.append(.label(node))
                  case .at(let node): allArgs.append(.at(node))
                  case .substIn(let node): allArgs.append(.substIn(node))
                  case .apSubstIn(let node): allArgs.append(.apSubstIn(node))
                  }
                }
              }
              walk.node = (getItem(operands, 0) ?? nil).map { operand in
                switch operand {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                }
              }
            } else {
              let number = getArgNumber(item.op, node.ranges.count)
              if number == -1 { return try addNonexistentError() }
              walk.node =
                switch node.ranges[number - 1] {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                }
            }
          } else {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Choosing operand `\(getSelectorItemName(item))' of subexpression with no operands."
                )))
          }
        } else if case .assumeProve(let node) = node {
          if node.isSuffices && !walk.isInSuffices {
            if getArgNumber(item.op, 1) != 1 {
              return try .fact(
                .opAppl(
                  generator.addError(
                    getItemLocation(),
                    "Accessing non-existent subexpression of a SUFFICES"
                  )))
            }
            walk.isInSuffices = true
          } else {
            walk.isInSuffices = false
            let number = getArgNumber(item.op, 1 + node.assumptions.count)
            if number == -1 { return try addNonexistentError() }
            if generator.isOutOfClauseScope(node, number) {
              return try .fact(
                .opAppl(
                  generator.addError(
                    getItemLocation(),
                    "Accessing ASSUME/PROVE clause within the scope of a declaration\n from outside that declaration's scope."
                  )))
            }
            if number <= node.assumptions.count {
              walk.node =
                switch node.assumptions[number - 1] {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                case .assumeProve(let node): .assumeProve(node)
                case .newSymb(let node): .newSymb(node)
                }
              if case .newSymb = walk.node, walk.index != items.count - 1 {
                return try .fact(
                  .opAppl(
                    generator.addError(
                      getItemLocation(),
                      "Selected a subexpression of a NEW clause of an ASSUME."
                    )))
              }
            } else {
              walk.node =
                switch node.goal {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                }
            }
          }
        } else if case .opArg(let node) = node {
          let lambda = node.op
          guard case .opDef(let lambda) = lambda, lambda.name == "LAMBDA" else {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Trying to select subexpression of an operator argument."
                )))
          }
          if item.op != .null && item.op != .at {
            // Deviation from SANY: Generator#selectorToNode names a numbered selector here by its syntax node, N_StructOp; tla-swift names it by its number.
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "Cannot use !\(item.name) to select subexpression of a LAMBDA."
                )))
          }
          if item.op == .null {
            if lambda.arity != getArgs(item).count {
              return try .fact(
                .opAppl(
                  generator.addError(
                    getItemLocation(),
                    "Selector with \(getArgs(item).count) arguments used for LAMBDA expression taking \(lambda.arity) arguments."
                  )))
            }
            for argument in try getArgs(item).map(generator.generateExpression) {
              switch argument {
              case .opAppl(let node): allArgs.append(.opAppl(node))
              case .numeral(let node): allArgs.append(.numeral(node))
              case .string(let node): allArgs.append(.string(node))
              case .decimal(let node): allArgs.append(.decimal(node))
              case .letIn(let node): allArgs.append(.letIn(node))
              case .label(let node): allArgs.append(.label(node))
              case .at(let node): allArgs.append(.at(node))
              case .substIn(let node): allArgs.append(.substIn(node))
              case .apSubstIn(let node): allArgs.append(.apSubstIn(node))
              }
            }
          }
          params.append(contentsOf: lambda.params ?? [])
          walk.node = lambda.body.map { body in
            switch body {
            case .opAppl(let node): .opAppl(node)
            case .numeral(let node): .numeral(node)
            case .string(let node): .string(node)
            case .decimal(let node): .decimal(node)
            case .letIn(let node): .letIn(node)
            case .label(let node): .label(node)
            case .at(let node): .at(node)
            case .substIn(let node): .substIn(node)
            case .apSubstIn(let node): .apSubstIn(node)
            }
          }
        } else if case .label(let node) = node {
          walk.node =
            switch node.body {
            case .opAppl(let node): .opAppl(node)
            case .numeral(let node): .numeral(node)
            case .string(let node): .string(node)
            case .decimal(let node): .decimal(node)
            case .letIn(let node): .letIn(node)
            case .label(let node): .label(node)
            case .at(let node): .at(node)
            case .substIn(let node): .substIn(node)
            case .apSubstIn(let node): .apSubstIn(node)
            case .opArg(let node): .opArg(node)
            case .assumeProve(let node): .assumeProve(node)
            case .newSymb(let node): .newSymb(node)
            }
          walk.index -= 1
        } else {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "Selecting subexpression of expression that has none."
              )))
        }
        if walk.node == nil || isAbsent(walk.node) {
          return try .fact(
            .opAppl(
              generator.addError(
                getItemLocation(),
                "An unexpected null node specified by '\(getSelectorItemName(items[walk.index]))'.\nThis is probably due to a previous error."
              )))
        }
        if walk.index != items.count - 1 {
          let next = items[walk.index + 1]
          if next.op == .name {
            while case .label(let node) = walk.node {
              walk.node =
                switch node.body {
                case .opAppl(let node): .opAppl(node)
                case .numeral(let node): .numeral(node)
                case .string(let node): .string(node)
                case .decimal(let node): .decimal(node)
                case .letIn(let node): .letIn(node)
                case .label(let node): .label(node)
                case .at(let node): .at(node)
                case .substIn(let node): .substIn(node)
                case .apSubstIn(let node): .apSubstIn(node)
                case .opArg(let node): .opArg(node)
                case .assumeProve(let node): .assumeProve(node)
                case .newSymb(let node): .newSymb(node)
                }
            }
            guard case .letIn(let node) = walk.node else {
              return try .fact(
                .opAppl(
                  generator.addError(
                    getItemLocation(),
                    "A name selector here must be from a LET clause."
                  )))
            }
            walk.letInContext = node.context
            walk.mode = .findingOpName
          } else if next.op == .colon {
            return try .fact(
              .opAppl(
                generator.addError(
                  getItemLocation(),
                  "!: should not follow an operand selector."
                )))
          }
        }
        walk.previousMode = .findingSubExpr
        break
      }
      walk.index += 1
    }

    guard let node = walk.node else {
      return try .fact(
        .opAppl(
          generator.addError(
            location,
            "Subexpression selection failed, probably due to an error in the selected expression."
          )))
    }
    if case .assumeProve(let assumeProve) = node {
      if isFact { return .fact(.assumeProve(assumeProve)) }
      return try .fact(
        .opAppl(
          generator.addError(
            location, "Selected ASSUME/PROVE instead of expression."
          )))
    }
    if case .newSymb(let newSymb) = node {
      if isFact { return .fact(.newSymb(newSymb)) }
      return try .fact(
        .opAppl(
          generator.addError(
            location, "Selected a NEW declaration as an expression or operator."
          )))
    }
    if expectedArity < 0 {
      let isDefinition: SelectorResult? =
        switch node {
        case .opDef(let node)
        where node.defKind == .userDefined || node.defKind == .numberedProofStep
          || (node.defKind == .moduleInstance && isDef):
          .fact(.opDef(node))
        case .thmOrAssumpDef(let node): .thmOrAssumpDef(node)
        default: nil
        }
      guard walk.previousMode == .findingOpName, let isDefinition else {
        return try .fact(
          .opAppl(
            generator.addError(
              location, "DEF clause entry should describe a defined operator."
            )))
      }
      if case .opDef(let node) = node, let step = node.step {
        if case .defStep = step {
        } else {
          return try .fact(
            .opAppl(
              generator.addError(
                location, "DEF clause entry refers to a non-definition step."
              )))
        }
      }
      return isDefinition
    }
    if case .opDef(let node) = node, node.defKind == .numberedProofStep {
      return try .fact(
        .opAppl(
          generator.addError(
            location,
            isFact
              ? "Step number of non-fact used as a fact"
              : "Step number of non-expression step used as an expression."
          )))
    }
    if expectedArity > 0 {
      let arity: Int
      if case .opArg(let node) = node {
        arity = getSymbolArity(node.op)
      } else if walk.previousMode == .findingOpName && isSymbol(node) {
        switch node {
        case .formalParam(let node): arity = getSymbolArity(.formalParam(node))
        case .opDecl(let node): arity = getSymbolArity(.opDecl(node))
        case .opDef(let node): arity = getSymbolArity(.opDef(node))
        case .thmOrAssumpDef(let node): arity = getSymbolArity(.thmOrAssumpDef(node))
        case .module(let node): arity = getSymbolArity(.module(node))
        default: arity = 0
        }
      } else {
        arity = 0
      }
      let found = params.count + arity
      if expectedArity != found {
        return try .fact(
          .opAppl(
            generator.addError(
              location,
              "Expected arity \(expectedArity) but found operator of arity \(found)."
            )))
      }
    }
    var current = node
    if walk.previousMode == .findingOpName && params.count + substInPrefix.count > 0 {
      let definition: AnyDefNode?
      switch current {
      case .opDef(let node): definition = .opDef(node)
      case .thmOrAssumpDef(let node): definition = .thmOrAssumpDef(node)
      default: definition = nil
      }
      guard let definition else {
        return try .fact(
          .opAppl(
            generator.addError(
              items.last!.location ?? location,
              "Internal Error: Found unexpected node kind after FindingOpName"
            )))
      }
      for argument in walk.definitionArgs { allArgs.append(argument) }
      let (symbol, currentParams): (SymbolNode, [FormalParamNode]) =
        switch definition {
        case .opDef(let node): (.opDef(node), node.params ?? [])
        case .thmOrAssumpDef(let node): (.thmOrAssumpDef(node), node.params)
        }
      let operands: [ExprOrOpArgNode] = currentParams.map { param in
        let copy = generator.createFormalParam(param.name, param.arity, param.location)
        params.append(copy)
        return param.arity == 0
          ? .opAppl(generator.createOpAppl(.formalParam(copy), [], location))
          : .opArg(generator.createOpArg(.formalParam(copy), location))
      }
      current = .opAppl(generator.createOpAppl(symbol, operands, location))
    }
    if case .opArg(let argument) = current {
      if expectedArity == 0 {
        return try .fact(
          .opAppl(
            generator.addError(
              location, "Selected operator argument when expression expected."
            )))
      }
      if params.count + substInPrefix.count > 0 {
        let `operator` = argument.op
        let newParams = (0..<max(0, getSymbolArity(`operator`))).map { paramIndex in
          generator.createFormalParam("NewParam\(paramIndex)", 0, nil)
        }
        params.append(contentsOf: newParams)
        // Deviation from SANY: Generator#selectorToNode applies the operator to opDefArgArray, empty here, instead of its new parameters, so it rejects every operator argument selected behind an instance or a definition's parameters.
        current = .opAppl(
          generator.createOpAppl(
            `operator`,
            newParams.map { .opAppl(generator.createOpAppl(.formalParam($0), [], location)) },
            location
          ))
      }
    }
    if !isFact {
      let isAssumeProve =
        switch current {
        case .thmOrAssumpDef(let node):
          if case .assumeProve = node.body { true } else { false }
        case .label(let node): node.isAssumeProve
        default: false
        }
      if isAssumeProve {
        return try .fact(
          .opAppl(
            generator.addError(
              location, "ASSUME/PROVE used where an expression is required."
            )))
      }
      if case .thmOrAssumpDef(let node) = current, case .opAppl(let body) = node.body {
        let step = proofStepOperators.get(body.operator.name)
        if let step {
          return try .fact(
            .opAppl(
              generator.addError(
                location, "\(step) proof step selected instead of expression."
              )))
        }
      }
    }
    let applicationSymbol: SymbolNode? =
      switch current {
      case .formalParam(let node): .formalParam(node)
      case .opDecl(let node): .opDecl(node)
      case .thmOrAssumpDef(let node): .thmOrAssumpDef(node)
      case .opDef(let node) where node.defKind == .userDefined || node.defKind == .builtIn:
        .opDef(node)
      default: nil
      }
    if let applicationSymbol {
      return expectedArity > 0
        ? .fact(.opArg(generator.createOpArg(applicationSymbol, location)))
        : .fact(.opAppl(generator.createOpAppl(applicationSymbol, walk.definitionArgs, location)))
    }
    if case .opArg(let node) = current { return .fact(.opArg(node)) }
    switch current {
    case .opDef, .module:
      if isFact || isDef, case .opDef(let node) = current { return .fact(.opDef(node)) }
      return try .fact(
        .opAppl(
          generator.addError(
            location, "Module instantiation selected instead of expression."
          )))
    default: break
    }
    let currentExpression: ExprNode? =
      switch current {
      case .opAppl(let node): .opAppl(node)
      case .numeral(let node): .numeral(node)
      case .string(let node): .string(node)
      case .decimal(let node): .decimal(node)
      case .letIn(let node): .letIn(node)
      case .label(let node): .label(node)
      case .at(let node): .at(node)
      case .substIn(let node): .substIn(node)
      case .apSubstIn(let node): .apSubstIn(node)
      default: nil
      }
    var expression = currentExpression!
    for prefix in substInPrefix.reversed() {
      expression = .substIn(generator.copySubstIn(prefix, expression))
    }
    let lambda = params.count > 0 ? generator.createLambda(params, expression, location) : nil
    if expectedArity > 0 {
      guard let lambda, params.count == expectedArity else {
        return try .fact(
          .opAppl(
            generator.addError(
              location,
              "Expected operator argument with arity \(expectedArity) but found one of arity \(params.count)."
            )))
      }
      return .fact(.opArg(generator.createOpArg(.opDef(lambda), location)))
    }
    if params.count != allArgs.count {
      return try .fact(
        .opAppl(
          generator.addError(
            location,
            "Expected \(params.count) arguments but found \(allArgs.count)."
          )))
    }
    if let lambda {
      return .fact(.opAppl(generator.createOpAppl(.opDef(lambda), allArgs, location)))
    }
    let operand: ExprOrOpArgNode
    switch expression {
    case .opAppl(let node): operand = .opAppl(node)
    case .numeral(let node): operand = .numeral(node)
    case .string(let node): operand = .string(node)
    case .decimal(let node): operand = .decimal(node)
    case .letIn(let node): operand = .letIn(node)
    case .label(let node): operand = .label(node)
    case .at(let node): operand = .at(node)
    case .substIn(let node): operand = .substIn(node)
    case .apSubstIn(let node): operand = .apSubstIn(node)
    }
    return try .fact(
      .opAppl(generator.createOpAppl(.opDef(generator.getBuiltin("$Nop")), [operand], location)))
  }
}
