import Foundation

enum SilRule: Equatable {
  case always, eventually, alwaysEventually, eventuallyAlways, constraint, view
  case leadsTo(String)
  case refines(String)
  case contract(SilContract)

  var isTemporal: Bool {
    switch self {
    case .always, .constraint, .view, .contract: return false
    default: return true
    }
  }
}

enum SilBound {
  case numbers(String, Int, Int)
  case strings(String)
  case length(Int)

  enum Kind { case number, string, collection }
  var kind: Kind {
    switch self {
    case .numbers: return .number
    case .strings: return .string
    case .length: return .collection
    }
  }

  func matches(_ type: String) -> Bool {
    switch self {
    case .numbers:
      return integerBitWidth(type) != nil && (type.hasPrefix("Int") || type.hasPrefix("UInt"))
    case .strings: return type == "String"
    case .length:
      return type.hasPrefix("Array<") || type.hasPrefix("Set<") || type.hasPrefix("Dictionary<")
    }
  }

  init(_ tag: String, _ body: String) throws {
    let error = SilError(description: "invalid @\(tag)(\(body))")
    func integer(_ text: String) throws -> Int {
      let value = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "")
      guard let number = Int32(value) else { throw error }
      return Int(number)
    }
    switch tag {
    case "range":
      let exclusive = body.contains("..<")
      let parts = body.components(separatedBy: exclusive ? "..<" : "...")
      guard parts.count == 2 else { throw error }
      let lower = try integer(parts[0])
      let upper = try integer(parts[1]) - (exclusive ? 1 : 0)
      guard lower <= upper, upper - lower < 1_000_000 else { throw error }
      self = .numbers("(\(lower))..(\(upper))", lower, upper)
    case "values":
      if body.hasPrefix("\"") {
        let values = try JSONDecoder().decode([String].self, from: Data("[\(body)]".utf8))
        let texts = try values.map { value in
          do {
            return try silComposedText(value, keepsBytes: true)
          } catch let error as SilError {
            throw SilError(
              description: "@values holds text that the checker can't try: \(error.description)")
          }
        }
        self = .strings("{" + texts.joined(separator: ", ") + "}")
      } else {
        let values = try body.components(separatedBy: ",").map(integer)
        guard let lower = values.min(), let upper = values.max() else { throw error }
        self = .numbers("{" + values.map { "(\($0))" }.joined(separator: ", ") + "}", lower, upper)
      }
    default:
      let length = try integer(body)
      guard (0...16).contains(length) else { throw error }
      self = .length(length)
    }
  }
}

/// A tag in a comment that isn't a documentation comment.
private func findIgnoredTag(_ line: String) -> String? {
  guard line.hasPrefix("//") || line.hasPrefix("/*") || line.hasPrefix("*") else { return nil }
  let text = line.drop { "/* \t".contains($0) }
  guard text.hasPrefix("@") else { return nil }
  let tag = String(text.dropFirst().prefix { $0.isLetter })
  let known = [
    "always", "eventually", "alwaysEventually", "eventuallyAlways", "leadsTo", "constraint",
    "view", "refines",
  ]
  return known.contains(tag) ? tag : nil
}

struct SilTags {
  var symmetric: [String] = []
  /// The actor or class whose calls must give the results of some order without overlap.
  var linearizable: String?
  /// Every tagged function, contracts included.
  var rules: [String] = []
  /// Rules about another state, which this check doesn't call.
  var otherRules: Set<String> = []
  /// Whether another check is about the global variables, and so calls every top-level function.
  var hasGlobalCheck = false
  var properties: [String: SilRule] = [:]
  var fairness: [String: String] = [:]
  var bounds: [String: [(index: Int?, bound: SilBound)]] = [:]
  var isPublicOnly = false
  var areCrashesSkipped = false
  /// Functions that must not throw, and inits by their labels.
  var neverThrowing: Set<String> = []
  var isStrictAboutThrows = false
  var initial: [String: String] = [:]
  var rawValues: [String: [String: SilRawValue]] = [:]
  /// What a proof is told about the loops of a function, and what it may assume.
  var loopInvariants: [(name: String, function: String)] = []
  var assumptions: [(name: String, function: String?)] = []

