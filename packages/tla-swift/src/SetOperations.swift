import Foundation

final class EnumeratedSet {
  // Mutated only while normalizing, before this set is shared.
  @exclusivity(unchecked) private(set) var elements: [Value]
  @exclusivity(unchecked) private(set) var isNormalized: Bool
  // Set values are confined to one checker thread.
  @exclusivity(unchecked) var source: Location?

  init(_ elements: [Value], isNormalized: Bool) {
    self.elements = elements
    self.isNormalized = isNormalized || elements.isEmpty
  }

  func normalize() throws {
    guard !isNormalized else { return }
    do {
      elements = try Self.sort(elements)
    } catch var error as EvaluationError {
      error.fromSetNormalization = true
      throw error
    }
    isNormalized = true
  }

  /// Sorts and drops duplicates with TLC's binary insertion, so that comparisons of incomparable
  /// values fail on the same pair. Large sets of integers take a faster path that can't fail.
  static func sort(_ elements: [Value]) throws -> [Value] {
    if elements.count > 16 {
      var integers: [Int32] = []
      integers.reserveCapacity(elements.count)
      for case .integer(let number) in elements { integers.append(number) }
      if integers.count == elements.count {
        integers.sort()
        var result: [Value] = []
        result.reserveCapacity(integers.count)
        var previous: Int32?
        for number in integers where number != previous {
          result.append(.integer(number))
          previous = number
        }
        return result
      }
    }
    var sorted: [Value] = []
    sorted.reserveCapacity(elements.count)
    for element in elements {
      if let last = sorted.last, elements.count > 64, try element.compare(last) > 0 {
        sorted.append(element)
        continue
      }
      var low = 0
      var high = sorted.count
      var isDuplicate = false
      while low < high {
        let middle = low + (high - low) / 2
        let order = try element.compare(sorted[middle])
        if order == 0 {
          isDuplicate = true
          break
        }
        if order < 0 { high = middle } else { low = middle + 1 }
      }
      if !isDuplicate { sorted.insert(element, at: low) }
    }
    return sorted
  }

  func contains(_ element: Value) throws -> Bool {
    if isNormalized {
      var low = 0
      var high = elements.count
      while low < high {
        let middle = low + (high - low) / 2
        let order = try element.compare(elements[middle])
        if order == 0 { return true }
        if order < 0 { high = middle } else { low = middle + 1 }
      }
      return false
    }
    for candidate in elements where try candidate.isEqual(to: element) { return true }
    return false
  }

  func containsByComparison(_ element: Value) throws -> Bool {
    if isNormalized {
      var low = 0
      var high = elements.count
      while low < high {
        let middle = low + (high - low) / 2
        let order = try element.compare(elements[middle])
        if order == 0 { return true }
        if order < 0 { high = middle } else { low = middle + 1 }
      }
      return false
    }
    for candidate in elements where try candidate.isEqual(to: element) { return true }
    return false
  }
}

final class Interval {
  let low: Int32
  let high: Int32

  init(_ low: Int32, _ high: Int32) {
    self.low = low
    self.high = high
  }

  var isEmpty: Bool { high < low }

  func size() throws -> Int {
    guard low <= high else { return 0 }
    let size = Int(high) - Int(low) + 1
    guard size <= Int(Int32.max) else {
      throw EvaluationError(
        "Size of interval value exceeds the maximum representable size (32bits): \(low)..\(high).")
    }
    return size
  }
}

final class FunctionSet {
  let domain: Value
  let range: Value
  var source: Location?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(domain: Value, range: Value) {
    self.domain = domain
    self.range = range
  }
}

final class RecordSet {
  let names: [InternedString]
  let values: [Value]
  var source: Location?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(names: [InternedString], values: [Value]) {
    let order = names.indices.sorted { names[$0].compare(names[$1]) < 0 }
    self.names = order.map { names[$0] }
    self.values = order.map { values[$0] }
  }
}

final class TupleSet {
  let sets: [Value]
  var source: Location?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(_ sets: [Value]) { self.sets = sets }
}

final class Powerset {
  let base: Value
  var source: Location?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(_ base: Value) { self.base = base }
}

final class KSubset {
  let size: Int
  let base: Value
  fileprivate(set) var cache: EnumeratedSet?

  init(size: Int, base: Value) {
    self.size = size
    self.base = base
  }

  private func binomial(_ n: Int, _ k: Int) throws -> Int64 {
    guard k >= 0, k <= n else { return 0 }
    var result: Int64 = 1
    for index in 1...min(k, n - k) {
      result = result * Int64(n - index + 1) / Int64(index)
    }
    return result
  }

  private func count64() throws -> Int64 {
    if size < 0 { return 0 }
    if size == 0 { return 1 }
    return try binomial(try base.size(), size)
  }

  func cardinality() throws -> Int {
    if size < 0 { return 0 }
    if size == 0 { return 1 }
    let count = try count64()
    guard count <= Int64(Int32.max) else { throw EvaluationError("Subset too large.") }
    return Int(count)
  }

  func isEmptySet() throws -> Bool {
    if size < 0 { return true }
    if size == 0 { return false }
    return try base.isFinite() && base.size() < size
  }

