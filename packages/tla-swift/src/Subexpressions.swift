import Foundation

/// Selector resolution for TLA+ subexpression references such as `Op!1`,
/// `M!Op!2`, `Op!l!1` and labels reached through LET clauses.
struct Subexpressions {
  struct Selector {
    enum Kind {
      case name(String, [Expression])
      case operand(String)
      case bound([Expression])
      case at
      case colon
    }
    let kind: Kind
    let location: Location
    let argumentLocation: Location?

    var isName: Bool {
      if case .name = kind { return true }
      return false
    }

    var name: String? {
      if case .name(let name, _) = kind { return name }
      return nil
    }

    var nameArguments: [Expression] {
      if case .name(_, let args) = kind { return args }
      return []
    }

    var selectorArguments: [Expression] {
      switch kind {
      case .name(_, let args): return args
      case .bound(let args): return args
      default: return []
      }
    }

    var displayName: String {
      switch kind {
      case .name(let name, _): return name
      case .operand(let operand): return Int(operand) == nil ? operand : "argument selector \(operand)"
      case .bound: return "!(...)"
      case .at: return "@"
      case .colon: return ":"
      }
    }
  }

  static func operandIndex(_ operand: String, _ count: Int) -> Int {
    if let number = Int(operand) {
      return number >= 1 && number <= count ? number - 1 : -1
    }
    if operand == "<<" { return count > 0 ? 0 : -1 }
    return count == 2 ? 1 : -1
  }

  static func isOperandName(_ name: String) -> Int? {
    guard let index = Int(name), index > 0 else { return nil }
    return index
  }

  /// Splits the trailing numeric operand selector off a name expression's parts.
  static func trailingOperand(_ parts: [NamePart]) -> (base: [NamePart], index: Int)? {
    guard parts.count > 1, let last = parts.last, let index = isOperandName(last.name),
      index > 0, last.arguments.isEmpty
    else { return nil }
    return (Array(parts.dropLast()), index)
  }

  static func unwrap(_ expression: Expression) -> (body: Expression, substitutions: [(Symbol, Expression)]) {
    var body = expression
    var substitutions: [(Symbol, Expression)] = []
    while body.operation == .substitution || body.operation == .label {
      if body.operation == .substitution {
        substitutions.append(contentsOf: body.substitutions)
        body = body.arguments[0]
      } else {
        body = body.arguments[0]
      }
    }
    return (body, substitutions)
  }

  static func plainOperand(of expression: Expression, index: Int) -> Expression? {
    let body = unwrap(expression).body
    guard index > 0, index <= body.arguments.count else { return nil }
    return body.arguments[index - 1]
  }

  /// Returns the operand selected by a 1-based index, preserving any
  /// substitution wrapper around the expression.
  static func operand(of expression: Expression, index: Int) -> Expression? {
    let unwrapped = unwrap(expression)
    guard index > 0, index <= unwrapped.body.arguments.count else { return nil }
    let selected = unwrapped.body.arguments[index - 1]
    if expression.operation == .substitution || !unwrapped.substitutions.isEmpty {
      let wrapped = Expression(.substitution, [selected], at: selected.location)
      wrapped.substitutions = unwrapped.substitutions
      return wrapped
    }
    return selected
  }

  static func findLabel(_ expression: Expression, named name: String) -> Expression? {
    if expression.operation == .label {
      if expression.text == name { return expression.arguments[0] }
      return findLabel(expression.arguments[0], named: name)
    }
    if expression.operation == .letIn {
      return findLabel(expression.arguments[0], named: name)
    }
    for argument in expression.arguments {
      if let found = findLabel(argument, named: name) { return found }
    }
    if let other = expression.other, let found = findLabel(other, named: name) {
      return found
    }
    for bound in expression.bounds {
      if let domain = bound.domain, let found = findLabel(domain, named: name) {
        return found
      }
    }
    return nil
  }

  static func findLetDefinition(_ expression: Expression, named name: String) -> Symbol? {
    if expression.operation == .letIn {
      if let symbol = expression.definedSymbols.first(where: { $0.name == name }) {
        return symbol
      }
      for symbol in expression.definedSymbols {
        if let definition = symbol.definition,
          let found = findLetDefinition(definition.body, named: name)
        {
          return found
        }
      }
      return findLetDefinition(expression.arguments[0], named: name)
    }
    for argument in expression.arguments {
      if let found = findLetDefinition(argument, named: name) { return found }
    }
    return nil
  }

