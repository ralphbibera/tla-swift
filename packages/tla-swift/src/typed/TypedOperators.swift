import Foundation

/// The built-in operators, and functions with their application and EXCEPT.
extension TypedCompiler {
  func compileBuiltin(
    _ expression: Expression, _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    guard let operatorName = expression.operatorName else { throw TypedDecline() }
    let name = getBuiltinName(operatorName, environment)
    let arguments = expression.args
    func get(_ index: Int, _ want: TypedShape? = nil) throws -> TypedOperand {
      try compile(arguments[index], context, want)
    }
    switch name {
    case "+": return try compileArithmetic(.addIntegers, get(0), get(1))
    case "-": return try compileArithmetic(.subIntegers, get(0), get(1))
    case "*": return try compileArithmetic(.mulIntegers, get(0), get(1))
    case "\\div": return try compileArithmetic(.divIntegers, get(0), get(1))
    case "%": return try compileArithmetic(.modIntegers, get(0), get(1))
    case "^": return try compileArithmetic(.powIntegers, get(0), get(1))
    case "-.":
      guard case .register(let register, _) = try convertToInteger(get(0)) else {
        return .unreachable
      }
      let target = createRegisters(1)
      emit(TypedInst(.negIntegers, dst: target, a: register))
      return .register(target, .int(nil))
    case "<": return try compileComparison(.ltIntegers, get(0), get(1))
    case "<=", "=<", "\\leq": return try compileComparison(.leIntegers, get(0), get(1))
    case ">": return try compileComparison(.gtIntegers, get(0), get(1))
    case ">=", "\\geq": return try compileComparison(.geIntegers, get(0), get(1))
    case "~", "=>": return try compileTruth(expression, context)
    case "<=>":
      let left = try compile(arguments[0], context)
      let right = try compile(arguments[1], context)
      guard case .register(let first, _) = try convert(left, to: .bool),
        case .register(let second, _) = try convert(right, to: .bool)
      else { return .unreachable }
      return try compileEquality(.register(first, .bool), .register(second, .bool))
    case "=": return try compileEquality(get(0), get(1))
    case "#", "/=":
      return try materialize { isTaken, jumps in
        try self.negate({ try self.jump(self.compileEquality(get(0), get(1)), $0, &$1) })(
          isTaken, &jumps)
      }
    case "\\in": return try compileMembership(arguments[0], arguments[1], context)
    case "\\notin":
      return try materialize { isTaken, jumps in
        try self.negate({
          try self.jump(
            self.compileMembership(arguments[0], arguments[1], context), $0, &$1)
        })(isTaken, &jumps)
      }
    case "\\subseteq": return try compileSubset(get(0), arguments[1], context)
    case "\\cup", "\\union", "\\cap", "\\intersect", "\\":
      return try compileSetOperation(
        name, get(0, name == "\\cap" ? nil : want),
        {
          try get(1, $0)
        }, want)
    case "Cardinality":
      let set = try get(0)
      guard case .register(let register, .set(let universe)) = set else {
        if case .unreachable = set { return set }
        return deopt()
      }
      let target = createRegisters(1)
      emit(TypedInst(.setCard, dst: target, a: register, c: Int32(universe.setWords)))
      return .register(target, .int(try getRange(0, universe.count)))
    case "DOMAIN":
      let function = try get(0)
      switch function {
      case .unreachable: return function
      case .register(_, .function(let shape)):
        return .constant(.object(createSortedSet(ValueArray(shape.domain.values))))
      case .register(_, .product(let product)):
        let keys: [Value] =
          product.names?.map { .string(TlaString.get($0)) }
          ?? product.components.indices.map { .number($0 + 1) }
        return .constant(.object(try createSet(ValueArray(keys))))
      default: throw TypedDecline("DOMAIN")
      }
    case "Assert":
      // A failure hands the search to the interpreter, which reports it.
      return try materialize { isTaken, jumps in
        var failures: [Int32] = []
        let truth = try self.compileJump(arguments[0], context, false, &failures)
        // TLC evaluates the message whether the test holds or not.
        _ = try get(1)
        switch truth {
        case .constant(true): break
        case .dynamic:
          let skip = self.emitJump(.jump)
          self.patch(failures)
          _ = self.deopt()
          self.patch([skip])
        case .constant(false):
          _ = self.deopt()
          return .unreachable
        case .unreachable: return .unreachable
        }
        return .constant(true)
      }
    case "TLCGet":
      guard context.isConstraint, environment.runtime.version != .v174,
        let counter = arguments[0].stringValue.flatMap(TypedCounter.init)
      else { throw TypedDecline("TLCGet") }
      let target = createRegisters(1)
      emit(TypedInst(.loadCounter, dst: target, imm: counter.rawValue))
      return .register(target, .int(nil))
    case "Len", "Head", "Tail", "Append", "SubSeq", "\\o", "\\circ":
      return try compileSequence(name, arguments, context, want)
    default: throw TypedDecline("operator \(name)")
    }
  }

