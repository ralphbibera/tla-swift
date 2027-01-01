import Foundation

/// A step that a program recorded: its state as JSONEncoder writes it, and the call that led there.
struct SilRecordedStep {
  let state: ObservedState
  /// The call as the trace writes it, such as `acquire("a")`.
  let action: String?
  let name: String?
  let arguments: [JsonElement]?
  let returned: JsonElement?
  let thrown: JsonElement?
  /// How the call used each closure that it was given.
  let calls: [JsonElement]?

  /// The call and how it ended, such as `withdraw(1) returns 1`.
  var call: String {
    var text = "\(name ?? "")(\((arguments ?? []).map(formatObserved).joined(separator: ", ")))"
    if let returned { text += " returns \(formatObserved(returned))" }
    if let thrown {
      let isName = if case .string = thrown { true } else { false }
      text +=
        " throws \(isName ? String(formatObserved(thrown).dropFirst().dropLast()) : formatObserved(thrown))"
    }
    return text
  }

  init(_ step: ObservedState, _ index: Int, variables: [String]) throws {
    let place = "step \(index) of the trace"
    let known = ["action", "args", "returns", "throws", "calls", "state"]
    let names = step.entries.map { String(decoding: $0.key, as: UTF16.self) }
    let isWrapped =
      !names.allSatisfy(variables.contains) && names.allSatisfy(known.contains)
    func part(_ name: String) -> JsonElement? { isWrapped ? step.get(Array(name.utf16)) : nil }
    func list(_ name: String) throws -> [JsonElement]? {
      switch part(name) {
      case nil, .null: return nil
      case .array(let items): return items
      default: throw TlaTraceError("The \(name) of \(place) isn't a list")
      }
    }
    var state = step
    if isWrapped {
      switch part("state") {
      case nil: state = ObservedState()
      case .object(let fields) where variables != ["state"]: state = fields
      case .some(let value) where variables == ["state"]:
        state = ObservedState()
        state.set(Array("state".utf16), value)
      default: throw TlaTraceError("The state of \(place) isn't an object of variables")
      }
    }
    for (key, value) in state.entries {
      let name = String(decoding: key, as: UTF16.self)
      guard variables.contains(name) else {
        throw TlaTraceError(
          "Step \(index) of the trace holds \(toJsonText(name)), which isn't a variable of the program. Its variables are \(variables.joined(separator: ", ")). A step is an object of variables, or { action, args, state }."
        )
      }
      try checkObserved(value, isDecimal: true)
    }
    self.state = state
    var given = try list("args")
    switch part("action") {
    case nil, .null: (action, name) = (nil, nil)
    case .string(let units):
      let text = String(decoding: units, as: UTF16.self)
      let call = try Self.read(text, place)
      (action, name) = (text, call.name)
      given = given ?? call.arguments
    default: throw TlaTraceError("The action of \(place) isn't a string")
    }
    arguments = given
    (returned, thrown) = (part("returns"), part("throws"))
    calls = try list("calls")
    if name == nil, arguments != nil || returned != nil || thrown != nil || calls != nil {
      throw TlaTraceError("Step \(index) of the trace has a call without the name of its action")
    }
    if returned != nil, thrown != nil {
      throw TlaTraceError("Step \(index) of the trace holds both returns and throws")
    }
  }

  /// `acquire`, `acquire(_:)`, `acquire("a")`, `acquire(.a)` and `acquire(by: "a")`.
  private static func read(
    _ text: String, _ place: String
  ) throws -> (name: String, arguments: [JsonElement]?) {
    guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return (text, nil) }
    let name = String(text[..<open])
    let inside = String(text[text.index(after: open)...].dropLast())
    if !inside.isEmpty, inside.wholeMatch(of: #/(\w+:)+/#) != nil { return (name, nil) }
    let items = try silSplit(inside).filter { !$0.isEmpty }.map { item -> JsonElement in
      let value = String(item.dropFirst(labelLength(item) ?? 0))
        .trimmingCharacters(in: .whitespaces)
      if value == "nil" { return .null }
      if value.hasPrefix("."), value.dropFirst().allSatisfy({ $0.isLetter || $0.isNumber }) {
        return .string(Array(value.dropFirst().utf16))
      }
      do {
        _ = try JSONSerialization.jsonObject(with: Data(value.utf8), options: [.fragmentsAllowed])
        return try readJson(Array(value.utf16))
      } catch {
        throw TlaTraceError(
          "The argument \(value) in the action of \(place) isn't JSON. Write the arguments as JSON in args."
        )
      }
    }
    return (name, items)
  }
}