  func elements() throws -> [Value] {
    if let cache { return cache.elements }
    if try isEmptySet() {
      let result = EnumeratedSet([], isNormalized: true)
      cache = result
      return result.elements
    }
    if size == 0 {
      let result = EnumeratedSet([.emptySet], isNormalized: true)
      cache = result
      return result.elements
    }
    let count = try count64()
    guard count <= Int64(Int32.max) else { throw EvaluationError("Subset too large.") }
    let baseElements = try base.enumerateNormalized()
    var combinations: [Value] = []
    var indices = Array(0..<size)
    while true {
      let members = indices.map { baseElements[$0] }
      combinations.append(.set(EnumeratedSet(members, isNormalized: false)))
      var position = size - 1
      while position >= 0 && indices[position] == baseElements.count - size + position {
        position -= 1
      }
      if position < 0 { break }
      indices[position] += 1
      for next in (position + 1)..<size { indices[next] = indices[next - 1] + 1 }
    }
    let result = EnumeratedSet(try EnumeratedSet.sort(combinations), isNormalized: true)
    cache = result
    return result.elements
  }

  func contains(_ element: Value) throws -> Bool {
    if size < 0 { return false }
    guard element.isEnumerable else { return false }
    guard try element.size() == size else { return false }
    if size == 0 { return true }
    return try element.forEachElement { try base.contains($0) }
  }
}

final class FilteredSet {
  let bound: Bound
  let base: Value
  let closure: Closure
  let expression: Expression?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(bound: Bound, base: Value, closure: Closure, expression: Expression? = nil) {
    self.bound = bound
    self.base = base
    self.closure = closure
    self.expression = expression
  }

  func accepts(_ element: Value, isMember: Bool = false) throws -> Bool {
    if let expression {
      closure.evaluator.coverage?.charge(expression, 2)
    }
    var context = closure.context
    if bound.isTuple {
      guard let tuple = try element.toTuple(), tuple.elements.count == bound.symbols.count else {
        throw EvaluationError(
          "Attempted to check if the value:\n\(try element.checkedPrinted())\nis an element of a set of \(bound.symbols.count)-tuples."
        )
      }
      for (symbol, item) in zip(bound.symbols, tuple.elements) {
        context = Context(symbol, .value(item), context)
      }
    } else {
      context = Context(bound.symbols[0], .value(element), context)
    }
    guard case .bool(let isAccepted) = try closure.evaluate(in: context) else {
      throw EvaluationError(
        "\(isMember ? "The evaluation of predicate" : "Evaluating predicate") \(closure.body.location) yielded non-Boolean value.")
    }
    return isAccepted
  }
}

final class PairSet {
  let left: Value
  let right: Value
  var source: Location?
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(_ left: Value, _ right: Value) {
    self.left = left
    self.right = right
  }
}

final class BigUnion {
  let base: Value
  private let cacheLock = NSLock()
  // Guarded by cacheLock above and confined to one checker thread.
  @exclusivity(unchecked) private var storedCache: EnumeratedSet?
  var cache: EnumeratedSet? {
    get {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      return storedCache
    }
    set {
      cacheLock.lock()
      defer { cacheLock.unlock() }
      storedCache = newValue
    }
  }

  init(_ base: Value) { self.base = base }
}

final class InfiniteSet {
  enum Kind {
    case naturals, integers, reals, strings, any
    case sequences(Value)
    case boundedSequences(Value, Int)
  }

  let kind: Kind

  init(_ kind: Kind) { self.kind = kind }

  func contains(_ element: Value) throws -> Bool {
    switch (kind, element) {
    case (.any, _), (.integers, .integer), (.reals, .integer), (.strings, .string): return true
    case (.naturals, .integer(let number)): return number >= 0
    case (.sequences(let base), _), (.boundedSequences(let base, _), _):
      if let tuple = try element.toTuple() {
        if case .boundedSequences(_, let limit) = kind, tuple.elements.count > limit {
          return false
        }
        for item in tuple.elements where try !base.setOperationContains(item) { return false }
        return true
      }
    default: break
    }
    if case .model(let model) = element {
      try model.checkUntyped(membershipOf: .infinite(self))
      return false
    }
    throw EvaluationError.module(
      Code.moduleCheckMemberOf, try element.checkedPrinted(), Value.infinite(self).printed)
  }

  func compare(_ other: Value) throws -> Int {
    if case .infinite(let set) = other {
      switch (kind, set.kind) {
      case (.naturals, .naturals), (.integers, .integers), (.strings, .strings), (.reals, .reals):
        return 0
      case (.naturals, .integers): return -1
      case (.integers, .naturals): return 1
      case (.sequences(let left), .sequences(let right)): return try left.compare(right)
      default:
        if case .any = kind {
          var error = EvaluationError.module(
            Code.moduleCompareValue, Value.infinite(self).printed, other.printed)
          error.isAnyCompare = true
          throw error
        }
        if case .any = set.kind {
          var error = EvaluationError.module(
            Code.moduleCompareValue, Value.infinite(self).printed, other.printed)
          error.isAnyCompare = true
          throw error
        }
        throw EvaluationError(
          Code.moduleCompareValue, [Value.infinite(self).printed, other.printed],
          isFromModule: true, isCodedEvaluator: true)
      }
    }
    if case .model = other { return 1 }
    var error = EvaluationError(
      "Attempted to compare overridden value \(Value.infinite(self).printed) with non-overridden value:\n\(try other.checkedPrinted())"
    )
    error.isOverriddenCompare = true
    throw error
  }
}

