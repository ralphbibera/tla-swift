/// tla-ts src/contracts/lower.ts
import Foundation

extension Lowering {
  func getCallable(
    _ outer: any ContractSyntaxExpression,
    _ scope: ContractScope
  ) throws -> ContractCallable {
    let node = skipWrappers(outer)
    if let arrow = node as? any ContractArrowFunction {
      let names = arrow.parameters.map { parameter -> String in
        if let ident = parameter.name as? any ContractIdentifier { return ident.text }
        return "value"
      }
      return ContractCallable(
        names: names,
        apply: { args in
          guard let body = arrow.body else {
            throw TlaInvariantError("A value that must be present is missing")
          }
          return try self.lowerBody(
            body,
            self.bind(scope, try self.bindParameters(arrow.parameters, args)))
        },
        parameters: arrow.parameters)
    }
    let symbol = getValueSymbol(checker, node)
    let local = symbol.flatMap { scope.locals.get(ObjectIdentifier($0)) }
    let signature = getType(node).getCallSignatures().first
    let names = (signature?.getParameters() ?? []).map(\.name)
    if let apply = local?.apply {
      return ContractCallable(names: names, apply: apply, parameters: [])
    }
    if let found = getDefinition(symbol), case .operator(let definition) = found.definition {
      return ContractCallable(
        names: names,
        apply: { args in
          try self.applyDefinition(
            .operator(definition),
            found.specFile,
            Array(args.prefix(definition.lambda.parameters.count)),
            scope,
            node)
        },
        parameters: definition.lambda.parameters)
    }
    throw TlaTypeScriptError("Pass a formula here, as value => formula", node)
  }

  func formatLambda(_ callable: ContractCallable, _ scope: ContractScope) throws -> ContractTerm {
    let names = callable.names.map { scope.names.getFresh($0) }
    let body = try callable.apply(names.map { ContractTerm(value: simple($0)) })
    return ContractTerm(
      text: "LAMBDA \(names.joined(separator: ", ")) : \(body.text)",
      precedence: CONDITIONAL,
      apply: callable.apply)
  }

  func bindVariable(
    _ callable: ContractCallable,
    _ scope: ContractScope,
    _ index: Int = 0
  ) -> (text: String, term: ContractTerm) {
    let pattern = index < callable.parameters.count ? callable.parameters[index].name : nil
    if let arrayPattern = pattern as? any ContractArrayBindingPattern {
      let names = arrayPattern.elements.map { element -> String in
        if let binding = element as? any ContractBindingElement,
          let ident = binding.name as? any ContractIdentifier
        {
          return scope.names.getFresh(ident.text)
        }
        return scope.names.getFresh("value")
      }
      let term = getKnownTuple(names.map { ContractTerm(value: simple($0)) })
      return (term.text, term)
    }
    let base = index < callable.names.count ? callable.names[index] : "value"
    let term = ContractTerm(value: simple(scope.names.getFresh(base)))
    return (term.text, term)
  }

  func lowerBinder(
    _ token: String,
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let isBounded = node.arguments.count > 1
    let callableIndex = isBounded ? 1 : 0
    let callableArg = try contractGetPresent(
      callableIndex < node.arguments.count ? node.arguments[callableIndex] : nil)
    let callable = try getCallable(callableArg, scope)
    let count = max(1, callable.names.count)
    let variables = (0..<count).map { bindVariable(callable, scope, $0) }
    let domain = isBounded ? " \\in \(try lower(node.arguments[0], scope).text)" : ""
    let body = try callable.apply(variables.map(\.term))
    let varList = variables.map(\.text).joined(separator: ", ")
    return ContractTerm(
      text: "\(token) \(varList)\(domain) : \(body.text)",
      precedence: CONDITIONAL)
  }

