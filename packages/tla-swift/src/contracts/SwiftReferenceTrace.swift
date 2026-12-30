import Foundation

struct SwiftReferenceTrace {
  struct Variable {
    let name: String
    let type: SwiftSourceType
  }

  let variables: [Variable]
  let heapVariables: [String: String]
  let classes: Set<String>
  let structs: [String: SwiftSourceStruct]

  private indirect enum Printed {
    case atom(String)
    case record([(String, Printed)])
    case tuple([Printed])

    var text: String {
      switch self {
      case .atom(let text): return text
      case .record(let fields):
        return "[" + fields.map { "\($0.0) |-> \($0.1.text)" }.joined(separator: ", ") + "]"
      case .tuple(let values):
        return "<<" + values.map(\.text).joined(separator: ", ") + ">>"
      }
    }

    func field(_ name: String) -> Printed? {
      guard case .record(let fields) = self else { return nil }
      return fields.first(where: { $0.0 == name })?.1
    }

    var tupleValues: [Printed]? {
      if case .tuple(let values) = self { return values }
      return nil
    }

    var integerValue: Int? {
      guard case .atom(let text) = self else { return nil }
      return Int(text)
    }
  }

  private struct PrintedParser {
    let characters: [Character]
    var index = 0

    init(_ text: String) { characters = Array(text) }

    mutating func skipSpace() {
      while index < characters.count, characters[index].isWhitespace { index += 1 }
    }

    mutating func parse() -> Printed? {
      skipSpace()
      return parseValue()
    }

    mutating func parseValue() -> Printed? {
      skipSpace()
      guard index < characters.count else { return nil }
      if characters[index] == "[" {
        index += 1
        var fields: [(String, Printed)] = []
        skipSpace()
        if index < characters.count, characters[index] == "]" {
          index += 1
          return .record(fields)
        }
        while index < characters.count {
          skipSpace()
          guard let key = parseToken(until: "|]") else { return nil }
          while index < characters.count, characters[index].isWhitespace { index += 1 }
          if index + 2 <= characters.count,
            String(characters[index..<min(index + 3, characters.count)]) == "|->"
          {
            index += 3
          } else {
            return nil
          }
          guard let value = parseValue() else { return nil }
          fields.append((key.trimmingCharacters(in: .whitespaces), value))
          skipSpace()
          if index < characters.count, characters[index] == "," {
            index += 1
            continue
          }
          if index < characters.count, characters[index] == "]" {
            index += 1
            break
          }
          return nil
        }
        return .record(fields)
      }
      if index + 1 < characters.count, characters[index] == "<", characters[index + 1] == "<" {
        index += 2
        var values: [Printed] = []
        skipSpace()
        if index + 1 < characters.count, characters[index] == ">", characters[index + 1] == ">" {
          index += 2
          return .tuple(values)
        }
        while index < characters.count {
          guard let value = parseValue() else { return nil }
          values.append(value)
          skipSpace()
          if index < characters.count, characters[index] == "," {
            index += 1
            continue
          }
          if index + 1 < characters.count, characters[index] == ">",
            characters[index + 1] == ">"
          {
            index += 2
            break
          }
          return nil
        }
        return .tuple(values)
      }
      if characters[index] == "\"" {
        let start = index
        index += 1
        while index < characters.count {
          if characters[index] == "\\" {
            index = min(index + 2, characters.count)
            continue
          }
          let character = characters[index]
          index += 1
          if character == "\"" { break }
        }
        return .atom(String(characters[start..<index]))
      }
      guard let token = parseToken(until: ",]}") else { return nil }
      return .atom(token.trimmingCharacters(in: .whitespaces))
    }

    mutating func parseToken(until stop: String) -> String? {
      let start = index
      while index < characters.count {
        let character = characters[index]
        if stop.contains(character) { break }
        index += 1
      }
      guard index > start else { return nil }
      return String(characters[start..<index])
    }
  }

  private static func containsReference(
    _ type: SwiftSourceType, classes: Set<String>, structs: [String: SwiftSourceStruct],
    visited: Set<String> = []
  ) -> Bool {
    switch type {
    case .named(let name):
      if classes.contains(name) { return true }
      guard !visited.contains(name), let declaration = structs[name] else { return false }
      var seen = visited
      seen.insert(name)
      return declaration.fields.contains {
        containsReference($0.type, classes: classes, structs: structs, visited: seen)
      }
    case .optional(let inner), .array(let inner), .set(let inner):
      return containsReference(inner, classes: classes, structs: structs, visited: visited)
    case .dictionary(let key, let value):
      return containsReference(key, classes: classes, structs: structs, visited: visited)
        || containsReference(value, classes: classes, structs: structs, visited: visited)
    case .tuple(let elements):
      return elements.contains {
        containsReference($0, classes: classes, structs: structs, visited: visited)
      }
    case .labeledTuple(let fields):
      return fields.contains {
        containsReference($0.type, classes: classes, structs: structs, visited: visited)
      }
    case .function:
      return false
    case .int, .uint, .bool, .string:
      return false
    }
  }

