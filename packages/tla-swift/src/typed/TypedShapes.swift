import Foundation

/// Finds shapes for values. It keeps one universe for each list of values that it meets.
final class TypedShapes {
  private var universes: [UInt64: [TypedUniverse]] = [:]
  private var unions: [[ObjectIdentifier]: TypedUniverse] = [:]

  func getUniverse(sorted values: [Value]) throws -> TypedUniverse {
    let key = try getTlcFingerprint(ValueArray(values))
    let created = TypedUniverse(sorted: values)
    if let known = universes[key]?.first(where: { $0.isSame(created) }) { return known }
    universes[key, default: []].append(created)
    return created
  }

  func getUniverse(_ values: [Value]) throws -> TypedUniverse {
    let numbers = values.compactMap { value -> Int? in
      if case .number(let number) = value { return number }
      return nil
    }
    if numbers.count == values.count {
      return try getUniverse(sorted: Set(numbers).sorted().map { .number($0) })
    }
    var sorted: [Value] = []
    for value in try sortLikeTlc(ValueArray(values)) {
      if let last = sorted.last, isSameTypedValue(last, value) { continue }
      sorted.append(value)
    }
    return try getUniverse(sorted: sorted)
  }

  func getUnion(_ left: TypedUniverse, _ right: TypedUniverse) throws -> TypedUniverse {
    if left === right || right.count == 0 { return left }
    if left.count == 0 { return right }
    let key = [ObjectIdentifier(left), ObjectIdentifier(right)]
    if let known = unions[key] { return known }
    let union = try getUniverse(left.values + right.values)
    guard union.count <= maximumTypedUniverse else { throw TypedDecline("too many values") }
    unions[key] = union
    return union
  }

  func getShape(_ value: Value) throws -> TypedShape {
    switch value {
    case .number(let number):
      guard isTlcInteger(number) else { throw TypedDecline("wide integer") }
      return .int(try getUniverse(sorted: [value]))
    case .boolean: return .bool
    case .string: return .element(try getUniverse(sorted: [value]))
    case .object(let object):
      if object.kind == .modelValue { return .element(try getUniverse(sorted: [value])) }
      if isFunctionValue(value) { return try getFunctionShape(value) }
      guard object.kind != .operator, !isInfiniteTypedSet(value) else {
        throw TypedDecline("value without a finite shape")
      }
      return .set(try getSetUniverse(value))
    }
  }

  func getSetUniverse(_ value: Value) throws -> TypedUniverse {
    guard try getCardinality(value) <= maximumTypedSetUniverse else {
      throw TypedDecline("large set")
    }
    return try getUniverse(sorted: Array(getSortedFiniteElements(value).items))
  }

  private func getFunctionShape(_ value: Value) throws -> TypedShape {
    let finite = try toFiniteFunction(value)
    if finite.functionClass == .record {
      var fields: [String: TypedShape] = [:]
      for index in 0..<finite.domain.length {
        guard case .string(let name) = finite.domain[index] else { throw TypedDecline() }
        fields[name.text] = try getShape(finite.range[index])
      }
      let names = sortTypedFieldNames(Array(fields.keys))
      return .product(TypedProduct(names: names, components: names.compactMap { fields[$0] }))
    }
    if finite.functionClass == .tuple || finite.domain.length == 0 {
      if finite.range.length == 0 { return try getEmptySequence() }
      return .product(
        TypedProduct(names: nil, components: try finite.range.items.map(getShape)))
    }
    guard finite.domain.length <= maximumTypedUniverse else { throw TypedDecline() }
    return .function(
      TypedFunctionShape(
        domain: try getUniverse(Array(finite.domain.items)),
        range: try joinValues(Array(finite.range.items))))
  }

  func getEmptySequence() throws -> TypedShape {
    let alphabet = try getUniverse(sorted: [])
    return .sequence(TypedSequence(element: .element(alphabet), alphabet: alphabet))
  }

  func getSequence(_ element: TypedShape) throws -> TypedShape {
    let alphabet = try getPossibleValues(element, 256).map(getUniverse(_:))
    return .sequence(TypedSequence(element: element, alphabet: alphabet))
  }

  /// The shape of a value that is one of these.
  func joinValues(_ values: [Value]) throws -> TypedShape {
    guard let first = values.first else { return .element(try getUniverse(sorted: [])) }
    if values.allSatisfy({ isNumber($0) }) { return .int(try getUniverse(values)) }
    if values.count > 64 || values.allSatisfy({ isAtom($0) }) {
      return .element(try getUniverse(values))
    }
    var shape = try getShape(first)
    for value in values.dropFirst() { shape = try join(shape, getShape(value)) }
    return shape
  }