  static func select(_ expression: Expression, inside body: Expression, index: Int) -> Expression? {
    guard let selected = operand(of: body, index: index) else { return nil }
    let wrapped = Expression(.substitution, [selected], at: selected.location)
    wrapped.substitutions = body.substitutions
    return wrapped
  }
}

extension Subexpressions {
  final class SelectionRun {
    enum Outcome {
      case selected(Expression)
      case failed
    }

    private let reference: Expression
    private let location: Location
    private let selectors: [Selector]
    private let isOperator: Bool
    private let lookup: (String) -> Symbol?
    private let standardLookup: (String) -> Symbol?
    private let resolveArgument: (Expression, Bool) throws -> Void
    private let emit: (String, Location) throws -> Void
    private let moduleName: String
    private let globalLookup: (String) -> Symbol?

    private var params: [(name: String, arity: Int, symbol: Symbol?)] = []
    private var args: [Expression] = []
    private var lets: [[Symbol]] = []
    private var substitutions: [(Symbol, Expression)] = []
    private var substitutionLocation: Location?
    private var selectorIndex = 0
    private var operatorIndex = -1
    private var current: Expression?
    private var isFailed = false
    private var deferredError: (String, Location)?
    var deferredSelectionError: (String, Location)? { deferredError }
    private var resolvedArguments: Set<ObjectIdentifier> = []
    private var unwrappedSelections: Set<ObjectIdentifier> = []

    init(
      reference: Expression,
      isOperator: Bool,
      lookup: @escaping (String) -> Symbol?,
      resolveArgument: @escaping (Expression, Bool) throws -> Void,
      emit: @escaping (String, Location) throws -> Void,
      moduleName: String
    ) {
      self.reference = reference
      self.location = reference.location
      var built = Self.makeSelectors(reference.parts)
      for index in built.indices where !built[index].isName {
        if case .bound = built[index].kind {
          let selector = built[index]
          let end: Location
          if index + 1 < built.count {
            let next = built[index + 1].location
            let column = max(selector.location.beginColumn, next.beginColumn - 2)
            end = Location(
              module: selector.location.module, beginLine: next.beginLine,
              beginColumn: column, endLine: next.beginLine, endColumn: column)
          } else {
            end = reference.location
          }
          built[index] = Selector(
            kind: selector.kind,
            location: Location(
              module: selector.location.module, beginLine: selector.location.beginLine,
              beginColumn: selector.location.beginColumn, endLine: end.endLine,
              endColumn: end.endColumn),
            argumentLocation: selector.argumentLocation)
        }
      }
      self.selectors = built
      self.isOperator = isOperator
      self.lookup = lookup
      self.standardLookup = lookup
      self.resolveArgument = resolveArgument
      self.emit = emit
      self.moduleName = moduleName
      self.globalLookup = lookup
    }

    static func makeSelectors(_ parts: [NamePart]) -> [Selector] {
      parts.enumerated().map { index, part in
        if index > 0 {
          if part.arguments.isEmpty {
            switch part.name {
            case "<<", ">>":
              return Selector(kind: .operand(part.name), location: part.location, argumentLocation: nil)
            case ":":
              return Selector(kind: .colon, location: part.location, argumentLocation: nil)
            case "@":
              return Selector(kind: .at, location: part.location, argumentLocation: nil)
            default:
              if Int(part.name) != nil {
                return Selector(kind: .operand(part.name), location: part.location, argumentLocation: nil)
              }
            }
          }
          if part.name == "()" {
            return Selector(
              kind: .bound(part.arguments), location: part.location,
              argumentLocation: part.argumentLocation)
          }
        }
        return Selector(
          kind: .name(part.name, part.arguments), location: part.location,
          argumentLocation: part.argumentLocation)
      }
    }

    private func isBefore(_ left: Location, _ right: Location) -> Bool {
      left.beginLine < right.beginLine
        || (left.beginLine == right.beginLine && left.beginColumn < right.beginColumn)
    }

