import Foundation

func isContiguousIntegerDomain(_ domain: Value) -> Bool {
  switch domain {
  case .interval: return true
  case .set(let set):
    try? set.normalize()
    guard set.elements.count >= 2,
      case .integer(let first) = set.elements.first,
      case .integer(let last) = set.elements.last
    else { return false }
    return Int64(last) - Int64(first) + 1 == Int64(set.elements.count)
  default: return false
  }
}

final class TupleValue {
  let elements: [Value]

  init(_ elements: [Value]) { self.elements = elements }
}

final class RecordValue {
  // Mutated only while normalizing, before this value is shared.
  @exclusivity(unchecked) private(set) var names: [InternedString]
  @exclusivity(unchecked) private(set) var values: [Value]
  @exclusivity(unchecked) private(set) var isNormalized: Bool

  init(names: [InternedString], values: [Value], isNormalized: Bool) {
    self.names = names
    self.values = values
    self.isNormalized = isNormalized
  }

  func normalize() {
    guard !isNormalized else { return }
    let order = names.indices.sorted { names[$0].compare(names[$1]) < 0 }
    names = order.map { names[$0] }
    values = order.map { values[$0] }
    isNormalized = true
  }

  func get(_ name: InternedString) -> Value? {
    names.firstIndex { $0 === name }.map { values[$0] }
  }
}

final class FunctionValue {
  /// The domain when it is an interval, in which case `domain` is empty.
  let interval: Interval?
  // Mutated only while normalizing, before this value is shared.
  // Mutated only while normalizing, before this value is shared.
  @exclusivity(unchecked) private var storedDomain: [Value]
  // Mutated only while normalizing, before this value is shared.
  @exclusivity(unchecked) private var storedValues: [Value]
  // Mutated only while normalizing, before this value is shared.
  @exclusivity(unchecked) private var storedIsNormalized: Bool
  @exclusivity(unchecked) private var overlayBase: FunctionValue?
  @exclusivity(unchecked) private var overlayRight: FunctionValue?

  var domain: [Value] {
    materializeOverlay()
    return storedDomain
  }

  var values: [Value] {
    materializeOverlay()
    return storedValues
  }

  var isNormalized: Bool {
    materializeOverlay()
    return storedIsNormalized
  }

  init(interval: Interval, values: [Value]) {
    self.interval = interval
    storedDomain = []
    storedValues = values
    storedIsNormalized = true
  }

  init(domain: [Value], values: [Value], isNormalized: Bool) {
    interval = nil
    storedDomain = domain
    storedValues = values
    storedIsNormalized = isNormalized
  }

  private init(overlay left: FunctionValue, _ right: FunctionValue) {
    interval = nil
    storedDomain = []
    storedValues = []
    storedIsNormalized = false
    overlayBase = left
    overlayRight = right
  }

  static func combine(_ left: FunctionValue, _ right: FunctionValue) -> FunctionValue? {
    guard left.interval == nil, right.interval == nil else { return nil }
    return FunctionValue(overlay: left, right)
  }

  static func validateCombine(_ left: FunctionValue, _ right: FunctionValue) throws {
    let leftKeys = left.domainElements
    let rightKeys = right.domainElements
    var leftIndex = 0
    var rightIndex = 0
    while leftIndex < leftKeys.count && rightIndex < rightKeys.count {
      let leftKey = leftKeys[leftIndex]
      let rightKey = rightKeys[rightIndex]
      if try rightKey.isEqual(to: leftKey) {
        leftIndex += 1
        rightIndex += 1
        continue
      }
      let order: Int
      do {
        order = try leftKey.compare(rightKey)
      } catch {
        for key in rightKeys {
          for other in leftKeys where try key.isEqual(to: other) { return }
        }
        throw error
      }
      if order < 0 { leftIndex += 1 } else { rightIndex += 1 }
    }
  }

