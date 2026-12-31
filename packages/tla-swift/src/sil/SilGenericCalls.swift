import Foundation

/// Swift that calls each generic function of the program with types that conform to what it asks
/// for, so that the compiler makes a copy for each.
struct SilGenericCalls {
  private struct Call {
    let name: String
    let symbol: String
    /// The function with its types, such as `add(_:) with S as Circle`.
    let label: String
    let types: String
    let text: String
  }

  /// What became of a generic function.
  struct Outcome {
    /// The types it is called with.
    var types: [String] = []
    var refusal = ""
  }

  static let file = "TlaSwiftCalls.swift"
  private var calls: [Call] = []
  private var outcomes: [String: Outcome] = [:]

  init(_ module: SilModule, state: String?, isPublicOnly: Bool) {
    let isObject = state.flatMap { module.nominals[$0] }?.kind == .object
    for function in callableFunctions(module)
    where isGeneric(function) && initializedType(function.name) == nil {
      let isStatic = function.name.hasPrefix("static ")
      let name = silWithoutArguments(
        isStatic ? String(function.name.dropFirst(7)) : function.name)
      guard !isPublicOnly || module.publicNames.contains(name),
        let paren = name.firstIndex(of: "(")
      else { continue }
      let owner = name[..<paren].lastIndex(of: ".").map { String(name[..<$0]) } ?? ""
      let isMethod = !owner.isEmpty && !isStatic
      let isOnState =
        isMethod && owner == state
        && silParameters(function).last.map {
          $0.isInout || isObject
        } == true
      guard isOnState || (state == nil && owner.isEmpty) else { continue }
      let clause = SilGenericClause(function.type)
      let choices = clause.choices(in: module)
      let declared = module.declarations.filter {
        $0.owner == owner && SilSignature($0.text)?.name(in: owner) == name
      }
      guard declared.count == 1, !clause.names.isEmpty, choices.allSatisfy({ !$0.isEmpty }) else {
        let missing = zip(clause.requirements, choices).first { $0.1.isEmpty }?.0 ?? []
        outcomes[function.symbol] = Outcome(
          refusal: missing.isEmpty
            ? " in a way that is not translated yet"
            : ", and the program has no type for \(missing.joined(separator: " & "))")
        continue
      }
      for types in combine(choices).prefix(silTypeChoiceLimit) {
        guard let parts = SilSignature(declared[0].text, types: types),
          parts.reasonNotToCall == nil
        else { continue }
        let call = "tlaSwiftCall\(calls.count + 1)"
        let head = parts.isMutating ? "mutating func" : "func"
        let (async, wait) = parts.isAsync ? (" async", "await ") : ("", "")
        let body =
          "\(parts.attempt)\(wait)\(isMethod ? "self." : "")\(parts.name)(\(parts.arguments))"
        let text =
          "@discardableResult \(head) \(call)\(parts.parameters)\(async)\(parts.effects)\(parts.result) { \(body) }"
        let shown = types.joined(separator: ", ")
        calls.append(
          Call(
            name: owner.isEmpty ? call : "\(owner).\(call)", symbol: function.symbol,
            label: "\(name.dropLast())\(silGenericMark)\(shown)", types: shown,
            text: isMethod ? "extension \(owner) { \(text) }" : text))
      }
    }
  }

  var isEmpty: Bool { calls.isEmpty }
  var source: String { calls.map { $0.text + "\n" }.joined() }

  /// Takes out the calls that the compiler refused, or all when it refused something else.
  mutating func remove(refusedIn errors: String) {
    let refused =
      silRefusedLines(errors, file: Self.file, count: calls.count)
      ?? Dictionary(uniqueKeysWithValues: calls.indices.map { ($0, "the compiler can't call it") })
    for (index, reason) in refused.sorted(by: { $0.key < $1.key }) {
      outcomes[calls[index].symbol, default: Outcome()].refusal = ": \(reason)"
    }
    calls = calls.enumerated().filter { refused[$0.offset] == nil }.map(\.element)
  }

  /// Gives each call the name of the function that it calls.
  func name(in module: SilModule) -> SilModule {
    var module = module
    var outcomes = outcomes
    for function in module.order.compactMap({ module.functions[$0] }) {
      let name = silWithoutArguments(function.name).prefix { $0 != "(" }
      guard let call = calls.first(where: { $0.name == name }) else { continue }
      module.functions[function.symbol] = function.renamed(call.label)
      module.publicNames.insert(call.label)
      outcomes[call.symbol, default: Outcome()].types.append(call.types)
    }
    module.genericCalls = outcomes
    return module
  }
}

/// How many choices of types one generic function is called with.
private let silTypeChoiceLimit = 8

private func combine(_ choices: [[String]]) -> [[String]] {
  choices.reduce([[]]) { made, types in made.flatMap { start in types.map { start + [$0] } } }
}

/// The names in `<S where S : Shape>`, and the protocols that each must conform to.
private struct SilGenericClause {
  private(set) var names: [String] = []
  private(set) var requirements: [[String]] = []

  /// Leaves the names empty when the clause asks for more than conformances.
  init(_ type: String) {
    let (clause, asked, _) = splitGenericClause(type)
    var found = [[String]](repeating: [], count: clause.count)
    for requirement in asked {
      let parts = requirement.components(separatedBy: " : ")
      guard parts.count == 2, let index = clause.firstIndex(of: parts[0]) else { return }
      if !parts[1].hasPrefix("~") { found[index].append(parts[1]) }
    }
    (names, requirements) = (clause, found)
  }

  /// The types to try for each name. A type of the program comes first, and an `Int` stands for
  /// any type when only the library's protocols are asked for.
  func choices(in module: SilModule) -> [[String]] {
    requirements.map { protocols in
      let own = module.conformers(to: protocols)
      let isOwn = protocols.contains(where: module.protocols.contains)
      return isOwn ? own : ["Int"] + (protocols.isEmpty ? [] : own.prefix(1))
    }
  }
}

/// The types in the name of a call that was made for a generic function.
func silGenericTypes(_ name: String) -> String? {
  name.range(of: silGenericMark).map { String(name[$0.upperBound...]) }
}

private let silGenericMark = ") with "

extension SilModule {
  /// Why a generic function is not called, or nil when it is.
  func genericRefusal(_ function: SilFunction) -> String? {
    let outcome = genericCalls[function.symbol]
    guard outcome?.types.isEmpty != false else { return nil }
    return "is generic\(outcome?.refusal ?? "")"
  }

  /// The types that generic functions are called with, which leave out all others.
  var genericLimits: [String] {
    order.compactMap { symbol in
      guard let outcome = genericCalls[symbol], !outcome.types.isEmpty,
        let name = functions[symbol]?.name
      else { return nil }
      return "\(name) with other types than \(outcome.types.joined(separator: " or "))"
    }
  }

  /// The types of the program that conform to every one of these protocols.
  func conformers(to protocols: [String]) -> [String] {
    let markers: Set<String> = ["Sendable", "AnyObject", "SendableMetatype"]
    let wanted = protocols.filter { !markers.contains($0) }
    return nominals.declared.filter { name, nominal in
      !nominal.isForeign && nominal.generics.isEmpty && dispatch.conformances[name] != nil
        && wanted.allSatisfy { dispatch.conformances[name]?.contains($0) == true }
        && (!protocols.contains("AnyObject") || nominal.kind == .object)
    }.map(\.key)
  }
}
