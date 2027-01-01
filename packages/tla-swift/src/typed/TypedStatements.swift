import Foundation

/// A conjunct that the search has still to take, with the names it reads.
struct TypedStep {
  let expression: Expression
  let context: TypedContext
  /// Whether TLC evaluates it as a value once every variable is assigned, as it does with each conjunct after the first.
  var isTested = false
}

/// Compiles the initial predicate and the next-state relation to statements that assign variables.
extension TypedCompiler {
  private var allVariables: UInt64 {
    variables.count == 64 ? .max : (1 << UInt64(variables.count)) - 1
  }

  private func appendStatements(_ statements: [TypedStmt]) -> (start: Int32, end: Int32) {
    let start = Int32(stmts.count)
    stmts.append(contentsOf: statements)
    return (start, Int32(stmts.count))
  }

  /// Runs the code that `compile` emits as a statement of its own.
  private func runCode<Result>(_ statements: inout [TypedStmt], _ compile: () throws -> Result)
    throws -> Result
  {
    let start = position
    let result = try compile()
    if position != start {
      statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
    }
    return result
  }

  func compileAction(_ expression: Expression, isInit: Bool, scope: TypedScope = [:]) throws -> (
    start: Int32, end: Int32
  ) {
    var context = TypedContext(scope: scope)
    context.isInit = isInit
    context.isPrimedAllowed = !isInit
    context.assigned = 0
    return appendStatements(
      try compileSteps([TypedStep(expression: expression, context: context)][...], 0, 0, isInit))
  }