    private func withRangeEnd(_ start: Location, _ end: Location) -> Location {
      Location(
        module: start.module, beginLine: start.beginLine, beginColumn: start.beginColumn,
        endLine: end.endLine, endColumn: end.endColumn)
    }

    private func report(_ range: Location?, _ message: String) throws -> Outcome {
      let target = range ?? location
      try emit(message, target)
      isFailed = true
      return .failed
    }

    private func resolveArguments(_ arguments: [Expression]) throws {
      for argument in arguments {
        let id = ObjectIdentifier(argument)
        if resolvedArguments.insert(id).inserted {
          try resolveArgument(argument, false)
        }
      }
    }

    private func definitionArity(_ symbol: Symbol) -> Int {
      if let definition = symbol.definition { return definition.parameters.count }
      return symbol.arity
    }

    private func foundDefinition(
      _ name: String, arguments: [Expression]
    ) throws -> (symbol: Symbol, name: String, args: [Expression], earlier: Int)? {
      guard let symbol = lookup(name), symbol.definition != nil else { return nil }
      return (symbol, name, arguments, arguments.count)
    }

    private func findDefinition(local: [Symbol]?) throws -> (
      symbol: Symbol, name: String, args: [Expression], earlier: Int
    )? {
      let start = selectors[selectorIndex].location
      var names: [String] = []
      var collected: [Expression] = []
      while selectorIndex < selectors.count {
        let selector = selectors[selectorIndex]
        if !selector.isName && local == nil {
          let endSelector = selectors[selectorIndex > 0 ? selectorIndex - 1 : 0]
          let message = "Unknown operator: `\(names.joined(separator: "!"))'."
          _ = try report(withRangeEnd(start, endSelector.location), message)
          return nil
        }
        if selector.isName, let name = selector.name {
          let selectorArgs = selector.nameArguments
          names.append(name)
          let joined = names.joined(separator: "!")
          let definition: Symbol?
          if let local {
            definition = local.first { $0.name == joined && $0.definition != nil }
          } else {
            definition = lookup(joined)
              ?? (selectorIndex < selectors.count - 1 ? standardLookup(joined) : nil)
          }
          collected.append(contentsOf: selectorArgs)
          if let candidate = definition {
            if candidate.definition?.isInstance == true {
              if selectorIndex == selectors.count - 1 {
                let range = selectors[selectorIndex].location
                _ = try report(range, "Operator name \(joined) is incomplete.")
                return nil
              }
            } else {
              try resolveDefinitionArguments(collected, symbol: candidate)
              return (candidate, joined, collected, collected.count - selectorArgs.count)
            }
          }
        }
        selectorIndex += 1
      }
      let lastIndex = selectors.lastIndex { $0.isName }
      if let lastIndex {
        let end = selectors[lastIndex].location
        let range = withRangeEnd(start, end)
        let message = "Unknown operator: `\(names.joined(separator: "!"))'."
        _ = try report(range, message)
      } else {
        _ = try report(location, "Unknown operator: `\(names.joined(separator: "!"))'.")
      }
      return nil
    }

    private func resolveDefinitionArguments(_ arguments: [Expression], symbol: Symbol) throws {
      let parameters = symbol.definition?.parameters ?? []
      for (index, argument) in arguments.enumerated() {
        let id = ObjectIdentifier(argument)
        if resolvedArguments.insert(id).inserted {
          let isOperatorParameter = index < parameters.count && parameters[index].arity > 0
          try resolveArgument(argument, isOperatorParameter)
        }
      }
    }

    private func definitionBody(_ symbol: Symbol) -> Expression {
      let definition = symbol.definition!
      var body = definition.body
      while body.operation == .substitution {
        if substitutionLocation == nil { substitutionLocation = body.location }
        substitutions.append(contentsOf: body.substitutions)
        body = body.arguments[0]
      }
      return body
    }

