import Foundation

struct SwiftSourceTag: Equatable {
  let name: String
  let comment: String
  let line: Int
  let column: Int
}

struct SwiftSourceRangeBound: Equatable {
  let lower: Int
  let upper: Int
  let inclusive: Bool

  var effectiveUpper: Int { inclusive ? upper : upper - 1 }
  var count: Int { effectiveUpper - lower + 1 }
  var tlaDomain: String { "\(lower)..\(effectiveUpper)" }
}

enum SwiftSourceValueSet: Equatable {
  case integers([Int])
  case strings([String])

  var count: Int {
    switch self {
    case .integers(let values): return values.count
    case .strings(let values): return values.count
    }
  }

  var tlaDomain: String {
    switch self {
    case .integers(let values):
      let items = values.map { $0 < 0 ? "(\($0))" : String($0) }
      return "{\(items.joined(separator: ", "))}"
    case .strings(let values):
      let items = values.map { ContractExpression(stringLiteral: $0).tlaText }
      return "{\(items.joined(separator: ", "))}"
    }
  }
}

enum SwiftSourceBoundSpec: Equatable {
  case range(SwiftSourceRangeBound)
  case values(SwiftSourceValueSet)
  case maxLength(Int)
}

struct SwiftSourceBoundTag: Equatable {
  let parameter: String?
  let spec: SwiftSourceBoundSpec
  let line: Int
  let column: Int
}

/// Tag vocabulary for Swift source contracts, ported from the reference tla-ts tags.
enum SwiftSourceTags {
  static let maxRangeSpan = 1_000_000
  static let maxCollectionLength = 16

  static let temporalTags: [String: (String) -> String] = [
    "eventually": { value in "<>(\(value))" },
    "alwaysEventually": { value in "[]<>(\(value))" },
    "eventuallyAlways": { value in "<>[](\(value))" },
  ]

  static let predicateTags: [String: String] = [
    "constraint": "CONSTRAINTS",
    "actionConstraint": "ACTION_CONSTRAINTS",
  ]

  static let previousStateTags: Set<String> = ["always", "actionConstraint"]

  static let boundTags: Set<String> = ["range", "values", "maxLength"]

  static let valueTags: Set<String> = Set(
    temporalTags.keys
  ).union(predicateTags.keys).union([
    "always", "leadsTo", "view", "refines", "ensures", "requires",
  ])

  static let removedTags: [String: String] = [
    "initially":
      "Remove @initially: call exit() at the top level where the model may not start",
    "terminating":
      "Remove @terminating: call exit() in an action where the model may stop",
    "noDeadlock":
      "Remove @noDeadlock: export an action that only calls exit(), so the model may stop in any state",
    "postcondition":
      "Remove @postcondition: tla-ts doesn't check a function after the search",
  ]

  static let knownTags: Set<String> = valueTags.union(boundTags).union([
    "fair", "strongFair", "symmetric",
  ])

  static let argumentTags: Set<String> = boundTags.union([
    "leadsTo", "refines", "ensures", "requires",
  ])

  static func isOneTypoApart(_ name: String, _ other: String) -> Bool {
    let first = Array(name)
    let second = Array(other)
    let shorter: [Character]
    let longer: [Character]
    if first.count <= second.count {
      shorter = first
      longer = second
    } else {
      shorter = second
      longer = first
    }
    func slice(_ characters: [Character], from index: Int) -> [Character] {
      index >= characters.count ? [] : Array(characters[index...])
    }
    guard let start = shorter.indices.first(where: { shorter[$0] != longer[$0] }) else {
      return longer.count - shorter.count == 1
    }
    if longer.count - shorter.count == 1 {
      return slice(shorter, from: start) == slice(longer, from: start + 1)
    }
    guard longer.count == shorter.count else { return false }
    if slice(shorter, from: start + 1) == slice(longer, from: start + 1) { return true }
    guard start + 1 < shorter.count, start + 1 < longer.count else { return false }
    return shorter[start] == longer[start + 1] && shorter[start + 1] == longer[start]
      && slice(shorter, from: start + 2) == slice(longer, from: start + 2)
  }