  private func compileSteps(
    _ steps: ArraySlice<TypedStep>, _ assigned: UInt64, _ modified: UInt64, _ isInit: Bool
  ) throws -> [TypedStmt] {
    var statements: [TypedStmt] = []
    guard let step = steps.first else {
      if isInferring { return [] }
      guard assigned == allVariables else {
        let start = position
        _ = deopt()
        return [TypedStmt(.run, codeStart: start, codeEnd: position)]
      }
      return [TypedStmt(.emit, imm: Int64(bitPattern: isInit ? .max : modified))]
    }
    guard code.count < codeLimit, stmts.count < codeLimit else {
      throw TypedDecline("too much code")
    }
    let rest = steps.dropFirst()
    let expression = step.expression
    var context = step.context
    context.assigned = assigned
    if !isInit, assigned == 0, rest.isEmpty, context.scope.isEmpty, !isReaderOpen,
      isReader(expression)
    {
      return try compileReader(expression, context)
    }

    func proceed(_ assigned: UInt64, _ modified: UInt64) throws {
      statements += try compileSteps(rest, assigned, modified, isInit)
    }
    func getNext(_ replacement: [TypedStep]) throws -> [TypedStmt] {
      try compileSteps(replacement + rest, assigned, modified, isInit)
    }
    func replace(_ replacement: Expression, _ context: TypedContext) throws {
      statements += try getNext([TypedStep(expression: replacement, context: context)])
    }
    func test() throws {
      switch try compileGuard(expression, context, &statements) {
      case .constant(false), .unreachable: return
      default: try proceed(assigned, modified)
      }
    }
    func isBranching(_ expression: Expression) throws -> Bool {
      try self.isBranching(expression, context.scope)
    }
    /// Whether an action can only be taken step by step, not evaluated.
    func isAction(_ expression: Expression) throws -> Bool {
      try isBranching(expression) || isActionLevel(expression, environment)
    }
    func compileCondition(_ condition: Expression) throws -> (operand: TypedOperand?, start: Int32)
    {
      let start = position
      return (try inferring { try self.compile(condition, context) }, start)
    }
    /// Takes `consequent` when the condition holds and `alternative` when it does not.
    func compileChoice(
      _ condition: Expression, _ consequent: () throws -> [TypedStmt],
      _ alternative: () throws -> [TypedStmt]
    ) throws -> [TypedStmt] {
      let (operand, start) = try compileCondition(condition)
      let end = position
      func getCode() -> [TypedStmt] {
        end == start ? [] : [TypedStmt(.run, codeStart: start, codeEnd: end)]
      }
      switch operand {
      case nil:
        _ = try consequent()
        _ = try alternative()
        return []
      case .constant(.boolean(let value)):
        return getCode() + (try value ? consequent() : alternative())
      case .register(let register, .bool):
        let first = appendStatements(try consequent())
        let second = appendStatements(try alternative())
        return [
          TypedStmt(
            .ifElse, codeStart: start, codeEnd: end, reg: register, childAStart: first.start,
            childAEnd: first.end, childBStart: second.start, childBEnd: second.end)
        ]
      default:
        _ = deopt()
        return [TypedStmt(.run, codeStart: start, codeEnd: position)]
      }
    }

    if step.isTested && assigned == allVariables
      && (isInit || environment.runtime.isWarningEnabled) && expression.kind != .unchanged
    {
      try test()
      return statements
    }
    switch expression.kind {
    case .and:
      statements += try getNext(
        expression.operands.enumerated().map {
          TypedStep(expression: $0.element, context: context, isTested: $0.offset > 0)
        })
    case .label:
      guard let body = expression.body else { throw TypedDecline() }
      try replace(body, context)
    case .or:
      statements += joinBranches(
        try expression.operands.map {
          try getNext([TypedStep(expression: $0, context: context)])
        })
    case .boxAction:
      guard let action = expression.action, let target = expression.subscript else {
        throw TypedDecline()
      }
      statements += joinBranches(
        try [action, getUnchangedWrapper(target, environment, false)].map {
          try getNext([TypedStep(expression: $0, context: context)])
        })
    case .ifThenElse:
      guard let condition = expression.condition, let consequent = expression.consequent,
        let alternative = expression.alternative
      else { throw TypedDecline() }
      statements += try compileChoice(
        condition, { try getNext([TypedStep(expression: consequent, context: context)]) },
        { try getNext([TypedStep(expression: alternative, context: context)]) })
    case .caseOf:
      guard try isAction(expression) else { return try testAndReturn() }
      func compileArms(_ index: Int) throws -> [TypedStmt] {
        if index < expression.arms.count {
          let arm = expression.arms[index]
          return try compileChoice(
            arm.condition, { try getNext([TypedStep(expression: arm.body, context: context)]) },
            { try compileArms(index + 1) })
        }
        if let other = expression.other {
          return try getNext([TypedStep(expression: other, context: context)])
        }
        let start = position
        _ = deopt()
        return [TypedStmt(.run, codeStart: start, codeEnd: position)]
      }
      statements += try compileArms(0)
    case .forall:
      // TLC takes the instances of a \A one after the other like conjuncts, so each witness inside of them leads to a successor.
      guard let body = expression.body, try isAction(body) else { return try testAndReturn() }
      var instances = [context]
      for bound in expression.bounds.reversed() {
        guard
          case .values(let values)? = try inferring({
            try self.getSource(bound.set, context, isOrdered: true)
          }), values.count * instances.count <= maximumUnrolledElements
        else { throw TypedDecline("branches under a dynamic \\A") }
        instances = try instances.flatMap { outer in
          try values.map { value in
            guard let inner = try bindPattern(bound.pattern, .constant(value), outer) else {
              throw TypedDecline("tuple length")
            }
            return inner
          }
        }
      }
      let ordered = instances.prefix(1) + instances.dropFirst().reversed()
      statements += try getNext(
        ordered.enumerated().map {
          TypedStep(expression: body, context: $0.element, isTested: isInit && $0.offset > 0)
        })
    case .functionApplication:
      guard try !isBranching(expression) else { throw TypedDecline("branches in a function") }
      try test()
    case .letIn:
      guard let body = expression.body else { throw TypedDecline() }
      var inner = context
      inner.scope = try runCode(&statements) {
        try bindDefinitions(getBoundDefinitions(expression, environment), context)
      }
      try replace(body, inner)
    case .exists:
      guard let body = expression.body else { throw TypedDecline() }
      let start = position
      var sources: [TypedSource] = []
      for (index, bound) in expression.bounds.enumerated() {
        let source =
          hasSameSetAsPrevious(expression.bounds, index)
          ? sources[index - 1]
          : try inferring { try self.getSource(bound.set, context, isOrdered: true) }
        guard let source else { return [] }
        sources.append(source)
        if case .unreachable = source {
          runEmitted(from: start)
          return statements
        }
      }
      runEmitted(from: start)
      statements += try compileExists(
        expression.bounds[...], sources[...],
        flatten(body).enumerated().map {
          TypedStep(expression: $0.element, context: context, isTested: $0.offset > 0)
        }, context, rest, assigned, modified, isInit)
    case .unchanged:
      guard !isInit, let target = expression.expression,
        let indexes = getUnchangedVariables(target, environment)?.map(\.index)
      else { throw TypedDecline("UNCHANGED") }
      guard indexes.allSatisfy({ $0 < variables.count }) else { return try testAndReturn() }
      var nowAssigned = assigned
      for index in indexes {
        let bit: UInt64 = 1 << UInt64(index)
        if nowAssigned & bit == 0 {
          let words = variableShapes[index]?.wordCount ?? 0
          statements.append(
            TypedStmt(.unchangedVar, target: Int32(index), secondary: Int32(words)))
          nowAssigned |= bit
          continue
        }
        // TLC warns about a variable that the step changed.
        let start = position
        let unchanged = Expression(kind: .unchanged, location: expression.location)
        unchanged.expression = createIdentifier(variables[index])
        var current = context
        current.assigned = nowAssigned
        guard
          case .register(let register, _)? = try inferring({
            try self.compile(unchanged, current)
          })
        else { continue }
        let skip = emitJump(.jumpIfTrue, register)
        _ = deopt()
        patch([skip])
        statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
      }
      try proceed(nowAssigned, modified)
    case .identifier, .apply:
      if let name = expression.operatorName ?? expression.name, context.scope[name] == nil,
        findGlobal(name) == nil
      {
        let operatorName = getBuiltinName(name, environment)
        if expression.args.count == 2, operatorName == "=" || operatorName == "\\in",
          let index = getAssignableIndex(expression.args[0], environment, isInit),
          index < variables.count,
          operatorName == "=" || assigned & (1 << UInt64(index)) == 0
        {
          let value = expression.args[1]
          let bit: UInt64 = 1 << UInt64(index)
          if operatorName == "=" {
            if try compileAssignment(index, value, context, &statements, assigned, isInit) {
              let isSame =
                !isInit && value.kind == .identifier
                && getStaticVariableIndex(value, environment, false) == index
              try proceed(assigned | bit, isSame ? modified : modified | bit)
            }
            return statements
          }
          statements += try compileMemberChoice(
            index, value, context, rest, assigned | bit, modified | bit, isInit)
          return statements
        }
        if operatorName == "=>", try isAction(expression.args[1]) {
          statements += try compileChoice(
            expression.args[0],
            { try getNext([TypedStep(expression: expression.args[1], context: context)]) },
            { try getNext([]) })
          return statements
        }
        try test()
        return statements
      }
      if expression.kind == .identifier, let name = expression.name {
        if let binding = context.scope[name] {
          guard case .expression(let body) = binding.kind else { return try testAndReturn() }
          // TLC takes a definition that it evaluated before as a value.
          if try binding.thunks[0] != nil && isBranching(body) {
            throw TypedDecline("branches of an evaluated definition")
          }
          var inner = context
          inner.scope = binding.scope
          inner.at = binding.at
          try replace(body, inner)
          return statements
        }
        if case .definition(let definition) = findGlobal(name), expression.location.range != nil,
          !environment.substitutions.has(name),
          try hasLookupValue(definition, environment)
        {
          return try testAndReturn()
        }
      }
      let start = position
      let callee = try resolve(expression, context)
      if position != start {
        statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
      }
      switch callee {
      case .body(let body, let inner)?:
        try replace(body, inner)
        return statements
      case .unreachable?: return statements
      default: break
      }
      try test()
    default: try test()
    }
    return statements

    func runEmitted(from start: Int32) {
      if position != start {
        statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
      }
    }
    func testAndReturn() throws -> [TypedStmt] {
      try test()
      return statements
    }
  }

