/// tla-ts src/values.ts, lines 9343 to 9706.

func updateFunctionAt(
  _ functionValue: Value, _ path: ValueArray, _ depth: Int,
  _ getNewValue: (Value) throws -> Value, _ scans: ExceptScans?
) throws -> Value {
  if depth == path.length { return try getNewValue(functionValue) }
  if case .object(let object) = functionValue, object.kind == .lazyFunction,
    object.asLazyFunction.enumerated == nil
  {
    let lazy = object.asLazyFunction
    guard let selected = try selectPath(functionValue, path, depth) else { return functionValue }
    return .object(try copyLazyFunction(lazy, path, depth, try getNewValue(selected)))
  }
  let finite = try getExceptTarget(functionValue)
  let key = path[depth]
  let position = try findExceptPosition(finite, key)
  if position == -1 { return .object(finite) }
  if scans != nil && finite.functionClass == nil && !isIntervalDomain(finite.domain)
    && holdsRecord(key)
  {
    scans!.scans.append(ExceptScan(functionValue: finite, key: key))
  }
  return .object(
    try setFunctionValue(
      finite, position,
      try updateFunctionAt(finite.range[position], path, depth + 1, getNewValue, scans)))
}

// TLC's FcnRcdValue#takeExcept finds each key again, after the new value, with the key as the receiver of equals.
func scanKeysLikeTakeExcept(_ scan: ExceptScan) throws {
  let key = scan.key
  let keys = getWrittenKeys(scan.functionValue)
  for index in 0..<keys.length {
    let domainKey = keys[index]
    if try callTracedMethod(key, { try equalsLikeTlc(key, domainKey) }) { return }
  }
}

func updateFunction(
  _ functionValue: Value, _ path: ValueArray, _ depth: Int,
  _ getNewValue: (Value) throws -> Value
) throws -> Value {
  if depth == path.length - 1 {
    let key = path[depth]
    if !key.isObject {
      if case .object(let object) = functionValue, object.kind == .function {
        let function = object.asFunction
        let position = try findExceptPosition(function, key)
        if position == -1 { return functionValue }
        return .object(
          try setFunctionValue(function, position, try getNewValue(function.range[position])))
      }
      return try updateFunctionAt(functionValue, path, depth, getNewValue, nil)
    }
  }
  var isRecordKeyed = false
  var index = depth
  while index < path.length && !isRecordKeyed {
    if path[index].isObject { isRecordKeyed = holdsRecord(path[index]) }
    index += 1
  }
  if !isRecordKeyed {
    return try updateFunctionAt(functionValue, path, depth, getNewValue, nil)
  }
  let scans = ExceptScans()
  var isFound = false
  let updated = try updateFunctionAt(
    functionValue, path, depth,
    { previous in
      isFound = true
      return try getNewValue(previous)
    }, scans)
  if isFound {
    for index in 0..<scans.scans.count { try scanKeysLikeTakeExcept(scans.scans[index]) }
  }
  return updated
}

// TLC's takeExcept builds a new value at each level of a path it finds, so none of them keeps the source or cost model of the value it updates.
func copyExceptPath(_ value: Value, _ path: ValueArray, _ depth: Int) throws -> Value {
  if depth == path.length { return value }
  guard case .object(let object) = value, object.kind == .function else { return value }
  let function = object.asFunction
  let position = try findExceptPosition(function, path[depth])
  return .object(
    try copyFunctionValue(
      function, position, try copyExceptPath(function.range[position], path, depth + 1)))
}

// TLC fingerprints a value only with its state, so EXCEPT hashes what it stores as getValueHash does, but gives up where that would convert a lazy value or sort a set.
func getReadyHash(_ value: Value) throws -> Int32 {
  guard case .object(let object) = value, object.kind != .modelValue else {
    return try getValueHash(value)
  }
  if object.kind == .lazyFunction {
    let lazy = object.asLazyFunction
    guard let enumerated = lazy.enumerated else { return unreadyHash }
    return try getReadyHash(.object(enumerated))
  }
  if object.kind == .set {
    let set = object.asSet
    if !isNormalizedSet(set) { return unreadyHash }
    if set.hash != 0 { return set.hash }
    let elements = set.elements
    var hash = setHashSeed
    for index in 0..<elements.length {
      let elementHash = try getReadyHash(elements[index])
      if elementHash == unreadyHash || elementHash == unfingerprintableHash {
        return elementHash
      }
      hash = hash &+ getElementContribution(elementHash)
    }
    set.hash = hash
    return hash
  }
  if object.kind != .function || (object.flags & valueUnsorted) != 0 { return unreadyHash }
  let function = object.asFunction
  if function.hash != 0 { return function.hash }
  if function.writtenKeys != nil { return unreadyHash }
  var hash = functionHashSeed
  let shape = function.shape
  let domain = function.domain
  let range = function.range
  let length = domain.length
  if shape > 0 {
    let keyHashes = shapeKeyHashes[shape]
    for index in 0..<length {
      let itemHash = try getReadyHash(range[index])
      if itemHash == unreadyHash || itemHash == unfingerprintableHash { return itemHash }
      hash = hash &+ getEntryContribution(keyHashes[index], itemHash)
    }
  } else if function.functionClass == .tuple && length <= tupleKeyLimit {
    for index in 0..<length {
      let itemHash = try getReadyHash(range[index])
      if itemHash == unreadyHash || itemHash == unfingerprintableHash { return itemHash }
      hash = hash &+ getEntryContribution(tupleKeyHashes[index], itemHash)
    }
  } else {
    for index in 0..<length {
      let keyHash = try getReadyHash(domain[index])
      if keyHash == unreadyHash || keyHash == unfingerprintableHash { return keyHash }
      let itemHash = try getReadyHash(range[index])
      if itemHash == unreadyHash || itemHash == unfingerprintableHash { return itemHash }
      hash = hash &+ getEntryContribution(keyHash, itemHash)
    }
  }
  function.hash = hash
  return hash
}