    private func enterDefinition(local: [Symbol]?) throws -> Outcome? {
      guard let found = try findDefinition(local: local) else {
        isFailed = true
        return .failed
      }
      let symbol = found.symbol
      let definition = symbol.definition!
      let arity = definitionArity(symbol)
      let isLast = selectorIndex == selectors.count - 1
      if found.args.count != arity {
        let range = (found.args.isEmpty ? selectors[selectorIndex].argumentLocation : nil)
          ?? location
        let message =
          "The operator \(found.name) requires \(arity - found.earlier) arguments."
        if !isOperator || found.args.count != 0 {
          _ = try report(range, message)
          return .failed
        }
        deferredError = (message, range)
      }
      let isOverride =
        local == nil && found.earlier == 0 && arity > 0
        && selectorIndex == selectors.count - 2
        && { if case .colon = selectors[selectorIndex + 1].kind { return true } else { return false } }()
        && globalLookup(found.name) == nil
      if isLast || isOverride {
        params.append(
          contentsOf: definition.parameters.map { ($0.name, $0.arity, Optional($0)) })
        args.append(contentsOf: found.args)
        current = definitionBody(symbol)
        selectorIndex = selectors.count
        return nil
      }
      let definitionLocation = definition.location
      if definition.isRecursive && isBefore(location, definitionLocation) {
        let range = selectors[selectorIndex].location
        _ = try report(
          range, "Subexpression of  `\(found.name)' used inside the operator's definition.")
        return .failed
      }
      params.append(contentsOf: definition.parameters.map { ($0.name, $0.arity, Optional($0)) })
      args.append(contentsOf: found.args)
      current = definitionBody(symbol)
      operatorIndex = selectorIndex
      selectorIndex += 1
      return nil
    }

    private func labelFound(_ expression: Expression?, name: String) -> (
      label: Expression, body: Expression, lets: [[Symbol]]
    )? {
      guard let expression else { return nil }
      var lets: [[Symbol]] = []
      var node = expression
      while true {
        if node.operation == .label {
          if node.text == name { return (node, node.arguments[0], lets) }
          return nil
        }
        if node.operation == .letIn {
          lets.append(node.definedSymbols)
          node = node.arguments[0]
          continue
        }
        break
      }
      return findLabelChildren(node, name: name, lets: &lets)
    }

    private func findLabelChildren(
      _ expression: Expression, name: String, lets: inout [[Symbol]]
    ) -> (label: Expression, body: Expression, lets: [[Symbol]])? {
      if expression.operation == .label {
        return expression.text == name ? (expression, expression.arguments[0], lets) : nil
      }
      if expression.operation == .letIn {
        var innerLets = lets
        innerLets.append(expression.definedSymbols)
        return findLabelChildren(expression.arguments[0], name: name, lets: &innerLets)
      }
      if expression.operation == .lambda || expression.operation == .operatorArgument {
        return nil
      }
      if expression.operation == .setMap {
        if let found = findLabelChildren(expression.arguments[0], name: name, lets: &lets) {
          return found
        }
        for bound in expression.bounds {
          if let domain = bound.domain,
            let found = findLabelChildren(domain, name: name, lets: &lets)
          {
            return found
          }
        }
        return nil
      }
      if expression.operation == .function || expression.operation == .recursiveFunction {
        for bound in expression.bounds {
          if let domain = bound.domain,
            let found = findLabelChildren(domain, name: name, lets: &lets)
          {
            return found
          }
        }
        if let first = expression.arguments.first {
          return findLabelChildren(first, name: name, lets: &lets)
        }
        return nil
      }
      if expression.operation == .except {
        for argument in expression.arguments {
          if let found = findLabelChildren(argument, name: name, lets: &lets) { return found }
        }
        for update in expression.updates {
          for path in update.path {
            if let found = findLabelChildren(path, name: name, lets: &lets) { return found }
          }
          if let found = findLabelChildren(update.value, name: name, lets: &lets) { return found }
        }
        return nil
      }
      var children: [Expression] = []
      switch expression.operation {
      case .boundedExists, .boundedForall, .boundedChoose:
        for bound in expression.bounds {
          if let domain = bound.domain { children.append(domain) }
        }
        children.append(contentsOf: expression.arguments)
      case .unboundedExists, .unboundedForall, .unboundedChoose, .temporalExists, .temporalForall:
        children.append(contentsOf: expression.arguments)
      case .caseOf:
        children.append(contentsOf: expression.arguments)
        if let other = expression.other { children.append(other) }
      default:
        children.append(contentsOf: expression.arguments)
        for bound in expression.bounds {
          if let domain = bound.domain { children.append(domain) }
        }
        if let other = expression.other { children.append(other) }
      }
      for child in children {
        if let found = findLabelChildren(child, name: name, lets: &lets) { return found }
      }
      return nil
    }

