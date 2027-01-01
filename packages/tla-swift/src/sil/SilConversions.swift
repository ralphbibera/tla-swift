/// Swift passes `drop(_: Item?)` where a closure that takes an `Item` is expected by changing the
/// type alone, because an object and an optional one look the same in memory. They don't here, so a
/// copy of the function wraps them.
extension SilModule {
  mutating func adaptConvertedFunctions() {
    for symbol in order {
      guard let function = functions[symbol],
        function.lines.contains(where: { $0.contains(" = convert_function ") })
      else { continue }
      var made: [SilFunction] = []
      let lines = SilConversions(function.lines, functions).adapt { made.append($0) }
      for copy in made where functions[copy.symbol] == nil {
        functions[copy.symbol] = copy
        order.append(copy.symbol)
      }
      if let lines { function.lines = lines }
    }
  }
}

/// What a value needs where the type of a function changes.
private func wrapped(_ inner: String, in outer: String) -> String? {
  let (inner, outer) = (removeAttributes(inner).type, removeAttributes(outer).type)
  return outer == "Optional<\(inner)>" ? outer : nil
}

private struct SilConversions {
  private let lines: [Substring]
  private let functions: [String: SilFunction]
  private var definitions: [Int: String] = [:]
  private var given: [Int: String] = [:]

  init(_ lines: [Substring], _ functions: [String: SilFunction]) {
    (self.lines, self.functions) = (lines, functions)
    for line in lines {
      let text = withoutComment(String(line))
      if text.hasPrefix("bb") {
        for part in silSplit(silBetween(text + "\n", "(", "):\n") ?? "") {
          if let id = silValues(part).first, let type = silBetween(part + "\n", "$", "\n") {
            given[id] = type
          }
        }
      } else if let equals = text.range(of: " = "),
        let id = silValues(String(text[..<equals.lowerBound])).first
      {
        definitions[id] = String(text[equals.upperBound...])
      }
    }
  }

  /// The function that a value holds, with its type and the values that it captured.
  private func source(_ id: Int) -> (symbol: String, type: String, captured: [Int])? {
    guard let text = definitions[id] else { return nil }
    let name = text.prefix { $0 != " " }
    switch name {
    case "function_ref":
      guard let type = silBetween(text + "\n", " : $", "\n") else { return nil }
      return (String(text.dropFirst(13).prefix { $0 != " " }), type, [])
    case "partial_apply":
      let ids = silValues(text)
      guard let callee = ids.first, var found = source(callee), !text.contains(">(") else {
        return nil
      }
      found.captured += ids.dropFirst()
      return found
    case "thin_to_thick_function", "mark_dependence", "convert_function",
      "convert_escape_to_noescape", "copy_value", "begin_borrow":
      return silValues(text).first.flatMap(source)
    case "apply": return method(text)
    default: return nil
    }
  }

  /// `self.drop` is made by a function that takes the object and returns a closure that holds it.
  private func method(_ call: String) -> (symbol: String, type: String, captured: [Int])? {
    let ids = silValues(call)
    guard let callee = ids.first, let maker = source(callee), maker.captured.isEmpty,
      let function = functions[maker.symbol], function.blocks.count == 1,
      let entry = function.blocks.first, let end = entry.instructions.last, end.name == "return",
      let returned = end.operands.first,
      var made = SilConversions(function.lines, functions).source(returned)
    else { return nil }
    let places = made.captured.compactMap { id in entry.parameters.firstIndex { $0.id == id } }
    guard places.count == made.captured.count, entry.parameters.count == ids.count - 1 else {
      return nil
    }
    made.captured = places.map { ids[$0 + 1] }
    return made
  }

  /// The type of a closure whose function isn't known here.
  private func type(_ id: Int) -> String? {
    if let type = given[id] { return type }
    guard let text = definitions[id], text.hasPrefix("apply "),
      let own = silBetween(text + "\n", " : $", "\n"), !own.contains("<"),
      let result = SilAdapter.split(own)?.results.first
    else { return nil }
    return result
  }

  func adapt(_ add: (SilFunction) -> Void) -> [Substring]? {
    var next = (definitions.keys.max() ?? 0) + (given.keys.max() ?? 0) + 1
    var didChange = false
    let adapted = lines.flatMap { line -> [Substring] in
      let text = withoutComment(String(line))
      guard let equals = text.range(of: " = convert_function "),
        let wanted = silBetween(text + "\n", " to $", "\n"),
        let id = silValues(String(text[..<equals.lowerBound])).first,
        let operand = silValues(String(text[equals.upperBound...])).first
      else { return [line] }
      guard let (symbol, type, captured) = source(operand) else {
        guard let type = type(operand), SilAdapter(type, to: wanted, captures: 0) != nil else {
          return [line]
        }
        didChange = true
        return ["  %\(id) = convert_optional_function %\(operand)"]
      }
      guard let adapter = SilAdapter(type, to: wanted, captures: captured.count) else {
        return [line]
      }
      didChange = true
      guard let target = functions[symbol], let copy = adapter.adapt(target) else {
        return ["  %\(id) = convert_optional_function %\(operand)"]
      }
      add(copy)
      let reference = next
      next += 1
      let values = captured.map { "%\($0)" }.joined(separator: ", ")
      let closure =
        captured.isEmpty
        ? "thin_to_thick_function %\(reference) to $\(wanted)"
        : "partial_apply [callee_guaranteed] %\(reference)(\(values)) : $\(adapter.type)"
      return [
        "  %\(reference) = function_ref \(copy.symbol) : $\(adapter.type)", "  %\(id) = \(closure)",
      ]
    }
    return didChange ? adapted : nil
  }
}