  private func materializeOverlay() {
    guard let base = overlayBase, let right = overlayRight else { return }
    var stack: [FunctionValue] = [right, base]
    var leaves: [FunctionValue] = []
    while let node = stack.popLast() {
      if let left = node.overlayBase, let nodeRight = node.overlayRight {
        stack.append(nodeRight)
        stack.append(left)
      } else {
        leaves.append(node)
      }
    }
    var entries: [(key: Value, value: Value, order: Int)] = []
    var order = 0
    for leaf in leaves {
      leaf.materializeOverlay()
      let keys = leaf.storedDomain
      let items = leaf.storedValues
      for index in 0..<min(keys.count, items.count) {
        entries.append((keys[index], items[index], order))
        order += 1
      }
    }
    let rawEntries = entries
    var isSorted = true
    entries.sort { left, right in
      let leftIsModel = if case .model = left.key { true } else { false }
      let rightIsModel = if case .model = right.key { true } else { false }
      if leftIsModel != rightIsModel {
        isSorted = false
        return left.order < right.order
      }
      if let comparison = try? left.key.compare(right.key) {
        return comparison == 0 ? left.order < right.order : comparison < 0
      }
      isSorted = false
      return left.order < right.order
    }
    if !isSorted {
      var keys: [Value] = []
      var items: [Value] = []
      for entry in rawEntries {
        var isDuplicate = false
        for existing in keys where (try? existing.isEqual(to: entry.key)) == true {
          isDuplicate = true
          break
        }
        if !isDuplicate {
          keys.append(entry.key)
          items.append(entry.value)
        }
      }
      storedDomain = keys
      storedValues = items
      storedIsNormalized = isSorted
    } else {
      var keys: [Value] = []
      var items: [Value] = []
      keys.reserveCapacity(entries.count)
      items.reserveCapacity(entries.count)
      for entry in entries {
        if let last = keys.last, (try? last.compare(entry.key)) == 0 { continue }
        keys.append(entry.key)
        items.append(entry.value)
      }
      storedDomain = keys
      storedValues = items
      storedIsNormalized = true
    }
    overlayBase = nil
    overlayRight = nil
  }

  var domainElements: [Value] {
    guard let interval else { return domain }
    return interval.isEmpty ? [] : (interval.low...interval.high).map { .integer($0) }
  }

  var domainValue: Value {
    if let interval { return .interval(interval) }
    return .set(EnumeratedSet(domain, isNormalized: isNormalized))
  }

  func normalize() throws {
    materializeOverlay()
    guard !storedIsNormalized else { return }
    var keys = storedDomain
    var items = storedValues
    if keys.count > 1 {
      for index in 1..<keys.count {
        let first = keys[0]
        let key = keys[index]
        if try key.compare(first) < 0 {
          keys[0] = key
          keys[index] = first
          items.swapAt(0, index)
        }
      }
      for index in 2..<keys.count {
        let key = keys[index]
        let value = items[index]
        var position = index
        while position > 0, try key.compare(keys[position - 1]) < 0 {
          keys[position] = keys[position - 1]
          items[position] = items[position - 1]
          position -= 1
        }
        keys[position] = key
        items[position] = value
      }
      for index in 1..<keys.count where try keys[index - 1].compare(keys[index]) == 0 {
        throw EvaluationError(
          "The value\n\(keys[index])\noccurs multiple times in the function domain.")
      }
    }
    storedDomain = keys
    storedValues = items
    storedIsNormalized = true
  }

  func select(_ argument: Value) throws -> Value? {
    if let interval {
      guard case .integer(let number) = argument else {
        throw EvaluationError(
          "Attempted to apply function with integer domain to the non-integer argument \(argument.printed)"
        )
      }
      guard number >= interval.low, number <= interval.high else { return nil }
      return values[Int(number) - Int(interval.low)]
    }
    if isNormalized, domain.count >= 32 {
      var low = 0
      var high = domain.count - 1
      while low <= high {
        let middle = (low + high) / 2
        let order = try domain[middle].compare(argument)
        if order == 0 { return values[middle] }
        if order < 0 { low = middle + 1 } else { high = middle - 1 }
      }
      return nil
    }
    for (key, value) in zip(domain, values) where try key.isEqual(to: argument) { return value }
    return nil
  }