    private func followLabels() throws -> Outcome? {
      var owner = current
      while selectorIndex < selectors.count && !isFailed {
        let selector = selectors[selectorIndex]
        guard selector.isName, let name = selector.name else { return nil }
        let found = labelFound(owner, name: name)
        let missing = "Cannot find label `\(name)'."
        guard let found else {
          return try report(selector.location, missing)
        }
        lets.append(contentsOf: found.lets)
        let labelExpression = found.label
        let params = labelParameterSymbols(labelExpression)
        if selector.nameArguments.count != params.count {
          let message = "Label `\(name)' used with wrong number of arguments."
          if !isOperator { return try report(selector.location, message) }
          deferredError = (message, selector.location)
        }
        for (paramName, symbol) in params {
          paramsListAppend(paramName, symbol)
        }
        try resolveArguments(selector.nameArguments)
        args.append(contentsOf: selector.nameArguments)
        let next = selectorIndex + 1 < selectors.count ? selectors[selectorIndex + 1] : nil
        owner = found.body
        if next == nil || next?.isName == true {
          current = labelExpression
        } else {
          current = found.body
        }
        selectorIndex += 1
      }
      return nil
    }

    private func paramsListAppend(_ name: String, _ symbol: Symbol?) {
      params.append((name, 0, symbol))
    }

    private func labelParameterSymbols(_ expression: Expression) -> [(String, Symbol?)] {
      let symbols = expression.labelParameterSymbols
      guard let part = expression.parts.first else { return [] }
      var result: [(String, Symbol?)] = []
      for (index, argument) in part.arguments.enumerated() {
        guard argument.operation == .name, let first = argument.parts.first else { continue }
        result.append((first.name, index < symbols.count ? symbols[index] : nil))
      }
      return result
    }

    private func binder(_ expression: Expression) -> (
      names: [String], symbols: [Symbol], body: Expression, sets: [Expression]
    )? {
      switch expression.operation {
      case .boundedForall, .boundedExists, .boundedChoose,
        .unboundedForall, .unboundedExists, .unboundedChoose, .temporalForall, .temporalExists:
        guard let first = expression.arguments.first else { return nil }
        let symbols = expression.bounds.flatMap(\.symbols)
        var sets: [Expression] = []
        for bound in expression.bounds {
          if let domain = bound.domain { sets.append(domain) }
        }
        return (symbols.map(\.name), symbols, first, sets)
      case .setMap:
        guard let first = expression.arguments.first else { return nil }
        let symbols = expression.bounds.flatMap(\.symbols)
        var sets: [Expression] = []
        for bound in expression.bounds {
          if let domain = bound.domain { sets.append(domain) }
        }
        return (symbols.map(\.name), symbols, first, sets)
      case .setFilter:
        guard let bound = expression.bounds.first, let first = expression.arguments.first else {
          return nil
        }
        return (
          bound.symbols.map(\.name), bound.symbols, first, bound.domain.map { [$0] } ?? []
        )
      case .function, .recursiveFunction:
        guard let first = expression.arguments.first else { return nil }
        let symbols = expression.bounds.flatMap(\.symbols)
        var sets: [Expression] = []
        for bound in expression.bounds {
          if let domain = bound.domain { sets.append(domain) }
        }
        return (symbols.map(\.name), symbols, first, sets)
      default:
        return nil
      }
    }

    private func operands(_ expression: Expression) -> [Expression]? {
      switch expression.operation {
      case .apply, .and, .or, .conjunctionList, .disjunctionList, .ifThenElse,
        .tuple, .setEnumeration, .record, .setOfRecords, .product,
        .squareAction, .angleAction, .weakFairness, .strongFairness, .setOfFunctions,
        .prime, .unchanged, .enabled, .always, .eventually, .not:
        return expression.arguments
      case .functionApply:
        guard let function = expression.arguments.first else { return [] }
        let rest = Array(expression.arguments.dropFirst())
        return [function] + rest
      case .recordSelect:
        guard let record = expression.arguments.first else { return [] }
        let field = Expression(.string, at: expression.location)
        field.text = expression.text
        field.value = .string(expression.text)
        return [record, field]
      case .except:
        return expression.arguments.first.map { [$0] }
      case .at:
        return nil
      default:
        if expression.operation == .name || expression.operation == .numeral
          || expression.operation == .decimal || expression.operation == .string
        {
          return nil
        }
        return expression.arguments.isEmpty ? nil : expression.arguments
      }
    }