  func getRange(_ low: Int, _ high: Int) throws -> TypedUniverse {
    try shapes.getUniverse(sorted: (low...high).map { .number($0) })
  }

  private func compileArithmetic(
    _ op: TypedOpcode, _ left: TypedOperand, _ right: TypedOperand
  ) throws -> TypedOperand {
    guard case .register(let first, let firstShape) = try convertToInteger(left),
      case .register(let second, let secondShape) = try convertToInteger(right)
    else { return .unreachable }
    let target = createRegisters(1)
    emit(TypedInst(op, dst: target, a: first, b: second))
    return .register(
      target,
      .int(
        try getBounds(op, getIntegers(left, firstShape), getIntegers(right, secondShape))))
  }

  private func getIntegers(_ operand: TypedOperand, _ shape: TypedShape) -> [Int64]? {
    if case .constant(.number(let number)) = operand { return [Int64(number)] }
    if case .int(let universe) = shape, let universe { return Array(universe.integers) }
    return nil
  }

  /// The results of an operation on bounded integers, when they are few.
  private func getBounds(_ op: TypedOpcode, _ left: [Int64]?, _ right: [Int64]?) throws
    -> TypedUniverse?
  {
    if op == .modIntegers, let right, right.allSatisfy({ $0 > 0 && $0 <= 64 }),
      let high = right.max()
    {
      return try getRange(0, Int(high) - 1)
    }
    guard let left, let right, left.count * right.count <= 1024 else { return nil }
    var results: Set<Int> = []
    for first in left.map(Int.init) {
      for second in right.map(Int.init) {
        let result: (partialValue: Int, overflow: Bool)
        switch op {
        case .addIntegers: result = first.addingReportingOverflow(second)
        case .subIntegers: result = first.subtractingReportingOverflow(second)
        case .mulIntegers: result = first.multipliedReportingOverflow(by: second)
        case .divIntegers where second > 0:
          result = (first / second - (first % second < 0 ? 1 : 0), false)
        default: return nil
        }
        if result.overflow { return nil }
        results.insert(result.partialValue)
      }
    }
    guard results.count <= 256, results.allSatisfy(isTlcInteger) else { return nil }
    return try shapes.getUniverse(sorted: results.sorted().map { .number($0) })
  }

  // MARK: Sets

