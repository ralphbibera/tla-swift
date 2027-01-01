import Foundation

/// The functions of a file in the SIL that the compiler prints, with what each of them refers to.
struct AuditSil {
  struct Function {
    let name: String
    /// Symbols, and the methods that an object finds in the table of its class, such as `#A.f: (A) -> () -> ()`.
    var references: [String] = []
    var isFirstValue: Bool { name.hasPrefix("variable initialization expression of ") }
  }

  static let moduleName = "Audit"
  private static let mangledModule = "\(moduleName.count)\(moduleName)"

  private(set) var functions: [String: Function] = [:]
  /// The names of the functions of other modules, by symbol.
  private(set) var libraryNames: [String: String] = [:]
  private(set) var overrides: [String: [String]] = [:]

  init(_ text: String) {
    var comment: String?
    var current: String?
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      if let symbol = current {
        if line.hasPrefix("}") {
          current = nil
        } else if let found = line.firstMatch(
          of: /= (?:dynamic_|prev_dynamic_)?function_ref @(\S+)/)
        {
          functions[symbol]?.references.append(Self.withoutFileHash(found.1))
        } else if let found = line.firstMatch(
          of: /= (?:class|objc|witness|super|objc_super)_method .*?, (#\S+) : (.*?), \$/)
        {
          functions[symbol]?.references.append("\(found.1): \(found.2)")
        }
      } else if line.hasPrefix("// ") {
        // The name comes first, before lines such as "// Isolation: unspecified".
        comment = comment ?? String(line.dropFirst(3))
      } else if line.hasPrefix("sil "), let found = line.firstMatch(of: #/ @(\S+) : /#) {
        let symbol = Self.withoutFileHash(found.1)
        let name = comment ?? symbol
        let isLibrary = symbol.hasPrefix("$s") && !symbol.contains(Self.mangledModule)
        if line.hasSuffix("{"), !isLibrary {
          functions[symbol] = Function(name: name)
          current = symbol
        } else {
          libraryNames[symbol] = name
        }
        comment = nil
      } else if let found = line.firstMatch(of: /^  (#\S+: .*) : @(\S+)/) {
        overrides[String(found.1), default: []].append(Self.withoutFileHash(found.2))
      } else {
        comment = nil
      }
    }
  }

  /// The symbol of a private function has a hash of the name of its file.
  private static func withoutFileHash(_ symbol: Substring) -> String {
    String(symbol).replacing(/33_[0-9A-F]{32}/, with: "")
  }

  /// What a reference leads to. It is more than one function when a subclass has its own.
  func resolve(_ reference: String) -> [String] {
    reference.hasPrefix("#") ? overrides[reference] ?? [] : [reference]
  }
}

enum AuditCoverage: Equatable {
  case complete
  case uncalled(String)
  case undecided(String)
}

/// The name of a function as the checker and the compiler both write it: without generic types, the
/// two forms of a class's init, and the accessor of a value that is only read.
func plainFunctionName(_ text: String) -> String {
  var name = text
  while let generic = name.firstMatch(of: /<(?:[A-Za-z_][^<>()]*)?>/) {
    name.removeSubrange(generic.range)
  }
  return name.replacing("__allocating_init", with: "init").replacing(".().", with: ".")
    .replacing(/\.(?:getter|read|_read)$/, with: "").replacing(
      /\.(?:modify|_modify)$/, with: ".setter")
}

/// What a check that passed says about the functions that it called.
private struct AuditEvidence {
  private(set) var called: [String: Int] = [:]
  private(set) var starts: [String: Int] = [:]
  private(set) var rules: [String] = []
  private(set) var state = ""
  private(set) var leftOut: [String] = []

  init(_ output: [String]) {
    // A check that starts again with fewer functions prints its notes again.
    let first = output.lastIndex { $0.hasPrefix("state: ") } ?? output.startIndex
    for line in output[first...] {
      guard let colon = line.firstRange(of: ": ") else { continue }
      let text = line[colon.upperBound...]
      switch line[..<colon.lowerBound] {
      case "state": state = plainFunctionName(String(text))
      case "rules" where !text.hasPrefix("none"):
        rules = text.split(separator: ", ").map(String.init)
      case "starts": starts = Self.count(text)
      case "actions", "called in every state to find a crash",
        "called with each value tried to find a crash",
        "called only by the rules, with their values",
        "not called because nothing in them can crash":
        called.merge(Self.count(text), uniquingKeysWith: max)
      case "NOT COVERED by this result" where !text.contains(" with a value that isn't empty"):
        leftOut.append(plainFunctionName(String(text)))
      default: break
      }
    }
  }

  private static func count(_ list: Substring) -> [String: Int] {
    // A function that is called with two types, or on two objects, is still one function.
    var counts: [String: Int] = [:]
    var narrowed: Set<String> = []
    for item in list.split(separator: ", ") {
      let name = plainFunctionName(String(item.replacing(#/ (?:with|on) .*$/#, with: "")))
      if item.contains(" with ") || item.contains(" on "), !narrowed.insert(name).inserted {
        continue
      }
      counts[name, default: 0] += 1
    }
    return counts
  }
}

/// Whether a check that passed called, or looked at, every function of the program that the calls
/// of its `.call` file call. `program` is the SIL of the case, and `calls` is that of both files.
func findCoverage(program: AuditSil, calls: AuditSil, output: [String]) -> AuditCoverage {
  let evidence = AuditEvidence(output)
  // The init that only fills an object has the same name as the one that makes it.
  let named = program.functions.filter { !$0.key.hasSuffix("fc") }
    .mapValues { plainFunctionName($0.name) }
  let counts = Dictionary(named.values.map { ($0, 1) }, uniquingKeysWith: +)
  var undecided: String?
  for reference in findProgramReferences(program: program, calls: calls) {
    let targets = calls.resolve(reference).filter { named[$0] != nil }
    guard !targets.isEmpty else {
      undecided = undecided ?? "can't tell which function \(reference.prefix { $0 != ":" }) is"
      continue
    }
    for symbol in targets {
      guard let name = named[symbol] else { continue }
      switch decide(symbol, name, program: program, counts: counts, evidence: evidence) {
      case .complete: continue
      case .uncalled where targets.count > 1:
        undecided = undecided ?? "can't tell which function \(reference.prefix { $0 != ":" }) is"
      case .uncalled(let name): return .uncalled(name)
      case .undecided(let reason): undecided = undecided ?? reason
      }
    }
  }
  return undecided.map(AuditCoverage.undecided) ?? .complete
}

/// What the `.call` file runs without a call of its own and the output names as not covered: a first
/// value, a default argument or a deinit.
func findNamedLimit(calls: AuditSil, output: [String]) -> String? {
  var seen: Set = ["main", "async_Main"]
  var pending = Array(seen)
  var names: [String] = []
  while let symbol = pending.popLast() {
    guard let function = calls.functions[symbol] else { continue }
    let name = plainFunctionName(function.name)
    if name.hasSuffix(".unsafeMutableAddressor") {
      names.append("the first value of \(name.dropLast(".unsafeMutableAddressor".count)) ")
    } else if name.hasPrefix("default argument ") {
      names.append(name)
    } else if let start = name.firstRange(of: ".init(") {
      names.append("what \(name[..<start.lowerBound]).deinit does")
    }
    for target in function.references.flatMap(calls.resolve) where seen.insert(target).inserted {
      pending.append(target)
    }
  }
  let limits = output.filter { $0.hasPrefix("NOT COVERED by this result: ") }
  return names.sorted().first { name in limits.contains { $0.contains(name) } }
}

/// What the code of a `.call` file refers to in the program, also in its own functions and in the
/// default arguments that it leaves out.
private func findProgramReferences(program: AuditSil, calls: AuditSil) -> [String] {
  var found: [String] = []
  var seen: Set = ["main", "async_Main"]
  var pending = ["async_Main", "main"]
  while let symbol = pending.popLast() {
    for reference in calls.functions[symbol]?.references ?? [] where seen.insert(reference).inserted
    {
      let function = calls.functions[reference]
      if reference.hasPrefix("#") {
        found.append(reference)
      } else if let function,
        program.functions[reference] == nil
          || function.name.hasPrefix("default argument ") || function.isFirstValue
      {
        pending.append(reference)
      } else if let function, !function.name.hasSuffix(".unsafeMutableAddressor") {
        found.append(reference)
      }
    }
  }
  return found
}

private func decide(
  _ symbol: String, _ name: String, program: AuditSil, counts: [String: Int],
  evidence: AuditEvidence
) -> AuditCoverage {
  let count = counts[name] ?? 0
  let called = evidence.called[name] ?? 0
  if called >= count { return .complete }
  if called > 0 { return .undecided("can't tell which \(name) the check calls") }

  let path = name.prefix { $0 != "(" }
  let base = path.split(separator: ".").last ?? path
  if evidence.rules.contains(String(base)) {
    let isOnly =
      counts.keys.filter { $0.prefix { $0 != "(" }.split(separator: ".").last == base }
      .map { counts[$0] ?? 0 } == [1]
    return isOnly ? .complete : .undecided("can't tell which \(base) is the rule")
  }

  if base == "init" {
    let owner = path.dropLast(".init".count)
    guard owner == evidence.state else {
      return isPlain(symbol, in: program)
        ? .complete : .undecided("can't tell whether the check calls \(name)")
    }
    if !evidence.starts.isEmpty {
      let started = evidence.starts[name] ?? 0
      if started >= count { return .complete }
      return started == 0
        ? .uncalled(name) : .undecided("can't tell which \(name) the check starts with")
    }
    func isLeftOut(_ name: String) -> Bool { evidence.leftOut.contains { $0.contains(name) } }
    if isLeftOut(name) { return .uncalled(name) }
    let others = counts.keys.filter { $0.hasPrefix("\(owner).init(") && $0 != name }
    return count == 1 && others.allSatisfy(isLeftOut)
      ? .complete : .undecided("can't tell which init the check starts with")
  }
  if program.functions[symbol]?.name.hasSuffix(".getter") == true, isPlain(symbol, in: program) {
    return .complete
  }
  if evidence.called.keys.contains(where: {
    $0.hasSuffix(".\(name.dropFirst(path.count - base.count))")
  }) {
    return .undecided("can't tell whether the check calls \(name) or that of another type")
  }
  return .uncalled(name)
}

/// Whether a function does nothing but store its arguments and literals, or read what is stored.
private func isPlain(_ symbol: String, in program: AuditSil) -> Bool {
  var seen: Set = [symbol]
  var pending = [symbol]
  while let next = pending.popLast() {
    guard let function = program.functions[next] else {
      let name = program.libraryNames[next] ?? ""
      guard name.contains("Literal:") || name.hasSuffix("UninitializedArray<A>(_:)") else {
        return false
      }
      continue
    }
    guard next == symbol || function.isFirstValue || function.name.contains("init(") else {
      return false
    }
    pending += function.references.filter { seen.insert($0).inserted }
  }
  return true
}
