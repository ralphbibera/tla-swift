import Foundation

private protocol ElementStream: AnyObject {
  func next() throws -> Value?
  func reset() throws
}

extension ElementStream {
  func reset() throws {}
}

private final class ListStream: ElementStream {
  let elements: [Value]
  var position = 0

  init(_ elements: [Value]) { self.elements = elements }

  func next() throws -> Value? {
    guard position < elements.count else { return nil }
    defer { position += 1 }
    return elements[position]
  }

  func reset() throws { position = 0 }
}

private final class IntervalStream: ElementStream {
  let low: Int32
  let high: Int32
  var nextValue: Int64

  init(_ interval: Interval) {
    low = interval.low
    high = interval.high
    nextValue = Int64(interval.low)
  }

  func next() throws -> Value? {
    guard nextValue <= Int64(high) else { return nil }
    defer { nextValue += 1 }
    return .integer(Int32(nextValue))
  }

  func reset() throws { nextValue = Int64(low) }
}

private final class SubsetsStream: ElementStream {
  let base: [Value]
  let smallest: Int
  let largest: Int
  var size: Int
  var indices: [Int]
  var isDone = false

  init(_ base: [Value], _ smallest: Int, _ largest: Int) {
    self.base = base
    self.smallest = smallest
    self.largest = largest
    size = smallest
    indices = Array(0..<max(0, smallest))
    if size < 0 || size > base.count { isDone = true }
    if smallest > largest { isDone = true }
  }

  func next() throws -> Value? {
    guard !isDone else { return nil }
    let subset = Value.set(
      EnumeratedSet(indices.map { base[$0] }, isNormalized: true))
    advance()
    return subset
  }

  private func advance() {
    if size == 0 {
      start(size + 1)
      return
    }
    var position = size - 1
    while position >= 0 && indices[position] == base.count - size + position {
      position -= 1
    }
    if position < 0 {
      start(size + 1)
      return
    }
    indices[position] += 1
    for next in (position + 1)..<size { indices[next] = indices[next - 1] + 1 }
  }

  private func start(_ nextSize: Int) {
    guard nextSize <= largest, nextSize <= base.count else {
      isDone = true
      return
    }
    size = nextSize
    indices = Array(0..<nextSize)
  }

  func reset() throws {
    size = smallest
    indices = Array(0..<max(0, smallest))
    isDone = !(size >= 0 && size <= base.count && smallest <= largest)
  }
}

private final class FilterStream: ElementStream {
  let set: FilteredSet
  let base: ElementStream

  init(_ set: FilteredSet, _ base: ElementStream) {
    self.set = set
    self.base = base
  }

  func next() throws -> Value? {
    while let element = try base.next() {
      if try set.accepts(element) { return element }
    }
    return nil
  }

  func reset() throws { try base.reset() }
}

private final class ConcatenatedStream: ElementStream {
  let left: ElementStream
  let right: ElementStream

  init(_ left: ElementStream, _ right: ElementStream) {
    self.left = left
    self.right = right
  }

  func next() throws -> Value? {
    if let element = try left.next() { return element }
    return try right.next()
  }

  func reset() throws {
    try left.reset()
    try right.reset()
  }
}

private final class SelectedStream: ElementStream {
  let base: ElementStream
  let other: Value
  let isIntersection: Bool

  init(_ base: ElementStream, _ other: Value, _ isIntersection: Bool) {
    self.base = base
    self.other = other
    self.isIntersection = isIntersection
  }

  func next() throws -> Value? {
    while let element = try base.next() {
      if try StreamedElements.isElement(element, in: other) == isIntersection { return element }
    }
    return nil
  }

  func reset() throws { try base.reset() }
}

private final class UnionedStream: ElementStream {
  let union: BigUnion
  let base: ElementStream
  var part: ElementStream?
  var index = 0

  init(_ union: BigUnion, _ base: ElementStream) {
    self.union = union
    self.base = base
  }

  func next() throws -> Value? {
    while let current = part {
      if let element = try current.next() { return element }
      index += 1
      part = try openNextMember()
    }
    return nil
  }

  func openNextMember() throws -> ElementStream? {
    guard let member = try base.next() else { return nil }
    guard member.isEnumerable else {
      throw EvaluationError(
        index == 0
          ? "Attempted to enumerate UNION(s), but some element of s is nonenumerable."
          : "Attempted to enumerate the nonenumerable set:\n\(try member.checkedPrinted())\nwhen enumerating:\nUNION(\(try union.base.checkedPrinted()))"
      )
    }
    return try StreamedElements.openElementStream(member)
  }