  func getField(
    _ object: ContractTerm,
    _ name: String,
    _ node: any ContractNode
  ) throws -> ContractTerm {
    if let known = (object.fields ?? object.parts)?.get(name) {
      return known
    }
    if object.moment != nil {
      throw TlaTypeScriptError("This state has no variable \(name)", node)
    }
    if try isFieldName(name) {
      return ContractTerm(value: atom("\(wrap(object.value, ATOM)).\(name)"))
    }
    let key = try getConstant(.string(name), node)
    return ContractTerm(value: atom("\(wrap(object.value, ATOM))[\(key.text)]"))
  }

  func getStaleTerm(_ term: ContractTerm, _ isStale: Bool) -> ContractTerm {
    guard isStale else { return term }
    var copy = term
    copy.isStale = true
    return copy
  }

  func freeze(_ scope: ContractScope, _ isStale: (ContractTerm) -> Bool) -> ContractScope {
    var updated = scope
    let locals = ContractTerms()
    for entry in scope.locals.entries {
      locals.set(entry.key, getStaleTerm(entry.value, isStale(entry.value)))
    }
    updated.locals = locals
    return updated
  }

  func requireWriter(
    _ scope: ContractScope,
    _ node: any ContractNode
  ) throws -> ContractWriterHandle {
    guard let writer = scope.writer else {
      throw TlaTypeScriptError(
        "tla-ts can't prove a contract with this operator: use it in an invariant, a property or a specification",
        node)
    }
    return writer
  }

  func lowerTemporal(
    _ outer: any ContractSyntaxExpression,
    _ scope: ContractScope,
    _ writer: ContractWriterHandle
  ) throws -> (term: ContractTerm, isAction: Bool) {
    let node = skipWrappers(outer)
    let inner = freeze(scope) { $0.moment != nil || $0.reads != nil }
    let states = [writer.current, writer.next]
    if let arrow = node as? any ContractArrowFunction {
      let count = arrow.parameters.count
      var bodyScope = bind(inner, try bindParameters(arrow.parameters, Array(states.prefix(count))))
      bodyScope.moduleState = count > 1 ? nil : writer.current
      let body = try contractGetPresent(arrow.body)
      return (try lowerBody(body, bodyScope), count > 1)
    }
    if let call = node as? any ContractCallExpression,
      contractGetOperatorName(program, call.expression) == "cdot"
    {
      return (try lowerComposition(call, inner, writer), true)
    }
    if let found = getDefinition(getValueSymbol(checker, node)) {
      let count: Int
      switch found.definition {
      case .contract: count = 2
      case .operator(let opDef): count = opDef.lambda.parameters.count
      case .value: count = -1
      }
      if count >= 0 {
        var callScope = inner
        callScope.moduleState = writer.current
        let term = try applyDefinition(
          found.definition,
          found.specFile,
          Array(states.prefix(count)),
          callScope,
          node)
        return (term, count > 1)
      }
    }
    var exprScope = inner
    exprScope.moduleState = writer.current
    return (try lower(node, exprScope), false)
  }

  func lowerSubscript(
    _ node: (any ContractSyntaxExpression)?,
    _ scope: ContractScope,
    _ writer: ContractWriterHandle
  ) throws -> String {
    guard let node else { return writer.subscriptText }
    return formatSubscript(try lowerTemporal(node, scope, writer).term.text)
  }

  func lowerComposition(
    _ node: any ContractCallExpression,
    _ scope: ContractScope,
    _ writer: ContractWriterHandle
  ) throws -> ContractTerm {
    let first = try lowerTemporal(node.arguments[0], scope, writer).term
    let second = try lowerTemporal(node.arguments[1], scope, writer).term
    return getGuarded("\\cdot", first.value, second.value, 1)
  }

