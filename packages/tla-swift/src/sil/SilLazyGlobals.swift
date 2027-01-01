import Foundation

/// Swift computes the first value of a global variable or a static property when it is first used.
/// Most of them can't tell when that happens, and the model computes those before the first call.
/// The others get a mark that says whether their value is computed, and every use asks for it first.
struct SilLazyGlobals {
  /// Keeps what a module says about its first values, because a check compiles the program several times.
  final class Answers { fileprivate var known: [String: Bool] = [:] }

  private let module: SilModule
  /// The function that computes the first value of each variable.
  private let starts: [String: SilFunction]
  private let globals: [SilGlobal]
  private let accessors: [String: String]
  private let coverage: SilProofCoverage

  init(_ parsed: SilModule) {
    let module = prepareModule(parsed).module
    self.module = module
    var found: [String: SilFunction] = [:]
    var accessors: [String: String] = [:]
    for function in module.order.compactMap({ module.functions[$0] }) {
      if function.isGlobalAccessor {
        let address = function.blocks.flatMap(\.instructions).last { $0.name == "global_addr" }
        accessors[function.symbol] = address.map { String($0.text.prefix { $0 != " " }) }
        continue
      }
      for line in function.lines where line.hasPrefix("  alloc_global ") {
        found[String(line.dropFirst(15).prefix { $0 != " " })] = function
      }
    }
    starts = found
    self.accessors = accessors
    coverage = SilProofCoverage(module)
    globals = module.globals.filter { found[$0.symbol] != nil && $0.initializer.isEmpty }
  }

  /// What the code for a first value reaches, up to the other variables that it uses.
  private struct Code {
    var functions: [SilFunction] = []
    /// The variables that it uses. Its own is one of them only if code asks for that value.
    var used: Set<String> = []
  }

  private func read(_ global: SilGlobal) -> Code {
    var code = Code()
    guard let start = starts[global.symbol] else { return code }
    var seen: Set<String> = []
    var pending = [start.symbol]
    while let symbol = pending.popLast() {
      guard seen.insert(symbol).inserted else { continue }
      if let other = accessors[symbol] {
        code.used.insert(other)
        continue
      }
      guard !module.isDescribed(symbol), let function = module.functions[symbol] else { continue }
      code.functions.append(function)
      let own = function.symbol == start.symbol ? [global.symbol] : []
      code.used.formUnion(globalSymbols([function]).subtracting(own))
      pending += module.references(function)
    }
    return code
  }

  /// The variables whose first value depends on when it is computed, changes something or can trap.
  /// What can't be decided is one of them.
  func find(_ answers: Answers) throws -> Set<String> {
    var lazy: Set<String> = []
    var order: [(global: SilGlobal, code: Code)] = []
    var done: Set<String> = []
    var open: Set<String> = []
    let bySymbol = Dictionary(globals.map { ($0.symbol, $0) }) { first, _ in first }
    func visit(_ global: SilGlobal) {
      guard !done.contains(global.symbol) else { return }
      guard open.insert(global.symbol).inserted else {
        lazy.insert(global.symbol)
        return
      }
      let code = read(global)
      for symbol in code.used.sorted() {
        if let other = bySymbol[symbol] { visit(other) }
      }
      done.insert(global.symbol)
      order.append((global, code))
    }
    for global in globals { visit(global) }
    for global in globals {
      if let start = starts[global.symbol], readsUnset(global.symbol, start) {
        lazy.insert(global.symbol)
      }
    }
    // A variable comes after those that its value uses.
    for (global, code) in order where !lazy.contains(global.symbol) {
      let reached = findReachable([starts[global.symbol]?.symbol ?? ""], in: module)
      let key = global.symbol + reached.flatMap(\.lines).joined(separator: "\n")
      let isLazy: Bool
      if let known = answers.known[key] {
        isLazy = known
      } else {
        let hasFixedInputs = code.used.isDisjoint(with: lazy) && self.hasFixedInputs(code)
        isLazy = try !hasFixedInputs || !ends(global, code)
      }
      answers.known[key] = isLazy
      if isLazy { lazy.insert(global.symbol) }
    }
    return lazy
  }