  /// Whether a part of the next-state relation only looks at the state. It adds no successor: it is false, or an error because it leaves the variables open.
  private func isReader(_ expression: Expression) -> Bool {
    !isActionLevel(expression, environment)
      && !isExpressionImpure([expression], environment, .rethrown)
      && !isExpressionImpure([expression], environment, .traced)
  }

  /// Lets the interpreter look at a reader where the typed code can't tell that it is false.
  // Deviation from tla-ts: runPasses declines the whole specification for it.
  private func compileReader(_ expression: Expression, _ context: TypedContext) throws
    -> [TypedStmt]
  {
    if isInferring { return [] }
    isReaderOpen = true
    defer { isReaderOpen = false }
    let statements = try compileReader {
      try compileSteps([TypedStep(expression: expression, context: context)][...], 0, 0, false)
    }
    if statements == nil { needsInterpreter = true }
    if statements?.isEmpty == true { return [] }
    let range = appendStatements(statements ?? [])
    readers.append(expression)
    return [
      TypedStmt(
        .testReader, childAStart: range.start, childAEnd: range.end, imm: Int64(readers.count - 1))
    ]
  }

  /// Whether TLC can continue from an action in more than one way.
  private func isBranching(
    _ expression: Expression, _ scope: TypedScope, _ visited: Set<ObjectIdentifier> = []
  ) throws -> Bool {
    func isAnyBranching(_ parts: [Expression?], _ scope: TypedScope) throws -> Bool {
      try parts.contains { try $0.map { try isBranching($0, scope, visited) } ?? false }
    }
    func bindOperators(_ params: [OperatorParam], _ inner: TypedScope) throws -> TypedScope {
      var inner = inner
      for (param, argument) in zip(params, expression.args) where param.arity > 0 {
        inner[param.name] = try bindOperator(argument, param.arity, TypedContext(scope: scope))
      }
      return inner
    }
    switch expression.kind {
    case .and: return try isAnyBranching(expression.operands, scope)
    case .forall, .label: return try isAnyBranching([expression.body], scope)
    case .letIn:
      var inner = scope
      for definition in expression.definitions where !definition.params.isEmpty {
        inner[definition.name] = TypedBinding(
          .operator(params: definition.params, body: definition.body), scope: inner)
      }
      let values = expression.definitions.filter { $0.params.isEmpty }
      return try isAnyBranching([expression.body] + values.map(\.body), inner)
    case .ifThenElse:
      return try isAnyBranching([expression.consequent, expression.alternative], scope)
    case .caseOf: return try isAnyBranching(expression.arms.map(\.body) + [expression.other], scope)
    case .or, .exists, .boxAction, .angleAction, .selection, .subexpression: return true
    case .functionApplication: return hasBranches(expression, environment, OrderedSet())
    case .identifier, .apply:
      guard let name = expression.operatorName ?? expression.name else { return true }
      if let binding = scope[name] {
        switch binding.kind {
        case .operand: return false
        case .expression(let body): return try isBranching(body, binding.scope, visited)
        case .operator(let params, let body):
          return try isBranching(body, bindOperators(params, binding.scope), visited)
        case .function: return true
        }
      }
      if case .definition(let definition) = findGlobal(name) {
        let id = ObjectIdentifier(definition)
        if visited.contains(id) { return definition.params.contains { $0.arity > 0 } }
        return try isBranching(
          definition.body, bindOperators(definition.params, [:]), visited.union([id]))
      }
      return try getBuiltinName(name, environment) == "=>"
        && isAnyBranching(Array(expression.args.suffix(1)), scope)
    default: return false
    }
  }