private func text(_ element: JsonElement) -> String? {
  if case .string(let units) = element { return String(decoding: units, as: UTF16.self) }
  return nil
}

/// A recorded value that its type doesn't have.
struct SilWrongValue: Error {
  let reason: String
}

extension SilView {
  /// The names that a recorded state can have.
  var variables: [String] {
    var names: [String] = []
    if let state {
      let fields = nominals[canonicalType(state)].flatMap {
        $0.kind == .enumeration ? nil : $0.fields
      }
      names += fields?.isEmpty == false ? fields?.map { silWritten($0.name) } ?? [] : ["state"]
    }
    for global in globals {
      names.append(names.contains(global.name) ? "global \(global.name)" : global.name)
    }
    if isScheduled {
      names += ["running", "returned", "childTasks"].filter { !names.contains($0) }
    }
    return names
  }

  /// Variables that JSONEncoder leaves out when they are nil.
  var optionalVariables: Set<String> {
    let own = state.flatMap { nominals[canonicalType($0)]?.fields } ?? []
    let all = own + globals.map { ($0.name, $0.type) }
    return Set(
      all.filter { canonicalType($0.type).hasPrefix("Optional<") }.map { silWritten($0.name) })
  }

  /// Whether a step of the model is the call that a trace names.
  func matches(_ step: SilRecordedStep, _ name: String, _ arguments: [Value]) throws -> Bool {
    guard let wanted = step.name else { return true }
    let known = actions[name]
    guard
      [name, known?.name, known?.label].compactMap({ $0.map(silWritten) })
        .contains(where: { $0 == wanted || $0 == step.action })
    else { return false }
    guard let given = step.arguments else { return true }
    if try label(name, arguments) == step.action { return true }
    return try given.count == arguments.count
      && zip(given, arguments).enumerated().allSatisfy { index, pair in
        let types = known?.parameters ?? []
        return try matches(
          pair.0, resolve(pair.1, index < types.count ? types[index] : "", nil))
      }
  }

  // MARK: Comparing