  static func parse(
    _ content: String, line startLine: Int, column startColumn: Int
  ) throws -> [SwiftSourceTag] {
    var tags: [SwiftSourceTag] = []
    for (offset, rawLine) in content.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      let line = startLine + offset
      let leading = rawLine.prefix { $0 == " " || $0 == "\t" }.count
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix("@") else { continue }
      let column = offset == 0 ? startColumn + 4 + leading : leading + 1
      let characters = Array(trimmed)
      var position = 1
      var name = ""
      while position < characters.count, isTagNameCharacter(characters[position]) {
        name.append(characters[position])
        position += 1
      }
      guard !name.isEmpty else {
        throw SwiftSourceError("malformed doc tag", line: line, column: column)
      }
      if let removal = removedTags[name] {
        throw SwiftSourceError(removal, line: line, column: column)
      }
      guard knownTags.contains(name) else {
        if knownTags.contains(where: { isOneTypoApart(name, $0) }) {
          throw SwiftSourceError("Unknown tag: @\(name)", line: line, column: column)
        }
        continue
      }
      let comment = String(characters[position...]).trimmingCharacters(in: .whitespaces)
      if !comment.isEmpty && !argumentTags.contains(name) {
        throw SwiftSourceError(
          "doc tag @\(name) takes no argument", line: line, column: column)
      }
      if boundTags.contains(name) && comment.isEmpty {
        throw SwiftSourceError(
          "doc tag @\(name) requires arguments in parentheses", line: line, column: column)
      }
      tags.append(SwiftSourceTag(name: name, comment: comment, line: line, column: column))
    }
    return tags
  }

  static func parseBound(_ tag: SwiftSourceTag) throws -> SwiftSourceBoundTag {
    let text = tag.comment.trimmingCharacters(in: .whitespaces)
    guard text.hasPrefix("(") && text.hasSuffix(")") && text.count >= 2 else {
      throw SwiftSourceError(
        "doc tag @\(tag.name) requires arguments in parentheses",
        line: tag.line, column: tag.column)
    }
    let inner = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    guard !inner.isEmpty else {
      throw SwiftSourceError(
        "doc tag @\(tag.name) cannot be empty", line: tag.line, column: tag.column)
    }
    let (parameter, body) = try splitOptionalParameter(inner, tag: tag)
    let spec: SwiftSourceBoundSpec
    switch tag.name {
    case "range":
      spec = .range(try parseRange(body, tag: tag))
    case "values":
      spec = .values(try parseValues(body, tag: tag))
    case "maxLength":
      spec = .maxLength(try parseMaxLength(body, tag: tag))
    default:
      throw SwiftSourceError(
        "unsupported doc tag @\(tag.name)", line: tag.line, column: tag.column)
    }
    return SwiftSourceBoundTag(
      parameter: parameter, spec: spec, line: tag.line, column: tag.column)
  }

  private static func splitOptionalParameter(
    _ inner: String, tag: SwiftSourceTag
  ) throws -> (String?, String) {
    var inQuotes = false
    var escaped = false
    var colonIndex: String.Index?
    for index in inner.indices {
      let character = inner[index]
      if inQuotes {
        if escaped {
          escaped = false
        } else if character == "\\" {
          escaped = true
        } else if character == "\"" {
          inQuotes = false
        }
        continue
      }
      if character == "\"" {
        inQuotes = true
      } else if character == ":" {
        colonIndex = index
        break
      }
    }
    guard let colonIndex else { return (nil, inner) }
    let label = String(inner[..<colonIndex]).trimmingCharacters(in: .whitespaces)
    guard isValidIdentifier(label) else {
      throw SwiftSourceError(
        "invalid parameter name '\(label)' in @\(tag.name)",
        line: tag.line, column: tag.column)
    }
    let rest = String(inner[inner.index(after: colonIndex)...])
      .trimmingCharacters(in: .whitespaces)
    guard !rest.isEmpty else {
      throw SwiftSourceError(
        "missing bound after '\(label):' in @\(tag.name)",
        line: tag.line, column: tag.column)
    }
    return (label, rest)
  }

  private static func parseRange(
    _ body: String, tag: SwiftSourceTag
  ) throws -> SwiftSourceRangeBound {
    let inclusiveParts = body.components(separatedBy: "...")
    let exclusiveParts = body.components(separatedBy: "..<")
    let inclusive: Bool
    let parts: [String]
    if inclusiveParts.count == 2 && exclusiveParts.count == 1 {
      inclusive = true
      parts = inclusiveParts
    } else if exclusiveParts.count == 2 && inclusiveParts.count == 1 {
      inclusive = false
      parts = exclusiveParts
    } else {
      throw SwiftSourceError(
        "malformed @range bound '\(body)'; expected lo...hi or lo..<hi",
        line: tag.line, column: tag.column)
    }
    guard let lower = parseInteger(parts[0]), let upper = parseInteger(parts[1]) else {
      throw SwiftSourceError(
        "malformed @range bound '\(body)'; bounds must be integers",
        line: tag.line, column: tag.column)
    }
    guard Int32(exactly: lower) != nil && Int32(exactly: upper) != nil else {
      throw SwiftSourceError(
        "@range bound '\(body)' is out of finite 32-bit integer range",
        line: tag.line, column: tag.column)
    }
    if inclusive {
      guard lower <= upper else {
        throw SwiftSourceError(
          "@range lower bound \(lower) must be <= upper bound \(upper)",
          line: tag.line, column: tag.column)
      }
    } else {
      guard lower < upper else {
        throw SwiftSourceError(
          "@range lower bound \(lower) must be < upper bound \(upper)",
          line: tag.line, column: tag.column)
      }
    }
    let effectiveUpper = inclusive ? upper : upper - 1
    let (span, overflow) = effectiveUpper.subtractingReportingOverflow(lower)
    guard !overflow && span < maxRangeSpan else {
      throw SwiftSourceError(
        "@range bound '\(body)' exceeds maximum size of \(maxRangeSpan) values",
        line: tag.line, column: tag.column)
    }
    return SwiftSourceRangeBound(lower: lower, upper: upper, inclusive: inclusive)
  }

  private static func parseValues(
    _ body: String, tag: SwiftSourceTag
  ) throws -> SwiftSourceValueSet {
    var items: [String] = []
    var current = ""
    var inQuotes = false
    var escaped = false
    for character in body {
      if inQuotes {
        current.append(character)
        if escaped {
          escaped = false
        } else if character == "\\" {
          escaped = true
        } else if character == "\"" {
          inQuotes = false
        }
        continue
      }
      if character == "\"" {
        inQuotes = true
        current.append(character)
      } else if character == "," {
        items.append(current.trimmingCharacters(in: .whitespaces))
        current = ""
      } else {
        current.append(character)
      }
    }
    if inQuotes {
      throw SwiftSourceError(
        "unterminated string literal in @values", line: tag.line, column: tag.column)
    }
    items.append(current.trimmingCharacters(in: .whitespaces))
    guard !items.isEmpty && !items.contains(where: \.isEmpty) else {
      throw SwiftSourceError(
        "malformed @values list '\(body)'", line: tag.line, column: tag.column)
    }
    var integers: [Int] = []
    var seenIntegers = Set<Int>()
    var strings: [String] = []
    var seenStrings = Set<String>()
    for item in items {
      if item.hasPrefix("\"") {
        guard integers.isEmpty else {
          throw SwiftSourceError(
            "@values cannot mix integer and string literals",
            line: tag.line, column: tag.column)
        }
        let decoded = try parseStringLiteral(item, tag: tag)
        if seenStrings.insert(decoded).inserted { strings.append(decoded) }
      } else {
        guard strings.isEmpty else {
          throw SwiftSourceError(
            "@values cannot mix integer and string literals",
            line: tag.line, column: tag.column)
        }
        guard let value = parseInteger(item), Int32(exactly: value) != nil else {
          throw SwiftSourceError(
            "invalid value '\(item)' in @values; expected an integer or string literal",
            line: tag.line, column: tag.column)
        }
        if seenIntegers.insert(value).inserted { integers.append(value) }
      }
    }
    return strings.isEmpty ? .integers(integers) : .strings(strings)
  }

  private static func parseMaxLength(_ body: String, tag: SwiftSourceTag) throws -> Int {
    guard let value = parseInteger(body), value >= 0 && value <= maxCollectionLength else {
      throw SwiftSourceError(
        "@maxLength must be an integer between 0 and \(maxCollectionLength)",
        line: tag.line, column: tag.column)
    }
    return value
  }

  private static func parseInteger(_ raw: String) -> Int? {
    let cleaned = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "")
    guard !cleaned.isEmpty else { return nil }
    let digits = cleaned.hasPrefix("-") ? String(cleaned.dropFirst()) : cleaned
    guard !digits.isEmpty && digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
    return Int(cleaned)
  }

  private static func parseStringLiteral(_ raw: String, tag: SwiftSourceTag) throws -> String {
    guard raw.count >= 2 && raw.hasPrefix("\"") && raw.hasSuffix("\"") else {
      throw SwiftSourceError(
        "malformed string literal '\(raw)' in @values", line: tag.line, column: tag.column)
    }
    let inner = Array(raw.dropFirst().dropLast())
    var result = ""
    var index = 0
    while index < inner.count {
      let character = inner[index]
      if character == "\\" {
        index += 1
        guard index < inner.count else {
          throw SwiftSourceError(
            "unterminated escape in @values string literal",
            line: tag.line, column: tag.column)
        }
        switch inner[index] {
        case "\\": result.append("\\")
        case "\"": result.append("\"")
        case "n": result.append("\n")
        case "t": result.append("\t")
        case "r": result.append("\r")
        case "0": result.append("\0")
        default:
          throw SwiftSourceError(
            "unsupported escape '\\\(inner[index])' in @values string literal",
            line: tag.line, column: tag.column)
        }
      } else {
        result.append(character)
      }
      index += 1
    }
    return result
  }

  private static func isValidIdentifier(_ text: String) -> Bool {
    guard let first = text.first, first == "_" || (first.isASCII && first.isLetter) else {
      return false
    }
    return text.dropFirst().allSatisfy {
      $0 == "_" || ($0.isASCII && ($0.isLetter || $0.isNumber))
    }
  }

  private static func isTagNameCharacter(_ character: Character) -> Bool {
    character == "_" || character == "." || character == "-"
      || (character.isASCII && (character.isLetter || character.isNumber))
  }
}
