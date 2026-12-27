/// A permutation of model values, stored as the moved values only. A value missing from
/// `mapping` is fixed by the permutation, as in TLC's `MVPerm`.
struct SymmetryPermutation: Hashable {
  let mapping: [ModelValue: ModelValue]

  init(mapping: [ModelValue: ModelValue]) {
    self.mapping = mapping.filter { $0.key != $0.value }
  }

  var isEmpty: Bool { mapping.isEmpty }

  /// The generator described by one permutation function. An identity function produces an
  /// empty permutation, which TLC drops from the generator list.
  init(function: FunctionValue) throws {
    try function.normalize()
    var mapping: [ModelValue: ModelValue] = [:]
    for (key, value) in zip(function.domainElements, function.values) {
      guard case .model(let from) = key, case .model(let to) = value else {
        throw EvaluationError("Symmetry function must have model values as domain and range.")
      }
      if from != to { mapping[from] = to }
    }
    self.init(mapping: mapping)
  }

  /// TLC's `MVPerm#compose` compares two moved model values of different types, which throws.
  func validatedCompose(_ other: SymmetryPermutation) throws -> SymmetryPermutation {
    for (source, image) in mapping {
      let final = other.mapping[image] ?? image
      if let sourceType = source.type, let finalType = final.type, sourceType != finalType {
        _ = try Value.model(source).isEqual(to: .model(final))
      }
    }
    for (source, image) in other.mapping where mapping[source] == nil {
      if let sourceType = source.type, let imageType = image.type, sourceType != imageType {
        _ = try Value.model(source).isEqual(to: .model(image))
      }
    }
    return compose(other)
  }

  /// TLC's `MVPerm.compose`: the result maps each value through `self` and then `other`.
  func compose(_ other: SymmetryPermutation) -> SymmetryPermutation {
    var result: [ModelValue: ModelValue] = [:]
    for (source, image) in mapping {
      let final = other.mapping[image] ?? image
      if final != source { result[source] = final }
    }
    for (source, image) in other.mapping where mapping[source] == nil {
      if image != source { result[source] = image }
    }
    return SymmetryPermutation(mapping: result)
  }

  func permute(_ value: Value) throws -> Value {
    try permuted(value).value
  }

  private func permuted(_ value: Value) throws -> (value: Value, changed: Bool) {
    switch value {
    case .model(let model):
      guard let image = mapping[model] else { return (value, false) }
      return (.model(image), true)
    case .tuple(let tuple):
      var elements: [Value] = []
      elements.reserveCapacity(tuple.elements.count)
      var changed = false
      for element in tuple.elements {
        let item = try permuted(element)
        elements.append(item.value)
        changed = changed || item.changed
      }
      return changed ? (.tuple(TupleValue(elements)), true) : (value, false)
    case .record(let record):
      record.normalize()
      var values: [Value] = []
      values.reserveCapacity(record.values.count)
      var changed = false
      for item in record.values {
        let permuted = try permuted(item)
        values.append(permuted.value)
        changed = changed || permuted.changed
      }
      guard changed else { return (value, false) }
      return (
        .record(RecordValue(names: record.names, values: values, isNormalized: true)), true
      )
    case .function(let function):
      try function.normalize()
      var values: [Value] = []
      values.reserveCapacity(function.values.count)
      var valuesChanged = false
      for item in function.values {
        let permuted = try permuted(item)
        values.append(permuted.value)
        valuesChanged = valuesChanged || permuted.changed
      }
      if let interval = function.interval {
        guard valuesChanged else { return (value, false) }
        return (.function(FunctionValue(interval: interval, values: values)), true)
      }
      var domain: [Value] = []
      domain.reserveCapacity(function.domain.count)
      var domainChanged = false
      for item in function.domain {
        let permuted = try permuted(item)
        domain.append(permuted.value)
        domainChanged = domainChanged || permuted.changed
      }
      if domainChanged {
        return (
          .function(FunctionValue(domain: domain, values: values, isNormalized: false)), true
        )
      }
      guard valuesChanged else { return (value, false) }
      return (
        .function(FunctionValue(domain: function.domain, values: values, isNormalized: true)),
        true
      )
    case .lambda(let lambda):
      let function = try lambda.convert()
      return try permuted(.function(function))
    case .interval:
      return (value, false)
    default:
      guard value.isEnumerable else { return (value, false) }
      let set = try value.convertToCachedSet()
      var elements: [Value] = []
      elements.reserveCapacity(set.elements.count)
      var changed = false
      for element in set.elements {
        let permuted = try permuted(element)
        elements.append(permuted.value)
        changed = changed || permuted.changed
      }
      guard changed else { return (value, false) }
      return (.set(EnumeratedSet(elements, isNormalized: false)), true)
    }
  }
}

/// The group generated by a TLC symmetry set, with TLC's permutation order and state
/// representative selection.
final class SymmetryGroup {
  let permutations: [SymmetryPermutation]

  init(permutations: [SymmetryPermutation]) {
    self.permutations = permutations.filter { !$0.isEmpty }
  }

  convenience init(symmetrySet: Value) throws {
    guard case .set(let set) = symmetrySet else {
      throw EvaluationError("The symmetry operator must specify a set of functions.")
    }
    try set.normalize()
    var generators: [SymmetryPermutation] = []
    var seen: Set<SymmetryPermutation> = []
    for element in set.elements {
      guard case .function = element else {
        throw EvaluationError("The symmetry values must be function records.")
      }
    }
    for element in set.elements {
      guard case .function(let function) = element else { continue }
      let generator = try SymmetryPermutation(function: function)
      if !generator.isEmpty, seen.insert(generator).inserted {
        generators.append(generator)
      }
    }
    var group = generators
    let generatorCount = generators.count
    var frontierStart = 0
    while true {
      let frontierEnd = group.count
      for index in 0..<generatorCount {
        let generator = group[index]
        for position in frontierStart..<frontierEnd {
          let composed = try generator.validatedCompose(group[position])
          if !composed.isEmpty, seen.insert(composed).inserted {
            group.append(composed)
          }
        }
      }
      if frontierEnd == group.count { break }
      frontierStart = frontierEnd
    }
    self.init(permutations: group)
  }

  /// The lexicographically smallest state values among all permutations of `values`.
  func canonicalValues(_ values: [Value?]) throws -> [Value?] {
    var smallest = values
    for permutation in permutations {
      var candidate = values
      var comparison = 0
      for index in values.indices {
        guard let value = values[index] else { continue }
        candidate[index] = try permutation.permute(value)
        guard comparison == 0 else { continue }
        if let left = candidate[index], let right = smallest[index] {
          comparison = try left.compare(right)
        } else if candidate[index] != nil {
          comparison = 1
        } else if smallest[index] != nil {
          comparison = -1
        }
        if comparison > 0 { break }
      }
      if comparison < 0 { smallest = candidate }
    }
    return smallest
  }

  func canonicalFingerprint(_ state: State) throws -> UInt64 {
    var fingerprint = Fingerprint()
    for case let value? in try canonicalValues(state.values) {
      try fingerprint.add(value)
    }
    return fingerprint.value
  }
}