extension Value {
  func size() throws -> Int {
    func multiply(_ sizes: [Int], _ message: () throws -> EvaluationError) throws -> Int {
      var total = 1
      for size in sizes {
        total *= size
        if total > Int(Int32.max) { throw try message() }
      }
      return total
    }
    switch self {
    case .set(let set):
      try set.normalize()
      return set.elements.count
    case .interval(let interval): return try interval.size()
    case .functionSet(let set):
      do {
        if try set.domain.isEmptySet() { return 1 }
        if try set.range.isEmptySet() { return 0 }
        let range = try set.range.size()
        if range == 1 { return 1 }
        return try multiply(Array(repeating: range, count: min(try set.domain.size(), 64))) {
          EvaluationError("Overflow when computing the number of elements in:\n\(try checkedPrintedSymbolically())")
        }
      } catch let error as EvaluationError where error.isFingerprint {
        throw error.prependingFingerprint(set.source)
      }
    case .recordSet(let set):
      if try set.values.contains(where: { try $0.isEmptySet() }) { return 0 }
      var total = 1
      for value in set.values {
        let component = try value.size()
        if component == 0 { return 0 }
        if total > Int(Int32.max) / component {
          throw EvaluationError(
            Code.moduleOverflow,
            ["the number of elements in:\n\(try checkedPrintedSymbolically())"])
        }
        total *= component
      }
      return total
    case .tupleSet(let set):
      if try set.sets.contains(where: { try $0.isEmptySet() }) { return 0 }
      var total = 1
      for value in set.sets {
        let component = try value.size()
        if component == 0 { return 0 }
        if total > Int(Int32.max) / component {
          throw EvaluationError(
            "Overflow when computing the number of elements in \(try checkedPrintedSymbolically())")
        }
        total *= component
      }
      return total
    case .powerset(let set):
      do {
        let size = try set.base.size()
        guard size < 31 else {
          throw EvaluationError(
            Code.moduleOverflow, ["the number of elements in:\n\(try checkedPrintedSymbolically())"]
          ).fingerprinted(set.source.map { [$0] } ?? [])
        }
        return 1 << size
      } catch let error as EvaluationError {
        throw error.prependingFingerprint(set.source)
      }
    case .kSubset(let set): return try set.cardinality()
    case .filtered, .union, .intersection, .difference, .bigUnion:
      let set = try convertToCachedSet()
      return set.elements.count
    case .tuple(let tuple): return tuple.elements.count
    case .record(let record): return record.names.count
    case .function(let function): return function.values.count
    case .lambda(let lambda): return try lambda.convert().values.count
    case .infinite:
      throw EvaluationError(
        "Attempted to compute the number of elements in the overridden value \(try checkedPrinted()).")
    case .bool, .integer, .string, .model, .operation:
      throw EvaluationError(
        "Attempted to compute the number of elements in the \(scalarNoun) \(try checkedPrinted()).")
    }
  }

  private var scalarNoun: String {
    switch self {
    case .bool: return "boolean"
    case .integer: return "integer"
    case .string: return "string"
    case .model: return "model value"
    default: return "operator"
    }
  }

  func cardinality64() throws -> Int64 {
    switch self {
    case .interval(let interval):
      guard interval.low <= interval.high else { return 0 }
      return Int64(interval.high) - Int64(interval.low) + 1
    case .set(let set):
      try set.normalize()
      return Int64(set.elements.count)
    case .tupleSet(let set):
      if try set.sets.contains(where: { try $0.isEmptySet() }) { return 0 }
      var total: Int64 = 1
      for base in set.sets {
        let size = try base.cardinality64()
        let (product, overflow) = total.multipliedReportingOverflow(by: size)
        guard !overflow else { throw EvaluationError("Overflow when computing the number of elements in \(self)") }
        total = product
      }
      return total
    case .recordSet(let set):
      if try set.values.contains(where: { try $0.isEmptySet() }) { return 0 }
      var total: Int64 = 1
      for base in set.values {
        let size = try base.cardinality64()
        let (product, overflow) = total.multipliedReportingOverflow(by: size)
        guard !overflow else { throw EvaluationError(Code.moduleOverflow, ["the number of elements in:\n\(self)"]) }
        total = product
      }
      return total
    case .functionSet(let set):
      do {
        if try set.domain.isEmptySet() { return 1 }
        if try set.range.isEmptySet() { return 0 }
        let rangeSize = try set.range.cardinality64()
        if rangeSize == 1 { return 1 }
        let domainSize = try set.domain.cardinality64()
        var total: Int64 = 1
        var exponent = domainSize
        while exponent > 0 {
          let (product, overflow) = total.multipliedReportingOverflow(by: rangeSize)
          guard !overflow else { throw EvaluationError(Code.moduleOverflow, ["the number of elements in:\n\(self)"]) }
          total = product
          exponent -= 1
        }
        return total
      } catch let error as EvaluationError where error.isFingerprint {
        throw error.prependingFingerprint(set.source)
      }
    default:
      return Int64(try size())
    }
  }

