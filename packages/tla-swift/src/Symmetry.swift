/// tla-ts src/symmetry.ts, lines 1-391
import Foundation

typealias Images = OrderedMap<TlaString, ModelValue>

private func toImages(_ value: Value) throws -> Images {
  let functionValue = try toFiniteFunction(value)
  let permutation = Images()
  for (index, key) in functionValue.domain.enumerated() {
    let image = index < functionValue.range.length ? functionValue.range[index] : nil
    if !isModelValue(key) || !(image.map(isModelValue) ?? false) {
      throw TlaEvaluationError("Symmetry function must have model values as domain and range.")
    }
    if try !isEqualLikeTlc(key, image!) {
      permutation.set(key.object!.asModelValue.name, image!.object!.asModelValue)
    }
  }
  return permutation
}

private func getPermutationKey(_ permutation: [Int]) -> String {
  String(decoding: permutation.map { UInt16(truncatingIfNeeded: $0) }, as: UTF16.self)
}

// TLC permutes a state in the order MVPerms#permutationSubgroup finds the group, which decides the permutation that fails first.
private func closePermutations(_ permutations: [Images]) throws -> [Images] {
  let values = OrderedMap(
    try permutations.flatMap { images in
      try images.entries.flatMap { entry in
        [try createModelValue(entry.key.text), entry.value]
      }
    }.map { (key: ObjectIdentifier($0), value: $0) }
  ).entries.map(\.value)
  let identity = Array(values.indices)
  let keys = OrderedSet([Array(getPermutationKey(identity).utf16)])
  var group: [[Int]] = []
  func addPermutation(_ permutation: [Int]) -> Bool {
    let key = Array(getPermutationKey(permutation).utf16)
    if keys.has(key) { return false }
    keys.add(key)
    group.append(permutation)
    return true
  }
  let generators = permutations.filter { images in
    addPermutation(
      values.map { value in
        let image = images.get(value.name) ?? value
        return values.firstIndex { $0 === image } ?? -1
      })
  }
  let generatorMoves = try generators.map { images in
    try images.entries.map { entry -> (from: Int, to: Int) in
      let value = try createModelValue(entry.key.text)
      return (
        from: values.firstIndex { $0 === value } ?? -1,
        to: values.firstIndex { $0 === entry.value } ?? -1
      )
    }
  }
  let maximumSize =
    generators.allSatisfy(isPermutation)
    ? countOrbitPermutations(getOrbits(identity, group)) - 1
    : Double.infinity
  var frontierStart = 0
  while frontierStart < group.count {
    let end = group.count
    for moves in generatorMoves {
      var position = frontierStart
      while position < end && Double(group.count) < maximumSize {
        let member = group[position]
        var composed = member
        for move in moves {
          let image = member[move.to]
          composed[move.from] = image
          // TLC's MVPerm#compose compares the two, which throws for model values of two types.
          if values[move.from].type != values[image].type {
            _ = try isEqualLikeTlc(.object(values[move.from]), .object(values[image]))
          }
        }
        _ = addPermutation(composed)
        position += 1
      }
    }
    frontierStart = end
  }
  let composedImages = Array(group.dropFirst(generators.count)).map { permutation in
    let images = Images()
    for index in permutation.indices {
      if permutation[index] != index {
        images.set(values[index].name, values[permutation[index]])
      }
    }
    return images
  }
  return generators + composedImages
}

private func getBoundImage(_ pattern: BoundPattern, _ set: Expression?) -> String {
  let names = pattern.kind == .name ? pattern.name! : "<<\(pattern.names.joined(separator: ","))>>"
  return set.map { "\(names)\\in\(getOperandImage($0))" } ?? names
}