  func lowerTemporalOperator(
    _ `operator`: String,
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm? {
    let args = node.arguments
    switch `operator` {
    case "always", "eventually":
      let writer = try requireWriter(scope, node)
      let operand = try lowerTemporal(args[0], scope, writer)
      let token = `operator` == "always" ? "[]" : "<>"
      if !operand.isAction {
        return ContractTerm(text: "\(token)\(wrap(operand.term.value, ATOM))", precedence: 4)
      }
      let subscriptText = try lowerSubscript(args.count > 1 ? args[1] : nil, scope, writer)
      let text =
        `operator` == "always"
        ? "[][\(operand.term.text)]_\(subscriptText)"
        : "<><<\(operand.term.text)>>_\(subscriptText)"
      return ContractTerm(text: text, precedence: 4)
    case "leadsTo":
      let writer = try requireWriter(scope, node)
      let cause = try lowerTemporal(args[0], scope, writer).term
      let effect = try lowerTemporal(args[1], scope, writer).term
      return getGuarded("~>", cause.value, effect.value, 1)
    case "whilePlus":
      return getGuarded("-+->", try lower(args[0], scope).value, try lower(args[1], scope).value, 1)
    case "WF", "SF":
      let writer = try requireWriter(scope, node)
      let action = try lowerTemporal(args[0], scope, writer).term
      let subscriptText = try lowerSubscript(args.count > 1 ? args[1] : nil, scope, writer)
      return ContractTerm(value: atom("\(`operator`)_\(subscriptText)(\(action.text))"))
    case "enabled":
      let writer = try requireWriter(scope, node)
      var inner = freeze(scope) {
        $0.moment == .next || ($0.moment == nil && $0.reads == .next)
      }
      inner.moduleState = nil
      let formula = try getCallable(args[0], inner)
      return getPrefix("ENABLED", try formula.apply([writer.next]).value, 4)
    case "EE", "AA":
      let lambdaNode = skipWrappers(args[0])
      guard let lambda = lambdaNode as? any ContractArrowFunction,
        let parameter = lambda.parameters.first
      else {
        throw TlaTypeScriptError("Write this as (hidden: { x: T }) => formula", args[0])
      }
      let names = getType(parameter).getProperties().map { property in
        (field: property.name, name: scope.names.getFresh(property.name))
      }
      let fields = OrderedMap<String, ContractTerm>()
      for entry in names {
        fields.set(entry.field, ContractTerm(value: simple(entry.name)))
      }
      let hidden = getRecord(fields)
      let bodyNode = try contractGetPresent(lambda.body)
      let body = try lowerBody(bodyNode, bind(scope, try bindParameters([parameter], [hidden])))
      return ContractTerm(
        text: "\\\(`operator`) \(names.map(\.name).joined(separator: ", ")) : \(body.text)",
        precedence: CONDITIONAL)
    default:
      return nil
    }
  }

  func lowerEquated(
    _ outer: any ContractSyntaxExpression,
    _ other: any ContractSyntaxExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let node = skipWrappers(outer)
    if let erasedGhosts = scope.erasedGhosts,
      let object = node as? any ContractObjectLiteralExpression,
      let stateType = program.main.stateType,
      getType(other) === stateType
    {
      return try lowerObject(object, scope, erasedGhosts)
    }
    return try lower(node, scope)
  }

  func lowerConstantOperator(
    _ `operator`: String,
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm? {
    let args = node.arguments
    if let infix = contractInfixOperators[`operator`] {
      return ContractTerm(
        value: getBinary(infix, try lower(args[0], scope).value, try lower(args[1], scope).value))
    }
    if let guarded = contractGuardedOperators[`operator`] {
      if `operator` == "divide" { try requireWriter(scope, node).useReals() }
      return getGuarded(
        guarded, try lower(args[0], scope).value, try lower(args[1], scope).value, 6)
    }
    if let prefix = contractPrefixOperators[`operator`] {
      return getPrefix(`operator`, try lower(args[0], scope).value, prefix)
    }
    switch `operator` {
    case "eq":
      if isGhostUpdate(args[0], scope) || isGhostUpdate(args[1], scope) {
        return ContractTerm(value: TRUE)
      }
      return getEqual(
        try lowerEquated(args[0], args[1], scope),
        try lowerEquated(args[1], args[0], scope))
    case "Set":
      let items = try args.map { try lower($0, scope).text }
      return ContractTerm(value: atom("{\(items.joined(separator: ", "))}"))
    case "Record":
      guard let fields = try lower(args[0], scope).fields else {
        throw TlaTypeScriptError("Write the record as { name: set }", args[0])
      }
      let inner = fields.entries.map { "\($0.key) : \($0.value.text)" }.joined(separator: ", ")
      return ContractTerm(value: atom("[\(inner)]"))
    case "Tuple":
      let parts = try args.map { wrap(try lower($0, scope).value, ATOM) }
      return ContractTerm(text: parts.joined(separator: " \\X "), precedence: 6)
    case "Seq", "Cardinality", "IsFiniteSet":
      return ContractTerm(value: getApplication(`operator`, [try lower(args[0], scope).value]))
    case "Fn":
      let from = try lower(args[0], scope).text
      let to = try lower(args[1], scope).text
      return ContractTerm(value: atom("[\(from) -> \(to)]"))
    case "domain":
      let values = try lower(args[0], scope)
      if checker.isArrayLikeType(getType(args[0])) {
        return ContractTerm(
          value: getBinary(
            RANGE,
            getNumber(0),
            getBinary(MINUS, getLength(values.value), contractOne.value)))
      }
      return getPrefix("DOMAIN", values.value, PREFIX_DOMAIN)
    case "apply":
      let fn = try lower(args[0], scope)
      let key = try lower(args[1], scope)
      return ContractTerm(value: atom("\(wrap(fn.value, ATOM))[\(key.text)]"))
    case "except":
      let key = try lower(args[1], scope)
      let position = checker.isArrayLikeType(getType(args[0])) ? getPosition(key) : key
      let base = try lower(args[0], scope).text
      let replacement = try lower(args[2], scope).text
      return ContractTerm(value: atom("[\(base) EXCEPT ![\(position.text)] = \(replacement)]"))
    case "SubSeq":
      let loweredArgs = try args.map { try lower($0, scope).value }
      return ContractTerm(value: getApplication(`operator`, loweredArgs))
    default:
      return nil
    }
  }

  func lowerOperator(
    _ `operator`: String,
    _ node: any ContractCallExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm {
    let args = node.arguments
    if args.contains(where: { $0 is any ContractSpreadElement }) {
      throw TlaTypeScriptError("Write each argument out: TLA+ has no spread", node)
    }
    if let lowered = try lowerConstantOperator(`operator`, node, scope) {
      return lowered
    }
    if let lowered = try lowerTemporalOperator(`operator`, node, scope) {
      return lowered
    }
    switch `operator` {
    case "forall":
      return try lowerBinder("\\A", node, scope)
    case "exists":
      return try lowerBinder("\\E", node, scope)
    case "choose":
      return try lowerBinder("CHOOSE", node, scope)
    case "filter":
      let callable = try getCallable(args[1], scope)
      let variable = bindVariable(callable, scope)
      let domain = try lower(args[0], scope).text
      let body = try callable.apply([variable.term]).text
      return ContractTerm(value: atom("{\(variable.text) \\in \(domain) : \(body)}"))
    case "map":
      let callable = try getCallable(args[1], scope)
      let variable = bindVariable(callable, scope)
      let result = try callable.apply([variable.term])
      // SANY reads {x \in S : y \in T} as a filter.
      let text = result.operator == MEMBER.token ? wrap(result.value, ATOM) : result.text
      let domain = try lower(args[0], scope).text
      return ContractTerm(value: atom("{\(text) : \(variable.text) \\in \(domain)}"))
    case "mapsTo":
      let callable = try getCallable(args[1], scope)
      let variable = bindVariable(callable, scope)
      let domain = try lower(args[0], scope).text
      let body = try callable.apply([variable.term]).text
      return ContractTerm(
        value: atom("[\(variable.text) \\in \(domain) |-> \(body)]"),
        mapping: ContractTermMapping(variable: variable.text, domain: domain, body: body))
    case "label":
      let nameNode = skipWrappers(args[0])
      guard let name = nameNode as? any ContractStringLiteral else {
        throw TlaTypeScriptError("Write the label as a string", nameNode)
      }
      return ContractTerm(
        text: "\(name.text):: \(try lower(args[1], scope).text)",
        precedence: CONDITIONAL)
    default:
      throw TlaTypeScriptError("TLA.\(`operator`) can't be part of a formula", node)
    }
  }

  func lowerArrayMethod(
    _ node: any ContractCallExpression,
    _ callee: any ContractPropertyAccessExpression,
    _ scope: ContractScope
  ) throws -> ContractTerm? {
    let args = node.arguments
    let array = try lower(callee.expression, scope)
    let length = getLength(array.value)
    let name = callee.name.text

    func each(_ token: String) throws -> ContractTerm {
      let callable = try getCallable(args[0], scope)
      let position = ContractTerm(value: simple(scope.names.getFresh("position")))
      let known = array.elements
      let item = ContractTerm(value: atom("\(wrap(array.value, ATOM))[\(position.text)]"))
      let callArgs = Array(
        [item, ContractTerm(value: getBinary(MINUS, position.value, contractOne.value))].prefix(
          max(1, callable.names.count)))
      let body = try callable.apply(callArgs)
      let end: ContractValue
      if token != "|->", let prefix = scope.prefix, prefix.length == length.text {
        end = prefix.end.value
      } else if let known {
        end = getNumber(Int64(known.count))
      } else {
        end = length
      }
      let domain = getBinary(RANGE, contractOne.value, end).text
      if token == "|->" {
        return ContractTerm(value: atom("[\(position.text) \\in \(domain) |-> \(body.text)]"))
      }
      return ContractTerm(
        text: "\(token) \(position.text) \\in \(domain) : \(body.text)",
        precedence: CONDITIONAL)
    }

    switch name {
    case "every":
      return try each("\\A")
    case "some":
      return try each("\\E")
    case "map":
      return try each("|->")
    case "filter":
      let callable = try getCallable(args[0], scope)
      if callable.names.count != 1 { return nil }
      return ContractTerm(
        value: atom("SelectSeq(\(array.text), \(try formatLambda(callable, scope).text))"))
    case "includes":
      if !isPrimitiveType(getType(args[0])) {
        throw TlaTypeScriptError(
          "JavaScript compares objects by reference here: use some((item) => TLA.eq(item, …))",
          node)
      }
      let position = ContractTerm(value: simple(scope.names.getFresh("position")))
      let isFound = getPlainEqual(
        ContractTerm(value: atom("\(wrap(array.value, ATOM))[\(position.text)]")),
        try lower(args[0], scope))
      let domain = getBinary(RANGE, contractOne.value, length).text
      return ContractTerm(
        text: "\\E \(position.text) \\in \(domain) : \(isFound.text)",
        precedence: CONDITIONAL)
    case "slice":
      if args.isEmpty { return array }
      if args.count > 1 || !(args[0] is any ContractNumericLiteral) {
        throw TlaTypeScriptError(
          "JavaScript counts a negative index from the end and stops at the length: write TLA.SubSeq(values, first, last), which counts from 1",
          node)
      }
      return ContractTerm(
        value: getApplication(
          "SubSeq",
          [array.value, getPosition(try lower(args[0], scope)).value, length]))
    case "with":
      throw TlaTypeScriptError(
        "JavaScript throws for an index outside the array, and TLA+ leaves the array as it is: write TLA.except(values, index, value)",
        node)
    default:
      return nil
    }
  }

}
