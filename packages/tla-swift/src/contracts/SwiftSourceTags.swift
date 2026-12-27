import Foundation

struct SwiftSourceTag: Equatable {
  let name: String
  let comment: String
  let line: Int
  let column: Int
}

/// Tag vocabulary for Swift source contracts, ported from the reference tla-ts tags.
enum SwiftSourceTags {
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

  static let knownTags: Set<String> = valueTags.union(["fair", "strongFair", "symmetric"])

  static let argumentTags: Set<String> = ["leadsTo", "refines", "ensures", "requires"]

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
      tags.append(SwiftSourceTag(name: name, comment: comment, line: line, column: column))
    }
    return tags
  }

  private static func isTagNameCharacter(_ character: Character) -> Bool {
    character == "_" || character == "." || character == "-"
      || (character.isASCII && (character.isLetter || character.isNumber))
  }
}
