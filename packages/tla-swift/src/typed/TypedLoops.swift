import Foundation

/// Quantifiers, CHOOSE and the set constructors.
extension TypedCompiler {
  // MARK: Sources

  /// Evaluates the set that a name is bound to. In a statement its elements come in TLC's order.
  func getSource(_ set: Expression, _ context: TypedContext, isOrdered: Bool = false) throws
    -> TypedSource
  {
    if isConstant(set, context.scope) {
      let values = try catchTlaError {
        try getConstantElements(evaluateConstant(set, context.scope), set)
      }
      guard let values else {
        _ = deopt()
        return .unreachable
      }
      return .values(values)
    }
    if set.kind == .apply, let name = set.operatorName, context.scope[name] == nil,
      findGlobal(name) == nil, getBuiltinName(name, environment) == ".."
    {
      guard
        case .register(let low, _) = try convertToInteger(compile(set.args[0], context)),
        case .register(let high, _) = try convertToInteger(compile(set.args[1], context))
      else { return .unreachable }
      return .range(low, high)
    }
    if set.kind == .setEnumeration {
      let operands = try set.elements.map { try compile($0, context) }
      if !isOrdered { return .operands(operands) }
      var isBounded = true
      for operand in operands {
        guard let shape = try getShape(operand) else { return .unreachable }
        if try getElementValues(operand, shape) == nil { isBounded = false }
      }
      if isBounded { return try getSource(buildSet(operands)) }
      let list = createRegisters(operands.count + 1)
      emit(TypedInst(.loadConst, dst: list, imm: 0))
      for operand in operands {
        guard case .register(let register, _) = try convertToInteger(operand) else {
          return .unreachable
        }
        emit(TypedInst(.orderedInsert, dst: list, a: register))
      }
      return .ordered(list)
    }
    return try getSource(compile(set, context))
  }

  private func getSource(_ set: TypedOperand) throws -> TypedSource {
    switch set {
    case .constant(let value):
      let values = try catchTlaError { try Array(getSortedFiniteElements(value).items) }
      guard let values else { break }
      return .values(values)
    case .register(let register, .set(let universe)): return .set(register, universe)
    case .unreachable: return .unreachable
    default: break
    }
    _ = deopt()
    return .unreachable
  }

  private func getConstantElements(_ set: Value, _ expression: Expression) throws -> [Value] {
    guard isSetValue(set) else { throw TlaEvaluationError("not a set") }
    if !isInfiniteTypedSet(set), try getCardinality(set) > 1 << 17 {
      throw TypedDecline("large constant set")
    }
    let elements = try getQuantifierElements(set, expression, environment.runtime.version)
    return try (0..<getElementCount(elements)).map { getElementAt(elements, $0) }
  }

  // MARK: Elements

  func bindPattern(_ pattern: BoundPattern, _ operand: TypedOperand, _ context: TypedContext) throws
    -> TypedContext?
  {
    var inner = context
    guard pattern.kind == .tuple else {
      guard let name = pattern.name else { throw TypedDecline() }
      inner.scope[name] = TypedBinding(.operand(operand))
      return inner
    }
    for (index, name) in pattern.names.enumerated() {
      let part: TypedOperand
      switch operand {
      case .unreachable: return nil
      case .constant(let value):
        guard let elements = try getSequenceElements(value),
          elements.length == pattern.names.count
        else {
          _ = deopt()
          return nil
        }
        part = .constant(elements[index])
      case .register(_, .product(let product)):
        guard product.names == nil, product.components.count == pattern.names.count else {
          _ = deopt()
          return nil
        }
        part = try getComponent(operand, index)
      case .register:
        let count = pattern.names.count
        part = try tabulate([operand]) { values in
          guard let elements = try getSequenceElements(values[0]), elements.length == count else {
            throw TlaEvaluationError("tuple length")
          }
          return elements[index]
        }
      }
      if case .unreachable = part { return nil }
      inner.scope[name] = TypedBinding(.operand(part))
    }
    return inner
  }

  /// What an expression says about each element, when it depends on the element alone. Nil stands for a TLC error.
  func evaluateElements(
    _ expression: Expression, _ pattern: BoundPattern, _ values: [Value], _ context: TypedContext
  ) throws -> [Bool?]? {
    let names = getPatternNames(pattern)
    guard isConstant(expression, context.scope, except: names) else { return nil }
    return try values.map { value in
      guard let inner = try bindConstant(pattern, value, context) else { return nil }
      let result = try catchTlaError { try evaluateConstant(expression, inner.scope) }
      if case .boolean(let truth) = result { return truth }
      return nil
    }
  }

