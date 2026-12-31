/// A function type that code outside can pass a closure of. The closure that is tried is a table.
struct SilCallback {
  /// The type as the compiler lowers it, such as `(Int, @guaranteed String) -> Bool`.
  let type: String
  let parameters: [String]
  let results: [String]
  let error: String?
  /// Why no table can stand for the closure.
  let refusal: String?

  /// The type as in Swift, such as `(Int, String) throws -> Bool`.
  var name: String {
    let taken = parameters.map { ($0.contains("@inout") ? "inout " : "") + canonicalType($0) }
    let effect =
      (isAsync ? " async" : "")
      + (error.map { $0 == "any Error" ? " throws" : " throws(\($0))" } ?? "")
    return "(\(taken.joined(separator: ", ")))\(effect) -> \(result)"
  }
  /// Waits once before it returns or throws, so that other calls can run.
  let isAsync: Bool
  /// The name of the function that reads the table.
  var symbol: String { "callback \(type)" }
  /// Changes its only argument in place and returns nothing.
  var isChanging: Bool { parameters.first?.contains("@inout") == true }
  var result: String {
    let types = results.map { removeAttributes($0).type }
    return types.count == 1 ? types[0] : "(\(types.joined(separator: ", ")))"
  }

  init?(_ text: String) {
    guard let signature = concreteFunctionType(text) else { return nil }
    isAsync = removeAttributes(text).type.hasPrefix("@async ")
    let arrow = " -> "
    let parameters = SilTranslator.parameterTypes(signature)
    let head = "(\(parameters.joined(separator: ", ")))\(arrow)"
    guard signature.hasPrefix(head) else { return nil }
    let returned = String(signature.dropFirst(head.count))
    let isList = returned.hasPrefix("(") && !returned.contains(arrow)
    let parts = isList ? silSplit(String(returned.dropFirst().dropLast())) : [returned]
    type = (isAsync ? "@async " : "") + signature
    self.parameters = parameters
    results = parts.filter { !$0.hasPrefix("@error") }
    error = parts.first { $0.hasPrefix("@error") }.map { removeAttributes($0).type }
    let isInout = parameters.contains { $0.contains("@inout") }
    if isAsync, isInout {
      refusal = "it is async and changes an argument"
    } else if isInout, parameters.count > 1 || !results.isEmpty {
      refusal = "it changes an argument and takes or returns something else"
    } else if parts.contains(where: { $0.hasPrefix("@error_indirect") })
      || (results.contains { $0.hasPrefix("@out") } && results.count > 1)
    {
      refusal = "it returns several values by address"
    } else {
      refusal = nil
    }
  }

  /// Reads the table, which is the only value that the closure captured.
  func makeFunction() -> SilFunction {
    func isAddress(_ parameter: String) -> Bool { parameter.hasPrefix("@in") }
    let isIndirect = results.first?.hasPrefix("@out") == true
    let count = parameters.count
    let (table, answer, target) = (count, count + 1, count + 2)
    var entry = parameters.enumerated().map { index, parameter in
      (id: index, type: (isAddress(parameter) ? "*" : "") + removeAttributes(parameter).type)
    }
    entry.append((table, "Callback"))
    if isIndirect { entry.insert((target, "*" + result), at: 0) }
    func make(_ name: String, _ text: String, _ ids: [Int] = []) -> SilInstruction {
      SilInstruction(results: ids, name: name, text: text, isTupleResult: false)
    }
    func finish(_ value: Int) -> [SilInstruction] {
      let place = isChanging ? 0 : isIndirect ? target : nil
      guard let place else { return [make("return", "%\(value)")] }
      return [
        make("store", "%\(value) to %\(place)"), make("tuple", "()", [value + 10]),
        make("return", "%\(value + 10)"),
      ]
    }
    let function = SilFunction(
      symbol: symbol, name: "callback", isPrivate: true, isLibrary: false, isGlobalAccessor: false,
      type:
        "@convention(thin) \(isAsync ? "@async " : "")(\((parameters + ["Callback"]).joined(separator: ", ")))"
        + type.dropFirst((isAsync ? 7 : 0) + parameters.joined(separator: ", ").count + 2))
    var start = SilBlock(label: "bb0", parameters: entry)
    if isAsync {
      start.instructions = [
        make("function_ref", silYieldSymbol + " ", [answer + 30]),
        make(
          "apply", "%\(answer + 30)() : $@convention(method) @async () -> ()", [answer + 31]),
      ]
    }
    start.instructions += [make("callback", count > 0 ? "%\(table), %0" : "%\(table)", [answer])]
    guard let error else {
      start.instructions += finish(answer)
      function.blocks = [start]
      return function
    }
    start.instructions.append(
      make(
        "switch_enum",
        "%\(answer), case #Result.success!enumelt: bb1, case #Result.failure!enumelt: bb2"))
    var success = SilBlock(label: "bb1", parameters: [(answer + 20, "Success")])
    success.instructions = finish(answer + 20)
    var failure = SilBlock(label: "bb2", parameters: [(answer + 21, error)])
    failure.instructions = [make("throw", "%\(answer + 21)")]
    function.blocks = [start, success, failure]
    return function
  }
}

/// `@substituted <A> (@in_guaranteed A) -> () for <Int>` as `(@in_guaranteed Int) -> ()`.
private func concreteFunctionType(_ type: String) -> String? {
  let plain = removeAttributes(type).type
  let text = plain.hasPrefix("@async ") ? String(plain.dropFirst(7)) : plain
  guard text.hasPrefix("<") else {
    return text.hasPrefix("(") && text.contains(" -> ") ? text : nil
  }
  guard let begin = text.range(of: "> ("),
    let end = text.range(of: " for <", options: .backwards), begin.upperBound < end.lowerBound
  else { return nil }
  let names = SilTranslator.genericNames(text)
  let arguments = silArguments(String(text[end.lowerBound...]))
  let signature = String(text[text.index(before: begin.upperBound)..<end.lowerBound])
  return silReplaceNames(signature, Dictionary(zip(names, arguments)) { first, _ in first })
}

