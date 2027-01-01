import Foundation

private let maximumTypedCode = 100_000
private let maximumReaderCode = 20_000
private let maximumUnrolledCode = 50_000
private let maximumCallDepth = 100
private let maximumDynamicRecursion = 10
let maximumUnrolledElements = 64

/// Compiles a spec to the instructions of TypedVM. What depends on constants alone is evaluated here by the interpreter, so a loop over a constant set and a definition by recursion on one leave no trace in the code.
final class TypedCompiler {
  let search: Search
  let environment: Environment
  let config: ModelConfig
  let variables: [String]
  /// The actions of the next-state relation, when liveness has to know which of them took a step.
  let actions: [SpecAction]
  let atoms: [LiveAtom]
  /// Whether the steps of an atom's actions tell if it is enabled.
  let takers: [Bool]
  let shapes = TypedShapes()
  var variableShapes: [TypedShape?]
  var layout: TypedLayout?
  var isShapeFixed: [Bool]
  var isInferring = false
  var isWidening = false
  var isInferenceChanged = false
  var code = ContiguousArray<TypedInst>()
  var stmts = ContiguousArray<TypedStmt>()
  var slots: [TypedSlots] = []
  var sequences: [TypedSequenceLayout] = []
  var tables: [ContiguousArray<Int64>] = []
  var remaps: [TypedRemap] = []
  var remapIndex: [[ObjectIdentifier]: Int32] = [:]
  var registerCount: Int32 = 0
  var readers: [Expression] = []
  var needsInterpreter = false
  var isReaderOpen = false
  /// The code has to stay below this size. A reader gets less, so that the rest of the spec still fits.
  private(set) var codeLimit = maximumTypedCode
  var reads = TypedReads()
  private var freeNames: [ObjectIdentifier: TypedFreeNames] = [:]
  private var openDefinitions: Set<ObjectIdentifier> = []
  /// The body of each built-in operator that the spec passes as an argument.
  private var applications: [String: Expression] = [:]

  init(
    search: Search, environment: Environment, config: ModelConfig, actions: [SpecAction] = [],
    atoms: [LiveAtom] = [], takers: [Bool] = []
  ) {
    self.search = search
    self.environment = environment
    self.config = config
    self.actions = actions
    self.atoms = atoms
    self.takers = takers
    variables = environment.variables
    variableShapes = [TypedShape?](repeating: nil, count: variables.count)
    isShapeFixed = [Bool](repeating: false, count: variables.count)
  }

  func resetCode() {
    code = []
    stmts = []
    slots = []
    sequences = []
    tables = []
    remaps = []
    remapIndex = [:]
    registerCount = 0
    readers = []
    needsInterpreter = false
    reads = TypedReads()
  }

  // MARK: Code

  var position: Int32 { Int32(code.count) }

  func emit(_ instruction: TypedInst) { code.append(instruction) }

  func createRegisters(_ count: Int) -> Int32 {
    let first = registerCount
    registerCount += Int32(count)
    return first
  }

  func emitJump(_ op: TypedOpcode, _ register: Int32 = 0) -> Int32 {
    emit(TypedInst(op, a: register))
    return position - 1
  }

  func patch(_ jumps: [Int32]) {
    for jump in jumps { patch(jump, position) }
  }

  func patch(_ jump: Int32, _ target: Int32) {
    let old = code[Int(jump)]
    code[Int(jump)] = TypedInst(
      old.op, dst: old.dst, a: old.a, b: old.b, c: old.c, imm: Int64(target))
  }

  func deopt() -> TypedOperand {
    emit(TypedInst(.deopt))
    return .unreachable
  }

  func createTable(_ words: ContiguousArray<Int64>) -> Int32 {
    if let known = tables.firstIndex(of: words) { return Int32(known) }
    tables.append(words)
    return Int32(tables.count - 1)
  }

  func getSlots(_ function: TypedFunctionShape) -> Int32 {
    let layout = TypedSlots(bits: function.rangeBits ?? 0, entriesPerWord: function.entriesPerWord)
    if let known = slots.firstIndex(of: layout) { return Int32(known) }
    slots.append(layout)
    return Int32(slots.count - 1)
  }