  /// Statements that go through each branch in turn.
  private func joinBranches(_ branches: [[TypedStmt]]) -> [TypedStmt] {
    var branches = branches.filter { !$0.isEmpty }
    guard var last = branches.popLast() else { return [] }
    while let previous = branches.popLast() {
      let first = appendStatements(previous)
      let second = appendStatements(last)
      last = [
        TypedStmt(
          .branch, childAStart: first.start, childAEnd: first.end, childBStart: second.start,
          childBEnd: second.end)
      ]
    }
    return last
  }

  /// Nil while the inference has no value yet for a variable that the code reads.
  private func inferring<Result>(_ compile: () throws -> Result) throws -> Result? {
    if !isInferring { return try compile() }
    do { return try compile() } catch is TypedUnknownVariable { return nil }
  }

  private func compileGuard(
    _ expression: Expression, _ context: TypedContext, _ statements: inout [TypedStmt]
  ) throws -> TypedTruth {
    let start = position
    guard let operand = try inferring({ try self.compile(expression, context) }) else {
      return .dynamic
    }
    switch operand {
    case .register(let register, .bool):
      statements.append(
        TypedStmt(.evalGuard, codeStart: start, codeEnd: position, reg: register))
      return .dynamic
    case .constant(.boolean(let value)):
      if position != start {
        statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
      }
      return .constant(value)
    default:
      _ = deopt()
      statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
      return .unreachable
    }
  }