  /// Whether JSONEncoder can have written the value like this.
  func matches(_ observed: JsonElement, _ shown: SilShown) throws -> Bool {
    func matchesAll(_ items: [JsonElement], _ values: [SilShown]) throws -> Bool {
      try items.count == values.count
        && zip(items, values).allSatisfy { try matches($0, $1) }
    }
    func matchesUnordered<Item, Other>(
      _ items: [Item], _ others: [Other], _ isMatch: (Item, Other) throws -> Bool
    ) rethrows -> Bool {
      guard items.count == others.count else { return false }
      var rest = others
      for item in items {
        guard let index = try rest.firstIndex(where: { try isMatch(item, $0) }) else {
          return false
        }
        rest.remove(at: index)
      }
      return true
    }
    func matchesFields(_ fields: ObservedState, _ values: [SilShownField]) throws -> Bool {
      let names = values.enumerated().map { Array(($1.name ?? "_\($0)").utf16) }
      return try fields.entries.allSatisfy { names.contains($0.key) }
        && zip(names, values).allSatisfy { name, field in
          // JSONEncoder leaves out a property that is nil.
          try matches(fields.get(name) ?? .null, field.value)
        }
    }
    switch (observed, shown) {
    case (.null, .missing): return true
    case (_, .missing), (.null, _): return false
    case (.number(let text), .fraction(let number, let isFloat)):
      return isFloat ? Float(text) == Float(number) : Double(text) == number
    case (.number(let text), .unsigned(let number)): return UInt64(text) == number
    case (.number(let text), .plain(.number(let number))):
      return Int(text).map { $0 == number } ?? (Double(text) == Double(number))
    // Swift calls two spellings of é equal.
    case (.string, .plain(.string(let value))): return text(observed) == value.text
    case (_, .plain(let value)): return try matchesValue(observed, value)
    case (.string, .choice(let name, let raw, let payload)):
      guard payload.isEmpty else { return false }
      if case .string(let value)? = raw { return text(observed) == value }
      return text(observed) == name
    case (.number(let text), .choice(_, .number(let value)?, _)): return Int(text) == value
    case (.object(let fields), .choice(let name, _, let payload)):
      guard fields.entries.count == 1, let entry = fields.entries.first,
        entry.key == Array(name.utf16)
      else { return false }
      if payload.count == 1, try matches(entry.value, payload[0].value) { return true }
      guard case .object(let inside) = entry.value else { return false }
      return try matchesFields(inside, payload)
    case (.array(let items), .array(let values)): return try matchesAll(items, values)
    case (.array(let items), .set(let values)):
      return try matchesUnordered(items, values) { try matches($0, $1) }
    case (.array(let items), .structure(let fields)):
      return try matchesAll(items, fields.map(\.value))
    case (.array(let items), .range(let lower, let upper)):
      return try matchesAll(items, [lower, upper])
    case (.object(let fields), .structure(let values)): return try matchesFields(fields, values)
    case (.object(let fields), .dictionary(let entries, _)):
      return try matchesUnordered(fields.entries.map { ($0.key, $0.value) }, entries) {
        let isKey: Bool
        if case .plain(.number(let number)) = $1.key {
          isKey = String(decoding: $0.0, as: UTF16.self) == String(number)
        } else {
          isKey = try matches(.string($0.0), $1.key)
        }
        return try isKey && matches($0.1, $1.value)
      }
    // JSONEncoder writes keys that aren't strings or numbers in a list with their values.
    case (.array(let items), .dictionary(let entries, _)):
      guard items.count == entries.count * 2 else { return false }
      let pairs = stride(from: 0, to: items.count, by: 2).map { (items[$0], items[$0 + 1]) }
      return try matchesUnordered(pairs, entries) {
        try matches($0.0, $1.key) && matches($0.1, $1.value)
      }
    default: return false
    }
  }

  // MARK: Writing

