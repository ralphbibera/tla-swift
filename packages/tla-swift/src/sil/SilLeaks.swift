import Foundation

/// The rule that a program with continuations gets without asking for it.
let silLeakRule = "ContinuationsAreResumed"

/// Finds the continuations that later calls can still resume.
struct SilLeaks {
  let module: SilModule
  /// What later calls can reach, as a type and a TLA+ value.
  let roots: [(type: String, value: String)]

  /// The set of the objects and continuations in a value, or nil when it can't hold any.
  private func find(in type: String, _ value: String, _ depth: Int = 0) throws -> String? {
    guard module.nominals.canHoldObjects(type) else { return nil }
    let name = canonicalType(type)
    if ["CheckedContinuation<", "UnsafeContinuation<"].contains(where: name.hasPrefix) {
      return "{<<\"continuation\", \(value)>>}"
    }
    if ["AsyncStream<", "AsyncThrowingStream<"].contains(where: name.hasPrefix),
      let item = silArguments(name).first, !module.nominals.canHoldObjects(item)
    {
      return nil
    }
    if name.hasPrefix("Task<") || name == "NSLock" { return nil }
    let refusal = SilError(description: "a \(name) can hold one")
    guard depth < 8 else { throw refusal }
    let item = "silItem\(depth)"
    if name.hasPrefix("Optional<"), let inside = silArguments(name).first {
      return try find(in: inside, "\(value).v", depth + 1).map {
        "(IF \(value).t = \"some\" THEN \($0) ELSE {})"
      }
    }
    if name.hasPrefix("Array<") || name.hasPrefix("Dictionary<"),
      let inside = silArguments(name).last,
      name.hasPrefix("Array<") || !module.nominals.canHoldObjects(silArguments(name)[0])
    {
      return try find(in: inside, "\(value)[\(item)]", depth + 1).map {
        "(UNION {\($0) : \(item) \\in DOMAIN \(value)})"
      }
    }
    guard let nominal = module.nominals[name], !nominal.isForeign else { throw refusal }
    var parts: [String] = []
    switch nominal.kind {
    case .object: return "{<<\"object\", \(value)>>}"
    case .structure:
      parts = try nominal.fields.compactMap {
        try find(in: $0.type, "\(value).\($0.name)", depth + 1)
      }
    case .enumeration:
      for (name, payload) in nominal.cases {
        guard let payload, module.nominals.canHoldObjects(payload) else { continue }
        guard silSplit(payload).count == 1,
          let found = try find(in: payload, "\(value).v", depth + 1)
        else { throw refusal }
        parts.append("(IF \(value).t = \"\(name)\" THEN \(found) ELSE {})")
      }
    }
    return parts.isEmpty ? nil : "(\(parts.joined(separator: " \\cup ")))"
  }

  /// The definitions that end in the rule. `tasks` are the async functions with slots.
  func definitions(tasks: [String]) throws -> String {
    var classes: [String] = []
    for (name, nominal) in module.nominals.declared.sorted(by: { $0.key < $1.key })
    where nominal.kind == .object && !nominal.isForeign {
      let found = try nominal.fields.compactMap { try find(in: $0.type, "silObject.\($0.name)") }
      if !found.isEmpty {
        classes.append(
          "IF silObject.cls = \"\(name)\" THEN \(found.joined(separator: " \\cup ")) ELSE ")
      }
    }
    let first = try roots.compactMap { try find(in: $0.type, $0.value) }
    let slots = tasks.map {
      "{SilTasks.\($0)[silI].stack : silI \\in DOMAIN SilTasks.\($0)}"
    }
    let stacks =
      (slots + [
        "{SilChildren.held[silI].stack : silI \\in DOMAIN SilChildren.held}",
        "{silTask[2] : silTask \\in DOMAIN SilChildren.loose}",
      ])
    // A stack is looked at by what it waits for, so that two stacks are never compared.
    let waiting = stacks.map { set in
      set.replacingOccurrences(of: "{", with: "{SilWaitsFor(").replacingOccurrences(
        of: " : sil", with: ") : sil")
    }
    return """
      SilWaitsFor(silStack) ==
        IF silStack = <<>> THEN -1
        ELSE IF "continuation" \\in DOMAIN Head(silStack) /\\ SilChildren.waits[Head(silStack).continuation].isOpen
        THEN Head(silStack).continuation ELSE 0
      SilFoundIn(silObject) == \(classes.joined())\("{}")
      RECURSIVE SilReachable(_)
      SilReachable(silFound) ==
        LET more == (UNION {SilFoundIn(H[silPart[2]]) : silPart \\in {silPart \\in silFound : silPart[1] = "object"}}) \\ silFound
        IN IF more = {} THEN silFound ELSE SilReachable(silFound \\cup more)
      \(silLeakRule) ==
        LET waits == (\(waiting.joined(separator: " \\cup "))) \\ {-1} IN
        IF waits = {} \\/ 0 \\in waits THEN TRUE
        ELSE LET found == SilReachable(\(first.isEmpty ? "{}" : first.joined(separator: " \\cup "))) IN
             \\A silWait \\in waits : <<"continuation", silWait>> \\in found
      """
  }
}
