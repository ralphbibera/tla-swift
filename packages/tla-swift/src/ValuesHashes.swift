/// tla-ts src/values.ts, lines 9708 to 10129 and 10477 to 10499, without the pages of JavaScript programs.
import Foundation

// Leaf lock guarding TlaString hash and fingerprint caches when isEngineMultiThreaded() is true.
private let stringCacheLock = NSLock()

@inline(__always) func finalizeHash(_ hash: Int32) -> Int32 {
  let first = imul(hash ^ shiftUnsigned(hash, 16), hex(0x85eb_ca6b))
  let second = imul(first ^ shiftUnsigned(first, 13), hex(0xc2b2_ae35))
  return second ^ shiftUnsigned(second, 16)
}

func combineHash(_ hash: Int32, _ value: Int32) -> Int32 { imul(hash ^ value, 0x0100_0193) }

func hashString(_ value: TlaString) -> Int32 {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { stringCacheLock.lock() }
  defer { if shouldLock { stringCacheLock.unlock() } }
  if value.hasHash { return value.hash }
  var hash = hashSeed
  for unit in value.units { hash = imul(hash ^ Int32(unit), 0x0100_0193) }
  value.hash = finalizeHash(hash)
  value.hasHash = true
  return value.hash
}

@inline(__always) func getElementContribution(_ elementHash: Int32) -> Int32 {
  finalizeHash(elementHash &+ hex(0x9e37_79b9))
}

@inline(__always) func getEntryContribution(_ keyHash: Int32, _ valueHash: Int32) -> Int32 {
  finalizeHash(imul(keyHash, 0x27d4_eb2d) &+ valueHash)
}

func isUnfingerprintableHash(_ hash: Int32) -> Bool { hash == unfingerprintableHash }

/// `value` is a SetValue or a FunctionValue.
func computeValueHash(_ value: ObjectValue) throws -> Int32 {
  if value.kind == .set {
    let elements = value.asSet.elements
    var hash = setHashSeed
    for index in 0..<elements.length {
      let elementHash = try getValueHash(elements[index])
      if elementHash == unfingerprintableHash { return unfingerprintableHash }
      hash = hash &+ getElementContribution(elementHash)
    }
    return hash
  }
  let value = value.asFunction
  var hash = functionHashSeed
  if (value.flags & valueTextUnits) != 0 {
    let units = unsafeDowncast(value, to: TextUnits.self).text.units
    let tableLimit = min(units.count, tupleKeyLimit)
    for index in 0..<tableLimit {
      hash = hash &+ finalizeHash(tupleKeyHashMuls[index] &+ getNumberHash(Int(units[index])))
    }
    for index in tableLimit..<units.count {
      hash =
        hash
        &+ getEntryContribution(
          finalizeHash(toInt32(index + 1) ^ 0x5bd1_e995), getNumberHash(Int(units[index])))
    }
    return hash
  }
  let shape = value.shape
  let domain = value.domain
  let range = value.range
  let length = domain.length
  if shape > 0 || (value.functionClass == .tuple && length <= tupleKeyLimit) {
    let keyHashMuls = shape > 0 ? shapeKeyHashMuls[shape] : tupleKeyHashMuls
    for index in 0..<length {
      let itemHash = try getValueHash(range[index])
      if itemHash == unfingerprintableHash { return unfingerprintableHash }
      hash = hash &+ finalizeHash(keyHashMuls[index] &+ itemHash)
    }
  } else {
    for index in 0..<length {
      let keyHash = try getValueHash(domain[index])
      if keyHash == unfingerprintableHash { return unfingerprintableHash }
      let itemHash = try getValueHash(range[index])
      if itemHash == unfingerprintableHash { return unfingerprintableHash }
      hash = hash &+ getEntryContribution(keyHash, itemHash)
    }
  }
  return hash
}

func createIntervalPrefix(_ getContribution: (Int32) -> Int32) -> [Int32] {
  var prefix = [Int32](repeating: 0, count: intervalPrefixSize)
  var sum: Int32 = 0
  for index in 0..<intervalPrefixSize - 1 {
    sum = sum &+ getContribution(Int32(index))
    prefix[index + 1] = sum
  }
  return prefix
}

let intervalHashPrefix = createIntervalPrefix {
  getElementContribution(finalizeHash($0 ^ 0x5bd1_e995))
}

func getIntervalHash(_ value: IntervalValue) throws -> Int32 {
  let end = value.low + (try getIntervalSize(value.low, value.high))
  if value.low >= 0 && end < intervalPrefixSize {
    return setHashSeed &+ intervalHashPrefix[end] &- intervalHashPrefix[value.low]
  }
  var hash = setHashSeed
  var element = value.low
  while element < end {
    hash = hash &+ getElementContribution(getNumberHash(element))
    element += 1
  }
  return hash
}