  func indexedElement(at index: Int64) throws -> Value {
    guard index >= 0 else { throw EvaluationError("Index \(index) out of bounds") }
    switch self {
    case .interval(let interval):
      let offset = Int64(interval.low) + index
      guard offset <= Int64(interval.high) else {
        throw EvaluationError("Index \(index) out of bounds for interval \(interval.low)..\(interval.high)")
      }
      return .integer(Int32(offset))
    case .set(let set):
      try set.normalize()
      guard index < Int64(set.elements.count) else {
        throw EvaluationError("Index \(index) out of bounds for length \(set.elements.count)")
      }
      return set.elements[Int(index)]
    case .tupleSet(let set):
      let sizes = try set.sets.map { try $0.cardinality64() }
      var remaining = index
      guard sizes.allSatisfy({ $0 > 0 }) else {
        throw EvaluationError("Index \(index) out of bounds for length 0")
      }
      var values = Array(repeating: Value.emptyTuple, count: sizes.count)
      for position in stride(from: sizes.count - 1, through: 0, by: -1) {
        let size = sizes[position]
        values[position] = try set.sets[position].indexedElement(at: remaining % size)
        remaining /= size
      }
      guard remaining == 0 else { throw EvaluationError("Index \(index) out of bounds") }
      return .tuple(TupleValue(values))
    case .recordSet(let set):
      let sizes = try set.values.map { try $0.cardinality64() }
      var remaining = index
      guard sizes.allSatisfy({ $0 > 0 }) else {
        throw EvaluationError("Index \(index) out of bounds for length 0")
      }
      var values = Array(repeating: Value.emptyTuple, count: sizes.count)
      for position in stride(from: sizes.count - 1, through: 0, by: -1) {
        let size = sizes[position]
        values[position] = try set.values[position].indexedElement(at: remaining % size)
        remaining /= size
      }
      guard remaining == 0 else { throw EvaluationError("Index \(index) out of bounds") }
      return .record(RecordValue(names: set.names, values: values, isNormalized: false))
    case .functionSet(let set):
      let domain: (interval: Interval?, elements: [Value])
      if case .interval(let interval) = set.domain {
        domain = (interval, [])
      } else {
        guard let elements = try set.domain.toEnumeratedSet() else {
          throw EvaluationError("Attempted to enumerate a set of the form [D -> R], but D cannot be enumerated.")
        }
        try elements.normalize()
        domain = (nil, elements.elements)
      }
      let domainCount = domain.interval.map { Int64($0.high) - Int64($0.low) + 1 } ?? Int64(domain.elements.count)
      guard domainCount > 0 else {
        guard index == 0 else { throw EvaluationError("Index \(index) out of bounds") }
        if let interval = domain.interval {
          return .function(FunctionValue(interval: interval, values: []))
        }
        return .function(FunctionValue(domain: domain.elements, values: [], isNormalized: true))
      }
      guard let rangeSet = try set.range.toEnumeratedSet() else {
        throw EvaluationError("Attempted to enumerate a set of the form [D -> R], but R cannot be enumerated.")
      }
      try rangeSet.normalize()
      let range = rangeSet.elements
      guard !range.isEmpty else { throw EvaluationError("Index \(index) out of bounds") }
      let rangeSize = Int64(range.count)
      var remaining = index
      var values = Array(repeating: Value.emptyTuple, count: Int(domainCount))
      for position in stride(from: Int(domainCount) - 1, through: 0, by: -1) {
        values[position] = range[Int(remaining % rangeSize)]
        remaining /= rangeSize
      }
      guard remaining == 0 else { throw EvaluationError("Index \(index) out of bounds") }
      if let interval = domain.interval {
        return .function(FunctionValue(interval: interval, values: values))
      }
      return .function(FunctionValue(domain: domain.elements, values: values, isNormalized: true))
    default:
      let elements = try enumerate()
      guard index < Int64(elements.count) else {
        throw EvaluationError("Index \(index) out of bounds for length \(elements.count)")
      }
      return elements[Int(index)]
    }
  }

