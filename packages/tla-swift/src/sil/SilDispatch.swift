import Foundation

struct SilTarget: Equatable {
  let tag: String
  let symbol: String
  var captures = 0
}

struct SilDispatch {
  var methods: [String: [SilTarget]] = [:]
  var closures: [String: [SilTarget]] = [:]
  /// The protocols of each type of the program.
  var conformances: [String: Set<String>] = [:]

  mutating func addWitness(_ line: String, for type: String) {
    guard let requirement = silBetween(line, "method #", ": "),
      let mark = line.range(of: " : @", options: .backwards)
    else { return }
    let target = SilTarget(tag: type, symbol: String(line[line.index(before: mark.upperBound)...]))
    if methods[requirement]?.contains(target) != true {
      methods[requirement, default: []].append(target)
    }
  }

  /// The tables that a stored closure can be when the call that it goes to doesn't keep it. Empty
  /// when it can also be a closure of the program.
  func passedTables(_ instruction: SilInstruction) -> [SilTarget] {
    let kept = SilInstruction(
      results: [], name: instruction.name,
      text: instruction.text.replacingOccurrences(of: ") : $@noescape ", with: ") : $"),
      isTupleResult: false)
    let found = targets(kept)
    return found.allSatisfy { $0.tag.hasPrefix("callback ") } ? found : []
  }

  func targets(_ instruction: SilInstruction) -> [SilTarget] {
    switch instruction.name {
    case "witness_method":
      guard let key = silBetween(instruction.text, "#", " : ") else { return [] }
      let targets = methods[key] ?? []
      if instruction.text.hasPrefix("$@opened(") { return targets }
      let type = String(instruction.text.dropFirst().prefix { $0 != "," })
      return targets.filter { $0.tag == type }
    case "apply", "try_apply", "await", "try_await":
      let start = instruction.text.range(of: ") : $@callee_guaranteed ")
      let asyncStart =
        start == nil && instruction.name.hasSuffix("await")
        ? instruction.text.range(of: "@async @callee_guaranteed ") : nil
      guard let end = (start ?? asyncStart)?.upperBound else { return [] }
      let type =
        (asyncStart == nil ? "" : "@async ")
        + (silSplit(String(instruction.text[end...])).first ?? "")
      if type.hasPrefix("@substituted "), let begin = type.range(of: "> ("),
        let end = type.range(of: " for <", options: .backwards)
      {
        let names = SilTranslator.genericNames(type)
        let arguments = silArguments(String(type[end.lowerBound...]))
        let signature = String(type[type.index(before: begin.upperBound)..<end.lowerBound])
        let key = silReplaceNames(
          signature, Dictionary(zip(names, arguments)) { first, _ in first })
        return closures[key] ?? []
      }
      return closures[type] ?? []
    default: return []
    }
  }
}

extension SilModule {
  mutating func collectClosures() {
    for symbol in order {
      guard let function = functions[symbol], !function.isLibrary || isSilCopy(symbol),
        function.lines.contains(where: {
          $0.contains("thin_to_thick_function") || $0.contains("partial_apply")
        })
      else { continue }
      var names: [Int: String] = [:]
      for instruction in function.blocks.flatMap(\.instructions) {
        guard let id = instruction.results.first else { continue }
        if instruction.name == "function_ref" {
          names[id] = String(instruction.text.prefix { $0 != " " })
          continue
        }
        guard instruction.name == "thin_to_thick_function" || instruction.name == "partial_apply",
          !instruction.text.contains("[on_stack]"),
          let source = instruction.operands.first, let name = names[source],
          let target = functions[name]
        else { continue }
        let captures = instruction.operands.count - 1
        let parameters = SilTranslator.parameterTypes(target.type)
        let list = "(\(parameters.joined(separator: ", ")))"
        guard parameters.count >= captures, let end = target.type.range(of: list + " -> ") else {
          continue
        }
        let remaining = parameters.dropLast(captures).joined(separator: ", ")
        let effect = target.isAsync ? "@async " : ""
        let key = "\(effect)(\(remaining)) -> \(target.type[end.upperBound...])"
        let closure = SilTarget(tag: name, symbol: name, captures: captures)
        if dispatch.closures[key]?.contains(closure) != true {
          dispatch.closures[key, default: []].append(closure)
        }
      }
    }
  }

  /// The function that each class of the program runs for a method.
  func implementations(_ method: String) -> [SilTarget] {
    nominals.declared.compactMap { name, nominal in
      nominal.methods[method].map { SilTarget(tag: name, symbol: $0) }
    }
  }

  func references(_ function: SilFunction) -> [String] {
    var found: [String] = []
    for instruction in function.blocks.flatMap(\.instructions) {
      if instruction.name == "function_ref" {
        found.append(String(instruction.text.prefix { $0 != " " }))
      } else if let method = silLookedUpMethod(instruction) {
        found += implementations(method).map(\.symbol)
      } else {
        found += dispatch.targets(instruction).map(\.symbol)
      }
    }
    return found
  }
}