  func replacing(_ index: Int, with value: Value) -> FunctionValue {
    var updated = values
    updated[index] = value
    if let interval { return FunctionValue(interval: interval, values: updated) }
    return FunctionValue(domain: domain, values: updated, isNormalized: isNormalized)
  }
}

struct Update {
  let path: ArraySlice<Value>
  let value: Value
}

final class LambdaFunction {
  let bounds: [Bound]
  let domains: [Value]
  let closure: Closure
  let location: Location?
  // Lambda updates are confined to one checker thread.
  @exclusivity(unchecked) private(set) var updates: [Update] = []
  // Mutated only while normalizing, before this value is shared.
  private(set) var isRecursive = false
  @exclusivity(unchecked) private var storedConverted: FunctionValue?
  var converted: FunctionValue? {
    get { storedConverted }
    set { storedConverted = newValue }
  }
  /// The context of the body, which for a recursive function also binds its own name.
  private(set) var context: Context?

  init(bounds: [Bound], domains: [Value], closure: Closure, location: Location? = nil) {
    self.bounds = bounds
    self.domains = domains
    self.closure = closure
    self.location = location
    context = closure.context
  }

  func makeRecursive(_ name: Symbol) {
    isRecursive = true
    context = Context(name, .value(.lambda(self)), context)
  }

  func adding(_ update: Update) -> LambdaFunction {
    let copy = LambdaFunction(bounds: bounds, domains: domains, closure: closure, location: location)
    copy.context = context
    copy.isRecursive = isRecursive
    copy.updates = updates + [update]
    return copy
  }

  var parameterCount: Int {
    bounds.reduce(0) { $0 + ($1.isTuple ? 1 : $1.symbols.count) }
  }

  private var parameterDomains: [Value] {
    zip(bounds, domains).flatMap { bound, domain in
      Array(repeating: domain, count: bound.isTuple ? 1 : bound.symbols.count)
    }
  }

  var domain: Value {
    if let converted { return converted.domainValue }
    return parameterCount == 1 ? domains[0] : .tupleSet(TupleSet(parameterDomains))
  }

  func matchUpdates(_ argument: Value) throws -> (replacement: Value?, suffixes: [Update]) {
    var suffixes: [Update] = []
    for update in updates.reversed() where try update.path.first!.isEqual(to: argument) {
      if update.path.count == 1 { return (update.value, suffixes.reversed()) }
      suffixes.append(Update(path: update.path.dropFirst(), value: update.value))
    }
    return (nil, suffixes.reversed())
  }

  func select(_ argument: Value) throws -> Value? {
    try evaluate(argument, isStrict: false, control: closure.control)
  }

  func apply(_ argument: Value, control: Control) throws -> Value {
    if let converted { return try Value.function(converted).apply(argument, control: control) }
    return try evaluate(argument, isStrict: true, control: control)!
  }

  private func evaluate(_ argument: Value, isStrict: Bool, control: Control) throws -> Value? {
    if let converted { return try converted.select(argument) }
    let match = try matchUpdates(argument)
    var result: Value
    if let replacement = match.replacement {
      result = replacement
    } else {
      guard let context = try bind(argument, isStrict: isStrict) else { return nil }
      result = try closure.evaluate(in: context, control: control)
    }
    for update in match.suffixes { result = try result.updating(update) }
    return result
  }