func createChangedFunction(_ source: FunctionValue, _ range: ValueArray) throws -> FunctionValue {
  let changed = createSortedFunction(source.domain, range)
  setFunctionClass(changed, source.functionClass)
  let shape = source.shape
  changed.shape = shape
  var isInnerHashed = source.hash != 0 && source.hash != unfingerprintableHash
  if !isInnerHashed { return changed }
  var hash = source.hash
  let keyHashes = shape > 0 ? shapeKeyHashes[shape] : nil
  let isSmallTuple =
    keyHashes == nil && source.functionClass == .tuple && range.length <= tupleKeyLimit
  var index = 0
  while index < range.length && isInnerHashed {
    let previous = source.range[index]
    let next = range[index]
    if next === previous {
      index += 1
      continue
    }
    let nextHash = try getReadyHash(next)
    if nextHash == unreadyHash || nextHash == unfingerprintableHash {
      isInnerHashed = false
      break
    }
    let keyHash: Int32
    if let keyHashes = keyHashes {
      keyHash = keyHashes[index]
    } else if isSmallTuple {
      keyHash = tupleKeyHashes[index]
    } else {
      keyHash = try getValueHash(source.domain[index])
    }
    hash =
      hash &- getEntryContribution(keyHash, try getValueHash(previous))
      &+ getEntryContribution(keyHash, nextHash)
    index += 1
  }
  if isInnerHashed { changed.hash = hash }
  return changed
}

func setFunctionValue(_ finite: FunctionValue, _ position: Int, _ next: Value) throws
  -> FunctionValue
{
  if finite.range[position] === next && finite.writtenKeys == nil { return finite }
  return try copyFunctionValue(finite, position, next)
}

func copyFunctionValue(_ finite: FunctionValue, _ position: Int, _ next: Value) throws
  -> FunctionValue
{
  let previous = finite.range[position]
  let range = finite.range.slice()
  range[position] = next
  if (finite.flags & valueUnsorted) != 0 {
    return createUnsortedFunction(finite.domain.slice(), range)
  }
  let updated = createSortedFunction(finite.domain, range)
  setFunctionClass(updated, finite.functionClass)
  updated.writtenKeys = finite.writtenKeys
  if finite.functionClass == .record && isSortedRecord(finite) {
    updated.flags |= valueNormalized
  }
  let shape = finite.shape > 0 ? finite.shape : getShape(finite)
  updated.shape = shape
  let isInnerHashed = finite.hash != 0 && finite.hash != unfingerprintableHash
  if !isInnerHashed && finite.fingerprint == 0 { return updated }
  if previous === next {
    updated.hash = finite.hash
    updated.fingerprint = finite.fingerprint
    return updated
  }
  let nextHash = try getReadyHash(next)
  if nextHash == unreadyHash || nextHash == unfingerprintableHash { return updated }
  let isSmallTuple =
    shape == 0 && finite.functionClass == .tuple && position < tupleKeyLimit
  if isInnerHashed {
    let keyHash: Int32
    if shape > 0 {
      keyHash = shapeKeyHashes[shape][position]
    } else if isSmallTuple {
      keyHash = tupleKeyHashes[position]
    } else {
      keyHash = try getValueHash(finite.domain[position])
    }
    updated.hash =
      finite.hash &- getEntryContribution(keyHash, try getValueHash(previous))
      &+ getEntryContribution(keyHash, nextHash)
  }
  if finite.fingerprint != 0 {
    let keyFingerprint: Int32
    if shape > 0 {
      keyFingerprint = shapeKeyFingerprints[shape][position]
    } else if isSmallTuple {
      keyFingerprint = tupleKeyFingerprints[position]
    } else {
      keyFingerprint = try getValueFingerprint(finite.domain[position])
    }
    updated.fingerprint =
      finite.fingerprint
      &- getEntryFingerprintOf(keyFingerprint, try getValueFingerprint(previous))
      &+ getEntryFingerprintOf(keyFingerprint, try getValueFingerprint(next))
  }
  return updated
}