  private func bindConstant(_ pattern: BoundPattern, _ value: Value, _ context: TypedContext) throws
    -> TypedContext?
  {
    if pattern.kind == .tuple {
      guard isFunctionValue(value), try getSequenceLength(value) == pattern.names.count else {
        return nil
      }
    }
    return try bindPattern(pattern, .constant(value), context)
  }

  func flatten(_ expression: Expression) -> [Expression] {
    if expression.kind == .and { return expression.operands.flatMap(flatten) }
    if expression.kind == .label, let body = expression.body { return flatten(body) }
    return [expression]
  }

  struct FilteredElements {
    let set: Int32
    let universe: TypedUniverse
    let isKept: [Bool]
    let rest: [Expression]
  }

  /// Drops the elements that fail the first conjuncts, as far as those depend on the element alone.
  func filterElements(
    _ set: Int32, _ universe: TypedUniverse, _ pattern: BoundPattern, _ conjuncts: [Expression],
    _ context: TypedContext
  ) throws -> FilteredElements {
    var isKept = [Bool](repeating: true, count: universe.count)
    var isFailing = [Bool](repeating: false, count: universe.count)
    var position = 0
    while position < conjuncts.count {
      let truths = try evaluateElements(conjuncts[position], pattern, universe.values, context)
      guard let truths else { break }
      for (index, truth) in truths.enumerated() where isKept[index] {
        if truth == nil { isFailing[index] = true }
        if truth != true { isKept[index] = false }
      }
      position += 1
    }
    if isFailing.contains(true),
      case .register(let failed, _) = emitMeets(set, universe, isFailing)
    {
      let skip = emitJump(.jumpIfFalse, failed)
      _ = deopt()
      patch([skip])
    }
    return FilteredElements(
      set: emitAnd(set, universe, isKept), universe: universe, isKept: isKept,
      rest: Array(conjuncts[position...]))
  }

  /// The element at a position of a filtered set, which is one of the kept elements.
  func getElement(_ index: Int32, _ elements: FilteredElements) throws -> TypedOperand {
    let kept = elements.universe.values.enumerated().filter { elements.isKept[$0.offset] }
    if kept.count == elements.universe.count { return getElement(index, elements.universe) }
    let universe = try shapes.getUniverse(sorted: kept.map(\.element))
    if universe.count == 1 { return .constant(universe.values[0]) }
    var table = ContiguousArray<Int64>(repeating: 0, count: elements.universe.count)
    for (position, item) in kept.enumerated() {
      table[item.offset] = universe.isInteger ? universe.integers[position] : Int64(position)
    }
    let target = createRegisters(1)
    emit(TypedInst(.table, dst: target, a: index, c: createTable(table)))
    return .register(target, universe.isInteger ? .int(universe) : .element(universe))
  }

  // MARK: Loops

  /// Emits the loop over a source. `body` emits the code for one element, which may jump out.
  func emitLoop(_ source: TypedSource, _ body: (TypedOperand, Int32?) throws -> Void) throws {
    switch source {
    case .unreachable: break
    case .operands(let operands):
      for operand in operands { try body(operand, nil) }
    case .values(let values):
      if values.count <= maximumUnrolledElements && isUnrollingAllowed {
        for value in values { try body(.constant(value), nil) }
        return
      }
      let universe = try shapes.getUniverse(values)
      let index = loadWords([0, Int64(universe.count - 1)])
      try emitLoop(.rangeNext, index, index + 1) { register in
        try body(getElement(register, universe), register)
      }
    case .range(let low, let high):
      let next = copy(low, 1)
      try emitLoop(.rangeNext, next, high) { try body(.register($0, .int(nil)), nil) }
    case .ordered(let list):
      let next = loadWords([0])
      try emitLoop(.orderedNext, next, list) { try body(.register($0, .int(nil)), nil) }
    case .set(let set, let universe):
      try emitLoop(
        FilteredElements(
          set: set, universe: universe,
          isKept: [Bool](repeating: true, count: universe.count), rest: []), body)
    }
  }

  func emitLoop(_ elements: FilteredElements, _ body: (TypedOperand, Int32?) throws -> Void) throws
  {
    if !elements.isKept.contains(true) { return }
    let words = elements.universe.setWords
    let remaining = copy(elements.set, words)
    try emitLoop(.setNext, remaining, 0, words) { index in
      try body(getElement(index, elements), index)
    }
  }

