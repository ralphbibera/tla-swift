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

  /// The other variables that the first value of a global reaches.
  private func needs(_ global: SilGlobal) -> [SilGlobal] {
    guard let start = starts[global.symbol] else { return [] }
    let used = globalSymbols(findReachable([start.symbol], in: module))
    return module.globals.filter {
      used.contains($0.symbol) && $0.symbol != global.symbol && isSilVariable($0)
    }
  }

  /// The variables whose first value depends on when it is computed, changes something or can trap.
  /// What can't be decided is one of them.
  func find(_ answers: Answers) throws -> Set<String> {
    var lazy: Set<String> = []
    var order: [SilGlobal] = []
    var open: Set<String> = []
    func visit(_ global: SilGlobal) {
      guard !order.contains(where: { $0.symbol == global.symbol }) else { return }
      guard open.insert(global.symbol).inserted else {
        lazy.insert(global.symbol)
        return
      }
      let needed = needs(global)
      for other in needed where starts[other.symbol] != nil && other.initializer.isEmpty {
        visit(other)
      }
      if needed.contains(where: { lazy.contains($0.symbol) }) { lazy.insert(global.symbol) }
      order.append(global)
    }
    for global in globals { visit(global) }
    for global in globals {
      if let start = starts[global.symbol], readsUnset(global.symbol, start) {
        lazy.insert(global.symbol)
      }
    }
    var unknown: [(global: SilGlobal, key: String)] = []
    for global in order where !lazy.contains(global.symbol) {
      let reached = findReachable([starts[global.symbol]?.symbol ?? ""], in: module)
      let key = global.symbol + reached.flatMap(\.lines).joined(separator: "\n")
      if let isLazy = answers.known[key] {
        if isLazy { lazy.insert(global.symbol) }
      } else {
        unknown.append((global, key))
      }
    }
    for (global, key) in unknown {
      // A variable that needs one with a mark has to ask for it, which changes the state.
      let isLazy =
        try needs(global).contains { lazy.contains($0.symbol) } || !isIndependent(global)
      answers.known[key] = isLazy
      if isLazy { lazy.insert(global.symbol) }
    }
    return lazy
  }

  /// Runs the code for the first value with an unusable value in each variable and object that it can
  /// reach: two texts and two numbers in turn. Nothing that it reads can change if it finishes with
  /// the same value each time, and it leaves everything else as it was.
  private func isIndependent(_ global: SilGlobal) throws -> Bool {
    let translator = SilTranslator(module)
    guard let start = starts[global.symbol] else { return true }
    let needed = needs(global)
    // What a Mutex holds can change, also in a constant.
    if needed.contains(where: { holdsMutex($0.type) }) { return false }
    let constants: [SilStart]
    do {
      constants = try findGlobalStarts(
        Set(needed.filter(\.isConstant).map(\.symbol)), in: module, translator)
      for function in constants.map(\.function) + [start] {
        _ = translator.operatorName(function.symbol)
      }
      try translator.translateReachable()
    } catch is SilError { return false }
    guard !translator.usesOrder, translator.unmodeled.isEmpty else { return false }
    func check(_ unusable: String) -> String {
      func empty(_ type: String) -> String {
        isSilMutex(type) ? translator.initialValue(type) : "0"
      }
      func call(_ function: SilFunction, _ memory: String, _ heap: String) -> String {
        var values = function.symbol.hasPrefix("@init ") ? [] : ["0"]
        if translator.usesGlobals(function.symbol) { values.append(memory) }
        if translator.usesHeap(function.symbol) { values.append(heap) }
        let name = translator.operatorName(function.symbol)
        return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
      }
      let fields = ([global] + needed).map { one in
        // Its own place is empty before, as it is for the constants.
        let isEmpty = one.isConstant || one.symbol == global.symbol
        return
          "\(translator.globalField(one.symbol)) |-> \(isEmpty ? empty(one.type) : unusable)"
      }
      var text = "LET g0 == [\(fields.joined(separator: ", "))]\n  h0 == <<>>\n"
      for (index, one) in constants.enumerated() {
        let (memory, heap) = ("g\(index)", "h\(index)")
        text += "  s\(index) == \(call(one.function, memory, heap))\n"
        let isStatic = one.function.symbol.hasPrefix("@init ")
        text +=
          "  g\(index + 1) == "
          + (isStatic ? "[\(memory) EXCEPT !.\(one.field) = s\(index).r]" : "s\(index).g") + "\n"
        text +=
          "  h\(index + 1) == "
          + (!isStatic && translator.usesHeap(one.function.symbol) ? "s\(index).h" : heap) + "\n"
      }
      let heap = "h\(constants.count)"
      // A constant can reach a variable without reading it, and then that has a value here.
      let hidden = needed.filter { !$0.isConstant }.map {
        ", !.\(translator.globalField($0.symbol)) = \(unusable)"
      }
      let memory = "before"
      text +=
        "  before == [g\(constants.count) EXCEPT !.\(translator.globalField(global.symbol)) = "
      text += "\(empty(global.type))\(hidden.joined())]\n"
      let field = translator.globalField(global.symbol)
      text += "  objects == [silId \\in DOMAIN \(heap) |-> \(unusable)]\n"
      text += "  done == \(call(start, memory, "objects"))\n"
      let usesHeap = translator.usesHeap(start.symbol)
      text += "  made == \(usesHeap ? "done.h" : "objects")\n"
      text +=
        "IN IF done.k = \"ret\" /\\ [done.g EXCEPT !.\(field) = \(memory).\(field)] = \(memory)"
      text += " /\\ Len(made) >= Len(objects) /\\ SubSeq(made, 1, Len(objects)) = objects\n"
      text += "  THEN <<done.g.\(field), SubSeq(made, Len(objects) + 1, Len(made))>>"
      text += " ELSE Assert(FALSE, \"changes the state\")"
      return text
    }
    var source = "---- MODULE Program ----\nEXTENDS \(silLibraryModuleName)\n"
    source += "VARIABLE silNothing\nInit == silNothing = 0\nNext == UNCHANGED silNothing\n"
    source += "SilTrap(message) == Assert(FALSE, message)\nSilStrings == {\"\"}\n"
    source += (translator.declarations + translator.definitions).joined(separator: "\n\n")
    // A kind of value that one of them could pass for, such as the length of a text, is no number.
    let unusable = ["\"silUnusable\"", "\"silUseless\"", "-7001", "-7002"]
    for (index, value) in unusable.enumerated() {
      source += "\n\nSilFirst\(index)(silChoice) ==\n  \(check(value))"
    }
    source += "\n\nSilIsSame(silChoice) ==\n  /\\ "
    source += (1..<unusable.count).map { "SilFirst0(silChoice) = SilFirst\($0)(silChoice)" }
      .joined(separator: "\n  /\\ ")
    source += "\n====\n"
    return holds(source)
  }

  private func holdsMutex(_ type: String, _ depth: Int = 0) -> Bool {
    let name = String(type.drop { $0 == "$" })
    if isSilMutex(name) || depth > 8 { return true }
    return (module.nominals[name]?.fields ?? []).contains { holdsMutex($0.type, depth + 1) }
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
      call.operatorName = getRootKey("SilIsSame", prepared.environment)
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
