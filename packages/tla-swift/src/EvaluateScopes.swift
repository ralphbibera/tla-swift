/// tla-ts src/evaluate.ts, lines 807-834, 3177-3289 and 4480-4495: how names are bound and found.

func lookupScope(_ scope: Scope?, _ name: String) -> ScopeBinding? {
  var entry: Scope?
  var frame = 0
  var current = scope
  while let node = current {
    if node.frame != frame {
      frame = node.frame
      entry = node
    }
    if node.name == name {
      guard case .operator(.closure(let closure)) = node.binding, closure.isScopedAtLookup else {
        return node.binding
      }
      return .operator(
        .closure(
          Closure(
            name: closure.name, params: closure.params, body: closure.body, scope: entry,
            site: closure.site, definition: closure.definition)))
    }
    current = node.parent
  }
  return nil
}

func getSubstituteClosure(_ expression: Expression, _ scope: Scope?) -> Closure? {
  if case .operator(.closure(let closure)) = lookupScope(scope, expression.operatorName!) {
    return closure
  }
  return nil
}

func bindValue(_ scope: Scope?, _ name: String, _ value: Value) -> Scope {
  Scope(
    name: name, binding: .value(ValueBinding(value: value, argument: nil, isSelf: false)),
    parent: scope)
}

func bindSelf(_ scope: Scope?, _ name: String, _ value: Value) -> Scope {
  Scope(
    name: name, binding: .value(ValueBinding(value: value, argument: nil, isSelf: true)),
    parent: scope)
}

func isRecursiveOperator(_ definition: Definition) -> Bool {
  definition.kind == .operatorDef && definition.isRecursive && definition.params.count > 0
}

func getLetSites(_ definitions: [Definition]) -> [CodeSite] {
  definitions.map { definition in
    createCodeSite(
      definition.kind == .function ? getFunctionConstruction(definition) : definition.body)
  }
}

// TLC finds a RECURSIVE operator with parameters by its definition, not in its context, so every definition reaches it.
func chainRecursiveOperatorsFirst(
  _ definitions: [Definition], _ nodes: [Scope], _ outer: Scope?
) -> Scope? {
  var scope = outer
  for index in 0..<definitions.count where isRecursiveOperator(definitions[index]) {
    nodes[index].parent = scope
    scope = nodes[index]
  }
  for index in 0..<definitions.count where !isRecursiveOperator(definitions[index]) {
    nodes[index].parent = scope
    scope = nodes[index]
  }
  return scope
}

// Each worker thread gets its own monotonically increasing frame counter.
private let lastScopeFrame = ThreadLocalUInt()

/// In tla-ts an operator of a LET holds the scope that holds the operator. Swift never frees such a pair, so the closure
/// gets its scope in lookupScope instead. Only a LET with a RECURSIVE operator beside a definition without parameters
/// still holds itself: there a definition can call an operator whose body uses a later definition.
func bindDefinitions(
  _ definitions: [Definition], _ context: Context, _ reevaluated: ReevaluatedDefinitions? = nil,
  _ sites: [CodeSite?]? = nil
) -> Scope? {
  let hasRecursive = definitions.contains { $0.isRecursive }
  let isSelfHeld =
    hasRecursive
    && definitions.contains { !($0.kind == .operatorDef && $0.params.count > 0) }
  let frameValue = lastScopeFrame.get() &+ 1
  lastScopeFrame.set(frameValue)
  let frame = Int(bitPattern: frameValue)
  var nodes: [Scope] = []
  nodes.reserveCapacity(definitions.count)
  for index in 0..<definitions.count {
    nodes.append(
      Scope(name: definitions[index].name, binding: callerScope.binding, parent: nil, frame: frame))
  }
  var scope = context.scope
  for index in 0..<nodes.count {
    nodes[index].parent = scope
    scope = nodes[index]
  }
  if hasRecursive { scope = chainRecursiveOperatorsFirst(definitions, nodes, context.scope) }
  var isRecursiveValueAtOrAfter = false
  for index in stride(from: definitions.count - 1, through: 0, by: -1) {
    let definition = definitions[index]
    let isValueOperator = definition.kind == .operatorDef && definition.params.count == 0
    isRecursiveValueAtOrAfter =
      isRecursiveValueAtOrAfter || (definition.isRecursive && isValueOperator)
    // TLC's LET evaluates an operator without parameters in the context before it, which TLCEval#tlcEval tells from an empty one.
    let isInScopeBefore = isValueOperator && !isRecursiveValueAtOrAfter
    let isReevaluated =
      (definition.kind == .operatorDef && definition.params.count > 0)
      || (reevaluated?.impure.has(ObjectIdentifier(definition)) ?? false)
    let body = definition.kind == .function ? getFunctionConstruction(definition) : definition.body
    if isReevaluated {
      let isScopedAtLookup = !isInScopeBefore && !isSelfHeld
      nodes[index].binding = .operator(
        .closure(
          Closure(
            name: definition.name,
            params: definition.kind == .operatorDef ? definition.params : noParams, body: body,
            scope: isInScopeBefore ? nodes[index].parent : isScopedAtLookup ? nil : scope,
            site: getItem(sites, index) ?? nil, isScopedAtLookup: isScopedAtLookup)))
    } else {
      let ownScope: Scope?
      if isInScopeBefore {
        ownScope = nodes[index].parent
      } else if isSelfHeld {
        ownScope = scope
      } else {
        // A function finds itself by its own binding, so the scope before it is enough. The node without a name keeps the context from being empty.
        ownScope = Scope(name: "", binding: callerScope.binding, parent: nodes[index].parent)
      }
      nodes[index].binding = .thunk(
        Thunk(
          expression: body, site: (getItem(sites, index) ?? nil).map { .code($0) },
          scope: ownScope, state: context.state, next: context.next, control: .clear,
          isStreamed: definition.kind == .operatorDef
            && (reevaluated?.streamed.has(ObjectIdentifier(definition)) ?? false),
          isRebuilt: (definition.kind == .operatorDef || definition.isSelfReferential != true)
            && reevaluated?.isFunctionRebuilt == true,
          isNamed: context.isNaming))
    }
  }
  if let coverage = context.environment.coverage, coverage.current != -1 {
    for index in 0..<nodes.count {
      // TLC finds the definitions an instanced body calls as OpDefNodes, not as the LazyValues of a LET instance, so it evaluates them in the caller's CostModel.
      if case .thunk(let thunk) = nodes[index].binding, !isCalledCopy(definitions[index]) {
        thunk.site = .node(getLazyValueNode(coverage, coverage.current, thunk.expression))
      }
    }
  }
  return scope
}

// TLC's LET conses only its arity-0 definitions onto the context that TLCEval#tlcEval caches under when it is empty.
func isTlcContextEmpty(_ scope: Scope?) -> Bool {
  var current = scope
  while let node = current {
    guard case .operator(.closure(let closure)) = node.binding, closure.params.count != 0 else {
      return false
    }
    if !closure.isScopedAtLookup {
      var letScope = closure.scope
      while let inner = letScope, inner !== node { letScope = inner.parent }
      if letScope !== node { return false }
    }
    current = node.parent
  }
  return true
}