  private func emitLoop(
    _ op: TypedOpcode, _ state: Int32, _ bound: Int32, _ words: Int = 0,
    _ body: (Int32) throws -> Void
  ) throws {
    let element = createRegisters(1)
    let start = position
    emit(TypedInst(op, dst: element, a: state, b: bound, c: Int32(words)))
    try body(element)
    patch(emitJump(.jump), start)
    patch([start])
  }

  // MARK: Quantifiers

  func compileQuantifier(
    _ bounds: [Bound], _ body: Expression, _ isForall: Bool, _ context: TypedContext,
    _ isTaken: Bool, _ jumps: inout [Int32]
  ) throws -> TypedTruth {
    var sources: [TypedSource] = []
    for (index, bound) in bounds.enumerated() {
      let source =
        hasSameSetAsPrevious(bounds, index) ? sources[index - 1] : try getSource(bound.set, context)
      if case .unreachable = source { return .unreachable }
      sources.append(source)
    }
    return try compileBound(0, bounds, sources, body, isForall, context, isTaken, &jumps)
  }

  private func compileBound(
    _ index: Int, _ bounds: [Bound], _ sources: [TypedSource], _ body: Expression,
    _ isForall: Bool, _ context: TypedContext, _ isTaken: Bool, _ jumps: inout [Int32]
  ) throws -> TypedTruth {
    if index == bounds.count { return try compileJump(body, context, isTaken, &jumps) }
    let pattern = bounds[index].pattern
    func getBody(_ operand: TypedOperand) -> TypedJump {
      { isTaken, jumps in
        guard let inner = try self.bindPattern(pattern, operand, context) else {
          return .unreachable
        }
        return try self.compileBound(
          index + 1, bounds, sources, body, isForall, inner, isTaken, &jumps)
      }
    }
    switch sources[index] {
    case .unreachable: return .unreachable
    case .operands(let operands):
      return try jumpJunction(operands.map(getBody), isForall, isTaken, &jumps)
    case .values(let values)
    where values.isEmpty || values.count <= maximumUnrolledElements && isUnrollingAllowed:
      return try jumpJunction(
        values.map { getBody(.constant($0)) }, isForall, isTaken, &jumps)
    case .set(let set, let universe) where index == bounds.count - 1:
      return try compileSetQuantifier(
        set, universe, pattern, body, isForall, context, isTaken, &jumps)
    default: break
    }
    var exits: [Int32] = []
    try emitLoop(sources[index]) { operand, _ in
      try self.jumpAlways(getBody(operand), !isForall, &exits)
    }
    return endLoop(exits, isForall, isTaken, &jumps)
  }

  /// Like a jump, but a constant truth jumps as well.
  private func jumpAlways(_ jump: TypedJump, _ isTaken: Bool, _ jumps: inout [Int32]) throws {
    if case .constant(let truth) = try jump(isTaken, &jumps), truth == isTaken {
      jumps.append(emitJump(.jump))
    }
  }

  /// The loop left through `exits` when it found its answer, and ends here otherwise.
  private func endLoop(
    _ exits: [Int32], _ isForall: Bool, _ isTaken: Bool, _ jumps: inout [Int32]
  ) -> TypedTruth {
    if isTaken == isForall {
      jumps.append(emitJump(.jump))
      patch(exits)
    } else {
      jumps.append(contentsOf: exits)
    }
    return .dynamic
  }