private func getExpressionImage(_ expression: Expression) -> String {
  if expression.kind == .identifier { return getKeyName(expression.name!) }
  if expression.kind == .number { return expression.text ?? getNumberText(expression.value) }
  if expression.kind == .setEnumeration {
    return "{\(expression.elements.map(getOperandImage).joined(separator: ","))}"
  }
  if expression.kind == .choose {
    return
      "CHOOSE\(getBoundImage(expression.pattern!, expression.set)):\(getOperandImage(expression.body!))"
  }
  if expression.kind == .tuple {
    return "<<\(expression.elements.map(getOperandImage).joined(separator: ","))>>"
  }
  if expression.kind == .record {
    let fields = expression.fields.map { field in "\(field.name)|->\(getOperandImage(field.value))"
    }
    return "[\(fields.joined(separator: ","))]"
  }
  if expression.kind == .functionConstruction {
    let bounds = expression.bounds.map { bound in getBoundImage(bound.pattern, bound.set) }
    return "[\(bounds.joined(separator: ","))|->\(getOperandImage(expression.body!))]"
  }
  if expression.kind != .apply { return "" }
  let args = expression.args.map(getOperandImage)
  let `operator` = getKeyName(expression.operatorName!)
  return `operator`.range(of: "^[A-Za-z_]", options: .regularExpression) != nil
    ? "\(`operator`)(\(args.joined(separator: ",")))"
    : args.joined(separator: `operator`)
}

// SANY gives a parenthesized expression the syntax node inside the parentheses, so only an operand keeps them.
private func getOperandImage(_ expression: Expression) -> String {
  expression.parenthesizedRange != nil
    ? "(\(getExpressionImage(expression)))"
    : getExpressionImage(expression)
}

private func isPermutations(_ expression: Expression) -> Bool {
  expression.kind == .apply && getKeyName(expression.operatorName!) == "Permutations"
    && expression.args.count == 1
}

func getSymmetryGroup(
  _ name: String, _ environment: Environment, _ substitutions: [ConfigSubstitution]
) throws -> [Images]? {
  let key = environment.rootKeys.get(name)
  // Deviation from TLC: TLC throws a ClassCastException for a [Mod] <- of a symmetry whose body is a literal.
  let definition = key.flatMap { getConfigNameDefinition($0, environment) }
  if key == nil
    || (definition == nil && !environment.constants.has(key!)
      && getBuiltin(key!, environment) == nil)
  {
    throw TlaConfigError(
      "The symmetry function \(name) specified in the configuration file\nis not defined in the specification."
    )
  }
  if environment.constants.has(key!) || definition?.kind != .operatorDef {
    throw createUnexpectedError(
      "The symmetry function \(name) must specify a set of permutations.")
  }
  func evaluateConstant(_ expression: Expression) throws -> Value {
    try evaluate(
      expression, Context(environment: environment, scope: nil, state: emptyState, next: nil))
  }
  let value = try withProcessException { try evaluateConstant(definition!.body) }
  if !isEnumeratedSet(value) {
    throw createUnexpectedError("The symmetry operator must specify a set of functions.")
  }
  let elements = try withProcessException { try toFiniteSet(value).elements }
  // Deviation from TLC: Tool#getSymmetryPerms asks for each value to be a FcnRcdValue, so it rejects a tuple, a record and a function it keeps lazy.
  if !elements.items.allSatisfy(isFunctionValue) {
    throw createUnexpectedError("The symmetry values must be function records.")
  }
  let body = definition!.body
  // Deviation from TLC: Tool#getSymmetryPerms casts the definition's body to an OpApplNode, so a LET body throws a ClassCastException.
  // Deviation from TLC: Tool#getSymmetryPerms takes every argument of the body for a permuted set, so an IF, a CASE or a selection turns the symmetry off with a wrong warning.
  let permutedSets =
    body.kind == .apply ? body.args : body.kind == .setEnumeration ? body.elements : []
  let configNames = OrderedMap(
    substitutions
      .filter { $0.module == nil }
      .map { (key: Array($0.target.utf16), value: $0.name) }
  )
  func warnSmallSets(_ offenders: [Expression]) throws {
    if offenders.isEmpty { return }
    let names = offenders.map { offender in
      let image =
        isPermutations(offender)
        ? getOperandImage(offender.args[0])
        : getExpressionImage(offender)
      return configNames.get(Array(image.utf16)) ?? image
    }
    let isPlural = offenders.count > 1
    try environment.runtime.warn(
      MessageCode.symmetrySetTooSmall,
      "The set\(isPlural ? "s" : "") \(names.joined(separator: ", and ")) \(isPlural ? "have" : "has") been defined to be a symmetry set but contain\(isPlural ? "" : "s") less than two elements."
    )
  }
  // Deviation from TLC: MVPerms#permutationSubgroup sizes a util.Set one below the number of permutations, which throws for fewer than two.
  if permutedSets.count >= elements.length {
    try warnSmallSets(permutedSets)
    return nil
  }
  let group = try withProcessException { try closePermutations(try elements.items.map(toImages)) }
  let movedNames = OrderedSet(group.flatMap { images in images.entries.map { $0.value.name } })
  let substitutedNames = OrderedSet(substitutions.map { Array($0.name.utf16) })
  try warnSmallSets(
    try permutedSets.filter { node in
      if !isPermutations(node) { return false }
      let operand = node.args[0]
      if operand.kind != .identifier || substitutedNames.has(Array(getKeyName(operand.name!).utf16))
      {
        return false
      }
      let set = try evaluateConstant(operand)
      return set.isObject && set.kind == .set
        && !set.object!.asSet.elements.items.contains { element in
          isModelValue(element) && movedNames.has(element.object!.asModelValue.name)
        }
    })
  return group.isEmpty ? nil : group
}