  private func compileMembership(
    _ element: Expression, _ set: Expression, _ context: TypedContext
  ) throws -> TypedOperand {
    if isConstant(set, context.scope) {
      let value = try catchTlaError { try evaluateConstant(set, context.scope) }
      guard let value else { return deopt() }
      return try compileMembership(compile(element, context), value)
    }
    if set.kind == .apply, let name = set.operatorName, context.scope[name] == nil,
      findGlobal(name) == nil
    {
      switch getBuiltinName(name, environment) {
      case "..":
        guard
          case .register(let register, _) = try convertToInteger(compile(element, context))
        else { return .unreachable }
        return try compileRangeMembership(
          register, compile(set.args[0], context), compile(set.args[1], context))
      case "SUBSET": return try compileSubset(compile(element, context), set.args[0], context)
      default: break
      }
    }
    if set.kind == .identifier || set.kind == .label, let resolved = try resolveSet(set, context) {
      return try compileMembership(element, resolved, context)
    }
    let operand = try compile(element, context)
    switch try compile(set, context) {
    case .unreachable: return .unreachable
    case .constant(let value): return try compileMembership(operand, value)
    case .register(let register, .set(let universe)):
      if case .unreachable = operand { return operand }
      switch try findPosition(operand, universe, isMissingAllowed: true) {
      case .missing:
        // TLC compares the element with those of the set, which can fail.
        guard let shape = try getShape(operand),
          try catchTlaError({ try shapes.join(shape, .element(universe)) }) != nil
        else { return deopt() }
        return .constant(.boolean(false))
      case .constant(let index):
        return emitMeets(register, universe, universe.values.indices.map { $0 == index })
      case .register(let index):
        if let shape = try getShape(operand), try shapes.getPossibleValues(shape, 1024) != nil,
          try catchTlaError({ try shapes.join(shape, .element(universe)) }) == nil
        {
          return deopt()
        }
        let target = createRegisters(1)
        emit(TypedInst(.setTestBit, dst: target, a: index, b: register))
        return .register(target, .bool)
      }
    default: return deopt()
    }
  }

  /// The definition behind a name without parameters, so that a membership sees the set's form.
  private func resolveSet(_ set: Expression, _ context: TypedContext) throws -> Expression? {
    if set.kind == .label { return set.body }
    guard let name = set.name, context.scope[name] == nil,
      case .definition(let definition) = findGlobal(name), definition.kind == .operatorDef,
      definition.params.isEmpty, getFreeNames(definition.body).names.isEmpty
    else { return nil }
    return definition.body
  }

  private func compileSubset(
    _ left: TypedOperand, _ set: Expression, _ context: TypedContext
  ) throws -> TypedOperand {
    if isConstant(set, context.scope) {
      guard let value = try catchTlaError({ try evaluateConstant(set, context.scope) }),
        isSetValue(value)
      else { return deopt() }
      return try compileMembership(left, .object(SubsetValue(value, nil)))
    }
    let right = try compile(set, context)
    guard case .register(let first, .set(let from)) = try convertToSet(left),
      case .register(let second, .set(let to)) = try convertToSet(right)
    else { return .unreachable }
    let target = createRegisters(1)
    if from.isSame(to) {
      emit(TypedInst(.setSubset, dst: target, a: first, b: second, c: Int32(from.setWords)))
      return .register(target, .bool)
    }
    let union = try shapes.getUnion(from, to)
    guard union.count <= maximumTypedSetUniverse,
      case .register(let left, _) = try convert(.register(first, .set(from)), to: .set(union)),
      case .register(let right, _) = try convert(.register(second, .set(to)), to: .set(union))
    else { throw TypedDecline("large set") }
    emit(TypedInst(.setSubset, dst: target, a: left, b: right, c: Int32(union.setWords)))
    return .register(target, .bool)
  }

  func convertToSet(_ operand: TypedOperand) throws -> TypedOperand {
    switch operand {
    case .unreachable: return operand
    case .register(_, .set): return operand
    case .constant(let value):
      guard isSetValue(value) else { return deopt() }
      return try convert(operand, to: .set(shapes.getSetUniverse(value)))
    case .register(_, .element(let universe)):
      let sets = universe.values.filter(isSetValue)
      if sets.isEmpty { return deopt() }
      return try convert(operand, to: shapes.joinValues(sets))
    default: return deopt()
    }
  }

