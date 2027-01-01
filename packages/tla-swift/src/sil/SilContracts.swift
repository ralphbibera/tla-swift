import Foundation

/// The variable that holds the values a rule was tried with.
let silTried = "tried"
/// The struct that stands for a `before` with one part.
let silPreviousPrefix = "SilPrevious"
private let silentPrefix = "SilSilent_"

/// What `/// @contract withdraw modifies balance, log` says.
struct SilContract: Equatable {
  let target: String
  /// The variables or properties that the call may change, or nil when the contract doesn't say.
  let modified: [String]?

  init?(_ text: String) {
    let parts = text.components(separatedBy: " modifies ")
    func isName(_ name: String) -> Bool {
      !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
    guard parts.count <= 2, isName(parts[0]) else { return nil }
    target = parts[0]
    guard parts.count == 2 else {
      modified = nil
      return
    }
    let names = parts[1].split(separator: ",", omittingEmptySubsequences: false).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard names.allSatisfy(isName) else { return nil }
    modified = names == ["nothing"] ? [] : names
  }
}

struct SilParameter {
  let label: String
  let name: String
  let type: String
}

/// The parameters of a top-level function as Swift declares them, which SIL splits up.
func declaredParameters(_ function: SilFunction, in module: SilModule) throws -> [SilParameter] {
  let name = String(function.name.prefix { $0 != "(" })
  let found = try module.declarations.filter { $0.owner.isEmpty }.compactMap {
    declaration -> [SilParameter]? in
    let text = declaration.text
    guard let start = text.range(of: "func \(name)("),
      let close = findClosing(text.index(before: start.upperBound), in: text)
    else { return nil }
    let parameters = try silSplit(String(text[start.upperBound..<close])).map { item in
      guard let colon = item.range(of: ": ") else {
        throw SilError(description: "the parameters of \(name) are not translated yet")
      }
      let names = item[..<colon.lowerBound].split(separator: " ").map(String.init)
      var type = String(item[colon.upperBound...])
      if let value = type.range(of: " = ") { type = String(type[..<value.lowerBound]) }
      return SilParameter(label: names.first ?? "_", name: names.last ?? "_", type: type)
    }
    let labels = parameters.map { $0.label + ":" }.joined()
    return function.name == "\(name)(\(labels))" ? parameters : nil
  }
  guard found.count == 1 else {
    throw SilError(description: "\(function.name) must be declared once at the top level")
  }
  return found[0]
}

/// The parts of a tuple type with their labels, or nothing for another type.
func tupleParts(_ type: String) -> [(label: String?, type: String)] {
  guard type.hasPrefix("("), type.hasSuffix(")"), !type.contains(" -> ") else { return [] }
  return silSplit(String(type.dropFirst().dropLast())).map { part in
    guard let length = labelLength(part) else { return (nil, part) }
    return (String(part.prefix(length - 2)), String(part.dropFirst(length)))
  }
}

/// A name for each value that SIL passes, because it passes each part of a tuple alone.
func valueNames(_ parameters: [SilParameter]) -> [String] {
  func open(_ name: String, _ type: String) -> [String] {
    let parts = tupleParts(type)
    if parts.isEmpty { return type == "()" ? [] : [name] }
    return parts.enumerated().flatMap { index, part in
      open("\(name)_\(part.label ?? "\(index + 1)")", part.type)
    }
  }
  var used: Set<String> = []
  return parameters.enumerated().flatMap { index, parameter in
    open(parameter.name == "_" ? "p\(index + 1)" : parameter.name, parameter.type)
  }.map { name in
    let base = SilTranslator.identifier(name)
    var unique = base
    var count = 1
    while !used.insert(unique).inserted {
      count += 1
      unique = "\(base)_\(count)"
    }
    return unique
  }
}

/// A rule returns true early for the values it does not cover. This is a copy of the rule that
/// returns whether it got past that: whether it returned anything but a plain `true`, or took a
/// branch beside one that can only return `false`.
func makeSpokenCopy(_ rule: SilFunction) -> SilFunction {
  let copy = SilFunction(
    symbol: "@spoken \(rule.symbol)", name: "\(SilTranslator.identifier(rule.name))Spoke()",
    isPrivate: true, isLibrary: false, isGlobalAccessor: false, type: rule.type)
  copy.blocks = SilSpokenPaths(rule).blocks
  return copy
}

private struct SilSpokenPaths {
  private enum Answer { case yes, no, passedOn, computed }

