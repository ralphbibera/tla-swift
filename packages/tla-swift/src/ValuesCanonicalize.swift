/// tla-ts src/values.ts, lines 2779 to 3039, without the pages of JavaScript programs.

func createSameValueCheck(_ isClassSensitive: Bool) -> (Value, Value) throws -> Bool {
  func areSameValues(_ left: ValueArray, _ right: ValueArray) throws -> Bool {
    if left === right { return true }
    let length = left.length
    if length != right.length { return false }
    for index in 0..<length {
      let leftItem = left[index]
      let rightItem = right[index]
      if leftItem === rightItem { continue }
      if !leftItem.isObject || !rightItem.isObject { return false }
      if try !isSame(leftItem, rightItem) { return false }
    }
    return true
  }
  func isSame(_ left: Value, _ right: Value) throws -> Bool {
    if left === right { return true }
    guard case .object(let leftObject) = left, case .object(let rightObject) = right else {
      return false
    }
    if leftObject.kind == .function && rightObject.kind == .function {
      let left = leftObject.asFunction
      let right = rightObject.asFunction
      let bothFlags = left.flags & right.flags
      if (bothFlags & valueTextUnits) != 0 {
        return unsafeDowncast(left, to: TextUnits.self).text
          === unsafeDowncast(right, to: TextUnits.self).text
      }
      if ((left.flags | right.flags) & valueTextUnits) != 0 && left.functionClass == .tuple
        && right.functionClass == .tuple
      {
        let leftLen =
          (left.flags & valueTextUnits) != 0
          ? unsafeDowncast(left, to: TextUnits.self).length : left.domain.length
        let rightLen =
          (right.flags & valueTextUnits) != 0
          ? unsafeDowncast(right, to: TextUnits.self).length : right.domain.length
        if leftLen != rightLen { return false }
      }
      if left.hash != 0 && right.hash != 0 && left.hash != right.hash { return false }
      if left.fingerprint != 0 && right.fingerprint != 0 && left.fingerprint != right.fingerprint {
        return false
      }
      if left.shape > 0 && right.shape > 0 {
        if left.shape != right.shape { return false }
        if isClassSensitive && left.functionClass != right.functionClass { return false }
        return try areSameValues(left.range, right.range)
      }
      if isClassSensitive {
        if left.functionClass != right.functionClass { return false }
        if left.domain !== right.domain
          && isIntervalDomain(left.domain) != isIntervalDomain(right.domain)
        {
          return false
        }
      }
      if try !areSameValues(left.domain, right.domain) { return false }
      return try areSameValues(left.range, right.range)
    }
    if leftObject.kind == .set && rightObject.kind == .set {
      let left = leftObject.asSet
      let right = rightObject.asSet
      if left.hash != 0 && right.hash != 0 && left.hash != right.hash { return false }
      if left.fingerprint != 0 && right.fingerprint != 0 && left.fingerprint != right.fingerprint {
        return false
      }
      return try areSameValues(left.elements, right.elements)
    }
    if leftObject.kind == .interval && rightObject.kind == .interval {
      let left = leftObject.asInterval
      let right = rightObject.asInterval
      return left.low > left.high
        ? right.low > right.high : left.low == right.low && left.high == right.high
    }
    if leftObject.kind == .lazyFunction, let enumerated = leftObject.asLazyFunction.enumerated {
      return try isSame(.object(enumerated), right)
    }
    if rightObject.kind == .lazyFunction, let enumerated = rightObject.asLazyFunction.enumerated {
      return try isSame(left, .object(enumerated))
    }
    return try getValueKey(left) == getValueKey(right)
  }
  return isSame
}

nonisolated(unsafe) let isSameValue = createSameValueCheck(false)

nonisolated(unsafe) let isInterchangeableValue = createSameValueCheck(true)

