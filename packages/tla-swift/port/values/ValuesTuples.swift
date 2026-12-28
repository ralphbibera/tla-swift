/// tla-ts src/values.ts, lines 4511 to 4756.

private func createIntervalElements(_ interval: IntervalValue) -> ValueArray {
  let length = max(interval.high - interval.low + 1, 0)
  let elements = ContiguousArray((0..<length).map { Value.number(interval.low + $0) })
  return ValueArray(elements, interval: interval)
}

func getIntervalDomain(_ length: Int) -> ValueArray {
  if length <= MAX_SHARED_INTERVAL_LENGTH, let shared = intervalDomains[length] { return shared }
  let domain = createIntervalElements(IntervalValue(1, length))
  if length <= MAX_SHARED_INTERVAL_LENGTH { intervalDomains[length] = domain }
  return domain
}

func getDomainOfInterval(_ interval: IntervalValue) -> ValueArray {
  interval.low == 1 && interval.high >= 0
    ? getIntervalDomain(interval.high) : createIntervalElements(interval)
}

func getIntervalElements(_ value: IntervalValue) throws -> ValueArray {
  if try getCardinality(.object(value)) > MAXIMUM_ARRAY_LENGTH {
    throw TlaOutOfMemoryError()
  }
  if value.low == 1 && value.high >= 1 { return getIntervalDomain(value.high) }
  let elements = ValueArray()
  var element = value.low
  while element <= value.high {
    elements.push(.number(element))
    element += 1
  }
  return elements
}

func isIntervalDomain(_ domain: ValueArray) -> Bool {
  domain.interval != nil
}

// TLC's FcnLambdaValue#toFcnRcd streams the domain it has sized and sorts the keys only once an operation needs them sorted.
func getFunctionDomain(_ set: Value, _ isBounded: Bool = true) throws -> ValueArray {
  let elements =
    isBounded ? try convertArgumentSet(set).elements : try getUnsortedUnboundedComponent(set)
  return isIntervalDomain(elements) && !(set.isObject && set.kind == .interval)
    ? elements.slice() : elements
}

func getCodeUnits(_ text: TlaString) -> ValueArray {
  let units = ValueArray()
  for index in 0..<text.length {
    units.push(.number(Int(text.units[index])))
  }
  return units
}

func checkUnitsLength(_ units: TextUnits) throws {
  if units.length > MAXIMUM_ARRAY_LENGTH {
    throw TlaSequenceLimitError(units.length, MAXIMUM_ARRAY_LENGTH)
  }
}

func createTuple(_ elements: ValueArray) -> FunctionValue {
  let tuple = setFunctionClass(
    createSortedFunction(getIntervalDomain(elements.length), elements),
    .tuple
  )
  if elements.length == 0 { tuple.flags |= SCALAR_TUPLE_FLAGS }
  return tuple
}

func createScalarTuple(_ elements: ValueArray) -> FunctionValue {
  let tuple = setFunctionClass(
    createSortedFunction(getIntervalDomain(elements.length), elements),
    .tuple
  )
  tuple.flags |= SCALAR_TUPLE_FLAGS
  return tuple
}

func stringToUnits(_ text: TlaString) throws -> FunctionValue {
  if text.length > MAX_SHARED_INTERVAL_LENGTH {
    let units = TextUnits(text)
    try checkUnitsLength(units)
    return units
  }
  return createScalarTuple(getCodeUnits(text))
}

func copySequence(_ source: FunctionValue) throws -> FunctionValue {
  if source is TextUnits {
    return try stringToUnits(unsafeDowncast(source, to: TextUnits.self).text)
  }
  let range = source.range
  if !isIntervalDomain(source.domain) { return createTuple(range.slice()) }

  var isScalar = (source.flags & VALUE_SCALAR_RANGE) != 0
  if !isScalar {
    isScalar = true
    for index in 0..<range.length {
      if !isScalarValue(range[index]) {
        isScalar = false
        break
      }
    }
    if isScalar { source.flags |= VALUE_SCALAR_RANGE }
  }
  return setFunctionClass(
    createSortedFunction(source.domain, isScalar ? range : range.slice()),
    .tuple
  )
}

func createRecord(_ fields: [(TlaString, Value)]) throws -> FunctionValue {
  try setFunctionClass(createFunction(fields.map { (.string($0.0), $0.1) }), .record)
}

func createSortedRecord(_ names: ValueArray, _ range: ValueArray, _ shape: Int = 0) -> FunctionValue
{
  let record = setFunctionClass(createSortedFunction(names, range), .record)
  record.shape = shape
  return record
}

func createNormalizedRecord(_ names: ValueArray, _ range: ValueArray) -> FunctionValue {
  let record = createSortedRecord(names, range)
  record.flags |= VALUE_NORMALIZED
  return record
}

func setCostModel(_ value: FunctionValue, _ costModel: ValueCostModel?) -> FunctionValue {
  if let costModel = costModel { value.costModel = costModel }
  return value
}

func getElementCostModel(_ cost: SetCost?) -> ValueCostModel? {
  guard let cost = cost, let node = cost.node, !cost.isConverted else { return nil }
  return cost.charges.getCostModel(node)
}

func setCostModels(_ elements: [FunctionValue], _ cost: SetCost?) -> [FunctionValue] {
  guard let costModel = getElementCostModel(cost) else { return elements }
  for index in 0..<elements.count { elements[index].costModel = costModel }
  return elements
}

func isTlcEnumerable(_ value: Value) -> Bool {
  isSetValue(value) && !isOverriddenSet(value)
}
