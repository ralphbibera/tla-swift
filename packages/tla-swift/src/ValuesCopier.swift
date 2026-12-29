/// tla-ts src/values.ts, lines 10800 to 10965.

func finishSetCopy(_ copier: ValueCopier, _ value: ObjectValue, _ isCopied: Bool) throws {
  if value.kind == .set {
    setNormalized(value.asSet, true)
  } else {
    _ = try toFiniteSet(.object(value))
  }
  if isCopied { copier.copies.append(.object(value)) }
}

func copyLazyValue(_ value: LazyFunctionValue) -> LazyFunctionValue {
  let copy: LazyFunctionValue
  if let original = value as? LazyFunctionCopy {
    copy = LazyFunctionCopy(
      original.domain, isApplicationObserved: original.isApplicationObserved,
      original: original.original, path: original.path, depth: original.depth,
      newValue: original.newValue, applyBody: original.applyBody,
      apply: { key, isKeepLazy in try original.apply(key, isKeepLazy) })
  } else if let original = value as? KeptLazyFunctionValue {
    let kept = KeptLazyFunctionValue(
      original.domain, isApplicationObserved: original.isApplicationObserved,
      applySelf: original.applySelf)
    if let lambda = original.lambda {
      kept.lambda = LazyFunction(
        value: kept, bounds: lambda.bounds, body: lambda.body, outerScope: lambda.outerScope,
        selfName: lambda.selfName, construction: lambda.construction, context: lambda.context)
    }
    kept.rebind = original.rebind
    copy = kept
  } else {
    copy = LazyFunctionValue(
      value.domain, isApplicationObserved: value.isApplicationObserved, apply: value.apply)
  }
  copy.flags = value.flags
  copy.boundTupleLengths = value.boundTupleLengths
  copy.source = value.source
  copy.enumerated = value.enumerated
  copy.costModel = value.costModel
  return copy
}

func finishFunctionCopy(
  _ copier: ValueCopier, _ value: FunctionValue, _ lazy: LazyFunctionValue?,
  _ isWrittenOrderKept: Bool, _ isCopied: Bool
) throws {
  if !isCopied {
    if !isWrittenOrderKept { try forgetWrittenOrder(value) }
    return
  }
  let writtenKeys = isWrittenOrderKept ? value.writtenKeys : nil
  let start = copier.copies.count - value.range.length
  let copiedRange = ValueArray(copier.copies[start...])
  copier.copies.removeSubrange(start...)
  // TLC copies the domain in the order it holds, which stays as written until its first normalize, and sorts the copy again.
  let isSettled =
    !isTypedModelValueCreated && (value.flags & valueUnsorted) == 0
    && value.domain.every(isSettledValue)
  let keys = isSettled ? value.domain : getWrittenKeys(value)
  let positions = keys === value.domain ? nil : getKeyPositions(value.domain)
  let domain = isSettled ? keys : keys.slice()
  let range =
    positions == nil
    ? copiedRange : keys.map { key in copiedRange[positions![ValueIdentity(key)]!] }
  if !isSettled { try sortPairsLikeFcnRcdValue(domain, range) }
  let copied = FunctionValue(domain, range)
  copied.flags = value.flags & ~valueTextUnits
  copied.hash = value.hash
  copied.fingerprint = value.fingerprint
  copied.functionClass = value.functionClass
  copied.shape = value.shape
  copied.fpCache = value.fpCache
  copied.costModel = value.costModel
  copied.writtenKeys = writtenKeys
  if let lazy = lazy {
    let lazyCopy = copyLazyValue(lazy)
    lazyCopy.enumerated = copied
    copier.copies.append(.object(lazyCopy))
  } else {
    copier.copies.append(.object(copied))
  }
}

func endSetCopy(_ copier: ValueCopier, _ value: ObjectValue, _ isCopied: Bool) throws {
  if copier.pending == nil {
    try finishSetCopy(copier, value, isCopied)
  } else {
    copier.pending!.append(.setEnd(value, isCopied: isCopied))
  }
}

func endFunctionCopy(
  _ copier: ValueCopier, _ value: FunctionValue, _ lazy: LazyFunctionValue?,
  _ isWrittenOrderKept: Bool, _ isCopied: Bool
) throws {
  if copier.pending == nil {
    try finishFunctionCopy(copier, value, lazy, isWrittenOrderKept, isCopied)
    return
  }
  copier.pending!.append(
    .functionEnd(
      value, lazy: lazy, isWrittenOrderKept: isWrittenOrderKept, isCopied: isCopied))
}