/// The difference between the type of a function and the one that its caller expects.
private struct SilAdapter {
  /// The type of the copy.
  let type: String
  /// The place of each parameter that the caller gives without the optional.
  private let parameters: [Int]
  /// The optional type that the caller expects, when the function returns what is in it.
  private let result: String?

  init?(_ own: String, to wanted: String, captures: Int) {
    guard !wanted.contains("@substituted"), !own.contains("@substituted") else { return nil }
    let (mine, theirs) = (Self.split(own), Self.split(wanted))
    guard let mine, let theirs, mine.parameters.count == theirs.parameters.count + captures else {
      return nil
    }
    var changed: [Int] = []
    var all = mine.parameters
    for (index, expected) in theirs.parameters.enumerated()
    where wrapped(expected, in: all[index]) != nil {
      changed.append(index)
      all[index] = expected
    }
    var results = mine.results
    var returned: String?
    if let first = results.first, let expected = theirs.results.first {
      returned = wrapped(first, in: expected)
      if returned != nil { results[0] = expected }
    }
    guard !changed.isEmpty || returned != nil else { return nil }
    parameters = changed
    result = returned
    let list = results.count == 1 ? results[0] : "(\(results.joined(separator: ", ")))"
    type = "\(mine.head)(\(all.joined(separator: ", "))) -> \(list)"
  }

  /// `@convention(thin) (A, B) -> (R, @error E)` without what it says about isolation.
  static func split(
    _ type: String
  ) -> (head: String, parameters: [String], results: [String])? {
    let parameters = SilTranslator.parameterTypes(type)
    guard !type.contains(" for <"), let arrow = findOutsideBrackets(" -> ", in: type) else {
      return nil
    }
    let list = "(\(parameters.joined(separator: ", ")))"
    let results = String(type[arrow.upperBound...])
    guard let start = type.range(of: list) else { return nil }
    return (
      String(type[..<start.lowerBound]), parameters,
      results.hasPrefix("(") && results.hasSuffix(")")
        ? silSplit(String(results.dropFirst().dropLast())) : [results]
    )
  }

  /// The function with the values wrapped where they come in and where they go out.
  func adapt(_ function: SilFunction) -> SilFunction? {
    guard !function.type.hasPrefix("<"),
      let start = function.lines.firstIndex(where: { $0.hasPrefix("bb0") })
    else { return nil }
    let entry = withoutComment(String(function.lines[start]))
    var inputs = silSplit(silBetween(entry + "\n", "(", "):\n") ?? "")
    let expected = SilTranslator.parameterTypes(type)
    guard inputs.count == expected.count else { return nil }
    var next = function.lines.flatMap { silValues(withoutComment(String($0))) }.max() ?? 0
    var first: [Substring] = []
    for index in parameters {
      guard let id = silValues(inputs[index]).first else { return nil }
      next += 1
      let inner = removeAttributes(expected[index]).type
      inputs[index] = "%\(next) : $\(inner)"
      first.append(
        "  %\(id) = enum $Optional<\(inner)>, #Optional.some!enumelt, %\(next)")
    }
    var lines = Array(function.lines[..<start])
    lines.append("bb0(\(inputs.joined(separator: ", "))):")
    lines += first
    for line in function.lines[(start + 1)...] {
      guard let result, line.hasPrefix("  return "), let id = silValues(String(line)).first else {
        lines.append(line)
        continue
      }
      next += 1
      lines += [
        "  %\(next) = enum $\(result), #Optional.some!enumelt, %\(id)", "  return %\(next)",
      ]
    }
    let places = parameters.map(String.init).joined(separator: "_")
    let copy = SilFunction(
      symbol: "\(function.symbol)TlaOptional\(places)\(result == nil ? "" : "r")",
      name: function.name, isPrivate: true, isLibrary: function.isLibrary, isGlobalAccessor: false,
      type: type)
    copy.lines = lines
    copy.isForeign = function.isForeign
    copy.isolationNote = function.isolationNote
    copy.isThunk = function.isThunk
    return copy
  }
}
