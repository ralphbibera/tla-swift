/// tla-ts src/values.ts, lines 8589 to 8836.

func toFiniteFunction(_ value: Value) throws -> FunctionValue {
  if value.kind == .function { return value.object!.asFunction }
  guard value.kind == .lazyFunction else {
    throw try createAttemptError { try describeNonFunction(value) }
  }
  let lazy = value.object!.asLazyFunction
  if let enumerated = lazy.enumerated { return enumerated }
  if literalSort != .none {
    throw TlaEvaluationError("The set literal holds a lazy function")
  }
  let model = lazy.costModel
  if model != nil { try stopFirstAttempt() }
  // TLC's FcnLambdaValue#toFcnRcd sizes its domain, which enumerates a filter under -maxSetSize, and then streams it.
  _ = try getLazyDomainSize(lazy, nil, model?.charges)
  if !isSetValue(lazy.domain) {
    throw TlaEvaluationError("The domains of formal parameters must be enumerable.")
  }
  let parameters = getLazyParameterDomains(lazy)
  if let parameters { try checkParametersEnumerable(parameters) }
  let domains: ValueArray?
  if model != nil && parameters != nil {
    domains = try shareSubsetBases(parameters!, model!.charges)
  } else {
    domains = parameters
  }
  let drained: ValueArray?
  if model != nil && domains == nil {
    drained = try drainObservedDomain(model!.charges, lazy.domain)
  } else {
    drained = nil
  }
  let source: Value
  if domains != nil || drained != nil {
    source = lazy.domain
  } else {
    source = try shareSubsetBase(lazy.domain, model?.charges)
  }
  let isMixed = model != nil && canMixElements(source)
  let domain: ValueArray
  if let drained {
    domain = drained
  } else if domains != nil {
    domain = ValueArray()
  } else if isMixed, case .object(let sourceObject) = source, isCartesianProduct(sourceObject) {
    domain = try getStreamedElements(source)
  } else {
    domain = try getFunctionDomain(source, false)
  }
  let copy = lazy as? LazyFunctionCopy
  let copies = copy.map { getLazyFunctionCopies($0) }
  var drawn = 0
  func applyAt(_ key: Value) throws -> Value {
    drawn += 1
    if let copy, let copies { return try getCopiedValue(copy, copies, key) }
    return try lazy.apply(key, nil)
  }
  let range = ValueArray()
  do {
    if let domains {
      try forEachParameterKey(domains) { key in
        domain.push(key)
        range.push(try applyAt(key))
      }
    } else {
      var index = 0
      while index < domain.length {
        range.push(try applyAt(domain[index]))
        index += 1
      }
    }
  } catch {
    // TLC's FcnLambdaValue#toFcnRcd charges each domain element it draws, so a body that fails keeps the charges before it.
    if !(error is TlaStoppedAttemptError) && drained == nil {
      try model?.chargeConstruction(
        model!.charges, model!.node, domains ?? ValueArray([source]), domain.length, drawn)
    }
    throw error
  }
  if drained == nil {
    try model?.chargeConstruction(
      model!.charges, model!.node, domains ?? ValueArray([source]), domain.length, nil)
  } else if let model, model.node >= 0 {
    model.charges.secondary[model.node] += domain.length
  }
  // TLC's FcnRcdValue#normalize compares the keys even when they are drawn in order, which charges tuples and functions.
  let enumerated: FunctionValue
  if domains != nil || (isMixed && domain.length > 0 && domain[0].isObject) {
    enumerated = try sortLikeFcnRcdValue(domain.slice(), range)
  } else {
    enumerated = try createConstructedFunction(source, domain, range.slice())
  }
  lazy.enumerated = enumerated
  let elementModel =
    model != nil && model!.node >= 0 ? model!.charges.getCostModel(model!.node) : nil
  _ = setCostModel(enumerated, elementModel)
  return enumerated
}

func describeMissingArgument(
  _ functionValue: Value, _ argument: Value, _ version: TlcVersion? = nil
) throws -> String {
  // TLC sorts the sets inside a value as it formats it, so formatting a function that the message leaves out can fail.
  func showFunction() throws -> String { prettyPrint(try formatValue(functionValue)) }
  func showArgument() throws -> String { prettyPrint(try formatValue(argument)) }
  let is174 = version == .v174
  switch getFunctionClass(functionValue) {
  case .lambda:
    return
      "In applying the function\n\(try showFunction()),\nthe first argument is:\n\(try showArgument())\nwhich is not in its domain.\n"
  case .tuple:
    guard case .number(let number) = argument else {
      return is174
        ? "Attempted to apply tuple to a non-integer argument."
        : "Attempted to access tuple at a non integral index: \(try showArgument())"
    }
    return is174
      ? "Attempted to apply tuple\n\(try showFunction())\nto integer \(number) which is out of domain."
      : "Attempted to access index \(number) of tuple\n\(try showFunction())\nwhich is out of bounds."
  case .record:
    guard case .string(let field) = argument else {
      return is174
        ? "Attempted to apply record to a non-string value \(try showArgument())."
        : "Attempted to access record by a non-string argument: \(try showArgument())"
    }
    return is174
      ? "Attempted to apply the record\n\(try showFunction())\nto nonexistent record field \(field.text)."
      : "Attempted to access nonexistent field '\(field.text)' of record\n\(try showFunction())"
  default:
    return
      "Attempted to apply function:\n\(try showFunction())\nto argument \(try showArgument()), which is not in the domain of the function."
  }
}

