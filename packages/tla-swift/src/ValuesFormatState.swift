/// tla-ts src/values.ts, lines 11199 to 11306.

func isUnchanged(_ previous: Value?, _ value: Value) throws -> Bool {
  guard let previous else { return false }
  do {
    return try valuesEqual(previous, value)
  } catch {
    if error is TlaEvaluationError { return previous === value }
    throw error
  }
}

func formatJava(_ format: String, _ args: [String]) throws -> String? {
  var nextIndex = 0
  var lastIndex = -1
  var isFitting = true
  let units = Array(format.unicodeScalars)
  var position = 0
  var text = ""
  func isDigit(_ unit: Unicode.Scalar) -> Bool { unit.value >= 48 && unit.value <= 57 }
  while position < units.count {
    if units[position] != "%" {
      text.unicodeScalars.append(units[position])
      position += 1
      continue
    }
    let start = position
    position += 1
    var explicit: String? = nil
    let explicitStart = position
    var digitEnd = position
    while digitEnd < units.count, isDigit(units[digitEnd]) { digitEnd += 1 }
    if digitEnd > position, digitEnd < units.count, units[digitEnd] == "$" {
      explicit = String(String.UnicodeScalarView(units[position..<digitEnd]))
      position = digitEnd + 1
    } else {
      position = explicitStart
    }
    var flags = ""
    while position < units.count, "- #+0,(<".unicodeScalars.contains(units[position]) {
      flags.unicodeScalars.append(units[position])
      position += 1
    }
    var width: String? = nil
    let widthStart = position
    while position < units.count, isDigit(units[position]) { position += 1 }
    if position > widthStart {
      width = String(String.UnicodeScalarView(units[widthStart..<position]))
    }
    var precision: String? = nil
    if position < units.count, units[position] == "." {
      let precisionStart = position
      var precisionEnd = position + 1
      while precisionEnd < units.count, isDigit(units[precisionEnd]) { precisionEnd += 1 }
      if precisionEnd > position + 1 {
        precision = String(String.UnicodeScalarView(units[position..<precisionEnd]))
        position = precisionEnd
      } else {
        position = precisionStart
      }
    }
    var conversion = ""
    if position < units.count {
      conversion.unicodeScalars.append(units[position])
      position += 1
    }
    let match = String(String.UnicodeScalarView(units[start..<position]))
    let replaced: String = {
      func pad(_ value: String) -> String {
        let target = width.map { Int($0)! } ?? 0
        let valueUnits = Array(value.utf16)
        if valueUnits.count >= target { return value }
        let padding = Array(repeating: UInt16(32), count: target - valueUnits.count)
        let padded = flags.contains("-") ? valueUnits + padding : padding + valueUnits
        return String(decoding: padded, as: UTF16.self)
      }
      let isRelative = flags.contains("<")
      var otherFlags = flags
      if let index = otherFlags.firstIndex(of: "<") { otherFlags.remove(at: index) }
      if conversion == "n" && match == "%n" { return "\n" }
      if conversion == "%" && precision == nil && (otherFlags == "" || otherFlags == "-") {
        if otherFlags == "-" && width == nil { isFitting = false }
        return pad("%")
      }
      let index: Int
      if isRelative {
        index = lastIndex
      } else if explicit == nil {
        index = nextIndex
        nextIndex += 1
      } else {
        index = (Int(explicit!) ?? Int.max) - 1
      }
      lastIndex = index
      let argument: String? = index >= 0 && index < args.count ? args[index] : nil
      if !"sSbBhH".contains(conversion) || conversion == ""
        || !(otherFlags == "" || otherFlags == "-") || (otherFlags == "-" && width == nil)
        || argument == nil
      {
        isFitting = false
        return match
      }
      let lower = conversion.lowercased()
      let value: String
      if lower == "s" {
        value = argument!
      } else if lower == "b" {
        value = "true"
      } else {
        value = String(UInt32(bitPattern: getJavaHashCode(TlaString.get(argument!))), radix: 16)
      }
      let shown = pad(
        precision == nil
          ? value
          : String(
            decoding: Array(value.utf16.prefix(Int(precision!.dropFirst()) ?? Int.max)),
            as: UTF16.self)
      )
      return conversion == lower ? shown : shown.uppercased()
    }()
    text += replaced
  }
  return isFitting ? text : nil
}

func formatState(_ state: StateRecord, _ previous: StateRecord? = nil, _ level: Int? = nil) throws
  -> String
{
  if let view = state.programView {
    let before = try previous.map(view.fields)?.map { ($0.name, try view.format($0.value)) }
    let fields = try view.fields(state).map { ($0.name ?? "", try view.format($0.value)) }
    let head = fields.count == 1 ? "" : "/\\ "
    return try fields.filter { field in
      before?.contains { $0.0 == field.0 && $0.1 == field.1 } != true
    }.map { "\(head)\($0.0) = \(prettyPrint($0.1))\n" }.joined()
  }
  if previous == nil, let getViewText = viewTexts.get(state) {
    return try getViewText(level)
  }
  let names = state.names
  let values = state.values
  let alias = aliasNames.get(state)
  let isFormatted = alias != nil && names.contains { $0.text == "_format" }
  let format: Value
  if isFormatted {
    let index = names.firstIndex { $0.text == "_format" }!
    format = values[index]
  } else {
    format = .string(TlaString.get(names.count == 1 ? "%s = %s\n" : "/\\ %s = %s\n"))
  }
  guard case .string(let formatText) = format else {
    throw TlaAliasFormatError(
      "The _format field of the ALIAS \(alias!) is \(try formatValue(format)), but it must be a string."
    )
  }
  // TLC lists an alias's evaluation error even where it repeats, so that a long trace doesn't hide it.
  var kept: [(String, Value)] = []
  for index in 0..<names.count {
    let name = names[index]
    let value = values[index]
    if isFormatted && name.text == "_format" { continue }
    if let previous {
      let previousIndex = previous.names.firstIndex { $0.text == name.text }
      let previousValue = previousIndex.map { previous.values[$0] }
      if try name.text != aliasEvalError && isUnchanged(previousValue, value) { continue }
    }
    kept.append((name.text, value))
  }
  var result = ""
  for entry in kept {
    let text = try formatJava(formatText.text, [entry.0, prettyPrint(try formatValue(entry.1))])
    guard let text else {
      throw TlaAliasFormatError(
        "The _format field of the ALIAS \(alias!) is \(try formatValue(format)), but it must format two strings, the name and the value of a field."
      )
    }
    result += text
  }
  return result
}

// TLC's StatePrinter fingerprints a state right after it prints it, which enumerates its lazy sets again and sorts the records that later states and the trace spec share with it.
func markFingerprinted(_ value: Value) throws {
  _ = try getFingerprintError(value)
  try markNormalized(value)
}

func formatInitialState(_ state: StateRecord) throws -> String {
  try formatState(state, nil, 1)
}

// TLCStateMut#toString evaluates the VIEW under -view, and what that throws while TLC reports an error escapes to TLC#process.
func formatErrorState(_ state: StateRecord) throws -> String {
  try withProcessException { try formatInitialState(state) }
}
