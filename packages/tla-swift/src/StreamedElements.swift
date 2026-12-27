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

  init(_ union: BigUnion, _ base: ElementStream, _ part: ElementStream?) {
    self.union = union
    self.base = base
    self.part = part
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

private indirect enum OpenedStream {
  case stream(ElementStream)
  case cup(OpenedStream?, OpenedStream?)
}

enum StreamedElements {
  fileprivate static func isElement(_ element: Value, in other: Value) throws -> Bool {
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
      return true
    }
    return elements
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
      elements.reserveCapacity(try interval.size())
      for number in interval.low...interval.high { elements.append(.integer(number)) }
      return elements
    }
    var elements: [Value] = []
    _ = try forEach(value) { element in
      guard elements.count < SetBound.maximum else { throw EvaluationError(SetBound.message) }
      elements.append(element)
      return true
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
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return try openOperandStream(set.base, isEager)
    case .union(let pair):
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(try pair.left.checkedPrinted())\nand T:\n\(try pair.right.checkedPrinted())\nare not both enumerable"
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      let left = try openOperandStream(pair.left, true)
      let right = try openOperandStream(pair.right, true)
      return left != nil || right != nil ? .cup(left, right) : nil
    case .intersection(let pair):
      if !pair.left.isEnumerable && !pair.right.isEnumerable {
        throw EvaluationError(
          "Attempted to enumerate S \\cap T when neither S:\n\(try pair.left.checkedPrinted())\nnor T:\n\(try pair.right.checkedPrinted())\nis enumerable"
        )
      }
      let drawn = pair.left.isEnumerable ? pair.left : pair.right
      return try openOperandStream(drawn, isEager)
    case .difference(let pair):
      guard pair.left.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\ T when S:\n\(try pair.left.checkedPrinted())\nis not enumerable."
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      return try openOperandStream(pair.left, isEager)
    case .bigUnion(let union):
      guard union.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate the nonenumerable set:\nUNION(\(try union.base.checkedPrinted()))")
      }
      return nil
    default: return nil
    }
  }

  fileprivate static func openElementStream(_ value: Value) throws -> ElementStream {
    switch value {
    case .set(let set):
      try normalize(set)
      return ListStream(set.elements)
    case .interval(let interval): return IntervalStream(interval)
    case .filtered(let set):
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return FilterStream(set, try openElementStream(set.base))
    case .union(let pair):
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(try pair.left.checkedPrinted())\nand T:\n\(try pair.right.checkedPrinted())\nare not both enumerable"
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      return ConcatenatedStream(try openElementStream(pair.left), try openElementStream(pair.right))
    case .intersection(let pair):
      let isLeftDrawn = pair.left.isEnumerable
      let drawn = isLeftDrawn ? pair.left : pair.right
      let other = isLeftDrawn ? pair.right : pair.left
      return SelectedStream(try openElementStream(drawn), other, true)
    case .difference(let pair):
      return SelectedStream(try openElementStream(pair.left), pair.right, false)
    case .bigUnion(let union):
      let base = try openElementStream(union.base)
      let stream = UnionedStream(union, base, nil)
      stream.part = try stream.openNextMember()
      return stream
    default:
      return ListStream(try value.enumerate())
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
      guard interval.low <= interval.high else { return false }
      for number in interval.low...interval.high {
        if try visit(.integer(number)) { return true }
      }
      return false
    case .filtered(let set):
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate { x \\in S : p(x) } when S:\n\(try set.base.checkedPrinted())\nis not enumerable"
        )
      }
      return try visitOpenedElement(set.base, opened) { element in
        try set.accepts(element) && visit(element)
      }
    case .union(let pair):
      let cup: (OpenedStream?, OpenedStream?)
      if case .cup(let left, let right) = opened {
        cup = (left, right)
      } else {
        cup = (nil, nil)
      }
      return try visitOpenedElement(pair.left, cup.0, visit)
        || visitOpenedElement(pair.right, cup.1, visit)
    case .intersection(let pair):
      let isLeftDrawn = pair.left.isEnumerable
      let drawn = isLeftDrawn ? pair.left : pair.right
      let other = isLeftDrawn ? pair.right : pair.left
      return try visitOpenedElement(drawn, opened) { element in
        try StreamedElements.isElement(element, in: other) && visit(element)
      }
    case .difference(let pair):
      return try visitOpenedElement(pair.left, opened) { element in
        try StreamedElements.isElement(element, in: pair.right) ? true : visit(element)
      }
    case .bigUnion(let union):
      let stream: ElementStream
      if case .stream(let openedStream) = opened {
        stream = openedStream
      } else {
        stream = try openElementStream(value)
        _ = union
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
}