  /// A recorded value in TLA+, as the model holds a value of the type.
  func encode(_ observed: JsonElement, _ type: String, _ place: String) throws -> String {
    let type = canonicalType(type)
    func fail(_ reason: String) -> TlaTraceError {
      TlaTraceError("\(place) is \(formatObserved(observed)), which \(reason)")
    }
    let wrong = SilWrongValue(
      reason: "\(place) is \(formatObserved(observed)), which isn't a value of \(type)")
    func list(_ items: [JsonElement], _ type: String) throws -> [String] {
      try items.enumerated().map { try encode($1, type, "\(place)[\($0)]") }
    }
    if type.hasPrefix("Optional<"), let wrapped = silArguments(type).first {
      if case .null = observed { return "SilNone" }
      return "[t |-> \"some\", v |-> \(try encode(observed, wrapped, place))]"
    }
    if silFractionTypes.contains(type) {
      guard case .number(let digits) = observed,
        let number = type == "Float" ? Float(digits).map(Double.init) : Double(digits)
      else { throw wrong }
      return "\"\(silDoubleText(number))\""
    }
    if let width = integerBitWidth(type) {
      guard case .number(let digits) = observed else { throw wrong }
      if type.hasPrefix("UInt") {
        guard let number = UInt64(digits), width == 64 || number >> UInt64(width) == 0 else {
          throw wrong
        }
        let half = UInt64(1) << UInt64(width - 1)
        return number < half
          ? String(number) : "(\(Int64(bitPattern: number &- half) - Int64(half - 1) - 1))"
      }
      guard let number = Int64(digits), number >= Int64.min >> Int64(64 - width),
        number <= Int64.max >> Int64(64 - width)
      else { throw wrong }
      return number == .min ? "SilMin" : "(\(number))"
    }
    if type == "Bool" {
      guard case .boolean(let value) = observed else { throw wrong }
      return value ? "TRUE" : "FALSE"
    }
    if type == "String" || type == "Character" {
      guard let text = text(observed), type == "String" || text.count == 1 else { throw wrong }
      return silTlaText(try SwiftText.normalize(text, keepsBytes: textMode == .charactersAndBytes))
    }
    if type.hasPrefix("Array<") || type.hasPrefix("ArraySlice<")
      || type.hasPrefix("ContiguousArray<"), let element = silArguments(type).first
    {
      guard case .array(let items) = observed else { throw wrong }
      return "<<\(try list(items, element).joined(separator: ", "))>>"
    }
    if type.hasPrefix("Set<"), let element = silArguments(type).first {
      guard case .array(let items) = observed else { throw wrong }
      return "{\(try list(items, element).joined(separator: ", "))}"
    }
    if type.hasPrefix("Dictionary<") {
      let types = silArguments(type)
      guard types.count == 2 else { throw wrong }
      var pairs: [(JsonElement, JsonElement)] = []
      switch observed {
      case .object(let fields):
        pairs = fields.entries.map { key, value in
          let digits = String(decoding: key, as: UTF16.self)
          return (integerBitWidth(types[0]) == nil ? .string(key) : .number(digits), value)
        }
      case .array(let items) where items.count % 2 == 0:
        pairs = stride(from: 0, to: items.count, by: 2).map { (items[$0], items[$0 + 1]) }
      default: throw wrong
      }
      if pairs.isEmpty { return "<<>>" }
      let texts = try pairs.map {
        "\(try encode($0, types[0], place)) :> \(try encode($1, types[1], place))"
      }
      return "(\(texts.joined(separator: " @@ ")))"
    }
    if type.hasPrefix("("), type.hasSuffix(")") {
      let parts = tupleParts(type)
      guard case .array(let items) = observed, items.count == parts.count else { throw wrong }
      let texts = try zip(items, parts).map { try encode($0, $1.type, place) }
      return "<<\(texts.joined(separator: ", "))>>"
    }
    guard let nominal = nominals[type], !nominal.isForeign else {
      throw fail("tla-swift can't read as a value of \(type)")
    }
    switch nominal.kind {
    case .object: throw fail("is an object of \(type), and a trace can't name an object")
    case .structure:
      guard case .object(let fields) = observed,
        fields.entries.allSatisfy({ entry in
          nominal.fields.contains { Array(silWritten($0.name).utf16) == entry.key }
        })
      else { throw wrong }
      if nominal.fields.isEmpty { return "0" }
      let texts = try nominal.fields.map { field in
        let value = fields.get(Array(silWritten(field.name).utf16)) ?? .null
        return "\(field.name) |-> \(try encode(value, field.type, "\(place).\(field.name)"))"
      }
      return "[\(texts.joined(separator: ", "))]"
    case .enumeration: return try encodeCase(observed, nominal, place, wrong)
    }
  }