func canonicalizeElements(_ elements: ValueArray, _ canonicalize: (Value) throws -> Value) throws {
  // Shared interval domain arrays contain only integers and are reused across worker threads.
  if elements.interval != nil { return }
  for index in 0..<elements.length { elements[index] = try canonicalize(elements[index]) }
}

func hasUnhashedLazyPart(_ value: Value) -> Bool {
  guard case .object(let object) = value else { return false }
  switch object.kind {
  case .set:
    let value = object.asSet
    if value.hash != 0 { return false }
    for index in 0..<value.elements.length {
      if hasUnhashedLazyPart(value.elements[index]) { return true }
    }
    return false
  case .function:
    let value = object.asFunction
    if value.hash != 0 || value is TextUnits { return false }
    for index in 0..<value.domain.length {
      if hasUnhashedLazyPart(value.domain[index]) || hasUnhashedLazyPart(value.range[index]) {
        return true
      }
    }
    return false
  case .modelValue, .interval, .infiniteSet: return false
  default: return true
  }
}

func isShareable(_ value: Value) -> Bool {
  guard case .object(let value) = value else { return false }
  return (value.kind == .set || value.kind == .function) && (value.flags & valueUnshared) == 0
}

func createCanonicalizer(_ isViewed: Bool = false, _ kept: KeptValues = KeptValues())
  -> (ValueArray) throws -> ValueArray
{
  var slots = [Int32](repeating: 0, count: 1 << 11)
  var shift: Int32 = 22
  var values: [Value] = []
  func getFirstSlot(_ hash: Int32) -> Int {
    Int(shiftUnsigned(imul(hash, hex(0x9e37_79b1)), shift)) << 1
  }
  func insert(_ hash: Int32, _ position: Int) {
    let mask = slots.count - 1
    var slot = getFirstSlot(hash)
    while slots[slot + 1] != 0 { slot = (slot + 2) & mask }
    slots[slot] = hash
    slots[slot + 1] = Int32(position + 1)
  }
  func findStored(_ value: Value, _ hash: Int32) throws -> Value? {
    let mask = slots.count - 1
    var slot = getFirstSlot(hash)
    while slots[slot + 1] != 0 {
      if slots[slot] == hash {
        let stored = values[Int(slots[slot + 1]) - 1]
        if try stored === value || isInterchangeableValue(stored, value) { return stored }
      }
      slot = (slot + 2) & mask
    }
    return nil
  }
  func canonicalize(_ value: Value) throws -> Value {
    guard isShareable(value), case .object(let object) = value else { return value }
    let hash = try getValueHash(value)
    if let stored = try findStored(value, hash) { return stored }
    if object.kind == .set {
      let elements = object.asSet.elements
      try canonicalizeElements(elements, canonicalize)
      kept.count += elements.length
    } else if let text = object as? TextUnits {
      kept.count += text.length * 2
    } else {
      let value = object.asFunction
      if value.shape == 0 && value.functionClass != .tuple {
        try canonicalizeElements(value.domain, canonicalize)
      }
      try canonicalizeElements(value.range, canonicalize)
      kept.count += value.domain.length + value.range.length
    }
    values.append(value)
    if values.count * 4 > slots.count {
      let oldSlots = slots
      slots = [Int32](repeating: 0, count: oldSlots.count * 2)
      shift -= 1
      for offset in stride(from: 0, to: oldSlots.count, by: 2) {
        let entry = oldSlots[offset + 1]
        if entry != 0 { insert(oldSlots[offset], Int(entry) - 1) }
      }
    }
    insert(hash, values.count - 1)
    return value
  }
  // TLC only deep-normalizes a state under a VIEW, which leaves its filters unconverted.
  if isViewed {
    return { state in
      for index in 0..<state.length {
        if !hasUnhashedLazyPart(state[index]) { state[index] = try canonicalize(state[index]) }
      }
      return state
    }
  }
  return { state in
    for index in 0..<state.length { state[index] = try canonicalize(state[index]) }
    return state
  }
}
