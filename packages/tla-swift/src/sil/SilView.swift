import Foundation

/// A value as the program has it.
indirect enum SilShown {
  /// A floating-point number. A Float prints fewer digits than the same number as a Double.
  case fraction(Double, isFloat: Bool)
  /// How the model writes a number, a string, a Boolean or something without a type.
  case plain(Value)
  case unsigned(UInt64)
  case missing
  case choice(name: String, raw: SilRawValue?, payload: [SilShownField])
  case array([SilShown])
  case set([SilShown])
  /// JSONEncoder writes an object only where the keys are strings or integers.
  case dictionary([(key: SilShown, value: SilShown)], isObject: Bool)
  case structure([SilShownField])
  case range(SilShown, SilShown)
  /// An object that holds itself.
  case repeated(String)
}

struct SilShownField {
  /// Nil for a part of a tuple or payload that has no name.
  let name: String?
  let value: SilShown
}

enum SilRawValue {
  case string(String)
  case number(Int)
}

/// Turns states and steps of the model into those of the program.
struct SilView {
  struct Action {
    /// How the step is called, such as `buy (call 1) starts`.
    var label: String
    /// Where the arguments go in the label.
    let name: String
    let parameters: [String]
    var names: [String] = []
    let result: String?
    /// Whether the step only tries the values of a rule or contract.
    var isTrial = false
  }

  let nominals: SilNominals
  /// The type that the rules take, if any.
  let state: String?
  struct Global {
    let name: String
    let field: String
    let type: String
    /// The field that says whether Swift has computed the value yet.
    var mark: String?
  }
  let globals: [Global]
  /// The enum case that each constant of a symmetry stands for.
  let symmetricCases: [String: (type: String, name: String)]
  let rawValues: [String: [String: SilRawValue]]
  let isScheduled: Bool
  let textMode: SwiftTextMode
  var actions: [String: Action] = [:]
  /// Whether every step of a trace is a call that a contract judges.
  var hasContracts = false
  /// The recorded calls that hold a value of another type.
  var wrongValues: [Int: String] = [:]

  // MARK: States

  /// The variables of the program in a state, and what overlapping calls do.
  func fields(_ record: StateRecord) throws -> [SilShownField] {
    var values: [String: Value] = [:]
    for (name, value) in zip(record.names, record.values) { values[name.text] = value }
    let heap = try values["H"].flatMap(getSequenceElements)
    var fields: [SilShownField] = []
    if let state, let value = values["state"] {
      let shown = try resolve(value, state, heap)
      if case .structure(let own) = shown, !own.isEmpty {
        fields += own
      } else {
        fields.append(SilShownField(name: "state", value: shown))
      }
    }
    if let memory = values["G"] {
      for global in globals {
        guard let value = try readField(memory, global.field) else { continue }
        if let mark = global.mark, case .number(SilMark.waiting)? = try readField(memory, mark) {
          continue
        }
        let isTaken = fields.contains { $0.name == global.name }
        fields.append(
          SilShownField(
            name: isTaken ? "global \(global.name)" : global.name,
            value: try resolve(value, global.type, heap)))
      }
    }
    func add(_ name: String, _ value: SilShown) {
      let isTaken = fields.contains { $0.name == name }
      fields.append(SilShownField(name: isTaken ? "calls \(name)" : name, value: value))
    }
    if let tasks = values["SilTasks"] {
      add("running", .array(try findRunning(tasks).map { .plain(.string(TlaString.get($0))) }))
    }
    if let calls = values["SilCalls"], let returned = try readField(calls, "returned") {
      let texts = try toFiniteSet(returned).elements.map { try describeReturn($0, heap) }
      add("returned", .array(texts.sorted().map { .plain(.string(TlaString.get($0))) }))
    }
    if let children = values["SilChildren"], let count = try countChildren(children), count > 0 {
      add("childTasks", .plain(.number(count)))
    }
    if let tried = values["tried"], try fields.isEmpty || !isEmpty(tried) {
      add("tried", try resolve(tried, "", heap))
    }
    return fields
  }