  /// False when the search never gets past the assignment.
  private func compileAssignment(
    _ index: Int, _ value: Expression, _ context: TypedContext, _ statements: inout [TypedStmt],
    _ assigned: UInt64, _ isInit: Bool
  ) throws -> Bool {
    let start = position
    guard isInferring else {
      guard let shape = variableShapes[index] else { throw TypedDecline("unknown variable") }
      let operand = try convert(compile(value, context, shape), to: shape)
      guard case .register(let register, _) = operand else {
        statements.append(TypedStmt(.run, codeStart: start, codeEnd: position))
        return false
      }
      let isAssigned = assigned & (1 << UInt64(index)) != 0
      let kind: TypedStmtKind =
        isInit
        ? (isAssigned ? .checkVarEqual : .assignVar)
        : (isAssigned ? .checkNextVarEqual : .assignNextVar)
      statements.append(
        TypedStmt(
          kind, codeStart: start, codeEnd: position, reg: register, target: Int32(index),
          secondary: Int32(shape.wordCount)))
      return true
    }
    guard let operand = try inferring({ try self.compile(value, context) }) else { return true }
    guard let shape = try getShape(operand) else { return false }
    try inferVariable(index, shape)
    return true
  }

  func inferVariable(_ index: Int, _ shape: TypedShape) throws {
    if isShapeFixed[index] { return }
    guard let known = variableShapes[index] else {
      variableShapes[index] = shape
      isInferenceChanged = true
      return
    }
    let joined = try shapes.join(known, shape, isWidened: isWidening)
    if !isSameShape(known, joined) {
      variableShapes[index] = joined
      isInferenceChanged = true
    }
  }

  /// `x' \in S` takes the elements in TLC's order.
  private func compileMemberChoice(
    _ index: Int, _ set: Expression, _ context: TypedContext, _ rest: ArraySlice<TypedStep>,
    _ assigned: UInt64, _ modified: UInt64, _ isInit: Bool
  ) throws -> [TypedStmt] {
    var statements: [TypedStmt] = []
    let start = position
    if isInferring {
      if isConstant(set, context.scope) {
        if let value = try catchTlaError({ try evaluateConstant(set, context.scope) }) {
          try inferVariable(index, shapes.getElementShape(value))
        }
      } else if let source = try inferring({
        try self.getSource(set, context, isOrdered: true)
      }) {
        switch source {
        case .set(_, let universe): try inferVariable(index, shapes.joinValues(universe.values))
        case .range, .ordered: try inferVariable(index, .int(nil))
        default: break
        }
      }
      return try compileSteps(rest, assigned, modified, isInit)
    }
    guard let shape = variableShapes[index] else { throw TypedDecline("unknown variable") }
    let source = try getSource(set, context, isOrdered: true)
    let end = position
    func assign(_ operand: TypedOperand, from start: Int32) throws -> [TypedStmt] {
      guard case .register(let register, _) = try convert(operand, to: shape) else {
        return [TypedStmt(.run, codeStart: start, codeEnd: position)]
      }
      let assignment = TypedStmt(
        isInit ? .assignVar : .assignNextVar, codeStart: start, codeEnd: position, reg: register,
        target: Int32(index), secondary: Int32(shape.wordCount))
      return [assignment] + (try compileSteps(rest, assigned, modified, isInit))
    }
    if case .values(let values) = source {
      var table = ContiguousArray<Int64>()
      for value in values {
        guard let words = try catchTlaError({ try shape.encode(value) }) ?? nil else {
          throw TypedDecline("choice outside of the variable's values")
        }
        table.append(contentsOf: words)
      }
      if start != end { statements.append(TypedStmt(.run, codeStart: start, codeEnd: end)) }
      let register = createRegisters(shape.wordCount)
      let body = appendStatements(try assign(.register(register, shape), from: position))
      statements.append(
        TypedStmt(
          .loopTable, auxReg: register, secondary: Int32(shape.wordCount), childAStart: body.start,
          childAEnd: body.end, imm: Int64(createTable(table))))
      return statements
    }
    return try compileLoop(source, code: (start, end)) { operand, start in
      try assign(operand, from: start)
    }
  }