  private func isNumber(_ value: Value) -> Bool {
    if case .number(let number) = value { return isTlcInteger(number) }
    return false
  }

  private func isAtom(_ value: Value) -> Bool {
    if case .string = value { return true }
    return value.kind == .modelValue
  }

  /// A shape that holds the values of both. Integers lose their bounds when `isWidened` and the bounds differ.
  func join(_ left: TypedShape, _ right: TypedShape, isWidened: Bool = false) throws -> TypedShape {
    if isSameShape(left, right) { return left }
    switch (left, right) {
    case (.int(let first), .int(let second)):
      guard let first, let second, !isWidened else { return .int(nil) }
      return .int(try getUnion(first, second))
    case (.set(let first), .set(let second)):
      let union = try getUnion(first, second)
      guard union.count <= maximumTypedSetUniverse else { throw TypedDecline("large set") }
      return .set(union)
    case (.product(let first), .product(let second)):
      if first.names == second.names && first.components.count == second.components.count {
        return .product(
          TypedProduct(
            names: first.names,
            components: try zip(first.components, second.components).map {
              try join($0, $1, isWidened: isWidened)
            }))
      }
    case (.function(let first), .function(let second)):
      if first.domain.isSame(second.domain) {
        return .function(
          TypedFunctionShape(
            domain: first.domain, range: try join(first.range, second.range, isWidened: isWidened)))
      }
    case (.sequence(let first), .sequence(let second)):
      if first.alphabet?.count == 0 { return right }
      if second.alphabet?.count == 0 { return left }
      return try getSequence(join(first.element, second.element, isWidened: isWidened))
    case (.sequence(let sequence), .product(let tuple)),
      (.product(let tuple), .sequence(let sequence)):
      guard tuple.names == nil else { break }
      do {
        var element = tuple.components[0]
        for component in tuple.components.dropFirst() {
          element = try join(element, component, isWidened: isWidened)
        }
        if sequence.alphabet?.count != 0 {
          element = try join(sequence.element, element, isWidened: isWidened)
        }
        return try getSequence(element)
      } catch  where isTypedDeclinable(error) {
        // The components of a tuple can have kinds that no sequence mixes.
        break
      }
    case (.function(let function), .product(let product)),
      (.product(let product), .function(let function)):
      if let keys = getKeys(product), function.domain.isSame(try getUniverse(keys)) {
        var range = function.range
        for component in product.components {
          range = try join(range, component, isWidened: isWidened)
        }
        return .function(TypedFunctionShape(domain: function.domain, range: range))
      }
    default: break
    }
    guard let first = try getPossibleValues(left, maximumTypedUniverse),
      let second = try getPossibleValues(right, maximumTypedUniverse)
    else { throw TypedDecline("values of several kinds") }
    let union = try getUnion(getUniverse(first), getUniverse(second))
    if union.values.allSatisfy({ if case .boolean = $0 { return true } else { return false } }) {
      return .bool
    }
    return .element(union)
  }

  private func getKeys(_ product: TypedProduct) -> [Value]? {
    product.names?.map { .string(TlaString.get($0)) }
      ?? product.components.indices.map { .number($0 + 1) }
  }

  /// Every value of the shape, or nil when there can be more than `limit`.
  func getPossibleValues(_ shape: TypedShape, _ limit: Int) throws -> [Value]? {
    switch shape {
    case .int(let universe):
      return universe.flatMap { $0.count <= limit ? $0.values : nil }
    case .bool: return [.boolean(false), .boolean(true)]
    case .element(let universe): return universe.count <= limit ? universe.values : nil
    case .set(let universe):
      guard universe.count < 16, 1 << universe.count <= limit else { return nil }
      return (0..<(1 << universe.count)).map { shape.decodeWord(Int64($0)) }
    case .sequence(let sequence):
      return sequence.alphabet?.count == 0 ? [shape.decodeWord(0)] : nil
    case .product(let product):
      return try combine(product.components, limit)?.map { parts in
        guard let names = product.names else { return .object(createTuple(ValueArray(parts))) }
        return .object(
          createSortedRecord(
            ValueArray(names.map { .string(TlaString.get($0)) }), ValueArray(parts)))
      }
    case .function(let function):
      guard function.domain.count <= 12 else { return nil }
      return try combine(
        [TypedShape](repeating: function.range, count: function.domain.count), limit)?.map {
          .object(createSortedFunction(ValueArray(function.domain.values), ValueArray($0)))
        }
    }
  }

