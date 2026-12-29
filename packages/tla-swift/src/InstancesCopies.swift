/// tla-ts src/instances.ts, lines 1077-1360

func getFunctionBody(_ definition: Definition) -> Expression {
  if definition.isSelfReferential == true {
    let expression = Expression(
      kind: .letIn,
      location: Point(line: definition.location.line, column: definition.location.column))
    expression.definitions = [definition]
    expression.body = createSyntheticIdentifier(definition.name, definition.location)
    return expression
  }
  return getFunctionConstruction(definition)
}

func getOperatorDefinition(_ definition: Definition) -> Definition {
  if definition.kind == .operatorDef { return definition }
  let operatorDefinition = Definition(
    kind: .operatorDef, name: definition.name, body: getFunctionBody(definition),
    isLocal: definition.isLocal, isRecursive: false, location: definition.location)
  operatorDefinition.params = []
  return operatorDefinition
}

func withInstanceParams(_ definition: Definition, _ params: [OperatorParam]) -> Definition {
  if params.count == 0 {
    let copy = definition.copy()
    return copy
  }
  let copy = getOperatorDefinition(definition).copy()
  copy.params = params + copy.params
  return copy
}

func copyDefinition(_ rewrite: Rewrite, _ key: String) -> String {
  let cached = rewrite.copies.get(key)
  if cached != nil { return cached! }
  let instantiation = rewrite.instantiation
  guard let definition = instantiation.getDefinition(key) else { return key }
  let getRewriteCopy: (String) -> String? = { target in getCopy(rewrite, target) }
  return instantiation.addDefinition(
    key, definition.name, false, getRewriteCopy,
    { copyKey in
      rewrite.copies.set(key, copyKey)
      let rename = createRenamer(rewrite)
      let unboundRewrite = getMode(rewrite, rewrite.mode)
      let binding: CopyBinding? =
        definition.kind == .operatorDef && rewrite.mode == .normal ? CopyBinding() : nil
      var bodyRewrite = unboundRewrite
      if let binding = binding {
        bodyRewrite.binding = binding
        bodyRewrite.selections = WeakMap<Expression, Expression>()
      }
      let usedRewrite = bodyRewrite
      let mapped = renameParams(
        mapDefinition(definition) { child, bound in
          substitute(child, usedRewrite, bindNames([:], bound, rename))
        },
        rename)
      let bindings =
        binding?.isReaching == true ? rewrite.getReachedSubstitutions(key) : []
      let body: Expression
      if bindings.count == 0 {
        body = mapped.body
      } else {
        let expression = Expression(
          kind: .letIn,
          location: Point(
            line: mapped.body.location.line, column: mapped.body.location.column))
        expression.definitions = bindings.map { entry in
          let definition = Definition(
            kind: .operatorDef, name: getSubstitutionName(entry.key),
            body: entry.value, isLocal: true, isRecursive: false, location: entry.value.location)
          definition.params = []
          return definition
        }
        expression.body = mapped.body
        // TLC has no such LET, so the call stack it prints has no position for it.
        body = expression
      }
      let lets = instantiation.boundSubstitutions.lets
      if body !== mapped.body { lets.set(body, instantiation) }
      let withBody = mapped.copy()
      withBody.body = body
      let copied = withInstanceParams(withBody, instantiation.params)
      let carried =
        definition.body.kind == .letIn && lets.has(definition.body)
        ? substitutionFrames.get(definition.body.body!) : nil
      let frames =
        (substitutionFrames.get(definition.body) ?? []) + (carried ?? [])
      if frames.count > 0 && copied.kind == .operatorDef {
        substitutionFrames.set(body === mapped.body ? copied.body : mapped.body, frames)
      }
      return copied
    },
    nil)
}

func getDefinitionFreeNames(_ definition: Definition) -> [String] {
  if definition.kind == .function {
    return definition.bounds.flatMap { getFreeNames($0.set) }
      + getFreeNames(definition.body, Set(getBoundNames(definition.bounds)))
  }
  return getFreeNames(definition.body, Set(definition.params.map { param in param.name }))
}

func sortByDependencies(_ definitions: [Definition]) -> [Definition] {
  var named: [String: Definition] = [:]
  for definition in definitions { named[definition.name] = definition }
  var sorted: [Definition] = []
  var visited: Set<ObjectIdentifier> = []
  func visit(_ definition: Definition) {
    if visited.contains(ObjectIdentifier(definition)) { return }
    visited.insert(ObjectIdentifier(definition))
    for name in getDefinitionFreeNames(definition) {
      let dependency = named[name]
      if let dependency = dependency { visit(dependency) }
    }
    sorted.append(definition)
  }
  for item in definitions { visit(item) }
  return sorted
}