  func getSequenceLayout(_ sequence: TypedSequence) -> Int32 {
    let layout = TypedSequenceLayout(
      elementBits: sequence.elementBits, maximumLength: sequence.maximumLength)
    if let known = sequences.firstIndex(of: layout) { return Int32(known) }
    sequences.append(layout)
    return Int32(sequences.count - 1)
  }

  func loadWords(_ words: [Int64]) -> Int32 {
    let target = createRegisters(words.count)
    for (offset, word) in words.enumerated() {
      emit(TypedInst(.loadConst, dst: target + Int32(offset), imm: word))
    }
    return target
  }

  func copy(_ source: Int32, _ count: Int) -> Int32 {
    let target = createRegisters(count)
    copy(source, to: target, count)
    return target
  }

  func copy(_ source: Int32, to target: Int32, _ count: Int) {
    if source == target { return }
    emit(
      count == 1
        ? TypedInst(.loadReg, dst: target, a: source)
        : TypedInst(.copyWords, dst: target, a: source, c: Int32(count)))
  }

  var isUnrollingAllowed: Bool { code.count < maximumUnrolledCode }

  /// Nil, without any code, when the code has no form or gets too long.
  func compileReader(_ compile: () throws -> [TypedStmt]) throws -> [TypedStmt]? {
    let codeCount = code.count
    let statementCount = stmts.count
    codeLimit = min(codeCount + maximumReaderCode, maximumUnrolledCode)
    defer { codeLimit = maximumTypedCode }
    do {
      return try compile()
    } catch  where isTypedDeclinable(error) {
      code.removeLast(code.count - codeCount)
      stmts.removeLast(stmts.count - statementCount)
      return nil
    }
  }

  // MARK: Names

  /// The names that `expression` leaves to its scope. A global definition reads none.
  func getFreeNames(_ expression: Expression) -> TypedFreeNames {
    let id = ObjectIdentifier(expression)
    if let known = freeNames[id] { return known }
    let result = findFreeNames(expression)
    if openDefinitions.isEmpty { freeNames[id] = result }
    return result
  }

  /// Whether an INSTANCE under a binder makes the expression mean something else than what it says.
  private func isRebound(_ expression: Expression) -> Bool {
    let bound = environment.boundSubstitutions
    return expression.resolution?.isSubstitute == true
      || isStoredSubstitute(bound.references.get(expression), environment)
  }

  private func findFreeNames(_ expression: Expression) -> TypedFreeNames {
    let dynamic = TypedFreeNames(isDynamic: true)
    if isRebound(expression) || isExpressionImpure([expression], environment, .any)
      || isExpressionImpure([expression], environment, .replayed)
    {
      return dynamic
    }
    var result = TypedFreeNames()
    func add(_ child: Expression?) {
      if let child { result.merge(getFreeNames(child)) }
    }
    func addBounds(_ bounds: [Bound], _ body: Expression?) {
      for bound in bounds { add(bound.set) }
      var inner = body.map(getFreeNames) ?? TypedFreeNames()
      for bound in bounds { inner.names.subtract(getPatternNames(bound.pattern)) }
      result.merge(inner)
    }
    switch expression.kind {
    case .number, .string: break
    case .identifier, .apply:
      guard let name = expression.kind == .identifier ? expression.name : expression.operatorName
      else { return dynamic }
      for argument in expression.args { add(argument) }
      if isLocallyResolved(expression) {
        result.names.insert(name)
        break
      }
      switch findGlobal(name) {
      case .variable: result.isDynamic = true
      case .value: break
      case .definition(let definition): result.merge(getDefinitionNames(definition))
      case nil:
        if getBuiltin(name, environment) == nil { result.names.insert(name) }
      }
    case .prime, .unchanged, .exceptAt: return dynamic
    case .label: add(expression.body)
    case .and, .or: expression.operands.forEach(add)
    case .ifThenElse:
      add(expression.condition)
      add(expression.consequent)
      add(expression.alternative)
    case .caseOf:
      for arm in expression.arms {
        add(arm.condition)
        add(arm.body)
      }
      add(expression.other)
    case .letIn:
      var inner = expression.body.map(getFreeNames) ?? TypedFreeNames()
      let definitions = getBoundDefinitions(expression, environment)
      for definition in definitions { inner.merge(getOwnNames(definition)) }
      inner.names.subtract(definitions.map(\.name))
      result.merge(inner)
    case .forall, .exists, .functionConstruction: addBounds(expression.bounds, expression.body)
    case .setMap: addBounds(expression.bounds, expression.expression)
    case .choose:
      guard let pattern = expression.pattern, let body = expression.body else { return dynamic }
      add(expression.set)
      var inner = getFreeNames(body)
      inner.names.subtract(getPatternNames(pattern))
      result.merge(inner)
    case .setFilter: addBounds(expression.bound.map { [$0] } ?? [], expression.predicate)
    case .setEnumeration, .tuple: expression.elements.forEach(add)
    case .functionSet:
      add(expression.domain)
      add(expression.range)
    case .record, .recordSet: expression.fields.forEach { add($0.value) }
    case .except:
      add(expression.function)
      for update in expression.updates {
        for step in update.path { step.args.forEach(add) }
        // The value reads @ from this expression.
        add(update.value)
      }
    case .functionApplication:
      add(expression.function)
      expression.args.forEach(add)
    case .fieldAccess: add(expression.record)
    case .product: expression.factors.forEach(add)
    default: return dynamic
    }
    return result
  }