  private let rule: SilFunction
  private let labels: [String: SilBlock]
  private var made: [Int: SilInstruction] = [:]
  /// Block parameters that only pass the answer on to the return.
  private var passing: Set<Int> = []

  init(_ rule: SilFunction) {
    self.rule = rule
    labels = Dictionary(uniqueKeysWithValues: rule.blocks.map { ($0.label, $0) })
    for instruction in rule.blocks.flatMap(\.instructions) {
      if let id = instruction.results.first { made[id] = instruction }
    }
    let jumps = rule.blocks.compactMap { block in
      block.instructions.last.flatMap { $0.name == "br" ? $0 : nil }
    }
    let filled = Set(
      rule.blocks.flatMap { block in
        block.instructions.last?.name == "br" ? [] : rule.targets(block, in: rule.blocks)
      })
    let joined = Set(
      rule.blocks.dropFirst().filter { !filled.contains($0.label) }.flatMap(\.parameters).map(\.id))
    var pending = rule.blocks.compactMap { block in
      block.instructions.last.flatMap { $0.name == "return" ? $0.operands.first : nil }
    }
    while let id = pending.popLast() {
      guard joined.contains(id), passing.insert(id).inserted else { continue }
      for jump in jumps { pending += arguments(jump).filter { $0.parameter == id }.map(\.value) }
    }
  }

  private func arguments(_ jump: SilInstruction) -> [(parameter: Int, value: Int)] {
    let label = String(jump.text.prefix { $0 != "(" && $0 != " " })
    return zip(labels[label]?.parameters ?? [], jump.operands).map { ($0.id, $1) }
  }

  private func answer(_ id: Int) -> Answer {
    if passing.contains(id) { return .passedOn }
    guard let wrapper = made[id], wrapper.name == "struct", wrapper.text.hasPrefix("$Bool ("),
      let bit = wrapper.operands.first.flatMap({ made[$0] }), bit.name == "integer_literal"
    else { return .computed }
    return bit.text.hasSuffix(", 0") ? .no : .yes
  }

  private func answer(_ jump: SilInstruction) -> Answer? {
    arguments(jump).first { passing.contains($0.parameter) }.map { answer($0.value) }
  }

  private func canOnlyRefuse(_ start: String) -> Bool {
    var seen: Set<String> = []
    var pending = [start]
    var refuses = false
    while let label = pending.popLast() {
      guard seen.insert(label).inserted, let block = labels[label],
        let last = block.instructions.last
      else { continue }
      var given: Answer?
      if last.name == "return" { given = last.operands.first.map(answer) }
      if last.name == "br" { given = answer(last) }
      if last.name == "br", given == nil || given == .passedOn {
        pending += rule.targets(block, in: rule.blocks)
      } else if let given {
        guard given == .no else { return false }
        refuses = true
      } else {
        pending += rule.targets(block, in: rule.blocks)
      }
    }
    return refuses
  }

  var blocks: [SilBlock] {
    rule.blocks.map { block in
      guard let last = block.instructions.last else { return block }
      let didSpeak: Bool
      switch last.name {
      case "return":
        let given = last.operands.first.map(answer)
        didSpeak = given == .computed || given == .no
        return finish(block, didSpeak)
      case "br":
        let given = answer(last)
        didSpeak = given == .computed || given == .no
      default: didSpeak = rule.targets(block, in: rule.blocks).contains(where: canOnlyRefuse)
      }
      return didSpeak ? finish(block, true) : block
    }
  }