  /// The variables whose first value Swift has not computed in a state.
  func waiting(_ record: StateRecord) throws -> [String] {
    guard let index = record.names.firstIndex(where: { $0.text == "G" }) else { return [] }
    return try globals.filter { global in
      guard let mark = global.mark,
        case .number(SilMark.waiting)? = try readField(record.values[index], mark)
      else { return false }
      return true
    }.map(\.name)
  }

  private func findRunning(_ tasks: Value) throws -> [String] {
    guard isFunctionValue(tasks) else { return [] }
    let function = try toFiniteFunction(tasks)
    var running: [String] = []
    for position in 0..<function.domain.length {
      guard case .string(let name) = function.domain[position],
        let slots = try getSequenceElements(function.range[position])
      else { continue }
      for slot in 0..<slots.length {
        guard let stack = try readField(slots[slot], "stack"), try !isEmpty(stack) else { continue }
        running.append("\(silWritten(name.text)) (call \(slot + 1))")
      }
    }
    return running
  }

  private func countChildren(_ children: Value) throws -> Int? {
    guard let held = try readField(children, "held"), let loose = try readField(children, "loose"),
      isFunctionValue(held), isFunctionValue(loose)
    else { return nil }
    let tasks = try toFiniteFunction(held).range
    let waiting = try (0..<tasks.length).filter { index in
      try readField(tasks[index], "stack").map { try !isEmpty($0) } ?? false
    }.count
    let counts = try toFiniteFunction(loose).range
    return (0..<counts.length).reduce(waiting) { sum, index in
      if case .number(let count) = counts[index] { return sum + Int(count) }
      return sum + 1
    }
  }

  /// `<<<<name, slot, arguments>>, <<"ret", value>>>>` as `buy() returns TRUE`.
  private func describeReturn(_ call: Value, _ heap: ValueArray?) throws -> String {
    guard let parts = try getSequenceElements(call), parts.length == 2,
      let identity = try getSequenceElements(parts[0]), identity.length == 3,
      let end = try getSequenceElements(parts[1]), end.length == 2,
      case .string(let name) = identity[0], case .string(let kind) = end[0],
      let arguments = try getSequenceElements(identity[2])
    else { return try formatValue(call) }
    let action = actions.values.first { $0.name == name.text }
    let shown = try (0..<arguments.length).map { index in
      try format(
        resolve(
          arguments[index],
          action.flatMap { index < $0.parameters.count ? $0.parameters[index] : nil } ?? "", heap))
    }
    let head = "\(silWritten(name.text))(\(shown.joined(separator: ", ")))"
    let isVoid = action?.result == nil || action?.result == "()"
    if kind.text == "ret" {
      return isVoid
        ? "\(head) returns"
        : "\(head) returns \(try format(resolve(end[1], action?.result ?? "", heap)))"
    }
    return "\(head) throws \(try format(resolve(end[1], "", heap)))"
  }

  /// The label of a step, with the arguments as the program writes them.
  func label(_ name: String, _ arguments: [Value]) throws -> String {
    guard let action = actions[name] else {
      let shown = try arguments.map { try format(resolve($0, "", nil)) }
      return silWritten(name) + (shown.isEmpty ? "" : "(\(shown.joined(separator: ", ")))")
    }
    let shown = try arguments.enumerated().map { index, value in
      let type = index < action.parameters.count ? action.parameters[index] : ""
      return try format(resolve(value, type, nil))
    }
    let label = silWritten(action.label)
    guard !shown.isEmpty else { return label }
    let values = "(\(shown.joined(separator: ", ")))"
    // The label of an async call goes on after the name, as in `buy (call 1) starts`.
    guard let mark = label.firstIndex(of: " ") else { return label + values }
    return "\(label[..<mark])\(values)\(label[mark...])"
  }

  // MARK: Values