func createUnfingerprintableError(_ value: Value) throws -> TlaEvaluationError {
  TlaEvaluationError(
    "TLC has found a state in which the value of a variable contains \(prettyPrint(try formatValue(value)))"
  )
}

func fingerprintValue(_ value: Value) throws {
  guard case .object(let object) = value, object.kind != .modelValue, object.kind != .interval
  else { return }
  try callTracedMethod(value) {
    if object.kind == .infiniteSet || object.kind == .sequenceSet {
      throw try createUnfingerprintableError(value)
    }
    if object.kind == .set {
      if isEngineMultiThreaded() && object === emptySet { return }
      object.flags |= valueNormalized
    }
    if object.kind == .set || object.kind == .function {
      let hash = object.kind == .set ? object.asSet.hash : object.asFunction.hash
      if hash != 0 && hash != unfingerprintableHash { return }
    }
    if object.kind == .set {
      for item in object.asSet.elements { try fingerprintValue(item) }
      return
    }
    if isSetValue(value) {
      let set = try isEnumerable(value) ? convertAndCacheSet(value) : toFiniteSet(value)
      try normalizeCachedSet(value)
      try fingerprintValue(.object(set))
      return
    }
    let functionValue = try toFiniteFunction(value)
    if functionValue !== object {
      try fingerprintValue(.object(functionValue))
      return
    }
    try normalizeUnsortedFunction(functionValue)
    var index = 0
    while index < functionValue.domain.length {
      try fingerprintValue(functionValue.domain[index])
      try fingerprintValue(functionValue.range[index])
      index += 1
    }
  }
}

func getFingerprintError(_ value: Value) throws -> TlaEvaluationError? {
  if !value.isObject || value.kind == .modelValue { return nil }
  do {
    if try getValueHash(value) == unfingerprintableHash { try fingerprintValue(value) }
    return nil
  } catch let error as TlaEvaluationError {
    return error
  }
}

func getFingerprintFailure<Input>(_ fingerprint: (Input) throws -> Void, _ input: Input) throws
  -> (error: TlaEvaluationError, receivers: ValueArray)?
{
  let outerSets = setTrace.sets
  let receivers = ValueArray()
  setTrace.sets = receivers
  defer { setTrace.sets = outerSets }
  do {
    try fingerprint(input)
    return nil
  } catch let error as TlaEvaluationError {
    return (error, receivers)
  }
}

let byteHashes = (0..<256).map { finalizeHash(Int32($0) ^ 0x5bd1_e995) }

@inline(__always) func getNumberHash(_ value: Int) -> Int32 {
  if value >= 0 && value < 256 { return byteHashes[value] }
  let low = toInt32(value)
  if Int(low) == value { return finalizeHash(low ^ 0x5bd1_e995) }
  return finalizeHash(low ^ 0x5bd1_e995 ^ finalizeHash(toInt32(value >> 32) ^ 0x1b87_3593))
}

let tupleKeyHashes = (0..<tupleKeyLimit).map { finalizeHash(Int32($0 + 1) ^ 0x5bd1_e995) }
let tupleKeyHashMuls = tupleKeyHashes.map { imul($0, 0x27d4_eb2d) }

func hasEnumerableParameters(_ value: LazyFunctionValue) throws -> Bool {
  guard let domains = getLazyParameterDomains(value) else { return try isEnumerable(value.domain) }
  for index in 0..<domains.length {
    if try !isEnumerable(domains[index]) { return false }
  }
  return true
}

func getValueHash(_ value: Value) throws -> Int32 {
  switch value {
  case .number(let value): return getNumberHash(value)
  case .boolean(let value): return value ? 0x2b7e_1516 : 0x28ae_d2a6
  case .string(let value): return hashString(value)
  case .object(let object):
    if object.kind == .set {
      let set = object.asSet
      if isEngineMultiThreaded() && set === emptySet { return setHashSeed }
      // TLC sorts a set in place as it fingerprints it, also a union that inherited its hash, so every lookup marks it.
      set.flags |= valueNormalized
      if set.hash == 0 {
        if (set.flags & valueUnsorted) != 0 { return unfingerprintableHash }
        set.hash = try computeValueHash(set)
        if set.hash != unfingerprintableHash { set.flags |= valueSelfCompared }
      }
      return set.hash
    }
    if object.kind == .function {
      let function = object.asFunction
      if function.hash == 0 {
        if (function.flags & valueUnsorted) != 0 { return unfingerprintableHash }
        function.hash = try computeValueHash(function)
        if function.hash != unfingerprintableHash { function.flags |= valueSelfCompared }
      }
      return function.hash
    }
    if object.kind == .modelValue { return object.asModelValue.hash }
    if object.kind == .lazyFunction {
      return try hasEnumerableParameters(object.asLazyFunction)
        ? getValueHash(.object(toFiniteFunction(value))) : unfingerprintableHash
    }
    if object.kind == .interval { return try getIntervalHash(object.asInterval) }
    if try !isEnumerable(value) { return unfingerprintableHash }
    if let charges = getSetCharges(value) { charges.hasHashedSet = true }
    return try getValueHash(.object(convertAndCacheSet(value)))
  }
}