  /// A statement that runs `body` for each element of a source, whose code is in `code`.
  private func compileLoop(
    _ source: TypedSource, code: (start: Int32, end: Int32), isKept: [Bool]? = nil,
    _ body: (TypedOperand, Int32) throws -> [TypedStmt]
  ) throws -> [TypedStmt] {
    let element = createRegisters(1)
    let start = position
    func loop(
      _ kind: TypedStmtKind, _ register: Int32, _ operand: TypedOperand, target: Int32 = 0,
      words: Int = 0, imm: Int64 = 0
    ) throws -> [TypedStmt] {
      let range = appendStatements(try body(operand, start))
      return [
        TypedStmt(
          kind, codeStart: code.start, codeEnd: code.end, reg: register, auxReg: element,
          target: target, secondary: Int32(words), childAStart: range.start, childAEnd: range.end,
          imm: imm)
      ]
    }
    switch source {
    case .set(let set, let universe):
      let elements = FilteredElements(
        set: set, universe: universe,
        isKept: isKept ?? [Bool](repeating: true, count: universe.count), rest: [])
      return try loop(.loopSet, set, getElement(element, elements), words: universe.setWords)
    case .range(let low, let high):
      return try loop(.loopRange, low, .register(element, .int(nil)), target: high)
    case .ordered(let list): return try loop(.loopOrdered, list, .register(element, .int(nil)))
    case .values(let values):
      let shape = try shapes.joinValues(values)
      let registers = createRegisters(shape.wordCount)
      var table = ContiguousArray<Int64>()
      for value in values {
        guard let words = try shape.encode(value) else { throw TypedDecline("quantifier") }
        table.append(contentsOf: words)
      }
      let range = appendStatements(try body(.register(registers, shape), start))
      return [
        TypedStmt(
          .loopTable, codeStart: code.start, codeEnd: code.end, auxReg: registers,
          secondary: Int32(shape.wordCount), childAStart: range.start, childAEnd: range.end,
          imm: Int64(createTable(table)))
      ]
    case .unreachable: return [TypedStmt(.run, codeStart: code.start, codeEnd: code.end)]
    case .operands: throw TypedDecline("quantifier")
    }
  }

  /// TLC advances the first bound fastest, so the last one is the outermost loop.
  private func compileExists(
    _ bounds: ArraySlice<Bound>, _ sources: ArraySlice<TypedSource>, _ conjuncts: [TypedStep],
    _ context: TypedContext, _ rest: ArraySlice<TypedStep>, _ assigned: UInt64,
    _ modified: UInt64, _ isInit: Bool
  ) throws -> [TypedStmt] {
    guard let bound = bounds.last, let source = sources.last else {
      return try compileSteps(
        conjuncts.map {
          TypedStep(expression: $0.expression, context: context, isTested: $0.isTested)
        } + rest, assigned, modified, isInit)
    }
    func compileBody(_ operand: TypedOperand, _ start: Int32, _ conjuncts: [TypedStep]) throws
      -> [TypedStmt]
    {
      let inner = try bindPattern(bound.pattern, operand, context)
      let binding =
        position == start ? [] : [TypedStmt(.run, codeStart: start, codeEnd: position)]
      guard let inner else { return binding }
      return binding
        + (try compileExists(
          bounds.dropLast(), sources.dropLast(), conjuncts, inner, rest, assigned, modified, isInit))
    }
    switch source {
    case .values(let values)
    where values.count <= maximumUnrolledElements && isUnrollingAllowed:
      return joinBranches(
        try values.map { try compileBody(.constant($0), position, conjuncts) })
    case .set(let set, let universe):
      let start = position
      // A conjunct with branches leads to a successor for each of them.
      let tests = try conjuncts.prefix { try !isBranching($0.expression, context.scope) }
      let elements = try filterElements(
        set, universe, bound.pattern, tests.map(\.expression), context)
      if !elements.isKept.contains(true) {
        return position == start ? [] : [TypedStmt(.run, codeStart: start, codeEnd: position)]
      }
      return try compileLoop(
        .set(elements.set, universe), code: (start, position), isKept: elements.isKept
      ) { try compileBody($0, $1, Array(conjuncts[(tests.count - elements.rest.count)...])) }
    default:
      return try compileLoop(source, code: (position, position)) {
        try compileBody($0, $1, conjuncts)
      }
    }
  }
}