  /// Binds the parameters, or returns nil for an argument outside the domain.
  func bind(_ argument: Value, isStrict: Bool) throws -> Context? {
    var context = context
    func name() -> String { Value.lambda(self).printed }
    func mismatch(_ what: String, _ value: Value) -> EvaluationError {
      EvaluationError(
        "In applying the function\n\(name()),\nthe \(what) is:\n\(value.printed)\nwhich does not match its formal parameter.\n"
      )
    }
    func contains(_ domain: Value, _ element: Value) throws -> Bool {
      guard case .set(let set) = domain else { return try domain.contains(element) }
      if set.elements.count >= 32 {
        try set.normalize()
        var low = 0
        var high = set.elements.count
        while low < high {
          let middle = low + (high - low) / 2
          let order = try set.elements[middle].compare(element)
          if order == 0 { return true }
          if order < 0 { low = middle + 1 } else { high = middle }
        }
        return false
      }
      for candidate in set.elements where try candidate.isEqual(to: element) { return true }
      return false
    }
    func bindTuple(_ bound: Bound, _ value: Value, _ what: String) throws {
      guard let tuple = try value.toTuple(), tuple.elements.count == bound.symbols.count else {
        throw mismatch(what, value)
      }
      for (symbol, element) in zip(bound.symbols, tuple.elements) {
        context = Context(symbol, .value(element), context)
      }
    }
    if parameterCount == 1 {
      let domain = domains[0]
      let domainExpression = bounds.first?.domain
      let isIntervalDomain: Bool
      if case .interval = domain {
        isIntervalDomain = true
      } else if domainExpression?.symbol?.name == ".." {
        isIntervalDomain = true
      } else if domainExpression?.operation == .union {
        isIntervalDomain = isContiguousIntegerDomain(domain)
      } else {
        isIntervalDomain = false
      }
      if isIntervalDomain, case .integer = argument {
      } else if isIntervalDomain, case .string = argument {
        guard isStrict else { return nil }
        throw EvaluationError(
          "Attempted to apply function with integer domain to the non-integer argument \(argument.printed)"
        )
      } else if isIntervalDomain, case .model = argument {
        guard isStrict else { return nil }
        throw EvaluationError(
          "Attempted to apply function with integer domain to the non-integer argument \(argument.printed)"
        )
      }
      guard try contains(domain, argument) else {
        guard isStrict else { return nil }
        let newline = closure.body.level >= .action ? "" : "\n"
        if closure.body.level >= .action, let location { closure.evaluator.dropTrace(location) }
        throw EvaluationError(
          "In applying the function\n\(name()),\nthe first argument is:\n\(argument.printed)\(newline)which is not in its domain.\n"
        )
      }
      if bounds[0].isTuple {
        try bindTuple(bounds[0], argument, "first argument")
      } else {
        context = Context(bounds[0].symbols[0], .value(argument), context)
      }
      return context
    }
    guard let tuple = try argument.toTuple() else {
      throw mismatch("argument list", argument)
    }
    let isLazyDomain = domains.contains { (try? $0.isFinite()) != true }
    func missingDomain() -> EvaluationError {
      if isLazyDomain {
        return mismatch("argument list", argument)
      }
      return EvaluationError(
        "Attempted to apply function:\n\(name())\nto argument \(argument.printed), which is not in the domain of the function."
      )
    }
    guard tuple.elements.count >= parameterCount else {
      throw missingDomain()
    }
    var position = 0
    for (bound, domain) in zip(bounds, domains) {
      for symbol in bound.isTuple ? [bound.symbols[0]] : bound.symbols {
        guard position < tuple.elements.count else {
          throw EvaluationError(
            "Index \(position) out of bounds for length \(tuple.elements.count)")
        }
        let element = tuple.elements[position]
        position += 1
        guard try contains(domain, element) else {
          guard isStrict else { return nil }
          let domainText = bound.isTuple ? "its domain" : "the function's domain \(self.domain)"
          throw EvaluationError(
            "In applying the function\n\(name()),\nthe argument number \(position) is:\n\(element.printed)\nwhich is not in \(domainText).\n"
          )
        }
        if bound.isTuple {
          try bindTuple(bound, element, "argument number \(position)")
        } else {
          context = Context(symbol, .value(element), context)
        }
      }
    }
    if tuple.elements.count != parameterCount {
      guard isStrict else { return nil }
      throw missingDomain()
    }
    return context
  }