private func permuteElements(_ elements: ValueArray, _ images: Images, _ depth: Int) throws
  -> ValueArray?
{
  var index = 0
  while index < elements.length {
    let element = elements[index]
    let permuted = try permuteValueAbove(element, images, depth)
    if permuted === element {
      index += 1
      continue
    }
    let result = ValueArray(elements.items.prefix(index))
    result.push(permuted)
    var rest = index + 1
    while rest < elements.length {
      result.push(try permuteValueAbove(elements[rest], images, depth))
      rest += 1
    }
    return result
  }
  return nil
}

private func permuteSortedElements(
  _ elements: ValueArray, _ images: Images, _ depth: Int
) throws -> ValueArray? {
  let kept = ValueArray()
  let moved = ValueArray()
  for element in elements {
    let permuted = try permuteValueAbove(element, images, depth)
    if permuted === element { kept.push(element) } else { moved.push(permuted) }
  }
  if moved.length == 0 { return nil }
  moved.items = ContiguousArray(try ArraySort.sort(Array(moved.items), compareValues))
  let merged = ValueArray()
  var keptIndex = 0
  var movedIndex = 0
  while keptIndex < kept.length && movedIndex < moved.length {
    if try compareValues(kept[keptIndex], moved[movedIndex]) < 0 {
      let element = kept[keptIndex]
      keptIndex += 1
      merged.push(element)
    } else {
      let element = moved[movedIndex]
      movedIndex += 1
      merged.push(element)
    }
  }
  while keptIndex < kept.length {
    let element = kept[keptIndex]
    keptIndex += 1
    merged.push(element)
  }
  while movedIndex < moved.length {
    let element = moved[movedIndex]
    movedIndex += 1
    merged.push(element)
  }
  return merged
}

func isPermutation(_ images: Images) -> Bool {
  let targets = OrderedSet(images.entries.map { $0.value.name })
  return targets.size == images.size && targets.items.allSatisfy { name in images.has(name) }
}

// TLC's FcnRcdValue#permute keeps every key, so a symmetry that maps two keys to one fails where TLC sorts the function.
private func createRepeatedKeyError(_ domain: ValueArray) throws -> TlaEvaluationError {
  try TlaEvaluationError(
    "The value\n\(formatValue(getRepeatedKey(domain) ?? domain[0]))\noccurs multiple times in the function domain."
  )
}

