import Foundation

/// What a run without a rule looks at. Each one is checked on its own.
enum SilSubject: Equatable {
  case globals
  case type(String)
  case functions

  var type: String? {
    if case .type(let name) = self { return name }
    return nil
  }

  /// A folder name for the files of this subject.
  var folder: String {
    switch self {
    case .globals: return "Globals"
    case .type(let name): return SilTranslator.identifier(silWithoutArguments(name))
    case .functions: return "Functions"
    }
  }

  var title: String {
    switch self {
    case .globals: return "global variables"
    case .type(let name): return name
    case .functions: return "functions without state"
    }
  }
}

func isRefusal(_ message: String) -> Bool {
  message.contains("the second argument was:\n\"\(silRefusalStart)")
}

/// Whether the message says what is wrong with the program, and not what the checker can't follow.
func isFinding(_ message: String) -> Bool {
  guard let text = silBetween(message + "\n", "the second argument was:\n\"", "\n") else {
    return false
  }
  return !text.hasPrefix(silRefusalStart) && !text.hasPrefix("the trace has no")
}

func describeUntestedLoops(_ names: Set<String>) -> [String] {
  names.sorted().map {
    "NOT COVERED by this result: the @loopInvariant \($0), because no call reaches its loop"
  }
}

/// A getter that only passes a stored value on, or that the compiler wrote for an actor.
func isStoredGetter(_ function: SilFunction, in module: SilModule) -> Bool {
  guard function.name.hasSuffix(".getter") else { return false }
  if function.name.hasSuffix(".unownedExecutor.getter") { return true }
  let path = String(function.name.dropLast(7))
  if module.globals.contains(where: { $0.name == path }) { return true }
  guard let dot = path.lastIndex(of: ".") else { return false }
  let field = path[path.index(after: dot)...]
  return module.nominals[String(path[..<dot])]?.fields.contains { $0.name == field } == true
}

private func computedGetters(_ module: SilModule) -> [SilFunction] {
  module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isPrivate && !function.isForeign && !function.isLibrary
      && !isSilCopy(function.symbol) && function.name.hasSuffix(".getter")
      && !function.name.hasPrefix("key path ") && !function.name.hasPrefix("protocol witness ")
      && !function.name.contains(".$") && !module.isMadeForObservation(function)
      && !isStoredGetter(function, in: module)
  }
}

/// The name of a function without what differs between the calls of a generic one.
func silPlainName(_ name: String) -> String {
  var plain = silWithoutArguments(name)
  if silGenericTypes(name) != nil, let end = plain.firstIndex(of: ")") {
    plain = String(plain[...end])
  }
  return plain.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
}

/// The type whose method, getter or init this is, without its arguments.
private func owner(_ function: SilFunction) -> String? {
  let name = silWithoutArguments(function.name)
  let path = name.hasPrefix("static ") ? name.dropFirst(7) : name[...]
  let parts = path.prefix { $0 != "(" }.split(separator: ".")
  let count = function.name.hasSuffix(".getter") ? 2 : 1
  return parts.count > count ? parts.dropLast(count).joined(separator: ".") : nil
}

/// Functions, methods and getters that code outside can call, in the files that the user gave.
private func offered(_ module: SilModule, isPublicOnly: Bool) -> [SilFunction] {
  let defaults = module.order.compactMap { module.functions[$0] }.filter {
    $0.name.hasPrefix("default argument ") && !$0.isPrivate && !$0.isLibrary && !$0.isForeign
  }
  return (callableFunctions(module) + computedGetters(module) + defaults).filter { function in
    // The compiler wrote these for an enum with raw values.
    if function.name.hasSuffix(".rawValue.getter") || function.name.hasSuffix(".init(rawValue:)"),
      !module.sourceText.contains("var rawValue"), !module.sourceText.contains("init(rawValue")
    {
      return false
    }
    // `@Observable` gives each property such an init, for the inits of the class.
    if function.name.hasSuffix(".init") { return false }
    guard isGiven(function, in: module), !module.isMadeForHashing(function) else { return false }
    let name = function.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
    let plain = name.hasPrefix("static ") ? String(name.dropFirst(7)) : name
    let isListed = [plain, "." + plain].contains {
      module.publicNames.contains(silWithoutArguments($0))
    }
    return !isPublicOnly || isListed
  }
}