  private func getOwnNames(_ definition: Definition) -> TypedFreeNames {
    var names = getFreeNames(definition.body)
    names.names.subtract(definition.params.map(\.name))
    for bound in definition.bounds { names.names.subtract(getPatternNames(bound.pattern)) }
    for bound in definition.bounds { names.merge(getFreeNames(bound.set)) }
    if definition.kind == .function { names.names.remove(definition.name) }
    return names
  }

  private func getDefinitionNames(_ definition: Definition) -> TypedFreeNames {
    let id = ObjectIdentifier(definition)
    if let known = freeNames[id] { return known }
    if !openDefinitions.insert(id).inserted { return TypedFreeNames() }
    let names = TypedFreeNames(isDynamic: getOwnNames(definition).isDynamic)
    openDefinitions.remove(id)
    if openDefinitions.isEmpty { freeNames[id] = names }
    return names
  }

  func getPatternNames(_ pattern: BoundPattern) -> [String] {
    pattern.kind == .name ? pattern.name.map { [$0] } ?? [] : pattern.names
  }

  func findGlobal(_ name: String) -> GlobalName? {
    do { return try findGlobalName(name, environment) } catch { return nil }
  }

  func isConstant(_ expression: Expression, _ scope: TypedScope, except names: [String] = [])
    -> Bool
  {
    let free = getFreeNames(expression)
    if free.isDynamic { return false }
    return free.names.allSatisfy { names.contains($0) || scope[$0]?.constant != nil }
  }

  /// Evaluates an expression whose names all stand for constants. TLC's error comes back when the interpreter reaches the expression.
  func evaluateConstant(_ expression: Expression, _ scope: TypedScope) throws -> Value {
    var bound: Scope?
    for name in getFreeNames(expression).names.sorted() {
      if let value = scope[name]?.constant { bound = bindValue(bound, name, value) }
    }
    return try evaluate(expression, getContext(environment, nil, nil, bound))
  }

  // MARK: Bindings

  func bind(_ value: Value) -> TypedBinding { TypedBinding(.operand(.constant(value))) }

  /// Binds a name to an expression that is evaluated when it is first read.
  func bind(_ expression: Expression, _ context: TypedContext) throws -> TypedBinding {
    if isConstant(expression, context.scope) {
      if let value = try catchTlaError({ try evaluateConstant(expression, context.scope) }) {
        return bind(value)
      }
    } else if expression.kind == .identifier, let name = expression.name,
      let binding = context.scope[name]
    {
      return binding
    }
    var flags: [Int32] = []
    if expression.kind != .identifier {
      for _ in 0..<(context.isPrimedAllowed ? 2 : 1) {
        flags.append(createRegisters(1))
        emit(TypedInst(.loadConst, dst: flags[flags.count - 1], imm: 0))
      }
    }
    return TypedBinding(
      .expression(expression), scope: context.scope, at: context.at, flags: flags)
  }

