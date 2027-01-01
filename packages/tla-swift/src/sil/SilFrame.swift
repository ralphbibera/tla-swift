/// What a check of a program tries, for `-frame`.
struct SilFrame {
  /// The values of a parameter are nil when earlier calls make them.
  let actions: [(action: SilView.Action, values: [String?])]
  let rules: [String]
  let module: String
  let constants: String
  let textMode: SwiftTextMode

  func text(_ view: SilView?) throws -> String {
    guard let view else { return "" }
    let known = actions.flatMap { action, values in
      values.enumerated().compactMap { index, set in
        set.map { (set: $0, type: action.parameters[index]) }
      }
    }
    var listed =
      try known.isEmpty
      ? []
      : listValues(
        known.map(\.set), module: module, constants: constants, view: view,
        textMode: textMode,
        types: known.map(\.type), limit: 50)[...]
    let steps = actions.map { action, values -> String in
      let names = values.indices.map { $0 < action.names.count ? action.names[$0] : "p\($0 + 1)" }
      let choices = zip(names, values).map { name, set in
        "\(name) \\in \(set == nil ? "values that earlier calls returned" : braced(listed.removeFirst()))"
      }
      let call = action.name + (names.isEmpty ? "" : "(\(names.joined(separator: ", ")))")
      return choices.isEmpty ? call : "\\E \(choices.joined(separator: ", ")) : \(call)"
    }
    var lines = ["---- MODULE Frame ----"]
    let variables = view.variables.filter { !["returned", "childTasks"].contains($0) }
    if !variables.isEmpty { lines.append("VARIABLES \(variables.joined(separator: ", "))") }
    lines.append("Next ==")
    lines += steps.isEmpty ? ["  no action"] : steps.map { "  \\/ \($0)" }
    lines.append("====")
    if !rules.isEmpty { lines += ["RULES"] + rules.map { "  \($0)" } }
    return silWritten(lines.joined(separator: "\n") + "\n")
  }

  private func braced(_ values: String) -> String {
    values.contains("...") && !values.contains(",")
      ? values.replacingOccurrences(of: "...", with: "..") : "{\(values)}"
  }
}

/// The names of the parameters of a function inside it, as far as its declaration says.
func silParameterNames(_ function: SilFunction, in module: SilModule) -> [String] {
  let labels = silBetween(function.name + "\n", "(", ")\n")?.split(separator: ":").map(String.init)
  let owner = silWithoutArguments(
    String(function.name.prefix { $0 != "(" })
  ).split(separator: ".").dropLast().joined(separator: ".").replacingOccurrences(
    of: "static ", with: "")
  for declaration in module.declarations where declaration.owner == owner {
    guard let signature = SilSignature(declaration.text),
      signature.name(in: owner) == silWithoutArguments(function.name),
      let open = declaration.text.firstIndex(of: "("),
      let close = findClosing(open, in: declaration.text)
    else { continue }
    return silSplit(String(declaration.text[declaration.text.index(after: open)..<close])).map {
      String($0.prefix { $0 != ":" }.split(separator: " ").last ?? "_")
    }
  }
  return (labels ?? []).enumerated().map { $1 == "_" ? "p\($0 + 1)" : $1 }
}
