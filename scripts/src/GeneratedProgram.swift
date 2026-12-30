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
    var list: [String] = []
    for parameter in parameters {
      var text = "_ \(parameter.name): \(parameter.type)"
      if let initial = parameter.initial { text += " = \(initial)" }
      list.append(text)
    }
    let result = result.map { " -> \($0)" } ?? ""
    var lines = ["\(indent)\(prefix)func \(name)(\(list.joined(separator: ", ")))\(result) {"]
    for line in body { lines.append("\(indent)  \(line)") }
    lines.append("\(indent)}")
    return lines
  }
}

extension GeneratedProgram {
  /// The program as the checker reads it.
  var sourceLines: [String] {
    var lines = header
    for variable in variables {
      lines.append("var \(variable.name): \(variable.type) = \(variable.initial)")
    }
    for function in functions {
      lines += function.lines(prefix: function.isPrivate ? "private " : "", indent: "")
    }
    for invariant in invariants {
      lines.append("/// @always")
      lines.append("func \(invariant.name)() -> Bool { return \(invariant.expression) }")
    }
    return lines
  }

  /// The same program as a type, so that one file can hold many programs.
  var typeLines: [String] {
    var lines = header
    lines.append("struct P\(id) {")
    for variable in variables {
      lines.append("  static var \(variable.name): \(variable.type) = \(variable.initial)")
    }
    for function in functions {
      let prefix = function.isPrivate ? "private static " : "static "
      lines += function.lines(prefix: prefix, indent: "  ")
    }
    for invariant in invariants {
      lines.append("  static func \(invariant.name)() -> Bool { return \(invariant.expression) }")
    }
    lines.append("}")
    return lines
  }
}