// TLC's SubsetValue#elementsNormalized enumerates SUBSET f of an empty function without converting f to a set.
func hasEmptyFunctionBase(_ value: SubsetValue) throws -> Bool {
  guard case .object(let base) = value.base else { return false }
  if base.kind == .function { return base.asFunction.domain.length == 0 }
  return try base.kind == .lazyFunction && getEmptiness(base.asLazyFunction.domain) == true
}

@inline(__always) func finalizeFingerprint(_ hash: Int32) -> Int32 {
  let first = imul(hash ^ shiftUnsigned(hash, 15), 0x2c1b_3c6d)
  let second = imul(first ^ shiftUnsigned(first, 12), 0x297a_2d39)
  return second ^ shiftUnsigned(second, 15)
}

let byteFingerprints = (0..<256).map { finalizeFingerprint(Int32($0) ^ 0x68e3_1da4) }
let tupleKeyFingerprints = (0..<tupleKeyLimit).map {
  finalizeFingerprint(Int32($0 + 1) ^ 0x68e3_1da4)
}
let tupleKeyFingerprintMuls = tupleKeyFingerprints.map { imul($0, 0x1656_67b1) }

func fingerprintString(_ value: TlaString) -> Int32 {
  let shouldLock = isEngineMultiThreaded()
  if shouldLock { stringCacheLock.lock() }
  defer { if shouldLock { stringCacheLock.unlock() } }
  if value.hasFingerprint { return value.fingerprint }
  var hash = hex(0x9747_b28c)
  for unit in value.units { hash = imul(hash ^ Int32(unit), 0x5bd1_e995) }
  value.fingerprint = finalizeFingerprint(hash)
  value.hasFingerprint = true
  return value.fingerprint
}

func getElementFingerprint(_ element: Value) throws -> Int32 {
  finalizeFingerprint(try getValueFingerprint(element) &+ 0x7f4a_7c15)
}

@inline(__always)
func getEntryFingerprintOf(_ keyFingerprint: Int32, _ valueFingerprint: Int32) -> Int32 {
  finalizeFingerprint(imul(keyFingerprint, 0x1656_67b1) &+ valueFingerprint)
}

func getEntryFingerprint(_ key: Value, _ value: Value) throws -> Int32 {
  getEntryFingerprintOf(try getValueFingerprint(key), try getValueFingerprint(value))
}

/// The fingerprint of a number, which tla-ts writes out where it needs it.
@inline(__always) private func getNumberFingerprint(_ value: Int) -> Int32 {
  if value >= 0 && value < 256 { return byteFingerprints[value] }
  let low = toInt32(value)
  if Int(low) == value { return finalizeFingerprint(low ^ 0x68e3_1da4) }
  return finalizeFingerprint(
    low ^ 0x68e3_1da4 ^ finalizeFingerprint(toInt32(value >> 32) ^ 0x2545_f491))
}

/// `value` is a SetValue or a FunctionValue.
func computeValueFingerprint(_ value: ObjectValue) throws -> Int32 {
  if value.kind == .set {
    let elements = value.asSet.elements
    var fingerprint = setFingerprintSeed
    for index in 0..<elements.length {
      fingerprint = fingerprint &+ (try getElementFingerprint(elements[index]))
    }
    return fingerprint
  }
  let value = value.asFunction
  var fingerprint = functionFingerprintSeed
  if (value.flags & valueTextUnits) != 0 {
    let units = unsafeDowncast(value, to: TextUnits.self).text.units
    let tableLimit = min(units.count, tupleKeyLimit)
    for index in 0..<tableLimit {
      let charFingerprint = getNumberFingerprint(Int(units[index]))
      fingerprint =
        fingerprint &+ finalizeFingerprint(tupleKeyFingerprintMuls[index] &+ charFingerprint)
    }
    for index in tableLimit..<units.count {
      let charFingerprint = getNumberFingerprint(Int(units[index]))
      fingerprint =
        fingerprint
        &+ getEntryFingerprintOf(
          finalizeFingerprint(toInt32(index + 1) ^ 0x68e3_1da4), charFingerprint)
    }
    return fingerprint
  }
  let shape = value.shape
  let domain = value.domain
  let range = value.range
  let length = domain.length
  if shape > 0 || (value.functionClass == .tuple && length <= tupleKeyLimit) {
    let keyFingerprintMuls = shape > 0 ? shapeKeyFingerprintMuls[shape] : tupleKeyFingerprintMuls
    for index in 0..<length {
      fingerprint =
        fingerprint
        &+ finalizeFingerprint(keyFingerprintMuls[index] &+ (try getValueFingerprint(range[index])))
    }
  } else {
    for index in 0..<length {
      fingerprint = fingerprint &+ (try getEntryFingerprint(domain[index], range[index]))
    }
  }
  return fingerprint
}