  /// Evaluates the function at every argument once and keeps the result.
  func convert() throws -> FunctionValue {
    try convertBody()
  }

  func convertFingerprinted() throws -> FunctionValue {
    do {
      return try convertBody()
    } catch let error as EvaluationError {
      throw error.fingerprinted()
    }
  }

  private func convertBody() throws -> FunctionValue {
    if let converted { return converted }
    let result: FunctionValue
    if parameterCount == 1, case .interval(let interval) = domains[0] {
      result = FunctionValue(
        interval: interval, values: try domains[0].enumerate().map { try evaluateBase($0) })
    } else {
      for domain in domains where !domain.isEnumerable {
        _ = try domain.size()
        throw EvaluationError("The domains of formal parameters must be enumerable.")
      }
      func domainElements(_ domain: Value) throws -> [Value] {
        if case .difference = domain { return try domain.enumerateNormalized() }
        return try EnumeratedSet.sort(StreamedElements.collect(domain))
      }
      if parameterCount == 1 {
        let arguments = try domainElements(domains[0])
        result = FunctionValue(
          domain: arguments, values: try arguments.map { try evaluateBase($0) },
          isNormalized: true)
      } else {
        let lists = try parameterDomains.map(domainElements)
        var arguments: [Value] = []
        try Value.forEachCombination(Array(lists.reversed())) {
          arguments.append(.tuple(TupleValue(Array($0.reversed()))))
          return true
        }
        result = FunctionValue(
          domain: arguments, values: try arguments.map { try evaluateBase($0) },
          isNormalized: false)
      }
    }
    try result.normalize()
    var updated = Value.function(result)
    for update in updates { updated = try updated.updating(update) }
    guard case .function(let function) = updated else { return result }
    storedConverted = function
    return function
  }

  private func evaluateBase(_ argument: Value) throws -> Value {
    guard let context = try bind(argument, isStrict: true) else {
      throw EvaluationError("The value \(argument) is not in the function's domain.")
    }
    if let location {
      return try closure.evaluator.nest(location) { try closure.evaluate(in: context) }
    }
    return try closure.evaluate(in: context)
  }

  var lambdaDescription: String {
    let parameters = zip(bounds, domains).map { bound, domain in
      let names = bound.symbols.map(\.name).joined(separator: ", ")
      let shown = bound.isTuple ? "<<\(names)>>" : (bound.symbols.first?.name ?? names)
      return shown + " \\in \(domain)"
    }
    let body: String
    switch closure.body.operation {
    case .numeral, .decimal, .string: body = closure.body.text
    default: body = closure.body.location.description
    }
    return "[\(parameters.joined(separator: ", ")) |-> <expression \(body)>]"
  }
}

final class OperatorValue {
  let definition: OperatorDefinition
  let closure: Closure

  init(definition: OperatorDefinition, closure: Closure) {
    self.definition = definition
    self.closure = closure
  }

  func apply(_ arguments: [Value], control: Control) throws -> Value {
    try apply(BuiltinArguments(arguments), control: control)
  }

  func apply(_ arguments: BuiltinArguments, control: Control) throws -> Value {
    guard arguments.count == definition.parameters.count else {
      throw EvaluationError(
        "Applying the operator \(Value.operation(self).printed) with wrong number of arguments.")
    }
    if let builtin = definition.builtin { return try builtin(arguments) }
    var context = closure.context
    for (parameter, argument) in zip(definition.parameters, arguments) {
      context = Context(parameter, .value(argument), context)
    }
    return try closure.evaluate(in: context, control: control)
  }
}