  func reset() throws {
    try base.reset()
    index = 0
    part = try openNextMember()
  }
}

private final class ProductStream: ElementStream {
  enum Kind {
    case functionSet(FunctionSet, domain: [Value])
    case recordSet(RecordSet)
    case tupleSet(TupleSet)
  }

  let kind: Kind
  let parts: [ElementStream]
  var current: [Value]
  var isDone = false

  init(_ kind: Kind, _ parts: [ElementStream], _ first: [Value]) {
    self.kind = kind
    self.parts = parts
    current = first
    isDone = false
  }

  func construct(_ elements: [Value]) -> Value {
    switch kind {
    case .functionSet(let set, let domain):
      if case .interval(let interval) = set.domain {
        return .function(FunctionValue(interval: interval, values: elements))
      }
      return .function(FunctionValue(domain: domain, values: elements, isNormalized: true))
    case .recordSet(let set):
      return .record(RecordValue(names: set.names, values: elements, isNormalized: true))
    case .tupleSet:
      return .tuple(TupleValue(elements))
    }
  }

  func next() throws -> Value? {
    guard !isDone else { return nil }
    let elements = current
    if parts.isEmpty { isDone = true }
    var index = parts.count - 1
    while index >= 0 && !isDone {
      if let element = try parts[index].next() {
        current[index] = element
        break
      }
      if index == 0 {
        isDone = true
      } else {
        try restart(index)
      }
      index -= 1
    }
    return construct(elements)
  }

  private func restart(_ index: Int) throws {
    try parts[index].reset()
    if let element = try parts[index].next() {
      current[index] = element
    } else {
      isDone = true
    }
  }

  func reset() throws {
    guard !parts.isEmpty else {
      isDone = false
      return
    }
    isDone = false
    for index in parts.indices {
      try parts[index].reset()
      guard let element = try parts[index].next() else {
        isDone = true
        return
      }
      current[index] = element
    }
  }
}

private indirect enum OpenedStream {
  case stream(ElementStream)
  case cup(OpenedStream?, OpenedStream?)
}

enum StreamedElements {
  static func isElement(_ element: Value, in other: Value) throws -> Bool {
    if case .set(let set) = other { return try set.containsByComparison(element) }
    return try other.contains(element)
  }

  static func forEach(_ value: Value, _ visit: (Value) throws -> Bool) throws -> Bool {
    let opened = try openSetStream(value)
    return try visitOpenedElement(value, opened, visit)
  }

  static func collect(_ value: Value) throws -> [Value] {
    var elements: [Value] = []
    _ = try forEach(value) { element in
      elements.append(element)
      return false
    }
    return elements
  }

  static func isLazyBound(_ value: Value) -> Bool {
    if case .powerset(let set) = value, let count = try? set.base.size(), count > 20 {
      return true
    }
    return false
  }

  static func someElement(
    _ value: Value, bounded: Bool, _ visit: (Value) throws -> Bool
  ) throws -> Bool {
    if case .interval(let interval) = value {
      _ = try interval.size()
      guard interval.low <= interval.high else { return false }
      for number in interval.low...interval.high {
        if try visit(.integer(number)) { return true }
      }
      return false
    }
    if bounded, isLazyBound(value), case .powerset(let set) = value {
      let base = try subsetBase(set)
      let stream = SubsetsStream(base, 0, base.count)
      while let element = try stream.next() {
        if try visit(element) { return true }
      }
      return false
    }
    let elements = bounded ? try collectBounded(value) : try collect(value)
    for element in elements {
      if try visit(element) { return true }
    }
    return false
  }

  static func collectBounded(_ value: Value) throws -> [Value] {
    if case .set(let set) = value {
      try normalize(set)
      return set.elements
    }
    if case .interval(let interval) = value {
      _ = try interval.size()
      guard interval.low <= interval.high else { return [] }
      var elements: [Value] = []
      for number in interval.low...interval.high { elements.append(.integer(number)) }
      return elements
    }
    var elements: [Value] = []
    _ = try forEach(value) { element in
      guard elements.count < SetBound.maximum else { throw EvaluationError(SetBound.message) }
      elements.append(element)
      return false
    }
    if elements.count > 1 { return try EnumeratedSet.sort(elements) }
    return elements
  }

  private static func normalize(_ set: EnumeratedSet) throws {
    do {
      try set.normalize()
    } catch let error as EvaluationError {
      if let source = set.source {
        var wrapped = error.fingerprinted().prependingFingerprint(source)
        wrapped.fromSetNormalization = true
        throw wrapped
      }
      throw error
    }
  }