extension SilModule {
  /// The callback that a type stands for, if it is a function type that code outside can pass.
  func callback(_ type: String) -> SilCallback? { SilCallback(type).flatMap { callbacks[$0.type] } }

  /// Finds the function types that code outside can pass closures of, and makes a function that
  /// reads the table of each.
  mutating func addCallbacks() {
    var seen: Set<String> = []
    var pending = order.compactMap { functions[$0] }.filter {
      !$0.isPrivate && !$0.isLibrary && !$0.isForeign && $0.type.contains("@callee_guaranteed ")
    }.flatMap { SilTranslator.parameterTypes($0.type) }
    while let type = pending.popLast() {
      let text = removeAttributes(type).type
      guard seen.insert(text).inserted else { continue }
      if text.hasPrefix("Optional<") { pending += silArguments(text) }
      guard let callback = SilCallback(type), callbacks[callback.type] == nil else { continue }
      callbacks[callback.type] = callback
      guard callback.refusal == nil else { continue }
      functions[callback.symbol] = callback.makeFunction()
      dispatch.closures[callback.type, default: []].append(
        SilTarget(tag: callback.symbol, symbol: callback.symbol, captures: 1))
    }
  }
}

let silCallbackModule = #"""
  SilAnswer(closure, key) ==
    IF "constant" \in DOMAIN closure THEN closure.constant
    ELSE IF "recorded" \in DOMAIN closure THEN IF key \in DOMAIN closure.recorded THEN closure.recorded[key] ELSE Assert(FALSE, "the trace has no call of the closure with this argument")
    ELSE LET table == closure.callback IN IF key \in DOMAIN table THEN table[key] ELSE table[CHOOSE silKey \in DOMAIN table : TRUE]
  """#

/// How many tables of one closure to try.
private let silTableLimit = 128

/// The tables to try for a closure, from the values of its first argument and of its result. For an
/// argument that a table doesn't list, the closure returns the result of one that it does list.
func silCallbackTables(
  _ callback: SilCallback, keys: SilDomain?, values: SilDomain, errors: SilDomain?
) -> SilDomain {
  /// The results of the closure, and the errors that it throws.
  func outcomes(_ values: String, _ errors: String?) -> String {
    guard let errors else { return values }
    let success = "{[t |-> \"success\", v |-> silOne] : silOne \\in \(values)}"
    let failure = "{[t |-> \"failure\", v |-> silOne] : silOne \\in \(errors)}"
    return "(\(success) \\cup \(failure))"
  }
  let all = outcomes(values.all, errors?.all)
  let few = outcomes(values.few, errors?.few)
  let size = values.size + (errors?.size ?? 0)
  let fewSize = values.fewSize + (errors?.fewSize ?? 0)
  func constants(_ set: String) -> String { "{[constant |-> silOne] : silOne \\in \(set)}" }
  func make(
    _ tables: String, _ count: Int, few: String, _ fewCount: Int, _ text: String
  ) -> SilDomain {
    let nothing = callback.isChanging ? "change nothing else" : "change nothing"
    let ending = callback.error.map { $0 == "any Error" ? ", or throw" : ", or throw \($0)" } ?? ""
    return SilDomain(
      all: tables, few: few, size: count, fewSize: fewCount,
      fewText: "\(fewCount) closures of type \(callback.name)",
      limits: values.limits + (keys?.limits ?? []) + (errors?.limits ?? [])
        + ["\(callback.name) as closures that \(text)\(nothing)\(ending)"],
      needs: values.needs)
  }
  let constantText = "always \(callback.isChanging ? "set" : "return") the same value"
  guard let keys, size > 1 else {
    let isSilent = callback.results.isEmpty && !callback.isChanging
    let text = isSilent ? "" : "\(constantText) and "
    return make(constants(all), size, few: constants(few), fewSize, text)
  }
  let source =
    callback.isChanging ? "the old value of their argument" : "their first argument"
  let isFirst = "silKey \\in SilPick(\(keys.few), 1)"
  let varied =
    "{[callback |-> [silKey \\in \(keys.few) |-> IF \(isFirst) THEN silOne ELSE silOther]] : silOne \\in SilPick(\(few), 1), silOther \\in SilPick(\(few), 2)}"
  let fewTables = "(\(constants(few)) \\cup \(varied))"
  func tables(_ keys: String, _ outcomes: String) -> String {
    "{[callback |-> silTable] : silTable \\in [\(keys) -> \(outcomes)]}"
  }
  func count(_ outcomes: Int, _ keys: Int) -> Int {
    (0..<keys).reduce(1) { total, _ in min(total * outcomes, 1_000_000) }
  }
  let whole = count(size, keys.size)
  if whole <= silTableLimit {
    return make(
      tables(keys.all, all), whole, few: fewTables, fewSize + 1, "are tables of \(source) and ")
  }
  let results = values.fewSize < values.size ? " and results from \(values.fewText)" : ""
  let small = count(fewSize, keys.fewSize)
  let samples = small <= silTableLimit ? (tables(keys.few, few), small) : (varied, 1)
  return make(
    "(\(constants(all)) \\cup \(samples.0))", size + samples.1, few: fewTables, fewSize + 1,
    "\(constantText) or are tables of \(source) with rows for \(keys.fewText)\(results), and ")
}