func createInstantiation(_ instantiation: Instantiation) -> InstantiationKeys {
  let modes = RewriteModes()
  let substitutedNames = Set(
    instantiation.substitutions.entries.flatMap { entry in getFreeNames(entry.value) })
  var bound: [(key: String, value: Expression)]?
  var freeNames: [String: [String]] = [:]
  func getReachedNames(_ key: String) -> Set<String> {
    var reached: Set<String> = []
    var visited: Set<String> = [key]
    var pending: [String] = [key]
    while let next = pending.popLast() {
      let definition = instantiation.getDefinition(next)
      let names =
        freeNames[next] ?? (definition != nil ? getDefinitionFreeNames(definition!) : [])
      freeNames[next] = names
      for name in names {
        if instantiation.substitutions.has(name) {
          reached.insert(name)
        } else if !visited.contains(name) && instantiation.isParameterized(name) {
          visited.insert(name)
          pending.append(name)
        }
      }
    }
    return reached
  }
  func getReachedSubstitutions(_ key: String) -> [(key: String, value: Expression)] {
    if bound == nil {
      bound = instantiation.substitutions.entries.filter { entry in
        isBoundOnce(entry.value, instantiation)
      }
    }
    if bound!.count == 0 { return bound! }
    let reached = getReachedNames(key)
    return bound!.filter { entry in reached.contains(entry.key) }
  }
  func isUnchanged(_ key: String) -> Bool {
    getReachedNames(key).allSatisfy { name in
      instantiation.identitySubstitutions.contains(name)
    }
  }
  func createRewrite(_ mode: RewriteMode) -> Rewrite {
    let created = Rewrite(
      instantiation: instantiation, substitutedNames: substitutedNames,
      copies: OrderedMap<String, String>(), mode: mode, modes: modes,
      getReachedSubstitutions: getReachedSubstitutions, isUnchanged: isUnchanged,
      selections: WeakMap<Expression, Expression>())
    modes.rewrites[mode] = created
    return created
  }
  let rewrite = createRewrite(.normal)
  _ = createRewrite(.enabled)
  _ = createRewrite(.primed)
  let getNormalCopy: (String) -> String? = { target in getCopy(rewrite, target) }
  func getEntry(_ key: String, _ copy: String, _ reservedKey: String?) -> String {
    let frame = instantiation.frame
    let definition = instantiation.getDefinition(copy)
    guard let frame = frame, let definition = definition else { return copy }
    return instantiation.addDefinition(
      key,
      definition.name,
      true,
      getNormalCopy,
      { _ in
        let operatorDefinition = getOperatorDefinition(definition)
        let copied = operatorDefinition.copy()
        copied.body = withBoundFrames(
          operatorDefinition.body, [frame], instantiation.boundSubstitutions)
        return copied
      },
      reservedKey)
  }
  return InstantiationKeys(
    getKey: { key, reservedKey in
      let copy = getCopy(rewrite, key)
      if let copy = copy { return getEntry(key, copy, reservedKey) }
      return key
    },
    getLocalKey: { key in
      let copy = getCopy(rewrite, key)
      if let copy = copy { return getEntry(key, copy, nil) }
      guard let definition = instantiation.getDefinition(key) else { return key }
      return instantiation.addDefinition(
        key, definition.name, false, getNormalCopy,
        { _ in
          let copied = definition.copy()
          copied.body = definition.body
          return copied
        }, nil)
    },
    getQualifiedKey: { key, reservedKey in
      let copy = getCopy(rewrite, key)
      if let copy = copy { return getEntry(key, copy, reservedKey) }
      guard let definition = instantiation.getDefinition(key) else { return key }
      return instantiation.addDefinition(
        key, definition.name, true, getNormalCopy,
        { _ in withInstanceParams(definition, instantiation.params) },
        reservedKey)
    })
}

func hasLetInstance(_ expression: Expression) -> Bool {
  (expression.kind == .letIn && expression.instances != nil)
    || getChildren(expression).contains(where: hasLetInstance)
}

func expandLetInstances(
  _ expression: Expression,
  _ instantiate: (_ instance: Instance, _ lets: [Definition]) throws -> [Definition],
  _ lets: [Definition], _ outerInstances: [Instance]
) throws -> Expression {
  let visibleLets = expression.kind == .letIn ? lets + expression.definitions : lets
  let ownInstances = expression.kind == .letIn ? (expression.instances ?? []) : []
  let mapped = try mapChildren(expression) { child, _ in
    try expandLetInstances(
      child, instantiate, visibleLets,
      outerInstances + ownInstances.filter { isBefore($0.location, child.location) })
  }
  guard mapped.kind == .letIn, let instances = mapped.instances else {
    let children = getChildren(expression)
    return getChildren(mapped).enumerated().allSatisfy { index, child in
      child === getItem(children, index)
    } ? expression : mapped
  }
  var current = mapped.definitions
  for instance in instances {
    let next = mapped.definitions.first { definition in
      isBefore(instance.location, definition.location)
    }
    let index = next == nil ? current.count : current.firstIndex { $0 === next! }!
    let isTaken = outerInstances.contains { outer in
      outer.name == instance.name && outer.module == instance.module
    }
    let copies = try instantiate(instance, visibleLets).filter { copy in
      !isInstantiated(copy)
        || (!isTaken && current.allSatisfy { definition in definition.name != copy.name })
    }
    current = Array(current[..<index]) + copies + Array(current[index...])
  }
  let result = mapped.copy()
  result.definitions = current
  return result
}

func getUnnamedStatement(_ theorem: Theorem) -> Expression? {
  if theorem.name == nil, case .expression(let statement) = theorem.statement {
    return statement
  }
  return nil
}

func getLetInstanceExpansion(
  _ module: Module,
  _ instantiate:
    @escaping (_ instance: Instance, _ lets: [Definition], _ lookup: Lookup) throws
    -> [Definition]
) -> ((_ expression: Expression, _ lookup: Lookup) throws -> Expression)? {
  let hasLetInstances =
    module.definitions.contains { definition in hasLetInstance(definition.body) }
    || module.assumptions.contains { assumption in hasLetInstance(assumption.expression) }
    || module.theorems.contains { theorem in
      let statement = getUnnamedStatement(theorem)
      return statement != nil && hasLetInstance(statement!)
    }
  guard hasLetInstances else { return nil }
  return { expression, lookup in
    try expandLetInstances(
      expression, { instance, lets in try instantiate(instance, lets, lookup) }, [], [])
  }
}