func copyDeepValue(
  _ copier: ValueCopier, _ value: Value, _ isWrittenOrderKept: Bool,
  _ isCopied: Bool
) throws {
  copier.pending = [.value(value, isWrittenOrderKept: isWrittenOrderKept, isCopied: isCopied)]
  while let part = copier.pending!.popLast() {
    switch part {
    case .setEnd(let value, let isCopied):
      try finishSetCopy(copier, value, isCopied)
    case .functionEnd(let value, let lazy, let isWrittenOrderKept, let isCopied):
      try finishFunctionCopy(copier, value, lazy, isWrittenOrderKept, isCopied)
    case .value(let value, let isWrittenOrderKept, let isCopied):
      let start = copier.pending!.count
      try copyValue(copier, value, isWrittenOrderKept, isCopied)
      copier.pending![start...].reverse()
    }
  }
  copier.pending = nil
}

func copyInner(
  _ copier: ValueCopier, _ value: Value, _ isWrittenOrderKept: Bool,
  _ isCopied: Bool
) throws {
  if copier.pending != nil {
    copier.pending!.append(
      .value(value, isWrittenOrderKept: isWrittenOrderKept, isCopied: isCopied))
    return
  }
  if copier.depth == maximumCopyDepth {
    try copyDeepValue(copier, value, isWrittenOrderKept, isCopied)
    return
  }
  copier.depth += 1
  try copyValue(copier, value, isWrittenOrderKept, isCopied)
  copier.depth -= 1
}

func copyItems(
  _ copier: ValueCopier, _ items: ValueArray, _ isWrittenOrderKept: Bool,
  _ isCopied: Bool
) throws {
  for index in 0..<items.length {
    try copyInner(copier, items[index], isWrittenOrderKept, isCopied)
  }
}

func copyValue(
  _ copier: ValueCopier, _ value: Value, _ isWrittenOrderKept: Bool,
  _ isCopied: Bool
) throws {
  if case .object(let object) = value {
    switch object.kind {
    case .set, .mixedSet:
      let elements = object.listedElements
      try copyItems(copier, elements, isWrittenOrderKept, false)
      return try endSetCopy(copier, object, isCopied)
    case .function:
      let function = object.asFunction
      try copyItems(copier, function.range, isWrittenOrderKept, isCopied)
      return try endFunctionCopy(copier, function, nil, isWrittenOrderKept, isCopied)
    case .lazyFunction:
      let lazy = object.asLazyFunction
      if let enumerated = lazy.enumerated {
        try copyItems(copier, enumerated.range, true, isCopied)
        return try endFunctionCopy(copier, enumerated, lazy, true, isCopied)
      }
      try copyInner(copier, lazy.domain, isWrittenOrderKept, false)
      // Deviation from TLC: FcnLambdaValue#deepCopy builds its copy with new FcnLambdaValue(this), which drops cm, so PrintT's copy counts nothing.
      if isCopied {
        copier.copies.append(.object(copyLazyValue(lazy)))
      }
      return
    case .setOperation:
      let set = object.asSetOperation
      try copyInner(copier, set.left, isWrittenOrderKept, false)
      try copyInner(copier, set.right, isWrittenOrderKept, false)
      break
    case .functionSet:
      let set = object.asFunctionSet
      try copyInner(copier, set.domain, isWrittenOrderKept, false)
      try copyInner(copier, set.range, isWrittenOrderKept, false)
      break
    case .recordSet:
      try copyItems(copier, object.asRecordSet.sets, isWrittenOrderKept, false)
      break
    case .productSet:
      try copyItems(copier, object.asProductSet.factors, isWrittenOrderKept, false)
      break
    case .subset, .kSubset, .union, .filteredSet, .sequenceSet:
      let base: Value
      switch object.kind {
      case .subset:
        base = object.asSubset.base
      case .kSubset:
        base = object.asKSubset.base
      case .union:
        base = object.asUnion.base
      case .filteredSet:
        base = object.asFilteredSet.base
      default:
        base = object.asSequenceSet.base
      }
      try copyInner(copier, base, isWrittenOrderKept, false)
      break
    default:
      break
    }
  }
  if isCopied { copier.copies.append(value) }
}

func formatNormalizedCopies(_ values: ValueArray) throws -> [String] {
  // TLC prints a deep copy, which copies functions but shares sets, so a set and the functions inside it stay normalized and cached.
  let copier = ValueCopier()
  for value in values { try copyValue(copier, value, false, true) }
  return try copier.copies.map { try formatValue($0, true, true) }
}