    private func enterScopes(_ node: Expression) -> Expression {
      node
    }

    private func selectOperand(_ selector: Selector) throws -> Outcome? {
      guard let selectedNode = current else {
        return try report(location, "Subexpression selection failed")
      }
      if case .colon = selector.kind { return nil }
      let range = selector.location
      if selectedNode.isSelectedSubexpression,
        !unwrappedSelections.contains(ObjectIdentifier(selectedNode))
      {
        guard case .operand(let operandName) = selector.kind,
          operandIndex(operandName, 1) == 0
        else {
          return try report(range, "Nonexistent operand specified by `\(selector.displayName)'.")
        }
        unwrappedSelections.insert(ObjectIdentifier(selectedNode))
        return nil
      }
      if selectedNode.operation == .label {
        current = selectedNode.arguments[0]
        return try selectOperand(selector)
      }
      let scoped = enterScopes(selectedNode)
      if scoped.operation == .letIn {
        let isFirst: Bool
        if case .operand(let operand) = selector.kind {
          isFirst = operandIndex(operand, 1) == 0
        } else {
          isFirst = false
        }
        if !isFirst {
          return try report(range, "A LET/IN expression has only one operand.")
        }
        lets.append(scoped.definedSymbols)
        self.current = scoped.arguments[0]
        return nil
      }
      if scoped.operation == .operatorArgument {
        let symbol = scoped.symbol
        if symbol?.name == "LAMBDA", let definition = symbol?.definition {
          let lambdaParams = definition.parameters
          if case .bound(let boundArgs) = selector.kind {
            if boundArgs.count != lambdaParams.count {
              return try report(
                range,
                "Selector with \(boundArgs.count) arguments used for LAMBDA expression taking \(lambdaParams.count) arguments.")
            }
            for param in lambdaParams { params.append((param.name, 0, param)) }
            try resolveArguments(boundArgs)
            args.append(contentsOf: boundArgs)
            self.current = definition.body
            return nil
          }
          if case .at = selector.kind {
            for param in lambdaParams { params.append((param.name, 0, param)) }
            self.current = definition.body
            return nil
          }
          let name: String
          if case .operand(let operand) = selector.kind {
            name = operand
          } else {
            name = selector.displayName
          }
          return try report(range, "Cannot use !\(name) to select subexpression of a LAMBDA.")
        }
        return try report(range, "Trying to select subexpression of an operator argument.")
      }
      if let binder = binder(scoped) {
        if case .bound(let boundArgs) = selector.kind {
          if boundArgs.count != binder.names.count {
            return try report(
              range,
              "Selector with \(boundArgs.count) argument(s) used for quantifier with \(binder.names.count) bound identifier(s).")
          }
          for symbol in binder.symbols { params.append((symbol.name, 0, symbol)) }
          try resolveArguments(boundArgs)
          args.append(contentsOf: boundArgs)
          self.current = binder.body
          return nil
        }
        if case .at = selector.kind {
          for symbol in binder.symbols { params.append((symbol.name, 0, symbol)) }
          self.current = binder.body
          return nil
        }
      }
      if scoped.operation == .caseOf {
        let conditions = stride(from: 0, to: scoped.arguments.count, by: 2).map {
          scoped.arguments[$0]
        }
        let bodies = stride(from: 1, to: scoped.arguments.count, by: 2).map {
          scoped.arguments[$0]
        }
        var arms: [(condition: Expression?, body: Expression?)] = []
        for index in conditions.indices {
          arms.append((conditions[index], index < bodies.count ? bodies[index] : nil))
        }
        if let other = scoped.other { arms.append((nil, other)) }
        if selectorIndex == selectors.count - 1 {
          return try report(range, "Subexpression of CASE must have form !i!j.")
        }
        let arm: (condition: Expression?, body: Expression?)?
        if case .operand(let operand) = selector.kind {
          let index = operandIndex(operand, arms.count)
          arm = index >= 0 ? arms[index] : nil
        } else {
          arm = nil
        }
        let nonexistent = "Nonexistent operand specified by `\(selector.displayName)'."
        guard let arm else { return try report(range, nonexistent) }
        selectorIndex += 1
        let next = selectors[selectorIndex]
        let part: Int
        if case .operand(let operand) = next.kind {
          part = operandIndex(operand, 2)
        } else {
          part = -1
        }
        let nextRange = next.location
        if part == -1 {
          return try report(
            nextRange, "Second selector for CASE subexpression must specify  one of two operands.")
        }
        let chosen = part == 0 ? arm.condition : arm.body
        guard let chosen else {
          return try report(nextRange, "Selecting OTHER in a CASE statement.")
        }
        self.current = chosen
        return nil
      }
      if scoped.operation == .except {
        if case .operand(let operand) = selector.kind,
          operandIndex(operand, scoped.updates.count + 1) > 0
        {
          return try report(range, "Selecting subexpression of an EXCEPT not yet implemented.")
        }
      }
      let instanceArgumentCount: Int = {
        guard scoped.operation == .apply, let symbol = scoped.symbol,
          let definition = symbol.definition, let source = symbol.instanceSource
        else { return 0 }
        return max(0, definition.parameters.count - source.arity)
      }()
      var operands = binder(scoped)?.sets ?? operands(scoped)
      if let instanceCount = Optional(instanceArgumentCount), instanceCount > 0,
        let list = operands
      {
        operands = Array(list.dropFirst(instanceCount))
      }
      let isIdentifier = scoped.operation == .name
      if operands == nil && !isIdentifier {
        return try report(range, "Selecting subexpression of expression that has none.")
      }
      let nonexistent = "Nonexistent operand specified by `\(selector.displayName)'."
      guard case .operand(let operandName) = selector.kind else {
        return try report(range, nonexistent)
      }
      let index = operandIndex(operandName, operands?.count ?? 0)
      guard let list = operands, index >= 0, index < list.count else {
        return try report(range, nonexistent)
      }
      let operand = list[index]
      var arity = 0
      if scoped.operation == .apply, let symbol = scoped.symbol,
        let definition = symbol.definition
      {
        let parameterIndex = instanceArgumentCount + index
        if parameterIndex < definition.parameters.count {
          arity = definition.parameters[parameterIndex].arity
        }
      }
      self.current = arity > 0 ? operatorArgument(operand, arity: arity) : operand
      return nil
    }