/// Whether the function is in a file that the user gave, when a package has more of them.
func isGiven(_ function: SilFunction, in module: SilModule) -> Bool {
  let name = function.name.hasSuffix(".getter") ? String(function.name.dropLast(7)) : function.name
  return isGiven(name, owner: owner(function), in: module)
}

private func isGiven(_ name: String, owner: String?, in module: SilModule) -> Bool {
  guard let words = module.givenWords else { return true }
  if let type = owner?.split(separator: ".").last, !words.contains(type) { return false }
  let name = SilTranslator.identifier(name)
  return name == "f" || name.hasPrefix("__") || words.contains(name[...])
}

/// How many of the functions in the files that the user gave a check calls.
struct SilGivenCalls {
  let called: Int
  let functions: Int
  /// The names of the files.
  let files: String

  /// What a check says in place of a pass, when it says nothing about these files.
  var uncalled: String? {
    guard called == 0 else { return nil }
    if functions == 0 {
      return "tla-swift can't check \(files): it has no function that code outside can call"
    }
    let count = functions == 1 ? "the one function" : "any of the \(functions) functions"
    return
      "tla-swift can't check \(files): it doesn't call \(count) in it that code outside can call, for the reasons above"
  }

  var partly: String? {
    guard called > 0, called < functions else { return nil }
    return
      "tla-swift checks \(called) of the \(functions) functions in \(files) that code outside can call: the lines above say why it checks none of the others"
  }
}

