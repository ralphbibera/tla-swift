/// tla-ts src/values.ts, lines 2117 to 2449, without getHeldValues and hasShapedNames.

func hasTypedModelValues() -> Bool { isTypedModelValueCreated }

func createModelValue(_ name: String) throws -> ModelValue {
  if let known = modelValues[name] { return known }
  if modelValues.count == MAXIMUM_MODEL_VALUES {
    throw TlaFeatureUnsupportedError(
      "TLC supports at most \(MAXIMUM_MODEL_VALUES) model values, but model value \(name) exceeds this limit."
    )
  }
  let text = TlaString.get(name)
  let type = text.length > 2 && text.units[1] == 0x5f ? text.units[0] : nil
  if type != nil { isTypedModelValueCreated = true }
  let value = ModelValue(
    name: text, type: type, rank: getStringRank(text),
    hash: finalizeHash(combineHash(hashString(text), 0x6d)),
    fingerprint: finalizeFingerprint(fingerprintString(text) ^ 0x3c))
  modelValues[name] = value
  modelValueOrder.append(value)
  return value
}

func getModelValues() -> [ModelValue] { modelValueOrder }

func createSortedSet(_ elements: ValueArray) -> SetValue { SetValue(elements) }

func createNormalizedSet(_ elements: ValueArray) -> SetValue {
  let set = createSortedSet(elements)
  set.flags = VALUE_NORMALIZED
  return set
}

func createSortedFunction(_ domain: ValueArray, _ range: ValueArray) -> FunctionValue {
  FunctionValue(domain, range)
}

private final class ShapeTrieNode {
  var shape = 0
  var firstKey: TlaString?
  var firstChild: ShapeTrieNode?
  var next: [TlaString: ShapeTrieNode] = [:]
}

nonisolated(unsafe) var shapeNames: [[TlaString]] = [[]]
nonisolated(unsafe) var shapeKeyHashes: [[Int32]] = [[]]
nonisolated(unsafe) var shapeKeyHashMuls: [[Int32]] = [[]]
nonisolated(unsafe) var shapeKeyFingerprints: [[Int32]] = [[]]
nonisolated(unsafe) var shapeKeyFingerprintMuls: [[Int32]] = [[]]
nonisolated(unsafe) private let shapeTrieRoot = ShapeTrieNode()
nonisolated(unsafe) private var fieldSlots: [TlaString: [Int]] = [:]

func getRecordShape(_ names: ValueArray) -> Int {
  let length = names.length
  var node = shapeTrieRoot
  var index = 0
  while index < length {
    guard case .string(let field) = names[index] else { return 0 }
    if field === node.firstKey {
      node = node.firstChild!
    } else {
      guard let next = node.next[field] else { break }
      node = next
    }
    index += 1
  }
  if index == length && node.shape > 0 { return node.shape }
  var fields: [TlaString] = []
  for slot in 0..<length {
    guard case .string(let field) = names[slot] else { return 0 }
    fields.append(field)
  }
  if length > 1 && Set(fields).count != length { return 0 }
  while index < length {
    let field = fields[index]
    let child = ShapeTrieNode()
    if node.firstKey == nil {
      node.firstKey = field
      node.firstChild = child
    } else {
      node.next[field] = child
    }
    node = child
    index += 1
  }
  let hashes = fields.map(hashString)
  let fingerprints = fields.map(fingerprintString)
  let shape = shapeNames.count
  shapeNames.append(fields)
  shapeKeyHashes.append(hashes)
  shapeKeyHashMuls.append(hashes.map { imul($0, hex(0x27d4_eb2d)) })
  shapeKeyFingerprints.append(fingerprints)
  shapeKeyFingerprintMuls.append(fingerprints.map { imul($0, hex(0x1656_67b1)) })
  node.shape = shape
  for field in fieldSlots.keys {
    fieldSlots[field]!.append(fields.firstIndex { $0 === field } ?? -1)
  }
  return shape
}