  /// Whether the code reads and writes nothing that can change: no variable, and no object that is
  /// there before. It then does the same whenever it runs.
  private func hasFixedInputs(_ code: Code) -> Bool {
    let known = Set(module.globals.map(\.symbol))
    guard
      code.used.allSatisfy({
        known.contains($0) || $0.hasPrefix(silEmptyStorage) || $0 == silEmptyArray
      })
    else { return false }
    var held: Set<String> = []
    for global in module.globals where code.used.contains(global.symbol) && isSilVariable(global) {
      guard global.isConstant, let classes = findClasses(in: global.type) else { return false }
      held.formUnion(classes)
    }
    if held.isEmpty { return true }
    // It can keep an object of a constant, and not look into one.
    return code.functions.flatMap(\.blocks).flatMap(\.instructions).allSatisfy { instruction in
      switch instruction.name {
      case "ref_element_addr":
        guard let mark = instruction.text.range(of: "#"),
          let dot = instruction.text.range(of: ".", options: .backwards),
          mark.upperBound < dot.lowerBound
        else { return false }
        return !held.contains(String(instruction.text[mark.upperBound..<dot.lowerBound]))
      case "function_ref":
        let name = module.libraryName(String(instruction.text.prefix { $0 != " " }))
        return !silUsesPointers(name) && name != silNewLock && SilObservation.access(name) == nil
      case "ref_tail_addr", "load_weak", "load_unowned", "objc_method", "open_existential_ref",
        "unmanaged_to_ref", "raw_pointer_to_ref":
        return false
      default: return true
      }
    }
  }