extension Value {
  func toTuple() throws -> TupleValue? {
    switch self {
    case .set(let set):
      try set.normalize()
      return nil
    case .tuple(let tuple): return tuple
    case .record(let record): return record.names.isEmpty ? TupleValue([]) : nil
    case .function(let function):
      if let interval = function.interval {
        return interval.low == 1 || interval.isEmpty ? TupleValue(function.values) : nil
      }
      var elements = [Value?](repeating: nil, count: function.values.count)
      for (key, value) in zip(function.domain, function.values) {
        guard case .integer(let number) = key, number > 0, number <= elements.count,
          elements[Int(number) - 1] == nil
        else { return nil }
        elements[Int(number) - 1] = value
      }
      return TupleValue(elements.map { $0! })
    case .lambda(let lambda):
      guard lambda.parameterCount == 1 else { return nil }
      let domain = lambda.domains[0]
      if case .interval(let interval) = domain {
        guard interval.low == 1 || interval.isEmpty else { return nil }
      } else {
        guard domain.isEnumerable else {
          throw EvaluationError(
            "To convert a function of form [x \\in S |-> f(x)] to a tuple, the set S must be enumerable."
          )
        }
        for (index, element) in try domain.enumerateNormalized().enumerated() {
          guard case .integer(let number) = element, Int(number) == index + 1 else { return nil }
        }
      }
      return TupleValue(try lambda.convert().values)
    default: return nil
    }
  }

  func toRecord() throws -> RecordValue? {
    switch self {
    case .record(let record): return record
    case .tuple(let tuple):
      return tuple.elements.isEmpty ? RecordValue(names: [], values: [], isNormalized: true) : nil
    case .function, .lambda:
      guard let function = try toFunction(), function.interval == nil else { return nil }
      try function.normalize()
      var names: [InternedString] = []
      for key in function.domain {
        guard case .string(let name) = key else { return nil }
        names.append(name)
      }
      return RecordValue(names: names, values: function.values, isNormalized: true)
    default: return nil
    }
  }

  func toFunction() throws -> FunctionValue? {
    switch self {
    case .set(let set):
      try set.normalize()
      return nil
    case .function(let function): return function
    case .tuple(let tuple):
      return FunctionValue(
        interval: Interval(1, Int32(tuple.elements.count)), values: tuple.elements)
    case .record(let record):
      record.normalize()
      return FunctionValue(
        domain: record.names.map { .string($0) }, values: record.values, isNormalized: true)
    case .lambda(let lambda):
      if !lambda.isRecursive, lambda.domains.allSatisfy(\.isReducible) {
        return try lambda.convertFingerprinted()
      }
      return try lambda.convert()
    default: return nil
    }
  }

  func apply(_ argument: Value, control: Control = []) throws -> Value {
    try argument.normalizeDeeply()
    switch self {
    case .tuple(let tuple):
      guard case .integer(let index) = argument else {
        throw EvaluationError(
          "Attempted to access tuple at a non integral index: \(argument.printed)"
        ).fingerprinted()
      }
      guard index > 0, index <= tuple.elements.count else {
        throw EvaluationError(
          "Attempted to access index \(index) of tuple\n\(printed)\nwhich is out of bounds."
        ).fingerprinted()
      }
      return tuple.elements[Int(index) - 1]
    case .record(let record):
      guard case .string(let name) = argument else {
        throw EvaluationError(
          "Attempted to access record by a non-string argument: \(argument.printed)"
        ).fingerprinted()
      }
      guard let value = record.get(name) else {
        throw EvaluationError(
          "Attempted to access nonexistent field '\(name.text)' of record\n\(printed)"
        ).fingerprinted()
      }
      return value
    case .lambda(let lambda): return try lambda.apply(argument, control: control)
    default:
      guard case .function(let function) = self else {
        throw EvaluationError("A non-function (\(kindDescription)) was applied as a function.")
      }
      guard let value = try function.select(argument) else {
        if function.interval != nil {
          throw EvaluationError(
            "In applying the function\n\(printed),\nthe first argument is:\n\(argument.printed)\nwhich is not in its domain.\n"
          )
        }
        throw EvaluationError(
          "Attempted to apply function:\n\(printed)\nto argument \(argument.printed), which is not in the domain of the function."
        )
      }
      return value
    }
  }