func permuteValue(_ value: Value, _ images: Images) throws -> Value {
  try permuteValueAbove(value, images, setTrace.sets?.length ?? 0)
}

// TLC builds a permuted value unsorted and sorts it in compareTo, where neither it nor what holds it has a source.
private func dropPermutedReceivers(_ depth: Int) {
  if let sets = setTrace.sets { sets.items.removeSubrange(depth...) }
}

private func permuteValueAbove(_ value: Value, _ images: Images, _ depth: Int) throws -> Value {
  guard case .object(let object) = value else { return value }
  let kind = object.kind
  if kind == .modelValue {
    return images.get(object.asModelValue.name).map { .object($0) } ?? value
  }
  let sets = setTrace.sets
  sets?.push(value)
  // TLC's SetEnumValue#permute maps the elements in the order it holds them and sorts the result only when it reads it, which can throw for typed model values.
  if (kind == .set || kind == .mixedSet) && hasTypedModelValues() {
    let written = try permuteElements(getWrittenElements(object), images, depth)
    _ = sets?.pop()
    return try written.map { .object(try createEnumeratedSet($0)) } ?? value
  }
  if kind == .set {
    let elements = try permuteSortedElements(object.asSet.elements, images, depth)
    _ = sets?.pop()
    return elements.map { .object(createSortedSet($0)) } ?? value
  }
  if try kind == .function || (kind == .lazyFunction && isEnumerable(object.asLazyFunction.domain))
  {
    let functionValue = try toFiniteFunction(value)
    try forgetWrittenOrder(functionValue)
    let domain = try permuteElements(functionValue.domain, images, depth)
    let range = try permuteElements(functionValue.range, images, depth) ?? functionValue.range
    _ = sets?.pop()
    if let domain {
      let pairs: [ValuePair] = domain.enumerated().map { index, key in (key, range[index]) }
      do {
        // TLC's FcnRcdValue#permute builds a function whose keys moved unnormalized, and sorts it as it compares it.
        let permuted =
          try hasTypedModelValues()
          ? sortWrittenPairsLikeTlc(pairs)
          : createFunction(pairs)
        if permuted.domain.length < domain.length { throw try createRepeatedKeyError(domain) }
        let isSameDomain = permuted.domain.enumerated().allSatisfy { index, key in
          key === functionValue.domain[index]
        }
        return .object(
          isSameDomain ? createSortedFunction(functionValue.domain, permuted.range) : permuted)
      } catch {
        dropPermutedReceivers(depth)
        throw error
      }
    }
    return try .object(
      range === functionValue.range ? functionValue : createChangedFunction(functionValue, range))
  }
  if try kind == .interval || !isSetValue(value) || !isEnumerable(value) {
    _ = sets?.pop()
    return value
  }
  let set = try convertAndCacheSet(value)
  let elements = try permuteElements(set.elements, images, depth)
  _ = sets?.pop()
  guard let elements else { return value }
  do {
    return .object(try createSet(elements))
  } catch {
    dropPermutedReceivers(depth)
    throw error
  }
}

func getRepresentative(_ state: ValueArray, _ permutations: [Images], _ order: [Int]) throws
  -> ValueArray
{
  var smallest = state
  // TLC's compareTo adds its receiver's source to an error under it, so a replay that names the sources compares as TLC does.
  let isTraced = setTrace.sets != nil
  for images in permutations {
    let permuted = state.slice()
    var comparison = 0
    for index in order {
      permuted[index] = try permuteValue(state[index], images)
      if comparison == 0 {
        comparison =
          try isTraced
          ? compareReceiver(permuted[index], smallest[index])
          : compareValues(permuted[index], smallest[index])
      }
      if comparison > 0 { break }
    }
    if comparison < 0 { smallest = permuted }
  }
  return smallest
}
