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
    /// The variables that it uses. Its own is one of them only if code asks for that value.
    var used: Set<String> = []
    /// Whether everything in it is known to be harmless.
    var isHarmless = true
    /// Whether it makes an object or other storage, which its value can then lead to.
    var makesStorage = false
  }

  /// Reads the code. It has no parameters, and the harmless instructions get a reference or an
  /// address only from storage that they make, so it can't touch anything that was there before.
  private func read(_ global: SilGlobal) -> Code {
    starts[global.symbol].map { read($0, for: global.symbol) } ?? Code()
  }

  private func read(_ start: SilFunction, for own: String?) -> Code {
    var code = Code()
    var seen: Set<String> = []
    var pending = [start]
    while let function = pending.popLast() {
      guard seen.insert(function.symbol).inserted else { continue }
      var made: [Int: SilInstruction] = [:]
      for block in function.blocks {
        for instruction in block.instructions {
          for id in instruction.results { made[id] = instruction }
        }
      }
      let parameters = Set(function.blocks.first?.parameters.map(\.id) ?? [])
      for instruction in function.blocks.flatMap(\.instructions) {
        let symbol = String(instruction.text.prefix { $0 != " " })
        if silStorageMakers.contains(instruction.name) { code.makesStorage = true }
        switch instruction.name {
        case "global_addr":
          if symbol != own || function !== start { code.used.insert(symbol) }
        case "keypath":
          // Whoever uses it runs the accessors that it names.
          let named = instruction.text.split { " ,()".contains($0) }.filter { $0.hasPrefix("@$s") }
          for symbol in named {
            guard let target = module.functions[String(symbol)], accessors[String(symbol)] == nil
            else {
              code.isHarmless = false
              continue
            }
            pending.append(target)
          }
        case "function_ref":
          if let other = accessors[symbol] {
            code.used.insert(other)
          } else if let makesStorage = makesStorage(symbol) {
            code.makesStorage = code.makesStorage || makesStorage
          } else if !module.isDescribed(symbol), let target = module.functions[symbol] {
            pending.append(target)
          } else {
            code.isHarmless = false
          }
        case "builtin":
          let name = silBetween(instruction.text, "\"", "\"") ?? ""
          // The place of a text is the same in each run, and the place of an object isn't.
          let isPlaceOfText =
            name == "ptrtoint_Word"
            && instruction.operands.allSatisfy { made[$0]?.name == "string_literal" }
          if !isHarmlessBuiltin(name), !isPlaceOfText { code.isHarmless = false }
          // A Mutex keeps its value in place.
          if name.hasPrefix("addressOfRawLayout") { code.makesStorage = true }
        case "apply", "try_apply", "begin_apply":
          if !isKnownCallee(instruction.operands.first, made, parameters) {
            code.isHarmless = false
          }
        default:
          if !silHarmless.contains(instruction.name) { code.isHarmless = false }
        }
      }
    }
    return code
  }

  /// Nil unless calls of a library function depend on nothing but their arguments. They can change
  /// those, or make storage.
  private func makesStorage(_ symbol: String) -> Bool? {
    let name = module.libraryName(symbol)
    // Nothing observes an object that is new.
    if name == silNewLock || SilObservation.isDescribed(name) { return true }
    if name.hasPrefix("@$ss17_assertionFailure") { return false }
    if silLibrary[name] != nil || silFloatLibrary[name] != nil || silFoundationLibrary[name] != nil
      || silNewArrays.contains(name) || silArrayAccessors.contains(name)
      || silDictionaryAccessors[name] != nil || silPureCalls[name] != nil
      || silClosureLoop(name) != nil || name == silSorted
    {
      return false
    }
    let types = module.copies[symbol]?.types ?? []
    let effect = silEffect(
      name, type: types.first ?? "", source: types.dropFirst().first ?? "")
    return effect.map { $0.heap != nil }
  }

  /// Whether a call runs code whose reference was read here, or that a caller that was read passes.
  private func isKnownCallee(
    _ id: Int?, _ made: [Int: SilInstruction], _ parameters: Set<Int>
  ) -> Bool {
    guard var id else { return false }
    for _ in 0..<20 {
      if parameters.contains(id) { return true }
      guard let instruction = made[id] else { return false }
      switch instruction.name {
      case "function_ref": return true
      case "partial_apply", "thin_to_thick_function", "convert_function", "copy_value",
        "convert_escape_to_noescape", "begin_borrow", "move_value", "mark_dependence":
        guard let source = instruction.operands.first else { return false }
        id = source
      default: return false
      }
    }
    return false
  }

  /// The variables whose first value depends on when it is computed, changes something or can trap.
  /// What can't be decided is one of them.
  ///
  /// With `isLimited`, a variable that the given files don't reach is one too, without a look at it.
  func find(_ answers: Answers, isLimited: Bool = false) throws -> Set<String> {
    let reached = isLimited ? findUsed() : Set(globals.map(\.symbol))
    var lazy = Set(globals.map(\.symbol)).subtracting(reached)
    let globals = globals.filter { reached.contains($0.symbol) }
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
    let codes = Dictionary(order.map { ($0.global.symbol, $0.code) }) { first, _ in first }
    // A variable comes after those that its value uses.
    for (global, code) in order where !lazy.contains(global.symbol) {
      let reached = findReachable([starts[global.symbol]?.symbol ?? ""], in: module)
      let key = global.symbol + reached.flatMap(\.lines).joined(separator: "\n")
      let isLazy: Bool
      if let known = answers.known[key] {
        isLazy = known
      } else {
        isLazy =
          try !hasFixedInputs(code, codes, lazy) || !ends(starts[global.symbol], code, for: global)
      }
      answers.known[key] = isLazy
      if isLazy { lazy.insert(global.symbol) }
    }
    return lazy
  }

  /// The variables that the functions of the given files use, themselves or through others.
  private func findUsed() -> Set<String> {
    var used: Set<String> = []
    var seen: Set<String> = []
    var pending = module.order.filter { symbol in
      module.functions[symbol].map { $0.isForwarding || isGiven($0, in: module) } == true
    }
    let words = module.givenWords ?? []
    let declared = globals.filter { words.contains(SilTranslator.identifier($0.name)[...]) }
    let given = Set(declared.map(\.symbol))
    pending += accessors.filter { given.contains($0.value) }.map(\.key)
    while let symbol = pending.popLast() {
      guard seen.insert(symbol).inserted, let function = module.functions[symbol] else { continue }
      if let global = accessors[symbol], used.insert(global).inserted, let start = starts[global] {
        pending.append(start.symbol)
      }
      pending += module.references(function)
    }
    return used
  }

  /// Whether the code only does what is known to be harmless, with constants that can't lead to an
  /// object. It then does the same whenever it runs.
  private func hasFixedInputs(
    _ code: Code, _ codes: [String: Code], _ lazy: Set<String>
  ) -> Bool {
    code.isHarmless
      && code.used.allSatisfy { symbol in
        if symbol == silEmptyArray || symbol.hasPrefix(silEmptyStorage) { return true }
        guard let other = module.globals.first(where: { $0.symbol == symbol }), other.isConstant,
          !lazy.contains(symbol)
        else { return false }
        if let own = codes[symbol] { return !own.makesStorage }
        return !other.initializer.isEmpty
          && other.initializer.allSatisfy { silLiteralParts.contains($0.name) }
      }
  }

  /// Whether the function, which takes nothing, only works with known values, and ends. False also when
  /// that can't be decided.
  func alwaysEnds(_ function: SilFunction) throws -> Bool {
    guard let start = module.functions[function.symbol], silParameters(start).isEmpty else {
      return false
    }
    let code = read(start, for: nil)
    return try hasFixedInputs(code, [:], []) && ends(start, code, for: nil)
  }

  /// Runs the code once, if its translation agrees. Its inputs are fixed, so it traps or ends each time as it does here.
  private func ends(_ start: SilFunction?, _ code: Code, for own: SilGlobal?) throws -> Bool {
    let translator = SilTranslator(module)
    guard let start else { return false }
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
    // Nobody waits for the value of a function, so one that can go on for ever isn't worth a run.
    guard own != nil || !hasCycle(translator.definitions) else { return false }
    // The library can call code that the instructions don't show, such as an == of the program. The
    // translation has all of it, and says which variables it addresses.
    let known = Set(
      module.globals.filter { code.used.contains($0.symbol) || $0.symbol == own?.symbol }
        .map { translator.globalField($0.symbol) } + needed.map(\.field))
    guard translator.addressedGlobals.isSubset(of: known) else { return false }
    func call(_ function: SilFunction, _ memory: String, _ heap: String) -> String {
      var values =
        function.symbol.hasPrefix("@init ") ? [] : silParameters(function).map { _ in "0" }
      if translator.usesGlobals(function.symbol) { values.append(memory) }
      if translator.usesHeap(function.symbol) { values.append(heap) }
      let name = translator.operatorName(function.symbol)
      return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
    }
    let places = Set(
      [own].compactMap { $0.map { translator.globalField($0.symbol) } } + needed.map(\.field))
    let fields = module.globals.compactMap { one -> String? in
      let field = translator.globalField(one.symbol)
      guard places.contains(field) else { return nil }
      return "\(field) |-> \(isSilMutex(one.type) ? translator.initialValue(one.type) : "0")"
    }
    let memory = fields.isEmpty ? "<<>>" : "[\(fields.joined(separator: ", "))]"
    var text = "LET g0 == \(memory)\n  h0 == <<>>\n"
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
  func mark(_ lazy: Set<String>, in parsed: SilModule, isLimited: Bool = false) -> SilModule {
    var marked = parsed
    let reached = isLimited ? findUsed() : Set(globals.map(\.symbol))
    var readers: [String: [String]] = [:]
    for (accessor, global) in accessors { readers[global, default: []].append(accessor) }
    // What asks for the value of the variable that each accessor returns.
    var asked: [Substring: String] = [:]
    for (index, global) in parsed.globals.enumerated() where lazy.contains(global.symbol) {
      guard let start = starts[global.symbol] else { continue }
      let asks = "@tlaSwiftFirst\(index)"
      let mark = "@tlaSwiftMark\(index)"
      marked.globals[index].mark = mark
      marked.globals[index].isReached = reached.contains(global.symbol)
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
      let readers = readers[global.symbol] ?? []
      for accessor in readers { asked[accessor[...]] = asks }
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
    }
    guard !asked.isEmpty else { return marked }
    for symbol in parsed.order {
      guard let function = marked.functions[symbol], !function.isGlobalAccessor else { continue }
      let lines = insert(asked, in: function.lines)
      if lines.count != function.lines.count {
        marked.functions[symbol] = function.replacing(lines)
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

  /// Puts a call of what asks for the value in front of each call of an accessor.
  private func insert(_ asked: [Substring: String], in lines: [Substring]) -> [Substring] {
    var references: [Substring: String] = [:]
    for line in lines {
      guard let end = line.range(of: " = function_ref "),
        let asks = asked[line[end.upperBound...].prefix { $0 != " " }]
      else { continue }
      references[line[..<end.lowerBound].drop { $0 == " " }] = asks
    }
    guard !references.isEmpty else { return lines }
    var made: [Substring] = []
    for line in lines {
      if let call = line.range(of: " = apply "),
        let asks = references[line[call.upperBound...].prefix { $0 != "(" }]
      {
        let id = 800_000 + made.count * 2
        made.append("  %\(id) = function_ref \(asks) : $@convention(thin) () -> ()")
        made.append("  %\(id + 1) = apply %\(id)() : $@convention(thin) () -> ()")
      }
      made.append(line)
    }
    return made
  }
}

/// Instructions that make storage of their own.
private let silStorageMakers: Set<String> = ["alloc_ref", "alloc_ref_dynamic", "alloc_box"]

/// Instructions that only use their operands. Each that reads or writes needs an address, and none
/// of them gives one for a place that other code can know. One that isn't here counts as harmful.
private let silHarmless: Set<String> = [
  // Values.
  "integer_literal", "float_literal", "string_literal", "struct", "tuple", "enum",
  "struct_extract", "tuple_extract", "destructure_struct", "destructure_tuple",
  "unchecked_enum_data", "select_enum", "metatype", "value_metatype", "value_to_bridge_object",
  "ref_to_unmanaged",
  // Storage of this code, and the places in it.
  "alloc_ref", "alloc_box", "alloc_stack", "alloc_global", "project_box", "ref_element_addr",
  "ref_tail_addr", "struct_element_addr", "tuple_element_addr", "index_addr",
  "init_enum_data_addr", "unchecked_take_enum_data_addr", "unchecked_inplace_enum_data_addr",
  "inject_enum_addr",
  "address_to_pointer", "pointer_to_address", "load", "store", "copy_addr", "destroy_addr",
  "begin_access", "end_access", "store_weak", "init_existential_addr",
  // The same value or object, as another type or with another owner.
  "upcast", "unchecked_ref_cast", "unchecked_addr_cast", "unchecked_trivial_bit_cast",
  "convert_function",
  "convert_escape_to_noescape", "thin_to_thick_function", "partial_apply", "mark_dependence",
  "begin_borrow", "end_borrow", "copy_value", "destroy_value", "move_value", "end_init_let_ref",
  "strong_retain", "strong_release", "retain_value", "release_value", "fix_lifetime",
  "debug_value", "begin_cow_mutation", "end_cow_mutation", "set_deallocating", "dealloc_ref",
  "dealloc_box", "dealloc_stack", "end_apply", "abort_apply",
  // Where to go on.
  "br", "cond_br", "switch_enum", "switch_enum_addr", "return", "throw", "unreachable",
  "cond_fail",
]

/// What the compiler writes for a constant that it computed itself.
private let silLiteralParts: Set<String> = [
  "integer_literal", "float_literal", "string_literal", "struct", "tuple", "enum",
]

/// Whether a builtin computes its result from its operands, or prepares memory that it is given.
private func isHarmlessBuiltin(_ name: String) -> Bool {
  let kinds = [
    "sadd_with_overflow_", "ssub_with_overflow_", "smul_with_overflow_", "uadd_with_overflow_",
    "usub_with_overflow_", "umul_with_overflow_", "cmp_", "fcmp_", "s_to_s_", "s_to_u_",
    "u_to_u_", "u_to_s_", "add_", "sub_", "mul_", "sdiv_", "udiv_", "srem_", "urem_", "and_",
    "or_", "xor_", "shl_", "ashr_", "lshr_", "trunc_", "zext_", "sext_", "zextOrBitCast_",
    "truncOrBitCast_", "sitofp_", "uitofp_", "fptosi_", "fptoui_", "fptrunc_", "fpext_", "fadd_",
    "fsub_", "fmul_", "fdiv_", "frem_", "fneg_", "bitcast_", "int_",
  ]
  let others: Set<String> = [
    "assumeTrue", "assumeNonNegative", "willThrow", "onFastPath", "sizeof", "strideof",
    "zeroInitializer", "prepareInitialization", "addressOfRawLayout",
    "initializeDefaultActor",
  ]
  let plain = name.prefix { $0 != "<" }
  return kinds.contains(where: name.hasPrefix) || others.contains(String(plain))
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