  /// The names of an interpreter scope.
  func getScope(_ scope: Scope?) throws -> TypedScope {
    var names: TypedScope = [:]
    var current = scope
    while let entry = current {
      if names[entry.name] == nil {
        switch entry.binding {
        case .value(let binding): names[entry.name] = bind(binding.value)
        case .thunk(let thunk):
          let scope = try getScope(thunk.scope)
          let value =
            isConstant(thunk.expression, scope)
            ? try catchTlaError { try evaluateConstant(thunk.expression, scope) } : nil
          names[entry.name] =
            value.map(bind) ?? TypedBinding(.expression(thunk.expression), scope: scope)
        case .operator: throw TypedDecline("operator in a scope")
        }
      }
      current = entry.parent
    }
    return names
  }

  func catchTlaError<Result>(_ run: () throws -> Result) throws -> Result? {
    do { return try run() } catch is TlaError { return nil }
  }

  func bindDefinitions(_ definitions: [Definition], _ context: TypedContext) throws -> TypedScope {
    var inner = context
    for definition in definitions {
      if definition.kind == .function {
        inner.scope[definition.name] = TypedBinding(
          .function(getFunctionConstruction(definition)), scope: inner.scope, at: context.at)
      } else if definition.params.isEmpty {
        guard !definition.isRecursive else { throw TypedDecline("recursive LET") }
        inner.scope[definition.name] = try bind(definition.body, inner)
      } else {
        guard !definition.isRecursive else { throw TypedDecline("recursive LET operator") }
        inner.scope[definition.name] = TypedBinding(
          .operator(params: definition.params, body: definition.body),
          scope: inner.scope, at: context.at)
      }
    }
    return inner.scope
  }

  func compileBinding(_ binding: TypedBinding, _ context: TypedContext, _ want: TypedShape?) throws
    -> TypedOperand
  {
    guard case .expression(let expression) = binding.kind else {
      if case .operand(let operand) = binding.kind { return operand }
      throw TypedDecline("function or operator as a value")
    }
    var inner = context
    inner.scope = binding.scope
    inner.at = binding.at
    let mode = context.isPrimed ? 1 : 0
    guard mode < binding.flags.count else { return try compile(expression, inner, want) }
    let thunk: TypedThunk
    if let known = binding.thunks[mode] {
      thunk = known
    } else {
      let outerReads = reads
      reads = TypedReads()
      let skip = emitJump(.jump)
      let start = position
      let operand = try compile(expression, inner, want)
      let end = position
      patch([skip])
      // The variables that the search is still assigning change while the flag stays.
      let isKept = reads.next == 0 && !(context.isInit && reads.current != 0)
      thunk = TypedThunk(
        flag: binding.flags[mode], start: start, end: end, operand: operand, reads: reads,
        isKept: isKept)
      reads = outerReads
      binding.thunks[mode] = thunk
    }
    let assigning = context.isInit ? thunk.reads.current : thunk.reads.next
    guard assigning & ~context.assigned == 0 else { return deopt() }
    reads.current |= thunk.reads.current
    reads.next |= thunk.reads.next
    if thunk.start != thunk.end {
      emit(
        TypedInst(
          .force, a: thunk.flag, b: thunk.start, c: thunk.end, imm: thunk.isKept ? 1 : 0))
    }
    return thunk.operand
  }

  // MARK: Calls

  enum Callee {
    case binding(TypedBinding)
    case body(Expression, TypedContext)
    case value(Value)
    case variable(Int)
    case unreachable
  }

