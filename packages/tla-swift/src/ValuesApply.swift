/// tla-ts src/values.ts, lines 8884 to 9160.

func describeBoundArgument(
  _ functionValue: LazyFunctionValue, _ position: String, _ shown: Value, _ problem: String
) throws -> String {
  "In applying the function\n\(prettyPrint(try formatValue(.object(functionValue)))),\nthe \(position) is:\n\(prettyPrint(try formatValue(shown)))\nwhich \(problem).\n"
}

func createArgumentListError(_ functionValue: LazyFunctionValue, _ argument: Value) throws
  -> TlaEvaluationError
{
  TlaEvaluationError(
    try describeBoundArgument(
      functionValue,
      "argument list",
      argument,
      "does not match its formal parameter"
    )
  )
}

func createBoundDomainError(_ argument: Value) throws -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to apply a function to \(try formatValue(argument)), which is not in its domain"
  )
}

func createBoundNonMemberError(
  _ functionValue: LazyFunctionValue, _ index: Int, _ element: Value, _ tupleLength: Int?
) throws -> TlaEvaluationError {
  let problem =
    tupleLength == nil
    ? "is not in the function's domain \(try formatValue(functionValue.domain))"
    : "is not in its domain"
  return TlaEvaluationError(
    try describeBoundArgument(
      functionValue, "argument number \(index + 1)", element, problem))
}

func toBoundTuple(_ value: Value, _ elements: ValueArray) -> FunctionValue {
  if value.kind == .function && value.object!.asFunction.functionClass == .tuple {
    return value.object!.asFunction
  }
  return createTuple(elements)
}

func checkBoundTuple(
  _ functionValue: LazyFunctionValue, _ index: Int, _ element: Value, _ tupleLength: Int?
) throws -> Value {
  guard let tupleLength else { return element }
  guard let elements = try getSequenceElements(element), elements.length == tupleLength else {
    throw TlaEvaluationError(
      try describeBoundArgument(
        functionValue,
        "argument number \(index + 1)",
        element,
        "does not match its formal parameter"
      )
    )
  }
  return .object(toBoundTuple(element, elements))
}

// Deviation from TLC: FcnLambdaValue#apply indexes past an argument tuple shorter than the bounds and ignores a longer one, where this rejects the list.
func checkBoundArguments(
  _ functionValue: LazyFunctionValue, _ tupleLengths: [Int?], _ argument: Value
) throws -> FunctionValue {
  let domain = functionValue.domain
  guard let elements = try getSequenceElements(argument) else {
    throw try createArgumentListError(functionValue, argument)
  }
  guard domain.kind == .productSet else { throw try createBoundDomainError(argument) }
  var components = elements
  for index in 0..<tupleLengths.count {
    if index >= elements.length { throw try createArgumentListError(functionValue, argument) }
    let element = elements[index]
    let tupleLength = tupleLengths[index]
    if try !isElementOf(element, domain.object!.asProductSet.factors[index]) {
      throw try createBoundNonMemberError(functionValue, index, element, tupleLength)
    }
    let tuple = try checkBoundTuple(functionValue, index, element, tupleLength)
    if tuple !== element {
      if components === elements { components = elements.slice() }
      components[index] = tuple
    }
  }
  if elements.length > tupleLengths.count {
    throw try createArgumentListError(functionValue, argument)
  }
  return components === elements ? toBoundTuple(argument, elements) : createTuple(components)
}

func checkBoundArgumentsWith(
  _ functionValue: LazyFunctionValue, _ tupleLengths: [Int?], _ argument: Value,
  _ isMember: @escaping MemberTest
) throws -> FunctionValue {
  let domain = functionValue.domain
  guard let elements = try getSequenceElements(argument) else {
    throw try createArgumentListError(functionValue, argument)
  }
  guard domain.kind == .productSet else { throw try createBoundDomainError(argument) }
  var components = elements
  for index in 0..<tupleLengths.count {
    if index >= elements.length { throw try createArgumentListError(functionValue, argument) }
    let element = elements[index]
    let tupleLength = tupleLengths[index]
    if try !isMember(element, domain.object!.asProductSet.factors[index]) {
      throw try createBoundNonMemberError(functionValue, index, element, tupleLength)
    }
    let tuple = try checkBoundTuple(functionValue, index, element, tupleLength)
    if tuple !== element {
      if components === elements { components = elements.slice() }
      components[index] = tuple
    }
  }
  if elements.length > tupleLengths.count {
    throw try createArgumentListError(functionValue, argument)
  }
  return components === elements ? toBoundTuple(argument, elements) : createTuple(components)
}

func checkLazyArgumentWith(
  _ functionValue: LazyFunctionValue, _ argument: Value, _ isMember: @escaping MemberTest
) throws -> Value {
  let tupleLengths = functionValue.boundTupleLengths
  if let tupleLengths {
    return .object(try checkBoundArgumentsWith(functionValue, tupleLengths, argument, isMember))
  }
  if try !isMember(argument, functionValue.domain) {
    throw TlaEvaluationError(try describeMissingArgument(.object(functionValue), argument))
  }
  return argument
}