func getShape(_ value: FunctionValue) -> Int {
  if value.shape > 0 || value.functionClass != .record { return value.shape }
  value.shape = getRecordShape(value.domain)
  return value.shape
}

/// The slot of the field in each shape, or -1. tla-ts returns an array that grows with later shapes; read it again instead of keeping it.
func getFieldSlots(_ field: TlaString) -> [Int] {
  if let known = fieldSlots[field] { return known }
  let slots = shapeNames.map { fields in fields.firstIndex { $0 === field } ?? -1 }
  fieldSlots[field] = slots
  return slots
}

@discardableResult
func setFunctionClass(_ functionValue: FunctionValue, _ functionClass: FunctionClass?)
  -> FunctionValue
{
  if functionClass != nil { functionValue.functionClass = functionClass }
  return functionValue
}

func getFunctionClass(_ value: Value) -> FunctionClass? {
  guard case .object(let value) = value else { return nil }
  return value.kind == .lazyFunction
    ? .lambda : value.kind == .function ? value.asFunction.functionClass : nil
}

func isObservedLambda(_ value: Value) -> Bool {
  guard case .object(let value) = value, value.kind == .lazyFunction else { return false }
  return value.asLazyFunction.isApplicationObserved && value.asLazyFunction.enumerated == nil
}

// TLC's TupleValue converts the other side with toTuple, which applies a lazy function again on every comparison and collects a domain other than an interval under -maxSetSize.
func isTupleAgainstConvertedLambda(_ left: FunctionValue, _ right: Value) -> Bool {
  guard left.functionClass == .tuple else { return false }
  if isObservedLambda(right) { return true }
  guard case .object(let right) = right, right.kind == .lazyFunction else { return false }
  return right.asLazyFunction.enumerated == nil && right.asLazyFunction.domain.kind != .interval
    && isStreamedPastBound(right.asLazyFunction.domain)
}

func isCachedSet(_ value: ObjectValue) -> Bool { isLazySet(value) && value.asLazySet.isCached }

func getValueFlags() -> Int {
  (hasStreamedSet ? STREAMED_SET_MADE : 0)
    | (isTypedModelValueCreated ? TYPED_MODEL_VALUE_MADE : 0)
}

func raiseValueFlags(_ flags: Int) {
  hasStreamedSet = hasStreamedSet || (flags & STREAMED_SET_MADE) != 0
  isTypedModelValueCreated = isTypedModelValueCreated || (flags & TYPED_MODEL_VALUE_MADE) != 0
}

func getModelValueCount() -> Int { modelValues.count }

func markStreamedSet<Streamed: ConvertibleSetValue>(_ value: Streamed) -> Streamed {
  hasStreamedSet = true
  return value
}

/// STREAMING_KINDS
private func isStreamingKind(_ kind: ValueKind) -> Bool {
  switch kind {
  case .union, .setOperation, .filteredSet, .productSet, .recordSet, .functionSet: return true
  default: return false
  }
}

func isCacheableSet(_ value: Value) -> Bool {
  guard hasStreamedSet, case .object(let value) = value else { return false }
  return isLazySet(value) && isStreamingKind(value.kind)
}

// TLC's convertAndCache keeps the set a lazy set converts to once it has converted it, so a caller marks a set only after converting it.
func cacheSet(_ value: Value) {
  if isCacheableSet(value) { value.object!.asLazySet.isCached = true }
}

/// DEEPLY_NORMALIZED_KINDS
func isDeeplyNormalizedSet(_ value: Value) -> Bool {
  switch value.kind {
  case .union, .setOperation, .productSet, .recordSet, .functionSet, .subset, .kSubset: return true
  default: return false
  }
}

// TLC's convertAndCache deep-normalizes the set it keeps, which sorts the functions and records inside it in place.
func normalizeCachedSet(_ value: Value) throws {
  if isDeeplyNormalizedSet(value), let enumerated = value.object!.asLazySet.enumerated,
    (enumerated.flags & VALUE_ENUMERATED_WITHIN) == 0
  {
    try normalizeDeeply(.object(enumerated))
  }
}
