struct GeneratedVariable {
  let name: String
  let type: String
  let initial: String
}

struct GeneratedParameter {
  let name: String
  let type: String
  var initial: String?
}

struct GeneratedFunction {
  let name: String
  var parameters: [GeneratedParameter] = []
  var result: String?
  var isPrivate = false
  let body: [String]
}

struct GeneratedInvariant {
  let name: String
  let expression: String
}

/// A small Swift state program that is given to the checker and compiled with swiftc.
struct GeneratedProgram {
  let id: Int
  var family = ""
  var features: [String] = []
  /// Lines before the program's own declarations.
  var header: [String] = []
  var variables: [GeneratedVariable] = []
  var functions: [GeneratedFunction] = []
  var invariants: [GeneratedInvariant] = []
}

extension GeneratedFunction {
  func lines(prefix: String, indent: String) -> [String] {
    let list = parameters.map { parameter in
      "_ \(parameter.name): \(parameter.type)" + (parameter.initial.map { " = \($0)" } ?? "")
    }
    let result = result.map { " -> \($0)" } ?? ""
    let start = "\(indent)\(prefix)func \(name)(\(list.joined(separator: ", ")))\(result) {"
    return [start] + body.map { "\(indent)  \($0)" } + ["\(indent)}"]
  }
}

extension GeneratedProgram {
  /// The program as the checker reads it.
  var sourceLines: [String] {
    header + variables.map { "var \($0.name): \($0.type) = \($0.initial)" }
      + functions.flatMap { $0.lines(prefix: $0.isPrivate ? "private " : "", indent: "") }
      + invariants.map { "func \($0.name)() -> Bool { return \($0.expression) }" }
  }

  /// The same program as a type, so that one file can hold many programs.
  var typeLines: [String] {
    header + ["struct P\(id) {"]
      + variables.map { "  static var \($0.name): \($0.type) = \($0.initial)" }
      + functions.flatMap {
        $0.lines(prefix: $0.isPrivate ? "private static " : "static ", indent: "  ")
      }
      + invariants.map { "  static func \($0.name)() -> Bool { return \($0.expression) }" } + ["}"]
  }
}