  private func compileSetOperation(
    _ name: String, _ left: TypedOperand, _ getRight: (TypedShape?) throws -> TypedOperand,
    _ want: TypedShape?
  ) throws -> TypedOperand {
    let isUnion = name == "\\cup" || name == "\\union"
    let right = try getRight(isUnion ? want : nil)
    guard case .register(let first, .set(let from)) = try convertToSet(left),
      case .register(let second, .set(let to)) = try convertToSet(right)
    else { return .unreachable }
    var shape = TypedShape.set(from)
    if isUnion {
      if case .set = want {
        shape = want ?? shape
      } else {
        shape = try shapes.join(shape, .set(to))
      }
    } else if try catchTlaError({ try shapes.getUnion(from, to) }) == nil {
      return deopt()
    }
    guard case .set(let universe) = shape,
      case .register(let base, _) = try convert(.register(first, .set(from)), to: shape)
    else { return .unreachable }
    var other = second
    if !to.isSame(universe) {
      other = createRegisters(universe.setWords)
      emitRemap(
        second, other, try getRemap(to, universe, to.values.map(universe.findIndex)),
        isMissingAllowed: !isUnion)
    }
    let target = createRegisters(universe.setWords)
    emit(
      TypedInst(
        isUnion ? .setUnion : name == "\\" ? .setDiff : .setIntersect, dst: target, a: base,
        b: other, c: Int32(universe.setWords)))
    return .register(target, shape)
  }

  // MARK: Sequences

  private func compileSequence(
    _ name: String, _ arguments: [Expression], _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    var wanted: TypedShape?
    if case .sequence = want, name == "Append" || name == "\\o" || name == "\\circ" {
      wanted = want
    }
    var operand = try compile(arguments[0], context, wanted)
    if case .unreachable = operand { return operand }
    if case .register(_, .element) = operand, name == "Len" || name == "Head" {
      return try tabulate([operand]) { parts in
        guard let elements = try getSequenceElements(parts[0]) else {
          throw TlaEvaluationError("not a sequence")
        }
        if name == "Len" { return .number(elements.length) }
        guard elements.length > 0 else { throw TlaEvaluationError("empty sequence") }
        return elements[0]
      }
    }
    if name == "Append" {
      let element = try compile(arguments[1], context)
      guard var shape = try getShape(element) else { return .unreachable }
      if let wanted {
        shape = wanted
      } else {
        shape = try shapes.getSequence(shape)
        if let own = try getShape(operand) { shape = try shapes.join(own, shape) }
      }
      return try append(convert(operand, to: shape), element)
    }
    if name == "\\o" || name == "\\circ" {
      let right = try compile(arguments[1], context, wanted)
      guard let first = try getShape(operand), let second = try getShape(right) else {
        return .unreachable
      }
      var shape = try wanted ?? shapes.join(first, second)
      if case .product = shape {
        shape = try shapes.join(shapes.getEmptySequence(), shapes.join(first, second))
      }
      guard case .sequence(let sequence) = shape,
        case .register(let left, _) = try convert(operand, to: shape),
        case .register(let other, _) = try convert(right, to: shape)
      else { throw TypedDecline("concatenation") }
      let target = createRegisters(1)
      emit(
        sequence.alphabet != nil
          ? TypedInst(
            .seqConcat, dst: target, a: left, b: other, c: getSequenceLayout(sequence))
          : TypedInst(
            .pooledSeqConcat, dst: target, a: left, b: other,
            c: Int32(sequence.element.wordCount)))
      return .register(target, shape)
    }
    if case .register(_, .product(let tuple)) = operand, tuple.names == nil {
      if name == "Len" { return .constant(.number(tuple.components.count)) }
      if name == "Head" { return try getComponent(operand, 0) }
    }
    if name == "Len", case .register(_, .function(let function)) = operand {
      let isSequence = function.domain.values.enumerated().allSatisfy {
        $0.element === .number($0.offset + 1)
      }
      return isSequence ? .constant(.number(function.domain.count)) : deopt()
    }
    if case .sequence = try getShape(operand) {
    } else {
      operand = try convert(
        operand,
        to: shapes.join(shapes.getEmptySequence(), getShape(operand) ?? shapes.getEmptySequence()))
    }
    guard case .register(let register, let shape) = operand, case .sequence(let sequence) = shape
    else {
      // A constant here is the empty sequence.
      if case .constant = operand, name != "SubSeq" {
        return name == "Len" ? .constant(.number(0)) : deopt()
      }
      throw TypedDecline("sequence")
    }
    let target = createRegisters(name == "Head" ? sequence.element.wordCount : 1)
    let words = Int32(sequence.element.wordCount)
    switch name {
    case "Len":
      emit(
        sequence.alphabet != nil
          ? TypedInst(.extract, dst: target, a: register, imm: 15)
          : TypedInst(.pooledSeqLen, dst: target, a: register))
      return .register(
        target, .int(sequence.alphabet == nil ? nil : try getRange(0, sequence.maximumLength)))
    case "Head":
      guard let alphabet = sequence.alphabet else {
        emit(TypedInst(.pooledSeqHead, dst: target, a: register, c: words))
        return .register(target, sequence.element)
      }
      emit(
        TypedInst(
          .seqHead, dst: target, a: register,
          imm: Int64(bitPattern: getTypedMask(sequence.elementBits))))
      return getElement(target, alphabet)
    case "Tail":
      emit(
        sequence.alphabet != nil
          ? TypedInst(.seqTail, dst: target, a: register, b: Int32(sequence.elementBits))
          : TypedInst(.pooledSeqTail, dst: target, a: register, c: words))
    default:
      guard case .register(let from, _) = try convertToInteger(compile(arguments[1], context)),
        case .register(let to, _) = try convertToInteger(compile(arguments[2], context))
      else { return .unreachable }
      emit(
        TypedInst(
          sequence.alphabet != nil ? .seqSubSeq : .pooledSeqSubSeq, dst: target, a: register,
          b: from, c: sequence.alphabet != nil ? getSequenceLayout(sequence) : words,
          imm: Int64(to)))
    }
    return .register(target, shape)
  }