  private func compileSetQuantifier(
    _ set: Int32, _ universe: TypedUniverse, _ pattern: BoundPattern, _ body: Expression,
    _ isForall: Bool, _ context: TypedContext, _ isTaken: Bool, _ jumps: inout [Int32]
  ) throws -> TypedTruth {
    if let truths = try evaluateElements(body, pattern, universe.values, context) {
      let failing = truths.map { $0 == nil }
      if failing.contains(true), case .register(let failed, _) = emitMeets(set, universe, failing) {
        let skip = emitJump(.jumpIfFalse, failed)
        _ = deopt()
        patch([skip])
      }
      let truth = try jump(
        emitMeets(set, universe, truths.map { $0 == !isForall }), isForall ? !isTaken : isTaken,
        &jumps)
      return isForall ? truth.negated : truth
    }
    // An element that fails the assumption of a \A, or a conjunct of a \E, does not reach the rest.
    var conjuncts = flatten(body)
    var conclusion: Expression?
    if isForall {
      conjuncts = []
      if let implication = getImplication(body, context) {
        conjuncts = flatten(implication.assumption)
        conclusion = implication.conclusion
      }
    }
    let elements = try filterElements(set, universe, pattern, conjuncts, context)
    var exits: [Int32] = []
    try emitLoop(elements) { operand, _ in
      try self.jumpAlways(
        { isTaken, jumps in
          guard let inner = try self.bindPattern(pattern, operand, context) else {
            return .unreachable
          }
          func getJump(_ expression: Expression) -> TypedJump {
            { try self.compileJump(expression, inner, $0, &$1) }
          }
          if isForall && conclusion == nil {
            return try getJump(body)(isTaken, &jumps)
          }
          let rest = elements.rest.map(getJump)
          guard let conclusion else {
            return try self.jumpJunction(rest, true, isTaken, &jumps)
          }
          return try self.jumpJunction(
            rest.map(self.negate) + [getJump(conclusion)], false, isTaken, &jumps)
        }, !isForall, &exits)
    }
    return endLoop(exits, isForall, isTaken, &jumps)
  }

  private func getImplication(_ expression: Expression, _ context: TypedContext) -> (
    assumption: Expression, conclusion: Expression
  )? {
    guard expression.kind == .apply, let name = expression.operatorName,
      context.scope[name] == nil, findGlobal(name) == nil,
      getBuiltinName(name, environment) == "=>"
    else { return nil }
    return (expression.args[0], expression.args[1])
  }

  // MARK: CHOOSE

  func compileChoose(_ expression: Expression, _ context: TypedContext) throws -> TypedOperand {
    guard let set = expression.set, let pattern = expression.pattern, let body = expression.body
    else { throw TypedDecline("unbounded CHOOSE") }
    var results: [(operand: TypedOperand, exit: Int32)] = []
    func choose(_ operand: TypedOperand, _ conjuncts: [Expression]) throws -> Bool {
      guard let inner = try bindPattern(pattern, operand, context) else { return true }
      var skips: [Int32] = []
      let truth = try jumpJunction(
        conjuncts.map { conjunct in
          { try self.compileJump(conjunct, inner, $0, &$1) }
        }, true, false, &skips)
      if case .constant(false) = truth { return false }
      if case .unreachable = truth { return true }
      results.append((operand, emitJump(.jump)))
      patch(skips)
      if case .constant(true) = truth { return true }
      return false
    }
    switch try getSource(set, context, isOrdered: true) {
    case .unreachable: return .unreachable
    case .set(let register, let universe):
      let elements = try filterElements(register, universe, pattern, flatten(body), context)
      if elements.rest.isEmpty {
        if !elements.isKept.contains(true) { return deopt() }
        let index = createRegisters(1)
        emit(
          TypedInst(.setLowest, dst: index, a: elements.set, c: Int32(universe.setWords)))
        return try getElement(index, elements)
      }
      try emitLoop(elements) { operand, _ in _ = try choose(operand, elements.rest) }
    case .values(let values) where values.count <= maximumUnrolledElements && isUnrollingAllowed:
      for value in values {
        if try choose(.constant(value), [body]) {
          if results.count == 1, case .constant(let only) = results[0].operand, only === value {
            // Nothing before it could be chosen, so no code tests anything.
            patch([results[0].exit])
            return .constant(value)
          }
          return try joinArms(results, nil)
        }
      }
    case let source: try emitLoop(source) { operand, _ in _ = try choose(operand, [body]) }
    }
    _ = deopt()
    return try joinArms(results, nil)
  }

  // MARK: Set constructors