  private func encodeCase(
    _ observed: JsonElement, _ nominal: SilNominal, _ place: String, _ error: SilWrongValue
  ) throws -> String {
    func tag(_ name: String) -> String {
      let constant = symmetricCases.first { $1.type == nominal.name && $1.name == name }?.key
      return "[t |-> \(constant ?? "\"\(name)\"")]"
    }
    let raws = rawValues[nominal.name] ?? [:]
    let plain = nominal.cases.filter { $0.payload == nil }.map(\.name)
    switch observed {
    case .string:
      let value = text(observed)
      let found = plain.first { name in
        if case .string(let raw)? = raws[name] { return raw == value }
        return silWritten(name) == value
      }
      guard let found else { throw error }
      return tag(found)
    case .number(let digits):
      let found = plain.first { name in
        if case .number(let raw)? = raws[name] { return raw == Int(digits) }
        return false
      }
      guard let found else { throw error }
      return tag(found)
    case .object(let fields):
      guard fields.entries.count == 1, let entry = fields.entries.first,
        let member = nominal.cases.first(where: { Array(silWritten($0.name).utf16) == entry.key })
      else { throw error }
      guard let payload = member.payload else { return tag(member.name) }
      let parts = tupleParts("(\(payload))")
      func value(_ index: Int) -> JsonElement? {
        guard case .object(let inside) = entry.value else { return nil }
        return inside.get(Array(silWritten(parts[index].label ?? "_\(index)").utf16))
      }
      let texts = try parts.indices.map { index in
        let given = value(index) ?? (parts.count == 1 ? entry.value : .null)
        return try encode(given, parts[index].type, "\(place).\(member.name)")
      }
      let isAlone = texts.count == 1 && parts[0].label == nil
      let inside = isAlone ? texts[0] : "<<\(texts.joined(separator: ", "))>>"
      return "[t |-> \"\(member.name)\", v |-> \(inside)]"
    default: throw error
    }
  }

  /// The closure that a call was given, as a table of what it returned for each first argument.
  func encode(
    _ calls: [JsonElement], _ callback: SilCallback, _ place: String
  ) throws -> String {
    var entries: [String] = []
    for (index, call) in calls.enumerated() {
      let place = "\(place) \(index)"
      guard case .object(let fields) = call else {
        throw TlaTraceError("\(place) isn't an object with args and returns")
      }
      var given: [JsonElement] = []
      if case .array(let items)? = fields.get(Array("args".utf16)) { given = items }
      guard given.count == callback.parameters.count, let first = given.first else {
        throw TlaTraceError(
          "\(place) has \(given.count) arguments, and the closure takes \(callback.parameters.count)"
        )
      }
      let key = try encode(first, callback.parameters[0], "The argument of \(place)")
      let result =
        callback.results.isEmpty
        ? "0"
        : try encode(
          fields.get(Array("returns".utf16)) ?? .null, callback.result, "The result of \(place)")
      let outcome =
        callback.error == nil ? result : "[t |-> \"success\", v |-> \(result)]"
      if fields.get(Array("throws".utf16)) != nil {
        throw TlaTraceError("\(place) throws, and tla-swift can't read an error of a closure yet")
      }
      entries.append("\(key) :> \(outcome)")
    }
    return "[recorded |-> \(entries.isEmpty ? "<<>>" : "(\(entries.joined(separator: " @@ ")))")]"
  }
}

/// What has to hold for a recorded call of a function with contracts.
struct SilRecordedCall {
  let label: String
  let updates: [String]
  var conditions: [String] = []
  var done = "0"
  var wrongValue: String?
}

extension SilView {
  /// The finished call that a step recorded, as the model writes one.
  func record(
    _ step: SilRecordedStep, _ index: Int, of target: SilFunction, arguments types: [String],
    needsOutcome: Bool, errors: [String], callback: (String) -> SilCallback?
  ) throws -> (arguments: [String], done: String, label: String) {
    let place = "step \(index) of the trace"
    let name = SilTranslator.identifier(target.name)
    let given = step.arguments ?? []
    guard given.count == types.count else {
      throw TlaTraceError(
        "Step \(index) of the trace calls \(name) with \(given.count) arguments, and it takes \(types.count). List them in args, with null for a function."
      )
    }
    let arguments = try zip(given, types).enumerated().map { position, pair -> String in
      let argument = "Argument \(position + 1) of \(place)"
      if let callback = callback(pair.1) {
        guard case .null = pair.0, let calls = step.calls else {
          throw TlaTraceError(
            "Step \(index) of the trace doesn't say how \(name) called its function. Add calls, a list of { args, returns }, and write null for the function in args."
          )
        }
        return try encode(calls, callback, "Call of \(place)")
      }
      return try encode(pair.0, pair.1, argument)
    }
    let results = resultTypes(target).map { removeAttributes($0).type }
    var fields = ["k |-> \"\(step.thrown == nil ? "ret" : "throw")\""]
    var result = "0"
    if let thrown = step.thrown {
      guard let type = errorType(target) else {
        throw TlaTraceError("Step \(index) of the trace throws, and \(name) can't")
      }
      result = try encodeError(thrown, type, errors, "The error of \(place)")
    } else if let returned = step.returned, !results.isEmpty {
      let type = results.count == 1 ? results[0] : "(\(results.joined(separator: ", ")))"
      result = try encode(returned, type, "The result of \(place)")
    } else if !results.isEmpty, needsOutcome {
      throw TlaTraceError(
        "Step \(index) of the trace doesn't say how \(name) ended, which its contract reads. Add returns with its result\(errorType(target) == nil ? "" : ", or throws with the name of the error's case")."
      )
    }
    fields.append("r |-> \(result)")
    let entry = target.blocks.first?.parameters ?? []
    if resultTypes(target).first?.hasPrefix("@out ") == true, let address = entry.first {
      fields.append("c\(address.id) |-> \(result)")
    }
    let after = try encodeState(step.state, index)
    if let state = after.state, let last = entry.last { fields.append("c\(last.id) |-> \(state)") }
    fields.append("g |-> \(after.globals)")
    let label = given.map { formatObserved($0).replacingOccurrences(of: "'", with: "\"") }
    return (
      arguments, "[\(fields.joined(separator: ", "))]",
      given.isEmpty ? name : "\(name)(\(label.joined(separator: ", ")))"
    )
  }