  private func append(_ operand: TypedOperand, _ element: TypedOperand) throws -> TypedOperand {
    guard case .register(let register, let shape) = operand, case .sequence(let sequence) = shape
    else { return .unreachable }
    let target = createRegisters(1)
    if let alphabet = sequence.alphabet {
      let letter: Int32
      switch try findPosition(element, alphabet) {
      case .missing: return .unreachable
      case .constant(let index): letter = loadWords([Int64(index)])
      case .register(let index): letter = index
      }
      emit(
        TypedInst(
          .seqAppend, dst: target, a: register, b: letter, c: getSequenceLayout(sequence)))
    } else {
      guard case .register(let words, _) = try convert(element, to: sequence.element) else {
        return .unreachable
      }
      emit(
        TypedInst(
          .pooledSeqAppend, dst: target, a: register, b: words,
          c: Int32(sequence.element.wordCount)))
    }
    return .register(target, shape)
  }

  // MARK: Functions

  func getField(_ record: TypedOperand, _ field: String) throws -> TypedOperand {
    switch record {
    case .unreachable: return record
    case .constant(let value):
      let result = try catchTlaError { try getFieldValue(value, field) }
      return result.map { .constant($0) } ?? deopt()
    case .register(_, .product(let product)):
      guard let index = product.findComponent(field) else { return deopt() }
      return try getComponent(record, index)
    case .register(_, .element):
      return try tabulate([record]) { try self.getFieldValue($0[0], field) }
    case .register: return deopt()
    }
  }

  private func getFieldValue(_ record: Value, _ field: String) throws -> Value {
    guard isFunctionValue(record) else { throw TlaEvaluationError("not a record") }
    return try applyFunctionValue(record, .string(TlaString.get(field)))
  }