  private func finish(_ block: SilBlock, _ didSpeak: Bool) -> SilBlock {
    var block = block
    block.instructions.removeLast()
    let (bit, value) = (9_000_001, 9_000_002)
    block.instructions += [
      SilInstruction(
        results: [bit], name: "integer_literal", text: "$Builtin.Int1, \(didSpeak ? -1 : 0)",
        isTupleResult: false),
      SilInstruction(
        results: [value], name: "struct", text: "$Bool (%\(bit))", isTupleResult: false),
      SilInstruction(results: [], name: "return", text: "%\(value)", isTupleResult: false),
    ]
    return block
  }
}

/// The invariant that says a rule never got to speak, for a second search.
func silentInvariant(_ rule: String, _ text: String) -> (definition: String, config: String) {
  ("\(silentPrefix)\(rule) == \(text)", "\\* must be false in some state: \(silentPrefix)\(rule)\n")
}

extension CheckOptions {
  /// The same check without anything that a user sees.
  var silenced: CheckOptions {
    var again = self
    again.onPrint = { _ in }
    again.onProgress = nil
    again.dump = nil
    again.stateGraph = nil
    again.traceSpec = nil
    again.coverage = nil
    again.isContinued = nil
    return again
  }
}

/// Looks again for one state in which each rule says something.
func checkRulesSpeak(_ options: CheckOptions, _ check: (CheckOptions) throws -> CheckResult) throws
{
  guard case .text(let config) = options.config else { return }
  for line in config.split(separator: "\n") where line.hasPrefix("\\* ") {
    guard let start = line.range(of: silentPrefix) else { continue }
    var again = options.silenced
    again.config = .text(config + "INVARIANT \(line[start.lowerBound...])\n")
    let result = try check(again)
    if result.violation?.name != String(line[start.lowerBound...]) {
      throw TlaError(
        "tla-swift can't check this: \(line[start.upperBound...]) says nothing about the values it was tried with, because it returns true early or no call finishes. Give it other values with @range or @values"
      )
    }
  }
}

/// The values in each set, as a reader of Swift would list them.
func listValues(
  _ sets: [String], module: String, constants: String, view: SilView,
  textMode: SwiftTextMode, types: [String], limit: Int = 8
) throws -> [String] {
  let end = "\n\n====\n"
  let definitions = sets.enumerated().map { "SilListed\($0) == \($1)" }.joined(separator: "\n")
  var options = CheckOptions(
    source: .text(String(module.dropLast(end.count)) + "\n\n" + definitions + end),
    config: .text("INIT Init\nNEXT Next\n" + constants))
  options.allowsWideIntegers = true
  options.loadModule = { $0 == silLibraryModuleName ? getSilLibrary(textMode) : nil }
  // Preparing the module runs its constants, and one of them can recurse without an end.
  return try withLargeStack {
    let prepared = try prepareSearch(options, getCheckerConfigStrings(0))
    return try sets.indices.map { index in
      let set = try evaluate(
        createIdentifier(getRootKey("SilListed\(index)", prepared.environment)),
        Context(environment: prepared.environment, scope: nil, state: nil, next: nil))
      if case .object(let object) = set, object.kind == .interval {
        return try formatValue(set).replacingOccurrences(of: "..", with: "...")
      }
      let values = try toFiniteSet(set).elements.map { value -> String in
        if case .boolean(let isTrue) = value { return isTrue ? "true" : "false" }
        return try view.format(view.resolve(value, index < types.count ? types[index] : "", nil))
      }
      let shown = values.prefix(limit).joined(separator: ", ")
      return values.count > limit ? "\(shown) and \(values.count - limit) more" : shown
    }
  }
}

/// How a contract takes the call: the arguments, then what came out, then the states around it.
struct SilContractForm {
  let takesOutcome: Bool
  let takesStates: Bool