let intervalFingerprintPrefix = createIntervalPrefix {
  finalizeFingerprint(finalizeFingerprint($0 ^ 0x68e3_1da4) &+ 0x7f4a_7c15)
}

func getIntervalFingerprint(_ value: IntervalValue) throws -> Int32 {
  let end = value.low + (try getIntervalSize(value.low, value.high))
  if value.low >= 0 && end < intervalPrefixSize {
    return setFingerprintSeed &+ intervalFingerprintPrefix[end]
      &- intervalFingerprintPrefix[value.low]
  }
  var fingerprint = setFingerprintSeed
  var element = value.low
  while element < end {
    fingerprint = fingerprint &+ (try getElementFingerprint(.number(element)))
    element += 1
  }
  return fingerprint
}

func getValueFingerprint(_ value: Value) throws -> Int32 {
  switch value {
  case .number(let value): return getNumberFingerprint(value)
  case .boolean(let value): return value ? 0x3b9a_ca07 : 0x1f12_3bb5
  case .string(let value): return fingerprintString(value)
  case .object(let object):
    if object.kind == .set {
      let set = object.asSet
      if isEngineMultiThreaded() && set === emptySet { return setFingerprintSeed }
      if set.fingerprint == 0 { set.fingerprint = try computeValueFingerprint(set) }
      return set.fingerprint
    }
    if object.kind == .function {
      let function = object.asFunction
      if function.fingerprint == 0 { function.fingerprint = try computeValueFingerprint(function) }
      return function.fingerprint
    }
    if object.kind == .modelValue { return object.asModelValue.fingerprint }
    if object.kind == .lazyFunction {
      return try getValueFingerprint(.object(toFiniteFunction(value)))
    }
    if object.kind == .interval { return try getIntervalFingerprint(object.asInterval) }
    return try isEnumerable(value)
      ? getValueFingerprint(.object(toFiniteSet(value)))
      : fingerprintString(TlaString.get(getValueKey(value)))
  }
}

/// JSON.stringify of a string.
private func quoteJson(_ text: TlaString) -> String {
  var quoted = "\""
  for (index, unit) in text.units.enumerated() {
    switch unit {
    case 0x22: quoted += "\\\""
    case 0x5c: quoted += "\\\\"
    case 0x08: quoted += "\\b"
    case 0x09: quoted += "\\t"
    case 0x0a: quoted += "\\n"
    case 0x0c: quoted += "\\f"
    case 0x0d: quoted += "\\r"
    case 0..<0x20, 0xd800...0xdfff:
      let isPair =
        unit >= 0xdc00
        ? index > 0 && (0xd800..<0xdc00).contains(text.units[index - 1])
        : unit >= 0xd800 && index + 1 < text.length
          && (0xdc00..<0xe000).contains(text.units[index + 1])
      if !isPair {
        let digits = String(unit, radix: 16)
        quoted += "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
      } else if unit < 0xdc00 {
        quoted += String(decoding: [unit, text.units[index + 1]], as: UTF16.self)
      }
    default: quoted.unicodeScalars.append(Unicode.Scalar(unit)!)
    }
  }
  return quoted + "\""
}

func getValueKey(_ value: Value) throws -> String {
  switch value {
  case .boolean(let value): return value ? "T" : "F"
  case .number(let value): return String(value)
  case .string(let value): return quoteJson(value)
  case .object(let value): return try computeValueKey(value)
  }
}

func computeValueKey(_ object: ObjectValue) throws -> String {
  let value = Value.object(object)
  if object.kind == .modelValue { return "@\(object.asModelValue.name.text)" }
  if object.kind == .infiniteSet { return "<\(object.asInfiniteSet.name.rawValue)>" }
  if object.kind == .sequenceSet { return "<Seq \(try getValueKey(object.asSequenceSet.base))>" }
  if try object.kind == .filteredSet && !isEnumerable(value) {
    throw TlaEvaluationError(
      "Attempted to compare the non-enumerable set \(try formatValue(value)) with another value")
  }
  if isSetValue(value) {
    if try !isEnumerable(value) { return "<\(object.kind.name) \(try formatValue(value))>" }
    return "{\(try toFiniteSet(value).elements.items.map(getValueKey).joined(separator: ","))}"
  }
  let functionValue = try toFiniteFunction(value)
  let entries = try (0..<functionValue.domain.length).map {
    "\(try getValueKey(functionValue.domain[$0])):\(try getValueKey(functionValue.range[$0]))"
  }
  return "(\(entries.joined(separator: ",")))"
}