  /// The construction behind a function that the spec writes down, so that an application needs only the body.
  private func findConstruction(_ function: Expression, _ context: TypedContext) throws -> (
    construction: Expression, context: TypedContext
  )? {
    var inner = context
    switch function.kind {
    case .functionConstruction: return (function, context)
    case .label: return try function.body.flatMap { try findConstruction($0, context) }
    case .identifier:
      guard let name = function.name else { return nil }
      if let binding = context.scope[name] {
        inner.scope = binding.scope
        inner.at = binding.at
        switch binding.kind {
        case .function(let construction): return (construction, inner)
        case .expression(let expression): return try findConstruction(expression, inner)
        default: return nil
        }
      }
      guard case .definition(let definition) = findGlobal(name) else { return nil }
      inner.scope = [:]
      if definition.kind == .function { return (getFunctionConstruction(definition), inner) }
      return definition.params.isEmpty ? try findConstruction(definition.body, inner) : nil
    default: return nil
    }
  }

  func compileApplication(
    _ function: Expression, _ arguments: [Expression], _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    if !isConstant(function, context.scope),
      let (construction, inner) = try findConstruction(function, context),
      let body = construction.body
    {
      return try apply(construction, body, arguments, context, inner, want)
    }
    let key =
      arguments.count == 1
      ? try compile(arguments[0], context)
      : try buildProduct(nil, arguments.map { try compile($0, context) })
    return try applyOperand(compile(function, context), key)
  }

  private func apply(
    _ construction: Expression, _ body: Expression, _ arguments: [Expression],
    _ context: TypedContext, _ definitionContext: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    let bounds = construction.bounds
    guard bounds.count == arguments.count || bounds.count == 1 else {
      throw TypedDecline("function argument")
    }
    var inner = definitionContext
    if let name = construction.definition?.name, inner.scope[name] == nil, findGlobal(name) == nil {
      inner.scope[name] = TypedBinding(
        .function(construction), scope: definitionContext.scope, at: definitionContext.at)
    }
    let outer = inner
    var constants: [Value?] = []
    for (index, bound) in bounds.enumerated() {
      let argument: TypedOperand
      if bounds.count == arguments.count {
        argument = try compile(arguments[index], context)
      } else {
        argument = try buildProduct(nil, arguments.map { try compile($0, context) })
      }
      if case .constant(let value) = argument {
        constants.append(value)
      } else {
        constants.append(nil)
      }
      let isMember = try compileMembership(argument, bound.set, outer)
      switch isMember {
      case .constant(.boolean(true)): break
      case .register(let register, _):
        let skip = emitJump(.jumpIfTrue, register)
        _ = deopt()
        patch([skip])
      case .unreachable: return .unreachable
      default: return deopt()
      }
      guard let bound = try bindPattern(bound.pattern, argument, inner) else {
        return .unreachable
      }
      inner = bound
    }
    guard try countCall(ObjectIdentifier(body), constants, &inner) else {
      return .unreachable
    }
    return try compile(body, inner, want)
  }

  private func compileMembership(
    _ element: TypedOperand, _ set: Expression, _ context: TypedContext
  ) throws -> TypedOperand {
    if isConstant(set, context.scope) {
      guard let value = try catchTlaError({ try evaluateConstant(set, context.scope) }) else {
        return deopt()
      }
      return try compileMembership(element, value)
    }
    if set.kind == .apply, let name = set.operatorName, context.scope[name] == nil,
      findGlobal(name) == nil, getBuiltinName(name, environment) == "SUBSET"
    {
      return try compileSubset(element, set.args[0], context)
    }
    throw TypedDecline("function domain")
  }