  func isFinite() throws -> Bool {
    func isProductFinite(_ sets: [Value]) throws -> Bool {
      var areAllFinite = true
      for set in sets {
        if try set.isFinite() {
          if try set.isEmptySet() { return true }
        } else {
          areAllFinite = false
        }
      }
      return areAllFinite
    }
    switch self {
    case .set, .interval, .tuple, .record, .function: return true
    case .functionSet(let set):
      let isDomainFinite = try set.domain.isFinite()
      if isDomainFinite, try set.domain.isEmptySet() { return true }
      let isRangeFinite = try set.range.isFinite()
      if isRangeFinite, try set.range.isEmptySet() { return true }
      if isDomainFinite && isRangeFinite { return true }
      return try isRangeFinite && set.range.size() == 1
    case .recordSet(let set): return try isProductFinite(set.values)
    case .tupleSet(let set): return try isProductFinite(set.sets)
    case .powerset(let set): return try set.base.isFinite()
    case .kSubset(let set):
      if set.size <= 0 { return true }
      return try set.base.isFinite()
    case .filtered(let set):
      guard try set.base.isFinite() else {
        throw EvaluationError(
          "Attempted to check if expression of form {x \\in S : p(x)} is a finite set, but cannot check if S:\n\(try set.base.checkedPrinted())\nis finite."
        )
      }
      return true
    case .union(let pair): return try pair.left.isFinite() && pair.right.isFinite()
    case .intersection(let pair):
      guard try pair.left.isFinite() || pair.right.isFinite() else {
        throw EvaluationError("Attempted to check if the set \(try checkedPrinted())is finite.")
      }
      return true
    case .difference(let pair):
      if try pair.left.isFinite() { return true }
      guard try pair.right.isFinite() else {
        throw EvaluationError("Attempted to check if the set \(try checkedPrinted())is finite.")
      }
      return false
    case .bigUnion(let set):
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to check if the nonenumerable set:\nUNION(\(try set.base.checkedPrinted()))\nis a finite set.")
      }
      for member in try set.base.enumerate() where try !member.isFinite() { return false }
      return true
    case .infinite(let set):
      if case .sequences(let base) = set.kind { return try base.isFinite() && base.isEmptySet() }
      if case .boundedSequences = set.kind { return true }
      return false
    case .lambda(let lambda):
      if (try? lambda.domain.isFinite()) == true { return true }
      if lambda.domains.allSatisfy(\.isEnumerable) {
        _ = try lambda.convert()
        return true
      }
      throw EvaluationError("Attempted to check if the function:\n\(try checkedPrinted())\nis a finite set.")
    case .bool, .integer, .string, .model, .operation:
      throw EvaluationError(
        "Attempted to check if the \(scalarNoun) \(try checkedPrinted()) is a finite set.")
    }
  }

  func isEmptySet() throws -> Bool {
    switch self {
    case .set(let set):
      return set.elements.isEmpty
    case .interval(let interval):
      _ = try interval.size()
      return interval.isEmpty
    case .functionSet(let set):
      return try !set.domain.isEmptySet() && set.range.isEmptySet()
    case .recordSet(let set): return try set.values.contains { try $0.isEmptySet() }
    case .tupleSet(let set): return try set.sets.contains { try $0.isEmptySet() }
    case .powerset: return false
    case .kSubset(let set): return try set.isEmptySet()
    case .bigUnion(let set):
      return try set.base.forEachElement { member in
        if try member.isEmptySet() { return true }
        guard member.isEnumerable else {
          throw EvaluationError(
            "Attempted to enumerate UNION(s), but some element of s is nonenumerable.")
        }
        return false
      }
    case .union, .intersection, .difference, .filtered:
      return try !forEachElement { _ in false }
        ? false : true
    case .infinite(let set):
      if case .any = set.kind {
        throw EvaluationError("Shouldn't call isEmpty() on value \(try checkedPrinted())")
          .fingerprinted()
      }
      return false
    default:
      throw EvaluationError("Shouldn't call isEmpty() on value \(try checkedPrinted())")
        .fingerprinted()
    }
  }

  fileprivate func setOperationContains(_ element: Value) throws -> Bool {
    if case .set(let set) = self { return try set.containsByComparison(element) }
    return try contains(element)
  }

  func contains(_ element: Value) throws -> Bool {
    switch self {
    case .set(let set): return try set.contains(element)
    case .interval(let interval):
      if case .integer(let number) = element {
        return number >= interval.low && number <= interval.high
      }
      if interval.isEmpty { return false }
      if case .model(let model) = element, model.type == nil { return false }
      throw EvaluationError(
        "Attempted to check if the value:\n\(try element.checkedPrinted())\nis in the integer interval \(try checkedPrinted())"
      )
    case .functionSet(let set):
      if case .set(let values) = element { try values.normalize() }
      guard let function = try element.toFunction() else {
        if case .model(let model) = element {
          try model.checkUntyped(membershipOf: self)
          return false
        }
        throw EvaluationError(
          "Attempted to check if \n\(element)\nwhich is not a TLC function value, is in the set of functions:\n\(try checkedPrinted())"
        )
      }
      try function.normalize()
      let hasSameDomain =
        function.interval == nil
        ? try set.domain.isEqual(to: function.domainValue)
        : try function.domainValue.isEqual(to: set.domain)
      guard hasSameDomain else { return false }
      for value in function.values where try !set.range.contains(value) { return false }
      return true
    case .recordSet(let set):
      if case .set(let values) = element { try values.normalize() }
      guard let record = try element.toRecord() else {
        if case .model(let model) = element {
          try model.checkUntyped(membershipOf: self)
          return false
        }
        throw EvaluationError(
          "Attempted to check if non-record\n\(element)\nis in the set of records:\n\(try checkedPrinted())")
      }
      record.normalize()
      guard set.names.count == record.names.count else { return false }
      for index in set.names.indices {
        guard set.names[index] === record.names[index],
          try set.values[index].contains(record.values[index])
        else { return false }
      }
      return true
    case .tupleSet(let set):
      if let tuple = try element.toTuple() {
        guard tuple.elements.count == set.sets.count else { return false }
        for (base, item) in zip(set.sets, tuple.elements) where try !base.contains(item) {
          return false
        }
        return true
      }
      if let function = try element.toFunction() {
        if function.interval != nil { return false }
        let hasIntegerDomain = function.domain.allSatisfy {
          if case .integer = $0 { return true }
          return false
        }
        if hasIntegerDomain { return false }
      } else if case .model(let model) = element {
        try model.checkUntyped(membershipOf: self)
        return false
      }
      throw EvaluationError(
        "Attempted to check if non-tuple\n\(try element.checkedPrinted())\nis in the set of tuples:\n\(try checkedPrinted())")
    case .powerset(let set):
      guard element.isEnumerable else {
        throw EvaluationError(
          "Attempted to check if the non-enumerable value\n\(try element.checkedPrinted())\nis element of\n\(try checkedPrinted())"
        )
      }
      return try element.forEachElement { try set.base.setOperationContains($0) }
    case .kSubset(let set): return try set.contains(element)
    case .filtered(let set):
      if let cache = set.cache { return try cache.contains(element) }
      do {
        return try set.base.contains(element) && set.accepts(element, isMember: true)
      } catch let error as EvaluationError where error.isFromModule && !error.isFingerprint {
        throw EvaluationError(
          "Cannot decide if element:\n\(try element.checkedPrinted())\n is element of:\n\(try set.base.checkedPrinted())\nand satisfies the predicate \(set.closure.body.location.description)"
        )
      }
    case .union(let pair): return try pair.left.contains(element) || pair.right.contains(element)
    case .intersection(let pair):
      return try pair.left.contains(element) && pair.right.contains(element)
    case .difference(let pair):
      return try pair.left.contains(element) && !pair.right.contains(element)
    case .bigUnion(let set):
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to check if:\n \(try element.checkedPrinted())\nis an element of the non-enumerable set:\n UNION(\(try set.base.checkedPrinted()))"
        )
      }
      return try !set.base.forEachElement { try !$0.contains(element) }
    case .infinite(let set): return try set.contains(element)
    case .tuple: throw EvaluationError("Attempted to check set membership in a tuple value.")
    case .record:
      throw EvaluationError(
        "Attempted to check if element:\n\(try element.checkedPrinted())\nis in the record:\n\(try checkedPrinted())")
    case .function, .lambda:
      throw EvaluationError(
        "Attempted to check if the value:\n\(try element.checkedPrinted())\nis an element of the function \(try checkedPrinted())"
      )
    case .operation:
      throw EvaluationError(
        "Attempted to check if the value:\n\(try element.checkedPrinted())\nis an element of operator \(try checkedPrinted())"
      )
    case .bool, .integer, .string, .model:
      throw EvaluationError(
        "Attempted to check if the value:\n\(try element.checkedPrinted())\nis an element of the \(scalarNoun) \(try checkedPrinted())"
      )
    }
  }

  /// Visits elements in TLC's order until `body` returns false. Returns whether it saw them all.
  @discardableResult
  func forEachElement(_ body: (Value) throws -> Bool) throws -> Bool {
    switch self {
    case .set(let set):
      do { try set.normalize() } catch let error as EvaluationError {
        if let source = set.source {
          var wrapped = error.fingerprinted().prependingFingerprint(source)
          wrapped.fromSetNormalization = true
          throw wrapped
        }
        throw error
      }
      for element in set.elements where try !body(element) { return false }
      return true
    case .interval(let interval):
      guard !interval.isEmpty else { return true }
      _ = try interval.size()
      for number in interval.low...interval.high where try !body(.integer(number)) { return false }
      return true
    case .functionSet(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      do {
        return try forEachFunction(set, body)
      } catch let error as EvaluationError {
        if error.isAnyCompare { throw error }
        throw error.fingerprinted().prependingFingerprint(set.source)
      }
    case .recordSet(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      func visit(_ index: Int, _ values: [Value]) throws -> Bool {
        guard index < set.values.count else {
          return try body(.record(RecordValue(names: set.names, values: values, isNormalized: true)))
        }
        return try set.values[index].forEachElement { element in
          var next = values
          next.append(element)
          return try visit(index + 1, next)
        }
      }
      do {
        // SetOfRcdsValue.elements() calls isEmpty() before building its enumerator,
        // and Value.isEmpty() asks each field's isEmpty() before testing Enumerable.
        for value in set.values where try value.isEmptySet() { return true }
        for (name, value) in zip(set.names, set.values) {
          guard value.isEnumerable else {
            throw EvaluationError(
              "Attempted to enumerate a set of the form [l1 : v1, ..., ln : vn],\nbut can't enumerate the value of the `\(name.text)' field:\n\(try value.checkedPrinted())"
            )
          }
        }
      } catch let error as EvaluationError {
        throw error.fingerprinted().prependingFingerprint(set.source)
      }
      return try visit(0, [])
    case .tupleSet(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      func visit(_ index: Int, _ values: [Value]) throws -> Bool {
        guard index < set.sets.count else { return try body(.tuple(TupleValue(values))) }
        return try set.sets[index].forEachElement { element in
          var next = values
          next.append(element)
          return try visit(index + 1, next)
        }
      }
      do {
        for base in set.sets where try base.isEmptySet() { return true }
        for (index, base) in set.sets.enumerated() {
          guard base.isEnumerable else {
            throw EvaluationError(
              "Attempted to enumerate a set of the form s1 \\X s2 ... \\X sn,\nbut can't enumerate s\(index):\n\(try base.checkedPrinted())"
            )
          }
        }
      } catch let error as EvaluationError {
        throw error.fingerprinted().prependingFingerprint(set.source)
      }
      return try visit(0, [])
    case .powerset(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      return try forEachSubset(set, body)
    case .kSubset(let set):
      guard isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate the non-enumerable set:\n\(try checkedPrinted())")
      }
      return try Value.set(EnumeratedSet(try set.elements(), isNormalized: true)).forEachElement(body)
    case .filtered(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return try set.base.forEachElement { try set.accepts($0) ? body($0) : true }
    case .union(let pair):
      if let cache = pair.cache { return try Value.set(cache).forEachElement(body) }
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(try pair.left.checkedPrinted())\nand T:\n\(try pair.right.checkedPrinted())\nare not both enumerable"
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      return try pair.left.forEachElement(body) && pair.right.forEachElement(body)
    case .intersection(let pair):
      if let cache = pair.cache { return try Value.set(cache).forEachElement(body) }
      if pair.left.isEnumerable {
        return try pair.left.forEachElement {
          try pair.right.setOperationContains($0) ? body($0) : true
        }
      }
      guard pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cap T when neither S:\n\(try pair.left.checkedPrinted())\nnor T:\n\(try pair.right.checkedPrinted())\nis enumerable"
        )
      }
      return try pair.right.forEachElement {
        try pair.left.setOperationContains($0) ? body($0) : true
      }
    case .difference(let pair):
      if let cache = pair.cache { return try Value.set(cache).forEachElement(body) }
      guard pair.left.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\ T when S:\n\(try pair.left.checkedPrinted())\nis not enumerable."
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      if case .set(let right) = pair.right { try right.normalize() }
      return try pair.left.forEachElement {
        try pair.right.setOperationContains($0) ? true : body($0)
      }
    case .bigUnion(let set):
      if let cache = set.cache { return try Value.set(cache).forEachElement(body) }
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate the nonenumerable set:\nUNION(\(try set.base.checkedPrinted()))")
      }
      var isFirst = true
      var collected: [Value] = []
      do {
        try set.base.forEachElement { member in
          guard member.isEnumerable else {
            throw EvaluationError(
              isFirst
                ? "Attempted to enumerate UNION(s), but some element of s is nonenumerable."
                : "Attempted to enumerate the nonenumerable set:\n\(try member.checkedPrinted())\nwhen enumerating:\nUNION(\(try set.base.checkedPrinted()))"
            )
          }
          isFirst = false
          return try member.forEachElement { element in
            collected.append(element)
            return true
          }
        }
      } catch let error as EvaluationError where !error.isFingerprint {
        throw error.fingerprinted()
      }
      let merged = EnumeratedSet(try EnumeratedSet.sort(collected), isNormalized: true)
      set.cache = merged
      for element in merged.elements where try !body(element) { return false }
      return true
    default: return true
    }
  }

  private func forEachFunction(_ set: FunctionSet, _ body: (Value) throws -> Bool) throws -> Bool {
    if try !set.domain.isEmptySet() && set.range.isEmptySet() { return true }
    let count: Int
    let make: ([Value]) -> Value
    if case .interval(let interval) = set.domain {
      count = try interval.size()
      make = { .function(FunctionValue(interval: interval, values: $0)) }
    } else {
      guard let domain = try set.domain.toEnumeratedSet() else {
        throw EvaluationError(
          "Attempted to enumerate a set of the form [D -> R],but the domain D:\n\(try set.domain.checkedPrinted())\ncannot be enumerated."
        )
      }
      try domain.normalize()
      count = domain.elements.count
      make = {
        .function(FunctionValue(domain: domain.elements, values: $0, isNormalized: true))
      }
    }
    if count == 0 { return try body(make([])) }
    guard set.range.isEnumerable else {
      throw EvaluationError(
        "Attempted to enumerate a set of the form [D -> R],but the range R:\n\(try set.range.checkedPrinted())\ncannot be enumerated."
      )
    }
    let range = try set.range.enumerate()
    guard !range.isEmpty else { return true }
    if count > SetBound.maximum / range.count { throw EvaluationError(SetBound.message) }
    return try Self.forEachCombination(Array(repeating: range, count: count)) {
      try body(make($0))
    }
  }

  private func forEachSubset(_ set: Powerset, _ body: (Value) throws -> Bool) throws -> Bool {
    let count = try set.base.size()
    if count == 0 { return try body(.emptySet) }
    guard let base = try set.base.toEnumeratedSet() else {
      throw EvaluationError(
        "Attempted to compute the value of an expression of form\nSUBSET S, but S is a non-enumerable value:\n\(try set.base.checkedPrinted())"
      )
    }
    try base.normalize()
    for size in 0...count {
      var indices = Array(0..<size)
      while true {
        let members = indices.map { base.elements[$0] }
        guard try body(.set(EnumeratedSet(members, isNormalized: true))) else { return false }
        var position = size - 1
        while position >= 0 && indices[position] == count - size + position { position -= 1 }
        guard position >= 0 else { break }
        indices[position] += 1
        for next in position + 1..<max(size, position + 1) { indices[next] = indices[next - 1] + 1 }
      }
    }
    return true
  }

  /// Visits each choice of one item per list. The last list varies fastest.
  static func forEachCombination(
    _ lists: [[Value]], _ body: ([Value]) throws -> Bool
  ) throws -> Bool {
    guard !lists.contains(where: \.isEmpty) else { return true }
    var indices = Array(repeating: 0, count: lists.count)
    var current = lists.map { $0[0] }
    while true {
      guard try body(current) else { return false }
      var position = lists.count - 1
      while position >= 0 {
        indices[position] += 1
        if indices[position] < lists[position].count {
          current[position] = lists[position][indices[position]]
          break
        }
        indices[position] = 0
        current[position] = lists[position][0]
        position -= 1
      }
      if position < 0 { return true }
    }
  }

  func enumerate() throws -> [Value] {
    switch self {
    case .set(let set):
      try set.normalize()
      return set.elements
    default:
      if definitelyExceedsSetBound { throw EvaluationError(SetBound.message) }
      return try enumerateBounded()
    }
  }

  private var definitelyExceedsSetBound: Bool {
    switch self {
    case .interval(let interval):
      guard interval.low <= interval.high else { return false }
      return Int64(interval.high) - Int64(interval.low) + 1 > Int64(SetBound.maximum)
    case .set(let set): return set.elements.count > SetBound.maximum
    case .union(let pair):
      return pair.left.definitelyExceedsSetBound || pair.right.definitelyExceedsSetBound
    default: return false
    }
  }

  private func enumerateBounded() throws -> [Value] {
    if definitelyExceedsSetBound { throw EvaluationError(SetBound.message) }
    var elements: [Value] = []
    try forEachElement { element in
      guard elements.count < SetBound.maximum else {
        throw EvaluationError(SetBound.message)
      }
      elements.append(element)
      return true
    }
    return elements
  }

  /// The elements in sorted order without duplicates, as quantifiers visit them.
  func enumerateNormalized() throws -> [Value] {
    guard let set = try toEnumeratedSet() else { return [] }
    try set.normalize()
    return set.elements
  }

  func toEnumeratedSet() throws -> EnumeratedSet? {
    switch self {
    case .set(let set): return set
    case .functionSet(let set):
      if let cache = set.cache { return cache }
      do {
        return EnumeratedSet(
          try enumerate(),
          isNormalized: set.domain.hasNormalizedParts && set.range.hasNormalizedParts)
      } catch let error as EvaluationError where error.isFingerprint {
        throw error.prependingFingerprint(set.source)
      }
    case .recordSet(let set):
      return try set.cache
        ?? EnumeratedSet(
          enumerate(), isNormalized: set.values.allSatisfy { $0.hasNormalizedParts })
    case .tupleSet(let set):
      return try set.cache
        ?? EnumeratedSet(enumerate(), isNormalized: set.sets.allSatisfy { $0.hasNormalizedParts })
    case .powerset(let set):
      if let cache = set.cache { return cache }
      _ = try size()
      return EnumeratedSet(try enumerate(), isNormalized: true)
    case .kSubset(let set):
      if let cache = set.cache { return cache }
      return EnumeratedSet(try set.elements(), isNormalized: true)
    case .interval: return EnumeratedSet(try enumerate(), isNormalized: true)
    case .filtered(let set):
      if let cache = set.cache { return cache }
      return EnumeratedSet(try enumerateBounded(), isNormalized: set.base.hasNormalizedParts)
    case .union(let pair), .intersection(let pair), .difference(let pair):
      if let cache = pair.cache { return cache }
      return EnumeratedSet(try enumerateBounded(), isNormalized: false)
    case .bigUnion(let set):
      return try set.cache ?? EnumeratedSet(enumerateBounded(), isNormalized: false)
    default: return nil
    }
  }

  private var hasNormalizedParts: Bool {
    switch self {
    case .interval: return true
    case .set(let set): return set.isNormalized
    case .functionSet(let set):
      return set.cache?.isNormalized
        ?? (set.domain.hasNormalizedParts && set.range.hasNormalizedParts)
    case .recordSet(let set):
      return set.cache?.isNormalized ?? set.values.allSatisfy { $0.hasNormalizedParts }
    case .tupleSet(let set):
      return set.cache?.isNormalized ?? set.sets.allSatisfy { $0.hasNormalizedParts }
    case .powerset(let set): return set.cache?.isNormalized ?? false
    case .kSubset(let set): return set.cache?.isNormalized ?? false
    case .filtered(let set): return set.cache != nil
    default: return false
    }
  }

  /// Computes a lazy set once and keeps the result.
  func convertToCachedSet() throws -> EnumeratedSet {
    guard let set = try toEnumeratedSet() else {
      throw EvaluationError("Shouldn't enumerate the value \(try checkedPrinted())")
    }
    try set.normalize()
    switch self {
    case .functionSet(let owner): owner.cache = set
    case .recordSet(let owner): owner.cache = set
    case .tupleSet(let owner): owner.cache = set
    case .powerset(let owner): owner.cache = set
    case .kSubset(let owner): owner.cache = set
    case .filtered(let owner): owner.cache = set
    case .union(let owner), .intersection(let owner), .difference(let owner): owner.cache = set
    case .bigUnion(let owner): owner.cache = set
    default: break
    }
    return set
  }

  func isSubset(of other: Value) throws -> Bool {
    switch (self, other) {
    case (.interval(let left), .interval(let right))
    where right.low <= left.low && right.high >= left.high:
      return true
    case (.powerset(let left), .powerset(let right)) where left.base.isEnumerable:
      return try left.base.isSubset(of: right.base)
    default:
      return try !StreamedElements.forEach(self) { element in
        try !StreamedElements.isElement(element, in: other)
      }
    }
  }

  func unite(_ other: Value) throws -> Value {
    if isReducible { return try reduceUnion(other) }
    if other.isReducible { return try other.reduceUnion(self) }
    if case .interval = other, !isInterval {
      if case .filtered(let filtered) = self, !filtered.base.isEnumerable {
        return .union(PairSet(self, other))
      }
      return .union(PairSet(other, self))
    }
    return .union(PairSet(self, other))
  }

  func checkIntervalSize() throws {
    if case .interval(let interval) = self { _ = try interval.size() }
  }

  private var isInterval: Bool {
    if case .interval = self { return true }
    return false
  }

  private func reduceUnion(_ other: Value) throws -> Value {
    let elements = try writtenElements()
    if elements.isEmpty { return other }
    guard other.isReducible else {
      if case .interval = other, other.definitelyExceedsSetBound {
        if CheckSession.current.deferredSetBounds > 0 {
          return .union(PairSet(other, self))
        }
        throw EvaluationError(SetBound.message)
      }
      if other.definitelyExceedsSetBound { throw EvaluationError(SetBound.message) }
      return .union(PairSet(self, other))
    }
    var combined = elements
    for element in try other.enumerate() where try !setOperationContains(element) {
      combined.append(element)
    }
    return .set(EnumeratedSet(combined, isNormalized: false))
  }

  func intersect(_ other: Value) throws -> Value {
    if isReducible { return try reduce { try other.setOperationContains($0) } }
    if other.isReducible { return try other.reduce { try self.setOperationContains($0) } }
    if !isEnumerable, other.definitelyExceedsSetBound { throw EvaluationError(SetBound.message) }
    if !other.isEnumerable, definitelyExceedsSetBound { throw EvaluationError(SetBound.message) }
    return .intersection(PairSet(self, other))
  }

  func subtract(_ other: Value) throws -> Value {
    if isReducible { return try reduce { try !other.setOperationContains($0) } }
    return .difference(PairSet(self, other))
  }

  private func reduce(_ isIncluded: (Value) throws -> Bool) throws -> Value {
    let isNormalized: Bool
    if case .set(let set) = self { isNormalized = set.isNormalized } else { isNormalized = true }
    return .set(
      EnumeratedSet(try writtenElements().filter(isIncluded), isNormalized: isNormalized))
  }

  /// The elements as TLC's SetEnumValue.cup, cap and diff read them: written order, not normalized.
  private func writtenElements() throws -> [Value] {
    if case .set(let set) = self { return set.elements }
    return try enumerate()
  }

  func flatten() throws -> Value {
    guard case .set(let set) = self else { return .bigUnion(BigUnion(self)) }
    var members: [EnumeratedSet] = []
    for case .set(let member) in set.elements { members.append(member) }
    guard members.count == set.elements.count else { return .bigUnion(BigUnion(self)) }
    var elements: [Value] = []
    for member in members {
      for element in member.elements {
        let isKnown = try elements.contains { try $0.isEqual(to: element) }
        if !isKnown { elements.append(element) }
      }
    }
    return .set(EnumeratedSet(elements, isNormalized: false))
  }
}

extension ModelValue {
  func checkUntyped(membershipOf set: Value) throws {
    guard type != nil else { return }
    throw EvaluationError(
      "Attempted to check if the typed model value \(name.text) is an element of\n\(try set.checkedPrinted())")
  }
}