/// Counts what the checks call of the functions in the files that the user gave.
func countGivenCalls(
  _ models: [SilModel], in module: SilModule, isPublicOnly: Bool, files: String
) -> SilGivenCalls {
  // The other files can have functions with names that these only use.
  let declared = Set(
    module.sourceText.matches(of: #/\b(?:func|var|let)\s+`?(\w+)|(?:^|[^.\w])(init|subscript)\b/#)
      .compactMap { $0.output.1 ?? $0.output.2 }
  ).union(module.sourceText.contains(#/\bfunc\s+[^\w\s`]/#) ? ["f"] : [])
  let names = Set(
    offered(module, isPublicOnly: isPublicOnly).map { silPlainName($0.name) }.filter { name in
      let plain = name.hasSuffix(".getter") ? String(name.dropLast(7)) : name
      return declared.contains(SilTranslator.identifier(plain)[...])
    })
  let called = models.reduce(into: Set<String>()) { $0.formUnion($1.checked) }
  return SilGivenCalls(
    called: names.intersection(called).count, functions: names.count, files: files)
}

/// Whether calls can change what the function reads. The objects of a global constant can change.
func usesState(_ symbols: [String], in module: SilModule, _ memory: SilTranslator) -> Bool {
  // What doesn't come from a global variable or a parameter is the function's own.
  symbols.contains { symbol in
    guard memory.usesGlobals(symbol) else { return false }
    return memory.usesHeap(symbol) || usesVariables(findReachable([symbol], in: module))
  }
}

/// The functions that a run without a rule calls, by what they belong to.
struct SilSubjects {
  private(set) var types: [String] = []
  /// The classes that inherit from each of the types.
  private(set) var subclasses: [String: [String]] = [:]
  /// What no call reaches, with the reason.
  private(set) var leftOut: [SilUncalledCode] = []
  /// Top-level and static functions that use global variables.
  private(set) var globals: [SilFunction] = []
  /// Functions whose result depends only on their arguments.
  private(set) var plain: [SilFunction] = []

  init(_ module: SilModule, isPublicOnly: Bool, findsOtherCode: Bool = false) {
    let functions = offered(module, isPublicOnly: isPublicOnly)
    let memory = SilTranslator(module)
    func base(_ type: String) -> String { silWithoutArguments(type) }
    func isOwn(_ type: String) -> Bool {
      module.nominals[type].map { !$0.isForeign } == true
    }
    var names: Set<String> = []
    if findsOtherCode { leftOut = findUncalled(module, functions) }
    for function in functions {
      let parameters = silParameters(function)
      let isStatic = function.name.hasPrefix("static ")
      var changed = parameters.filter(\.isInout).map { base($0.type) }
      if !isStatic, let type = owner(function), isOwn(type) {
        if parameters.last?.isInout == true { changed.append(type) }
        if module.nominals[type]?.kind == .object { changed.append(type) }
      }
      for type in changed where isOwn(type) && names.insert(type).inserted {
        let generics = module.nominals[type]?.generics ?? []
        // Any type will do as long as the compiler accepts it.
        types.append(
          generics.isEmpty
            ? type : "\(type)<\(generics.map { _ in "Int" }.joined(separator: ", "))>")
      }
    }
    // The check of a class starts with an object of each subclass too.
    for type in types where module.nominals[type]?.kind == .object {
      let family = module.subclasses(type).dropFirst()
      if !family.isEmpty { subclasses[type] = Array(family) }
    }
    let states = types
    types = states.filter { type in
      !module.superclasses(type).dropFirst().contains(where: states.contains)
    }
    for function in functions {
      let parameters = silParameters(function)
      let used = parameters.map { base($0.type) }.filter { !isSilMetatype($0) }
      if let state = parameters.map(\.type).first(where: { names.contains(base($0)) }) {
        let isMethod = owner(function) == base(state) && !function.name.hasPrefix("static ")
        if !isMethod, state.contains("<"), !types.contains(state) || isGeneric(function) {
          leftOut.append(
            SilUncalledCode("a crash in \(function.name), which takes a \(state)"))
        }
        continue
      }
      if let made = initializedType(function.name) ?? classInit(function),
        names.contains(base(made))
      {
        continue
      }
      let type = owner(function)
      if let type, names.contains(type), !function.name.hasPrefix("static ") { continue }
      if let type, names.contains(type), base(returnedType(function)) == type { continue }
      if !usesState([function.symbol], in: module, memory) {
        plain.append(function)
      } else {
        globals.append(function)
      }
    }
  }

  var all: [SilSubject] {
    (globals.isEmpty ? [] : [.globals]) + types.map { .type($0) }
      + (plain.isEmpty ? [] : [.functions])
  }
}

/// Code that runs without a call of a function, or that only the library calls.
struct SilUncalledCode {
  let text: String
  /// What a check lists in `considered` when it does run the code or names it.
  let name: String?

  init(_ text: String, name: String? = nil) { (self.text, self.name) = (text, name) }
}

private func findUncalled(_ module: SilModule, _ offered: [SilFunction]) -> [SilUncalledCode] {
  let functions = module.order.compactMap { module.functions[$0] }
  var found: [SilUncalledCode] = []
  for function in functions where !function.isPrivate && !function.isLibrary && !function.isForeign
  {
    if function.name.hasSuffix(".setter"), !function.name.contains(".$"),
      !module.protectedSetters.contains(function.name), isGiven(function, in: module),
      mayCrash(function, in: module)
    {
      found.append(
        SilUncalledCode(
          "a crash when code outside sets \(function.name.dropLast(7))",
          name: silPlainName(function.name)))
    }
  }
  let used = globalSymbols(findReachable(offered.map(\.symbol), in: module))
  var starts: [Substring: SilFunction] = [:]
  for function in functions {
    for line in function.lines where line.hasPrefix("  alloc_global ") {
      let symbol = line.dropFirst(15).prefix { $0 != " " }
      starts[symbol] = starts[symbol] ?? function
    }
  }
  for global in module.globals where !global.isPrivate && !global.name.isEmpty {
    let path = global.name.hasPrefix("static ") ? global.name.dropFirst(7) : global.name[...]
    let owner = path.lastIndex(of: ".").map { String(path[..<$0]) }
    guard isGiven(String(path), owner: owner, in: module) else { continue }
    if global.type.contains(" -> ") {
      found.append(SilUncalledCode("a crash in the closure that \(global.name) holds"))
    }
    if let once = starts[global.symbol[...]], !used.contains(global.symbol),
      mayCrash(once, in: module)
    {
      found.append(
        SilUncalledCode("a crash in the first value of \(global.name)", name: once.symbol))
    }
  }
  let start = "variable initialization expression of "
  for function in functions where function.name.hasPrefix(start) {
    let name = function.name.dropFirst(start.count)
    let getter = functions.first { $0.name == "\(name).getter" }
    if returnedType(function).contains(" -> "), getter?.isPrivate == false {
      found.append(SilUncalledCode("a crash in the closure that \(name) holds"))
    }
  }
  return found
}

private func classInit(_ function: SilFunction) -> String? {
  function.name.range(of: ".__allocating_init(").map { String(function.name[..<$0.lowerBound]) }
}

/// Whether code outside passes a variable of its own. The library passes a new hasher.
func takesInout(_ parameters: [(type: String, isInout: Bool)]) -> Bool {
  parameters.contains { $0.isInout && $0.type != "Hasher" }
}

extension SilModule {
  /// Whether this only serves collections, as what the compiler writes for a Hashable type does.
  func isMadeForHashing(_ function: SilFunction) -> Bool {
    if function.name.hasSuffix(".hashValue.getter") {
      // It calls hash(into:), which is checked on its own.
      return function.lines.contains { line in
        line.contains("_hashValue3for") || line.contains("_rawHashValue4seed")
      }
    }
    guard function.name.hasSuffix(".hash(into:)") else { return false }
    // The hasher itself is no object of the program.
    let changes = findReachable([function.symbol], in: self).flatMap(\.lines).contains { line in
      line.contains("begin_access [modify] [dynamic]") || line.contains("UnsafeMutablePointer")
    }
    guard !changes else { return false }
    do { return try !canCrash(function, in: self) } catch { return false }
  }
}

/// Calls of functions that take all that they read, apart from global variables.
func makeReaders(
  _ functions: [SilFunction], in module: SilModule
) -> (calls: [SilAction], leftOut: [(function: SilFunction, reason: String)]) {
  var calls: [SilAction] = []
  var leftOut: [(function: SilFunction, reason: String)] = []
  for function in functions {
    let types = silParameters(function)
    if isGeneric(function) {
      if let reason = module.genericRefusal(function) { leftOut.append((function, reason)) }
    } else if takesInout(types) {
      leftOut.append((function, "takes an inout parameter"))
    } else {
      calls.append(
        SilAction(
          function: function,
          arguments: types.map {
            isSilMetatype($0.type) ? .fixed(module.metatypeValue($0.type)) : .sampled($0.type)
          }))
    }
  }
  return (calls, leftOut)
}

/// Whether a call can end in a trap, or in code that the checker can't follow.
let silUnexpectedCase = "SilTrap(\"an enum case that was not expected\")"

/// The same, where code that can't be translated can crash too.
func mayCrash(_ function: SilFunction, in module: SilModule, isExact: Bool = false) -> Bool {
  do { return try canCrash(function, in: module, isExact: isExact) } catch { return true }
}

/// With `isExact`, a call in it that can't end in an error counts for nothing.
func canCrash(
  _ function: SilFunction, in module: SilModule, isExact: Bool = false
) throws -> Bool {
  let probe = SilTranslator(module, isDeferring: true, probed: function.symbol)
  _ = probe.operatorName(function.symbol)
  try probe.translateReachable()
  let isWithoutErrors =
    isExact
    && probe.definitions.allSatisfy {
      $0.replacingOccurrences(of: "k |-> \"ret\"", with: "").contains("k |-> ") == false
    }
  // A loop or a recursion can go on for ever.
  return hasCycle(probe.definitions)
    || probe.definitions.contains { definition in
      // A switch over an enum names each case, so what follows the last one never runs.
      var text = definition.replacingOccurrences(of: silUnexpectedCase, with: "")
      if isWithoutErrors {
        text = text.replacing(#/(\w+)\.k # "ret" THEN SilTrap\(\1\.r\)/#, with: "")
      }
      return text.contains("SilTrap(") || text.contains("Assert(")
    }
}

/// Whether a function can crash in code that the check doesn't call elsewhere. Code that can't be
/// translated counts, except for output.
func canCrashUnseen(_ function: SilFunction, in module: SilModule, tried: [SilFunction]) -> Bool {
  let called = Set(tried.filter { !$0.isLibrary }.map(\.symbol))
  let unseen = findReachable([function.symbol], in: module).filter { !called.contains($0.symbol) }
  let stops = unseen.filter { !$0.isForeign }.flatMap(\.blocks).flatMap(\.instructions).contains {
    $0.name == "cond_fail" || $0.name == "unreachable"
  }
  if stops { return true }
  let probe = SilTranslator(module, isDeferring: true, probed: function.symbol)
  _ = probe.operatorName(function.symbol)
  do { try probe.translateReachable() } catch { return true }
  let others = Set(unseen.map { SilTranslator.identifier($0.name) })
  let seen = Set(tried.filter { !$0.isLibrary }.map { SilTranslator.identifier($0.name) })
    .subtracting(others)
  return probe.definitions.contains { definition in
    let head = definition.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
    let name = head.drop { $0 != "_" }.dropFirst()
    if seen.contains(where: { name == $0 || name.hasPrefix("\($0)_") }) { return false }
    let text = definition.replacingOccurrences(of: silUnexpectedCase, with: "")
      .replacing(#/(\w+)\.k # "ret" THEN SilTrap\(\1\.r\)/#, with: "")
    return text.contains("SilTrap(")
      || text.contains("Assert(") && !text.contains("the library function print<")
  }
}

/// Whether one of the operators can use itself.
func hasCycle(_ definitions: [String]) -> Bool {
  func words(_ text: String) -> [String] {
    text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).map(String.init)
  }
  var used: [String: Set<String>] = [:]
  for definition in definitions {
    let all = words(definition)
    if let name = all.first { used[name] = Set(all.dropFirst()) }
  }
  let known = Set(used.keys)
  // Takes away the operators that use no other one, until only those in a cycle are left.
  var left = used.mapValues { $0.intersection(known) }
  while true {
    let done = Set(left.filter { $0.value.isEmpty }.keys)
    if done.isEmpty { return !left.isEmpty }
    left = left.filter { !done.contains($0.key) }.mapValues { $0.subtracting(done) }
  }
}

/// A call as Swift code, with `{1}` where the first argument that was tried goes.
struct SilCallText {
  let text: String
  /// The types of the arguments that were tried.
  var types: [String] = []
}

func describeCall(_ action: SilAction) -> SilCallText {
  SilCallText(text: describeText(action), types: action.parameters.map(\.type))
}

private func describeText(_ action: SilAction) -> String {
  let function = action.function
  var name = function.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
  if name.hasPrefix("static ") { name.removeFirst(7) }
  if silGenericTypes(name) != nil, let end = name.firstIndex(of: ")") {
    name = String(name[...end])
  }
  let isGetter = name.hasSuffix(".getter")
  let isSetter = name.hasSuffix(".setter")
  if isGetter || isSetter { name.removeLast(7) }
  var values: [String] = []
  for (argument, parameter) in zip(action.arguments, silParameters(function))
  where !isSilMetatype(parameter.type) {
    if case .sampled = argument {
      let known = values.filter { $0.hasPrefix("{") }.count
      values.append("{\(known + 1)}")
    } else {
      values.append("")
    }
  }
  let suffix = action.holder.map { " on \($0)" } ?? ""
  func onSelf(_ self: String) -> String { self.isEmpty ? suffix : " on \(self)" }
  if isSetter, values.count == 2 { return "\(name) = \(values[0])\(onSelf(values[1]))" }
  if name.hasSuffix(".subscript"), !values.isEmpty {
    let list = values.dropLast().joined(separator: ", ")
    return "\(name.dropLast(10))[\(list)]\(onSelf(values[values.count - 1]))"
  }
  var list = name
  var labels: [Substring] = []
  if !isGetter, let open = name.firstIndex(of: "("), name.hasSuffix(")") {
    list = String(name[..<open])
    labels = name[name.index(after: open)...].dropLast().split(separator: ":")
  }
  let isMethod = values.count == labels.count + 1
  // SIL passes each part of a tuple alone.
  guard isMethod || values.count == labels.count else {
    let given = values.filter { !$0.isEmpty }.joined(separator: ", ")
    return given.isEmpty ? "\(name)\(suffix)" : "\(name)\(suffix) with \(given)"
  }
  let arguments = zip(labels, values).map { label, value in
    let shown = value.isEmpty ? "the state" : value
    return label == "_" ? shown : "\(label): \(shown)"
  }
  let call = isGetter ? list : "\(list)(\(arguments.joined(separator: ", ")))"
  return call + (isMethod ? onSelf(values[values.count - 1]) : suffix)
}

/// What the check says about the functions that change nothing.
func describeReaders(
  _ called: [SilAction], safe: [SilAction],
  leftOut: [(function: SilFunction, reason: String)], isStateless: Bool
) -> [String] {
  func list(_ actions: [SilAction]) -> String {
    var seen: Set<String> = []
    return actions.map { $0.label.replacingOccurrences(of: ".getter", with: "") }
      .filter { seen.insert($0).inserted }.joined(separator: ", ")
  }
  var notes: [String] = []
  if !called.isEmpty {
    let place = isStateless ? "with each value tried" : "in every state"
    notes.append("called \(place) to find a crash: \(list(called))")
  }
  if !safe.isEmpty { notes.append("not called because nothing in them can crash: \(list(safe))") }
  for (function, reason) in leftOut {
    let text = reason.hasPrefix(function.name) ? reason : "\(function.name) \(reason)"
    notes.append("NOT COVERED by this result: a crash in a function that changes nothing: \(text)")
  }
  if !leftOut.isEmpty {
    let count = Set(called.map(\.function.symbol)).count
    let all = Set((called + safe).map(\.function.symbol)).count + leftOut.count
    notes.append(
      "tla-swift calls \(count) of the \(all) functions that change nothing: the lines above say why it calls none of the others"
    )
  }
  return notes
}

/// A call in the module, which a second search can print before it makes it.
struct SilSearchedCall {
  let shown: SilCallText
  /// The module text before the values are chosen, from there to the call, and the call.
  let lead: String
  let choice: String
  let call: String
  /// The variables that hold the arguments.
  let names: [String]
  /// Where `Next` chooses the values, if it does.
  var step: String?
  /// The operator of a function that changes nothing.
  var reader: String?
  /// Whether the check says nothing when the function can't be followed.
  var isRequired: Bool

  /// The function without the arguments.
  var name: String { String(shown.text.prefix { $0 != "(" && $0 != "[" }) }

  init(
    shown: SilCallText, lead: String, choice: String, call: String, names: [String],
    step: String? = nil, reader: String? = nil, isRequired: Bool = false
  ) {
    self.isRequired = isRequired
    (self.shown, self.lead, self.choice, self.call) = (shown, lead, choice, call)
    (self.names, self.step, self.reader) = (names, step, reader)
  }

  /// A step that is a list of conditions, of which the call is one. `head` is the operator.
  init(_ shown: SilCallText, head: String, names: [String] = [], step: String? = nil) {
    self.init(
      shown: shown, lead: "\(head) ==\n", choice: "", call: "", names: names, step: step)
  }

  fileprivate func mark(_ source: String, as index: Int) -> String {
    let values = ([String(index)] + names).joined(separator: ", ")
    let start = "PrintT(<<\(index)>>) /\\ "
    if call.isEmpty {
      let marked = source.replacingOccurrences(
        of: "\n\(lead)", with: "\n\(lead)  /\\ PrintT(<<\(values)>>)\n")
      return markStep(marked, start)
    }
    let printed = "IF PrintT(<<\(values)>>) THEN \(call) ELSE [k |-> \"none\"]"
    let marked = source.replacingOccurrences(
      of: lead + choice + call, with: "\(lead)\(start)\(choice)\(printed)")
    return markStep(marked, start)
  }

  private func markStep(_ marked: String, _ start: String) -> String {
    guard let step else { return marked }
    return marked.replacingOccurrences(
      of: "\n  \\/ \(step)\n", with: "\n  \\/ (\(start)\(step))\n")
  }

  fileprivate func fill(_ values: [String]) -> String {
    guard values.count == names.count else { return "a value for \(name)" }
    var filled = shown.text
    for (index, value) in values.enumerated() {
      filled = filled.replacingOccurrences(of: "{\(index + 1)}", with: value)
    }
    return filled
  }
}

/// The calls of functions that change nothing. They have no next state, so they add none.
struct SilReaderModel {
  private(set) var definitions: [String] = []
  /// What `Next` tries besides the actions.
  private(set) var steps: [String] = []
  private(set) var calls: [SilSearchedCall] = []

  mutating func add(
    _ action: SilAction, _ choice: SilSampleChoice, names: [String], preparation: String,
    call: String,
    isStateless: Bool, isGuarded: Bool, isRequired: Bool, forbidding: String?
  ) {
    let name = "SilRead\(calls.count + 1)"
    let lead = "\(name) ==\n  "
    let choice = choice.quantify("\\E", names)
    let end = forbidding.map { "\($0) /\\ FALSE" } ?? "done.k = \"none\""
    calls.append(
      SilSearchedCall(
        shown: describeCall(action), lead: lead, choice: "\(choice)\(preparation)LET done == ",
        call: call,
        names: names, reader: name, isRequired: isRequired))
    definitions.append("\(lead)\(choice)\(preparation)LET done == \(call) IN \(end)")
    guard isStateless else {
      steps.append(name)
      return
    }
    definitions.append("ASSUME ~\(name)")
    if isGuarded {
      let advice =
        "because a precondition forbids every value tried. Give it other values with @range or @values"
      definitions.append(
        "ASSUME (\(choice)\(preparation)\(call).k # \"skip\") \\/ PrintT(\"NOT COVERED by this result: \(action.label), \(advice)\")"
      )
    }
  }
}

/// The module and the configuration for a search that starts in a state of another one.
private func startAgain(
  _ source: String, _ config: String, from state: StateRecord, _ definition: String,
  _ lines: [String]
) throws -> (source: String, config: String) {
  let values = try zip(state.names, state.values).map { "\($0.text) = \(try formatValue($1))" }
  let end = "\n\n====\n"
  let constants = config.split(separator: "\n").filter { $0.hasPrefix("CONSTANT") }
    .map(String.init)
  let start = "SilFailed == \(values.joined(separator: " /\\ "))"
  return (
    "\(source.dropLast(end.count))\n\n\(start)\n\n\(definition)\(end)",
    (constants + ["INIT SilFailed", "NEXT Next", "CHECK_DEADLOCK FALSE"] + lines)
      .joined(separator: "\n") + "\n"
  )
}

/// Finds the call that a search failed in, by making the calls of its last state again.
func findFailedCall(
  _ options: CheckOptions, _ result: CheckResult, in model: SilModel
) throws -> (call: SilSearchedCall, text: String)? {
  guard case .text(var source) = options.source, case .text(var config) = options.config,
    result.crashMessage?.contains("Evaluating invariant ") == false
  else { return nil }
  let calls = model.calls
  for (index, call) in calls.enumerated() { source = call.mark(source, as: index) }
  if let state = result.failure?.trace.last?.state {
    (source, config) = try startAgain(
      source, config, from: state, "SilOnce == TLCGet(\"level\") < 2", ["CONSTRAINT SilOnce"])
  }
  var again = CheckOptions(source: .text(source), config: .text(config))
  again.allowsWideIntegers = true
  again.loadModule = options.loadModule
  var last: String?
  again.onPrint = { last = $0 }
  do {
    guard try parallelCheck(again).crashMessage != nil else { return nil }
  } catch  where isStackOverflow(error) || error is TlaStackOverflowError {}
  guard let last else { return nil }
  let parts = readPrinted(last)
  guard let index = parts.first.flatMap({ Int($0) }),
    calls.indices.contains(index)
  else { return nil }
  let values = try showArguments(Array(parts.dropFirst()), of: calls[index], model.view, options)
  return (calls[index], calls[index].fill(values))
}

/// The values of a list that the search printed, which can take several lines.
private func readPrinted(_ text: String) -> [String] {
  let line = text.split(whereSeparator: \.isNewline)
    .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
  guard line.hasPrefix("<<") else { return [] }
  return silSplit(String(line.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces))
}

/// The arguments of a call as a trace shows them. The search prints them in TLA+.
private func showArguments(
  _ values: [String], of call: SilSearchedCall, _ view: SilView?, _ options: CheckOptions
) throws -> [String] {
  guard let view, case .text(let config) = options.config, !values.isEmpty
  else { return values }
  // The program stays out of it, because preparing it would run the code that failed.
  let assigned = config.split(separator: "\n").filter { $0.hasPrefix("CONSTANT") }
  let words = assigned.flatMap { $0.split(separator: " ") }
  let constants = words.indices.dropLast().filter { words[$0 + 1] == "=" }.map { words[$0] }
  var source = "---- MODULE Program ----\nEXTENDS \(silLibraryModuleName)\n"
  if !constants.isEmpty { source += "CONSTANTS \(constants.joined(separator: ", "))\n" }
  source += "VARIABLE silNothing\nInit == silNothing = 0\nNext == UNCHANGED silNothing\n"
  source += "SilArguments == <<\(values.joined(separator: ", "))>>\n====\n"
  var again = CheckOptions(
    source: .text(source),
    config: .text((assigned + ["INIT Init", "NEXT Next"]).joined(separator: "\n") + "\n"))
  again.allowsWideIntegers = true
  again.loadModule = options.loadModule
  let prepared = try prepareSearch(again, getCheckerConfigStrings(0))
  let list = try evaluate(
    createIdentifier(getRootKey("SilArguments", prepared.environment)),
    Context(environment: prepared.environment, scope: nil, state: nil, next: nil))
  guard let items = try getSequenceElements(list), items.length == values.count else {
    return values
  }
  return try (0..<items.length).map { index in
    let type = index < call.shown.types.count ? call.shown.types[index] : ""
    return try view.format(view.resolve(items[index], type, nil))
  }
}

extension CheckResult {
  /// Why an evaluation failed, in a state or in an assumption.
  var crashMessage: String? {
    failure?.message ?? (status == .assumptionViolation ? violation?.message : nil)
  }

  /// Says in the message which call crashed.
  /// Says for which value a rule is false, by asking it again for each one in the last state.
  mutating func nameBrokenValue(_ options: CheckOptions, in model: SilModel) throws {
    guard status == .invariantViolation, let name = violation?.name,
      let rule = model.valueRules[name], let state = violation?.trace.last?.state,
      case .text(let source) = options.source, case .text(let config) = options.config
    else { return }
    let values = rule.names.joined(separator: ", ")
    let broken = "SilBroken == ~(\(rule.choice)PrintT(<<\(values)>>) /\\ ~\(rule.call))"
    let (module, settings) = try startAgain(
      source, config, from: state, broken, ["INVARIANT SilBroken"])
    var again = CheckOptions(source: .text(module), config: .text(settings))
    again.allowsWideIntegers = true
    again.loadModule = options.loadModule
    var last: String?
    again.onPrint = { last = $0 }
    guard try parallelCheck(again).status == .invariantViolation, let last else { return }
    let shown = try showArguments(readPrinted(last), of: rule, model.view, options)
    violation?.message = "\(rule.fill(shown)) is false"
  }

  /// A call in an assumption that can't be followed breaks no assumption.
  mutating func separateRefusal() {
    guard status == .assumptionViolation, let violation, let reason = violation.message,
      isRefusal(reason)
    else { return }
    let message = "Evaluating assumption \(violation.name) failed.\n\(reason)"
    status = .error
    self.violation = nil
    failure = EvaluationFailure(
      code: MessageCode.assumptionEvaluationError, message: message, toolMessage: message,
      trace: [],
      exitCode: ExitStatus.error)
  }

  mutating func nameCrash(_ call: String) {
    func add(_ text: String) -> String {
      guard let end = text.range(of: "\"", options: .backwards) else { return text }
      return text.replacingCharacters(in: end, with: " in \(call)\"")
    }
    if let failure {
      self.failure?.message = add(failure.message)
      self.failure?.toolMessage = add(failure.toolMessage)
      // A crash in an init comes before the first state.
      self.failure?.exitCode = ExitStatus.assertViolation
    } else if let message = violation?.message {
      violation?.message = add(message)
    }
  }
}

extension SilModel {
  /// The same program without the calls of a function that the checker can't follow.
  func removing(_ reader: String, _ call: SilSearchedCall, because reason: String) -> SilModel {
    var model = self
    model.module = module.replacingOccurrences(
      of: "\n  \\/ \(reader)\n", with: "\n  \\/ FALSE\n"
    ).replacingOccurrences(of: "\nASSUME ~\(reader)\n", with: "\n")
    model.notes.append("NOT COVERED by this result: a crash in \(call.name): \(reason)")
    return model
  }
}