  private static func openSetStream(_ value: Value) throws -> OpenedStream? {
    switch value {
    case .set, .interval: return nil
    default: return try openOperandStream(value, false)
    }
  }

  private static func openOperandStream(_ value: Value, _ isEager: Bool) throws -> OpenedStream? {
    try openStream(value, isEager)
  }

  private static func openStream(_ value: Value, _ isEager: Bool) throws -> OpenedStream? {
    switch value {
    case .filtered(let set):
      guard set.cache == nil else { return nil }
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return try openOperandStream(set.base, isEager)
    case .union(let pair):
      guard pair.cache == nil else { return nil }
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(try pair.left.checkedPrinted())\nand T:\n\(try pair.right.checkedPrinted())\nare not both enumerable"
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      let left = try openOperandStream(pair.left, true)
      let right = try openOperandStream(pair.right, true)
      return left != nil || right != nil ? .cup(left, right) : nil
    case .intersection(let pair):
      guard pair.cache == nil else { return nil }
      if !pair.left.isEnumerable && !pair.right.isEnumerable {
        throw EvaluationError(
          "Attempted to enumerate S \\cap T when neither S:\n\(try pair.left.checkedPrinted())\nnor T:\n\(try pair.right.checkedPrinted())\nis enumerable"
        )
      }
      let drawn = pair.left.isEnumerable ? pair.left : pair.right
      return try openOperandStream(drawn, isEager)
    case .difference(let pair):
      guard pair.cache == nil else { return nil }
      guard pair.left.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\ T when S:\n\(try pair.left.checkedPrinted())\nis not enumerable."
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      return try openOperandStream(pair.left, isEager)
    case .bigUnion(let union):
      guard union.cache == nil else { return nil }
      guard union.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate the nonenumerable set:\nUNION(\(try union.base.checkedPrinted()))")
      }
      if case .set(let base) = union.base {
        try normalize(base)
        if let first = base.elements.first { return try openOperandStream(first, isEager) }
        return nil
      }
      return nil
    case .powerset(let set):
      if set.cache == nil && isEager { try openCombinedStream(value) }
      return nil
    case .kSubset(let set):
      if set.cache == nil && isEager { _ = try kSubsetBase(set) }
      return nil
    case .functionSet(let set):
      if set.cache == nil && isEager { try openCombinedStream(value) }
      return nil
    case .recordSet(let set):
      if set.cache == nil && isEager { try openCombinedStream(value) }
      return nil
    case .tupleSet(let set):
      if set.cache == nil && isEager { try openCombinedStream(value) }
      return nil
    default: return nil
    }
  }

  private static func openCombinedStream(_ value: Value) throws {
    switch value {
    case .powerset(let set):
      guard set.cache == nil else { return }
      switch set.base {
      case .set(let base):
        if !base.isNormalized { _ = try subsetBase(set) }
        return
      case .interval(let interval): _ = try interval.size()
      default: _ = try subsetBase(set)
      }
    case .kSubset(let set):
      guard set.cache == nil else { return }
      _ = try kSubsetBase(set)
    case .functionSet(let set):
      guard set.cache == nil else { return }
      if try !set.domain.isEmptySet() && set.range.isEmptySet() { return }
      _ = try openOperandStream(set.domain, true)
      guard set.domain.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate a set of the form [D -> R],but the domain D:\n\(try set.domain.checkedPrinted())\ncannot be enumerated."
        )
      }
      if case .set(let domainSet) = set.domain, !domainSet.isNormalized {
        _ = try collectBounded(set.domain)
      } else if !set.domain.isReducible {
        _ = try collectBounded(set.domain)
      }
      let isEmpty = try set.domain.isEmptySet()
      if !isEmpty && !set.range.isEnumerable {
        throw EvaluationError(
          "Attempted to enumerate a set of the form [D -> R],but the range R:\n\(try set.range.checkedPrinted())\ncannot be enumerated."
        )
      }
      if isEmpty { return }
      if case .interval(let interval) = set.domain { _ = try interval.size() }
      _ = try openOperandStream(set.range, true)
    case .recordSet(let set):
      guard set.cache == nil else { return }
      if try set.values.contains(where: { try $0.isEmptySet() }) { return }
      for (name, component) in zip(set.names, set.values) {
        _ = try openOperandStream(component, true)
        guard component.isEnumerable else {
          throw EvaluationError(
            "Attempted to enumerate a set of the form [l1 : v1, ..., ln : vn],\nbut can't enumerate the value of the `\(name.text)' field:\n\(try component.checkedPrinted())"
          )
        }
        if try component.isEmptySet() { return }
      }
    case .tupleSet(let set):
      guard set.cache == nil else { return }
      if try set.sets.contains(where: { try $0.isEmptySet() }) { return }
      for (index, component) in set.sets.enumerated() {
        _ = try openOperandStream(component, true)
        guard component.isEnumerable else {
          throw EvaluationError(
            "Attempted to enumerate a set of the form s1 \\X s2 ... \\X sn,\nbut can't enumerate s\(index):\n\(try component.checkedPrinted())"
          )
        }
        if try component.isEmptySet() { return }
      }
    default: break
    }
  }

  fileprivate static func subsetBase(_ set: Powerset) throws -> [Value] {
    let count = try set.base.size()
    guard count > 0 else { return [] }
    return try collectBounded(set.base)
  }

  private static func kSubsetBase(_ set: KSubset) throws -> [Value]? {
    if set.size < 0 { return nil }
    if set.size == 0 { return [] }
    let baseCount = try set.base.size()
    if try set.base.isFinite() && baseCount < set.size { return nil }
    if set.size > baseCount { return [] }
    return try collectBounded(set.base)
  }

  fileprivate static func openElementStream(_ value: Value) throws -> ElementStream {
    switch value {
    case .set(let set):
      try normalize(set)
      return ListStream(set.elements)
    case .interval(let interval):
      _ = try interval.size()
      return IntervalStream(interval)
    case .filtered(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return FilterStream(set, try openElementStream(set.base))
    case .union(let pair):
      if let cache = pair.cache { return ListStream(cache.elements) }
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(try pair.left.checkedPrinted())\nand T:\n\(try pair.right.checkedPrinted())\nare not both enumerable"
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      return ConcatenatedStream(try openElementStream(pair.left), try openElementStream(pair.right))
    case .intersection(let pair):
      if let cache = pair.cache { return ListStream(cache.elements) }
      let isLeftDrawn = pair.left.isEnumerable
      let drawn = isLeftDrawn ? pair.left : pair.right
      let other = isLeftDrawn ? pair.right : pair.left
      return SelectedStream(try openElementStream(drawn), other, true)
    case .difference(let pair):
      if let cache = pair.cache { return ListStream(cache.elements) }
      return SelectedStream(try openElementStream(pair.left), pair.right, false)
    case .bigUnion(let union):
      if let cache = union.cache { return ListStream(cache.elements) }
      let base = try openElementStream(union.base)
      let stream = UnionedStream(union, base)
      stream.part = try stream.openNextMember()
      return stream
    case .powerset(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      let base = try subsetBase(set)
      return SubsetsStream(base, 0, base.count)
    case .kSubset(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      guard let base = try kSubsetBase(set) else { return ListStream([]) }
      return SubsetsStream(base, set.size, set.size)
    case .functionSet(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      return try openProductStream(value)
    case .recordSet(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      return try openProductStream(value)
    case .tupleSet(let set):
      if let cache = set.cache { return ListStream(cache.elements) }
      return try openProductStream(value)
    default:
      if value.isEnumerable { return ListStream(try collect(value)) }
      return ListStream(try value.enumerate())
    }
  }

  private static func openProductStream(_ value: Value) throws -> ElementStream {
    switch value {
    case .functionSet(let set):
      if try !set.domain.isEmptySet() && set.range.isEmptySet() { return ListStream([]) }
      guard set.domain.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate a set of the form [D -> R],but the domain D:\n\(try set.domain.checkedPrinted())\ncannot be enumerated."
        )
      }
      let domain = try collectBounded(set.domain)
      if !domain.isEmpty && !set.range.isEnumerable {
        throw EvaluationError(
          "Attempted to enumerate a set of the form [D -> R],but the range R:\n\(try set.range.checkedPrinted())\ncannot be enumerated."
        )
      }
      if domain.isEmpty {
        return ProductStream(.functionSet(set, domain: []), [], [])
      }
      var parts: [ElementStream] = []
      var first: [Value] = []
      for _ in domain {
        let part = try openElementStream(set.range)
        guard let element = try part.next() else { return ListStream([]) }
        parts.append(part)
        first.append(element)
      }
      return ProductStream(.functionSet(set, domain: domain), parts, first)
    case .recordSet(let set):
      if try set.values.contains(where: { try $0.isEmptySet() }) { return ListStream([]) }
      var parts: [ElementStream] = []
      var first: [Value] = []
      for (index, component) in set.values.enumerated() {
        guard component.isEnumerable else {
          throw EvaluationError(
            "Attempted to enumerate a set of the form [l1 : v1, ..., ln : vn],\nbut can't enumerate the value of the `\(set.names[index].text)' field:\n\(try component.checkedPrinted())"
          )
        }
        let part = try openElementStream(component)
        guard let element = try part.next() else { return ListStream([]) }
        parts.append(part)
        first.append(element)
      }
      return ProductStream(.recordSet(set), parts, first)
    case .tupleSet(let set):
      if try set.sets.contains(where: { try $0.isEmptySet() }) { return ListStream([]) }
      var parts: [ElementStream] = []
      var first: [Value] = []
      for (index, component) in set.sets.enumerated() {
        guard component.isEnumerable else {
          throw EvaluationError(
            "Attempted to enumerate a set of the form s1 \\X s2 ... \\X sn,\nbut can't enumerate s\(index):\n\(try component.checkedPrinted())"
          )
        }
        let part = try openElementStream(component)
        guard let element = try part.next() else { return ListStream([]) }
        parts.append(part)
        first.append(element)
      }
      return ProductStream(.tupleSet(set), parts, first)
    default:
      return try openElementStream(value)
    }
  }

  private static func visitOpenedElement(
    _ value: Value, _ opened: OpenedStream?, _ visit: (Value) throws -> Bool
  ) throws -> Bool {
    switch value {
    case .set(let set):
      try normalize(set)
      for element in set.elements {
        if try visit(element) { return true }
      }
      return false
    case .interval(let interval):
      _ = try interval.size()
      guard interval.low <= interval.high else { return false }
      for number in interval.low...interval.high {
        if try visit(.integer(number)) { return true }
      }
      return false
    case .filtered(let set):
      if let cache = set.cache {
        for element in cache.elements {
          if try visit(element) { return true }
        }
        return false
      }
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return try visitOpenedElement(set.base, opened) { element in
        try set.accepts(element) && visit(element)
      }
    case .union(let pair):
      if let cache = pair.cache {
        for element in cache.elements {
          if try visit(element) { return true }
        }
        return false
      }
      let cup: (OpenedStream?, OpenedStream?)
      if case .cup(let left, let right) = opened {
        cup = (left, right)
      } else {
        cup = (nil, nil)
      }
      return try visitOpenedElement(pair.left, cup.0, visit)
        || visitOpenedElement(pair.right, cup.1, visit)
    case .intersection(let pair):
      if let cache = pair.cache {
        for element in cache.elements {
          if try visit(element) { return true }
        }
        return false
      }
      let isLeftDrawn = pair.left.isEnumerable
      let drawn = isLeftDrawn ? pair.left : pair.right
      let other = isLeftDrawn ? pair.right : pair.left
      return try visitOpenedElement(drawn, opened) { element in
        try StreamedElements.isElement(element, in: other) && visit(element)
      }
    case .difference(let pair):
      if let cache = pair.cache {
        for element in cache.elements {
          if try visit(element) { return true }
        }
        return false
      }
      return try visitOpenedElement(pair.left, opened) { element in
        try StreamedElements.isElement(element, in: pair.right) ? true : visit(element)
      }
    case .bigUnion(let union):
      if let cache = union.cache {
        for element in cache.elements {
          if try visit(element) { return true }
        }
        return false
      }
      let stream: ElementStream
      if case .stream(let openedStream) = opened {
        stream = openedStream
      } else {
        stream = try openElementStream(value)
      }
      while let element = try stream.next() {
        if try visit(element) { return true }
      }
      return false
    case .powerset, .kSubset, .functionSet, .recordSet, .tupleSet:
      if case .stream(let openedStream) = opened {
        while let element = try openedStream.next() {
          if try visit(element) { return true }
        }
        return false
      }
      if let cache = cachedElements(value) {
        for element in cache {
          if try visit(element) { return true }
        }
        return false
      }
      let stream: ElementStream
      do {
        stream = try openElementStream(value)
      } catch let error as EvaluationError where error.isFingerprint {
        if case .functionSet(let set) = value {
          throw error.prependingFingerprint(set.source)
        }
        throw error
      }
      while let element = try stream.next() {
        if try visit(element) { return true }
      }
      return false
    default:
      for element in try value.enumerate() {
        if try visit(element) { return true }
      }
      return false
    }
  }

  private static func cachedElements(_ value: Value) -> [Value]? {
    switch value {
    case .powerset(let set): return set.cache?.elements
    case .kSubset(let set): return set.cache?.elements
    case .functionSet(let set): return set.cache?.elements
    case .recordSet(let set): return set.cache?.elements
    case .tupleSet(let set): return set.cache?.elements
    default: return nil
    }
  }
}