  /// The value at an argument, or nil when `EXCEPT` should ignore it.
  func select(_ argument: Value) throws -> Value? {
    try argument.normalizeDeeply()
    switch self {
    case .tuple(let tuple):
      guard case .integer(let index) = argument else {
        throw EvaluationError(
          "Attempted to access tuple at a non integral index: \(argument.printed)"
        ).fingerprinted()
      }
      return index > 0 && index <= tuple.elements.count ? tuple.elements[Int(index) - 1] : nil
    case .record(let record):
      guard case .string(let name) = argument else {
        throw EvaluationError(
          "Attempted to access record by a non-string argument: \(argument.printed)"
        ).fingerprinted()
      }
      return record.get(name)
    case .function(let function): return try function.select(argument)
    case .lambda(let lambda):
      if lambda.parameterCount == 1 {
        let domain = lambda.domains[0]
        let isIntervalDomain: Bool
        if case .interval = domain {
          isIntervalDomain = true
        } else {
          isIntervalDomain = lambda.bounds.first?.domain?.symbol?.name == ".."
        }
        if isIntervalDomain, case .integer = argument {} else if isIntervalDomain {
          throw EvaluationError(
            "Attempted to apply function with integer domain to the non-integer argument \(argument.printed)"
          )
        }
      }
      return try lambda.select(argument)
    default:
      try normalizeDeeply()
      let error = EvaluationError(
        "Attempted to apply EXCEPT construct to the value \(printed).")
      if case .filtered = self { throw error }
      throw error.fingerprinted()
    }
  }

  func updating(_ update: Update) throws -> Value {
    guard let key = update.path.first else { return update.value }
    let rest = Update(path: update.path.dropFirst(), value: update.value)
    switch self {
    case .tuple(let tuple):
      guard case .integer(let index) = key else {
        EvaluationError.reporter.warn(Code.wrongTupleFieldName, [key.printed])
        return update.value
      }
      guard index > 0, index <= tuple.elements.count else { return self }
      var elements = tuple.elements
      elements[Int(index) - 1] = try elements[Int(index) - 1].updating(rest)
      return .tuple(TupleValue(elements))
    case .record(let record):
      guard case .string(let name) = key else {
        EvaluationError.reporter.warn(Code.wrongRecordFieldName, [key.printed])
        return update.value
      }
      guard let index = record.names.firstIndex(where: { $0 === name }) else { return self }
      var values = record.values
      values[index] = try values[index].updating(rest)
      return .record(
        RecordValue(names: record.names, values: values, isNormalized: record.isNormalized))
    case .function(let function):
      if let interval = function.interval {
        guard case .integer(let number) = key, number >= interval.low, number <= interval.high
        else { return self }
        let index = Int(number) - Int(interval.low)
        return .function(function.replacing(index, with: try function.values[index].updating(rest)))
      }
      for (index, candidate) in function.domain.enumerated()
      where try key.isEqual(to: candidate) {
        return .function(function.replacing(index, with: try function.values[index].updating(rest)))
      }
      return self
    case .lambda(let lambda):
      if let converted = lambda.converted { return try Value.function(converted).updating(update) }
      return .lambda(lambda.adding(update))
    default:
      throw EvaluationError("Attempted to apply EXCEPT construct to the value \(printed).")
    }
  }


  func getDomain() throws -> Value {
    switch self {
    case .tuple(let tuple): return .interval(Interval(1, Int32(tuple.elements.count)))
    case .record(let record):
      return .set(
        EnumeratedSet(record.names.map { .string($0) }, isNormalized: record.isNormalized))
    case .function(let function):
      try function.normalize()
      return function.domainValue
    case .lambda(let lambda):
      if lambda.bounds.allSatisfy({ !$0.isTuple }), lambda.domain.isReducible {
        _ = try lambda.convert()
      }
      let domain = lambda.domain
      if case .set(let set) = domain { try set.normalize() }
      return domain
    default:
      throw EvaluationError(
        "Attempted to apply the operator DOMAIN to a non-function\n(\(kindDescription))")
    }
  }
}