  func resolve(_ expression: Expression, _ context: TypedContext) throws -> Callee? {
    guard let name = expression.kind == .identifier ? expression.name : expression.operatorName
    else { return nil }
    /// A definition of the INSTANCE that the caller belongs to reads the substitutions of the caller.
    func getInner(_ body: Expression, _ scope: TypedScope, _ at: TypedAt?) -> (
      body: Expression, context: TypedContext
    ) {
      var inner = context
      if !context.scope.isEmpty, let called = getCalledBody(expression, body, environment) {
        return (called, inner)
      }
      inner.scope = scope
      inner.at = at
      return (body, inner)
    }
    if let binding = context.scope[name] {
      switch binding.kind {
      case .operator(let params, let body):
        let (body, inner) = getInner(body, binding.scope, binding.at)
        return try enter(ObjectIdentifier(body), params, expression.args, body, context, inner)
      case .expression(let body) where getCalledBody(expression, body, environment) != nil:
        let (body, inner) = getInner(body, binding.scope, binding.at)
        return .body(body, inner)
      default: return .binding(binding)
      }
    }
    switch findGlobal(name) {
    case .variable(let index): return .variable(index)
    case .value(let value): return .value(value)
    case .definition(let definition):
      if definition.kind == .function {
        return .binding(TypedBinding(.function(getFunctionConstruction(definition))))
      }
      let (body, inner) = getInner(definition.body, [:], nil)
      return try enter(
        ObjectIdentifier(definition), definition.params, expression.args, body, context, inner)
    case nil: return nil
    }
  }

  private func enter(
    _ id: ObjectIdentifier, _ params: [OperatorParam], _ arguments: [Expression],
    _ body: Expression, _ context: TypedContext, _ inner: TypedContext
  ) throws -> Callee {
    guard params.count == arguments.count else { throw TypedDecline("operator argument") }
    var inner = inner
    var constants: [Value?] = []
    for (param, argument) in zip(params, arguments) {
      let binding =
        param.arity > 0
        ? try bindOperator(argument, param.arity, context) : try bind(argument, context)
      constants.append(binding.constant)
      inner.scope[param.name] = binding
    }
    return try countCall(id, constants, &inner) ? .body(body, inner) : .unreachable
  }

  /// TLC applies an operator argument by name, in the scope of the caller.
  func bindOperator(_ argument: Expression, _ arity: Int, _ context: TypedContext) throws
    -> TypedBinding
  {
    if argument.kind == .lambda, let body = argument.body {
      let params = argument.params.map { OperatorParam(name: $0, arity: 0) }
      return TypedBinding(
        .operator(params: params, body: body), scope: context.scope, at: context.at)
    }
    guard
      let name = argument.kind == .identifier ? argument.name : argument.operatorName
    else { throw TypedDecline("operator argument") }
    func getCalled(_ params: [OperatorParam], _ body: Expression) -> TypedBinding? {
      guard !context.scope.isEmpty, let called = getCalledBody(argument, body, environment) else {
        return nil
      }
      return TypedBinding(
        .operator(params: params, body: called), scope: context.scope, at: context.at)
    }
    if let binding = context.scope[name] {
      guard case .operator(let params, let body) = binding.kind else {
        throw TypedDecline("operator argument")
      }
      return getCalled(params, body) ?? binding
    }
    switch findGlobal(name) {
    case .definition(let definition) where definition.kind == .operatorDef:
      return getCalled(definition.params, definition.body)
        ?? TypedBinding(.operator(params: definition.params, body: definition.body))
    case nil where getBuiltin(name, environment) != nil:
      let params = (0..<arity).map { OperatorParam(name: getArgumentName($0), arity: 0) }
      return TypedBinding(
        .operator(params: params, body: getApplication(name, params, argument.location)))
    default: throw TypedDecline("operator argument")
    }
  }

  /// The compiler knows an expression by its identity, so it keeps each one that it makes.
  private func getApplication(
    _ name: String, _ params: [OperatorParam], _ location: SourceLocation
  ) -> Expression {
    if let known = applications[name], known.args.count == params.count { return known }
    let application = Expression(kind: .apply, location: location)
    application.operatorName = name
    application.args = params.map { param in
      let argument = Expression(kind: .identifier, location: location)
      argument.name = param.name
      return argument
    }
    applications[name] = application
    return application
  }

