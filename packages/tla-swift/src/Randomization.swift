/// tla-ts src/randomization.ts
import Foundation

private let randomSubsetSignature =
  "public static tlc2.value.impl.Value tlc2.module.Randomization.RandomSubset(tlc2.value.impl.Value,tlc2.value.impl.Value)"

private func getCount(_ value: Value, _ position: String, _ name: String) throws -> Int {
  guard case .number(let number) = value, number >= 0 else {
    throw try createModuleArgumentError(position, name, "nonnegative integer", value)
  }
  return number
}

// TLC's getRandomSetOfSubsets adds each subset to a HashSet sized picks * probability, whose hashCode fingerprints it and so sorts every set it holds, and returns the subsets unsorted in the HashSet's order.
private func tossSubsets(
  _ elements: ValueArray, _ picks: Int, _ probability: Double,
  _ random: JavaRandom
) throws -> ObjectValue {
  var known = Set<UInt64>()
  var fingerprints: [UInt64] = []
  var subsets: [UInt64: Value] = [:]
  var pick = 0
  while pick < picks {
    let chosen = ValueArray()
    for element in elements where random.nextDouble() < probability {
      chosen.push(element)
    }
    let subset = Value.object(try createSet(chosen))
    try markNormalized(subset)
    let fingerprint = try getTlcFingerprint(ValueArray([subset]))
    if known.insert(fingerprint).inserted {
      fingerprints.append(fingerprint)
      subsets[fingerprint] = subset
    }
    pick += 1
  }
  let rawCapacity = (Double(picks) * probability).rounded(.towardZero)
  let initialCapacity =
    rawCapacity.isFinite && rawCapacity >= Double(Int.min) && rawCapacity <= Double(Int.max)
    ? Int(rawCapacity) : 0
  let order = getHashMapOrder(
    fingerprints, { getLongHash(Int64(bitPattern: $0)) }, initialCapacity)
  let ordered = ValueArray()
  for fingerprint in order {
    if let subset = subsets[fingerprint] { ordered.push(subset) }
  }
  return try createEnumeratedSet(ordered)
}

// TLC's Randomization asks S for its size at each check, which reads a set such as [S -> {1}] again.
private func checkPicks(
  _ picks: Int, _ name: String, _ set: Value, _ version: TlcVersion,
  _ charges: ChargeTable? = nil
) throws {
  if Int.bitWidth - picks.leadingZeroBitCount <= (try getCardinality(set, version, charges)) {
    return
  }
  if Double(picks) > pow(2, Double(try getCardinality(set, version, charges))) {
    let cardinality = try getCardinality(set, version, charges)
    throw try createModuleArgumentError(
      "first",
      name,
      "nonnegative integer that is smaller than the subset's size of 2^\(cardinality)",
      .number(picks))
  }
}

func getRandomSetOfSubsets(
  _ args: ValueArray, _ runtime: CheckerRuntime,
  _ charges: ChargeTable? = nil
) throws -> ObjectValue {
  let name = "RandomSetOfSubsets"
  let picks = try getCount(try getValue(args, 0, name), "first", name)
  let size = try getCount(try getValue(args, 1, name), "second", name)
  let set = try getValue(args, 2, name)
  if !isTlcEnumerable(set) {
    throw try createModuleArgumentError("third", name, "finite set", set)
  }
  if !(try (charges?.isFinite ?? isFiniteSet)(set)) {
    throw try createModuleArgumentError("third", name, "finite set", set)
  }
  try checkPicks(picks, name, set, runtime.version, charges)
  if try getCardinality(set, runtime.version, charges) < size {
    throw try createModuleArgumentError(
      "second",
      name,
      "nonnegative integer in range 0..Cardinality(S)",
      .number(size))
  }
  let cardinality = try getCardinality(set, runtime.version, charges)
  let elements = try getSortedFiniteElements(.object(try toSetEnumLikeTlc(set)))
  return try tossSubsets(
    elements,
    picks,
    cardinality == 0 ? 0 : Double(size) / Double(cardinality),
    try runtime.getRandom())
}