  /// Without a type, and for a value that doesn't fit its type, the model's own form says the most.
  func resolve(
    _ value: Value, _ type: String, _ heap: ValueArray?, within: [Int] = []
  ) throws -> SilShown {
    let named = canonicalType(type)
    // A closure is a table, and what it holds names itself.
    let type = named.contains(" -> ") ? "" : named
    func part(_ value: Value, _ type: String) throws -> SilShown {
      try resolve(value, type, heap, within: within)
    }
    switch value {
    case .number(let number):
      if let nominal = nominals[type], nominal.kind == .object {
        return try showObject(Int(number), type, heap, within: within)
      }
      if type == "String.Index", textMode != .units {
        return .plain(.number(SwiftTextIndex(code: Int(number)).place))
      }
      if number < 0, type.hasPrefix("UInt"), let width = integerBitWidth(type) {
        return .unsigned(
          width == 64
            ? UInt64(bitPattern: Int64(number)) : UInt64(Int64(number) + (1 << Int64(width))))
      }
      return .plain(value)
    case .string(let text) where silFractionTypes.contains(type):
      guard let number = Double(text.text) else { return .plain(value) }
      return .fraction(number, isFloat: type == "Float")
    case .boolean, .string: return .plain(value)
    default: break
    }
    if type == "Hasher" { return .plain(.object(try createModelValue("Hasher()"))) }
    if isSilMutex(type), let guarded = silArguments(type).first,
      let inside = try readField(value, "value")
    {
      return try part(inside, guarded)
    }
    if type.hasPrefix("Optional<"), let wrapped = silArguments(type).first {
      switch try readCase(value) {
      case ("none", nil)?: return .missing
      case ("some", let inside?)?: return try part(inside, wrapped)
      default: return .plain(value)
      }
    }
    if type.hasPrefix("Array<") || type.hasPrefix("ArraySlice<")
      || type.hasPrefix("ContiguousArray<"), let element = silArguments(type).first,
      let items = try getSequenceElements(value)
    {
      return .array(try items.map { try part($0, element) })
    }
    if type.hasPrefix("Set<"), let element = silArguments(type).first, isSetValue(value) {
      return .set(try toFiniteSet(value).elements.map { try part($0, element) })
    }
    if type.hasPrefix("Dictionary<"), isFunctionValue(value) {
      let types = silArguments(type)
      guard types.count == 2 else { return .plain(value) }
      let function = try toFiniteFunction(value)
      return .dictionary(
        try (0..<function.domain.length).map {
          (try part(function.domain[$0], types[0]), try part(function.range[$0], types[1]))
        }, isObject: types[0] == "String" || integerBitWidth(types[0]) != nil)
    }
    if type.hasPrefix("Range<") || type.hasPrefix("ClosedRange<"),
      let bound = silArguments(type).first, let lower = try readField(value, "lowerBound"),
      let upper = try readField(value, "upperBound")
    {
      return .range(try part(lower, bound), try part(upper, bound))
    }
    if type.hasPrefix("("), type.hasSuffix(")") {
      guard let items = try getSequenceElements(value) else { return .plain(value) }
      return .structure(try makeParts(items, tupleParts(type), part))
    }
    if let nominal = nominals[type] { return try showNominal(value, nominal, part) }
    // A value of a protocol type, or one without a type, names what it holds.
    guard let (name, inside) = try readCase(value) else {
      return type.isEmpty ? try showParts(value, part) : .plain(value)
    }
    if name == "none", inside == nil { return .missing }
    if name == "some", let inside { return try part(inside, "") }
    if let inside, nominals[name] != nil || silScalarNames.contains(name) {
      return try part(inside, name)
    }
    // A stand-in such as "another error" has nothing inside.
    let isStandIn = name.contains(" ")
    let payload =
      try isStandIn ? [] : inside.map { [SilShownField(name: nil, value: try part($0, ""))] } ?? []
    return .choice(name: silWritten(name), raw: nil, payload: payload)
  }

  private func showParts(
    _ value: Value, _ part: (Value, String) throws -> SilShown
  ) throws -> SilShown {
    if isSetValue(value) {
      return .set(try toFiniteSet(value).elements.map { try part($0, "") })
    }
    guard isFunctionValue(value) else { return .plain(value) }
    if let items = try getSequenceElements(value) {
      return .array(try items.map { try part($0, "") })
    }
    let function = try toFiniteFunction(value)
    let entries = (0..<function.domain.length).map { (function.domain[$0], function.range[$0]) }
    let fields = try entries.compactMap { key, value -> SilShownField? in
      guard case .string(let name) = key else { return nil }
      return SilShownField(name: silWritten(name.text), value: try part(value, ""))
    }
    if fields.count == entries.count { return .structure(fields) }
    return .dictionary(try entries.map { (try part($0, ""), try part($1, "")) }, isObject: false)
  }