  /// False when a recursion goes deeper than the code for it, which hands the search to the interpreter. A recursion that changes a constant argument is one that the compiler follows to its end.
  func countCall(_ id: ObjectIdentifier, _ constants: [Value?], _ context: inout TypedContext)
    throws -> Bool
  {
    context.callDepth += 1
    guard code.count < codeLimit, context.callDepth <= maximumCallDepth else {
      throw TypedDecline("too much code")
    }
    var call = context.calls[id] ?? TypedCall(constants: constants, depth: 0)
    let isFollowed = zip(call.constants, constants).contains { previous, constant in
      guard let previous, let constant else { return false }
      return !isSameTypedValue(previous, constant)
    }
    call.constants = constants
    call.depth += isFollowed ? 0 : 1
    context.calls[id] = call
    if call.depth > maximumDynamicRecursion {
      _ = deopt()
      return false
    }
    return true
  }

  func readVariable(_ index: Int, _ context: TypedContext) throws -> TypedOperand {
    // ENABLED can leave a variable of an INSTANCE open that stands for an expression.
    if index >= variables.count { return deopt() }
    if context.isInit || context.isPrimed {
      guard context.assigned & (1 << UInt64(index)) != 0 else {
        return deopt()
      }
    }
    if context.isPrimed {
      reads.next |= 1 << UInt64(index)
    } else {
      reads.current |= 1 << UInt64(index)
    }
    guard let shape = variableShapes[index] else { throw TypedUnknownVariable() }
    if shape.bits == 0 { return decodeTypedWord(shape, 0).map { .constant($0) } ?? deopt() }
    let target = createRegisters(shape.wordCount)
    emit(
      TypedInst(
        context.isPrimed ? .loadNextVar : .loadVar, dst: target,
        a: Int32(layout?.wordOffsets[index] ?? 0), b: Int32(shape.wordCount)))
    return .register(target, shape)
  }

  // MARK: Expressions

  /// A result that must end up in `want` may already have that shape.
  func compile(_ expression: Expression, _ context: TypedContext, _ want: TypedShape? = nil) throws
    -> TypedOperand
  {
    if isRebound(expression) { throw TypedDecline("INSTANCE substitution under a binder") }
    guard code.count < codeLimit else { throw TypedDecline("too much code") }
    if isConstant(expression, context.scope) {
      let value = try catchTlaError { try evaluateConstant(expression, context.scope) }
      return value.map { .constant($0) } ?? deopt()
    }
    switch expression.kind {
    case .and, .or, .forall, .exists: return try compileTruth(expression, context)
    case .identifier, .apply:
      guard let callee = try resolve(expression, context) else {
        guard expression.kind == .apply else { throw TypedDecline("name") }
        return try compileBuiltin(expression, context, want)
      }
      switch callee {
      case .binding(let binding): return try compileBinding(binding, context, want)
      case .body(let body, let inner): return try compile(body, inner, want)
      case .value(let value): return .constant(value)
      case .variable(let index): return try readVariable(index, context)
      case .unreachable: return .unreachable
      }
    case .exceptAt:
      guard let at = context.at, at.isPrimed == context.isPrimed else { throw TypedDecline("@") }
      return at.operand
    case .prime:
      guard context.isPrimedAllowed, let body = expression.expression else {
        throw TypedDecline("prime")
      }
      var inner = context
      inner.isPrimed = true
      return try compile(body, inner, want)
    case .label:
      guard let body = expression.body else { throw TypedDecline() }
      return try compile(body, context, want)
    case .unchanged: return try compileTruth(expression, context)
    case .letIn:
      guard let body = expression.body else { throw TypedDecline() }
      var inner = context
      inner.scope = try bindDefinitions(getBoundDefinitions(expression, environment), context)
      return try compile(body, inner, want)
    case .ifThenElse:
      guard let condition = expression.condition, let consequent = expression.consequent,
        let alternative = expression.alternative
      else { throw TypedDecline() }
      return try compileArms(
        [CaseArm(condition: condition, body: consequent)], alternative, context, want)
    case .caseOf: return try compileArms(expression.arms, expression.other, context, want)
    case .choose: return try compileChoose(expression, context)
    case .setEnumeration:
      return try buildSet(expression.elements.map { try compile($0, context) }, want)
    case .setFilter: return try compileFilter(expression, context)
    case .setMap: return try compileMap(expression, context, want)
    case .tuple:
      var wanted: [TypedShape]?
      if case .product(let product) = want, product.names == nil { wanted = product.components }
      let parts = try expression.elements.enumerated().map {
        try compile(
          $0.element, context, wanted?.count == expression.elements.count ? wanted?[$0.offset] : nil
        )
      }
      return try buildProduct(nil, parts)
    case .record:
      let names = sortTypedFieldNames(expression.fields.map(\.name))
      var parts: [String: TypedOperand] = [:]
      for field in expression.fields { parts[field.name] = try compile(field.value, context) }
      return try buildProduct(names, names.compactMap { parts[$0] })
    case .fieldAccess:
      guard let record = expression.record, let field = expression.field else {
        throw TypedDecline()
      }
      return try getField(compile(record, context), field)
    case .functionConstruction:
      return try compileConstruction(expression, context, want)
    case .functionApplication:
      guard let function = expression.function else { throw TypedDecline() }
      return try compileApplication(function, expression.args, context, want)
    case .except:
      guard let function = expression.function else { throw TypedDecline() }
      var base = try compile(function, context, want)
      for update in expression.updates {
        base = try compileUpdate(base, update.path[...], update.value, context, want)
      }
      return base
    default: throw TypedDecline("\(expression.kind)")
    }
  }