func applyLazyBody(
  _ functionValue: LazyFunctionValue, _ body: LazyFunctionValue, _ argument: Value,
  _ isMember: @escaping MemberTest, _ isKeepLazy: Bool?
) throws -> Value {
  try body.apply(try checkLazyArgumentWith(functionValue, argument, isMember), isKeepLazy)
}

func selectLazyBody(
  _ functionValue: LazyFunctionValue, _ body: LazyFunctionValue, _ argument: Value,
  _ isMember: @escaping MemberTest
) throws -> Value? {
  if try functionValue.boundTupleLengths != nil && getSequenceElements(argument) == nil {
    throw try createArgumentListError(functionValue, argument)
  }
  return try isMember(argument, functionValue.domain) ? body.apply(argument, nil) : nil
}

func applyUncheckedBody(
  _ _functionValue: LazyFunctionValue, _ body: LazyFunctionValue, _ argument: Value,
  _ _isMember: @escaping MemberTest, _ isKeepLazy: Bool?
) throws -> Value {
  try body.apply(argument, isKeepLazy)
}

// TLC compares the argument with each EXCEPT, and checks the domain only when none ends at it.
func applyExcepts(
  _ functionValue: LazyFunctionValue, _ argument: Value, _ isMember: @escaping MemberTest,
  _ evaluateBody: (LazyFunctionValue, LazyFunctionValue, Value, @escaping MemberTest, Bool?) throws
    -> Value?,
  _ isKeepLazy: Bool?
) throws -> Value? {
  var deeper: [LazyFunctionCopy] = []
  var current: LazyFunctionValue = functionValue
  while let copy = current as? LazyFunctionCopy {
    if try isEqualLikeTlc(copy.path[copy.depth], argument) {
      if copy.depth == copy.path.length - 1 { break }
      deeper.append(copy)
    }
    current = copy.original
  }
  let below: Value?
  if let copy = current as? LazyFunctionCopy {
    below = copy.newValue
  } else {
    below = try evaluateBody(functionValue, current, argument, isMember, isKeepLazy)
  }
  guard !deeper.isEmpty, var value = below else { return below }
  for copy in deeper.reversed() {
    value = try takeExcept(value, copy.path, copy.depth + 1, copy.newValue)
  }
  return value
}

// TLC's builtins apply a function under EvalControl.Clear, and f[x] under the control it evaluates in.
func applyFunction(
  _ functionValue: Value, _ argument: Value,
  _ describeMissing: ((FunctionValue, Value) throws -> String)? = nil, _ isKeepLazy: Bool? = false
) throws -> Value {
  if case .object(let object) = functionValue, object.kind == .lazyFunction {
    let lazy = object.asLazyFunction
    if let enumerated = lazy.enumerated {
      return try applyFunction(.object(enumerated), argument, describeMissing)
    }
    if isLazyFunctionCopy(lazy) {
      return try applyExcepts(lazy, argument, isElementOf, applyLazyBody, isKeepLazy)!
    }
    if let tupleLengths = lazy.boundTupleLengths {
      return try lazy.apply(
        .object(try checkBoundArguments(lazy, tupleLengths, argument)), isKeepLazy)
    }
    if try !isElementOf(argument, lazy.domain) {
      throw TlaEvaluationError(try describeMissingArgument(.object(lazy), argument))
    }
    return try lazy.apply(argument, isKeepLazy)
  }
  guard case .object(let function) = functionValue, function.kind == .function else {
    throw TlaEvaluationError(
      "Attempted to apply \(try formatValue(functionValue)), which is not a function")
  }
  if case .number(let number) = argument, let units = function as? TextUnits,
    number >= 1, number <= units.length
  {
    return .number(Int(units.text.units[number - 1]))
  }
  let describe = describeMissing ?? { try describeMissingArgument(.object($0), $1) }
  let position = try findKeyIndexLikeTlc(function.asFunction, argument, describe)
  if position == -1 {
    throw TlaEvaluationError(try describe(function.asFunction, argument))
  }
  return function.asFunction.range[position]
}

func applyFunctionWith(
  _ functionValue: Value, _ argument: Value,
  _ describeMissing: ((FunctionValue, Value) throws -> String)?, _ isMember: @escaping MemberTest,
  _ isKeepLazy: Bool?
) throws -> Value {
  guard case .object(let object) = functionValue, object.kind == .lazyFunction,
    object.asLazyFunction.enumerated == nil
  else { return try applyFunction(functionValue, argument, describeMissing, isKeepLazy) }
  let lazy = object.asLazyFunction
  if isLazyFunctionCopy(lazy) {
    return try applyExcepts(lazy, argument, isMember, applyLazyBody, isKeepLazy)!
  }
  return try lazy.apply(try checkLazyArgumentWith(lazy, argument, isMember), isKeepLazy)
}