  /// The classes whose objects a value can hold. Nil if it can hold something else that changes, or
  /// something that this can't see.
  private func findClasses(in text: String, within: Set<String> = []) -> Set<String>? {
    let type = canonicalType(String(text.drop { $0 == "$" }))
    if !module.nominals.canHoldObjects(type) || within.contains(type) { return [] }
    func find(_ types: [String]) -> Set<String>? {
      var found: Set<String> = []
      for inside in types {
        guard let classes = findClasses(in: inside, within: within.union([type])) else {
          return nil
        }
        found.formUnion(classes)
      }
      return found
    }
    let wrappers = ["Array<", "Set<", "Dictionary<", "Optional<"]
    if wrappers.contains(where: type.hasPrefix), type.hasSuffix(">") {
      return find(silArguments(type))
    }
    guard let nominal = module.nominals[type], !nominal.isForeign else { return nil }
    if nominal.kind == .object {
      return Set(module.subclasses(type)).union(module.superclasses(type)).union([type])
    }
    return find(nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload))
  }

  /// Runs the code once, if its translation agrees. Its inputs are fixed, so it traps or ends each time as it does here.
  private func ends(_ global: SilGlobal, _ code: Code) throws -> Bool {
    let translator = SilTranslator(module)
    guard let start = starts[global.symbol] else { return false }
    let needed: [SilStart]
    do {
      let used = module.globals.filter { code.used.contains($0.symbol) && isSilVariable($0) }
      needed = try findGlobalStarts(Set(used.map(\.symbol)), in: module, translator)
      for function in needed.map(\.function) + [start] {
        _ = translator.operatorName(function.symbol)
      }
      try translator.translateReachable()
    } catch is SilError { return false }
    guard !translator.usesOrder, translator.unmodeled.isEmpty, !translator.readsCancellation,
      !translator.choosesSystem, !translator.usesWeak, !translator.usesTasks(start.symbol)
    else { return false }
    // The library can call code that the instructions don't show, such as an == of the program. The
    // translation has all of it, and says which variables it addresses.
    let others = module.globals.filter {
      !$0.isConstant && $0.symbol != global.symbol && isSilVariable($0)
    }
    if others.contains(where: {
      translator.addressedGlobals.contains(translator.globalField($0.symbol))
    }) {
      return false
    }
    func call(_ function: SilFunction, _ memory: String, _ heap: String) -> String {
      var values = function.symbol.hasPrefix("@init ") ? [] : ["0"]
      if translator.usesGlobals(function.symbol) { values.append(memory) }
      if translator.usesHeap(function.symbol) { values.append(heap) }
      let name = translator.operatorName(function.symbol)
      return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
    }
    let places = Set([translator.globalField(global.symbol)] + needed.map(\.field))
    let fields = module.globals.compactMap { one -> String? in
      let field = translator.globalField(one.symbol)
      guard places.contains(field) else { return nil }
      return "\(field) |-> \(isSilMutex(one.type) ? translator.initialValue(one.type) : "0")"
    }
    var text = "LET g0 == [\(fields.joined(separator: ", "))]\n  h0 == <<>>\n"
    for (index, one) in needed.enumerated() {
      let (memory, heap) = ("g\(index)", "h\(index)")
      text += "  s\(index) == \(call(one.function, memory, heap))\n"
      let isStatic = one.function.symbol.hasPrefix("@init ")
      let changed =
        isStatic ? "[\(memory) EXCEPT !.\(one.field) = s\(index).r]" : "s\(index).g"
      let usesHeap = !isStatic && translator.usesHeap(one.function.symbol)
      text += "  g\(index + 1) == \(changed)\n"
      text += "  h\(index + 1) == \(usesHeap ? "s\(index).h" : heap)\n"
    }
    let done = call(start, "g\(needed.count)", "h\(needed.count)")
    var source = "---- MODULE Program ----\nEXTENDS \(silLibraryModuleName)\n"
    source += "VARIABLE silNothing\nInit == silNothing = 0\nNext == UNCHANGED silNothing\n"
    source += "SilTrap(message) == Assert(FALSE, message)\nSilStrings == {\"\"}\n"
    source += (translator.declarations + translator.definitions).joined(separator: "\n\n")
    source += "\n\nSilEnds(silChoice) ==\n  \(text)IN \(done).k = \"ret\"\n====\n"
    return holds(source)
  }

  /// Whether an operator of the module is true. False also when it fails.
  private func holds(_ source: String) -> Bool {
    silEngineLock.lock()
    defer {
      _ = resetStringOrder()
      silEngineLock.unlock()
    }
    var options = CheckOptions(
      source: .text(source), config: .text("INIT Init\nNEXT Next\n"))
    options.allowsWideIntegers = true
    options.onPrint = { _ in }
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    do {
      let prepared = try prepareSearch(options, getCheckerConfigStrings(0))
      let call = Expression(kind: .apply, location: searchStart)
      call.operatorName = getRootKey("SilEnds", prepared.environment)
      let one = Expression(kind: .number, location: searchStart)
      one.value = 1
      call.args = [one]
      let answer = try evaluate(
        call, Context(environment: prepared.environment, scope: nil, state: nil, next: nil))
      if case .boolean(true) = answer { return true }
      return false
    } catch {
      return false
    }
  }

  /// The module in which every use of these variables first computes their value, if nothing has yet.
  func mark(_ lazy: Set<String>, in parsed: SilModule) -> SilModule {
    var marked = parsed
    for (index, global) in parsed.globals.enumerated() where lazy.contains(global.symbol) {
      guard let start = starts[global.symbol] else { continue }
      let asks = "@tlaSwiftFirst\(index)"
      let mark = "@tlaSwiftMark\(index)"
      marked.globals[index].mark = mark
      // What a state holds until the value is computed. No code can read it.
      marked.globals[index].initializer = [makeLiteral("$Builtin.Int64, 0", 999_999)]
      var flag = SilGlobal(
        symbol: mark, name: silWithoutArguments(global.name) + "_isComputed", type: "$Int")
      flag.initializer = [
        makeLiteral("$Builtin.Int64, \(SilMark.waiting)", 0),
        SilInstruction(
          results: [999_999], name: "struct", text: "$Int (%0)", isTupleResult: false),
      ]
      flag.isPrivate = true
      flag.isMark = true
      marked.globals.append(flag)
      let ask = SilFunction(
        symbol: asks, name: "the first value of \(global.name)", isPrivate: true, isLibrary: false,
        isGlobalAccessor: false, type: "$@convention(thin) () -> ()")
      ask.lines = askLines(mark, start)
      let refusal =
        isSilMutex(global.type)
        ? silLateMutex : readsUnset(global.symbol, start) ? silUnsetRead : nil
      if let refusal { ask.lines.insert("  %16 = builtin \"\(refusal)\"() : $()", at: 1) }
      marked.functions[asks] = ask
      marked.order.append(asks)
      let readers = accessors.filter { $0.value == global.symbol }.map(\.key)
      if !global.isPrivate, changesOthers(global.symbol, start) {
        for symbol in readers {
          guard let accessor = marked.functions[symbol] else { continue }
          let call: [Substring] = [
            "  %800000 = function_ref \(asks) : $@convention(thin) () -> ()",
            "  %800001 = apply %800000() : $@convention(thin) () -> ()",
          ]
          marked.functions[symbol] = accessor.replacing(
            accessor.lines.flatMap { $0.hasPrefix("bb0") ? [$0] + call : [$0] })
          marked.firstUses.insert(symbol)
        }
      }
      for symbol in parsed.order {
        guard let function = marked.functions[symbol], !function.isGlobalAccessor else { continue }
        let lines = insert(asks, before: readers, in: function.lines)
        if lines.count != function.lines.count {
          marked.functions[symbol] = function.replacing(lines)
        }
      }
    }
    return marked
  }

  /// Whether code reads the variable itself while its value is being computed. Swift doesn't run the
  /// initializer again there, as it does for a use through another variable, and the memory is not set.
  private func readsUnset(_ symbol: String, _ start: SilFunction) -> Bool {
    func reads(_ address: SilInstruction, _ uses: [Int: [SilInstruction]]) -> Bool {
      address.results.flatMap { uses[$0] ?? [] }.contains { use in
        switch use.name {
        case "load", "load_borrow", "switch_enum_addr", "select_enum_addr": return true
        case "copy_addr": return use.operands.last != address.results.first
        case "begin_access", "struct_element_addr", "tuple_element_addr": return reads(use, uses)
        default: return false
        }
      }
    }
    return findReachable([start.symbol], in: module).contains { function in
      if function.isGlobalAccessor { return false }
      let instructions = function.blocks.flatMap(\.instructions)
      let uses = coverage.findUses(instructions)
      return instructions.contains {
        $0.name == "global_addr" && $0.text.prefix { $0 != " " } == symbol && reads($0, uses)
      }
    }
  }

  /// Whether computing the first value writes another variable.
  private func changesOthers(_ symbol: String, _ start: SilFunction) -> Bool {
    let others = Set(module.globals.map(\.symbol)).subtracting([symbol])
    return findReachable([start.symbol], in: module).contains { coverage.writesGlobal(others, $0) }
  }

  private func makeLiteral(_ text: String, _ id: Int) -> SilInstruction {
    SilInstruction(results: [id], name: "integer_literal", text: text, isTupleResult: false)
  }

  private func askLines(_ mark: String, _ start: SilFunction) -> [Substring] {
    """
    bb0:
      %0 = global_addr \(mark) : $*Int
      %1 = begin_access [modify] [dynamic] %0 : $*Int
      %2 = struct_element_addr %1 : $*Int, #Int._value
      %3 = load %2 : $*Builtin.Int64
      %4 = integer_literal $Builtin.Int64, \(SilMark.waiting)
      %5 = integer_literal $Builtin.Int64, \(SilMark.running)
      %6 = integer_literal $Builtin.Int64, \(SilMark.done)
      %7 = builtin "cmp_eq_Int64"(%3, %4) : $Builtin.Int1
      cond_br %7, bb1, bb2

    bb1:
      %8 = struct $Int (%5)
      store %8 to %1 : $*Int
      end_access %1 : $*Int
      %10 = function_ref \(start.symbol) : $@convention(c) (Builtin.RawPointer) -> ()
      %11 = apply %10(%4) : $@convention(c) (Builtin.RawPointer) -> ()
      %12 = begin_access [modify] [dynamic] %0 : $*Int
      %13 = struct $Int (%6)
      store %13 to %12 : $*Int
      end_access %12 : $*Int
      br bb3

    bb2:
      end_access %1 : $*Int
      %14 = builtin "cmp_eq_Int64"(%3, %5) : $Builtin.Int1
      cond_fail %14 : $Builtin.Int1, "the first value of a variable needs itself"
      br bb3

    bb3:
      %15 = tuple ()
      return %15 : $()
    """.split(separator: "\n", omittingEmptySubsequences: false)
  }

  /// Puts a call of `asks` in front of each call of the accessors.
  private func insert(_ asks: String, before accessors: [String], in lines: [Substring])
    -> [Substring]
  {
    var references: [Substring] = []
    for line in lines {
      guard let end = line.range(of: " = function_ref ") else { continue }
      if accessors.contains(String(line[end.upperBound...].prefix { $0 != " " })) {
        references.append(line[..<end.lowerBound].drop { $0 == " " })
      }
    }
    guard !references.isEmpty else { return lines }
    var made: [Substring] = []
    for line in lines {
      if references.contains(where: { line.contains(" = apply \($0)(") }) {
        let id = 800_000 + made.count * 2
        made.append("  %\(id) = function_ref \(asks) : $@convention(thin) () -> ()")
        made.append("  %\(id + 1) = apply %\(id)() : $@convention(thin) () -> ()")
      }
      made.append(line)
    }
    return made
  }
}

/// The builtins in front of a first value that the translator refuses.
let silUnsetRead = "tlaSwiftUnsetRead"
let silLateMutex = "tlaSwiftLateMutex"

/// How far Swift is with a first value.
enum SilMark {
  static let waiting = 0
  static let running = 1
  static let done = 2
}