  private func encodeState(
    _ observed: ObservedState, _ index: Int
  ) throws -> (state: String?, globals: String) {
    func read(_ variable: String, _ type: String) throws -> String {
      let given = observed.get(Array(variable.utf16))
      guard given != nil || canonicalType(type).hasPrefix("Optional<") else {
        throw TlaTraceError(
          "Step \(index) of the trace leaves out \(variable). A contract compares the whole state before a call with the one after it, so each step holds every variable: \(variables.joined(separator: ", "))."
        )
      }
      return try encode(given ?? .null, type, "\(variable) in step \(index) of the trace")
    }
    let fields = try globals.map { global in
      let isTaken = variables.contains("global \(global.name)")
      return
        "\(global.field) |-> \(try read(isTaken ? "global \(global.name)" : global.name, global.type))"
    }
    let memory = fields.isEmpty ? "<<>>" : "[\(fields.joined(separator: ", "))]"
    guard let state else { return (nil, memory) }
    guard let nominal = nominals[canonicalType(state)], nominal.kind == .structure,
      !nominal.fields.isEmpty
    else { return (try read("state", state), memory) }
    let own = try nominal.fields.map { "\($0.name) |-> \(try read(silWritten($0.name), $0.type))" }
    return ("[\(own.joined(separator: ", "))]", memory)
  }

  /// An error by the name of its case, or as JSONEncoder writes it.
  private func encodeError(
    _ thrown: JsonElement, _ type: String, _ errors: [String], _ place: String
  ) throws -> String {
    guard canonicalType(type) == "any Error" else { return try encode(thrown, type, place) }
    let found = try errors.compactMap { name -> String? in
      if case .string(let units) = thrown, String(decoding: units, as: UTF16.self) == name,
        nominals[name]?.kind == .structure, nominals[name]?.fields.isEmpty == true
      {
        return "[t |-> \"\(name)\", v |-> 0]"
      }
      guard nominals[name]?.kind == .enumeration else { return nil }
      do {
        return "[t |-> \"\(name)\", v |-> \(try encode(thrown, name, place))]"
      } catch is SilWrongValue { return nil }
    }
    guard found.count == 1 else {
      throw TlaTraceError(
        "\(place) is \(formatObserved(thrown)), which names \(found.isEmpty ? "no error" : "more than one error") of the program. Write the name of its case, such as \"empty\", or { \"low\": { \"_0\": 3 } } for a case with values."
      )
    }
    return found[0]
  }
}

// MARK: Writing a trace

