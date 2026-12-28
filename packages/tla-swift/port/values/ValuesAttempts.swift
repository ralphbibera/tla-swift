/// tla-ts src/values.ts, lines 8047 to 8207.

func markTrace() -> TraceMark? {
  let sets = setTrace.sets
  let callStack = setTrace.callStack
  if sets == nil && callStack == nil { return nil }
  return TraceMark(
    depth: sets?.length ?? 0,
    length: callStack?.expressions.count ?? 0,
    isFrozen: callStack?.isFrozen ?? false,
    fingerprint: callStack?.fingerprint
  )
}

// TLC drops the FingerprintException of an exception it swallows, while its CallStackTool stays frozen where the exception left it.
func dropFingerprint(_ mark: TraceMark?) {
  guard let mark else { return }
  if let sets = setTrace.sets, sets.length > mark.depth {
    sets.items.removeSubrange(mark.depth...)
  }
  setTrace.callStack?.fingerprint = mark.fingerprint
}

func resetTrace(_ mark: TraceMark?) {
  dropFingerprint(mark)
  let callStack = setTrace.callStack
  guard let mark, let callStack else { return }
  if callStack.expressions.count > mark.length {
    callStack.expressions.removeSubrange(mark.length...)
  }
  callStack.isFrozen = mark.isFrozen
}

func computeLikeTlcOnFailure<Left, Right, Result>(
  _ compute: (Left, Right) throws -> Result, _ computeLikeTlc: (Left, Right) throws -> Result,
  _ left: Left, _ right: Right, _ isInnerFailingLikeTlc: ((Left, Right) -> Bool)? = nil
) throws -> Result {
  let mark = markTrace()
  let sortedMark = attemptSortedCount
  let outerAttempt = attempt
  attempt = .stopping
  do {
    let result = try compute(left, right)
    attempt = outerAttempt
    if outerAttempt != .stopping && attemptSortedCount != sortedMark {
      forgetAttemptSortedSets(sortedMark)
    }
    return result
  } catch {
    attempt = outerAttempt
    if !(error is TlaStoppedAttemptError) {
      guard let evaluationError = error as? TlaEvaluationError else { throw error }
      if isInnerFailingLikeTlc?(left, right) == true {
        throw try formatUnlessAttempt(evaluationError)
      }
    }
    resetTrace(mark)
    unmarkAttemptSortedSets(sortedMark)
    return try computeLikeTlc(left, right)
  }
}

func computeOnFailure<Left, Right, Result>(
  _ compute: (Left, Right) throws -> Result, _ onFailure: (Left, Right) throws -> Result,
  _ left: Left, _ right: Right
) throws -> Result {
  let mark = markTrace()
  let outerAttempt = attempt
  attempt = .deferring
  do {
    let result = try compute(left, right)
    attempt = outerAttempt
    return result
  } catch {
    attempt = outerAttempt
    if !(error is TlaEvaluationError) { throw error }
    resetTrace(mark)
    return try onFailure(left, right)
  }
}

func formatUnlessAttempt(_ error: TlaEvaluationError) throws -> TlaEvaluationError {
  if attempt == .none { try error.formatMessage() }
  return error
}

func isFingerprintedSince(_ depth: Int) -> Bool {
  guard let sets = setTrace.sets, let callStack = setTrace.callStack else { return false }
  return sets.slice(depth).some { set in set.object.map { callStack.sources.has($0) } ?? false }
}

func isElementOf(_ element: Value, _ set: Value) throws -> Bool {
  try isElementOfWith(element, set, isElementOf)
}

func isElementOfWith(_ element: Value, _ set: Value, _ isMember: @escaping MemberTest) throws
  -> Bool
{
  let sets = setTrace.sets
  guard let sets else { return try isElementOfSet(element, set, isMember) }
  sets.push(set)
  let isElement = try isElementOfSet(element, set, isMember)
  sets.pop()
  return isElement
}

func isElementOfSetLikeTlc(_ element: Value, _ set: SetValue) throws -> Bool {
  let sets = setTrace.sets
  sets?.push(.object(set))
  let isElement = try isInSortedSetLikeTlc(element, set)
  sets?.pop()
  return isElement
}

func getElementIndexLikeTlc(_ element: Value, _ set: SetValue) throws -> Int {
  let sets = setTrace.sets
  sets?.push(.object(set))
  let result = try searchLikeTlc(element, set.elements)
  sets?.pop()
  return result.isFound ? result.index : -1
}

func isIntegerInSortedSet(_ element: Int, _ set: SetValue) -> Bool? {
  let elements = set.elements
  var low = 0
  var high = elements.length - 1
  while low <= high {
    let middle = (low + high) >> 1
    guard case .number(let probe) = elements[middle] else { return nil }
    if probe == element { return true }
    if probe < element { low = middle + 1 } else { high = middle - 1 }
  }
  return false
}

func isInWrittenElements(_ element: Value, _ members: ValueArray) throws -> Bool {
  for index in 0..<members.length {
    if try valuesEqual(members[index], element) { return true }
  }
  return false
}

func isInSortedSet(_ element: Value, _ set: SetValue) throws -> Bool {
  if isNormalizedSet(set) || isScalarValue(element) {
    return try findSortedIndex(set.elements, element) != -1
  } else {
    return try isInWrittenElements(element, getWrittenElements(set))
  }
}

func isInSortedSetLikeTlc(_ element: Value, _ set: SetValue) throws -> Bool {
  if isNormalizedSet(set) {
    return try searchLikeTlc(element, set.elements).isFound
  } else {
    return try isElementOfLikeTlc(element, getWrittenElements(set))
  }
}

func describeTypedModelValueMember(_ modelValue: ModelValue, _ set: Value) throws -> String {
  "Attempted to check if the typed model value \(prettyPrint(try formatValue(.object(modelValue)))) is an element of\n\(prettyPrint(try formatValue(set)))"
}

func isModelValueMember(_ modelValue: ModelValue, _ set: Value) throws -> Bool {
  if modelValue.type != nil {
    throw try createAttemptError { try describeTypedModelValueMember(modelValue, set) }
  }
  return false
}