// TLC's Java class names the operator RandomSubsetSetProbability in its errors.
func createRandomSubsetSet(_ runtime: CheckerRuntime) -> Builtin {
  defineOperator(
    "RandomSubsetSet", 3,
    { args in
      let name = "RandomSubsetSetProbability"
      let picks = try getCount(try getValue(args, 0, name), "first", name)
      let text = try getValue(args, 1, name)
      guard case .string(let string) = text else {
        throw try createModuleArgumentError(
          "second",
          name,
          "string literal representing a probability",
          text)
      }
      guard let probability = parseJavaDouble(string.units), !(probability < 0),
        !(probability > 1)
      else {
        throw try createModuleArgumentError(
          "second",
          name,
          "string literal does not represent a parsable probability",
          text)
      }
      let set = try getValue(args, 2, name)
      if !isSetValue(set) || isOverriddenSet(set) {
        throw try createModuleArgumentError("third", name, "finite set", set)
      }
      if !(try isFiniteSet(set)) {
        throw try createModuleArgumentError("third", name, "finite set", set)
      }
      try checkPicks(picks, name, set, runtime.version)
      let elements = try getSortedFiniteElements(.object(try toSetEnumLikeTlc(set)))
      return .object(
        try tossSubsets(elements, picks, probability, try runtime.getRandom()))
    })
}

private let allocatingFirstKinds: Set<ValueKind> = [
  .interval, .functionSet, .recordSet, .productSet,
]

func drawRandomSubset(
  _ picks: Value, _ set: Value, _ runtime: CheckerRuntime,
  _ charges: ChargeTable? = nil
) throws -> ObjectValue {
  // Deviation from TLC: Randomization#RandomSubset passes a negative count to new ValueVec, which throws a NegativeArraySizeException.
  let count = try getCount(picks, "first", "RandomSubset")
  if !isTlcEnumerable(set) {
    throw try createModuleArgumentError("second", "RandomSubset", "a finite set", set)
  }
  if !(try (charges?.isFinite ?? isFiniteSet)(set)) {
    throw try createModuleArgumentError("second", "RandomSubset", "a finite set", set)
  }
  let factors = getEnumeratedFactors(set, runtime.version)
  if let factors = factors {
    var size = 1.0
    for factor in factors {
      size *= Double(try toFiniteSet(factor).elements.length)
    }
    if size > Double(getMaximumSetSize()) {
      throw TlaEvaluationError(getSetBoundMessage())
    }
  }
  // TLC's getRandomSubset allocates new ValueVec(k) after toSetEnum, or first for an interval or a SetOfFcnsOrRcdsValue, and the JVM refuses an array past 2^31 - 3.
  if runtime.version == .master && count > maximumJavaArrayLength {
    if case .object(let object) = set, allocatingFirstKinds.contains(object.kind) {
    } else {
      _ = try toFiniteSet(set)
    }
    throw TlaEvaluationError("Requested array size exceeds VM limit")
  }
  let elements = try getRandomSubset(
    count, set, try runtime.getRandom(), runtime.version, charges)
  let subset = try createEnumeratedSet(elements)
  if let charges = charges, let node = getValueNode(charges, set) {
    // TLC's SetOfFcnsOrRcdsValue#getRandomSubset charges every draw, also one that repeats an element.
    if elements.length > 0, case .object(let object) = set, isCartesianProduct(object),
      factors == nil
    {
      charges.secondary[node] += count
    }
    charges.values.set(subset, node)
  }
  return subset
}

func createRandomizationOperators(_ runtime: CheckerRuntime) -> [Builtin] {
  [
    overrideWithJava(
      defineBinary(
        "RandomSubset",
        { picks, set in .object(try drawRandomSubset(picks, set, runtime)) }),
      randomSubsetSignature),
    overrideWithJava(
      defineOperator(
        "RandomSetOfSubsets", 3,
        { args in .object(try getRandomSetOfSubsets(args, runtime)) }),
      "public static tlc2.value.impl.Value tlc2.module.Randomization.RandomSetOfSubsets(tlc2.value.impl.Value,tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ),
  ]
}