  private func compileArms(
    _ arms: [CaseArm], _ other: Expression?, _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    var results: [(operand: TypedOperand, exit: Int32)] = []
    var isDecided = false
    for arm in arms {
      var skips: [Int32] = []
      let truth = try compileJump(arm.condition, context, false, &skips)
      switch truth {
      case .constant(false): continue
      case .unreachable: isDecided = true
      default:
        let operand = try compile(arm.body, context, want)
        if case .constant(true) = truth {
          if results.isEmpty { return operand }
          isDecided = true
        }
        results.append((operand, emitJump(.jump)))
      }
      patch(skips)
      if isDecided { break }
    }
    if !isDecided {
      if let other {
        let operand = try compile(other, context, want)
        if results.isEmpty { return operand }
        results.append((operand, emitJump(.jump)))
      } else {
        _ = deopt()
      }
    }
    return try joinArms(results, want)
  }

  /// Brings the results of several branches into one register.
  func joinArms(_ results: [(operand: TypedOperand, exit: Int32)], _ want: TypedShape?) throws
    -> TypedOperand
  {
    var shape = want
    if shape == nil {
      for result in results {
        guard let next = try getShape(result.operand) else { continue }
        shape = try shape.map { try shapes.join($0, next) } ?? next
      }
    }
    guard let shape else { return .unreachable }
    let target = createRegisters(shape.wordCount)
    var ends: [Int32] = []
    for result in results {
      patch([result.exit])
      if case .register(let register, _) = try convert(result.operand, to: shape) {
        copy(register, to: target, shape.wordCount)
        ends.append(emitJump(.jump))
      }
    }
    patch(ends)
    return ends.isEmpty ? .unreachable : .register(target, shape)
  }

  func getShape(_ operand: TypedOperand) throws -> TypedShape? {
    switch operand {
    case .constant(let value): return try shapes.getShape(value)
    case .register(_, let shape): return shape
    case .unreachable: return nil
    }
  }

  // MARK: Truth

  func compileTruth(_ expression: Expression, _ context: TypedContext) throws -> TypedOperand {
    try materialize { isTaken, jumps in try compileJump(expression, context, isTaken, &jumps) }
  }

  func materialize(_ compileJump: TypedJump) throws -> TypedOperand {
    var jumps: [Int32] = []
    switch try compileJump(false, &jumps) {
    case .constant(let truth): return .constant(.boolean(truth))
    case .unreachable: return .unreachable
    case .dynamic: break
    }
    let target = createRegisters(1)
    emit(TypedInst(.loadConst, dst: target, imm: 1))
    let end = emitJump(.jump)
    patch(jumps)
    emit(TypedInst(.loadConst, dst: target, imm: 0))
    patch([end])
    return .register(target, .bool)
  }