  private func showNominal(
    _ value: Value, _ nominal: SilNominal, _ part: (Value, String) throws -> SilShown
  ) throws -> SilShown {
    switch nominal.kind {
    case .object: return .plain(value)
    case .structure:
      let fields = try nominal.fields.compactMap { field in
        try readField(value, field.name).map {
          SilShownField(name: silWritten(field.name), value: try part($0, field.type))
        }
      }
      return fields.count == nominal.fields.count ? .structure(fields) : .plain(value)
    case .enumeration:
      guard let (name, inside) = try readCase(value),
        let member = nominal.cases.first(where: { $0.name == name })
      else { return .plain(value) }
      let raw = rawValues[nominal.name]?[name]
      guard let inside, let payload = member.payload else {
        return .choice(name: silWritten(name), raw: raw, payload: [])
      }
      let parts = tupleParts("(\(payload))")
      if parts.count == 1, let label = parts[0].label, let items = try getSequenceElements(inside),
        items.length == 1
      {
        let value = try part(items[0], parts[0].type)
        return .choice(
          name: silWritten(name), raw: raw,
          payload: [SilShownField(name: silWritten(label), value: value)])
      }
      if parts.count > 1, let items = try getSequenceElements(inside) {
        return .choice(
          name: silWritten(name), raw: raw, payload: try makeParts(items, parts, part))
      }
      return .choice(
        name: silWritten(name), raw: raw,
        payload: [
          SilShownField(
            name: parts.first?.label.map(silWritten),
            value: try part(inside, parts.first?.type ?? ""))
        ])
    }
  }

  private func makeParts(
    _ items: ValueArray, _ parts: [(label: String?, type: String)],
    _ part: (Value, String) throws -> SilShown
  ) throws -> [SilShownField] {
    try (0..<items.length).map { index in
      let known = index < parts.count ? parts[index] : (label: nil, type: "")
      return SilShownField(
        name: known.label.map(silWritten), value: try part(items[index], known.type))
    }
  }

  private func showObject(
    _ place: Int, _ type: String, _ heap: ValueArray?, within: [Int]
  ) throws -> SilShown {
    guard let heap, (1...max(heap.length, 1)).contains(place), place <= heap.length else {
      return .plain(.number(place))
    }
    let object = heap[place - 1]
    var name = type
    if case .string(let made)? = try readField(object, "cls"), nominals[made.text] != nil {
      name = made.text
    }
    if within.contains(place) { return .repeated(silWritten(name)) }
    guard let nominal = nominals[name] else { return .plain(object) }
    return .structure(
      try nominal.fields.compactMap { field in
        try readField(object, field.name).map {
          SilShownField(
            name: silWritten(field.name),
            value: try resolve($0, field.type, heap, within: within + [place]))
        }
      })
  }

  // MARK: Text

  /// In TLA+, with an enum case as its name and `nil` for a missing value.
  func format(_ shown: SilShown) throws -> String {
    func record(_ fields: [SilShownField]) throws -> String {
      if fields.contains(where: { $0.name == nil }) {
        return "<<\(try fields.map { try format($0.value) }.joined(separator: ", "))>>"
      }
      return "["
        + (try fields.map { "\($0.name ?? "") |-> \(try format($0.value))" }.joined(separator: ", "))
        + "]"
    }
    switch shown {
    case .fraction(let number, let isFloat): return formatFraction(number, isFloat: isFloat)
    case .plain(let value): return try formatValue(value)
    case .unsigned(let number): return String(number)
    case .missing: return "nil"
    case .choice(let name, _, let payload):
      if payload.isEmpty { return "\"\(name)\"" }
      let inside =
        payload.count == 1 ? try format(payload[0].value) : try record(payload)
      return "[\(name) |-> \(inside)]"
    case .array(let items): return "<<\(try items.map(format).joined(separator: ", "))>>"
    case .set(let items):
      return "{\(try inOrder(items) { $0 }.map(\.text).joined(separator: ", "))}"
    case .dictionary(let entries, _):
      if entries.isEmpty { return "<<>>" }
      return "("
        + (try inOrder(entries) { $0.key }.map { "\($0.text) :> \(try format($0.item.value))" }
          .joined(separator: " @@ ")) + ")"
    case .structure(let fields): return fields.isEmpty ? "[]" : try record(fields)
    case .range(let lower, let upper): return "<<\(try format(lower)), \(try format(upper))>>"
    case .repeated(let type): return "\"the same \(type)\""
    }
  }

