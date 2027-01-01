import Foundation

/// TLA+ names are ASCII, and Swift names aren't. In the model, `größe` is `grzxF6xzzxDFxze`.
/// Text in quotes stays as it is, or is escaped as the compiler does, because a quote and an accent
/// after it are one Character to the code that looks for the quote.
func silSpelled(_ text: String, escapesText: Bool = false) -> String {
  if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
  var spelled: [UInt8] = []
  let bytes = Array(text.utf8)
  spelled.reserveCapacity(bytes.count)
  // Text in quotes ends at the end of its line.
  for line in bytes.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
    if line.allSatisfy({ $0 < 0x80 }) {
      spelled += line
    } else {
      spelled += spellLine(String(decoding: line, as: UTF8.self), escapesText: escapesText).utf8
    }
    spelled.append(UInt8(ascii: "\n"))
  }
  spelled.removeLast()
  return String(decoding: spelled, as: UTF8.self)
}

private func spellLine(_ line: String, escapesText: Bool) -> String {
  var spelled = ""
  var isQuoted = false
  var isEscaped = false
  for scalar in line.unicodeScalars {
    if scalar == "\"", !isEscaped { isQuoted.toggle() }
    isEscaped = isQuoted && scalar == "\\" && !isEscaped
    if scalar.isASCII || (isQuoted && !escapesText) {
      spelled.unicodeScalars.append(scalar)
    } else if isQuoted {
      spelled += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
    } else {
      spelled += "zx\(String(scalar.value, radix: 16, uppercase: true))xz"
    }
  }
  return spelled
}

/// How a letter outside ASCII looks in a name of the model.
nonisolated(unsafe) let silSpelling = #/zx([0-9A-F]+)xz/#

/// The name as the program has it.
func silWritten(_ text: String) -> String {
  guard text.contains("zx") else { return text }
  return text.replacing(silSpelling) { match in
    UInt32(match.output.1, radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
      ?? String(match.output.0)
  }
}

/// The names in a type or a line of SIL. `Outer<Int>.Box` holds `Outer`, `Int` and `Outer.Box`.
func silNames(in text: some StringProtocol) -> [String] {
  var names: [String] = []
  var outer: [String] = []
  var word = ""
  var known = ""
  var isArrow = false
  for character in text {
    if character.isLetter || character.isNumber || character == "_" || character == "." {
      word.append(character)
      continue
    }
    if word != known { names.append(word) }
    if character == "<" { outer.append(word) }
    // What follows the arguments can be a type in this one.
    known = character == ">" && !isArrow ? outer.popLast() ?? "" : ""
    word = known
    isArrow = character == "-"
  }
  if word != known { names.append(word) }
  return names
}

/// A declaration as the rest of SIL spells its names, which is without backticks.
func silWithoutBackticks(_ line: String) -> String {
  guard line.contains("`") else { return line }
  var plain = ""
  var isQuoted = false
  var isEscaped = false
  var isName = false
  for scalar in line.unicodeScalars {
    if scalar == "`", !isQuoted {
      isName.toggle()
      continue
    }
    if scalar == "\"", !isEscaped, !isName { isQuoted.toggle() }
    isEscaped = isQuoted && scalar == "\\" && !isEscaped
    let isPlain =
      scalar == "_" || (scalar.isASCII && scalar.properties.isAlphabetic)
      || ("0"..."9").contains(scalar)
    if isName, !isPlain {
      plain += "zx\(String(scalar.value, radix: 16, uppercase: true))xz"
    } else {
      plain.unicodeScalars.append(scalar)
    }
  }
  return plain
}

/// The text of a literal as the compiler prints it, without its quotes.
func silLiteralText(_ literal: String) -> String? {
  var text = String.UnicodeScalarView()
  var rest = literal.unicodeScalars[...]
  while let scalar = rest.popFirst() {
    guard scalar == "\\" else {
      text.append(scalar)
      continue
    }
    guard let escape = rest.popFirst() else { return nil }
    switch escape {
    case "n": text.append("\n")
    case "r": text.append("\r")
    case "t": text.append("\t")
    case "0": text.append("\0")
    case "\\", "\"", "'": text.append(escape)
    case "u":
      guard rest.popFirst() == "{", let end = rest.firstIndex(of: "}"),
        let value = UInt32(String(rest[..<end]), radix: 16), let scalar = Unicode.Scalar(value)
      else { return nil }
      text.append(scalar)
      rest = rest[rest.index(after: end)...]
    default: return nil
    }
  }
  return String(text)
}

/// A string literal of TLA+.
func silTlaText(_ text: String) -> String {
  var quoted = "\""
  for scalar in text.unicodeScalars {
    switch scalar {
    case "\"": quoted += "\\\""
    case "\\": quoted += "\\\\"
    case "\n": quoted += "\\n"
    case "\r": quoted += "\\r"
    case "\t": quoted += "\\t"
    case "\u{C}": quoted += "\\f"
    default: quoted.unicodeScalars.append(scalar)
    }
  }
  return quoted + "\""
}

/// The same for text of the program, in the form that the checker keeps it in.
func silComposedText(_ text: String, keepsBytes: Bool) throws -> String {
  do {
    return silTlaText(try SwiftText.normalize(text, keepsBytes: keepsBytes))
  } catch let error as TlaAssertionError {
    throw SilError(description: try error.refusal ?? error.message)
  }
}

extension SilModule {
  /// How the checker has to read the text of the program, where `others` come from tags and traces.
  func findTextMode(_ others: [String]) -> SwiftTextMode {
    let own = functions.values.filter { !$0.isLibrary }
    let literals = own.flatMap(\.blocks).flatMap(\.instructions).filter {
      $0.name == "string_literal"
    }
    let hasOtherText = literals.contains { literal in
      !literal.text.utf8.allSatisfy { $0 < 0x80 } || literal.text.contains("\\u")
        || literal.text.contains("\\r") || literal.text.contains("\\0")
    }
    // The name of a case can become text.
    let names = nominals.declared.filter { !$0.value.isForeign }.flatMap(\.value.cases).map(\.name)
    let hasOtherName = names.contains { silWritten($0) != $0 }
    guard
      hasOtherText || hasOtherName
        || others.contains(where: { !SwiftText.isPlain(Array($0.utf16)) })
    else {
      return .units
    }
    // An index is a number of bytes, and in the composed form another one.
    let readsBytes = own.contains { function in
      function.lines.contains { line in
        line.contains("UTF8View") || line.contains("String.Index") || line.contains("SS5IndexV")
      }
    }
    return readsBytes ? .charactersAndBytes : .characters
  }
}

/// The strings in a recorded value.
func silTexts(_ observed: JsonElement) -> [String] {
  switch observed {
  case .string(let units): return [String(decoding: units, as: UTF16.self)]
  case .array(let items): return items.flatMap(silTexts)
  case .object(let fields):
    return fields.entries.flatMap {
      [String(decoding: $0.key, as: UTF16.self)] + silTexts($0.value)
    }
  default: return []
  }
}