  private static func displayName(_ name: String) -> String {
    let prefix = "TlaSwiftStatic_"
    guard name.hasPrefix(prefix) else { return name }
    let rest = name.dropFirst(prefix.count)
    guard let underscore = rest.firstIndex(of: "_") else { return String(rest) }
    return String(rest[..<underscore]) + "." + String(rest[rest.index(after: underscore)...])
  }

  private static func isNil(_ value: Printed) -> Bool {
    if case .atom(let text) = value { return text == "Null" }
    return false
  }

  func format(_ fields: [(String, Value)]) throws -> String? {
    guard !variables.isEmpty else { return nil }
    var values: [String: Printed] = [:]
    for field in fields {
      var parser = PrintedParser(try formatValue(field.1))
      if let parsed = parser.parse() { values[field.0] = parsed }
    }
    var heaps: [String: [Int: Printed]] = [:]
    for className in classes {
      guard let heapName = heapVariables[className], let raw = values[heapName],
        let elements = raw.tupleValues
      else { continue }
      var entries: [Int: Printed] = [:]
      for (index, element) in elements.enumerated() { entries[index + 1] = element }
      heaps[className] = entries
    }

    var labels: [String: String] = [:]
    let prefix = variables.count > 1 ? "/\\ " : ""
    func recordFields(_ className: String, _ id: Int) -> [(String, SwiftSourceType?, Printed)] {
      guard let record = heaps[className]?[id], let declaration = structs[className] else {
        return []
      }
      var result: [(String, SwiftSourceType?, Printed)] = []
      for field in declaration.fields {
        guard let value = record.field(field.name) else { continue }
        result.append((field.name, field.type, value))
      }
      return result
    }
    var lines: [String] = []
    func emit(_ line: String) { lines.append(line) }
    func render(path: String, type: SwiftSourceType, value: Printed) {
      if case .optional(let inner) = type {
        if SwiftReferenceTrace.isNil(value) {
          emit("\(path) = nil")
        } else {
          render(path: path, type: inner, value: value)
        }
        return
      }
      if case .array(let inner) = type {
        if !SwiftReferenceTrace.containsReference(
          inner, classes: classes, structs: structs)
        {
          emit("\(path) = \(value.text)")
          return
        }
        guard let elements = value.tupleValues else {
          emit("\(path) = \(value.text)")
          return
        }
        if elements.isEmpty {
          emit("\(path) = []")
          return
        }
        for (index, element) in elements.enumerated() {
          render(path: "\(path)[\(index)]", type: inner, value: element)
        }
        return
      }
      if case .named(let className) = type, classes.contains(className) {
        guard let id = value.integerValue, id > 0 else {
          emit("\(path) = nil")
          return
        }
        let key = "\(className)#\(id)"
        if let existing = labels[key] {
          emit("\(path) === \(existing)")
          return
        }
        labels[key] = path
        let fields = recordFields(className, id)
        if fields.isEmpty {
          emit("\(path) = \(className)")
          return
        }
        for (name, type, fieldValue) in fields {
          render(path: "\(path).\(name)", type: type ?? .int, value: fieldValue)
        }
        return
      }
      if case .named(let structName) = type,
        let declaration = structs[structName],
        SwiftReferenceTrace.containsReference(type, classes: classes, structs: structs)
      {
        for field in declaration.fields {
          guard let fieldValue = value.field(field.name) else { continue }
          render(path: "\(path).\(field.name)", type: field.type, value: fieldValue)
        }
        return
      }
      emit("\(path) = \(value.text)")
    }

    for variable in variables {
      guard let value = values[variable.name] else { continue }
      let name = SwiftReferenceTrace.displayName(variable.name)
      let contains = SwiftReferenceTrace.containsReference(
        variable.type, classes: classes, structs: structs)
      if contains {
        render(path: name, type: variable.type, value: value)
      } else {
        emit("\(name) = \(value.text)")
      }
    }
    guard !lines.isEmpty else { return nil }
    return lines.map { prefix + $0 + "\n" }.joined()
  }
}