    private func operatorArgument(_ operand: Expression, arity: Int) -> Expression {
      if operand.operation == .operatorArgument, operand.symbol?.name == "LAMBDA" {
        return operand
      }
      let names = (0..<arity).map { index in
        let symbol = Symbol("_a\(index)", .parameter, at: operand.location)
        return symbol
      }
      let application = Expression(.apply, at: operand.location)
      if operand.operation == .apply || operand.operation == .operatorArgument,
        let symbol = operand.symbol
      {
        application.symbol = symbol
      } else if operand.operation == .name, let part = operand.parts.first {
        application.operation = .name
        application.parts = [part]
      }
      let uses = names.map { symbol -> Expression in
        let use = Expression(.apply, at: operand.location)
        use.symbol = symbol
        return use
      }
      application.arguments = uses
      let lambdaSymbol = Symbol(
        "LAMBDA", .definition, arity: names.count, at: operand.location)
      lambdaSymbol.definition = OperatorDefinition(
        name: "LAMBDA", parameters: names, body: application, location: operand.location,
        module: moduleName, isLocal: false)
      let result = Expression(.operatorArgument, at: operand.location)
      result.symbol = lambdaSymbol
      return result
    }

    private func wrapLets(_ body: Expression) -> Expression {
      var inner = body
      for definitions in lets.reversed() {
        let letExpression = Expression(.letIn, [inner], at: location)
        letExpression.definedSymbols = definitions
        inner = letExpression
      }
      return inner
    }