  func compileFilter(_ expression: Expression, _ context: TypedContext) throws -> TypedOperand {
    guard let bound = expression.bound, let predicate = expression.predicate else {
      throw TypedDecline()
    }
    let conjuncts = flatten(predicate)
    let source = try getSource(bound.set, context, isOrdered: true)
    let universe: TypedUniverse
    let elements: FilteredElements
    switch source {
    case .unreachable: return .unreachable
    case .set(let set, let own):
      universe = own
      elements = try filterElements(set, universe, bound.pattern, conjuncts, context)
      if elements.rest.isEmpty { return .register(elements.set, .set(universe)) }
    case .values(let values):
      guard values.count <= maximumTypedSetUniverse else { throw TypedDecline("large set") }
      universe = try shapes.getUniverse(values)
      let all = getMask([Bool](repeating: true, count: universe.count))
      elements = try filterElements(
        loadWords(Array(all)), universe, bound.pattern, conjuncts, context)
      if elements.rest.isEmpty { return .register(elements.set, .set(universe)) }
    case .range, .ordered, .operands: throw TypedDecline("filter of unbounded integers")
    }
    let result = loadWords([Int64](repeating: 0, count: universe.setWords))
    func add(_ operand: TypedOperand, _ index: () -> Int32) throws {
      guard let inner = try bindPattern(bound.pattern, operand, context) else { return }
      var skips: [Int32] = []
      let truth = try jumpJunction(
        elements.rest.map { conjunct in
          { try self.compileJump(conjunct, inner, $0, &$1) }
        }, true, false, &skips)
      if case .constant(false) = truth { return }
      if case .unreachable = truth { return }
      emit(TypedInst(.setAddBit, dst: result, a: index()))
      patch(skips)
    }
    if case .values = source, universe.count <= maximumUnrolledElements, isUnrollingAllowed {
      for (index, value) in universe.values.enumerated() where elements.isKept[index] {
        try add(.constant(value)) { loadWords([Int64(index)]) }
      }
    } else {
      try emitLoop(elements) { operand, index in try add(operand) { index ?? 0 } }
    }
    return .register(result, .set(universe))
  }

  func compileMap(_ expression: Expression, _ context: TypedContext, _ want: TypedShape?) throws
    -> TypedOperand
  {
    guard let body = expression.expression else { throw TypedDecline() }
    let bounds = expression.bounds
    var sources: [TypedSource] = []
    for (index, bound) in bounds.enumerated() {
      let source =
        hasSameSetAsPrevious(bounds, index)
        ? sources[index - 1] : try getSource(bound.set, context, isOrdered: true)
      if case .unreachable = source { return .unreachable }
      sources.append(source)
    }
    if bounds.count == 1, case .set(let set, let from) = sources[0],
      isConstant(body, context.scope, except: getPatternNames(bounds[0].pattern))
    {
      let images = try from.values.map { value -> Value? in
        guard let inner = try bindConstant(bounds[0].pattern, value, context) else { return nil }
        return try catchTlaError { try evaluateConstant(body, inner.scope) }
      }
      let universe = try shapes.getUniverse(images.compactMap { $0 })
      guard universe.count <= maximumTypedSetUniverse else { throw TypedDecline("large set") }
      let target = createRegisters(universe.setWords)
      emitRemap(
        set, target, try getRemap(from, universe, images.map { $0.flatMap(universe.findIndex) }))
      return .register(target, .set(universe))
    }
    // The elements tell the universe, so the code that clears the set comes after the loops.
    let enter = emitJump(.jump)
    let loops = position
    var elements: [(operand: TypedOperand, call: Int32)] = []
    func visit(_ index: Int, _ context: TypedContext) throws {
      if index == bounds.count {
        let operand = try compile(body, context)
        if case .unreachable = operand { return }
        elements.append((operand, emitJump(.jump)))
        return
      }
      try emitLoop(sources[index]) { operand, _ in
        if let inner = try bindPattern(bounds[index].pattern, operand, context) {
          try visit(index + 1, inner)
        }
      }
    }
    try visit(0, context)
    let exit = emitJump(.jump)
    var universe = try shapes.getUniverse(sorted: [])
    if case .set(let wanted) = want {
      universe = wanted
    } else {
      for element in elements {
        guard let shape = try getShape(element.operand),
          let values = try getElementValues(element.operand, shape)
        else { throw TypedDecline("set of unbounded values") }
        universe = try shapes.getUnion(universe, shapes.getUniverse(values))
      }
    }
    guard universe.count <= maximumTypedSetUniverse else { throw TypedDecline("large set") }
    let result = createRegisters(universe.setWords)
    for element in elements {
      patch([element.call])
      let index: Int32
      switch try findPosition(element.operand, universe) {
      case .missing: continue
      case .constant(let position): index = loadWords([Int64(position)])
      case .register(let register): index = register
      }
      emit(TypedInst(.setAddBit, dst: result, a: index))
      patch(emitJump(.jump), element.call + 1)
    }
    patch([enter])
    for word in 0..<universe.setWords {
      emit(TypedInst(.loadConst, dst: result + Int32(word), imm: 0))
    }
    patch(emitJump(.jump), loops)
    patch([exit])
    return .register(result, .set(universe))
  }
}