  func jump(_ operand: TypedOperand, _ isTaken: Bool, _ jumps: inout [Int32]) throws -> TypedTruth {
    switch operand {
    case .constant(.boolean(let truth)): return .constant(truth)
    case .register(let register, .bool):
      jumps.append(emitJump(isTaken ? .jumpIfTrue : .jumpIfFalse, register))
      return .dynamic
    case .unreachable: return .unreachable
    default:
      _ = deopt()
      return .unreachable
    }
  }

  /// Jumps when the expression is `isTaken`, and goes on otherwise.
  func compileJump(
    _ expression: Expression, _ context: TypedContext, _ isTaken: Bool, _ jumps: inout [Int32]
  ) throws -> TypedTruth {
    if isConstant(expression, context.scope) {
      return try jump(compile(expression, context), isTaken, &jumps)
    }
    func getJump(_ operand: Expression, _ context: TypedContext) -> TypedJump {
      { try self.compileJump(operand, context, $0, &$1) }
    }
    switch expression.kind {
    case .and, .or:
      return try jumpJunction(
        expression.operands.map { getJump($0, context) }, expression.kind == .and, isTaken, &jumps)
    case .label:
      if let body = expression.body { return try compileJump(body, context, isTaken, &jumps) }
    case .unchanged:
      guard context.isPrimedAllowed, !context.isPrimed, let target = expression.expression else {
        throw TypedDecline("UNCHANGED")
      }
      var next = context
      next.isPrimed = true
      let parts = target.kind == .tuple ? target.elements : [target]
      return try jumpJunction(
        parts.map { part in
          {
            try self.jump(
              self.compileEquality(self.compile(part, context), self.compile(part, next)), $0, &$1)
          }
        }, true, isTaken, &jumps)
    case .letIn:
      guard let body = expression.body else { break }
      var inner = context
      inner.scope = try bindDefinitions(getBoundDefinitions(expression, environment), context)
      return try compileJump(body, inner, isTaken, &jumps)
    case .forall, .exists:
      guard let body = expression.body else { break }
      return try compileQuantifier(
        expression.bounds, body, expression.kind == .forall, context, isTaken, &jumps)
    case .apply:
      if let name = expression.operatorName, context.scope[name] == nil, findGlobal(name) == nil {
        let arguments = expression.args
        switch getBuiltinName(name, environment) {
        case "~":
          let truth = try compileJump(arguments[0], context, !isTaken, &jumps)
          if case .constant(let value) = truth { return .constant(!value) }
          return truth
        case "=>":
          return try jumpJunction(
            [negate(getJump(arguments[0], context)), getJump(arguments[1], context)], false,
            isTaken, &jumps)
        default: break
        }
      } else if case .body(let body, let inner)? = try resolve(expression, context) {
        return try compileJump(body, inner, isTaken, &jumps)
      }
    case .identifier:
      if let name = expression.name, context.scope[name] == nil,
        case .body(let body, let inner)? = try resolve(expression, context)
      {
        return try compileJump(body, inner, isTaken, &jumps)
      }
    default: break
    }
    return try jump(compile(expression, context), isTaken, &jumps)
  }

  func negate(_ jump: @escaping TypedJump) -> TypedJump {
    { isTaken, jumps in
      let truth = try jump(!isTaken, &jumps)
      if case .constant(let value) = truth { return .constant(!value) }
      return truth
    }
  }

  func jumpJunction(
    _ operands: [TypedJump], _ isConjunction: Bool, _ isTaken: Bool, _ jumps: inout [Int32]
  ) throws -> TypedTruth {
    let decided = !isConjunction
    var exits: [Int32] = []
    var isDynamic = false
    var isDecided = false
    for operand in operands {
      let truth = try operand(decided, &exits)
      switch truth {
      case .constant(let value):
        if value != decided { continue }
        if !isDynamic { return truth }
        exits.append(emitJump(.jump))
        isDecided = true
      case .unreachable:
        if !isDynamic { return truth }
        isDecided = true
      case .dynamic: isDynamic = true
      }
      if isDecided { break }
    }
    if !isDynamic { return .constant(isConjunction) }
    if isTaken == decided {
      jumps.append(contentsOf: exits)
    } else {
      if !isDecided { jumps.append(emitJump(.jump)) }
      patch(exits)
    }
    return .dynamic
  }
}