  /// `outcome` and `states` are the types that SIL gives them.
  init(
    _ rule: SilFunction, of target: SilFunction, arguments: [String], outcome: [String],
    states: [String]
  ) throws {
    // Labels in a tuple make no difference to its value.
    func plain(_ types: [String]) -> [String] {
      types.map { $0.replacing(#/[A-Za-z_][A-Za-z_0-9]*: /#, with: "") }
    }
    let given = plain(
      SilTranslator.parameterTypes(rule.type).map { removeAttributes($0).type })
    let choices = [(true, true), (true, false), (false, true), (false, false)].filter {
      if $0.0, outcome.isEmpty { return false }
      if $0.1, states.isEmpty { return false }
      var types = arguments
      if $0.0 { types += outcome }
      if $0.1 { types += states }
      return given == plain(types)
    }
    guard choices.count == 1, let choice = choices.first else {
      let parts = [
        arguments.isEmpty ? nil : "the arguments (\(arguments.joined(separator: ", ")))",
        outcome.isEmpty ? nil : "the outcome (\(outcome.joined(separator: ", ")))",
        states.isEmpty ? nil : "the states before and after (\(states.joined(separator: ", ")))",
      ].compactMap { $0 }
      let expected =
        parts.isEmpty ? "no parameters" : "in this order " + parts.joined(separator: ", then ")
      throw SilError(
        description:
          "the contract \(rule.name) for \(target.name) must take \(expected); it can leave out the outcome or the states"
      )
    }
    (takesOutcome, takesStates) = choice
  }
}

/// The type of what a call leaves: its result, or a `Result` when it can throw.
func outcomeTypes(_ function: SilFunction) -> [String] {
  let results = resultTypes(function).map { removeAttributes($0).type }
  guard let error = errorType(function) else { return results }
  let value = results.count == 1 ? results[0] : "(\(results.joined(separator: ", ")))"
  return ["Result<\(value), \(error)>"]
}

/// The value of `outcomeTypes` for a finished call.
func outcomeValues(_ function: SilFunction, _ call: String) -> [String] {
  let results = resultTypes(function)
  let value = results.isEmpty ? "0" : returnedValue(function, call)
  if errorType(function) != nil {
    return [
      "(IF \(call).k = \"ret\" THEN [t |-> \"success\", v |-> \(value)] ELSE [t |-> \"failure\", v |-> \(call).r])"
    ]
  }
  return results.count > 1
    ? results.indices.map { "\(value)[\($0 + 1)]" } : results.map { _ in value }
}

/// The one function that a contract names, if a contract can describe its calls.
func findContractTarget(
  _ contract: SilContract, of rule: SilFunction, in candidates: [SilFunction],
  _ rules: [SilFunction]
) throws -> SilFunction {
  let name = SilTranslator.identifier(rule.name)
  let found = candidates.filter { function in
    SilTranslator.identifier(silWithoutArguments(function.name)) == contract.target
      && !rules.contains { $0.symbol == function.symbol }
  }
  guard found.count == 1, let target = found.first else {
    throw SilError(
      description:
        "the contract \(name) needs one function named \(contract.target) that code outside the file can call, and there are \(found.count)"
    )
  }
  let types = SilTranslator.parameterTypes(target.type).map(removeAttributes)
  let isMethod = target.name.contains(".")
  let reason: String?
  if target.isAsync || target.startsChildren {
    reason = "is async"
  } else if isGeneric(target) {
    reason = "is generic"
  } else if target.name.hasPrefix("static ") || types.last?.type.hasSuffix(".Type") == true {
    reason = "is static"
  } else if (isMethod ? types.dropLast() : types[...]).contains(where: \.isInout) {
    reason = "takes an inout parameter"
  } else {
    reason = nil
  }
  if let reason {
    throw SilError(description: "the contract \(name) is for \(target.name), which \(reason)")
  }
  return target
}

/// The global variables before a call, for a parameter named `before` whose labels name them.
/// SIL passes each part of a tuple alone.
func previousState(
  _ parameter: SilParameter?, _ globals: [(name: String, type: String)], in module: SilModule
) throws -> (types: [String], values: [String])? {
  guard let parameter, parameter.label == "before" || parameter.name == "before" else { return nil }
  func find(_ name: String?, _ type: String) throws -> (name: String, type: String) {
    guard let name, let global = globals.first(where: { $0.name == name }) else {
      throw SilError(description: "before.\(name ?? "0") is not a global variable of the file")
    }
    let declared = canonicalType(type)
    // A name that the module doesn't declare is an alias, which SIL resolves.
    let isKnown =
      SilTranslator.isScalar(declared) || declared == "String" || declared.contains("<")
      || module.nominals[declared] != nil
    guard declared == global.type || !isKnown else {
      throw SilError(
        description: "before.\(name) is a \(type), but the global variable is a \(global.type)")
    }
    return global
  }
  func open(_ type: String, _ value: String) -> [(type: String, value: String)] {
    let parts = tupleParts(type)
    if parts.isEmpty { return [(canonicalType(type), value)] }
    return parts.enumerated().flatMap { open($1.type, "\(value)[\($0 + 1)]") }
  }
  let parts = tupleParts(parameter.type)
  if !parts.isEmpty {
    let opened = try parts.flatMap { part in
      let global = try find(part.label, part.type)
      return open(global.type, "G.\(global.name)")
    }
    return (opened.map(\.type), opened.map(\.value))
  }
  guard let nominal = module.nominals[parameter.type], nominal.kind == .structure,
    parameter.type.hasPrefix(silPreviousPrefix)
      || nominal.fields.contains(where: { field in globals.contains { $0.name == field.name } })
  else { return nil }
  let fields = try nominal.fields.map { "\($0.name) |-> G.\(try find($0.name, $0.type).name)" }
  return ([parameter.type], ["[\(fields.joined(separator: ", "))]"])
}