    private func finish() throws -> Outcome {
      let paramsCount = params.count
      let argsCount = args.count
      if paramsCount != argsCount {
        let message = "Expected \(paramsCount) arguments but found \(argsCount)."
        if !isOperator || argsCount > 0 {
          _ = try report(location, message)
          return .failed
        }
        deferredError = (message, location)
      }
      guard let current else {
        return try report(location, "Subexpression selection failed")
      }
      if current.operation == .operatorArgument && !isOperator {
        _ = try report(location, "Selected operator argument when expression expected.")
        return .failed
      }
      let base = wrapLets(current)
      func wrapSubstitutions(_ body: Expression) -> Expression {
        guard !substitutions.isEmpty else { return body }
        let wrapper = Expression(
          .substitution, [body], at: substitutionLocation ?? location)
        wrapper.substitutions = substitutions
        return wrapper
      }
      if paramsCount > 0 && argsCount == paramsCount {
        let symbols = params.compactMap { $0.symbol }
        if symbols.count == paramsCount {
          let lambdaSymbol = Symbol(
            "LAMBDA", .definition, arity: symbols.count, at: location)
          let lambdaDefinition = OperatorDefinition(
            name: "LAMBDA", parameters: symbols, body: wrapSubstitutions(base),
            location: location, module: moduleName, isLocal: false)
          lambdaDefinition.isSelection = true
          lambdaSymbol.definition = lambdaDefinition
          let application = Expression(.apply, args, at: location)
          application.symbol = lambdaSymbol
          return .selected(application)
        }
      }
      if paramsCount > 0 && argsCount == 0 {
        let symbols = params.compactMap { $0.symbol }
        if symbols.count == paramsCount {
          var lambdaParameters = symbols
          var lambdaBody = base
          if base.operation == .operatorArgument, base.symbol?.name == "LAMBDA",
            let inner = base.symbol?.definition
          {
            lambdaParameters += inner.parameters
            lambdaBody = inner.body
          }
          let lambdaSymbol = Symbol(
            "LAMBDA", .definition, arity: lambdaParameters.count, at: location)
          let lambdaDefinition = OperatorDefinition(
            name: "LAMBDA", parameters: lambdaParameters,
            body: wrapSubstitutions(lambdaBody), location: location,
            module: moduleName, isLocal: false)
          lambdaDefinition.isSelection = true
          lambdaSymbol.definition = lambdaDefinition
          let lambda = Expression(.operatorArgument, at: location)
          lambda.symbol = lambdaSymbol
          return .selected(lambda)
        }
      }
      return .selected(wrapSubstitutions(base))
    }

    func run() throws -> Outcome {
      let first = try enterDefinition(local: nil)
      if isFailed { return .failed }
      if let first {
        return first
      }
      if selectorIndex >= selectors.count {
        return try finish()
      }
      _ = try followLabels()
      if isFailed { return .failed }
      while selectorIndex < selectors.count && !isFailed {
        let selector = selectors[selectorIndex]
        if selector.isName {
          while current?.operation == .label { current = current?.arguments[0] }
          if let current { self.current = enterScopes(current) }
          guard let letExpression = current, letExpression.operation == .letIn else {
            let range = selectorIndex > 0 ? selectors[selectorIndex - 1].location : selector.location
            return try report(
              range, "A name selector here must be from a LET clause.")
          }
          lets.append(letExpression.definedSymbols)
          let local = letExpression.definedSymbols
          let last = try enterDefinition(local: local)
          if isFailed { return .failed }
          if let last { return last }
          _ = try followLabels()
          continue
        }
        if case .colon = selector.kind {
          let previous = selectorIndex > 0 ? selectors[selectorIndex - 1] : nil
          if previous?.isName != true {
            let range = previous?.location ?? selector.location
            return try report(range, "!: should not follow an operand selector.")
          }
          let next = selectorIndex + 1 < selectors.count ? selectors[selectorIndex + 1] : nil
          if next?.isName != true
            && (operatorIndex != selectorIndex - 1 || selectorIndex != selectors.count - 1)
          {
            return try report(
              selector.location,
              "`!:' can be used only after a name and either at the end after an\noperator name or before an operator name.")
          }
        }
        if let outcome = try selectOperand(selector) { return outcome }
        if isFailed { return .failed }
        selectorIndex += 1
      }
      if isFailed { return .failed }
      return try finish()
    }
  }
}