  private func combine(_ shapes: [TypedShape], _ limit: Int) throws -> [[Value]]? {
    var rows: [[Value]] = [[]]
    for shape in shapes {
      guard let values = try getPossibleValues(shape, limit), rows.count * values.count <= limit
      else { return nil }
      rows = rows.flatMap { row in values.map { row + [$0] } }
    }
    return rows
  }

  /// The shape of the elements of a set, without enumerating a set of functions, records or subsets.
  func getElementShape(_ set: Value) throws -> TypedShape {
    guard case .object(let object) = set, isSetValue(set) else { throw TypedDecline() }
    switch object.kind {
    case .infiniteSet:
      guard object.asInfiniteSet.name == .nat || object.asInfiniteSet.name == .int else {
        throw TypedDecline("STRING")
      }
      return .int(nil)
    case .functionSet:
      let functions = object.asFunctionSet
      let domain = try getSetUniverse(functions.domain)
      if domain.count == 0 { break }
      return .function(
        TypedFunctionShape(domain: domain, range: try getElementShape(functions.range)))
    case .recordSet:
      let records = object.asRecordSet
      var fields: [String: TypedShape] = [:]
      for (index, name) in records.names.enumerated() {
        fields[name.text] = try getElementShape(records.sets[index])
      }
      let names = sortTypedFieldNames(Array(fields.keys))
      return .product(TypedProduct(names: names, components: names.compactMap { fields[$0] }))
    case .productSet:
      return .product(
        TypedProduct(
          names: nil, components: try object.asProductSet.factors.items.map(getElementShape)))
    case .subset: return .set(try getSetUniverse(object.asSubset.base))
    case .sequenceSet: return try getSequence(getElementShape(object.asSequenceSet.base))
    case .setOperation:
      let operation = object.asSetOperation
      let left = try getElementShape(operation.left)
      return operation.operator == .cup
        ? try join(left, getElementShape(operation.right)) : left
    default: break
    }
    guard try getCardinality(set) <= maximumTypedUniverse else {
      throw TypedDecline("large set")
    }
    return try joinValues(Array(getSortedFiniteElements(set).items))
  }

  /// Whether each value of the shape is in the set, or nil when the shapes alone do not tell.
  func isWithin(_ shape: TypedShape, _ set: Value) throws -> Bool? {
    guard case .object(let object) = set else { return nil }
    switch (shape, object.kind) {
    case (.int(let universe), .infiniteSet):
      if object.asInfiniteSet.name == .int { return true }
      guard object.asInfiniteSet.name == .nat, let universe else { return nil }
      return universe.integers.allSatisfy { $0 >= 0 } ? true : nil
    case (.set(let universe), .subset):
      let base = object.asSubset.base
      return try universe.values.allSatisfy { try isElementOf($0, base) } ? true : nil
    case (.function(let function), .functionSet):
      let functions = object.asFunctionSet
      guard try function.domain.isSame(getSetUniverse(functions.domain)) else { return nil }
      return try isWithin(function.range, functions.range)
    case (.product(let product), .productSet):
      let factors = object.asProductSet.factors
      guard product.names == nil, factors.length == product.components.count else { return nil }
      for (index, component) in product.components.enumerated() {
        if try isWithin(component, factors[index]) != true { return nil }
      }
      return true
    case (.product(let product), .recordSet):
      let records = object.asRecordSet
      guard let names = product.names, records.names.count == names.count else { return nil }
      for (index, name) in records.names.enumerated() {
        guard let position = names.firstIndex(of: name.text),
          try isWithin(product.components[position], records.sets[index]) == true
        else { return nil }
      }
      return true
    case (.sequence(let sequence), .sequenceSet):
      if let alphabet = sequence.alphabet {
        let base = object.asSequenceSet.base
        return try alphabet.values.allSatisfy { try isElementOf($0, base) } ? true : nil
      }
      return try isWithin(sequence.element, object.asSequenceSet.base)
    default:
      guard let values = try getPossibleValues(shape, 1024) else { return nil }
      return try values.allSatisfy { try isElementOf($0, set) } ? true : nil
    }
  }
}