  private func applyOperand(_ function: TypedOperand, _ key: TypedOperand) throws -> TypedOperand {
    if case .unreachable = key { return key }
    switch function {
    case .unreachable: return function
    case .constant:
      return try tabulate([function, key]) { try applyFunctionValue($0[0], $0[1]) }
    case .register(let register, let shape):
      switch shape {
      case .function(let own):
        let slot = try findPosition(key, own.domain)
        if case .missing = slot { return .unreachable }
        return getSlot(register, own, slot)
      case .product(let product):
        if case .constant(let value) = key {
          if case .string(let name) = value { return try getField(function, name.text) }
          guard product.names == nil, case .number(let index) = value, index >= 1,
            index <= product.components.count
          else { return deopt() }
          return try getComponent(function, index - 1)
        }
        var range = product.components[0]
        for component in product.components.dropFirst() {
          range = try shapes.join(range, component)
        }
        let keys: [Value] =
          product.names?.map { .string(TlaString.get($0)) }
          ?? product.components.indices.map { .number($0 + 1) }
        return try applyOperand(
          convert(
            function,
            to: .function(TypedFunctionShape(domain: shapes.getUniverse(keys), range: range))), key)
      case .sequence(let sequence):
        guard case .register(let index, _) = try convertToInteger(key) else { return .unreachable }
        let target = createRegisters(sequence.element.wordCount)
        guard let alphabet = sequence.alphabet else {
          emit(
            TypedInst(
              .pooledSeqIndex, dst: target, a: register, b: index,
              c: Int32(sequence.element.wordCount)))
          return .register(target, sequence.element)
        }
        emit(
          TypedInst(
            .seqIndex, dst: target, a: register, b: index, c: getSequenceLayout(sequence)))
        return getElement(target, alphabet)
      case .element:
        return try tabulate([function, key]) { try applyFunctionValue($0[0], $0[1]) }
      case .int, .bool, .set: return deopt()
      }
    }
  }

  func compileConstruction(
    _ expression: Expression, _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    guard let body = expression.body, !isRecursiveConstruction(expression) else {
      throw TypedDecline("recursive function as a value")
    }
    let bounds = expression.bounds
    var rows: [(key: [Value], context: TypedContext)] = [([], context)]
    for bound in bounds {
      guard case .values(let values) = try getSource(bound.set, context) else {
        throw TypedDecline("function on a dynamic domain")
      }
      guard rows.count * values.count <= 1024 else { throw TypedDecline("large function") }
      var next: [(key: [Value], context: TypedContext)] = []
      for row in rows {
        for value in values {
          guard let inner = try bindPattern(bound.pattern, .constant(value), row.context) else {
            return .unreachable
          }
          next.append((row.key + [value], inner))
        }
      }
      rows = next
    }
    guard !rows.isEmpty else { throw TypedDecline("empty function") }
    let keys = rows.map { row -> Value in
      row.key.count == 1 ? row.key[0] : .object(createTuple(ValueArray(row.key)))
    }
    let domain = try shapes.getUniverse(keys)
    var range: TypedShape?
    if case .function(let function) = want, function.domain.isSame(domain) {
      range = function.range
    }
    var parts = [TypedOperand](repeating: .unreachable, count: rows.count)
    for (row, key) in zip(rows, keys) {
      guard let slot = domain.findIndex(key) else { throw TypedDecline("function key") }
      parts[slot] = try compile(body, row.context, range)
    }
    if range == nil {
      for part in parts {
        guard let shape = try getShape(part) else { return .unreachable }
        range = try range.map { try shapes.join($0, shape) } ?? shape
      }
    }
    guard let range else { return .unreachable }
    return try buildFunction(TypedFunctionShape(domain: domain, range: range), parts)
  }

  // MARK: EXCEPT