func describeExceptKey(_ functionValue: FunctionValue, _ argument: Value) throws -> String {
  if !isVersion174 { return try describeMissingArgument(.object(functionValue), argument) }
  let shown = prettyPrint(try formatValue(argument))
  return getFunctionClass(.object(functionValue)) == .tuple
    ? "Attempted to apply tuple to a non-integer argument \(shown)."
    : "Attempted to apply record to a non-string argument \(shown)."
}

func findIdenticalKey(_ domain: ValueArray, _ argument: Value) -> Int {
  let length = domain.length
  if length == 0 { return -1 }
  let first = domain[0]
  if case .number(let number) = argument, case .number(let firstNumber) = first {
    let offset = number - firstNumber
    if offset >= 0 && offset < length && domain[offset] === argument { return offset }
    if length <= 8 {
      for index in 0..<length {
        if domain[index] === argument { return index }
      }
      return -1
    }
    var low = 0
    var high = length - 1
    while low <= high {
      let mid = (low + high) >> 1
      guard case .number(let probe) = domain[mid] else { return -1 }
      if probe == number { return mid }
      if probe < number { low = mid + 1 } else { high = mid - 1 }
    }
    return -1
  }
  if length <= 8 {
    for index in 0..<length {
      if domain[index] === argument { return index }
    }
    return -1
  }
  if case .string(let text) = argument, first.isString {
    let searchRank = stringOrder.searchRank
    if searchRank == nil {
      let argRank = lookupStringRank(text)
      var low = 0
      var high = length - 1
      while low <= high {
        let mid = (low + high) >> 1
        guard case .string(let probe) = domain[mid] else { return -1 }
        if probe === text { return mid }
        let probeRank = lookupStringRank(probe)
        let isLess: Bool
        if let probeRank, let argRank {
          isLess = probeRank < argRank
        } else if probeRank != nil {
          isLess = true
        } else if argRank != nil {
          isLess = false
        } else {
          isLess = probe.units.lexicographicallyPrecedes(text.units)
        }
        if isLess { low = mid + 1 } else { high = mid - 1 }
      }
      return -1
    }
    var low = 0
    var high = length - 1
    while low <= high {
      let mid = (low + high) >> 1
      guard case .string(let probe) = domain[mid] else { return -1 }
      if probe === text { return mid }
      if compareStrings(probe, text) < 0 { low = mid + 1 } else { high = mid - 1 }
    }
    return -1
  }
  return -1
}

func createNonIntegerKeyError(_ argument: Value) throws -> TlaEvaluationError {
  TlaEvaluationError(
    "Attempted to apply function with integer domain to the non-integer argument \(prettyPrint(try formatValue(argument)))"
  )
}

func findDomainIndex(_ functionValue: FunctionValue, _ argument: Value) throws -> Int {
  try findSortedIndex(functionValue.domain, argument)
}

func findKeyLikeTlc(_ functionValue: FunctionValue, _ argument: Value) throws -> Int {
  let keys = getWrittenKeys(functionValue)
  let domain = functionValue.domain
  if !isVersion174 && keys === domain && keys.length >= linearSearchLimit
    && (functionValue.flags & valueUnsorted) == 0
  {
    return try findSortedIndex(keys, argument) { key, target in
      try callTracedMethod(key) { try compareLikeTlc(key, target) }
    }
  }
  var index = -1
  for position in 0..<keys.length {
    let key = keys[position]
    if try callTracedMethod(key, { try equalsLikeTlc(key, argument) }) {
      index = position
      break
    }
  }
  if index == -1 || keys === domain { return index }
  for position in 0..<domain.length {
    if domain[position] === keys[index] { return position }
  }
  return -1
}

func findKeyIndexLikeTlc(
  _ functionValue: FunctionValue, _ argument: Value,
  _ describeWrongKey: (FunctionValue, Value) throws -> String
) throws -> Int {
  if case .string(let field) = argument, functionValue.shape > 0 {
    return getFieldSlots(field)[functionValue.shape]
  }
  let domain = functionValue.domain
  if domain.length == 0 || !argument.hasSameType(as: domain[0]) {
    let functionClass = getFunctionClass(.object(functionValue))
    let isWrongKey =
      functionClass == .tuple
      ? !argument.isNumber : functionClass == .record ? !argument.isString : false
    if isWrongKey {
      throw TlaEvaluationError(try describeWrongKey(functionValue, argument))
    }
    if functionClass != .tuple && functionClass != .record && !isVersion174 && !argument.isNumber
      && isIntervalDomain(domain)
    {
      throw try createNonIntegerKeyError(argument)
    }
  }
  if isTypedModelValueCreated || (functionValue.flags & valueUnsorted) != 0 {
    return try findKeyLikeTlc(functionValue, argument)
  }
  let identical = findIdenticalKey(domain, argument)
  if identical != -1 {
    if argument.isObject { _ = try compareWithItself(argument, true) }
    return identical
  }
  return try computeOnFailure(findDomainIndex, findKeyLikeTlc, functionValue, argument)
}
