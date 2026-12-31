import Foundation

/// The variable that holds the values a rule was tried with.
let silTried = "tried"
private let silentPrefix = "SilSilent_"

struct SilParameter {
  let label: String
  let name: String
  let type: String
}

/// The parameters of a top-level function as Swift declares them, which SIL splits up.
func declaredParameters(_ function: SilFunction, in module: SilModule) throws -> [SilParameter] {
  let name = String(function.name.prefix { $0 != "(" })
  let found = module.declarations.filter {
    $0.owner.isEmpty && ($0.text.contains("func \(name)(") || $0.text.contains("func \(name)<("))
  }
  guard found.count == 1, let text = found.first?.text, let open = text.firstIndex(of: "("),
    let close = findClosing(open, in: text)
  else { throw SilError(description: "\(name) must be declared once at the top level") }
  return try silSplit(String(text[text.index(after: open)..<close])).map { item in
    guard let colon = item.range(of: ": ") else {
      throw SilError(description: "the parameters of \(name) are not translated yet")
    }
    let names = item[..<colon.lowerBound].split(separator: " ").map(String.init)
    var type = String(item[colon.upperBound...])
    if let value = type.range(of: " = ") { type = String(type[..<value.lowerBound]) }
    return SilParameter(label: names.first ?? "_", name: names.last ?? "_", type: type)
  }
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

/// Looks again for one state in which each rule says something.
func checkRulesSpeak(_ options: CheckOptions, _ check: (CheckOptions) throws -> CheckResult) throws
{
  guard case .text(let config) = options.config else { return }
  for line in config.split(separator: "\n") where line.hasPrefix("\\* ") {
    guard let start = line.range(of: silentPrefix) else { continue }
    var again = options
    again.config = .text(config + "INVARIANT \(line[start.lowerBound...])\n")
    again.onPrint = { _ in }
    again.onProgress = nil
    again.dump = nil
    again.stateGraph = nil
    again.traceSpec = nil
    again.coverage = nil
    again.isContinued = nil
    let result = try check(again)
    if result.violation?.name != String(line[start.lowerBound...]) {
      throw TlaError(
        "tla-swift can't check this: \(line[start.upperBound...]) returns true early for everything it was tried with, so a check of it says nothing. Give it other values with @range or @values"
      )
    }
  }
}

/// The values in each set, as a reader of Swift would list them.
func listValues(_ sets: [String], module: String, constants: String) throws -> [String] {
  let end = "\n\n====\n"
  let prints = sets.map { "ASSUME PrintT(\($0))" }.joined(separator: "\n")
  var printed: [String] = []
  var options = CheckOptions(
    source: .text(
      String(module.dropLast(end.count)) + "\n\nSilNoStart == FALSE /\\ Init\n" + prints + end),
    config: .text("INIT SilNoStart\nNEXT Next\n" + constants))
  options.allowsWideIntegers = true
  options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
  options.onPrint = { printed.append($0) }
  let result = try parallelCheck(options)
  guard result.status == .success, printed.count == sets.count else {
    throw SilError(
      description: "the values to try can't be listed: \(result.failure?.message ?? "")")
  }
  return printed.map { text in
    let line = text.split(whereSeparator: \.isNewline).map {
      $0.trimmingCharacters(in: .whitespaces)
    }.joined(separator: " ")
    if line == "BOOLEAN" || line == "{FALSE, TRUE}" { return "false, true" }
    guard line.hasPrefix("{"), line.hasSuffix("}") else {
      return line.replacingOccurrences(of: "..", with: "...")
    }
    let values = silSplit(String(line.dropFirst().dropLast()))
    let shown = values.prefix(8).joined(separator: ", ")
    return values.count > 8 ? "\(shown) and \(values.count - 8) more" : shown
  }
}