  /// Reads a tag such as `range(x: 0...9)` above a function or init with the parameters in `list`.
  private mutating func readBound(_ rawTag: String, on name: String, _ list: String) throws {
    let tag = String(rawTag.prefix { $0.isLetter })
    let rest = rawTag.dropFirst(tag.count).trimmingCharacters(in: .whitespaces)
    let error = SilError(description: "invalid @\(rawTag) on \(name)")
    guard rest.first == "(", rest.last == ")" else { throw error }
    var body = rest.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
    let parameters = silSplit(list).map { $0.prefix { $0 != ":" }.split(separator: " ").last }
    var index: Int?
    if !body.hasPrefix("\""), let colon = body.firstIndex(of: ":") {
      let label = body[..<colon].trimmingCharacters(in: .whitespaces)
      guard let found = parameters.firstIndex(of: Substring(label)) else { throw error }
      index = found
      body = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    let bound: SilBound
    do { bound = try SilBound(tag, body) } catch { throw error }
    let isRepeated =
      bounds[name]?.contains { $0.index == index && $0.bound.kind == bound.kind } == true
    guard !isRepeated else { throw error }
    bounds[name, default: []].append((index, bound))
  }

  mutating func read(
    _ written: String, directory: URL = URL(fileURLWithPath: "."), file: String = "Swift source"
  ) throws {
    if let taken = written.firstMatch(of: silSpelling) {
      throw SilError(
        description: "the text \(taken.output.0) is how tla-swift spells other names; change it")
    }
    let source = silSpelled(written)
    rawValues.merge(readRawValues(source)) { _, _ in [:] }
    // Other tags mean something else in a file without rules, such as the code under test.
    let hasRules =
      ["always", "eventually", "leadsTo", "constraint", "view"].contains {
        source.contains("@\($0)")
      }
      || [
        "contract", "refines", "symmetric", "linearizable", "fair", "strongFair", "range", "values",
        "maxLength", "loopInvariant", "assume", "neverThrows",
      ]
      .contains {
        source.contains("/// @\($0)")
      }
    var pending: [String] = []
    var ignored: (line: Int, tag: String)?
    let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    for (number, raw) in lines.enumerated() {
      let text = raw.trimmingCharacters(in: .whitespaces)
      if text.isEmpty { continue }
      let isComment = ["//", "/*", "*"].contains(where: text.hasPrefix)
      let line = isComment ? text : silWithoutBackticks(text)
      if line.hasPrefix("///") {
        let tag = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
        if tag.hasPrefix("@") {
          pending += tag.dropFirst().components(separatedBy: " @")
          continue
        }
      }
      if let tag = findIgnoredTag(line) { ignored = (number + 1, tag) }
      if isComment { continue }
      if let found = ignored, !line.hasPrefix("@") {
        // Without this, a rule in a plain comment would become an action and never be checked.
        let isUnfinished = line.hasSuffix("(") || line.hasSuffix(",")
        if line.contains("func "), line.contains("-> Bool") || isUnfinished {
          throw SilError(
            description:
              "\(file):\(found.line): @\(found.tag) works only in a comment that starts with ///, so this rule would not be checked"
          )
        }
        ignored = nil
      }
      guard !pending.isEmpty else { continue }
      if !hasRules, !(line.contains("func ") && line.contains("-> Bool")) {
        pending.removeAll()
        continue
      }
      if pending == ["symmetric"], let start = line.range(of: "enum ")?.upperBound {
        let name = String(line[start...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        guard !name.isEmpty, !symmetric.contains(name) else {
          throw SilError(description: "invalid @symmetric enum \(name)")
        }
        symmetric.append(name)
        pending.removeAll()
        continue
      }
      if pending == ["linearizable"],
        let start = line.range(of: "actor ")?.upperBound ?? line.range(of: "class ")?.upperBound
      {
        let name = String(line[start...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        guard !name.isEmpty, linearizable == nil else {
          throw SilError(description: "only one type can have @linearizable: \(name)")
        }
        linearizable = name
        pending.removeAll()
        continue
      }
      let boundTags = ["range", "values", "maxLength"]
      let isBound = pending.allSatisfy { tag in
        tag == "neverThrows" || boundTags.contains { tag.hasPrefix($0 + "(") }
      }
      let initial = ["init(", "init?(", "init!("].lazy.compactMap { line.range(of: $0) }.first
      if isBound, !line.contains("func "), let initial,
        let list = silBetween(String(line[initial.lowerBound...]), "(", ")")
      {
        let labels = silSplit(list).map { $0.prefix { $0 != ":" && $0 != " " } + ":" }
        let name = "init(\(labels.joined()))"
        for rawTag in pending {
          if rawTag == "neverThrows" {
            neverThrowing.insert(name)
          } else {
            try readBound(rawTag, on: name, list)
          }
        }
        pending.removeAll()
        continue
      }
      guard let start = line.range(of: "func ")?.upperBound else {
        if pending[0] == "linearizable", !line.hasPrefix("@") {
          throw SilError(description: "@linearizable must be above an actor or a class")
        }
        if line.hasPrefix("@") { continue }
        throw SilError(description: "@\(pending[0]) must be above a function")
      }
      let name = String(line[start...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
      for rawTag in pending {
        let tag = String(rawTag.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        let rest = rawTag.dropFirst(tag.count).trimmingCharacters(in: .whitespaces)
        let error = SilError(description: "invalid @\(rawTag) on \(name)")
        guard
          rest.isEmpty
            || [
              "contract", "refines", "leadsTo", "range", "values", "maxLength", "loopInvariant",
              "assume",
            ].contains(tag)
        else {
          throw error
        }
        let rule: SilRule
        switch tag {
        case "public":
          isPublicOnly = true
          continue
        case "loopInvariant":
          guard !rest.isEmpty else { throw error }
          loopInvariants.append((name, rest))
          continue
        case "assume":
          assumptions.append((name, rest.isEmpty ? nil : rest))
          continue
        case "neverThrows":
          neverThrowing.insert(name)
          continue
        case "skipsCrashes":
          areCrashesSkipped = true
          continue
        case "fair", "strongFair":
          guard fairness[name] == nil else { throw error }
          fairness[name] = tag == "fair" ? "WF" : "SF"
          continue
        case "range", "values", "maxLength":
          guard let list = silBetween(line, "(", ")") else { throw error }
          try readBound(rawTag, on: name, list)
          continue
        case "contract":
          guard let contract = SilContract(rest) else { throw error }
          rule = .contract(contract)
        case "refines":
          guard !rest.isEmpty else { throw error }
          rule = .refines(
            URL(fileURLWithPath: silWritten(rest), relativeTo: directory).standardizedFileURL.path)
        case "view":
          guard !properties.values.contains(.view) else {
            throw SilError(description: "only one @view function can define state equality")
          }
          rule = .view
        case "always": rule = .always
        case "eventually": rule = .eventually
        case "alwaysEventually": rule = .alwaysEventually
        case "eventuallyAlways": rule = .eventuallyAlways
        case "constraint": rule = .constraint
        case "leadsTo":
          guard !rest.isEmpty else { throw error }
          rule = .leadsTo(rest)
        default: throw SilError(description: "unknown tag @\(tag)")
        }
        guard properties[name] == nil else {
          throw SilError(
            description:
              "two rules are named \(name). Files named one by one are one program. To check each file on its own, quote a pattern, such as \"models/*.swift\""
          )
        }
        rules.append(name)
        properties[name] = rule
      }
      pending.removeAll()
    }
    if hasRules, let tag = pending.first {
      throw SilError(description: "@\(tag) must be above a function")
    }
  }
}
/// How the reason starts when a call reaches code that can't be translated.
/// How a message starts when the checker stops because of itself and not because of the program.
let silRefusalStart = "tla-swift can't"
let silReachedMessage = "tla-swift can't model what a call reached: "

let silSearchLimit = "global search exceeded 10000 distinct states"

/// Checks with every value first, and starts again with fewer values, and then with a limit on the
/// calls, when the search is too long.
///
/// With `-continue`, a search that never ends would report ever longer traces, so it runs without
/// its rules first to find that out, and then up to the first violation, so that one past the limit on
/// the calls isn't lost.
func checkSilSearch(
  _ options: CheckOptions, model: SilModel? = nil,
  check: (CheckOptions) throws -> CheckResult,
  isRestarting: (SilModel, String) throws -> Void = { _, _ in }, bounded: (String) throws -> Void
) throws -> CheckResult {
  var reported: ViolationProgress?
  var options = options
  let report = options.onProgress
  options.onProgress = { progress in
    if case .violation(let violation) = progress { reported = reported ?? violation }
    try report?(progress)
  }
  var deep: ViolationProgress?
  var isBounded = false
  func searchOnce() throws -> CheckResult {
    if options.isContinued == true, !isBounded, case .text(let config) = options.config {
      var silent = options.silenced
      let lines = config.components(separatedBy: "\n")
      silent.config = .text(
        lines.filter { !$0.hasPrefix("INVARIANT ") && !$0.hasPrefix("PROPERTY ") }.joined(
          separator: "\n"))
      let result = try check(silent)
      if let message = result.failure?.message,
        [silSampleMessage, silSearchLimit].contains(where: message.contains)
      {
        let first = try check(options.silenced)
        if let violation = first.violation {
          deep = deep ?? ViolationProgress(status: first.status, violation: violation)
        }
        return result
      }
    }
    return try checkReachesStates(options, check)
  }
  var current = model
  var overflow: (any Error)?
  func search() throws -> CheckResult {
    do { return try nameMismatch(in: try searchOnce()) } catch
      where isStackOverflow(error) || error is TlaStackOverflowError
    {
      // Outside of a state this is an error, not a result.
      overflow = error
      let failure = EvaluationFailure(
        code: MessageCode.general, message: silEndlessMessage, toolMessage: silEndlessMessage,
        trace: [], exitCode: ExitStatus.error)
      return CheckResult(
        status: .error, failure: failure, generatedStates: 0, distinctStates: 0, queuedStates: 0,
        depth: 0)
    }
  }
  func limitCalls(_ config: String) -> String {
    isBounded
      ? config.replacingOccurrences(
        of: "CONSTRAINT SilWithinStates", with: "CONSTRAINT SilWithinCalls") : config
  }
  var result = try search()
  while let message = result.crashMessage {
    let next: SilModel
    if message.contains(silSampleMessage), let narrowed = current?.narrowed.first {
      next = narrowed
      try isRestarting(next, "with fewer values: \(silSampleMessage)")
    } else if message.contains(silSearchLimit), !isBounded,
      case .text(let config) = options.config, config.contains("CONSTRAINT SilWithinStates")
    {
      isBounded = true
      let replacement = limitCalls(config)
      options.config = .text(replacement)
      try bounded(replacement)
      result = try search()
      continue
    } else if message.contains(silSampleMessage) || message.contains(silSearchLimit) {
      break
    } else if let model = current,
      let found = try findFailedCall(options, result, in: model),
      isFinding(message) || found.call.reader != nil
    {
      guard !isFinding(message), !found.call.isRequired, let reader = found.call.reader else {
        result.nameCrash(found.text)
        break
      }
      let reason = describeLimit(message, in: found.call.name)
      next = model.removing(reader, found.call, because: reason)
      if next.module == model.module { break }
      overflow = nil
      try isRestarting(next, "with fewer functions: \(found.text) can't be followed: \(reason)")
    } else if let reached = message.range(of: silReachedMessage), let strict = current?.strict.first
    {
      next = strict
      let reason = message[reached.upperBound...].prefix { $0 != "\"" && $0 != "\n" }
      try isRestarting(next, "with fewer functions: a call reached \(reason)")
    } else {
      break
    }
    let loadModule = options.loadModule
    options.source = .text(next.module)
    options.config = .text(limitCalls(next.config))
    if options.programView != nil { options.programView = next.view }
    options.loadModule = { $0 == "Program" ? next.module : try loadModule?($0) }
    current = next
    result = try search()
  }
  if let overflow { throw overflow }
  result.separateRefusal()
  if let model = current { try result.nameBrokenValue(options, in: model) }
  if reported == nil, result.status == .success, let deep {
    reported = deep
  }
  // A continued search reports a violation and goes on, so a later one must not hide it.
  if let reported, result.status == .success {
    result.status = reported.status
    result.violation = reported.violation
  }
  return result
}

/// Checks a program and passes on what it says after the start: that it starts again, with which
/// limits. A configuration that the caller wrote can't be replaced, so that search doesn't restart.
func checkSilSearch(
  _ options: CheckOptions, model: SilModel, calls: Int?, hasOwnConfig: Bool = false,
  check: (CheckOptions) throws -> CheckResult, onNote: (String) -> Void,
  onChange: (SilModel) throws -> Void = { _ in }
) throws -> CheckResult {
  var current = model
  return try checkSilSearch(
    options, model: hasOwnConfig ? nil : model, check: check,
    isRestarting: { next, reason in
      onNote("tla-swift starts again \(reason)")
      for note in next.notes where !current.notes.contains(note) { onNote(note) }
      current = next
      try onChange(next)
    }
  ) { config in
    onNote("search: \(silSearchLimit), checking up to \(calls ?? silDefaultCalls) calls")
    try onChange(
      SilModel(
        module: current.module, config: config, notes: current.notes, modules: current.modules))
  }
}

/// Code that the compiler puts in a program can read a value as Swift lays it out, where the model has
/// it in another form. The evaluator then finds a value of the wrong kind, and this names the limit.
private func nameMismatch(in result: CheckResult) throws -> CheckResult {
  let signs = [
    "Attempted to ", "The argument of ", "A non-boolean expression ",
    "Evaluating an expression of the form ",
  ]
  guard var failure = result.failure,
    !failure.message.contains("argument of Assert evaluated to FALSE"),
    let found = signs.lazy.compactMap({ failure.message.range(of: $0) }).first
  else { return result }
  let detail = failure.message[found.lowerBound...].prefix { !$0.isNewline }
  let field = detail.firstMatch(of: #/(?:field|argument) ["'](\w+)["']/#)?.1
  var reason = "the code uses a value in a form that the model doesn't have"
  // The case and the value of an enum have these names.
  if let field, !["t", "v"].contains(field) {
    reason = "code of the library uses \(field), a stored field that the model leaves out"
  }
  let shown = detail.replacingOccurrences(of: "\"", with: "'")
  let refusal = try createRefusal("\(silReachedMessage)\(reason) (\(shown))").message
  failure.message = refusal
  failure.toolMessage = refusal
  failure.exitCode = ExitStatus.assertViolation
  var result = result
  result.failure = failure
  return result
}

private let silEndlessMessage = "its calls nest too deeply, as in a recursion without an end"

/// What stopped the checker in a function, without the words around it.
private func describeLimit(_ message: String, in function: String) -> String {
  if message.contains("StackOverflowError") { return silEndlessMessage }
  let quoted = message.split(separator: "\n").last { $0.hasPrefix("\"") }
  var text =
    quoted.map { String($0.dropFirst().dropLast()) } ?? String(message.prefix { $0 != "\n" })
  if text.hasPrefix(silReachedMessage) { text.removeFirst(silReachedMessage.count) }
  if text.hasPrefix(function), let end = text.range(of: ": ") {
    text.removeSubrange(..<end.upperBound)
  }
  return text
}

private func checkReachesStates(
  _ options: CheckOptions, _ check: (CheckOptions) throws -> CheckResult
) throws -> CheckResult {
  let result = try check(options)
  // Deviation from tla-ts: it passes a check whose constraint leaves no state to look at.
  if result.status == .success, result.distinctStates == 0 {
    throw TlaError(
      "tla-swift can't check this: a @constraint is false in every starting state, so no state was checked"
    )
  }
  if result.status == .success { try checkRulesSpeak(options, check) }
  return result
}

extension SilTags {
  /// The rules that take the state, if they take anything.
  var stateRules: [String] {
    rules.filter { name in
      if case .contract = properties[name] { return false }
      return true
    }
  }

  mutating func prepare(_ source: String) -> String {
    var lines = silSpelled(source).components(separatedBy: "\n")
    let targets = Set(
      properties.values.compactMap { rule -> String? in
        if case .leadsTo(let name) = rule { return name }
        return nil
      })
    for index in lines.indices {
      let line = lines[index]
      for target in targets where line.hasPrefix("private func \(target)(") {
        lines[index] = String(line.dropFirst("private ".count))
      }
      if line.hasPrefix("var "), !line.contains("="), !line.contains("{"),
        let colon = line.firstIndex(of: ":"), !line.hasSuffix("?")
      {
        let name = String(line.dropFirst(4).prefix { $0 != ":" })
        let type = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !type.isEmpty, !name.contains(" "), !type.contains("//") else { continue }
        initial[name] = type
        lines[index] += " = { fatalError() }()"
      }
      if line.hasPrefix("func "), let field = silBetween(line, "before: (", ")"),
        !field.contains(","),
        let name = silBetween(line, "func ", "("), properties[name] != nil,
        let colon = field.firstIndex(of: ":")
      {
        // Swift has no tuple with one labeled part.
        lines[index] = line.replacingOccurrences(
          of: "before: (\(field))", with: "before: \(silPreviousPrefix)\(name)")
        let key = field[..<colon]
        lines.append("struct \(silPreviousPrefix)\(name) { let \(key)\(field[colon...]) }")
      }
    }
    return silWritten(lines.joined(separator: "\n"))
  }
}