extension SilView {
  /// A value as JSONEncoder writes it, except that a missing one is null.
  func json(_ shown: SilShown) throws -> String {
    func fields(_ fields: [SilShownField]) throws -> String {
      let parts = try fields.enumerated().map { index, field in
        "\(toJsonText(field.name ?? "_\(index)")):\(try json(field.value))"
      }
      return "{\(parts.joined(separator: ","))}"
    }
    func list(_ items: [SilShown]) throws -> String {
      "[\(try items.map(json).joined(separator: ","))]"
    }
    switch shown {
    case .fraction(let number, let isFloat):
      let text = formatFraction(number, isFloat: isFloat)
      // JSON has no text for these, and JSONEncoder refuses them.
      guard number.isFinite else { return toJsonText(text) }
      return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    case .plain(let value):
      switch value {
      case .number(let number): return String(number)
      case .boolean(let isTrue): return isTrue ? "true" : "false"
      case .string(let text): return toJsonText(text.text)
      case .object: return toJsonText(try formatValue(value))
      }
    case .unsigned(let number): return String(number)
    case .missing: return "null"
    case .choice(let name, let raw, let payload):
      switch raw {
      case .string(let text)?: return toJsonText(text)
      case .number(let number)?: return String(number)
      case nil: break
      }
      return payload.isEmpty ? toJsonText(name) : "{\(toJsonText(name)):\(try fields(payload))}"
    case .array(let items), .set(let items): return try list(items)
    case .dictionary(let entries, let isObject):
      guard isObject else { return try list(entries.flatMap { [$0.key, $0.value] }) }
      let keys = try entries.map { entry -> String in
        if case .plain(.string(let text)) = entry.key { return text.text }
        return try json(entry.key)
      }
      let parts = try zip(keys, entries).map { "\(toJsonText($0)):\(try json($1.value))" }
      return "{\(parts.joined(separator: ","))}"
    case .structure(let own):
      return own.contains { $0.name == nil } ? try list(own.map(\.value)) : try fields(own)
    case .range(let lower, let upper): return try list([lower, upper])
    case .repeated(let type): return toJsonText("the same \(type)")
    }
  }
}

/// Writes the behavior that breaks a rule, in the format of `-dumpTrace json`.
func writeProgramTrace(
  _ result: CheckResult, _ path: String, _ options: CheckOptions, _ printer: MessagePrinter
) throws {
  let trace = result.violation?.trace ?? result.failure?.trace ?? []
  guard let view = trace.first?.state.programView else { return }
  var options = options
  options.programView = view
  let actions = try prepareSearch(options, getCheckerConfigStrings(options.seed ?? 0))
    .getDescription().actions
  let states = try trace.enumerated().map { index, step in
    let fields = try view.fields(step.state).map {
      "\(toJsonText($0.name ?? "")):\(try view.json($0.value))"
    }
    return "[\(index + 1),{\(fields.joined(separator: ","))}]"
  }
  func describe(_ label: String?) throws -> String {
    let action = actions.first { $0.programLabel == label }
    let known = action.flatMap { view.actions[$0.name] }
    let values = try (action?.parameters ?? []).enumerated().map { index, parameter in
      let type = known.flatMap { index < $0.parameters.count ? $0.parameters[index] : nil }
      let name = known.flatMap { index < $0.names.count ? $0.names[index] : nil }
      return (
        name: toJsonText(name ?? "p\(index + 1)"),
        value: try view.json(view.resolve(parameter.1, type ?? "", nil))
      )
    }
    let context = values.map { "\($0.name):\($0.value)" }.joined(separator: ",")
    let names = values.map(\.name).joined(separator: ",")
    return
      "{\"name\":\(toJsonText(known?.name ?? label ?? "")),\"context\":{\(context)},\"parameters\":[\(names)]}"
  }
  var steps = try trace.indices.dropFirst().map { index in
    "[\(states[index - 1]),\(try describe(trace[index].label)),\(states[index])]"
  }
  if let start = result.violation?.loopStart, start < states.count, let last = states.last {
    steps.append("[\(last),\(try describe(result.violation?.loopLabel)),\(states[start])]")
  }
  let names = try trace.first.map { try view.fields($0.state).map { toJsonText($0.name ?? "") } }
  let text =
    "{\"counterexample\":{\"action\":[\(steps.joined(separator: ","))],\"state\":[\(states.joined(separator: ","))]},\"vars\":[\((names ?? []).joined(separator: ","))]}\n"
  try writeJavaFile(path, Array(silWritten(text).utf8))
  printer.printOutput("\"CounterExample written: \(path)\"")
}