  func compileUpdate(
    _ base: TypedOperand, _ path: ArraySlice<ExceptPathStep>, _ value: Expression,
    _ context: TypedContext, _ want: TypedShape?
  ) throws -> TypedOperand {
    guard let step = path.first else {
      var inner = context
      inner.at = TypedAt(operand: base, isPrimed: context.isPrimed)
      return try compile(value, inner, want)
    }
    guard let shape = try getShape(base) else { return .unreachable }
    let key: TypedOperand
    if step.kind == .field, let name = step.name {
      key = .constant(.string(TlaString.get(name)))
    } else if step.args.count == 1 {
      key = try compile(step.args[0], context)
    } else {
      key = try buildProduct(nil, step.args.map { try compile($0, context) })
    }
    if case .unreachable = key { return key }
    guard case .register = base else {
      return try compileUpdate(convert(base, to: shape), path, value, context, want)
    }
    switch shape {
    case .product(let product):
      var wanted: TypedProduct?
      if case .product(let other) = want, other.names == product.names,
        other.components.count == product.components.count
      {
        wanted = other
      }
      let index: Int?
      switch key {
      case .constant(.string(let name)): index = product.findComponent(name.text)
      case .constant(.number(let number)):
        index =
          product.names == nil && product.components.indices.contains(number - 1)
          ? number - 1 : nil
      default: throw TypedDecline("EXCEPT on a tuple")
      }
      // TLC warns about a key outside the domain.
      guard let index else { return deopt() }
      var parts = try product.components.indices.map { try getComponent(base, $0) }
      parts[index] = try compileUpdate(
        parts[index], path.dropFirst(), value, context, wanted?.components[index])
      if let wanted { return try convert(buildProduct(product.names, parts), to: .product(wanted)) }
      return try buildProduct(product.names, parts)
    case .function(let function):
      let slot = try findPosition(key, function.domain)
      guard case .register(let register, _) = base else { return .unreachable }
      if case .missing = slot { return .unreachable }
      var wanted: TypedShape?
      if case .function(let other) = want, other.domain.isSame(function.domain) {
        wanted = other.range
      }
      let updated = try compileUpdate(
        getSlot(register, function, slot), path.dropFirst(), value, context, wanted)
      guard let part = try getShape(updated) else { return .unreachable }
      let range = try wanted ?? shapes.join(function.range, part)
      let result = TypedFunctionShape(domain: function.domain, range: range)
      guard case .register(let source, _) = try convert(base, to: .function(result)),
        case .register(let entry, _) = try convert(updated, to: range)
      else { return .unreachable }
      let target = copy(source, result.wordCount)
      try setSlot(target, result, slot, entry)
      return .register(target, .function(result))
    case .sequence(let sequence):
      guard case .register(let register, _) = base,
        case .register(let index, _) = try convertToInteger(key)
      else { return .unreachable }
      let old = try applyOperand(base, key)
      let updated = try compileUpdate(old, path.dropFirst(), value, context, nil)
      let target = copy(register, 1)
      if let alphabet = sequence.alphabet {
        guard case .register(let letter, _) = try convert(updated, to: .element(alphabet)) else {
          return .unreachable
        }
        emit(
          TypedInst(.seqSet, dst: target, a: letter, b: index, c: getSequenceLayout(sequence)))
      } else {
        guard case .register(let words, _) = try convert(updated, to: sequence.element) else {
          return .unreachable
        }
        emit(
          TypedInst(
            .pooledSeqSet, dst: target, a: words, b: index,
            c: Int32(sequence.element.wordCount)))
      }
      return .register(target, shape)
    case .element(let universe):
      // Only the values that have the key can take the update.
      let updated = try universe.values.filter { function in
        guard isFunctionValue(function) else { return false }
        guard case .constant(let key) = key else { return true }
        return try catchTlaError { try applyFunctionValue(function, key) } != nil
      }
      if updated.isEmpty { return deopt() }
      let structure = try shapes.joinValues(updated)
      if case .element = structure { throw TypedDecline("EXCEPT on values of several shapes") }
      return try compileUpdate(convert(base, to: structure), path, value, context, want)
    case .int, .bool, .set: return deopt()
    }
  }
}

/// The value that a function gives a key inside its domain.
func applyFunctionValue(_ function: Value, _ key: Value) throws -> Value {
  guard isFunctionValue(function) else { throw TlaEvaluationError("not a function") }
  return try applyFunction(function, key)
}