  /// Equal states print the same text, whatever order their sets were made in.
  private func inOrder<Item>(
    _ items: [Item], _ key: (Item) -> SilShown
  ) throws -> [(item: Item, text: String)] {
    try items.map { ($0, try format(key($0))) }.sorted { left, right in
      if let first = Double(left.1), let second = Double(right.1) { return first < second }
      return left.1 < right.1
    }
  }

  // MARK: Reading the model

  private func readField(_ value: Value, _ name: String) throws -> Value? {
    guard isFunctionValue(value) else { return nil }
    let function = try toFiniteFunction(value)
    for index in 0..<function.domain.length {
      if case .string(let key) = function.domain[index], key.text == name {
        return function.range[index]
      }
    }
    return nil
  }

  private func isEmpty(_ value: Value) throws -> Bool {
    try isFunctionValue(value) && toFiniteFunction(value).domain.length == 0
  }

  /// The parts of `[t |-> name]` and `[t |-> name, v |-> value]`.
  private func readCase(_ value: Value) throws -> (name: String, payload: Value?)? {
    guard isFunctionValue(value) else { return nil }
    let count = try toFiniteFunction(value).domain.length
    let name: String
    switch try readField(value, "t") {
    case .string(let text)?: name = text.text
    // The case of a symmetric enum is a constant.
    case .object(let object)? where object.kind == .modelValue:
      guard let member = symmetricCases[object.asModelValue.name.text] else { return nil }
      name = member.name
    default: return nil
    }
    let payload = try readField(value, "v")
    return count == (payload == nil ? 1 : 2) ? (name, payload) : nil
  }
}

let silFractionTypes: Set<String> = [
  "Double", "Float", "CGFloat", "TimeInterval", "Date", "Foundation.Date",
]
private let silScalarNames: Set<String> = [
  "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Bool",
  "String", "Character", "Double", "Float",
]

func formatFraction(_ number: Double, isFloat: Bool) -> String {
  isFloat ? Float(number).description : number.description
}

/// The raw values that the program gives the cases of its enums, by the name of the enum.
func readRawValues(_ source: String) -> [String: [String: SilRawValue]] {
  var found: [String: [String: SilRawValue]] = [:]
  for match in source.matches(of: #/\benum\s+(\w+)\s*:\s*(\w+)[^{]*\{/#) {
    let type = String(match.output.2)
    guard type == "String" || integerBitWidth(type) != nil else { continue }
    var values: [String: SilRawValue] = [:]
    var next = 0
    var depth = 1
    for line in source[match.range.upperBound...].split(separator: "\n") {
      if depth == 1 {
        for part in line.split(separator: ";") {
          let text = part.trimmingCharacters(in: .whitespaces)
          guard text.hasPrefix("case ") else { continue }
          for item in silSplit(String(text.dropFirst(5).prefix { $0 != "}" })) {
            let sides = item.components(separatedBy: "=").map {
              $0.trimmingCharacters(in: .whitespaces)
            }
            let name = sides[0].replacingOccurrences(of: "`", with: "")
            if type == "String" {
              let given = sides.count > 1 ? silBetween(sides[1], "\"", "\"") : nil
              values[name] = .string(given ?? name)
            } else {
              if sides.count > 1 {
                let digits = sides[1].prefix { $0.isNumber || $0 == "-" || $0 == "_" }
                next = Int(digits.replacingOccurrences(of: "_", with: "")) ?? next
              }
              values[name] = .number(next)
              next += 1
            }
          }
        }
      }
      depth += line.count { $0 == "{" } - line.count { $0 == "}" }
      if depth <= 0 { break }
    }
    let name = String(match.output.1)
    // Two enums of the same name in different types can't be told apart here.
    found[name] = found[name] == nil ? values : [:]
  }
  return found
}
