import Foundation

struct ReplayError: Error, CustomStringConvertible {
  let description: String
  init(_ description: String) { self.description = description }
}

struct Fields {
  var values: [String: String] = [:]

  init(_ text: String) {
    var key = ""
    for line in text.components(separatedBy: "\n") {
      if line.isEmpty || line.hasPrefix(" ") {
        values[key, default: ""] += "\n" + line.dropFirst(2)
      } else if let colon = line.firstIndex(of: ":") {
        key = String(line[..<colon])
        values[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      }
    }
  }

  func nested(_ name: String) -> Fields? {
    values[name].map { Fields(String($0.dropFirst())) }
  }

  func scalar(_ key: String) throws -> String {
    let value = values[key] ?? ""
    if let newline = value.firstIndex(of: "\n"), value.hasPrefix("|") {
      let header = value[value.index(after: value.startIndex)..<newline]
      if header.allSatisfy({ $0.isNumber || $0 == "+" || $0 == "-" }) {
        let body = String(value[value.index(after: newline)...])
        return body + (header.contains("-") ? "" : "\n")
      }
    }
    return try decode(value)
  }

  private func splitListItems(_ text: String) -> [String] {
    var items: [String] = []
    var current = ""
    var quote: Character?
    var isEscaped = false
    for character in text {
      if let activeQuote = quote {
        current.append(character)
        if isEscaped {
          isEscaped = false
        } else if character == "\\" && activeQuote == "\"" {
          isEscaped = true
        } else if character == activeQuote {
          quote = nil
        }
        continue
      }
      if character == "\"" || character == "'" {
        quote = character
        current.append(character)
        continue
      }
      if character == "," {
        let item = current.trimmingCharacters(in: .whitespaces)
        if !item.isEmpty { items.append(item) }
        current = ""
        continue
      }
      current.append(character)
    }
    let item = current.trimmingCharacters(in: .whitespaces)
    if !item.isEmpty { items.append(item) }
    return items
  }

  func list(_ key: String) throws -> [String] {
    guard let value = values[key] else { return [] }
    if value.hasPrefix("[") && value.hasSuffix("]") {
      return try splitListItems(String(value.dropFirst().dropLast())).map {
        try decode($0)
      }
    }
    return try value.split(separator: "\n").map {
      guard $0.hasPrefix("- ") else { throw ReplayError("Invalid list: \(key)") }
      return try decode(String($0.dropFirst(2)))
    }
  }

  func mapping(_ key: String) throws -> [(String, String?)]? {
    guard let value = values[key] else { return nil }
    var lines = value.components(separatedBy: "\n")
    while lines.first == "" { lines.removeFirst() }
    var entries: [(String, String?)] = []
    var index = 0
    while index < lines.count {
      let line = lines[index]
      if line.isEmpty || line.hasPrefix(" ") {
        index += 1
        continue
      }
      guard let colon = line.firstIndex(of: ":") else {
        throw ReplayError("Invalid mapping for \(key)")
      }
      let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
      let rest = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      index += 1
      var body: [String] = []
      while index < lines.count {
        let candidate = lines[index]
        if candidate.isEmpty {
          body.append("")
          index += 1
          continue
        }
        guard candidate.hasPrefix(" ") else { break }
        body.append(String(candidate.dropFirst(2)))
        index += 1
      }
      if rest.hasPrefix("|") {
        if rest == "|+" {
          entries.append((name, body.joined(separator: "\n") + "\n"))
        } else {
          while body.last == "" { body.removeLast() }
          let raw = body.joined(separator: "\n")
          entries.append((name, rest == "|-" ? raw : raw + "\n"))
        }
      } else if rest == "null" || rest.isEmpty {
        entries.append((name, nil))
      } else {
        entries.append((name, try decode(rest)))
      }
    }
    return entries
  }

  private func decodeYamlMultilineQuote(_ value: String) -> String {
    var lines = value.components(separatedBy: "\n")
    lines[0].removeFirst()
    if lines[lines.count - 1].hasSuffix("\"") { lines[lines.count - 1].removeLast() }
    var result = yamlUnescape(lines[0])
    var emptyLines = 0
    for index in 1..<lines.count {
      let raw = lines[index]
      if raw.trimmingCharacters(in: .whitespaces).isEmpty {
        emptyLines += 1
        continue
      }
      let trimmed = String(raw.drop(while: { $0 == " " || $0 == "\t" }))
      if emptyLines > 0 {
        result += String(repeating: "\n", count: emptyLines)
        emptyLines = 0
      } else {
        result += " "
      }
      result += yamlUnescape(trimmed)
    }
    return result
  }

  private func yamlUnescape(_ text: String) -> String {
    var result = ""
    var iterator = text.makeIterator()
    while let character = iterator.next() {
      guard character == "\\", let next = iterator.next() else {
        result.append(character)
        continue
      }
      switch next {
      case "n": result.append("\n")
      case "t": result.append("\t")
      case "r": result.append("\r")
      case "b": result.append("\u{8}")
      case "f": result.append("\u{C}")
      case "v": result.append("\u{B}")
      case "a": result.append("\u{7}")
      case "e": result.append("\u{1B}")
      case "0": result.append("\0")
      case "\\": result.append("\\")
      case "\"": result.append("\"")
      case "/": result.append("/")
      case " ": result.append(" ")
      default:
        result.append("\\")
        result.append(next)
      }
    }
    return result
  }

  private func decode(_ value: String) throws -> String {
    if value.hasPrefix("\"") {
      if value.contains("\n"), value.hasSuffix("\"") {
        return decodeYamlMultilineQuote(value)
      }
      let json = value.replacingOccurrences(of: "\\e", with: "\\u001b")
      return try JSONDecoder().decode(String.self, from: Data(json.utf8))
    }
    if value.hasPrefix("'") && value.hasSuffix("'") {
      return value.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
    }
    return value
  }
}

private func appendToModule(_ source: String, _ text: String) throws -> String {
  let regex = try NSRegularExpression(pattern: #"(?m)^={4,}[ \t]*$"#)
  let matches = regex.matches(in: source, range: NSRange(source.startIndex..., in: source))
  guard let last = matches.last, let range = Range(last.range, in: source) else {
    throw ReplayError("The test has no module end line")
  }
  return String(source[..<range.lowerBound]) + text + "\n" + String(source[range.lowerBound...])
}

struct Replay {
  let context: String
  let source: String
  let config: String
  let args: [String]
  let includes: [String]
  let hasCorrection: Bool
  let isExitOnly: Bool
  let exitCode: Int32
  let transcript: String?
  let files: [(String, String?)]
}

private let stateConfig = "INIT Init\nNEXT Next\nINVARIANT Inv\n"
private let expressions = [
  ("assume", "ASSUME Test", ""),
  (
    "init",
    "Init == conformance_state = Test\nNext == UNCHANGED conformance_state\nInv == conformance_state",
    stateConfig
  ),
  (
    "next",
    "Init == conformance_state = TRUE\nNext == conformance_state' = Test\nInv == conformance_state",
    stateConfig
  ),
  (
    "invariant",
    "Init == conformance_state = TRUE\nNext == UNCHANGED conformance_state\nInv == conformance_state /\\ Test",
    stateConfig
  ),
  (
    "property",
    "Spec == conformance_state = TRUE /\\ [][UNCHANGED conformance_state]_conformance_state\nProp == [](conformance_state /\\ Test)",
    "SPECIFICATION Spec\nPROPERTY Prop\n"
  ),
]

func replays(in file: URL) throws -> [Replay] {
  let text = try String(contentsOf: file, encoding: .utf8)
    .replacingOccurrences(of: "\r\n", with: "\n")
  guard text.hasPrefix("(*---\n") else { return [] }
  guard let header = text.range(of: "\n---*)\n"),
    let start = text.range(of: "\n(*--- recorded\n", options: .backwards),
    let end = text.range(of: "\n---*)", options: .backwards),
    header.upperBound <= start.lowerBound, start.upperBound < end.lowerBound
  else { throw ReplayError("Missing header or recording") }
  let metadata = Fields(String(text[..<header.lowerBound].dropFirst(6)))
  let recordings = Fields(String(text[start.upperBound..<end.lowerBound]))
  let corrections = metadata.values["correct"] == nil ? nil : metadata.nested("correct")
  let source =
    text[..<start.lowerBound].replacingOccurrences(
      of: #"\s+$"#, with: "", options: .regularExpression) + "\n"
  let flags = try metadata.list("flags")
  let requested = try metadata.list("contexts")
  let contexts =
    flags.contains("expression")
    ? expressions.filter { requested.isEmpty || requested.contains($0.0) }
    : [("model", "", "")]
  guard !contexts.isEmpty else { throw ReplayError("No matching contexts") }
  return try contexts.map { name, body, config in
    let correction = corrections?.nested(name) ?? corrections?.nested("all")
    guard
      let expected = correction
        ?? recordings.nested(name) ?? recordings.nested("all"),
      let code = Int32(try expected.scalar("exit"))
    else { throw ReplayError("Missing recorded exit for \(name)") }
    var module = source
    if name != "model" {
      let addition = name == "assume" ? body : "VARIABLE conformance_state\n" + body
      module = try appendToModule(source, addition)
    }
    return try Replay(
      context: name, source: module, config: config + metadata.scalar("config"),
      args: metadata.list("args"), includes: Set(metadata.list("includes")).sorted(),
      hasCorrection: correction != nil, isExitOnly: flags.contains("exit-only"), exitCode: code,
      transcript: flags.contains("exit-only") ? nil : expected.scalar("transcript"),
      files: try expected.mapping("files") ?? [])
  }
}
