import Foundation

/// Translates SIL functions to TLA+ operators. Each basic block is one operator, so loops are
/// recursion. Memory a function changes is passed in and returned.
/// The storage that every empty array shares.
let silEmptyArray = "@_swiftEmptyArrayStorage"
/// How the names of the storage of empty arrays, sets and dictionaries start.
let silEmptyStorage = "@_swiftEmpty"
let silNewLock = "@$sSo6NSLockCABycfC"
private let silLockTake = "@NSLock.lock"
private let silLockLeave = "@NSLock.unlock"

/// The operation that a method of an NSLock does. `withLock` calls it through NSLocking.
private func silLockCall(_ text: String) -> String? {
  for (method, call) in [("lock", silLockTake), ("unlock", silLockLeave)] {
    let isForeign = ["#NSLock.", "#NSLocking."].contains { text.contains("\($0)\(method)!foreign") }
    let isOwn =
      text.contains("#NSLock.\(method) :") && text.contains(": (NSLock) -> () -> (),")
    if isForeign || isOwn { return call }
  }
  return nil
}

let silNewArrays: Set<String> = [
  "@$ss27_allocateUninitializedArrayySayxG_BptBwlF",
  "@$sSa22_allocateUninitializedySayxG_SpyxGtSiFZ",
]

/// Library functions that only make a collection of what they are given. They fill it through a pointer.
let silNewCollections = silNewArrays.union([
  "@$sSD17dictionaryLiteralSDyxq_Gx_q_td_tcfC", "@$sSh12arrayLiteralShyxGxd_tcfC",
  "@$sSa9repeating5countSayxGx_SitcfC",
])

/// The name that the description of a library function goes by. A program for older systems calls
/// newer functions through a thunk that ends in "Twb", and ContiguousArray works as Array does.
func canonicalSymbol(_ symbol: String) -> String {
  // Outside Apple's systems NSLock is a Swift class.
  if symbol == "@$s10Foundation6NSLockCACycfC" { return silNewLock }
  let name = symbol.hasSuffix("Twb") ? String(symbol.dropLast(3)) : symbol
  let contiguous = "@$ss15ContiguousArrayV"
  switch name {
  case contiguous + "AByxGycfC": return "@$sS2ayxGycfC"
  case contiguous + "yAByxGqd__c7ElementQyd__RszSTRd__lufC":
    return "@$sSaySayxGqd__c7ElementQyd__RszSTRd__lufC"
  case contiguous + "ys0B5SliceVyxGSnySiGcig", contiguous + "ys0B5SliceVyxGSnySiGcis": return name
  case contiguous + "sSQRzlE2eeoiySbAByxG_ADtFZ": return "@$sSasSQRzlE2eeoiySbSayxG_ABtFZ"
  case contiguous + "9repeating5countAByxGx_SitcfC": return "@$sSa9repeating5countSayxGx_SitcfC"
  case contiguous + "12arrayLiteralAByxGxd_tcfC": return "@$sSa12arrayLiteralSayxGxd_tcfC"
  default: return name.hasPrefix(contiguous) ? "@$sSa" + name.dropFirst(contiguous.count) : name
  }
}

/// The parser reads numbers as Doubles, which are exact up to 2^53.
func silInteger(_ value: Int) -> String {
  if value.magnitude <= 1 << 53 { return value < 0 ? "(\(value))" : "\(value)" }
  return "((\(value >> 32)) * 4294967296 + \(value & 0xffff_ffff))"
}

/// How Comparable makes its other operators from <: whether it swaps the values and negates the answer.
private let silDerivedOrder: [String: (operation: String, isSwapped: Bool, isNegated: Bool)] = [
  "@$sSLsE1goiySbx_xtFZ": ("<", true, false),
  "@$sSLsE2leoiySbx_xtFZ": ("<", true, true),
  "@$sSLsE2geoiySbx_xtFZ": ("<", false, true),
]

private let silUnwindMark = "!unwind"
let silArrayAccessors: Set<String> = ["@$sSayxSiciM", "@$sSayxSicir"]

/// The accessors of a dictionary's entries, and whether they lend an Optional.
let silDictionaryAccessors = [
  "@$sSDyq_SgxciM": true, "@$sSD_7defaultq_x_q_yXKtciM": false,
]

/// Whether calls to a library function never use its body.
func isSilDescribed(_ symbol: String) -> Bool {
  return isSilConcurrency(symbol) || symbol == silNewLock || silNewArrays.contains(symbol)
    || silArrayAccessors.contains(symbol)
    || silLibrary[symbol] != nil
    || silFloatLibrary[symbol] != nil
    || silFoundationLibrary[symbol] != nil || SilObservation.isDescribed(symbol)
    || silDictionaryAccessors[symbol] != nil || silPureCalls[symbol] != nil
    || silOrderRefusal(symbol) != nil || silOrderedIterators[symbol] != nil
    || symbol == silSorted || silEffect(symbol, type: "") != nil || silPointerCall(symbol) != nil
}

private let silPressureRefusal = "\"\(silRefusalStart) model a handler for memory pressure\""

final class SilTranslator {
  private enum Step {
    case field(String)
    case element(Int)
    case payload
    case index(String)
    /// The memory that a pointer points to: an object of the heap, and a place in it.
    case pointer(String)
    /// The bits of the String.Index at the place.
    case indexBits

    /// The path as it follows a value or stands after `EXCEPT !`.
    var path: String {
      switch self {
      case .field(let name): return ".\(name)"
      case .element(let index): return "[\(index + 1)]"
      case .payload: return ".v"
      case .index(let name): return "[\(name)]"
      case .pointer(let name): return "[\(name).o][\(name).i + 1]"
      case .indexBits: return ""
      }
    }

    /// Whether it is a field that a struct of the library has in Swift, but may not have here.
    var isLibraryField: Bool {
      if case .field(let name) = self { return silLibraryFields.contains(name) }
      return false
    }

    var variable: String? {
      switch self {
      case .index(let name), .pointer(let name): return name.hasPrefix("v") ? name : nil
      default: return nil
      }
    }
  }

  private enum KeyPathPart {
    case field(String)
    case element(Int)
    /// A stored property of an object.
    case object(String)
    case getter(String)
    /// `?` in a key path. The value is nil when the optional is.
    case chain
    /// `!` in a key path.
    case force
    /// Makes an optional of the value at the end of a path with `?`.
    case wrap
  }

  private struct Place {
    var root: String
    var steps: [Step] = []
    func adding(_ step: Step) -> Place { Place(root: root, steps: steps + [step]) }
    var isIndexBits: Bool {
      if case .indexBits = steps.last { return true }
      return false
    }
  }

  private struct Accessor {
    let name: String
    /// What the accessor returned when it lent the value.
    let answer: String
    /// Where the caller sees the lent value.
    let lent: String?
    let writes: [(place: Place, field: String)]
    let usesGlobals: Bool
    let usesHeap: Bool
  }

  private struct Entry {
    let dictionary: Place
    let key: String
    /// Where the caller sees the value, which is an Optional unless the access has a default.
    let slot: Place
    let isOptional: Bool
  }

  private enum Symbol {
    case value(String)
    case task(String)
    case constant(String)
    case wide(isNegative: Bool)
    /// The bits of a Double or Float, which a NaN has only in part.
    case floatBits(String, size: Int)
    case floatHighBits(String, size: Int)
    /// The bits of a String.Index, of which only the order is known.
    case indexBits(String)
    case address(Place)
    case box(Place)
    case function(String)
    case witness(String, [SilTarget])
    indirect case closure(String, [Symbol])
    /// A key path with a computed property. One with stored properties only is a constant.
    case keyPath([KeyPathPart])
    /// An accessor that lends a value and goes on when the caller is done with it.
    case accessor(Accessor)
    case nothing
    /// An entry of a dictionary that is changed in place.
    case entry(Entry)
    /// A `@Published` property that is changed in place, which Combine does on a copy.
    case copy(Place, of: Place)
    /// The size of a type in memory, known only as what a difference of addresses is divided by.
    case stride
    /// Where a pointer points as a number, which changes in every run.
    case pointerBits(String)
    /// A new array and the pointer to its elements.
    case newArray(String)
    /// Has no translation, which matters only if something uses it.
    case unsupported(String)

    var isClosure: Bool {
      switch self {
      case .function, .closure: return true
      default: return false
      }
    }
  }

  /// A function is translated once for each set of closures, key paths and concrete types it is called with.
  private struct Version {
    indirect enum Capture {
      case address, box, value
      case keyPath([KeyPathPart])
      case closure(Closure)
    }
    struct Closure {
      let target: String
      let captured: [Capture]

      /// This closure and those that it captured.
      var all: [Closure] {
        [self]
          + captured.flatMap { capture -> [Closure] in
            if case .closure(let inside) = capture { return inside.all }
            return []
          }
      }
    }
    var closures: [Int: Closure] = [:]
    var keyPaths: [Int: [KeyPathPart]] = [:]
    var types: [String: String] = [:]

    var key: String {
      closures.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.target)\($0.value.captured)" }
        .joined(separator: ";") + "|"
        + keyPaths.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        + "|"
        + types.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
    }

    /// The steps of the key paths given to this version.
    private var steps: [KeyPathPart] {
      let captured = closures.sorted { $0.key < $1.key }.flatMap(\.value.all).flatMap(\.captured)
        .compactMap {
          capture -> [KeyPathPart]? in
          if case .keyPath(let parts) = capture { return parts }
          return nil
        }
      return Array((captured + keyPaths.sorted { $0.key < $1.key }.map(\.value)).joined())
    }

    /// The functions that they call.
    var getters: [String] {
      steps.compactMap { if case .getter(let symbol) = $0 { symbol } else { nil } }
    }

    var readsObjects: Bool {
      steps.contains { if case .object = $0 { true } else { false } }
    }
  }

  var scheduler = SilAsync()
  var rules: Set<String> = []
  let module: SilModule
  private(set) var usesLocks = false
  private(set) var triesLocks = false
  /// The fields of the global variables that the translated code reads or writes.
  fileprivate(set) var addressedGlobals: Set<String> = []
  private(set) var usesWeak = false
  private(set) var asksWhetherShared = false
  private(set) var sleeps = false
  private(set) var readsCancellation = false
  private(set) var usesUnmanaged = false
  private(set) var choosesSystem = false
  /// Whether the search tries the orders of a set or dictionary.
  let allowsOrder: Bool
  private(set) var usesOrder = false
  /// Whether code that can't be translated stops the search only when a call reaches it.
  let isDeferring: Bool
  /// A function that is left out when it can't even start.
  private let probed: String?
  fileprivate(set) var didDefer = false
  private(set) var skipsMemoryPressure = false
  private(set) var definitions: [String] = []
  private(set) var declarations: [String] = []
  var symmetricCases: [String: String] = [:]
  private(set) var literals: Set<String> = []
  private var names: [String: String] = [:]
  private var queue: [(symbol: String, version: Version, isConditional: Bool)] = []
  private var isConditional = false
  private var touchesGlobals: Set<String> = []
  private var touchesHeap: Set<String> = []
  /// Functions with a precondition that is checked before they change anything.
  fileprivate(set) var guarded: Set<String> = []
  /// Code that some call may reach, and that then stops the check.
  fileprivate(set) var unmodeled: [String] = []
  /// What the rule file says about the start of each turn of the loops of a function.
  var loopTests: [String: [(head: String, invariant: SilFunction)]] = [:]
  fileprivate(set) var testedLoops: Set<String> = []
  /// What each function that only passes a call on calls.
  fileprivate var forwards: [String: String] = [:]

  func isGuarded(_ symbol: String) -> Bool {
    guarded.contains(symbol) || forwards[symbol].map(guarded.contains) == true
  }

  private let prefix: String

  init(
    _ module: SilModule, prefix: String = "", allowsOrder: Bool = false, isDeferring: Bool = false,
    probed: String? = nil
  ) {
    self.prefix = prefix
    self.isDeferring = isDeferring
    self.probed = probed
    self.allowsOrder = allowsOrder
    self.module = module
  }

  /// What a library function does, for the text that the program has.
  fileprivate func effect(_ symbol: String, type: String, source: String) -> SilEffect? {
    module.textMode == .units
      ? silEffect(symbol, type: type, source: source)
      : silUnicodeEffect(symbol, type: type, source: source)
  }

  /// The collection of the library for which a function only makes the IndexingIterator. Its body
  /// does that in place, with the fields that the iterator has in Swift.
  fileprivate func iteratedCollection(_ function: SilFunction, _ types: [String]) -> String? {
    guard let given = resultTypes(function).first else { return nil }
    let result = given.replacing(#/^@\w+ /#, with: "")
    guard result.hasPrefix("IndexingIterator<") else { return nil }
    let names = Dictionary(
      zip(SilTranslator.genericNames(function.type), types), uniquingKeysWith: { one, _ in one })
    guard let type = silArguments(silReplaceNames(result, names)).first else { return nil }
    let owner = silWithoutArguments(type)
    return function.name.hasSuffix("Collection<>.makeIterator()")
      || ["", "<> "].contains {
        function.name.contains(" for Sequence.makeIterator() in conformance \($0)\(owner)")
      }
      ? type : nil
  }

  /// `entry` is the function whose first block this is about, if it is one.
  fileprivate func canDefer(_ entry: String?) -> Bool {
    isDeferring && (entry == nil || entry != probed)
  }

  // MARK: Memory

  private lazy var globalFields: [String: String] = {
    var fields: [String: String] = [:]
    var used: Set<String> = []
    for global in module.globals {
      let name = Self.identifier(global.name.components(separatedBy: " in ")[0])
      var field = name
      var count = 1
      while !used.insert(field).inserted {
        count += 1
        field = "\(name)_\(count)"
      }
      fields[global.symbol] = field
    }
    return fields
  }()

  private var isMemoryKnown: Set<String> = []

  private func findMemoryUse(_ root: String) {
    guard !isMemoryKnown.contains(root) else { return }
    var reached: Set<String> = []
    var pending = [root]
    var callees: [String: [String]] = [:]
    while let symbol = pending.popLast() {
      let library = module.libraryName(symbol)
      if silUsesPointers(library) || library == silNewLock
        || SilObservation.access(library) != nil
      {
        touchesHeap.insert(symbol)
      }
      guard reached.insert(symbol).inserted, !module.isDescribed(symbol),
        let function = module.functions[symbol]
      else { continue }
      callees[symbol] = module.references(function)
      pending += callees[symbol] ?? []
      for instruction in function.blocks.flatMap(\.instructions) {
        if instruction.name == "global_addr", !instruction.text.hasPrefix(silEmptyStorage) {
          touchesGlobals.insert(symbol)
        }
        if ["alloc_ref", "ref_element_addr"].contains(instruction.name)
          || (["objc_method", "class_method"].contains(instruction.name)
            && silLockCall(instruction.text) != nil)
          || (instruction.name == "ref_tail_addr"
            && function.lines.contains { $0.contains("ManagedBuffer<") })
          || instruction.text.contains("Pointer._rawValue")
        {
          touchesHeap.insert(symbol)
        }
        // Which function runs depends on the class, which only the heap knows.
        if instruction.name == "class_method", let method = silLookedUpMethod(instruction),
          Set(module.implementations(method).map(\.symbol)).count > 1
        {
          touchesHeap.insert(symbol)
        }
      }
    }
    var isChanged = true
    while isChanged {
      isChanged = false
      for (symbol, called) in callees {
        if !touchesGlobals.contains(symbol), called.contains(where: touchesGlobals.contains) {
          touchesGlobals.insert(symbol)
          isChanged = true
        }
        if !touchesHeap.contains(symbol), called.contains(where: touchesHeap.contains) {
          touchesHeap.insert(symbol)
          isChanged = true
        }
      }
    }
    isMemoryKnown.formUnion(reached)
  }

  /// The classes whose objects are also objects of `type`.
  fileprivate func classes(under type: String) -> [String] {
    let target = silWithoutArguments(type)
    return module.nominals.declared.map(\.key).filter { name in
      var next: String? = name
      while let current = next {
        if current == target { return true }
        next = module.nominals[current]?.superclass
      }
      return false
    }
  }

  /// The function with which a type meets a requirement, copied for its arguments if it is generic.
  fileprivate func witness(_ requirement: String, of type: String) -> SilFunction? {
    let isGeneric = type.contains("<")
    let base = silWithoutArguments(type)
    return module.order.lazy.compactMap { self.module.functions[$0] }.first { function in
      guard let mark = function.name.range(of: " in conformance "),
        function.name[..<mark.lowerBound].hasSuffix(
          requirement.trimmingCharacters(in: .whitespaces))
          || function.name[..<mark.lowerBound].contains(requirement)
      else { return false }
      let conforming = String(function.name[mark.upperBound...])
      if !isGeneric { return conforming == type }
      guard silWithoutArguments(conforming) == base, let copy = self.module.copies[function.symbol]
      else { return false }
      return copy.types == silArguments(type)
    }
  }

  /// Types whose == is not a comparison of every stored property or payload.
  private lazy var ownEquality: Set<String> = {
    let raw = "@$ss2eeoiySbx_xtSYRzSQ8RawValueRpzlF"
    var found: Set<String> = []
    for function in module.functions.values
    where function.name.hasPrefix("protocol witness for static Equatable.==") {
      guard let mark = function.name.range(of: " in conformance ") else { continue }
      let type = String(function.name[mark.upperBound...].prefix { $0 != "<" })
      let called = module.references(function)
      let isRaw = called.contains(raw)
      let hasOtherFields = module.nominals[type].map {
        $0.kind == .structure && $0.fields.map(\.name) != ["rawValue"]
      }
      if isRaw && hasOtherFields != false
        || called.contains(where: {
          guard $0 != raw, let own = module.functions[$0] else { return false }
          return own.name.contains("== infix") && (!own.isLibrary || type == "CGRect")
        })
      {
        found.insert(type)
      }
    }
    return found
  }()

  /// The first type in `types`, or inside one of them, that defines its own ==.
  fileprivate func typeWithOwnEquality(in types: [String]) -> String? {
    var seen: Set<String> = []
    var pending = types
    while let text = pending.popLast() {
      for name in silNames(in: text) {
        guard seen.insert(name).inserted, !Self.isScalar(name),
          !["String", "UUID", "Date"].contains(name)
        else { continue }
        if module.superclasses(name).contains(where: ownEquality.contains) { return name }
        guard let nominal = module.nominals[name] else { continue }
        pending += nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload)
      }
    }
    return nil
  }

  /// Whether a value of one of the types can hold a floating-point number.
  fileprivate func holdsFloats(_ types: [String]) -> Bool {
    var seen: Set<String> = []
    var pending = types
    while let text = pending.popLast() {
      for name in silNames(in: text) {
        guard seen.insert(name).inserted else { continue }
        if silFloatTypes.contains(name) { return true }
        guard let nominal = module.nominals[name] else { continue }
        pending += nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload)
      }
    }
    return false
  }

  func usesGlobals(_ symbol: String) -> Bool {
    findMemoryUse(symbol)
    return touchesGlobals.contains(symbol)
  }

  /// The global variables a function can reach.
  func globalsUsed(_ root: String) -> Set<String> {
    var used: Set<String> = []
    var reached: Set<String> = []
    var pending = [root]
    while let symbol = pending.popLast() {
      guard reached.insert(symbol).inserted, let function = module.functions[symbol] else {
        continue
      }
      pending += module.references(function)
      for instruction in function.blocks.flatMap(\.instructions)
      where instruction.name == "global_addr" {
        used.insert(globalField(String(instruction.text.prefix { $0 != " " })))
      }
    }
    return used
  }

  /// The stored properties of objects that a function can reach.
  func objectFieldsUsed(_ root: String) -> Set<String> {
    var used: Set<String> = []
    for instruction in findReachable([root], in: module).flatMap(\.blocks).flatMap(\.instructions)
    where instruction.name == "ref_element_addr" {
      let last = instruction.text.split(separator: ".").last ?? ""
      let field = String(last.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
      let owner = silBetween(instruction.text, "#", ".\(field)") ?? ""
      used.insert(module.nominals[owner]?.renamedFields[field] ?? field)
    }
    return used
  }

  /// Whether a call can change what its caller sees.
  func canChangeState(_ symbol: String) -> Bool {
    findReachable([symbol], in: module).flatMap(\.blocks).flatMap(\.instructions).contains {
      $0.name == "begin_access" && $0.text.contains("[modify]")
    }
  }

  func usesHeap(_ symbol: String) -> Bool {
    findMemoryUse(symbol)
    return touchesHeap.contains(symbol)
  }

  private var taskUsers: [String: Bool] = [:]
  /// Functions whose callers keep the tasks that they start.
  fileprivate var tasksKept: Set<String> = []

  /// Whether a call reads or changes the child tasks before it returns or first waits.
  func usesTasks(_ root: String) -> Bool {
    if let known = taskUsers[root] { return known }
    var seen: Set<String> = []
    var pending = [root]
    var found = false
    while let symbol = pending.popLast(), !found {
      guard seen.insert(symbol).inserted, !module.isDescribed(symbol),
        let function = module.functions[symbol], symbol == root || !function.isAsync
      else { continue }
      found = module.startsTasks && function.usesTasks
      pending += module.references(function)
    }
    taskUsers[root] = found
    return found
  }

  private func usesTasks(_ symbol: String, _ version: Version) -> Bool {
    usesTasks(symbol)
      || version.closures.values.flatMap(\.all).contains { usesTasks($0.target) }
  }

  /// Whether code from the start of a block until the function next leaves uses nothing that other
  /// code can change or see.
  func isApart(_ function: SilFunction, from label: String, in blocks: [SilBlock]) -> Bool {
    var called: [Int: String] = [:]
    for instruction in function.blocks.flatMap(\.instructions)
    where instruction.name == "function_ref" {
      for id in instruction.results { called[id] = String(instruction.text.prefix { $0 != " " }) }
    }
    var seen: Set<String> = []
    var pending = [label]
    while let next = pending.popLast() {
      guard seen.insert(next).inserted, let block = blocks.first(where: { $0.label == next }) else {
        continue
      }
      for instruction in block.instructions {
        switch instruction.name {
        case "global_addr", "ref_element_addr", "ref_tail_addr", "alloc_ref", "load_weak",
          "begin_apply", "pointer_to_address", "main_run", "cancel_child":
          return false
        case "apply", "try_apply":
          guard let symbol = instruction.operands.first.flatMap({ called[$0] }),
            !isSilTaskCall(symbol)
          else { return false }
          if usesHeap(symbol) || usesGlobals(symbol) || usesTasks(symbol) { return false }
        default: break
        }
      }
      let last = block.instructions.last?.name ?? ""
      if !["await", "try_await", "hop", "join", "pause"].contains(last) {
        pending += function.targets(block, in: blocks)
      }
    }
    return true
  }

  /// What the first piece of an async function runs on when it is called with these values. A new
  /// task and a call from outside have no caller.
  func place(of target: SilFunction, _ values: [String], from caller: SilFunction? = nil) throws
    -> String
  {
    if target.isThunk { return caller == nil ? SilPlace.anywhere : SilPlace.same }
    if target.isAsync, caller == nil || target.executor == .anywhere {
      return try isApart(target) ? SilPlace.apart : actor(of: target, values, from: caller)
    }
    return actor(of: target, values, from: caller)
  }

  private func isApart(_ target: SilFunction) throws -> Bool {
    let blocks = try target.splitSuspensions()
    return blocks.first.map { isApart(target, from: $0.label, in: blocks) } == true
  }

  private func actor(of target: SilFunction, _ values: [String], from caller: SilFunction?)
    -> String
  {
    switch target.executor {
    case .anywhere: return SilPlace.anywhere
    case .main: return SilPlace.main
    default: break
    }
    guard let parameter = target.isolatedParameter, values.indices.contains(parameter.index) else {
      return target.isolation == caller?.isolation ? SilPlace.same : SilPlace.anywhere
    }
    let value = values[parameter.index]
    return parameter.isOptional ? Self.place(ofOptional: value) : value
  }

  static func place(ofOptional value: String) -> String {
    "(IF \(value).t = \"none\" THEN \(SilPlace.anywhere) ELSE \(value).v)"
  }

  // MARK: Names and types

  static func identifier(_ text: String) -> String {
    let start = text.prefix { $0 != "(" }
    let last = start.split(separator: ".").last.map(String.init) ?? "f"
    let cleaned = last.filter { ($0.isLetter || $0.isNumber || $0 == "_") && $0.isASCII }
    return cleaned.isEmpty ? "f" : cleaned
  }

  func globalField(_ symbol: String) -> String {
    if let known = globalFields[symbol] { return known }
    return Self.identifier(symbol)
  }

  /// The operator for a call from outside, where the closures it passes are tables.
  func operatorName(_ symbol: String) -> String {
    tasksKept.insert(symbol)
    var version = Version()
    for (index, callback) in callbacks(of: symbol) {
      guard let id = module.functions[symbol]?.blocks.first?.parameters[index].id else { continue }
      version.closures[id] = Version.Closure(target: callback.symbol, captured: [.value])
    }
    return operatorName(symbol, version)
  }

  private func callbacks(of symbol: String) -> [(index: Int, callback: SilCallback)] {
    guard let function = module.functions[symbol], function.type.contains("@callee_guaranteed "),
      let entry = function.blocks.first
    else { return [] }
    let types = SilTranslator.parameterTypes(function.type)
    let results = entry.parameters.count - types.count
    return types.enumerated().compactMap { index, type in
      module.callback(type).map { (results + index, $0) }
    }
  }

  /// The operator takes what a closure captured after its other arguments.
  func operatorArguments(_ symbol: String, _ arguments: [String]) -> [String] {
    let places = Set(callbacks(of: symbol).map(\.index))
    guard !places.isEmpty else { return arguments }
    return arguments.indices.filter { !places.contains($0) }.map { arguments[$0] }
      + arguments.indices.filter(places.contains).map { arguments[$0] }
  }

  private func operatorName(_ symbol: String, _ version: Version, indirect: Bool = false) -> String
  {
    let deferred = isConditional || indirect
    let key = symbol + version.key + (deferred ? "|indirect" : "")
    if let name = names[key] { return name }
    let name =
      "\(prefix)F\(names.count + 1)_\(Self.identifier(module.functions[symbol]?.name ?? "f"))"
    names[key] = name
    queue.append((symbol, version, deferred))
    return name
  }

  private func usesGlobals(_ symbol: String, _ version: Version) -> Bool {
    usesGlobals(symbol)
      || version.closures.values.flatMap(\.all).contains { usesGlobals($0.target) }
      || version.getters.contains { usesGlobals($0) }
  }

  private func usesHeap(_ symbol: String, _ version: Version) -> Bool {
    usesHeap(symbol) || version.closures.values.flatMap(\.all).contains { usesHeap($0.target) }
      || version.readsObjects || version.getters.contains { usesHeap($0) }
  }

  /// The names a generic function gives its types, in order.
  static func genericNames(_ type: String) -> [String] {
    let signature = type.components(separatedBy: " (")[0]
    guard let open = signature.firstIndex(of: "<") else { return [] }
    var names: [String] = []
    for group in signature[open...].split(separator: ">") {
      let list = group.drop { $0 == "<" }.components(separatedBy: " where ")[0]
      names += silSplit(list).map { String($0.prefix { $0 != " " && $0 != ":" }) }
    }
    return names
  }

  static func isScalar(_ type: String) -> Bool {
    [
      "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
      "Bool", "Double", "Float", "CGFloat",
    ].contains(type)
  }

  func initialValue(_ type: String) -> String {
    if type.hasPrefix("("), type.hasSuffix(")") {
      return "<<"
        + silSplit(String(type.dropFirst().dropLast())).map(initialValue)
        .joined(separator: ", ") + ">>"
    }
    if type.hasPrefix("Optional<") {
      return "[t |-> \"unset\", v |-> \(initialValue(String(type.dropFirst(9).dropLast())))]"
    }
    if type.hasSuffix("?") {
      return "[t |-> \"unset\", v |-> \(initialValue(String(type.dropLast())))]"
    }
    if type.hasSuffix(".Continuation.BufferingPolicy") { return "[t |-> \"unset\", v |-> 0]" }
    if silFloatTypes.contains(type) { return "\"0.0\"" }
    if isSilMutex(type) {
      return "[handle |-> 0, value |-> \(initialValue(silArguments(type).first ?? ""))]"
    }
    guard let nominal = module.nominals[type] else { return "0" }
    switch nominal.kind {
    case .enumeration: return "[t |-> \"unset\", v |-> 0]"
    case .object: return "0"
    case .structure:
      if nominal.fields.isEmpty { return "0" }
      return "["
        + nominal.fields.map { "\($0.name) |-> \(initialValue($0.type))" }.joined(separator: ", ")
        + "]"
    }
  }

  static func parameterTypes(_ type: String) -> [String] {
    var text = type
    while text.hasPrefix("@"), let space = text.firstIndex(of: " ") {
      if text.hasPrefix("@convention("), let close = text.range(of: ") ") {
        text = String(text[close.upperBound...])
      } else {
        text = String(text[text.index(after: space)...])
      }
    }
    if text.hasPrefix("<"), let open = text.range(of: "> (") {
      text = String(text[text.index(before: open.upperBound)...])
    }
    guard text.hasPrefix("(") else { return [] }
    var depth = 0
    for index in text.indices {
      if text[index] == "(" { depth += 1 }
      if text[index] == ")" {
        depth -= 1
        if depth == 0 { return silSplit(String(text[text.index(after: text.startIndex)..<index])) }
      }
    }
    return []
  }

  // MARK: Functions

  func translateReachable() throws {
    while !queue.isEmpty {
      let (symbol, version, deferred) = queue.removeFirst()
      isConditional = deferred
      defer { isConditional = false }
      guard let function = module.functions[symbol] else { continue }
      try FunctionTranslation(self, function, version).run()
    }
  }

  fileprivate func add(_ head: String, _ arity: Int, _ body: String) {
    declarations.append(
      arity == 0
        ? "RECURSIVE \(head)"
        : "RECURSIVE \(head)(\(Array(repeating: "_", count: arity).joined(separator: ", ")))")
    definitions.append(body)
  }

  private final class FunctionTranslation {
    let owner: SilTranslator
    let function: SilFunction
    let prefix: String
    var symbols: [Int: Symbol] = [:]
    var opened: [Int: String] = [:]
    var live: [String: Set<Int>] = [:]
    var current: [String: String] = [:]
    /// The tasks that this block can still wait for.
    var tasks: Set<Int> = []
    var versions = 0
    /// What holds the payloads of indirect cases.
    private var sealedBoxes: Set<String> = []
    var output = ""
    var returned: [String] = []
    /// The blocks from which the function can return or throw. Every other block ends in a trap.
    var finishing: Set<String> = []
    /// Numbers below zero stand for captured values, which have no number of their own in a call.
    var spare = -1
    /// The types that the function being called was copied for.
    var copiedTypes: [String]?
    private var strictSorts: Set<Int> = []
    /// Numbers for values that the translation adds, above those of the program.
    var made = 10_000_000
    /// For each block that lends a value, how the function goes on afterwards.
    var resumptions: [(label: String, text: String)] = []
    /// The accesses that Swift checks when the program runs, by the number of each.
    private var accesses: [(id: Int, place: Place, isChanging: Bool)] = []
    /// The values from other blocks that this block knows.
    private var namesOutside: Set<String> = []
    private var openedHere: Set<Int> = []
    private var accessesBefore: [String: [(id: Int, place: Place, isChanging: Bool)]] = [:]

    let version: Version

    init(_ owner: SilTranslator, _ function: SilFunction, _ version: Version) {
      self.owner = owner
      self.function = function
      self.version = version
      prefix = owner.operatorName(function.symbol, version)
    }

    func concrete(_ type: String) -> String {
      if version.types.isEmpty { return type }
      if let known = version.types[type] { return known }
      guard let open = type.firstIndex(of: "<"), type.hasSuffix(">") else { return type }
      let inner = silSplit(String(type[type.index(after: open)...].dropLast())).map(concrete)
      return "\(type[..<open])<\(inner.joined(separator: ", "))>"
    }

    func fail(_ message: String) -> SilError {
      SilError(description: "\(function.name): \(message)")
    }

    var blocks: [SilBlock] = []

    func targets(_ block: SilBlock) -> [String] { function.targets(block, in: blocks) }

    func findLiveValues() {
      var uses: [String: Set<Int>] = [:]
      var defined: [String: Set<Int>] = [:]
      for block in blocks {
        var made = Set(block.parameters.map(\.id))
        var used: Set<Int> = []
        for instruction in block.instructions
        where !SilTranslator.ignored.contains(instruction.name) {
          for id in instruction.operands where !made.contains(id) { used.insert(id) }
          made.formUnion(instruction.results)
        }
        uses[block.label] = used
        defined[block.label] = made
        live[block.label] = used
      }
      var isChanged = true
      while isChanged {
        isChanged = false
        for block in blocks.reversed() {
          var values = uses[block.label] ?? []
          for target in targets(block) {
            values.formUnion((live[target] ?? []).subtracting(defined[block.label] ?? []))
          }
          if values != live[block.label] {
            live[block.label] = values
            isChanged = true
          }
        }
      }
    }

    /// The TLA+ variables that a value captured by a closure needs.
    private func namesUsed(_ symbol: Symbol) -> [String] {
      switch symbol {
      case .value(let name), .task(let name): return [name]
      case .address(let place), .box(let place):
        return [place.root] + place.steps.compactMap(\.variable)
      case .closure(_, let captured): return captured.flatMap(namesUsed)
      default: return []
      }
    }

    /// The TLA+ variables a block needs besides its own arguments.
    func inputs(_ label: String) -> [String] {
      var names = Set(returned)
      for id in live[label] ?? [] {
        if let tag = opened[id] { names.insert(tag) }
        switch symbols[id] {
        case .value(let name), .task(let name), .witness(let name, _), .floatBits(let name, _),
          .floatHighBits(let name, _),
          .indexBits(let name):
          names.insert(name)
        case .address(let place), .box(let place):
          names.insert(place.root)
          names.formUnion(place.steps.compactMap(\.variable))
        case .accessor(let accessor):
          names.insert(accessor.answer)
          if let lent = accessor.lent { names.insert(lent) }
          for write in accessor.writes {
            names.insert(write.place.root)
            names.formUnion(write.place.steps.compactMap(\.variable))
          }
        case .closure(_, let captured): names.formUnion(captured.flatMap(namesUsed))
        case .copy(let copy, let property):
          names.formUnion([copy.root, property.root] + property.steps.compactMap(\.variable))
        case .entry(let entry):
          names.formUnion([entry.key, entry.slot.root, entry.dictionary.root])
          names.formUnion(entry.dictionary.steps.compactMap(\.variable))
        default: break
        }
      }
      return names.sorted()
    }

    func run() throws {
      if let reason = owner.module.exclusivity?.conflict(in: function.symbol) { throw fail(reason) }
      blocks = try function.splitSuspensions().map {
        guard let chosen = $0.branchForThisSystem else { return $0 }
        owner.choosesSystem = true
        return chosen
      }
      guard let entry = blocks.first else { throw fail("has no body") }
      var count = -1
      while count != finishing.count {
        count = finishing.count
        for block in blocks {
          if ["return", "throw", "throw_addr", "unwind"].contains(
            block.instructions.last?.name ?? "")
            || targets(block).contains(where: finishing.contains)
          {
            finishing.insert(block.label)
          }
        }
      }
      findLiveValues()
      var head: [String] = []
      var captures: [String] = []
      for (id, type) in entry.parameters {
        if let closure = version.closures[id] {
          func open(_ closure: Version.Closure, _ path: String) -> Symbol {
            .closure(
              closure.target,
              closure.captured.enumerated().map { index, capture -> Symbol in
                let inside = "\(path)k\(index)"
                switch capture {
                case .keyPath(let parts): return .keyPath(parts)
                case .closure(let closure): return open(closure, inside)
                case .box:
                  captures.append("c\(inside)")
                  returned.append("c\(inside)")
                  return .box(Place(root: "c\(inside)"))
                case .address:
                  captures.append("c\(inside)")
                  returned.append("c\(inside)")
                  return .address(Place(root: "c\(inside)"))
                case .value:
                  captures.append("v\(inside)")
                  return .value("v\(inside)")
                }
              })
          }
          symbols[id] = open(closure, "\(id)")
        } else if let parts = version.keyPaths[id] {
          symbols[id] = .keyPath(parts)
        } else if type.hasPrefix("*") {
          symbols[id] = .address(Place(root: "c\(id)"))
          returned.append("c\(id)")
          head.append("c\(id)")
        } else if boxFieldType(type) != nil {
          let root = "c\(id)"
          symbols[id] = .box(Place(root: root))
          returned.append(root)
          head.append(root)
        } else {
          symbols[id] = .value("v\(id)")
          head.append("v\(id)")
        }
      }
      head += captures
      if owner.usesTasks(function.symbol, version) {
        guard !owner.rules.contains(function.symbol) else {
          throw fail("using tasks in a rule is not translated yet")
        }
        guard owner.tasksKept.contains(function.symbol) else {
          throw fail(
            "using tasks in a function that is called indirectly is not translated yet")
        }
        owner.scheduler.hasChildren = true
        returned.append("kids")
        head.append("kids")
      }
      if owner.usesGlobals(function.symbol, version) {
        returned.append("g")
        head.append("g")
      }
      if owner.usesHeap(function.symbol, version) {
        returned.append("h")
        head.append("h")
      }
      var seen: Set<String> = []
      var order: [SilBlock] = []
      func visit(_ block: SilBlock) {
        guard seen.insert(block.label).inserted else { return }
        for target in targets(block) {
          if let next = blocks.first(where: { $0.label == target }) { visit(next) }
        }
        order.append(block)
      }
      visit(entry)
      var direct: Set<String> = []
      var pending = [entry]
      while let block = pending.popLast() {
        guard direct.insert(block.label).inserted else { continue }
        let next = targets(block)
        let cast = block.instructions.last?.name == "checked_cast_addr_br"
        for label in next.dropFirst(cast ? 1 : 0) {
          if let target = blocks.first(where: { $0.label == label }) { pending.append(target) }
        }
      }
      for block in order.reversed() {
        let wasConditional = owner.isConditional
        if !direct.contains(block.label) { owner.isConditional = true }
        defer { owner.isConditional = wasConditional }
        let isEntry = block.label == entry.label
        if !isEntry {
          for (id, _) in block.parameters { symbols[id] = .value("v\(id)") }
        }
        current = [:]
        tasks = (live[block.label] ?? []).filter {
          if case .task = symbols[$0] { return true }
          return false
        }
        output = ""
        accesses = accessesBefore[block.label] ?? []
        openedHere = []
        namesOutside = isEntry ? [] : Set(inputs(block.label))
        do {
          try translate(block)
        } catch let error as SilError
          where function.isForeign || owner.isConditional
          || owner.canDefer(isEntry ? function.symbol : nil)
        {
          let message = error.description.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
          let isExpected = function.isForeign || owner.isConditional
          if isExpected {
            owner.unmodeled.append(error.description)
          } else {
            owner.didDefer = true
          }
          output =
            "Assert(FALSE, \"\(isExpected ? "tla-swift can't model " : silReachedMessage)\(message)\")"
        }
        for target in targets(block) where accessesBefore[target] == nil {
          accessesBefore[target] = accesses
        }
        let parameters = isEntry ? head : block.parameters.map { "v\($0.id)" } + inputs(block.label)
        for test in owner.loopTests[function.symbol] ?? [] where test.head == block.label {
          output = try self.test(test.invariant, parameters) + output
        }
        let name = isEntry ? prefix : "\(prefix)_\(block.label)"
        let list = parameters.isEmpty ? "" : "(\(parameters.joined(separator: ", ")))"
        owner.add(name, parameters.count, "\(name)\(list) ==\n  \(output)")
      }
      if !resumptions.isEmpty || function.type.contains("@yields ") {
        var text = "Assert(FALSE, \"tla-swift can't resume this accessor\")"
        for item in resumptions {
          text = "IF silAt = \"\(item.label)\" THEN \(item.text) ELSE \(text)"
        }
        owner.add(
          "\(prefix)_resume", 5, "\(prefix)_resume(silAt, silLive, silNew, g, h) ==\n  \(text)")
      }
    }

    /// Stops the check at the start of a turn for which the condition is false.
    private func test(_ invariant: SilFunction, _ parameters: [String]) throws -> String {
      let known = function.findNamedVariables().filter { parameters.contains($0.name) }
      var arguments = try matchVariables(invariant, of: function, known)
      let readsObjects = findReachable([invariant.symbol], in: owner.module).contains {
        !$0.isLibrary
          && $0.blocks.flatMap(\.instructions).contains { $0.name == "ref_element_addr" }
      }
      for (name, isUsed, isNeeded) in [
        ("g", owner.usesGlobals(invariant.symbol), true),
        ("h", owner.usesHeap(invariant.symbol), readsObjects),
      ] where isUsed {
        guard parameters.contains(name) || !isNeeded else {
          throw SilError(
            description: "\(invariant.name) reads state that \(function.name) doesn't use there")
        }
        arguments.append(parameters.contains(name) ? name : "<<>>")
      }
      owner.testedLoops.insert(invariant.symbol)
      let call = owner.operatorName(invariant.symbol)
      let list = arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))"
      let message =
        "the @loopInvariant \(invariant.name) is false at the start of a turn of \(function.name)"
      return
        "IF ~(LET silSaid == \(call)\(list) IN silSaid.k = \"ret\" /\\ silSaid.r) THEN Assert(FALSE, \"\(message)\") ELSE\n  "
    }

    private func translateText(_ literal: String) throws -> String {
      guard let text = silLiteralText(String(literal.dropFirst().dropLast())) else {
        return "SilNotAscii"
      }
      do {
        let keepsBytes = owner.module.textMode == .charactersAndBytes
        let made = try silComposedText(text, keepsBytes: keepsBytes)
        owner.literals.insert(made)
        return made
      } catch let error as SilError {
        return "Assert(FALSE, \(silTlaText(error.description)))"
      }
    }

    /// What the compiled program prints when it stops in a block, as far as the block says.
    private func trapText(_ start: SilBlock) -> String {
      let unknown = "a failed precondition or fatal error"
      // The block can lead there through others.
      var reached: Set<String> = [start.label]
      var pending = [start]
      var ends: [SilBlock] = []
      while let next = pending.popLast() {
        if next.instructions.last?.name == "unreachable" { ends.append(next) }
        for label in targets(next) where reached.insert(label).inserted {
          pending += blocks.filter { $0.label == label }
        }
      }
      guard ends.count == 1, let block = ends.first else { return unknown }
      if block.instructions.contains(where: { $0.text.hasPrefix("@swift_unexpectedError ") }) {
        return "Fatal error: 'try\u{21}' expression unexpectedly raised an error"
      }
      // The compiler can keep what a block uses in an earlier one.
      var made: [Int: SilInstruction] = [:]
      for instruction in function.blocks.flatMap(\.instructions) {
        if let id = instruction.results.first { made[id] = instruction }
      }
      var texts: [String] = []
      var seen: Set<Int> = []
      func collect(_ instruction: SilInstruction) {
        if instruction.name == "string_literal",
          let text = silBetween(instruction.text + "\n", "utf8 \"", "\"\n")
        {
          texts.append(text)
        }
        for id in instruction.operands where seen.insert(id).inserted {
          if let source = made[id] { collect(source) }
        }
      }
      if let call = block.instructions.last(where: { $0.name == "apply" }) { collect(call) }
      let kinds = ["Fatal error", "Precondition failed", "Assertion failed"]
      guard let kind = texts.first(where: kinds.contains) else {
        return unknown
      }
      let isBuilt = reached.contains { label in
        blocks.first { $0.label == label }?.instructions.contains {
          $0.text.contains("DefaultStringInterpolation")
        } == true
      }
      let said = texts.first { text in
        !text.isEmpty && !kinds.contains(text) && !text.hasSuffix(".swift")
          && !text.hasSuffix(".swiftinterface")
      }
      guard let said, !isBuilt, let text = silLiteralText(said) else { return kind }
      return "\(kind): \(silTlaText(text).dropFirst().dropLast())"
    }

    /// A failed `precondition` before the function has changed anything means the call is not allowed.
    func isPrecondition(_ block: SilBlock) -> Bool {
      guard block.instructions.contains(where: { $0.text == "utf8 \"Precondition failed\"" }) else {
        return false
      }
      // The library calls this, so nobody can keep to what it expects.
      if function.name.hasSuffix(".hash(into:)") { return false }
      var before: Set<String> = [block.label]
      var count = 0
      while count != before.count {
        count = before.count
        for other in function.blocks where targets(other).contains(where: before.contains) {
          before.insert(other.label)
        }
      }
      let earlier = function.blocks.filter { before.contains($0.label) }.flatMap(\.instructions)
      if version.closures.values.flatMap(\.all).contains(where: { owner.canChangeState($0.target) })
      {
        return false
      }
      return !earlier.contains { instruction in
        if instruction.name == "begin_access" { return instruction.text.contains("[modify]") }
        if instruction.name == "function_ref" {
          return owner.canChangeState(String(instruction.text.prefix { $0 != " " }))
        }
        return owner.module.dispatch.targets(instruction).contains {
          owner.canChangeState($0.symbol)
        }
      }
    }

    // MARK: Values

    func symbol(_ id: Int) throws -> Symbol {
      guard let symbol = symbols[id] else { throw fail("uses %\(id) before it is made") }
      return symbol
    }

    func value(_ id: Int) throws -> String {
      try storedValue(symbol(id))
    }

    private func storedValue(_ item: Symbol) throws -> String {
      switch item {
      case .value(let text), .constant(let text): return text
      case .wide: return "SilWide"
      case .address(let place):
        if place.isIndexBits {
          throw fail("the bits of a String.Index are used, which is not translated yet")
        }
        return read(place)
      case .box: throw fail("using a box as a value is not translated yet")
      case .function(let target): return try storedValue(.closure(target, []))
      case .closure(let target, let captured):
        let values = try captured.map { capture -> String in
          if case .address = capture { throw fail("a stored closure captures an address") }
          return try storedValue(capture)
        }
        return "[t |-> \"\(target)\", v |-> <<\(values.joined(separator: ", "))>>]"
      case .witness: throw fail("storing a protocol requirement is not translated yet")
      case .keyPath:
        throw fail(
          "a key path to a computed property or through an object is used as a value, which is not translated yet"
        )
      case .nothing: return "0"
      case .stride: throw fail("the size of a type in memory is not translated yet")
      case .pointerBits: throw fail("a pointer is used as a number, which changes in every run")
      case .floatBits(let number, let size): return "SilFloatBits(\(number), \(size))"
      case .floatHighBits(let number, let size):
        return "SilLshr(SilFloatBits(\(number), \(size)), \(silFractionBits(size)), \(size))"
      case .indexBits:
        throw fail("the bits of a String.Index are used, which is not translated yet")
      case .newArray: throw fail("uses a new array before it is filled")
      case .accessor, .entry, .copy: throw fail("uses an accessor as a value")
      case .task:
        throw fail("using a task handle other than to await its value is not translated yet")
      case .unsupported(let message): throw fail(message)
      }
    }

    func place(_ id: Int) throws -> Place {
      guard case .address(let place) = try symbol(id) else {
        throw fail("%\(id) is not an address")
      }
      return place
    }

    /// The pointer whose target the place is, if it is one.
    private func pointer(to place: Place) -> String? {
      guard place.root == "h", place.steps.count == 1, case .pointer(let name) = place.steps[0]
      else { return nil }
      return name
    }

    func boxFieldType(_ type: String) -> String? {
      if type.hasPrefix("<"), let open = type.range(of: "> { "),
        let close = type.range(of: " } <", options: .backwards)
      {
        let arguments = silArguments(String(type[type.index(before: close.upperBound)...]))
        let names = Dictionary(zip(silArguments(type), arguments)) { first, _ in first }
        let contents = type[type.index(open.lowerBound, offsetBy: 2)..<close.upperBound].dropLast(2)
        return boxFieldType(silReplaceNames(String(contents), names))
      }
      guard type.hasPrefix("{ var ") || type.hasPrefix("{ let @sil_weak "),
        let contents = silBetween(type, "{ ", " }")?.dropFirst(4),
        silSplit(String(contents)).count == 1
      else { return nil }
      if contents.hasPrefix("@sil_weak ") { return String(contents.dropFirst(10)) }
      return contents.hasPrefix("@") ? nil : String(contents)
    }

    func read(_ place: Place) -> String {
      var text = current[place.root] ?? place.root
      for step in place.steps { text += step.path }
      return text
    }

    func write(_ place: Place, _ value: String) {
      var text = value
      if sealedBoxes.contains(place.root) {
        text = "Assert(FALSE, \"tla-swift can't model a change inside an indirect case\")"
      } else if !place.steps.isEmpty {
        let path = place.steps.map(\.path).joined()
        let root = current[place.root] ?? place.root
        text = "[\(root) EXCEPT !\(path) = \(value)]"
        // EXCEPT leaves a value without the field as it was. Reading the field stops the check.
        if let last = place.steps.lastIndex(where: \.isLibraryField) {
          let field = root + place.steps[...last].map(\.path).joined()
          text = "IF SilIsRead(\(field)) THEN \(text) ELSE \(text)"
        }
      }
      versions += 1
      let name = "\(place.root)_\(versions)"
      output += "LET \(name) == \(text) IN\n  "
      current[place.root] = name
    }

    func bind(_ instruction: SilInstruction, _ text: String) {
      guard let id = instruction.results.first else { return }
      output += "LET v\(id) == \(text) IN\n  "
      symbols[id] = .value("v\(id)")
    }

    func jump(_ label: String, _ arguments: [String]) -> String {
      let all =
        arguments + inputs(label).map { $0 == "kids" ? keptTasks([label]) : current[$0] ?? $0 }
      return "\(prefix)_\(label)" + (all.isEmpty ? "" : "(\(all.joined(separator: ", ")))")
    }

    func result(_ kind: String, _ value: String, keepingTasksOf labels: [String] = []) -> String {
      let memory = returned.map {
        ", \($0) |-> \($0 == "kids" ? keptTasks(labels) : current[$0] ?? $0)"
      }.joined()
      return "[k |-> \"\(kind)\", r |-> \(value)\(memory)]"
    }

    /// The child tasks without the finished ones that no block from here on can wait for.
    private func keptTasks(_ labels: [String]) -> String {
      tasks.sorted().filter { id in !labels.contains { live[$0]?.contains(id) == true } }
        .reduce(current["kids"] ?? "kids") { "SilRelease(\($0), v\($1))" }
    }

    // MARK: Instructions

    func translate(_ block: SilBlock) throws {
      if function.registersMemoryPressure(block) {
        owner.skipsMemoryPressure = true
        output += result("skip", silPressureRefusal)
        return
      }
      if !finishing.contains(block.label), isPrecondition(block) {
        owner.guarded.insert(function.symbol)
        output += result("skip", "\"\(trapText(block))\"")
        return
      }
      if !finishing.contains(block.label) {
        output += "SilTrap(\"\(trapText(block))\")"
        return
      }
      for instruction in block.instructions {
        if instruction.name == "yield" {
          try lend(instruction, from: block.label)
        } else {
          try translate(instruction)
        }
      }
    }

    /// The number of a child task. A task that was stored is known by its number alone.
    func childIndex(_ id: Int) throws -> String {
      if case .task(let index) = try symbol(id) { return index }
      return try value(id)
    }

    /// Whether the handle of a task is used for more than to wait for the task or to cancel it here.
    private func escapes(_ handle: Int) -> Bool {
      let known = Set(
        function.blocks.flatMap(\.instructions).filter { instruction in
          instruction.name == "function_ref"
            && isSilTaskCall(String(instruction.text.prefix { $0 != " " }))
        }.flatMap(\.results))
      return blocks.flatMap(\.instructions).contains { instruction in
        guard instruction.operands.contains(handle),
          !SilTranslator.ignored.contains(instruction.name),
          !["join", "joined", "child_result", "child_branch", "cancel_child"]
            .contains(instruction.name)
        else { return false }
        return instruction.name != "apply"
          || instruction.operands.first.map(known.contains) != true
      }
    }

    private func currentTasks() -> String { current["kids"] ?? "kids" }

    /// Where the function goes on once something that it awaited is done.
    private func ownPlace(_ labels: [String], isWaiting: Bool) -> String {
      let isApart = labels.allSatisfy { owner.isApart(function, from: $0, in: blocks) }
      switch function.executor {
      case .anywhere: return isApart ? SilPlace.apart : SilPlace.anywhere
      case .main: return isApart ? isWaiting ? SilPlace.apart : SilPlace.same : SilPlace.main
      default: return isApart && isWaiting ? SilPlace.apart : SilPlace.same
      }
    }

    /// Leaves the function. With "go" it goes on in the same step if it can stay on its actor.
    private func leave(
      _ kind: String, to label: String, on place: String, callee: String? = nil,
      failure: String? = nil, wait: String? = nil, isAsleep: Bool = false, waiting: String? = nil
    ) throws {
      func point(_ label: String) throws -> String {
        guard let block = blocks.first(where: { $0.label == label }) else { throw fail(label) }
        let names = inputs(label)
        let live = names.filter { !["g", "h", "kids"].contains($0) }.map { current[$0] ?? $0 }
        return owner.scheduler.point(
          "\(prefix)_\(label)", live: live, parameters: names,
          takesReply: !block.parameters.isEmpty)
      }
      var frame = "\(try point(label)), on |-> \(place)"
      if let failure { frame += ", err |-> [\(try point(failure))]" }
      if let wait { frame += ", wait |-> \(wait)" }
      if let waiting { frame += ", \(waiting)" }
      if isAsleep { frame += ", sleep |-> \"asleep\"" }
      // A callee runs first, with the frames that its return passes through.
      let stack = (callee.map { "\($0) \\o " } ?? "") + "<<[\(frame)]>>"
      output += result(
        kind, stack, keepingTasksOf: [label] + (failure.map { [$0] } ?? []))
    }

    private func resumption(_ instruction: SilInstruction) throws -> String {
      guard let label = silBetween(instruction.text + ",", "resume ", ",") else {
        throw fail(instruction.text)
      }
      return label
    }

    private func outcomes(_ instruction: SilInstruction) throws -> (normal: String, error: String) {
      guard let normal = silBetween(instruction.text + ",", "normal ", ","),
        let failure = silBetween(instruction.text + ",", ", error ", ",")
      else { throw fail(instruction.text) }
      return (normal, failure)
    }

    private func leave(
      _ kind: String, awaiting instruction: SilInstruction, callee: String? = nil,
      isAsleep: Bool = false, waiting: String? = nil
    ) throws {
      if instruction.name == "await" {
        let label = try resumption(instruction)
        try leave(
          kind, to: label, on: ownPlace([label], isWaiting: kind == "await"), callee: callee,
          waiting: waiting)
      } else {
        let (normal, failure) = try outcomes(instruction)
        try leave(
          kind, to: normal, on: ownPlace([normal, failure], isWaiting: kind == "await"),
          callee: callee, failure: failure,
          isAsleep: isAsleep, waiting: waiting)
      }
    }

    func hop(_ instruction: SilInstruction) throws {
      let place: String
      if instruction.text.hasPrefix("none,") {
        place = SilPlace.anywhere
      } else if instruction.text.hasPrefix("main,") {
        place = SilPlace.main
      } else {
        guard let id = instruction.operands.first else { throw fail(instruction.text) }
        let actor = try value(id)
        place =
          instruction.text.hasPrefix("optional ")
          ? SilTranslator.place(ofOptional: actor) : actor
      }
      try leave("go", to: resumption(instruction), on: place)
    }

    private func useCancellation(
      _ symbol: String, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      guard owner.module.startsTasks else {
        if symbol == SilCancellation.cancel {
          symbols[instruction.results.first ?? -1] = .constant("0")
          return
        }
        owner.readsCancellation = true
        if symbol == SilCancellation.isCurrentCancelled {
          symbols[instruction.results.first ?? -1] = .constant("FALSE")
          return
        }
        let normal = try outcomes(instruction).normal
        let takes = blocks.first { $0.label == normal }?.parameters.isEmpty == false
        output += jump(normal, takes ? ["0"] : [])
        return
      }
      switch symbol {
      case SilCancellation.cancel:
        guard let task = arguments.last else { throw fail(instruction.text) }
        write(Place(root: "kids"), "SilCancel(\(currentTasks()), \(try childIndex(task)))")
        symbols[instruction.results.first ?? -1] = .constant("0")
      case SilCancellation.isCurrentCancelled:
        owner.readsCancellation = true
        bind(instruction, "\(currentTasks()).now")
      case SilCancellation.check:
        owner.readsCancellation = true
        guard instruction.name == "try_apply" else { throw fail(instruction.text) }
        let (normal, failure) = try outcomes(instruction)
        func passed(_ label: String, _ value: String) -> [String] {
          blocks.first { $0.label == label }?.parameters.isEmpty == false ? [value] : []
        }
        output +=
          "IF \(currentTasks()).now THEN \(jump(failure, passed(failure, "SilCancellationError"))) ELSE \(jump(normal, passed(normal, "0")))"
      default: throw fail(instruction.text)
      }
    }

    /// Calls the closure given to `MainActor.run`, which returns by address.
    func runOnMain(_ instruction: SilInstruction) throws {
      let ids = instruction.operands
      let (normal, failure) = try outcomes(instruction)
      let target: String
      switch try symbol(ids[0]) {
      case .function(let name), .closure(let name, _): target = name
      default: throw fail("calling MainActor.run with a value is not translated yet")
      }
      guard owner.module.functions[target]?.type.contains("@out ") == true else {
        throw fail("this closure given to MainActor.run is not translated yet")
      }
      var place = ids.last ?? 0
      if ids.count == 1 {
        made += 1
        place = made
        current["c\(made)"] = "0"
        symbols[made] = .address(Place(root: "c\(made)"))
      }
      try translateCall(
        SilInstruction(
          results: [], name: "try_apply",
          text: "%\(ids[0])(%\(place)) : $closure, normal \(normal), error \(failure)",
          isTupleResult: false),
        normalValue: { ids.count == 1 ? self.read(Place(root: "c\(place)")) : "0" })
    }

    func waitForChild(_ instruction: SilInstruction) throws {
      let index = try childIndex(instruction.operands[0])
      try leave("await", to: resumption(instruction), on: SilPlace.same, wait: index)
    }

    /// Goes on with what a finished child task returned or threw.
    func readChild(_ instruction: SilInstruction) throws {
      let ids = instruction.operands
      let child = "\(current["kids"] ?? "kids").held[\(try childIndex(ids[0]))]"
      let buffer = ids.count > 1 ? ids[1] : nil
      guard instruction.name == "child_branch" else {
        if let buffer {
          write(try place(buffer), "\(child).reply")
          symbols[instruction.results.first ?? -1] = .nothing
        } else {
          bind(instruction, "\(child).reply")
        }
        return
      }
      let (normal, failure) = try outcomes(instruction)
      func passed(_ label: String, _ value: String) -> [String] {
        blocks.first { $0.label == label }?.parameters.isEmpty == false ? [value] : []
      }
      output +=
        "IF ~\(child).didReturn THEN \(jump(failure, passed(failure, "\(child).reply"))) ELSE\n  "
      if let buffer { write(try place(buffer), "\(child).reply") }
      output += jump(normal, passed(normal, buffer == nil ? "\(child).reply" : "0"))
    }

    /// The frame that starts an async function. `returning` says which place its reply comes from.
    func makeFrame(
      _ target: SilFunction, _ values: [String], closures: [Int: PassedClosure] = [:],
      isNewTask: Bool = false, returning place: String? = nil
    ) throws -> String {
      guard let entry = target.blocks.first, entry.parameters.count == values.count else {
        throw fail("the parameters of \(target.name) are not translated yet")
      }
      var version = Version()
      for (index, passed) in closures {
        version.closures[entry.parameters[index].id] = passed.closure
      }
      owner.tasksKept.insert(target.symbol)
      let name = owner.operatorName(target.symbol, version)
      if let place { owner.scheduler.childResults[name] = place }
      try owner.scheduler.recordCall(from: prefix, to: name)
      // What a closure captured comes after the other arguments.
      let captured = closures.sorted { $0.key < $1.key }.flatMap(\.value.values)
      let live = values.indices.filter { closures[$0] == nil }.map { values[$0] } + captured
      var parameters = live.indices.map { "v\($0)" }
      if owner.usesTasks(target.symbol, version) { parameters.append("kids") }
      if owner.usesGlobals(target.symbol, version) { parameters.append("g") }
      if owner.usesHeap(target.symbol, version) { parameters.append("h") }
      let point = owner.scheduler.point(name, live: live, parameters: parameters)
      let place = try owner.place(of: target, values, from: isNewTask ? nil : function)
      // The compiler leaves out the hop to an actor whose state isn't used, so such code runs there
      // only when its caller does.
      let isApart =
        try !isNewTask && !target.isThunk && target.executor != .anywhere && owner.isApart(target)
      return "[\(point), on |-> \(place)\(isApart ? ", apart |-> TRUE" : "")]"
    }

    /// The frame of an async function, if a call can await it. A function that returns by address gets
    /// a place of its own, and its reply is what it leaves there.
    private func calleeFrame(
      _ target: SilFunction, _ given: [String], closures: [Int: PassedClosure] = [:]
    ) throws -> String {
      let entry = target.blocks.first?.parameters ?? []
      let results = entry.count - SilTranslator.parameterTypes(target.type).count
      guard target.isAsync, results == 0 || results == 1, !target.type.contains("@error_indirect"),
        !target.type.contains("@inout ") || target.type.contains("(@inout TaskGroup<")
          || target.type.contains("(@inout ThrowingTaskGroup<")
      else { throw fail("awaiting \(target.name) with these parameters is not translated yet") }
      guard results == 1 else { return try makeFrame(target, given, closures: closures) }
      let place = owner.initialValue(String(entry[0].type.dropFirst()))
      return try makeFrame(
        target, [place] + given.dropFirst(), closures: closures, returning: "c\(entry[0].id)")
    }

    private func useGroup(
      _ call: SilGroupCall, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      owner.scheduler.hasGroups = true
      guard let last = arguments.last else { throw fail(instruction.text) }
      let kids = Place(root: "kids")
      switch call {
      case .with:
        guard let symbolOfClosure = try arguments.map(self.symbol).last(where: { $0.isClosure })
        else { throw fail("this use of a task group is not translated yet") }
        let (name, captured) = try closureParts(symbolOfClosure)
        guard let target = owner.module.functions[name] else { throw fail(name) }
        versions += 1
        let group = "group\(versions)"
        output += "LET \(group) == SilFirstFree(DOMAIN \(currentTasks()).groups) IN\n  "
        write(kids, "SilOpenGroup(\(currentTasks()))")
        let values = try captured.map { capture -> String in
          switch capture {
          case .value(let text), .constant(let text): return text
          case .nothing: return "0"
          default: throw fail("a task group that captures a variable is not translated yet")
          }
        }
        let frame = try calleeFrame(target, ["0", group] + values)
        try leave("go", awaiting: instruction, callee: "<<\(frame)>> \\o SilGroupFrames(\(group))")
      case .add, .addUnlessCancelled:
        let group = try value(last)
        let closure = try arguments.last { try self.symbol($0).isClosure }
        guard let closure else { throw fail("this task closure is not translated yet") }
        if case .add = call {
          try spawn(closure, instruction, group: group)
          symbols[instruction.results.first ?? -1] = .constant("0")
          return
        }
        let before = currentTasks()
        try spawn(closure, instruction, group: group)
        let isCancelled = "(\(before).now \\/ \(before).groups[\(group)])"
        write(kids, "IF \(isCancelled) THEN \(before) ELSE \(currentTasks())")
        bind(instruction, "~\(isCancelled)")
      case .next:
        try leave("await", awaiting: instruction, waiting: "group |-> \(value(last))")
      case .wait:
        try leave("await", awaiting: instruction, waiting: "all |-> \(value(last))")
      case .cancelAll:
        write(kids, "SilCancelGroup(\(currentTasks()), \(try value(last)))")
        symbols[instruction.results.first ?? -1] = .constant("0")
      case .isCancelled:
        owner.readsCancellation = true
        bind(
          instruction, "(\(currentTasks()).now \\/ \(currentTasks()).groups[\(try value(last))])")
      case .isEmpty:
        bind(instruction, "(SilMembers(\(currentTasks()), \(try value(last))) = {})")
      case .iterate:
        write(try place(arguments[0]), try value(last))
        symbols[instruction.results.first ?? -1] = .constant("0")
      }
    }

    private func useContinuation(
      _ call: SilContinuationCall, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      let kids = Place(root: "kids")
      guard case .with = call else {
        guard let last = arguments.last else { throw fail(instruction.text) }
        let wait = try value(last)
        let reply = arguments.count > 1 ? try value(arguments[0]) : "0"
        output +=
          "IF ~\(currentTasks()).waits[\(wait)].isOpen THEN SilTrap(\"a continuation resumed more than once\") ELSE\n  "
        let ending: String
        switch call {
        case .resumeThrowing: ending = "FALSE, \(reply)"
        case .resumeWith: ending = "\(reply).t = \"success\", \(reply).v"
        default: ending = "TRUE, \(reply)"
        }
        write(kids, "SilEndWait(\(currentTasks()), \(wait), \(ending))")
        symbols[instruction.results.first ?? -1] = .constant("0")
        return
      }
      owner.scheduler.hasContinuations = true
      guard let closure = try arguments.last(where: { try self.symbol($0).isClosure }) else {
        throw fail("this use of a continuation is not translated yet")
      }
      let name = try closureParts(symbol(closure)).name
      guard let parameter = owner.module.functions[name]?.blocks.first?.parameters.first else {
        throw fail("this use of a continuation is not translated yet")
      }
      write(kids, "SilOpenWait(\(currentTasks()))")
      versions += 1
      let wait = "wait\(versions)"
      output += "LET \(wait) == Len(\(currentTasks()).waits) IN\n  "
      made += 1
      let given = made
      if parameter.type.hasPrefix("*") {
        current["c\(given)"] = wait
        symbols[given] = .address(Place(root: "c\(given)"))
      } else {
        symbols[given] = .value(wait)
      }
      made += 1
      try translateCall(
        SilInstruction(
          results: [made], name: "apply", text: "%\(closure)(%\(given)) : $closure",
          isTupleResult: false))
      // The code that gets the continuation can resume it at once, and then nothing waits.
      let ended = "\(currentTasks()).waits[\(wait)]"
      func passed(_ label: String) -> [String] {
        blocks.first { $0.label == label }?.parameters.isEmpty == false ? ["\(ended).reply"] : []
      }
      if instruction.name == "await" {
        let label = try resumption(instruction)
        output += "IF ~\(ended).isOpen THEN \(jump(label, passed(label))) ELSE\n  "
      } else {
        let (normal, failure) = try outcomes(instruction)
        output +=
          "IF ~\(ended).isOpen THEN IF \(ended).didReturn THEN \(jump(normal, passed(normal))) ELSE \(jump(failure, passed(failure))) ELSE\n  "
      }
      try leave("await", awaiting: instruction, waiting: "continuation |-> \(wait)")
    }

    private func useStream(
      _ call: SilStreamCall, _ symbol: String, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      let kids = Place(root: "kids")
      let result = instruction.results.first ?? -1
      func open(_ policy: Int) throws -> String {
        output +=
          "IF \(try value(policy)).t # \"unbounded\" THEN Assert(FALSE, \"tla-swift can't model an AsyncStream that drops values\") ELSE\n  "
        write(kids, "SilOpenStream(\(currentTasks()))")
        versions += 1
        output += "LET stream\(versions) == Len(\(currentTasks()).streams) IN\n  "
        return "stream\(versions)"
      }
      switch call {
      case .unbounded:
        // The other default argument is a type.
        if let policy = arguments.first { write(try place(policy), "[t |-> \"unbounded\"]") }
        symbols[result] = .constant("0")
      case .make:
        guard let closure = try arguments.last(where: { try self.symbol($0).isClosure }),
          let at = arguments.firstIndex(of: closure), at > 0
        else { throw fail("this AsyncStream is not translated yet") }
        let stream = try open(arguments[at - 1])
        made += 2
        let (given, answer) = (made - 1, made)
        current["c\(given)"] = stream
        symbols[given] = .address(Place(root: "c\(given)"))
        try translateCall(
          SilInstruction(
            results: [answer], name: "apply", text: "%\(closure)(%\(given)) : $closure",
            isTupleResult: false))
        write(try place(arguments[0]), stream)
        symbols[result] = .constant("0")
      case .makePair:
        let policy = try arguments.dropFirst(2).last {
          if case .address = try self.symbol($0) { return true }
          return false
        }
        guard let policy else { throw fail("this AsyncStream is not translated yet") }
        let stream = try open(policy)
        write(try place(arguments[0]), stream)
        write(try place(arguments[1]), stream)
        symbols[result] = .constant("0")
      case .iterate:
        write(try place(arguments[0]), try value(arguments[1]))
        symbols[result] = .constant("0")
      case .yield:
        guard arguments.count == 3 else { throw fail("this yield is not translated yet") }
        let stream = try value(arguments[2])
        let isOpen = "\(currentTasks()).streams[\(stream)].isOpen"
        write(try place(arguments[0]), "[t |-> IF \(isOpen) THEN \"enqueued\" ELSE \"terminated\"]")
        write(kids, "SilYield(\(currentTasks()), \(stream), \(try value(arguments[1])))")
        symbols[result] = .constant("0")
      case .finish, .fail:
        guard let last = arguments.last else { throw fail(instruction.text) }
        var error = "<<>>"
        if case .fail = call {
          let given = try value(arguments[0])
          error = "(IF \(given).t = \"some\" THEN <<\(given).v>> ELSE <<>>)"
        }
        write(kids, "SilFinish(\(currentTasks()), \(try value(last)), \(error))")
        symbols[result] = .constant("0")
      case .next:
        guard let last = arguments.last else { throw fail(instruction.text) }
        let stream = try value(last)
        write(
          kids,
          "IF \(currentTasks()).now THEN SilFinish(\(currentTasks()), \(stream), <<>>) ELSE \(currentTasks())"
        )
        try leave("await", awaiting: instruction, waiting: "stream |-> \(stream)")
      }
    }

    private func closureParts(_ symbol: Symbol) throws -> (name: String, captured: [Symbol]) {
      switch symbol {
      case .function(let name): return (name, [])
      case .closure(let name, let captured): return (name, captured)
      default: throw fail("this closure is not translated yet")
      }
    }

    /// Awaits the implementation of a protocol requirement for the type that `tag` names.
    private func awaitDispatch(
      _ instruction: SilInstruction, tag: String, targets: [SilTarget], captures: String?
    ) throws {
      let inputs = try instruction.operands.dropFirst().map(value)
      var seen: Set<String> = []
      var frame = ""
      for target in targets {
        guard seen.insert(target.tag).inserted, let callee = owner.module.functions[target.symbol]
        else { throw fail("dispatch to \(target.symbol) is not translated yet") }
        let captured = captures.map { captures in
          (0..<target.captures).map { "\(captures)[\($0 + 1)]" }
        }
        let chosen = try calleeFrame(callee, inputs + (captured ?? []))
        frame += "IF \(tag) = \"\(target.tag)\" THEN \(chosen) ELSE "
      }
      try leave(
        "go", awaiting: instruction,
        callee: "<<\(frame)Assert(FALSE, \"tla-swift can't model this indirect call\")>>")
    }

    /// Whether a closure keeps a copy of a value that it captured by address.
    private func takesCopy(_ closure: SilFunction, _ index: Int) -> Bool {
      let types = SilTranslator.parameterTypes(closure.type)
      let place = index - ((closure.blocks.first?.parameters.count ?? 0) - types.count)
      guard types.indices.contains(place) else { return false }
      return types[place].contains("@in_guaranteed ") || types[place].contains("@in ")
    }

    func spawn(_ closure: Int, _ instruction: SilInstruction, group: String? = nil) throws {
      let symbol: String
      let captures: [Symbol]
      switch try self.symbol(closure) {
      case .function(let name): (symbol, captures) = (name, [])
      case .closure(let name, let items): (symbol, captures) = (name, items)
      default: throw fail("spawning a task through a value is not translated yet")
      }
      guard let target = owner.module.functions[symbol], target.isAsync,
        let entry = target.blocks.first, let buffer = entry.parameters.first,
        buffer.type.hasPrefix("*"),
        entry.parameters.count == 1 + captures.count,
        !target.blocks.flatMap(\.instructions).contains(where: { $0.name == "throw_addr" })
      else { throw fail("this task closure is not translated yet") }
      var values = [owner.initialValue(String(buffer.type.dropFirst()))]
      var closures: [Int: PassedClosure] = [:]
      for (capture, parameter) in zip(captures, entry.parameters.dropFirst()) {
        if capture.isClosure, let passed = valueClosure(capture) {
          closures[values.count] = passed
          values.append("0")
          continue
        }
        switch capture {
        case .value(let text), .constant(let text): values.append(text)
        case .nothing: values.append("0")
        case .box(let place) where parameter.type.contains("@sil_weak "):
          let setters = [function, target].flatMap(\.blocks).flatMap(\.instructions).filter {
            $0.name == "store_weak" && !$0.text.contains(" to [init] ")
          }
          guard setters.isEmpty else {
            throw fail("a task capturing a weak variable that changes is not translated yet")
          }
          values.append(read(place))
        case .address(let place)
        where takesCopy(target, entry.parameters.firstIndex { $0.id == parameter.id } ?? 0):
          values.append(read(place))
        default: throw fail("a task capturing mutable storage is not translated yet")
        }
      }
      let frame = try makeFrame(
        target, values, closures: closures, isNewTask: true, returning: "c\(buffer.id)")
      let kids = Place(root: "kids")
      let list = read(kids)
      if group == nil { bind(instruction, "SilFreeId(\(list))") }
      let isStructured = instruction.name == "builtin" || group != nil
      write(
        kids, "SilSpawn(\(list), \(frame), \(isStructured ? "TRUE" : "FALSE"), \(group ?? "0"))")
      if group != nil { return }
      if let id = instruction.results.first, !escapes(id) {
        symbols[id] = .task("v\(id)")
        tasks.insert(id)
      }
    }

    /// Returns the lent value together with all that the function needs to go on.
    func lend(_ instruction: SilInstruction, from label: String) throws {
      guard instruction.operands.count == 1, let id = instruction.operands.first,
        let resume = silBetween(instruction.text + ",", "resume ", ","),
        let unwind = silBetween(instruction.text + ",", "unwind ", ",")
      else { throw fail("lending several values is not translated yet") }
      let lent = try symbol(id)
      var kept: [String] = []
      // A caller that throws ends the accessor at its unwind block, without the code after `yield`.
      for (at, next) in [(label, resume), (label + silUnwindMark, unwind)] {
        let names = inputs(next)
        let start = kept.count
        kept += names.map { current[$0] ?? $0 }
        var passed = names.indices.map { "silLive[\(start + $0 + 1)]" }
        for (index, name) in names.enumerated() where name == "g" || name == "h" {
          passed[index] = name
        }
        if case .address(let place) = lent, let index = names.firstIndex(of: place.root) {
          let path = place.steps.map { step -> String in
            switch step {
            case .field(let name): return ".\(name)"
            case .element(let index): return "[\(index + 1)]"
            case .payload: return ".v"
            case .index(let name):
              kept.append(name)
              return "[silLive[\(kept.count)]]"
            case .pointer(let name):
              kept.append(name)
              return "[silLive[\(kept.count)].o][silLive[\(kept.count)].i + 1]"
            case .indexBits: return ""
            }
          }.joined()
          passed[index] = path.isEmpty ? "silNew" : "[\(passed[index]) EXCEPT !\(path) = silNew]"
        }
        let target = "\(prefix)_\(next)"
        resumptions.append(
          (at, passed.isEmpty ? target : "\(target)(\(passed.joined(separator: ", ")))"))
      }
      let memory = returned.map { ", \($0) |-> \(current[$0] ?? $0)" }.joined()
      output +=
        "[k |-> \"yield\", r |-> \(try value(id)), at |-> \"\(label)\", live |-> <<\(kept.joined(separator: ", "))>>\(memory)]"
    }

    /// Lets an accessor go on after the caller has used the value it lent.
    func finish(_ accessor: Accessor, isAborted: Bool) {
      let lent = accessor.lent.map { current[$0] ?? $0 } ?? "\(accessor.answer).r"
      let memory = [
        accessor.usesGlobals ? current["g"] ?? "g" : "0",
        accessor.usesHeap ? current["h"] ?? "h" : "0",
      ]
      let mark = isAborted ? " \\o \"\(silUnwindMark)\"" : ""
      versions += 1
      let done = "call\(versions)"
      output +=
        "LET \(done) == \(accessor.name)_resume(\(accessor.answer).at\(mark), \(accessor.answer).live, \(lent), \(memory.joined(separator: ", "))) IN\n  "
      output += "IF \(done).k # \"ret\" THEN SilTrap(\(done).r) ELSE\n  "
      if accessor.usesGlobals { write(Place(root: "g"), "\(done).g") }
      if accessor.usesHeap { write(Place(root: "h"), "\(done).h") }
      for write in accessor.writes { self.write(write.place, "\(done).\(write.field)") }
    }

    /// Puts back the entry of a dictionary that the caller has changed.
    func finish(_ entry: Entry) {
      let dictionary = read(entry.dictionary)
      let slot = read(entry.slot)
      let value = entry.isOptional ? "\(slot).v" : slot
      let changed = "SilDictSet(\(dictionary), \(entry.key), \(value))"
      write(
        entry.dictionary,
        entry.isOptional
          ? "(IF \(slot).t = \"none\" THEN SilDictRemove(\(dictionary), \(entry.key)) ELSE \(changed))"
          : changed)
    }

    /// Lends the entry of a dictionary, or the default, which is made only when there is no entry.
    func lendEntry(_ instruction: SilInstruction, isOptional: Bool) throws {
      let ids = instruction.operands
      let keys = Array(typeArguments(instruction.text).prefix(1))
      try requirePlainNumbers(keys, Array(ids.dropFirst()))
      guard let last = ids.last else { throw fail(instruction.text) }
      let dictionary = try place(last)
      let key = "v\(instruction.results[1])"
      var wanted = try value(ids[1])
      if owner.typeWithOwnEquality(in: keys) != nil, let type = keys.first {
        wanted =
          "SilKeyIn(DOMAIN \(read(dictionary)), \(wanted), \(try keyFunctions(type).list))"
      }
      output += "LET \(key) == \(wanted) IN\n  "
      let known = "\(read(dictionary))[\(key)]"
      let slot = Place(root: "c\(instruction.results[0])")
      let missing: String
      if isOptional {
        missing = "SilNone"
      } else {
        let type = typeArguments(instruction.text).last ?? ""
        missing = try pureCall(ids[2], taking: [], returning: type)([])
      }
      let found = isOptional ? "[t |-> \"some\", v |-> \(known)]" : known
      write(slot, "(IF \(key) \\in DOMAIN \(read(dictionary)) THEN \(found) ELSE \(missing))")
      readNow(read(slot))
      symbols[instruction.results[0]] = .address(slot)
      symbols[instruction.results[1]] = .entry(
        Entry(dictionary: dictionary, key: key, slot: slot, isOptional: isOptional))
    }

    /// The elements of a set or dictionary in the order that this step of the search tries.
    private func ordered(_ type: String, _ value: String) throws -> String {
      guard owner.allowsOrder, let sequence = silOrderedSequence(type) else {
        throw fail(silChangingOrder)
      }
      owner.usesOrder = true
      return sequence.replacingOccurrences(of: "$0", with: value)
    }

    /// Values that are equal are the same value here, except that 0 equals -0 and NaN nothing.
    func requirePlainNumbers(_ types: [String], _ arguments: [Int]) throws {
      guard owner.holdsFloats(types) else { return }
      let values = try arguments.compactMap { id -> String? in
        switch try symbol(id) {
        case .value, .constant, .address: return try value(id)
        default: return nil
        }
      }
      output +=
        "IF SilFloatIsOdd(<<\(values.joined(separator: ", "))>>) THEN Assert(FALSE, \"tla-swift can't model a collection that compares a NaN or a negative zero\") ELSE\n  "
    }

    /// The == and the hash of a type that wrote one of them itself, or holds a type that did.
    private func keyFunctions(
      _ type: String
    ) throws -> (same: String, hash: (String, String) -> String, list: String) {
      let refusal = "\(type) defines its own ==, and collections that compare it"
      func find(_ requirement: String) throws -> SilFunction {
        let found = owner.module.superclasses(type).lazy.compactMap {
          self.owner.witness(requirement, of: $0)
        }.first
        guard owner.module.nominals[type]?.isForeign == false, let found else {
          throw fail("\(refusal) are not translated yet")
        }
        return found
      }
      let (equality, hashing) = (try find("static Equatable.=="), try find("Hashable.hash(into:)"))
      if let reason = owner.module.keyRefusal([equality.symbol, hashing.symbol]) {
        throw fail("\(refusal) are not translated yet, because it \(reason)")
      }
      func call(
        _ function: SilFunction, _ captured: [Symbol], _ types: [String], changesFirst: Bool
      ) throws -> ([String]) -> String {
        made += 1
        symbols[made] = .closure(function.symbol, captured)
        return try pureCall(made, taking: types, changesFirst: changesFirst)
      }
      let same = try call(equality, [.constant("\"\(type)\"")], [type, type], changesFirst: false)
      let hash = try call(hashing, [], ["Hasher", type], changesFirst: true)
      let sameText = "LAMBDA silA, silB : \(same(["silA", "silB"]))"
      return (
        sameText, { hash([$0, $1]) },
        "\(sameText), LAMBDA silA, silB : \(hash(["silA", "silB"]))"
      )
    }

    /// Puts the elements that a collection has in the place of arguments that are equal to them.
    private func replaceEqualKeys(
      _ base: String, _ types: [String], _ arguments: [Int]
    ) throws -> [Int] {
      if silKeyFreeCalls.contains(base) || base.contains("8IteratorV") { return arguments }
      let first = types.first ?? ""
      let isPart = isArrayType(first) || first.hasPrefix("Dictionary<") && first.hasSuffix(">.Keys")
      let key = isPart ? silArguments(first).first ?? "" : first
      guard let use = silKeyUse(base, type: first) else {
        throw fail(
          "\(key) defines its own ==, and \(owner.module.functions[base]?.name ?? owner.module.externalNames[base] ?? "the library function \(base.dropFirst())") is not translated for it yet"
        )
      }
      let functions = try keyFunctions(key)
      let isDictionary = base.hasPrefix("@$sSD")
      func container(_ index: Int) throws -> String {
        (isDictionary ? "DOMAIN " : "") + (try value(arguments[index]))
      }
      func replaced(_ index: Int, _ text: String) -> [Int] {
        versions += 1
        let name = "key\(versions)"
        output += "LET \(name) == \(text) IN\n  "
        made += 1
        symbols[made] = .value(name)
        var all = arguments
        all[index] = made
        return all
      }
      switch use {
      case .element(let index, let place):
        return replaced(
          index,
          "SilKeyIn(\(try container(place)), \(try value(arguments[index])), \(functions.list))")
      case .replacement(let index, let place):
        let given = try value(arguments[index])
        let known = "SilKeyIn(\(try container(place)), \(given), \(functions.list))"
        return replaced(
          index,
          "IF \(known) = \(given) THEN \(given) ELSE Assert(FALSE, \"tla-swift can't model a key that replaces an equal one\")"
        )
      case .item(let index, let place):
        return replaced(
          index,
          "SilItemIn(\(try container(place)), \(try value(arguments[index])), \(functions.same))")
      case .new(let index), .elements(let index, _):
        var known = "{}"
        if case .elements(_, let place) = use { known = try container(place) }
        let given = try value(arguments[index])
        let source = types.dropFirst().first ?? ""
        if base == "@$sSh12arrayLiteralShyxGxd_tcfC" || isArrayType(source) {
          return replaced(index, "SilKeysFrom(\(known), \(given), \(functions.list))")
        }
        guard source.isEmpty || source == "Set<\(key)>" else {
          throw fail(
            "\(key) defines its own ==, and a set with the elements of \(source) is not translated for it yet"
          )
        }
        return replaced(
          index, "{SilKeyIn(\(known), silOne, \(functions.list)) : silOne \\in \(given)}")
      case .newPairs(let index):
        versions += 1
        let (pairs, keys) = ("pairs\(versions)", "keys\(versions)")
        output += "LET \(pairs) == \(try value(arguments[index])) IN\n  "
        let firsts = "[silPlace \\in DOMAIN \(pairs) |-> \(pairs)[silPlace][1]]"
        output += "LET \(keys) == SilKeysFrom({}, \(firsts), \(functions.list)) IN\n  "
        return replaced(
          index, "[silPlace \\in DOMAIN \(pairs) |-> <<\(keys)[silPlace], \(pairs)[silPlace][2]>>]")
      }
    }

    func requireLibraryEquality(_ types: [String]) throws {
      if let type = owner.typeWithOwnEquality(in: types) {
        throw fail(
          "\(type) defines its own ==, and collections that compare it are not translated yet")
      }
    }

    /// Whether the field is one that the program declares, and not one inside a type of the library.
    func isDeclaredField(_ text: String) -> Bool {
      guard let path = text.components(separatedBy: "#").last, let dot = path.lastIndex(of: ".")
      else { return false }
      let field = path[path.index(after: dot)...].prefix { $0.isLetter || $0.isNumber || $0 == "_" }
      return owner.module.nominals[String(path[..<dot])]?.fields.contains { $0.name == field }
        == true
    }

    func caseName(_ text: String) -> String {
      let path = silBetween(text, "#", "!enumelt") ?? ""
      return path.split(separator: ".").last.map(String.init) ?? path
    }

    func caseTag(_ text: String) -> String {
      let path = silBetween(text, "#", "!enumelt") ?? ""
      return owner.symmetricCases[path] ?? "\"\(caseName(text))\""
    }

    /// Whether an address decides nothing but whether two things are the same one.
    func isOnlyComparedForEquality(_ id: Int) -> Bool {
      function.blocks.flatMap(\.instructions).filter { $0.operands.contains(id) }.allSatisfy {
        switch $0.name {
        case "load": return $0.results.allSatisfy(isOnlyComparedForEquality)
        case "builtin":
          return $0.text.hasPrefix("\"cmp_eq_RawPointer\"")
            || $0.text.hasPrefix("\"cmp_ne_RawPointer\"")
        default: return false
        }
      }
    }

    func lastField(_ text: String) -> String {
      let path = text[(text.range(of: "#", options: .backwards)?.upperBound ?? text.startIndex)...]
      return path.split(separator: ".").last.map(String.init) ?? ""
    }

    func translate(_ instruction: SilInstruction) throws {
      let text = instruction.text
      let ids = instruction.operands
      let id = instruction.results.first ?? -1
      if instruction.name == "end_access" { accesses.removeAll { $0.id == ids[0] } }
      if instruction.name == "begin_access", text.contains("[dynamic]") {
        try open(id, try place(ids[0]), isChanging: !text.hasPrefix("[read]"))
      }
      if SilTranslator.ignored.contains(instruction.name) { return }
      if instruction.name.hasPrefix("struct"),
        text.contains("#Substring.") || text.hasPrefix("$Substring ")
      {
        throw fail("the indices of a Substring are not translated yet")
      }
      if instruction.name.hasPrefix("struct"), text.contains("#ObjectIdentifier._value"),
        !isOnlyComparedForEquality(id)
      {
        throw fail("the address of an object is not translated yet")
      }
      if instruction.name.hasPrefix("struct"),
        text.contains("#_StringGuts.") || text.contains("#_StringObject.")
      {
        throw fail("the storage of a String is not translated yet")
      }
      switch instruction.name {
      case "integer_literal":
        let number = silSplit(text).last ?? ""
        if text.contains("Builtin.Int1,") {
          symbols[id] = .constant(number == "0" ? "FALSE" : "TRUE")
        } else if let value = Int(number) ?? UInt64(number).map({ Int(Int64(bitPattern: $0)) }) {
          symbols[id] = .constant(silInteger(value))
        } else {
          symbols[id] = .wide(isNegative: number.hasPrefix("-"))
        }
      case "float_literal":
        symbols[id] =
          silFloatLiteral(text).map(Symbol.constant)
          ?? .unsupported("the number \(text) of this size is not translated yet")
      case "string_literal":
        guard text.hasPrefix("utf8 ") else { throw fail("string literal \(text)") }
        let literal = String(text.dropFirst(5))
        if owner.module.textMode != .units {
          let text = try translateText(literal)
          // The descriptions of library functions name their arguments with a dollar sign.
          if text.contains("$") { bind(instruction, text) } else { symbols[id] = .constant(text) }
          return
        }
        guard literal.utf8.allSatisfy({ $0 < 0x80 }), !literal.contains("\\u") else {
          symbols[id] = .constant("SilNotAscii")
          return
        }
        owner.literals.insert(literal)
        if literal.contains("$") {
          bind(instruction, literal)
          return
        }
        symbols[id] = .constant(literal)
      case "metatype":
        guard let type = silBetween(text + "\u{0}", "$@thick ", ".Type\u{0}") else {
          symbols[id] = .nothing
          return
        }
        symbols[id] = typeName(concrete(type))
      case "value_metatype":
        let parts = silSplit(text)
        guard let type = silBetween(parts[0] + "\u{0}", "$@thick ", ".Type\u{0}").map(concrete)
        else { throw fail(text) }
        guard owner.module.nominals[type]?.kind == .object else {
          guard
            owner.module.nominals[type] != nil || SilTranslator.isScalar(type)
              || type.hasPrefix("(")
          else {
            throw fail("the type of a value of \(type) is not translated yet")
          }
          symbols[id] = typeName(type)
          return
        }
        guard
          owner.classes(under: type).allSatisfy({
            owner.module.nominals[$0]?.generics.isEmpty == true
          })
        else { throw fail("the type of an object of a generic class is not translated yet") }
        bind(instruction, objectClass(try value(ids[0])))
      case "existential_metatype":
        guard !text.contains(" : $AnyObject"), !text.contains(" : $*AnyObject") else {
          throw fail("the type of an AnyObject is not translated yet")
        }
        bind(instruction, "\(try value(ids[0])).t")
      case "open_existential_metatype":
        let type = try value(ids[0])
        bind(instruction, type)
        opened[id] = "v\(id)"
      case "objc_method" where silLockCall(text) != nil,
        "class_method" where silLockCall(text) != nil:
        symbols[id] = .function(silLockCall(text) ?? "")
      case "objc_method":
        guard let method = silBetween(text, "#", " "), silFoundationLibrary["@" + method] != nil
        else {
          throw fail("the Objective-C method \(text.prefix { $0 != ":" }) is not translated yet")
        }
        symbols[id] = .function("@" + method)
      case "function_ref":
        let symbol = String(text.prefix { $0 != " " })
        symbols[id] = .function(symbol)
      case "global_addr":
        let symbol = String(text.prefix { $0 != " " })
        if symbol == silEmptyArray {
          symbols[id] = .constant("<<>>")
          return
        }
        guard !symbol.hasPrefix(silEmptyStorage) else {
          throw fail("the storage of a set or dictionary is not translated yet")
        }
        owner.addressedGlobals.insert(owner.globalField(symbol))
        symbols[id] = .address(Place(root: "g", steps: [.field(owner.globalField(symbol))]))
      case "pointer_to_address":
        guard case .value(let pointer) = try symbol(ids[0]) else {
          symbols[id] = try symbol(ids[0])
          return
        }
        output += "LET v\(id) == \(pointer) IN\n  "
        symbols[id] = .address(Place(root: "h", steps: [.pointer("v\(id)")]))
      case "address_to_pointer":
        let address = try symbol(ids[0])
        if case .address(let place) = address, case .field("handle") = place.steps.last,
          function.usesMutex
        {
          symbols[id] = address
          return
        }
        if case .address(let place) = address, let pointer = pointer(to: place) {
          symbols[id] = .value(pointer)
        } else {
          symbols[id] = address
        }
      case "unchecked_bitwise_cast" where text.hasSuffix(" to $Builtin.ImplicitActor"):
        symbols[id] = try symbol(ids[0])
      case "unchecked_bitwise_cast", "unconditional_checked_cast":
        let type = text.components(separatedBy: " to ").last ?? ""
        guard owner.module.nominals[String(type.drop { $0 == "$" })]?.kind == .object else {
          throw fail("the SIL instruction \(instruction.name) is not translated yet")
        }
        if instruction.name == "unconditional_checked_cast" {
          let object = try value(ids[0])
          output +=
            "IF ~\(isObject(object, of: String(type.drop { $0 == "$" }))) THEN SilTrap(\"Could not cast value\") ELSE\n  "
        }
        symbols[id] = try symbol(ids[0])
      case "ref_to_unmanaged", "strong_copy_unmanaged_value", "unmanaged_to_ref":
        owner.usesUnmanaged = true
        symbols[id] = try symbol(ids[0])
      case "begin_access", "end_init_let_ref",
        "begin_borrow", "copy_value", "move_value", "unchecked_trivial_bit_cast",
        "unchecked_ref_cast", "upcast",
        "raw_pointer_to_ref", "mark_dependence", "thin_to_thick_function",
        "convert_function",
        "convert_escape_to_noescape":
        symbols[id] = try symbol(ids[0])
      case "ref_element_addr" where instruction.results.isEmpty: return
      case "convert_optional_function":
        throw fail("a closure whose type differs by an optional is not translated yet")
      case "struct_element_addr", "ref_element_addr":
        var field = lastField(text)
        if text.contains("#_MutexHandle.") {
          symbols[id] = try symbol(ids[0])
          return
        }
        if text.contains("#Mutex.handle") || text.contains("#Mutex.value") {
          symbols[id] = .address(try place(ids[0]).adding(.field(field)))
          return
        }
        if instruction.name == "ref_element_addr", let owner = silBetween(text, "#", ".\(field)") {
          field = self.owner.module.nominals[owner]?.renamedFields[field] ?? field
        }
        if text.contains("#ManagedBuffer.header") {
          let object = try value(ids[0])
          output +=
            "LET v\(id) == [o |-> \(current["h"] ?? "h")[\(object)].header, i |-> 0] IN\n  "
          symbols[id] = .address(Place(root: "h", steps: [.pointer("v\(id)")]))
          return
        }
        if field == SilObservation.registrar {
          current["c\(id)"] = "0"
          symbols[id] = .address(Place(root: "c\(id)"))
        } else if instruction.name == "ref_element_addr" {
          symbols[id] = .address(
            Place(root: "h", steps: [.index(try value(ids[0])), .field(field)]))
        } else {
          let base = try place(ids[0])
          if text.contains("#String.Index._rawBits") {
            symbols[id] = .address(base.adding(.indexBits))
            return
          }
          if text.contains("#DefaultStringInterpolation._storage")
            || ["_value", "native", "rawValue", "_rawValue"].contains(field)
              && !isDeclaredField(text)
          {
            symbols[id] = .address(base)
            return
          }
          let type = silBetween(text, "#", ".\(field)") ?? ""
          guard owner.module.nominals[type] != nil else {
            throw fail("the struct \(type) is not translated yet")
          }
          symbols[id] = .address(base.adding(.field(field)))
        }
      case "struct_extract":
        let field = lastField(text)
        if text.contains("#String.Index._rawBits") {
          bind(instruction, try value(ids[0]))
          symbols[id] = .indexBits("v\(id)")
        } else if ["_value", "_buffer", "_storage", "rawValue", "_guts", "native", "_rawValue"]
          .contains(
            field),
          !text.contains(".RawValue"), !isDeclaredField(text)
        {
          symbols[id] = try symbol(ids[0])
        } else {
          bind(instruction, "\(try value(ids[0])).\(field)")
        }
      case "tuple_element_addr":
        guard let index = Int(silSplit(text).last ?? "") else { throw fail(text) }
        symbols[id] = .address(try place(ids[0]).adding(.element(index)))
      case "tuple_extract":
        guard let index = Int(silSplit(text).last ?? "") else { throw fail(text) }
        if case .newArray(let root) = try symbol(ids[0]) {
          symbols[id] = .address(Place(root: root, steps: index == 0 ? [] : [.element(0)]))
          return
        }
        bind(instruction, "\(try value(ids[0]))[\(index + 1)]")
      case "ref_tail_addr":
        guard case .value(let object) = try symbol(ids[0]) else {
          symbols[id] = .address(try place(ids[0]).adding(.element(0)))
          return
        }
        guard returned.contains("h") else {
          throw fail("an unmanaged tail address is not translated yet")
        }
        output += "LET v\(id) == [o |-> \(current["h"] ?? "h")[\(object)].tail, i |-> 0] IN\n  "
        symbols[id] = .address(Place(root: "h", steps: [.pointer("v\(id)")]))
      case "index_addr":
        var target = try place(ids[0])
        if let pointer = pointer(to: target) {
          output += "LET v\(id) == SilMove(\(pointer), \(try value(ids[1]))) IN\n  "
          symbols[id] = .address(Place(root: "h", steps: [.pointer("v\(id)")]))
          return
        }
        guard case .element(let start) = target.steps.last, let offset = Int(try value(ids[1]))
        else {
          throw fail("an address computed from an index is not translated yet")
        }
        target.steps[target.steps.count - 1] = .element(start + offset)
        symbols[id] = .address(target)
      case "begin_apply": try translateYield(instruction)
      case "init_existential_metatype":
        if case .nothing = try symbol(ids[0]) {
          guard let type = silBetween(text, "$@thin ", ".Type") else { throw fail(text) }
          symbols[id] = typeName(concrete(type))
        } else {
          symbols[id] = try symbol(ids[0])
        }
      case "init_existential_ref" where text.hasSuffix(", $any Actor"):
        // Only `hop_to_executor` uses it, and it needs no more than the object.
        symbols[id] = try symbol(ids[0])
      case "init_existential_ref":
        guard let first = silSplit(text).first,
          let marker = first.range(of: " : $", options: .backwards)
        else { throw fail(text) }
        // Any object can be AnyObject, and it already carries its class.
        if silSplit(text).last == "$AnyObject" {
          symbols[id] = try symbol(ids[0])
          return
        }
        let type = concrete(String(first[marker.upperBound...]))
        let tag = try existentialTag(type)
        bind(instruction, "[t |-> \(tag), v |-> \(try value(ids[0]))]")
      case "open_existential_ref" where text.contains(" : $AnyObject to "):
        symbols[id] = try symbol(ids[0])
      case "open_existential_addr", "open_existential_ref":
        let box = try value(ids[0])
        let tag = "v\(id)tag"
        output += "LET \(tag) == \(box).t IN\n  "
        opened[id] = tag
        if instruction.name == "open_existential_addr" {
          symbols[id] = .address(try place(ids[0]).adding(.payload))
        } else {
          bind(instruction, "\(box).v")
        }
      case "init_existential_addr":
        guard let raw = silSplit(text).last, raw.hasPrefix("$") else { throw fail(text) }
        let type = concrete(String(raw.dropFirst()))
        let base = try place(ids[0])
        let tag = try existentialTag(type)
        write(base, "[t |-> \(tag), v |-> \(owner.initialValue(type))]")
        symbols[id] = .address(base.adding(.payload))
      case "keypath":
        let components = (silBetween(text + "\u{0}", "(root ", "\u{0}") ?? "").dropLast()
          .components(separatedBy: "; ").dropFirst()
        let parts = try components.map { component -> KeyPathPart in
          if component.hasPrefix("stored_property #") {
            let path = component.components(separatedBy: " : ")[0]
            let field = lastField(path)
            guard let type = silBetween(path, "#", ".\(field)"),
              let nominal = owner.module.nominals[type], nominal.kind == .object
            else { return .field(field) }
            return .object(nominal.renamedFields[field] ?? field)
          }
          if component.hasPrefix("optional_chain ") { return .chain }
          if component.hasPrefix("optional_force ") { return .force }
          if component.hasPrefix("optional_wrap ") { return .wrap }
          if component.hasPrefix("tuple_element #"),
            let index = silBetween(component, "#", " ").flatMap({ Int($0) })
          {
            return .element(index + 1)
          }
          guard
            component.hasPrefix("gettable_property ") || component.hasPrefix("settable_property "),
            let getter = silBetween(component, ", getter ", " : "),
            !component.contains(", indices ")
          else {
            let part =
              component.contains(", indices ")
              ? "a subscript" : String(component.prefix { $0 != " " && $0 != ":" })
            throw fail("a key path with \(part) is not translated yet")
          }
          return .getter(getter)
        }
        let fields = parts.compactMap { part -> String? in
          switch part {
          case .field(let name): return "\"\(name)\""
          case .element(let index): return "\(index)"
          case .object, .getter, .chain, .force, .wrap: return nil
          }
        }
        symbols[id] =
          fields.count == parts.count
          ? .constant("<<\(fields.joined(separator: ", "))>>") : .keyPath(parts)
      case "witness_method":
        let type = concrete(
          silSplit(text)[0].trimmingCharacters(in: CharacterSet(charactersIn: "$")))
        let requirement = silBetween(text, "#", " ") ?? ""
        let targets = owner.module.dispatch.targets(instruction)
        if let source = ids.first, let tag = opened[source] {
          guard !targets.isEmpty else {
            throw fail("no witness for \(requirement) is translated yet")
          }
          output += "LET v\(id) == \(tag) IN\n  "
          symbols[id] = .witness("v\(id)", targets)
          return
        }
        if let target = targets.first(where: { $0.tag == type }) {
          symbols[id] = .function(target.symbol)
          return
        }
        let operation = silBetween(requirement, "\"", "\"") ?? ""
        guard requirement == "Equatable.\"==\"" || requirement.hasPrefix("Comparable.\"") else {
          throw fail("a protocol requirement called on \(type) is not translated yet")
        }
        symbols[id] = try comparison(operation, String(requirement.prefix { $0 != "." }), type)
      case "class_method", "super_method":
        guard let method = silLookedUpMethod(instruction) else { throw fail(text) }
        let own = method.prefix { $0 != "." }
        let targets = owner.module.implementations(method)
        guard let first = targets.first else {
          let name = method.prefix { $0 != ":" }
          guard owner.module.possibleImplementations(method).isEmpty else {
            throw fail(
              "\(name) names two methods that take the same types, and SIL doesn't say which is called"
            )
          }
          throw fail("the method \(name) of a class is not translated yet")
        }
        if let other = targets.compactMap({ owner.module.functions[$0.symbol] }).first(where: {
          !hasSameOptionals(
            $0.type,
            String(text[(text.range(of: ", $@")?.lowerBound ?? text.endIndex)...].dropFirst(3)))
        }) {
          throw fail(
            "\(other.name) overrides a method whose optional it takes or returns without one, which is not translated yet"
          )
        }
        if targets.allSatisfy({ $0.symbol == first.symbol }) {
          symbols[id] = .function(first.symbol)
          return
        }
        guard instruction.name == "class_method", !function.type.contains("@dynamic_self"),
          targets.allSatisfy({ owner.module.nominals[$0.tag]?.generics.isEmpty == true })
        else { throw fail("a call to a method of a superclass of \(own) is not translated yet") }
        let receiver = try value(ids[0])
        let isType = method.contains("!allocator") || method.contains("(\(own).Type)")
        output += "LET v\(id) == \(isType ? receiver : objectClass(receiver)) IN\n  "
        symbols[id] = .witness("v\(id)", targets)
      case "partial_apply":
        guard case .function(let target) = try symbol(ids[0]) else { throw fail(text) }
        let list =
          silBetween(String(text[(text.firstIndex(of: "(") ?? text.startIndex)...]), "(", ")") ?? ""
        symbols[id] = .closure(target, try silValues(list).map(symbol))
      case "end_apply", "abort_apply":
        if case .accessor(let accessor) = try symbol(ids[0]) {
          finish(accessor, isAborted: instruction.name == "abort_apply")
        }
        if case .entry(let entry) = try symbol(ids[0]) { finish(entry) }
        // Combine stores the copy also when the code that changes it throws.
        if case .copy(let copy, let property) = try symbol(ids[0]) { write(property, read(copy)) }
        symbols[id] = .constant("0")
      case "struct":
        guard let open = text.range(of: " (") else { throw fail(text) }
        let type = String(text[text.index(after: text.startIndex)..<open.lowerBound])
        if SilTranslator.isScalar(type) {
          symbols[id] = try symbol(ids[0])
          return
        }
        if type == "StaticString",
          let pointer = function.blocks.flatMap(\.instructions).first(where: {
            $0.results == [ids[0]] && $0.text.hasPrefix("\"ptrtoint_Word\"")
          })?.operands.first
        {
          symbols[id] = try symbol(pointer)
          return
        }
        if type == "_Atomic32BitStorage" {
          symbols[id] = try symbol(ids[0])
          return
        }
        if type.hasPrefix("UnsafeMutablePointer<"), case .address = try symbol(ids[0]),
          function.usesMutex
        {
          symbols[id] = try symbol(ids[0])
          return
        }
        if isSilPointerType(type) {
          guard case .value = try symbol(ids[0]) else {
            throw fail("a pointer to a variable is not translated yet")
          }
          symbols[id] = try symbol(ids[0])
          return
        }
        if [
          "_BridgeStorage<", "_ArrayBuffer<", "_ContiguousArrayBuffer<", "Array<",
          "ContiguousArray<",
        ].contains(where: type.hasPrefix), ids.count == 1, type.hasSuffix(">") {
          // An array and the buffers inside it are all its sequence of elements.
          symbols[id] = try symbol(ids[0])
          return
        }
        guard let nominal = owner.module.nominals[type], nominal.fields.count == ids.count else {
          symbols[id] = .unsupported("the struct \(type) is not translated yet")
          return
        }
        let fields = try zip(nominal.fields, ids).map { "\($0.name) |-> \(try value($1))" }
        bind(instruction, fields.isEmpty ? "0" : "[\(fields.joined(separator: ", "))]")
      case "tuple":
        if ids.isEmpty {
          symbols[id] = .constant("0")
          return
        }
        bind(instruction, "<<\(try ids.map(value).joined(separator: ", "))>>")
      case "enum":
        var payload = ""
        if let id = ids.first, case .box(let place) = try symbol(id) {
          // Swift never changes the box of an indirect case, so the value in it stands for it.
          sealedBoxes.insert(place.root)
          payload = ", v |-> \(read(place))"
        } else if let id = ids.first {
          payload = ", v |-> \(try value(id))"
        }
        bind(instruction, "[t |-> \(caseTag(text))\(payload)]")
      case "unchecked_enum_data": bind(instruction, "\(try value(ids[0])).v")
      case "init_enum_data_addr", "unchecked_inplace_enum_data_addr",
        "unchecked_take_enum_data_addr":
        symbols[id] = .address(try place(ids[0]).adding(.payload))
      case "inject_enum_addr":
        let target = try place(ids[0])
        let tag = caseName(text)
        let owned = (silBetween(text, "#", "!enumelt") ?? "").split(separator: ".").dropLast()
          .joined(separator: ".")
        let nominalHasPayload: Bool
        if owned == "Optional" {
          nominalHasPayload = tag == "some"
        } else if let known = owner.module.nominals[owned]?.cases.first(where: { $0.name == tag }) {
          nominalHasPayload = known.payload != nil
        } else {
          throw fail("the enum \(owned) is not known")
        }
        write(
          target, "[t |-> \(caseTag(text))\(nominalHasPayload ? ", v |-> \(read(target)).v" : "")]")
      case "alloc_stack":
        let root = "c\(id)"
        let type = text[(text.firstIndex(of: "$") ?? text.startIndex)...].dropFirst()
        let name = silSplit(String(type)).first ?? ""
        current[root] = owner.initialValue(concrete(name))
        symbols[id] = .address(Place(root: root))
      case "alloc_existential_box":
        guard let raw = silSplit(text).last, raw.hasPrefix("$") else { throw fail(text) }
        let type = concrete(String(raw.dropFirst()))
        let root = "c\(id)"
        current[root] = "[t |-> \(try existentialTag(type)), v |-> \(owner.initialValue(type))]"
        symbols[id] = .address(Place(root: root))
      case "alloc_box":
        guard let dollar = text.firstIndex(of: "$"),
          let type = boxFieldType(String(text[text.index(after: dollar)...]))
        else { throw fail(text) }
        let root = "c\(id)"
        current[root] = owner.initialValue(concrete(type))
        symbols[id] = .box(Place(root: root))
      case "project_box":
        guard let box = ids.first, silSplit(text).last == "0" else { throw fail(text) }
        switch try symbol(box) {
        case .box(let place): symbols[id] = .address(place)
        case .value(let name):
          sealedBoxes.insert(name)
          symbols[id] = .address(Place(root: name))
        default: throw fail(text)
        }
      case "project_existential_box":
        guard let box = ids.first else { throw fail(text) }
        symbols[id] = .address(try place(box).adding(.payload))
      case "store_weak": write(try place(ids[1]), try value(ids[0]))
      case "load_weak":
        owner.usesWeak = true
        bind(instruction, read(try place(ids[0])))
      case "load":
        let source = try place(ids[0])
        if source.isIndexBits {
          bind(instruction, read(source))
          symbols[id] = .indexBits("v\(id)")
        } else {
          bind(instruction, read(source))
        }
      case "store":
        let target = try place(ids[1])
        guard !target.isIndexBits else {
          throw fail("the bits of a String.Index are changed, which is not translated yet")
        }
        write(target, try value(ids[0]))
      case "copy_addr": write(try place(ids[1]), read(try place(ids[0])))
      case "alloc_ref":
        let type = String(text[(text.lastIndex(of: "$") ?? text.startIndex)...].dropFirst())
        if SilObservation.isSubject(type) {
          symbols[id] = .constant("0")
          return
        }
        guard let nominal = owner.module.nominals[type] else { throw fail("class \(type)") }
        if let reason = nominal.layoutRefusal { throw fail(reason) }
        let fields =
          ["cls |-> \"\(silWithoutArguments(type))\""]
          + nominal.fields.map { "\($0.name) |-> \(owner.initialValue($0.type))" }
        let object = fields.isEmpty ? "0" : "[\(fields.joined(separator: ", "))]"
        write(Place(root: "h"), "Append(\(current["h"] ?? "h"), \(object))")
        bind(instruction, "Len(\(current["h"] ?? "h"))")
      case "builtin": try translateBuiltin(instruction)
      case "is_unique", "begin_cow_mutation":
        // Whether an object is shared isn't tracked, and copying it is always allowed.
        if instruction.name == "is_unique", !isLibraryStorage(ids[0]) {
          owner.asksWhetherShared = true
        }
        symbols[instruction.results[0]] = .constant("FALSE")
        if instruction.results.count > 1 { symbols[instruction.results[1]] = try symbol(ids[0]) }
      case "end_cow_mutation", "unchecked_addr_cast": symbols[id] = try symbol(ids[0])
      case "select_enum", "select_enum_addr":
        let subject = try value(ids[0])
        var parts = silSplit(
          String(
            text[..<(text.range(of: " : $", options: .backwards)?.lowerBound ?? text.endIndex)])
        ).dropFirst().reversed().map { $0 }
        guard let last = parts.first.flatMap({ silValues($0).last }) else { throw fail(text) }
        var expression = try value(last)
        parts.removeFirst()
        for part in parts {
          guard let chosen = silValues(part).last else { throw fail(text) }
          expression =
            "IF \(subject).t = \(caseTag(part)) THEN \(try value(chosen)) ELSE \(expression)"
        }
        bind(instruction, expression)
      case "callback":
        let table = try value(ids[0])
        bind(instruction, "SilAnswer(\(table), \(try ids.dropFirst().first.map(value) ?? "0"))")
      case "cond_fail":
        let message = silBetween(text, "\"", "\"") ?? "a failed check"
        output += "IF \(try value(ids[0])) THEN SilTrap(\"\(message)\") ELSE\n  "
      case "unreachable": output += "SilTrap(\"unreachable code\")"
      case "return":
        if let field = owner.scheduler.childResults[prefix] {
          output += result("ret", current[field] ?? field)
        } else {
          output += result("ret", try value(ids[0]))
        }
      case "throw": output += result("throw", try value(ids[0]))
      case "unwind": output += result("ret", "0")
      case "throw_addr":
        let types = SilTranslator.parameterTypes(function.type)
        guard let entry = function.blocks.first, entry.parameters.count > types.count else {
          throw fail("an error thrown by address")
        }
        let error = Place(root: "c\(entry.parameters[entry.parameters.count - types.count - 1].id)")
        output += result("throw", read(error))
      case "br", "cond_br": try translateBranch(instruction)
      case "checked_cast_addr_br", "unconditional_checked_cast_addr":
        let parts = silSplit(text)
        guard ids.count == 2, let raw = silBetween(parts[0], " to ", " in "),
          let source = silBetween(" " + parts[0], " ", " in ")
        else { throw fail(text) }
        let type = concrete(raw)
        guard source.hasSuffix(" Any") || source == "Any" || source.contains("any "),
          SilTranslator.isScalar(type) || owner.module.nominals[type] != nil
            || [
              "String", "Character", "Data", "NSNumber", "NSNull", "Optional<Any>", "Array<Any>",
              "Dictionary<String, Any>",
            ].contains(type)
        else { throw fail("casting \(source) to \(type) is not translated yet") }
        let box = try value(ids[0])
        let target = try place(ids[1])
        if type == "Optional<Any>" {
          write(target, "[t |-> \"some\", v |-> \(box)]")
        } else {
          let tag = try existentialTag(type)
          let failure = parts.count == 3 ? jump(parts[2], []) : "SilTrap(\"Could not cast value\")"
          var matches = "\(box).t = \(tag)"
          var contents = "\(box).v"
          if type == "NSNumber" {
            matches +=
              " \\/ \(box).t \\in {\"Int\", \"Int8\", \"UInt8\", \"Int16\", \"UInt16\", \"Int32\", \"UInt32\", \"Int64\", \"UInt64\", \"UInt\", \"Bool\", \"Float\", \"Double\"}"
            contents = "IF \(box).t = \(tag) THEN \(contents) ELSE SilNumber(\(box).t, \(contents))"
          } else if SilTranslator.isScalar(type) {
            output +=
              "IF \(box).t = \"NSNumber\" THEN Assert(FALSE, \"tla-swift can't unbox NSNumber as \(type)\") ELSE\n  "
          }
          output += "IF ~(\(matches)) THEN \(failure) ELSE\n  "
          write(target, contents)
        }
        if parts.count == 3 { output += jump(parts[1], []) }
      case "checked_cast_br":
        let parts = silSplit(text)
        guard parts.count == 3, let type = parts[0].components(separatedBy: " to ").last,
          let object = ids.first
        else { throw fail(text) }
        let target = String(type.drop { $0 == "$" })
        guard owner.module.nominals[target]?.kind == .object else {
          throw fail("casting to \(target) is not translated yet")
        }
        let value = try value(object)
        func go(_ label: String) -> String {
          let takes = blocks.first { $0.label == label }?.parameters.isEmpty == false
          return jump(label, takes ? [value] : [])
        }
        output +=
          "IF \(isObject(value, of: target)) THEN \(go(parts[1])) ELSE \(go(parts[2]))"
      case "switch_enum", "switch_enum_addr": try translateSwitch(instruction)
      case "apply", "try_apply", "await", "try_await": try translateCall(instruction)
      case "main_run": try runOnMain(instruction)
      case "hop": try hop(instruction)
      case "pause": try leave("await", to: resumption(instruction), on: SilPlace.same)
      case "join": try waitForChild(instruction)
      case "joined": symbols[id] = .nothing
      case "cancel_child":
        write(Place(root: "kids"), "SilCancel(\(currentTasks()), \(try childIndex(ids[0])))")
      case "child_result", "child_branch": try readChild(instruction)
      default:
        throw fail("the SIL instruction \(instruction.name) is not translated yet")
      }
    }

    /// A type is known by its name.
    private func typeName(_ type: String) -> Symbol {
      guard !type.contains("@"), !type.contains("\""),
        !SilTranslator.genericNames(function.type).contains(type)
      else { return .unsupported("the type \(type) as a value is not translated yet") }
      return .constant(nameText(type))
    }

    /// A name of the program as text.
    private func nameText(_ name: String) -> String {
      let written = silWritten(name)
      if written == name { return "\"\(name)\"" }
      // A proof and a comparison of functions have only ASCII text.
      if owner.module.textMode == .units { return "SilNotAscii" }
      return silTlaText(written.precomposedStringWithCanonicalMapping)
    }

    /// Swift stops when two accesses to one variable or property overlap and one of them changes it.
    private func open(_ id: Int, _ place: Place, isChanging: Bool) throws {
      for other in accesses where isChanging || other.isChanging {
        guard other.place.root == place.root,
          let (name, object) = checkedStorage(place),
          let (otherName, otherObject) = checkedStorage(other.place), name == otherName
        else { continue }
        guard
          object == otherObject || openedHere.contains(other.id)
            || namesOutside.contains(otherObject)
        else { throw fail("overlapping accesses to \(name) are not translated yet") }
        let isSame = object == otherObject ? "TRUE" : "\(object) = \(otherObject)"
        output += "IF \(isSame) THEN SilTrap(\"overlapping accesses to \(name)\") ELSE\n  "
      }
      accesses.append((id, place, isChanging))
      openedHere.insert(id)
    }

    /// The global variable, or the stored property and its object, that an access is checked for.
    private func checkedStorage(_ place: Place) -> (name: String, object: String)? {
      switch (place.root, place.steps.first, place.steps.dropFirst().first) {
      case ("g", .field(let name), _): return (name, "")
      case ("h", .index(let object), .field(let name)): return (name, object)
      default: return nil
      }
    }

    func existentialTag(_ type: String) throws -> String {
      guard !type.contains("@opened"), !type.contains("\""), !type.hasPrefix("Optional<"),
        owner.module.nominals[type]?.kind != .object
          || owner.module.nominals[silWithoutArguments(type)]?.isFinalClass == true,
        !SilTranslator.genericNames(function.type).contains(type)
      else { throw fail("erasing \(type) is not translated yet") }
      return "\"\(type)\""
    }

    func destination(_ text: String) throws -> String {
      let label = String(text.prefix { $0.isLetter || $0.isNumber })
      let arguments = text.contains("(") ? try silValues(text).map(value) : []
      return jump(label, arguments)
    }

    func translateBranch(_ instruction: SilInstruction) throws {
      let parts = silSplit(instruction.text)
      if instruction.name == "br" {
        output += try destination(instruction.text)
      } else {
        output +=
          "IF \(try value(instruction.operands[0])) THEN \(try destination(parts[1])) ELSE \(try destination(parts[2]))"
      }
    }

    func translateSwitch(_ instruction: SilInstruction) throws {
      let subject = try value(instruction.operands[0])
      let isAddress = instruction.name == "switch_enum_addr"
      var text = silUnexpectedCase
      for part in silSplit(instruction.text).dropFirst().reversed() {
        guard let colon = part.range(of: ": ", options: .backwards) else {
          text = jump(String(part.dropFirst("default ".count)), [])
          continue
        }
        let label = String(part[colon.upperBound...])
        let takesPayload =
          !isAddress && blocks.first { $0.label == label }?.parameters.isEmpty == false
        text =
          "IF \(subject).t = \(caseTag(part)) THEN \(jump(label, takesPayload ? ["\(subject).v"] : [])) ELSE \(text)"
      }
      output += text
    }

    /// `after` runs when the call has returned, and `normalValue` is what a `try_apply` passes on.
    func translateCall(
      _ instruction: SilInstruction, normalValue: (() -> String)? = nil,
      after: () throws -> Void = {}
    ) throws {
      let text = instruction.text
      let isAwait = instruction.name == "await" || instruction.name == "try_await"
      guard let callee = instruction.operands.first else { throw fail(text) }
      var captured: [Symbol] = []
      let symbol: String
      switch try self.symbol(callee) {
      case .function(let name): symbol = name
      case .closure(let name, let values): (symbol, captured) = (name, values)
      case .witness(let tag, let targets) where isAwait:
        try awaitDispatch(instruction, tag: tag, targets: targets, captures: nil)
        return
      case .witness(let tag, let targets):
        try dispatch(instruction, tag: tag, targets: targets)
        return
      case .value(let closure):
        let known = owner.module.dispatch.targets(instruction)
        let targets = known.isEmpty ? owner.module.dispatch.passedTables(instruction) : known
        guard !targets.isEmpty else {
          throw fail(
            "a stored closure of type \(text.components(separatedBy: " : $").last ?? text) has no known implementation"
          )
        }
        if isAwait {
          try awaitDispatch(
            instruction, tag: "\(closure).t", targets: targets, captures: "\(closure).v")
        } else {
          try dispatch(
            instruction, tag: "\(closure).t", targets: targets, captures: "\(closure).v")
        }
        return
      default: throw fail("a call through a value is not translated yet")
      }
      let base = owner.module.libraryName(symbol)
      copiedTypes = owner.module.copies[symbol]?.types
      let isTry = instruction.name == "try_apply"
      guard let open = text.firstIndex(of: "(") else { throw fail(text) }
      var argumentText = String(text[open...])
      if let generic = text.firstIndex(of: "<"), generic < open {
        var depth = 0
        for index in text[generic...].indices {
          if text[index] == "<" { depth += 1 }
          if text[index] == ">" {
            depth -= 1
            if depth == 0 {
              argumentText = String(text[text.index(after: index)...])
              break
            }
          }
        }
      }
      var arguments = silValues(silBetween(argumentText, "(", ")") ?? "")
      for value in captured {
        spare -= 1
        symbols[spare] = value
        arguments.append(spare)
      }
      if base == silNewLock {
        write(
          Place(root: "h"), "Append(\(current["h"] ?? "h"), [cls |-> \"NSLock\", isHeld |-> FALSE])"
        )
        bind(instruction, "Len(\(current["h"] ?? "h"))")
        return
      }
      if base == silLockTake || base == silLockLeave {
        owner.usesLocks = true
        guard let lock = arguments.last else { throw fail(text) }
        let held = Place(root: "h", steps: [.index(try value(lock)), .field("isHeld")])
        // Another call can hold it only across an await, and then taking it blocks the thread.
        output +=
          base == silLockTake
          ? "IF \(read(held)) THEN Assert(FALSE, \"tla-swift can't model taking a lock that is held, which blocks the thread\") ELSE\n  "
          : "IF ~\(read(held)) THEN SilTrap(\"a lock is released that nothing holds\") ELSE\n  "
        write(held, base == silLockTake ? "TRUE" : "FALSE")
        bind(instruction, "0")
        return
      }
      if let constant = silLibraryConstants[base], let id = instruction.results.first {
        current["c\(id)"] = constant
        symbols[id] = .address(Place(root: "c\(id)"))
        return
      }
      if let drain = silDrains[base], typeArguments(text).indices.contains(drain.type) {
        try takeElements(drain, &arguments, text)
      }
      if let call = SilMutexCall(base) {
        try useMutex(call, arguments, instruction)
        return
      }
      if base.hasPrefix("@$sSp"), base.contains("E10initialize2toyxn_tF"), arguments.count == 2,
        case .address(let target) = try self.symbol(arguments[1])
      {
        write(target, try value(arguments[0]))
        bind(instruction, "0")
        return
      }
      if base == silMainActorSymbol {
        symbols[instruction.results.first ?? -1] = .constant(SilPlace.main)
        return
      }
      if isSilSleep(base), !isAwait {
        // The clock that `sleep` takes when the program gives none.
        write(try place(arguments[0]), "0")
        symbols[instruction.results.first ?? -1] = .constant("0")
        return
      }
      if let call = SilStreamCall(base) {
        try useStream(call, base, arguments, instruction)
        return
      }
      if let call = SilContinuationCall(base) {
        try useContinuation(call, arguments, instruction)
        return
      }
      if let call = SilGroupCall(base) {
        try useGroup(call, arguments, instruction)
        return
      }
      if isAwait {
        if base == silYieldSymbol || isSilSleep(base) {
          if isSilSleep(base) { owner.sleeps = true }
          try leave(
            "await", awaiting: instruction,
            isAsleep: isSilSleep(base) && instruction.name == "try_await")
          return
        }
        let isLibrary = base.hasPrefix("@$ss") || base.hasPrefix("@$sSc")
        guard let target = owner.module.functions[symbol], !isLibrary else {
          let name = owner.module.functions[symbol]?.name ?? owner.module.externalNames[symbol]
          throw fail(
            "awaiting \(name ?? symbol) is not translated yet, because it is library code. Call it through a protocol, and check the program with a fake that conforms to it"
          )
        }
        var closures: [Int: PassedClosure] = [:]
        var values: [String] = []
        for (index, argument) in arguments.enumerated() {
          let item = try self.symbol(argument)
          if item.isClosure, let passed = valueClosure(item) {
            closures[index] = passed
            values.append("0")
          } else {
            values.append(try value(argument))
          }
        }
        let frame = try calleeFrame(target, values, closures: closures)
        try leave("go", awaiting: instruction, callee: "<<\(frame)>>")
        return
      }
      if isSilTaskInit(base) {
        let closure = try arguments.last { try self.symbol($0).isClosure }
        guard let closure else { throw fail("this task closure is not translated yet") }
        try spawn(closure, instruction)
        return
      }
      if SilCancellation.all.contains(base) {
        try useCancellation(base, arguments, instruction)
        return
      }
      if base == "@swift_readAtKeyPath", instruction.name == "begin_apply", arguments.count == 2 {
        let root = try value(arguments[0])
        let made = "c\(instruction.results[0])"
        if case .keyPath(let parts) = try self.symbol(arguments[1]) {
          current[made] = try follow(parts, from: root)
        } else {
          current[made] = "SilKeyPath(\(root), \(try value(arguments[1])))"
        }
        symbols[instruction.results[0]] = .address(Place(root: made))
        symbols[instruction.results[1]] = .constant("0")
        return
      }
      if base == "@swift_getAtKeyPath", arguments.count == 3,
        case .keyPath(let parts) = try self.symbol(arguments[2])
      {
        write(try place(arguments[0]), try follow(parts, from: try value(arguments[1])))
        symbols[instruction.results.first ?? -1] = .constant("0")
        return
      }
      if let place = SilObservation.closurePlace(base), let open = text.firstIndex(of: "(") {
        try runOnce(arguments, place, tail: String(text[open...]), instruction)
        return
      }
      if owner.module.comparesForNotice(owner.module.functions[symbol]) {
        bind(instruction, "TRUE")
        return
      }
      if let access = SilObservation.access(base) {
        try reachPublished(access, arguments, instruction)
        return
      }
      if let template = silLibrary[base] ?? silFloatLibrary[base] ?? silFoundationLibrary[base]
        ?? SilObservation.result(base)
      {
        let hasResultAddress = text.contains("-> @out ")
        let inputs = hasResultAddress ? Array(arguments.dropFirst()) : arguments
        var expression = template
        for (index, argument) in inputs.enumerated().reversed()
        where expression.contains("$\(index)") {
          expression = expression.replacingOccurrences(of: "$\(index)", with: try value(argument))
        }
        if hasResultAddress {
          write(try place(arguments[0]), expression)
          symbols[instruction.results.first ?? -1] = .constant("0")
        } else {
          bind(instruction, expression)
        }
        return
      }
      if let (operation, isSwapped, isNegated) = silDerivedOrder[base] {
        let type = typeArgument(text)
        guard case .function(let less) = try comparison(operation, "Comparable", type) else {
          throw fail(text)
        }
        let first = try value(arguments[isSwapped ? 1 : 0])
        let second = try value(arguments[isSwapped ? 0 : 1])
        let answer = try callComparison(less, first, second)
        bind(instruction, isNegated ? "(~\(answer))" : answer)
        return
      }
      if base == "@$ss5print_9separator10terminatoryypd_S2StF" {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if silNewArrays.contains(base) {
        guard let count = Int(try value(arguments[0])) else { throw fail(text) }
        let root = "c\(instruction.results[0])"
        current[root] =
          "<<\(Array(repeating: owner.initialValue(typeArgument(text)), count: count).joined(separator: ", "))>>"
        symbols[instruction.results[0]] = .newArray(root)
        return
      }
      if base == silArrayOfSequence, let made = instruction.results.first,
        let set = silUnordered(typeArguments(text).dropFirst().first ?? "")
      {
        let sorts = silSortsReading(made, in: function) { callee in
          function.blocks.flatMap(\.instructions).contains {
            $0.name == "function_ref" && $0.results == [callee]
              && owner.module.libraryName(String($0.text.prefix { $0 != " " })) == silSorted
          }
        }
        guard let sorts else {
          bind(
            instruction,
            try ordered(typeArguments(text).dropFirst().first ?? "", try value(arguments[0])))
          return
        }
        strictSorts.formUnion(sorts)
        bind(
          instruction,
          "SilAnyOrder(\(set.replacingOccurrences(of: "$0", with: try value(arguments[0]))))")
        return
      }
      if base == silSorted, let type = typeArguments(text).first {
        let unordered = silAnySequence(type)
        if let elements = unordered ?? silElements(type),
          let element = silElementType(type)
        {
          let items = elements.replacingOccurrences(of: "$0", with: try value(arguments[0]))
          let less = try pureComparison("<", element)
          let isStrict = unordered != nil || strictSorts.contains(instruction.results.first ?? -1)
          bind(instruction, "SilSort(\(items), \(less), \(isStrict ? "TRUE" : "FALSE"))")
          return
        }
      }
      if let kind = silOrderedIterators[base], let last = arguments.last {
        let generics = typeArguments(text)
        let type = kind.replacingOccurrences(of: "$", with: generics.joined(separator: ", "))
        try finish(instruction, arguments, try ordered(type, try value(last)))
        return
      }
      if base == "@$sSlsE5first7ElementQzSgvg", let last = arguments.last,
        case let type = typeArguments(text).first ?? "", silAnySequence(type) != nil
      {
        let all = try ordered(type, try value(last))
        let first = "[t |-> \"some\", v |-> Head(\(all))]"
        try finish(instruction, arguments, "(IF Len(\(all)) = 0 THEN SilNone ELSE \(first))")
        return
      }
      if let reason = silOrderRefusal(base) { throw fail(reason) }
      if let kind = silPureCalls[base] {
        if kind.usesKeys {
          let keys = Array(typeArguments(text).prefix(1))
          try requireLibraryEquality(keys)
          if owner.holdsFloats(keys) {
            throw fail("a dictionary made with floating-point keys is not translated yet")
          }
        }
        try call(kind, arguments, instruction)
        return
      }
      if let pointers = silPointerCall(base) {
        try callWithPointers(pointers, arguments, instruction)
        return
      }
      if silClosureLoop(base) != nil {
        for argument in arguments { symbols[argument] = try withoutThunk(self.symbol(argument)) }
      }
      if let loop = silClosureLoop(base) {
        let type = typeArguments(text).first ?? ""
        if loop.unordered == nil, silAnySequence(type) != nil {
          guard loop.canFollowAnyOrder else { throw fail(silChangingOrder) }
          try call(loop, arguments, instruction)
          return
        }
        if try canLoop(arguments, loop) {
          try call(loop, arguments, instruction)
          return
        }
      }
      if base == "@$ss2eeoiySbx_xtSYRzSQ8RawValueRpzlF" {
        let type = typeArgument(text)
        switch owner.module.nominals[type]?.kind {
        case .enumeration:
          bind(instruction, "(\(try value(arguments[0])) = \(try value(arguments[1])))")
        // A stand-in for a type of another module has no fields to read.
        case .structure where owner.module.nominals[type]?.fields.map(\.name) == ["rawValue"]:
          bind(instruction, "(\(try value(arguments[0])) = \(try value(arguments[1])))")
        case .structure
        where owner.module.nominals[type]?.fields.contains { $0.name == "rawValue" } == true:
          bind(
            instruction,
            "(\(try value(arguments[0])).rawValue = \(try value(arguments[1])).rawValue)")
        default: throw fail("comparing \(type) by its raw value is not translated yet")
        }
        return
      }
      let types = typeArguments(text)
      // The mangled names of Set, Dictionary, and anything that needs Equatable.
      if ["@$sSh", "@$sSD"].contains(where: base.hasPrefix) || base.contains("SQ") {
        let compared =
          base.hasPrefix("@$sSD") && !base.contains("SQ") ? Array(types.prefix(1)) : types
        try requirePlainNumbers(compared, arguments)
        if owner.typeWithOwnEquality(in: compared) != nil {
          arguments = try replaceEqualKeys(base, compared, arguments)
        }
      }
      if base == "@$ss6HasherV7combineyyxSHRzlF", let type = types.first,
        owner.typeWithOwnEquality(in: [type]) != nil
      {
        let hasher = try place(arguments[1])
        let parts = try keyFunctions(type)
        write(hasher, parts.hash(read(hasher), try value(arguments[0])))
        symbols[instruction.results.first ?? -1] = .constant("0")
        return
      }
      if base == "@$sSS10describingSSx_tclufC" {
        try finish(
          instruction, arguments, try describe(types.first ?? "", try value(arguments[0])))
        return
      }
      if base == "@$ss26DefaultStringInterpolationV06appendC0yyxlF", let last = arguments.last {
        let text = try describe(types.first ?? "", try value(arguments[0]))
        try finish(instruction, arguments, "(\(try value(last)) \\o \(text))", changing: last)
        return
      }
      if owner.loopTests[function.symbol] != nil,
        let effect = silTestedIterator(base, type: types.first ?? "")
      {
        try apply(effect, arguments, instruction)
        return
      }
      if let effect = owner.effect(
        base, type: types.first ?? "", source: types.dropFirst().first ?? "")
      {
        if silSharingQuestions.contains(base) { owner.asksWhetherShared = true }
        try apply(effect, arguments, instruction)
        return
      }
      if instruction.name == "apply", let made = owner.module.functions[symbol]?.returnedClosure {
        let captured = try made.captured.map { try self.symbol(arguments[$0]) }
        let isShared = captured.contains { if case .address = $0 { true } else { false } }
        if !isShared {
          symbols[instruction.results.first ?? -1] = .closure(made.target, captured)
          return
        }
      }
      guard let target = owner.module.functions[symbol], let entry = target.blocks.first else {
        let name = owner.module.externalNames[symbol] ?? symbol
        if [
          "Foundation.Date.init() -> Foundation.Date", "Foundation.UUID.init() -> Foundation.UUID",
        ].contains(base) {
          throw fail("\(name) gives a different value each time; take it as a parameter instead")
        }
        throw fail("the library function \(name) is not described in TLA+ yet")
      }
      if let type = owner.iteratedCollection(target, types),
        let effect = owner.effect(silMakeIterator, type: type, source: "")
      {
        try apply(effect, arguments, instruction)
        return
      }
      if target.isGlobalAccessor {
        guard
          let global = target.blocks.flatMap(\.instructions).last(where: {
            $0.name == "global_addr"
          })
        else { throw fail("global \(target.name)") }
        let field = owner.globalField(String(global.text.prefix { $0 != " " }))
        owner.addressedGlobals.insert(field)
        symbols[instruction.results.first ?? -1] = .address(
          Place(root: "g", steps: [.field(field)]))
        return
      }
      var called = Version()
      let names = SilTranslator.genericNames(target.type)
      for (name, type) in zip(names, typeArguments(text)) { called.types[name] = type }
      var values: [String] = []
      var given: [(name: String, symbol: Symbol)] = []
      var boxes: [(field: String, place: Place)] = []
      for (index, argument) in arguments.enumerated() {
        var closure: (String, [Symbol])?
        switch try self.symbol(argument) {
        case .function(let name): closure = (name, [])
        case .closure(let name, let inside): closure = (name, inside)
        case .keyPath(let parts) where index < entry.parameters.count:
          called.keyPaths[entry.parameters[index].id] = parts
        case .box(let place):
          guard index < entry.parameters.count, boxFieldType(entry.parameters[index].type) != nil
          else { throw fail("passing a box as a value is not translated yet") }
          values.append(read(place))
          boxes.append(("c\(entry.parameters[index].id)", place))
        default: values.append(try value(argument))
        }
        guard let closure, index < entry.parameters.count else { continue }
        let id = entry.parameters[index].id
        func pack(_ target: String, _ captured: [Symbol], _ path: String) throws -> Version.Closure
        {
          Version.Closure(
            target: target,
            captured: try captured.enumerated().map { position, item -> Version.Capture in
              let inside = "\(path)k\(position)"
              switch item {
              case .box(let place):
                let isShared = given.contains {
                  if case .address(let other) = $0.symbol { return other.root == place.root }
                  return false
                }
                if isShared { throw fail("capturing a box and an alias is not translated yet") }
                given.append(("c\(inside)", .address(place)))
                return .box
              case .address:
                given.append(("c\(inside)", item))
                return .address
              case .keyPath(let parts): return .keyPath(parts)
              case .function(let name): return .closure(Version.Closure(target: name, captured: []))
              case .closure(let name, let captured):
                return .closure(try pack(name, captured, inside))
              case .value, .constant, .nothing:
                given.append(("v\(inside)", item))
                return .value
              default:
                throw fail("what a closure passed to \(target) captured is not translated yet")
              }
            })
        }
        called.closures[id] = try pack(closure.0, closure.1, "\(id)")
      }
      for item in given {
        switch item.symbol {
        case .address(let place): values.append(read(place))
        case .value(let text), .constant(let text): values.append(text)
        case .nothing: values.append("0")
        default: break
        }
      }
      let name = owner.operatorName(symbol, called)
      for box in boxes {
        let aliases = try arguments.map(self.symbol).filter {
          switch $0 {
          case .box(let place), .address(let place): return place.root == box.place.root
          default: return false
          }
        }
        guard aliases.count == 1 else {
          throw fail("passing a box and an alias is not translated yet")
        }
        for item in given {
          if case .address(let place) = item.symbol, place.root == box.place.root {
            throw fail("passing a box and an alias is not translated yet")
          }
        }
      }
      let usesGlobals = owner.usesGlobals(symbol, called)
      let usesHeap = owner.usesHeap(symbol, called)
      let usesTasks = owner.usesTasks(symbol, called)
      if usesTasks {
        owner.tasksKept.insert(symbol)
        values.append(current["kids"] ?? "kids")
      }
      if usesGlobals { values.append(current["g"] ?? "g") }
      if usesHeap { values.append(current["h"] ?? "h") }
      versions += 1
      let answer = "call\(versions)"
      output +=
        "LET \(answer) == \(name)\(values.isEmpty ? "" : "(\(values.joined(separator: ", ")))") IN\n  "
      let used = called.getters.reduce(into: owner.globalsUsed(symbol)) {
        $0.formUnion(owner.globalsUsed($1))
      }
      let inside = called.closures.values.flatMap(\.all).map(\.target)
      let parameterTypes = SilTranslator.parameterTypes(target.type)
      let resultAddresses = entry.parameters.count - parameterTypes.count
      for (index, argument) in arguments.enumerated() {
        // A closure can read what its caller only reads.
        let isOnlyRead =
          parameterTypes.indices.contains(index - resultAddresses)
          && isReadOnly(parameterTypes[index - resultAddresses])
        let closures = inside.filter { !isOnlyRead || owner.canChangeState($0) }
        guard case .address(let place) = try self.symbol(argument), place.root == "g",
          !isGuarded(place), case .field(let name) = place.steps.first,
          used.contains(name)
            || closures.contains(where: { owner.globalsUsed($0).contains(name) })
        else { continue }
        throw fail(
          "\(target.name) is given \(name) by address and also uses it directly, which Swift can stop at"
        )
      }
      let usedFields =
        usesHeap
        ? inside.reduce(into: owner.objectFieldsUsed(symbol)) {
          $0.formUnion(owner.objectFieldsUsed($1))
        } : []
      for (index, argument) in arguments.enumerated() where index >= resultAddresses {
        guard index < entry.parameters.count,
          parameterTypes[index - resultAddresses].contains("@inout")
            || isSilMutex(removeAttributes(parameterTypes[index - resultAddresses]).type),
          case .address(let place) = try self.symbol(argument), place.root == "h",
          !isGuarded(place),
          place.steps.count > 1, case .field(let name) = place.steps[1], usedFields.contains(name)
        else { continue }
        throw fail(
          "\(target.name) is given \(name) by address and also uses it directly, which Swift can stop at"
        )
      }
      func takeMemory() throws {
        if usesTasks { write(Place(root: "kids"), "\(answer).kids") }
        // The callee returns its own copy of memory, without what it wrote to the caller's places.
        if usesGlobals { write(Place(root: "g"), "\(answer).g") }
        if usesHeap { write(Place(root: "h"), "\(answer).h") }
        for box in boxes { write(box.place, "\(answer).\(box.field)") }
        for (index, argument) in arguments.enumerated() where index < entry.parameters.count {
          guard entry.parameters[index].type.hasPrefix("*") else { continue }
          let isOnlyRead =
            index >= resultAddresses && isReadOnly(parameterTypes[index - resultAddresses])
          if !isOnlyRead { write(try place(argument), "\(answer).c\(entry.parameters[index].id)") }
        }
        for item in given {
          if case .address(let place) = item.symbol { write(place, "\(answer).\(item.name)") }
        }
      }
      if instruction.name == "begin_apply" {
        guard !usesTasks else {
          throw fail("using tasks in an accessor is not translated yet")
        }
        guard instruction.results.count == 2 else {
          throw fail("\(target.name) lends several values, which is not translated yet")
        }
        let (lent, token) = (instruction.results[0], instruction.results[1])
        output += "LET v\(token) == \(answer) IN\n  "
        output +=
          "IF \(answer).k # \"yield\" THEN SilTrap(\(answer).r) ELSE\n  "
        if usesGlobals { write(Place(root: "g"), "\(answer).g") }
        if usesHeap { write(Place(root: "h"), "\(answer).h") }
        var writes: [(place: Place, field: String)] = []
        for (index, argument) in arguments.enumerated() where index < entry.parameters.count {
          guard entry.parameters[index].type.hasPrefix("*"),
            !parameterTypes[index - resultAddresses].contains("@in_guaranteed")
          else { continue }
          writes.append((try place(argument), "c\(entry.parameters[index].id)"))
        }
        let yielded = target.type.components(separatedBy: "@yields ").last ?? ""
        let isAddress = yielded.hasPrefix("@in")
        if isAddress {
          current["c\(lent)"] = "\(answer).r"
          symbols[lent] = .address(Place(root: "c\(lent)"))
        } else {
          output += "LET v\(lent) == \(answer).r IN\n  "
          symbols[lent] = .value("v\(lent)")
        }
        symbols[token] = .accessor(
          Accessor(
            name: name, answer: "v\(token)", lent: isAddress ? "c\(lent)" : nil, writes: writes,
            usesGlobals: usesGlobals, usesHeap: usesHeap))
        return
      }
      // The init of a class is called by the function that makes the object.
      let isOwnInit =
        function.name.contains(".__allocating_init(")
        && owner.module.functions[symbol]?.registersMemoryPressure == true
      if isOwnInit {
        let isRefused = "\(answer).k = \"skip\" /\\ \(answer).r = \(silPressureRefusal)"
        output += "IF \(isRefused) THEN \(result("skip", "\(answer).r")) ELSE\n  "
      }
      if function.isForwarding {
        owner.forwards[function.symbol] = symbol
        output += "IF \(answer).k = \"skip\" THEN \(result("skip", "\(answer).r")) ELSE\n  "
      }
      if isTry {
        try takeMemory()
        try after()
        try branch(on: answer, normalValue: normalValue?(), instruction)
        return
      }
      // TLC evaluates a LET only when it is used, so ask for the result: a call can trap.
      output += "IF \(answer).k # \"ret\" THEN SilTrap(\(answer).r) ELSE\n  "
      try takeMemory()
      try after()
      bind(instruction, "\(answer).r")
    }

    func dispatch(
      _ instruction: SilInstruction, tag: String, targets: [SilTarget], captures: String? = nil
    ) throws {
      guard ["apply", "try_apply"].contains(instruction.name), !targets.isEmpty else {
        throw fail("no implementation for this indirect call is translated yet")
      }
      let arguments = Array(instruction.operands.dropFirst())
      let inputs = try arguments.map(value)
      let usesHeap = targets.contains { owner.usesHeap($0.symbol) }
      let usesGlobals = targets.contains { owner.usesGlobals($0.symbol) }
      let heap = current["h"] ?? "h"
      let globals = current["g"] ?? "g"
      var expression = ""
      var writes: [Int]?
      var seen: Set<String> = []
      for target in targets {
        guard seen.insert(target.tag).inserted,
          let callee = owner.module.functions[target.symbol], let entry = callee.blocks.first,
          entry.parameters.count == arguments.count + target.captures,
          !callee.type.contains("@yields "), !callee.type.contains(") <"),
          !entry.parameters.suffix(target.captures).contains(where: {
            boxFieldType($0.type) != nil || $0.type.hasPrefix("*")
          })
        else { throw fail("dispatch to \(target.symbol) is not translated yet") }
        let types = SilTranslator.parameterTypes(callee.type)
        let indirect = entry.parameters.count - types.count
        let changed = arguments.indices.filter {
          entry.parameters[$0].type.hasPrefix("*")
            && ($0 < indirect || !types[$0 - indirect].contains("@in_guaranteed"))
        }
        guard writes == nil || writes == changed else { throw fail("incompatible indirect calls") }
        writes = changed
        var values = inputs
        if let captures {
          values += (0..<target.captures).map { "\(captures)[\($0 + 1)]" }
        }
        let hasGlobals = owner.usesGlobals(target.symbol)
        let hasHeap = owner.usesHeap(target.symbol)
        if hasGlobals { values.append(globals) }
        if hasHeap { values.append(heap) }
        let name = owner.operatorName(target.symbol, Version(), indirect: true)
        let args = values.isEmpty ? "" : "(\(values.joined(separator: ", ")))"
        var fields = ["k |-> choice.k", "r |-> choice.r"]
        for index in changed {
          fields.append("c\(index) |-> choice.c\(entry.parameters[index].id)")
        }
        if usesGlobals { fields.append("g |-> \(hasGlobals ? "choice.g" : globals)") }
        if usesHeap { fields.append("h |-> \(hasHeap ? "choice.h" : heap)") }
        expression +=
          "IF \(tag) = \"\(target.tag)\" THEN LET choice == \(name)\(args) IN IF choice.k = \"skip\" THEN choice ELSE [\(fields.joined(separator: ", "))] ELSE\n  "
      }
      versions += 1
      let answer = "call\(versions)"
      output +=
        "LET \(answer) == \(expression)Assert(FALSE, \"tla-swift can't model this indirect call\") IN\n  "
      let isTry = instruction.name == "try_apply"
      let failed = isTry ? "\(answer).k = \"skip\"" : "\(answer).k # \"ret\""
      output += "IF \(failed) THEN SilTrap(\(answer).r) ELSE\n  "
      if usesGlobals { write(Place(root: "g"), "\(answer).g") }
      if usesHeap { write(Place(root: "h"), "\(answer).h") }
      for index in writes ?? [] { write(try place(arguments[index]), "\(answer).c\(index)") }
      if isTry { try branch(on: answer, instruction) } else { bind(instruction, "\(answer).r") }
    }

    /// The function that compares two values of a type, as its conformance says.
    func comparison(_ operation: String, _ conformance: String, _ type: String) throws -> Symbol {
      // The compiler compares these to tell nil from a value. Each one has its own number.
      if operation == "==", type.hasSuffix(">.Continuation"), type.hasPrefix("Async") {
        return .function("@equal")
      }
      if silFloatTypes.contains(type) { return .function("@float\(operation)") }
      if type == "String.Index", owner.module.textMode != .units {
        return .function("@index\(operation)")
      }
      if SilTranslator.isScalar(type) || ["String", "String.Index", "UUID"].contains(type) {
        if operation == "==" { return .function("@equal") }
        guard type != "UUID" else { throw fail("the order of two UUIDs is not translated yet") }
        let order = type == "String" ? "text" : type.hasPrefix("UInt") ? "unsigned" : "signed"
        return .function("@\(order)\(operation)")
      }
      if ["ReversedCollection<Array<", "ReversedCollection<Range<Int>"].contains(
        where: type.hasPrefix),
        type.hasSuffix(">.Index")
      {
        return .function(operation == "==" ? "@equal" : "@reversed\(operation)")
      }
      if type.hasSuffix(">.Index"), let list = silBetween(type, "EnumeratedSequence", "< where "),
        let base = silArguments(list).first,
        ["Array<", "ContiguousArray<", "ArraySlice<", "Range<Int>"].contains(where: base.hasPrefix)
      {
        return .function("@enumerated\(operation)")
      }
      let name = "protocol witness for static \(conformance).\(operation) "
      guard
        let witness = owner.witness(name, of: type)
      else { throw fail("comparing two values of \(type) is not translated yet") }
      return .function(witness.symbol)
    }

    /// `<` as an operator of two values that can be given to an operator of the runtime.
    func pureComparison(_ operation: String, _ type: String) throws -> String {
      let compare = try pureOrder(operation, type)
      return "LAMBDA silA, silB : (\(compare("silA", "silB")))"
    }

    func pureOrder(_ operation: String, _ type: String) throws -> (String, String) -> String {
      guard case .function(let symbol) = try comparison(operation, "Comparable", type) else {
        throw fail("comparing two values of \(type) is not translated yet")
      }
      if let template = silLibrary[symbol] ?? silFloatLibrary[symbol] {
        return { first, second in
          template.replacingOccurrences(of: "$0", with: first)
            .replacingOccurrences(of: "$1", with: second)
        }
      }
      guard owner.module.functions[symbol]?.blocks.first?.parameters.count == 3,
        !owner.usesGlobals(symbol), !owner.usesHeap(symbol)
      else { throw fail("sorting \(type) with its own < is not translated yet") }
      let name = owner.operatorName(symbol)
      return { first, second in
        "LET silCall == \(name)(\(first), \(second), 0) IN "
          + "IF silCall.k = \"ret\" THEN silCall.r "
          + "ELSE Assert(FALSE, \"tla-swift can't model a < that stops the program\")"
      }
    }

    func callComparison(_ symbol: String, _ first: String, _ second: String) throws -> String {
      if let template = silLibrary[symbol] ?? silFloatLibrary[symbol] {
        return template.replacingOccurrences(of: "$0", with: first).replacingOccurrences(
          of: "$1", with: second)
      }
      guard owner.module.functions[symbol]?.blocks.first?.parameters.count == 3 else {
        throw fail(symbol)
      }
      var values = [first, second, "0"]
      let usesGlobals = owner.usesGlobals(symbol)
      let usesHeap = owner.usesHeap(symbol)
      if usesGlobals { values.append(current["g"] ?? "g") }
      if usesHeap { values.append(current["h"] ?? "h") }
      versions += 1
      let answer = "call\(versions)"
      output +=
        "LET \(answer) == \(owner.operatorName(symbol))(\(values.joined(separator: ", "))) IN\n  "
      output += "IF \(answer).k # \"ret\" THEN SilTrap(\(answer).r) ELSE\n  "
      if usesGlobals { write(Place(root: "g"), "\(answer).g") }
      if usesHeap { write(Place(root: "h"), "\(answer).h") }
      return "\(answer).r"
    }

    /// Reads the value at the end of a key path.
    private func follow(_ parts: [KeyPathPart], from root: String) throws -> String {
      let none = "[t |-> \"none\"]"
      var read = root
      /// Whether an optional before a `?` is nil, so that nothing after it runs.
      var isMissing: String?
      for part in parts {
        switch part {
        case .field(let name): read += ".\(name)"
        case .element(let index): read += "[\(index)]"
        case .object(let name): read = "\(current["h"] ?? "h")[\(read)].\(name)"
        case .getter(let getter): read = try callGetter(getter, read, unless: isMissing)
        case .chain, .force:
          versions += 1
          let optional = "optional\(versions)"
          output += "LET \(optional) == \(read) IN\n  "
          let isNone = "\(optional).t = \"none\""
          if case .chain = part {
            isMissing = isMissing.map { "(\($0) \\/ \(isNone))" } ?? isNone
          } else {
            let guarded = isMissing.map { "~\($0) /\\ \(isNone)" } ?? isNone
            output +=
              "IF \(guarded) THEN SilTrap(\"Unexpectedly found nil while unwrapping an Optional value\") ELSE\n  "
          }
          read = "\(optional).v"
        case .wrap: read = "[t |-> \"some\", v |-> \(read)]"
        }
      }
      return isMissing.map { "(IF \($0) THEN \(none) ELSE \(read))" } ?? read
    }

    /// Calls the function that a key path reads a computed property with, and returns what it read.
    /// When `isMissing` holds there is nothing to read, and the call is left out.
    func callGetter(_ symbol: String, _ root: String, unless isMissing: String? = nil) throws
      -> String
    {
      guard let target = owner.module.functions[symbol], let entry = target.blocks.first,
        entry.parameters.count == 2, SilTranslator.genericNames(target.type).isEmpty
      else {
        let name = owner.module.functions[symbol]?.name ?? symbol
        throw fail("\(name) is not translated yet, because the key path is generic")
      }
      let (result, type) = entry.parameters[0]
      var values = [owner.initialValue(String(type.dropFirst())), root]
      let usesGlobals = owner.usesGlobals(symbol)
      let usesHeap = owner.usesHeap(symbol)
      if usesGlobals { values.append(current["g"] ?? "g") }
      if usesHeap { values.append(current["h"] ?? "h") }
      versions += 1
      let answer = "call\(versions)"
      output +=
        "LET \(answer) == \(owner.operatorName(symbol))(\(values.joined(separator: ", "))) IN\n  "
      let isCalled = isMissing.map { "~(\($0)) /\\ " } ?? ""
      output += "IF \(isCalled)\(answer).k # \"ret\" THEN SilTrap(\(answer).r) ELSE\n  "
      for (root, isUsed) in [("g", usesGlobals), ("h", usesHeap)] where isUsed {
        let before = current[root] ?? root
        write(
          Place(root: root),
          isMissing.map { "(IF \($0) THEN \(before) ELSE \(answer).\(root))" }
            ?? "\(answer).\(root)")
      }
      return "\(answer).c\(result)"
    }

    func branch(on answer: String, normalValue: String? = nil, _ instruction: SilInstruction) throws
    {
      let text = instruction.text
      guard let normal = silBetween(text + ",", "normal ", ","),
        let failure = silBetween(text + ",", ", error ", ",")
      else { throw fail(text) }
      func takes(_ label: String) -> Bool {
        blocks.first { $0.label == label }?.parameters.isEmpty == false
      }
      let result = normalValue ?? "\(answer).r"
      output +=
        "IF \(answer).k \\notin {\"ret\", \"throw\"} THEN SilTrap(\(answer).r) ELSE IF \(answer).k = \"ret\" THEN \(jump(normal, takes(normal) ? [result] : [])) ELSE \(jump(failure, takes(failure) ? ["\(answer).r"] : []))"
    }

    func overlaps(_ first: Place, _ second: Place) -> Bool {
      guard first.root == second.root else { return false }
      return !zip(first.steps, second.steps).contains { a, b in
        if case .field(let one) = a, case .field(let other) = b { return one != other }
        return false
      }
    }

    /// Calls a closure with pointers to memory that is in the heap while it runs.
    func callWithPointers(
      _ kind: SilPointerCall, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      let closureIndex = try arguments.firstIndex { id in
        switch try symbol(id) {
        case .function, .closure: return true
        default: return false
        }
      }
      guard let closureIndex, let tail = instruction.text.range(of: ") : $") else {
        throw fail("a closure that takes a pointer is not known here")
      }
      let target: String
      switch try symbol(arguments[closureIndex]) {
      case .function(let name): target = name
      case .closure(let name, _): target = name
      default: throw fail("a closure that takes a pointer is not known here")
      }
      guard let closure = owner.module.functions[target], let entry = closure.blocks.first else {
        throw fail("a closure that is not written here is not translated yet")
      }
      func heap() -> String { current["h"] ?? "h" }
      func fresh(_ symbol: Symbol) -> Int {
        made += 1
        symbols[made] = symbol
        return made
      }
      func bound(_ text: String) -> Int {
        made += 1
        output += "LET v\(made) == \(text) IN\n  "
        symbols[made] = .value("v\(made)")
        return made
      }
      func add(_ contents: String) { write(Place(root: "h"), "Append(\(heap()), \(contents))") }

      let hasOut =
        instruction.text[tail.lowerBound...].components(separatedBy: " -> ").last?
        .contains("@out ") == true
      let results = hasOut ? 1 : 0
      let rest = arguments.indices.filter { $0 != closureIndex && $0 >= results }.map {
        arguments[$0]
      }
      var passed: [Int] = []
      var after: () throws -> Void = {}
      switch kind {
      case .array(let isMutable), .value(let isMutable):
        guard let source = rest.first else { throw fail(instruction.text) }
        let contents = try value(source)
        var isArray = false
        if case .array = kind { isArray = true }
        add(isArray ? contents : "<<\(contents)>>")
        let object = bound("Len(\(heap()))")
        let pointer = "[o |-> v\(object), i |-> 0]"
        passed = [
          bound(
            isArray
              ? "[_position |-> [t |-> \"some\", v |-> \(pointer)], count |-> Len(\(heap())[v\(object)])]"
              : pointer)
        ]
        let isPlace: Bool
        if case .address = try symbol(source) { isPlace = true } else { isPlace = false }
        after = { [self] in
          if isMutable, isPlace {
            write(try place(source), "\(heap())[v\(object)]\(isArray ? "" : "[1]")")
          }
          write(Place(root: "h"), "SilFree(\(heap()), v\(object))")
        }
      case .buffer(let header, let elements):
        guard let source = rest.last else { throw fail(instruction.text) }
        let object = bound(try value(source))
        if header { passed.append(bound("[o |-> \(heap())[v\(object)].header, i |-> 0]")) }
        if elements { passed.append(bound("[o |-> \(heap())[v\(object)].tail, i |-> 0]")) }
      case .makeBuffer:
        guard let capacity = rest.first else { throw fail(instruction.text) }
        let count = try value(capacity)
        output +=
          "IF \(count) < 0 THEN SilTrap(\"a buffer for a negative number of elements\") ELSE\n  "
        add("SilRepeat(0, \(count))")
        add("<<0>>")
        let ownClass = rest.last.map(className) ?? "?"
        add("[cls |-> \"\(ownClass)\", tail |-> Len(\(heap())) - 1, header |-> Len(\(heap()))]")
        let object = bound("Len(\(heap()))")
        passed = [object]
        let answer = fresh(.address(Place(root: "c\(made + 1)")))
        current["c\(answer)"] = "0"
        try callClosure(
          arguments[closureIndex], entry, closure, passed, answer, instruction, tail: "", id: answer
        )
        write(
          Place(root: "h"),
          "SilPut(\(heap()), [o |-> \(heap())[v\(object)].header, i |-> 0], <<\(read(Place(root: "c\(answer)")))>>)"
        )
        if instruction.name == "try_apply" {
          guard let normal = silBetween(instruction.text + ",", "normal ", ",") else {
            throw fail(instruction.text)
          }
          output += jump(normal, ["v\(object)"])
        } else {
          bind(instruction, "v\(object)")
        }
        return
      }
      let answer: Int
      if hasOut {
        answer = arguments[0]
      } else {
        answer = fresh(.address(Place(root: "c\(made + 1)")))
        current["c\(answer)"] = "0"
      }
      try callClosure(
        arguments[closureIndex], entry, closure, passed, answer, instruction,
        tail: String(instruction.text[instruction.text.index(after: tail.lowerBound)...]),
        id: nil, after: after)
      if instruction.name != "try_apply", !hasOut, closureReturnsByAddress(closure) {
        bind(instruction, read(Place(root: "c\(answer)")))
      }
    }

    /// The class that a metatype stands for, when it is written in this function.
    private func className(_ metatype: Int) -> String {
      for instruction in function.blocks.flatMap(\.instructions)
      where instruction.results.contains(metatype) {
        if instruction.name == "upcast", let source = instruction.operands.first {
          return className(source)
        }
        guard instruction.name == "metatype" else { continue }
        if let type = silBetween(instruction.text, "$@thick ", ".Type")
          ?? silBetween(instruction.text, "$@thin ", ".Type")
        {
          return silWithoutArguments(concrete(type))
        }
      }
      return "?"
    }

    /// Whether an object belongs to a class. Its own class is not known when a function made it for
    /// a type that it was given.
    func isObject(_ object: String, of type: String) -> String {
      let names = owner.classes(under: type).map { "\"\($0)\"" }.joined(separator: ", ")
      return "(\(objectClass(object)) \\in {\(names)})"
    }

    private func objectClass(_ object: String) -> String {
      let own = "\(current["h"] ?? "h")[\(object)].cls"
      return
        "(IF \(own) = \"?\" THEN Assert(FALSE, \"tla-swift doesn't know the class of an object\") ELSE \(own))"
    }

    /// The text that `String(describing:)` and an interpolation make of a value without a
    /// description of its own.
    private func describe(_ type: String, _ value: String) throws -> String {
      if type.hasSuffix("?") { return try describe("Optional<\(type.dropLast())>", value) }
      if let text = silInterpolated(type) {
        return text.replacingOccurrences(of: "$0", with: value)
      }
      if type.hasSuffix(".Type") { return "SilTypeName(\(value), FALSE)" }
      if type.hasPrefix("Optional<"), let inner = silArguments(type).first,
        ["Bool", "Double", "Float"].contains(inner) || integerBitWidth(inner) != nil
      {
        let text = try describe(inner, "\(value).v")
        return "(IF \(value).t = \"none\" THEN \"nil\" ELSE \"Optional(\" \\o \(text) \\o \")\")"
      }
      let ownText = [
        "CustomStringConvertible.description!getter", "TextOutputStreamable.write",
        "CustomDebugStringConvertible.debugDescription!getter",
      ]
      guard let nominal = owner.module.nominals[type], nominal.kind == .enumeration,
        !nominal.isObjC, !type.contains("<"),
        !ownText.contains(where: {
          owner.module.dispatch.methods[$0]?.contains { $0.tag == type } == true
        }),
        !owner.symmetricCases.keys.contains(where: { $0.hasPrefix("\(type).") })
      else { throw fail("the text of a value of \(type) is not translated yet") }
      let filled = nominal.cases.filter { $0.payload != nil }.map { "\"\($0.name)\"" }
      // In the model, a case whose name isn't ASCII has another one.
      let names = nominal.cases.map(\.name).filter { silWritten($0) != $0 }.map {
        "IF \(value).t = \"\($0)\" THEN \(nameText($0)) ELSE "
      }
      return
        "(IF \(value).t \\in {\(filled.joined(separator: ", "))} THEN Assert(FALSE, \"tla-swift can't model the text of an enum case with values\") ELSE \(names.joined())\(value).t)"
    }

    private func closureReturnsByAddress(_ closure: SilFunction) -> Bool {
      (closure.type.components(separatedBy: " -> ").last ?? "").contains("@out ")
    }

    /// Calls a closure whose result goes to the address `answer`.
    private func callClosure(
      _ callee: Int, _ entry: SilBlock, _ closure: SilFunction, _ passed: [Int], _ answer: Int,
      _ instruction: SilInstruction, tail: String, id: Int?, after: @escaping () throws -> Void = {}
    ) throws {
      let count = entry.parameters.count - SilTranslator.parameterTypes(closure.type).count
      let byAddress = closureReturnsByAddress(closure)
      var given: [Int] = []
      for index in 0..<count {
        if index == 0, byAddress {
          given.append(answer)
        } else {
          made += 1
          current["c\(made)"] = "0"
          symbols[made] = .address(Place(root: "c\(made)"))
          given.append(made)
        }
      }
      for (index, argument) in passed.enumerated() {
        guard entry.parameters.indices.contains(count + index),
          entry.parameters[count + index].type.hasPrefix("*")
        else {
          given.append(argument)
          continue
        }
        made += 1
        current["c\(made)"] = try value(argument)
        symbols[made] = .address(Place(root: "c\(made)"))
        given.append(made)
      }
      let list = given.map { "%\($0)" }.joined(separator: ", ")
      made += 1
      let isTry = instruction.name == "try_apply" && id == nil
      let result = id != nil || (byAddress && !isTry) ? made : instruction.results.first ?? made
      let call = SilInstruction(
        results: [result], name: isTry ? "try_apply" : "apply",
        text: "%\(callee)(\(list))\(isTry ? tail : " : $closure")", isTupleResult: false)
      try translateCall(
        call,
        normalValue: !byAddress
          ? nil : { answer >= 10_000_000 ? self.read(Place(root: "c\(answer)")) : "0" }
      ) {
        try after()
      }
      if let id, !byAddress { write(Place(root: "c\(id)"), try value(result)) }
    }

    /// The function that a closure made by the compiler only passes its arguments to.
    private func withoutThunk(_ item: Symbol) -> Symbol {
      guard case .closure(let name, let captured) = item, captured.count == 1,
        owner.module.functions[name]?.name.hasPrefix("thunk for ") == true
      else { return item }
      switch captured[0] {
      case .function, .closure: return withoutThunk(captured[0])
      default: return item
      }
    }

    /// Whether the closures among the arguments captured nothing but values and addresses. If not,
    /// the body of the library function is translated instead.
    func canLoop(_ arguments: [Int], _ loop: SilClosureLoop) throws -> Bool {
      guard let type = copiedTypes?.first, loop.accepts(concrete(type)) else {
        return copiedTypes == nil
      }
      return try arguments.map(symbol).allSatisfy { argument in
        let target: String?
        switch argument {
        case .function(let name), .closure(let name, _): target = name
        default: target = nil
        }
        let canThrow = target.flatMap { owner.module.functions[$0] }?.blocks.contains(
          where: \.isThrowing)
        if loop.shouldWriteSource, canThrow == true { return false }
        guard case .closure(_, let captured) = argument else { return true }
        return captured.allSatisfy { item in
          switch item {
          case .closure, .function: return valueClosure(item) != nil
          default: return true
          }
        }
      }
    }

    struct PassedClosure {
      let closure: Version.Closure
      let values: [String]
    }

    /// A closure that captured nothing but values, and the values.
    private func valueClosure(_ item: Symbol) -> PassedClosure? {
      guard let (target, captured) = closureParts(item) else { return nil }
      var kinds: [Version.Capture] = []
      var values: [String] = []
      for item in captured {
        switch item {
        case .value(let text), .constant(let text):
          kinds.append(.value)
          values.append(text)
        default:
          guard let inside = valueClosure(item) else { return nil }
          kinds.append(.closure(inside.closure))
          values += inside.values
        }
      }
      return PassedClosure(
        closure: Version.Closure(target: target, captured: kinds), values: values)
    }

    /// A library function that calls a closure for each element becomes a recursive operator.
    func call(_ loop: SilClosureLoop, _ arguments: [Int], _ instruction: SilInstruction) throws {
      let text = instruction.text
      guard let closureIndex = try arguments.lastIndex(where: isClosure), let last = arguments.last
      else { throw fail("a closure that is not written here is not translated yet") }
      let generics = typeArguments(text)
      let type = generics.first ?? ""
      guard loop.accepts(type) || silAnySequence(type) != nil else {
        throw fail("calling a closure for each element of \(type) is not translated yet")
      }
      let source = try value(last)
      if let operation = loop.unordered, let elements = loop.unorderedElements(type) {
        let items = "(" + elements.replacingOccurrences(of: "$0", with: source) + ")"
        let result = try callUnordered(
          operation, items, generics, arguments, closureIndex, changesAnswer: loop.changesAnswer)
        try finish(instruction, arguments, result)
        return
      }
      let isUnordered = silAnySequence(type) != nil
      guard let elements = isUnordered ? try ordered(type, "$0") : silElements(type),
        let element = silElementType(type),
        let (target, captured) = closureParts(try symbol(arguments[closureIndex]))
      else { throw fail("calling a closure for each element of \(type) is not translated yet") }
      let sourcePlace = loop.shouldWriteSource ? try place(last) : nil
      if let sourcePlace { try requireApart(sourcePlace, target, captured) }
      let all = elements.replacingOccurrences(of: "$0", with: source)
      let items = loop.isReversed ? "SilReverse(\(all))" : all

      var next = loop.next
      if next.contains("$segment") {
        let part = generics.count > 1 ? generics[1] : ""
        guard let segment = silElements(part) else {
          throw fail("joining the elements of \(part) is not translated yet")
        }
        next = next.replacingOccurrences(
          of: "$segment", with: segment.replacingOccurrences(of: "$0", with: "(silOne)"))
      }
      let answerType = loop.changesAnswer || generics.count < 2 ? "" : generics[1]
      var taken: [(type: String, text: String)] = [(element, "silItem")]
      if loop.takesAnswer { taken.insert((answerType, "silAnswer"), at: 0) }
      let start = loop.takesAnswer ? try value(arguments[closureIndex - 1]) : loop.start
      var captures = SilCaptures()
      let step: String
      if captured.isEmpty, let described = describedCall(target) {
        step = "LET silOne == \(described(taken.map(\.text))) IN\n    "
      } else {
        guard let closure = owner.module.functions[target], let entry = closure.blocks.first else {
          throw fail("a closure that is not written here is not translated yet")
        }
        var called = Version()
        captures = try readCaptures(target, captured, entry, &called)
        let given = try closureArguments(closure, entry, taken, captured.count) + captures.names
        let one = try closureResult(
          closure, entry, changesFirst: loop.changesAnswer,
          returning: generics.count > 1 ? generics[1] : "")
        step = """
          LET silCall == \(owner.operatorName(target, called))(\(given.joined(separator: ", "))) IN
              IF silCall.k = "throw" THEN [k |-> "throw", r |-> silCall.r\(captures.after)] ELSE
              IF silCall.k # "ret" THEN SilTrap(silCall.r) ELSE
              LET silOne == \(one) IN
              
          """
      }
      let names = ["silAt", "silItems", "silAnswer"] + captures.names
      let first = ["1", items, start] + captures.given
      let later = ["silAt + 1", "silItems", "(\(next))"] + captures.later
      versions += 1
      let name = "\(prefix)_each\(instruction.results.first ?? versions)_\(versions)"
      let stop =
        loop.stop.map {
          "IF \($0) THEN [k |-> \"ret\", r |-> \(loop.early)\(captures.after)] ELSE\n    "
        } ?? ""
      let body = """
        \(name)(\(names.joined(separator: ", "))) ==
          IF silAt > Len(silItems) THEN [k |-> "ret", r |-> silAnswer\(captures.before)] ELSE
          LET silItem == silItems[silAt] IN
          \(step)\(stop)\(name)(\(later.joined(separator: ", ")))
        """
      owner.add(name, names.count, body)
      let answer = "call\(versions)"
      output += "LET \(answer) == \(name)(\(first.joined(separator: ", "))) IN\n  "
      let isTry = instruction.name == "try_apply"
      if !isTry {
        output +=
          "IF \(answer).k # \"ret\" THEN SilTrap(\(answer).r) ELSE\n  "
      }
      for item in captures.memory { write(item.place, "\(answer).\(item.field)") }
      if let sourcePlace { write(sourcePlace, "\(answer).r") }
      let returnsAddress = text.components(separatedBy: " -> ").last?.contains("@out ") == true
      var made = loop.cut.map { cut($0, source, all, type, "\(answer).r") } ?? "\(answer).r"
      let isTextIndex =
        loop.early.contains("silAt") && type == "String" && owner.module.textMode != .units
      if isTextIndex { made = "SilTextFound(\(source), \(answer).r)" }
      if returnsAddress { write(try place(arguments[0]), made) }
      if !returnsAddress, closureIndex > 0, !loop.takesAnswer {
        write(try place(arguments[0]), made)
      }
      let result = returnsAddress || sourcePlace != nil ? "0" : made
      if isTry {
        try branch(
          on: answer,
          normalValue: sourcePlace == nil && loop.cut == nil && !isTextIndex ? nil : result,
          instruction
        )
      } else {
        bind(instruction, result)
      }
    }

    /// What `prefix(while:)` or `drop(while:)` returns when the first `count` elements match.
    private func cut(
      _ kind: SilClosureLoop.Cut, _ source: String, _ elements: String, _ type: String,
      _ count: String
    ) -> String {
      if isSilText(type) {
        return kind == .prefix
          ? "SubSeq(\(source), 1, \(count))" : "SubSeq(\(source), \(count) + 1, Len(\(source)))"
      }
      let base = type.hasPrefix("ArraySlice<") ? "\(source).b" : "0"
      let middle = "\(base) + \(count)"
      return kind == .prefix
        ? "SilPart(\(elements), \(base), \(middle), \(base))"
        : "SilPart(\(elements), \(middle), \(base) + Len(\(elements)), \(base))"
    }

    private func isClosure(_ id: Int) throws -> Bool {
      switch try symbol(id) {
      case .function, .closure: return true
      default: return false
      }
    }

    private func closureParts(_ item: Symbol) -> (target: String, captured: [Symbol])? {
      switch item {
      case .function(let name): return (name, [])
      case .closure(let name, let captured): return (name, captured)
      default: return nil
      }
    }

    /// `removeAll(where:)` changes the array while it calls the closure.
    private func requireApart(_ source: Place, _ target: String, _ captured: [Symbol]) throws {
      let isShared = captured.contains {
        switch $0 {
        // Swift refuses a closure that reads the array through the value that contains it.
        case .address(let place):
          return overlaps(place, source) && place.steps.count >= source.steps.count
        case .box(let place): return overlaps(place, source)
        default: return false
        }
      }
      if isShared {
        throw fail(
          "removeAll(where:) with a capture that shares storage with the array is not translated yet"
        )
      }
      if source.root == "g", case .field(let name) = source.steps.first,
        owner.globalsUsed(target).contains(name)
      {
        throw fail(
          "removeAll(where:) with a predicate that accesses the array is not translated yet")
      }
      if source.root == "h", owner.usesHeap(target) {
        throw fail(
          "removeAll(where:) with a predicate that accesses heap storage is not translated yet")
      }
    }

    /// What a closure captured, for an operator that calls it.
    private struct SilCaptures {
      var names: [String] = []
      var given: [String] = []
      /// The captured values after a call.
      var later: [String] = []
      var memory: [(field: String, name: String, place: Place)] = []

      var before: String { memory.map { ", \($0.field) |-> \($0.name)" }.joined() }
      var after: String { memory.map { ", \($0.field) |-> silCall.\($0.field)" }.joined() }
      var isUnchanged: String {
        memory.map { " /\\ silCall.\($0.field) = \($0.name)" }.joined()
      }
    }

    private func readCaptures(
      _ target: String, _ captured: [Symbol], _ entry: SilBlock, _ called: inout Version
    ) throws -> SilCaptures {
      var found = SilCaptures()
      var capturedBoxes: Set<String> = []
      var inside: [String] = []
      let parameters = entry.parameters.suffix(captured.count)
      for (index, (item, parameter)) in zip(captured, parameters).enumerated() {
        if case .keyPath(let parts) = item {
          called.keyPaths[parameter.id] = parts
          continue
        }
        if let passed = valueClosure(item) {
          called.closures[parameter.id] = passed.closure
          inside += passed.values
          continue
        }
        let name = "silGiven\(index)"
        found.names.append(name)
        switch item {
        case .address(let place), .box(let place):
          let isBox: Bool
          if case .box = item { isBox = true } else { isBox = false }
          if capturedBoxes.contains(place.root)
            || (isBox && found.memory.contains(where: { $0.place.root == place.root }))
          {
            throw fail("capturing a box and an alias is not translated yet")
          }
          if isBox { capturedBoxes.insert(place.root) }
          found.given.append(read(place))
          let field = "c\(parameter.id)"
          found.later.append("silCall.\(field)")
          found.memory.append((field, name, place))
          continue
        case .value(let text), .constant(let text): found.given.append(text)
        case .nothing: found.given.append("0")
        default: throw fail("a closure that captures another closure is not translated yet")
        }
        found.later.append(name)
      }
      for (index, value) in inside.enumerated() {
        found.names.append("silInside\(index)")
        found.given.append(value)
        found.later.append("silInside\(index)")
      }
      for (root, isUsed) in [
        ("g", owner.usesGlobals(target, called)), ("h", owner.usesHeap(target, called)),
      ]
      where isUsed {
        found.names.append(root)
        found.given.append(current[root] ?? root)
        found.later.append("silCall.\(root)")
        found.memory.append((root, root, Place(root: root)))
      }
      return found
    }

    /// The arguments of a closure before those it captured. A closure takes each part of a tuple.
    private func closureArguments(
      _ closure: SilFunction, _ entry: SilBlock, _ values: [(type: String, text: String)],
      _ captured: Int
    ) throws -> [String] {
      let types = SilTranslator.parameterTypes(closure.type)
      let results = entry.parameters.count - types.count
      let count = types.count - captured
      let parts = values.flatMap { silTupleParts($0.type, $0.text) }
      guard results >= 0, count == values.count || count == parts.count else {
        throw fail("the closure \(closure.name) has a form that is not translated yet")
      }
      return entry.parameters.prefix(results).map {
        owner.initialValue(String($0.type.dropFirst()))
      } + (count == values.count ? values.map(\.text) : parts)
    }

    /// The value of a call of a closure that is named silCall.
    private func closureResult(
      _ closure: SilFunction, _ entry: SilBlock, changesFirst: Bool, returning result: String
    ) throws -> String {
      if changesFirst {
        let types = SilTranslator.parameterTypes(closure.type)
        return "silCall.c\(entry.parameters[entry.parameters.count - types.count].id)"
      }
      guard closure.type.contains("(@out ") || closure.type.contains("-> @out ") else {
        // SIL returns the parts of all tuples in one list.
        guard silTupleParts(result, "").count == silTupleSize(result) else {
          throw fail("a closure that returns a tuple inside a tuple is not translated yet")
        }
        return "silCall.r"
      }
      let type = closure.type.components(separatedBy: " for <")[0]
      let list = type.components(separatedBy: " -> ").last ?? ""
      let results = silSplit(list.hasPrefix("(") ? String(list.dropFirst().dropLast()) : list)
      guard results.filter({ !$0.hasPrefix("@error") }).count == 1 else {
        throw fail("the closure \(closure.name) has a form that is not translated yet")
      }
      return "silCall.c\(entry.parameters[0].id)"
    }

    /// A library function that has a description, given to another function as a closure.
    private func describedCall(_ symbol: String) -> (([String]) -> String)? {
      let base = owner.module.libraryName(symbol)
      let types = owner.module.copies[symbol]?.types ?? []
      func fill(_ template: String, _ values: [String]) -> String {
        values.enumerated().reversed().reduce(template) {
          $0.replacingOccurrences(of: "$\($1.offset)", with: $1.element)
        }
      }
      if let template = silLibrary[base] ?? silFloatLibrary[base] {
        return { fill(template, $0) }
      }
      guard
        let effect = owner.effect(
          base, type: types.first ?? "", source: types.dropFirst().first ?? ""),
        effect.trap == nil, effect.writes.isEmpty, effect.heap == nil, effect.defaults.isEmpty
      else { return nil }
      return { values in
        let refuse =
          effect.refuse.map { "IF \($0) THEN Assert(FALSE, \"\(effect.refusal)\") ELSE " } ?? ""
        return "(" + fill(refuse + effect.result, values) + ")"
      }
    }

    /// Calls a closure inside an expression, where it may not throw or change memory.
    private func pureCall(
      _ argument: Int, taking types: [String], returning result: String = "",
      changesFirst: Bool = false
    ) throws -> ([String]) -> String {
      guard let (target, captured) = closureParts(withoutThunk(try symbol(argument))) else {
        throw fail("a closure that is not written here is not translated yet")
      }
      if captured.isEmpty, let described = describedCall(target) { return described }
      let base = owner.module.libraryName(target)
      if let order = silDerivedOrder[base], let type = owner.module.copies[target]?.types.first {
        let compare = try pureOrder(order.operation, type)
        return { values in
          let answer =
            order.isSwapped ? compare(values[1], values[0]) : compare(values[0], values[1])
          return order.isNegated ? "(~(\(answer)))" : "(\(answer))"
        }
      }
      guard let closure = owner.module.functions[target], let entry = closure.blocks.first else {
        throw fail("a closure that is not written here is not translated yet")
      }
      if closure.name == "callback", closure.blocks.contains(where: \.isThrowing) {
        throw fail("a closure from outside that throws in this call is not translated yet")
      }
      var called = Version()
      let captures = try readCaptures(target, captured, entry, &called)
      let names = types.indices.map { "silArgument\($0)" }
      let given =
        try closureArguments(
          closure, entry, zip(types, names).map { (type: $0, text: $1) }, captured.count)
        + captures.names
      let one = try closureResult(
        closure, entry, changesFirst: changesFirst, returning: result)
      versions += 1
      let name = "\(prefix)_pure\(versions)"
      let all = captures.names + names
      let list = given.isEmpty ? "" : "(\(given.joined(separator: ", ")))"
      owner.add(
        name, all.count,
        """
        \(name)\(all.isEmpty ? "" : "(\(all.joined(separator: ", ")))") ==
          LET silCall == \(owner.operatorName(target, called))\(list) IN
          IF silCall.k = "skip" THEN SilTrap(silCall.r) ELSE
          IF silCall.k = "ret"\(captures.isUnchanged) THEN \(one)
          ELSE Assert(FALSE, "tla-swift can't model a closure that throws or has side effects in this call")
        """)
      return { values in
        let arguments = captures.given + values
        return arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))"
      }
    }

    private func callUnordered(
      _ operation: SilClosureLoop.Unordered, _ items: String, _ generics: [String],
      _ arguments: [Int], _ closureIndex: Int, changesAnswer: Bool
    ) throws -> String {
      let closure = arguments[closureIndex]
      let type = generics.first ?? ""
      let element = silElementType(type) ?? type
      switch operation {
      case .contains, .allSatisfy, .first, .filter:
        let test = try pureCall(closure, taking: [element])(["silItem"])
        switch operation {
        case .contains: return "(TRUE \\in {\(test) : silItem \\in \(items)})"
        case .allSatisfy: return "(FALSE \\notin {\(test) : silItem \\in \(items)})"
        case .first: return "SilOnly({silItem \\in \(items) : \(test)})"
        default: return "{silItem \\in \(items) : \(test)}"
        }
      case .filterPairs:
        let test = try pureCall(
          closure, taking: ["(\(generics.prefix(2).joined(separator: ", ")))"])
        let kept = "{silK \\in DOMAIN \(items) : \(test(["<<silK, \(items)[silK]>>"]))}"
        return "[silKey \\in \(kept) |-> \(items)[silKey]]"
      case .mapValues, .compactMapValues:
        let change = try pureCall(
          closure, taking: [generics.count > 1 ? generics[1] : ""],
          returning: generics.count > 2 ? generics[2] : "")
        let made = "[silKey \\in DOMAIN \(items) |-> \(change(["\(items)[silKey]"]))]"
        return operation == .mapValues ? made : "SilPresent(\(made))"
      case .reduce:
        let answer = changesAnswer || generics.count < 2 ? "" : generics[1]
        let next = try pureCall(
          closure, taking: [answer, element], returning: answer, changesFirst: changesAnswer)
        let start = try value(arguments[closureIndex - 1])
        return """
          (LET silItems == SilFewPlaces(\(items))
               silFold[silLeft \\in SUBSET DOMAIN silItems] ==
                 IF silLeft = {} THEN {\(start)}
                 ELSE UNION {{\(next(["silBefore", "silItems[silPlace]"])) : silBefore \\in silFold[silLeft \\ {silPlace}]} : silPlace \\in silLeft}
           IN SilSame(silFold[DOMAIN silItems]))
          """
      }
    }

    /// Calls a library function that orders or combines elements with a closure.
    private func call(
      _ kind: SilPureCall, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      let generics = typeArguments(instruction.text)
      guard let last = arguments.last, let type = generics.first else {
        throw fail(instruction.text)
      }
      let closureIndex = try arguments.lastIndex(where: isClosure)
      func closure(_ types: [String], returning result: String = "") throws -> ([String]) -> String
      {
        guard let closureIndex else {
          throw fail("a closure that is not written here is not translated yet")
        }
        return try pureCall(arguments[closureIndex], taking: types, returning: result)
      }
      func lambda(_ type: String, returning result: String) throws -> String {
        let call = try closure([type, type], returning: result)
        return "LAMBDA silA, silB : (\(call(["silA", "silB"])))"
      }
      /// The elements of the sequence before the closure, or before the type when there is none.
      func sequence(_ type: String) throws -> String {
        let index = closureIndex.map { $0 - 1 } ?? 0
        guard let elements = silElements(type) ?? silPairs(type), index >= 0 else {
          throw fail("reading \(type) into a dictionary is not translated yet")
        }
        return elements.replacingOccurrences(of: "$0", with: try value(arguments[index]))
      }
      switch kind {
      case .sorted, .sort, .first:
        if let closureIndex,
          case .closure(let target, _) = withoutThunk(try symbol(arguments[closureIndex])),
          owner.module.functions[target]?.name == "callback"
        {
          throw fail("an order that code outside passes in is not translated yet")
        }
        guard let element = silElementType(type),
          let elements = silAnySequence(type) ?? silElements(type),
          kind != .sort || elements == "$0"
        else { throw fail("sorting \(type) is not translated yet") }
        let isUnordered = silAnySequence(type) != nil
        let items = elements.replacingOccurrences(of: "$0", with: try value(last))
        if case .first(let isMax) = kind {
          let rule = isUnordered ? "SilOnlyBy" : "SilFirstBy"
          let result =
            "\(rule)(\(items), \(try lambda(element, returning: "Bool")), \(isMax ? "TRUE" : "FALSE"))"
          try finish(instruction, arguments, result)
          return
        }
        let result =
          "SilSort(\(items), \(try lambda(element, returning: "Bool")), \(isUnordered ? "TRUE" : "FALSE"))"
        try finish(instruction, arguments, result, changing: kind == .sort ? last : nil)
      case .merge, .merging:
        let pairs = try sequence(generics.count > 2 && generics[2] != "Never" ? generics[2] : "")
        let result =
          "SilMerge(\(try value(last)), \(pairs), \(try lambda(generics[1], returning: generics[1])))"
        try finish(instruction, arguments, result, changing: kind == .merge ? last : nil)
      case .mergeDictionary, .mergingDictionary:
        let pairs = try sequence("Dictionary<\(type), \(generics[1])>")
        let result =
          "SilMerge(\(try value(last)), \(pairs), \(try lambda(generics[1], returning: generics[1])))"
        try finish(instruction, arguments, result, changing: kind == .mergeDictionary ? last : nil)
      case .fromPairs:
        let pairs = try sequence(generics.count > 2 ? generics[2] : "")
        let result =
          "SilMerge([silK \\in {} |-> 0], \(pairs), \(try lambda(generics[1], returning: generics[1])))"
        try finish(instruction, arguments, result)
      case .fromUniquePairs:
        let pairs = try sequence(generics.count > 2 ? generics[2] : "")
        output += "IF SilHasDupKey(\(pairs)) THEN SilTrap(\"Duplicate values for key\") ELSE\n  "
        try finish(instruction, arguments, "SilDictFromPairs(\(pairs))")
      case .grouping:
        // Swift calls these <Key, Value, Source>, and Value is an array of the elements.
        let source =
          generics.dropFirst().first { silElements($0) != nil && $0 != generics[1] }
          ?? generics.dropFirst().first ?? ""
        guard silElements(source) != nil, let element = silElementType(source) else {
          throw fail("grouping \(source) is not translated yet")
        }
        let items = try sequence(source)
        let key = try closure([element])(["\(items)[silI]"])
        let keys = "[silI \\in 1..Len(\(items)) |-> \(key)]"
        try finish(instruction, arguments, "SilGroup(\(items), \(keys))")
      case .defaultValue:
        guard let closureIndex, closureIndex > 0 else { throw fail(instruction.text) }
        let key = try value(arguments[closureIndex - 1])
        let dictionary = try value(last)
        try finish(
          instruction, arguments,
          "(IF \(key) \\in DOMAIN \(dictionary) THEN \(dictionary)[\(key)] ELSE \(try closure([], returning: generics[1])([])))"
        )
      }
    }

    /// TLC reads a value only when it is used, and one that a closure made can stop the program.
    private func readNow(_ value: String) {
      output += "IF ~SilIsRead(\(value)) THEN SilTrap(\"unreachable code\") ELSE\n  "
    }

    /// Passes on the result of a call that can't throw.
    private func finish(
      _ instruction: SilInstruction, _ arguments: [Int], _ result: String, changing: Int? = nil
    ) throws {
      made += 1
      output += "LET v\(made) == \(result) IN\n  "
      readNow("v\(made)")
      var value = "v\(made)"
      let returnsAddress =
        instruction.text.components(separatedBy: " -> ").last?.contains("@out ") == true
      if let target = changing ?? (returnsAddress ? arguments[0] : nil) {
        write(try place(target), value)
        value = "0"
      }
      guard instruction.name == "try_apply" else {
        bind(instruction, value)
        return
      }
      guard let normal = silBetween(instruction.text + ",", "normal ", ",") else {
        throw fail(instruction.text)
      }
      let takes = blocks.first { $0.label == normal }?.parameters.isEmpty == false
      output += jump(normal, takes ? [value] : [])
    }

    func typeArgument(_ text: String) -> String { typeArguments(text).first ?? "" }

    func typeArguments(_ text: String) -> [String] {
      if let copiedTypes { return copiedTypes.map(concrete) }
      let rest = text.drop {
        $0 == "%" || $0.isNumber || $0 == " " || $0 == "[" || $0 == "]" || $0.isLetter
      }
      guard rest.first == "<" else { return [] }
      var depth = 0
      for index in rest.indices {
        if rest[index] == "<" { depth += 1 }
        if rest[index] == ">", rest[rest.index(before: index)] != "-" { depth -= 1 }
        if depth == 0 {
          return silSplit(String(rest[rest.index(after: rest.startIndex)..<index])).map(concrete)
        }
      }
      return []
    }

    func apply(_ effect: SilEffect, _ arguments: [Int], _ instruction: SilInstruction) throws {
      let hasResultAddress = instruction.text.contains("-> @out ")
      let inputs = hasResultAddress ? Array(arguments.dropFirst()) : arguments
      func fill(_ template: String) throws -> String {
        var text = template
        for (index, argument) in inputs.enumerated().reversed() where text.contains("$\(index)") {
          text = text.replacingOccurrences(of: "$\(index)", with: try value(argument))
        }
        return text.replacingOccurrences(of: "$h", with: current["h"] ?? "h")
      }
      if effect.result == silDefaultArgument {
        symbols[instruction.results.first ?? -1] = .constant(silDefaultArgument)
        return
      }
      for index in effect.defaults where try value(inputs[index]) != silDefaultArgument {
        throw fail(effect.refusal)
      }
      if let trap = effect.trap {
        output += "IF \(try fill(trap)) THEN SilTrap(\"\(effect.message)\") ELSE\n  "
      }
      if let refused = effect.refuse {
        output += "IF \(try fill(refused)) THEN Assert(FALSE, \"\(effect.refusal)\") ELSE\n  "
      }
      let result = try fill(effect.result)
      if let heap = effect.heap {
        // The result is worked out before the heap changes.
        let next = try fill(heap)
        bind(instruction, result)
        if heap != "$h" { write(Place(root: "h"), next) }
        return
      }
      let writes = try effect.writes.sorted { $0.key < $1.key }.map { ($0.key, try fill($0.value)) }
      let id = instruction.results.first ?? -1
      if hasResultAddress {
        write(try place(arguments[0]), result)
        symbols[id] = .constant("0")
      } else {
        bind(instruction, result)
      }
      for (index, text) in writes {
        guard inputs.indices.contains(index) else {
          throw fail("this call takes fewer values than expected and is not translated yet")
        }
        write(try place(inputs[index]), text)
      }
    }

    /// Array elements changed in place. The yielded address is the element itself.
    /// Calls the closure given to `withMutation` or `withAnimation`, which pass on its result and
    /// its error.
    private func runOnce(
      _ arguments: [Int], _ place: Int, tail: String, _ instruction: SilInstruction
    ) throws {
      let results = tail.contains("-> @out ") || tail.contains("-> (@out ") ? 1 : 0
      guard arguments.count > place + results else { throw fail(instruction.text) }
      let given = arguments.prefix(results).map { "%\($0)" }.joined()
      let rest = silBetween(tail + "\u{0}", " : $", "\u{0}") ?? ""
      try translateCall(
        SilInstruction(
          results: instruction.results, name: instruction.name,
          text: "%\(arguments[arguments.count - 1 - place])(\(given)) : $\(rest)",
          isTupleResult: instruction.isTupleResult))
    }

    /// Reads or writes a `@Published` property where the object keeps it.
    private func reachPublished(
      _ access: SilObservation.Access, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      let given = access == .modify ? arguments : Array(arguments.dropFirst())
      guard given.count >= 3, case .keyPath(let parts) = try symbol(given[2]), parts.count == 1,
        case .object(let name)? = parts.first
      else { throw fail("this use of @Published is not translated yet") }
      let property = Place(root: "h", steps: [.index(try value(given[0])), .field(name)])
      switch access {
      case .get:
        write(try place(arguments[0]), read(property))
        symbols[instruction.results.first ?? -1] = .constant("0")
      case .set:
        write(property, try value(arguments[0]))
        symbols[instruction.results.first ?? -1] = .constant("0")
      case .modify:
        let copy = Place(root: "c\(instruction.results[0])")
        current[copy.root] = read(property)
        symbols[instruction.results[0]] = .address(copy)
        symbols[instruction.results[1]] = .copy(copy, of: property)
      }
    }

    func translateYield(_ instruction: SilInstruction) throws {
      let ids = instruction.operands
      guard case .function(let symbol) = try symbol(ids[0]) else {
        try translateCall(instruction)
        return
      }
      copiedTypes = owner.module.copies[symbol]?.types
      let base = owner.module.libraryName(symbol)
      if let isOptional = silDictionaryAccessors[base] {
        try lendEntry(instruction, isOptional: isOptional)
        return
      }
      guard silArrayAccessors.contains(base) else {
        try translateCall(instruction)
        return
      }
      let array: Place
      if case .address(let known) = try self.symbol(ids[2]) {
        array = known
      } else {
        array = Place(root: "c\(instruction.results[0])")
        current[array.root] = try value(ids[2])
      }
      let index = try value(ids[1])
      output +=
        "IF \(index) < 0 \\/ \(index) >= Len(\(read(array))) THEN SilTrap(\"Index out of range\") ELSE\n  "
      let name = "v\(instruction.results[0])"
      output += "LET \(name) == \(index) + 1 IN\n  "
      symbols[instruction.results[0]] = .address(array.adding(.index(name)))
      symbols[instruction.results[1]] = .constant("0")
    }

    /// Runs the iterator of a sequence of the program to its end, and gives the call an array of the
    /// elements instead.
    private func takeElements(
      _ drain: (argument: Int, type: Int), _ arguments: inout [Int], _ text: String
    ) throws {
      var types = typeArguments(text)
      let type = types[drain.type]
      let isOfLibrary = silLibraryStructs.contains { $0.name == silWithoutArguments(type) }
      guard let nominal = owner.module.nominals[type], !nominal.isForeign, !isOfLibrary else {
        return
      }
      let index = drain.argument + (text.contains("-> @out ") ? 1 : 0)
      let refusal = "the elements of \(type) are not translated yet"
      guard arguments.indices.contains(index),
        owner.module.declared("underestimatedCount.getter", of: type) == nil
      else { throw fail(refusal) }
      let used = owner.module.sequenceFunctions.reduce(into: Set<String>()) {
        $0.formUnion(owner.globalsUsed($1))
        $0.formUnion(owner.objectFieldsUsed($1))
      }
      for (position, argument) in arguments.enumerated() where position != index {
        guard case .address(let place) = try symbol(argument),
          place.steps.contains(where: { step in
            if case .field(let name) = step { return used.contains(name) }
            return false
          })
        else { continue }
        throw fail("the elements of \(type) come from code that uses what they are added to")
      }
      let source = try value(arguments[index])
      versions += 1
      let items = "items\(versions)"
      let base = String(silWithoutArguments(type))
      let isCollection = owner.module.dispatch.conformances[base]?.contains {
        $0.hasSuffix("Collection")
      }
      let element: String
      if isCollection == true {
        element = try indexElements(type, source, items, refusal)
      } else {
        element = try iterate(type, source, items, refusal)
      }
      made += 1
      symbols[made] = .value(items)
      arguments[index] = made
      types[drain.type] = "Array<\(element)>"
      copiedTypes = types
    }

    /// The elements of a collection with numbers as indices, whose count follows from them.
    private func indexElements(
      _ type: String, _ source: String, _ items: String, _ refusal: String
    ) throws -> String {
      let module = owner.module
      guard !type.contains("<"), module.nominals[type]?.kind != .object,
        ["count.getter", "makeIterator()", "distance(from:to:)", "formIndex(after:)"].allSatisfy({
          module.declared($0, of: type) == nil
        }),
        let start = module.declared("startIndex.getter", of: type), returnedType(start) == "Int",
        let end = module.declared("endIndex.getter", of: type),
        let item = module.declared("subscript.getter", of: type)
      else { throw fail(refusal) }
      func read(_ function: SilFunction, _ types: [String]) throws -> ([String]) -> String {
        made += 1
        symbols[made] = .closure(function.symbol, [.value(source)])
        return try pureCall(made, taking: types, returning: returnedType(function))
      }
      let after = try module.declared("index(after:)", of: type).map { try read($0, ["Int"]) }
      let bounds = "\(try read(start, [])([])), \(try read(end, [])([]))"
      let next = after.map { $0(["silA"]) } ?? "silA + 1"
      let one = try read(item, ["Int"])(["silA"])
      output +=
        "LET \(items) == SilIndexed(\(bounds), LAMBDA silA : \(next), LAMBDA silA : \(one)) IN\n  "
      return returnedType(item)
    }

    private func iterate(
      _ type: String, _ source: String, _ items: String, _ refusal: String
    ) throws -> String {
      let module = owner.module
      /// A call of a method, with the names of the memory that it takes.
      func call(
        _ function: SilFunction, _ type: String
      ) throws -> (name: String, memory: [String]) {
        var called = Version()
        let arguments = type.split(separator: ".").flatMap { silArguments(String($0)) }
        let names = SilTranslator.genericNames(function.type)
        guard !function.isAsync, !owner.usesTasks(function.symbol, called),
          names.count == arguments.count
        else { throw fail(refusal) }
        for (name, type) in zip(names, arguments) { called.types[name] = type }
        let memory =
          (owner.usesGlobals(function.symbol, called) ? ["g"] : [])
          + (owner.usesHeap(function.symbol, called) ? ["h"] : [])
        return (owner.operatorName(function.symbol, called), memory)
      }
      let stop =
        "Assert(FALSE, \"tla-swift can't model a sequence whose iterator refuses a call\")"
      var (iterator, state) = (type, source)
      if let start = module.declared("makeIterator()", of: type) {
        let (name, memory) = try call(start, type)
        let first =
          resultTypes(start).first?.hasPrefix("@out ") == true
          ? [owner.initialValue(returnedType(start))] : []
        let given = first + [source] + memory.map { current[$0] ?? $0 }
        output += "LET \(items)_start == \(name)(\(given.joined(separator: ", "))) IN\n  "
        output += "IF \(items)_start.k # \"ret\" THEN \(stop) ELSE\n  "
        for root in memory { write(Place(root: root), "\(items)_start.\(root)") }
        iterator = canonicalType(returnedType(start))
        for (name, type) in zip(
          SilTranslator.genericNames(start.type), silArguments(type))
        { iterator = silReplaceNames(iterator, [name: type]) }
        state = returnedValue(start, "\(items)_start")
      }
      if iterator.hasPrefix("IndexingIterator<Array<"),
        let element = silArguments(iterator).first.map(silArguments)?.first
      {
        // The iterator of an array is the elements that are left.
        output += "LET \(items) == \(state) IN\n  "
        return element
      }
      guard let nominal = module.nominals[iterator], !nominal.isForeign,
        let next = module.declared("next()", of: iterator), let entry = next.blocks.first,
        let own = entry.parameters.last,
        nominal.kind != .object || module.subclasses(iterator).count == 1
      else { throw fail(refusal) }
      let isShared = !own.type.hasPrefix("*")
      let (name, memory) = try call(next, iterator)
      let address =
        resultTypes(next).first?.hasPrefix("@out ") == true
        ? [owner.initialValue("Optional<Int>")] : []
      versions += 1
      let loop = "\(prefix)_elements\(versions)"
      let given = (address + ["iterator"] + memory).joined(separator: ", ")
      let later =
        [isShared ? "iterator" : "silCall.c\(own.id)", "Append(items, silOne.v)"]
        + memory.map { "silCall.\($0)" }
      let end = (["items |-> items"] + memory.map { "\($0) |-> silCall.\($0)" })
        .joined(separator: ", ")
      owner.add(
        loop, 2 + memory.count,
        """
        \(loop)(\((["iterator", "items"] + memory).joined(separator: ", "))) ==
          LET silCall == \(name)(\(given)) IN
          IF silCall.k # "ret" THEN \(stop) ELSE
          LET silOne == \(returnedValue(next, "silCall")) IN
          IF silOne.t = "none" THEN [\(end)] ELSE \(loop)(\(later.joined(separator: ", ")))
        """)
      let first = ([state, "<<>>"] + memory.map { current[$0] ?? $0 }).joined(separator: ", ")
      output += "LET \(items)_all == \(loop)(\(first)) IN\n  "
      for root in memory { write(Place(root: root), "\(items)_all.\(root)") }
      output += "LET \(items) == \(items)_all.items IN\n  "
      var element = returnedType(next)
      for (name, type) in zip(
        SilTranslator.genericNames(next.type),
        iterator.split(separator: ".").flatMap { silArguments(String($0)) })
      { element = silReplaceNames(element, [name: type]) }
      return silArguments(element).first ?? ""
    }

    /// The closure that holds the lock can't wait, so only a call inside it can find it taken.
    private func useMutex(
      _ call: SilMutexCall, _ arguments: [Int], _ instruction: SilInstruction
    ) throws {
      owner.usesLocks = true
      let id = instruction.results.first ?? -1
      symbols[id] = .constant("0")
      func stop(_ condition: String) {
        output +=
          "IF \(condition) THEN SilTrap(\"a Mutex is locked inside its own withLock\") ELSE\n  "
      }
      switch call {
      case .number(let number): symbols[id] = .constant("\(number)")
      case .lockTaken: stop("TRUE")
      case .unlockOther: throw fail("a Mutex that is unlocked by hand is not translated yet")
      case .tryTaken:
        owner.triesLocks = true
        bind(instruction, tryTaken)
      case .lock:
        let handle = try lockPlace(arguments)
        stop("\(read(handle)) # 0")
        write(handle, "1")
      case .unlock: write(try lockPlace(arguments), "0")
      case .tryLock:
        let handle = try lockPlace(arguments)
        owner.triesLocks = true
        bind(instruction, "(IF \(read(handle)) = 0 THEN TRUE ELSE \(tryTaken))")
        write(handle, "1")
      }
    }

    private func lockPlace(_ arguments: [Int]) throws -> Place {
      guard let argument = arguments.first, case let handle = try place(argument),
        case .field("handle") = handle.steps.last
      else { throw fail("a lock that is not in a Mutex is not translated yet") }
      return handle
    }

    /// Whether the callee changes nothing at the address. Only its type says that of a Mutex.
    private func isReadOnly(_ parameter: String) -> Bool {
      parameter.contains("@in_guaranteed") && !isSilMutex(removeAttributes(parameter).type)
    }

    /// Whether the place is the value in a Mutex, which nothing else can use before the call ends.
    private func isGuarded(_ place: Place) -> Bool {
      guard function.usesMutex, case .field("value") = place.steps.last else { return false }
      return true
    }

    /// Whether a function of the lock follows where it isn't free. Since Swift 6.4, none does after
    /// `_tryLock`, which then only says so.
    private func leadsToSlowPath(_ instruction: SilInstruction) -> Bool {
      guard let id = instruction.results.first,
        let block = blocks.first(where: { $0.instructions.contains { $0.results.contains(id) } })
      else { return false }
      return targets(block).contains { label in
        blocks.first { $0.label == label }?.instructions.contains {
          $0.name == "function_ref" && $0.text.hasPrefix("@$s15Synchronization12_MutexHandleV")
            && $0.text.contains("Slow")
        } == true
      }
    }

    private var tryTaken: String {
      "Assert(FALSE, \"tla-swift can't model withLockIfAvailable inside a withLock of the same Mutex, which differs between systems\")"
    }

    /// Frees the lock of a Mutex, and gives what it was.
    private func replaceLock(_ ids: [Int], _ instruction: SilInstruction) throws {
      let handle = try lockPlace(ids)
      bind(instruction, read(handle))
      write(handle, try value(ids[1]))
    }

    /// Takes or frees the lock of a Mutex if it is as expected.
    private func exchange(
      _ name: String, _ ids: [Int], _ instruction: SilInstruction
    ) throws {
      let handle = try lockPlace(ids)
      let (expected, desired) = (try value(ids[1]), try value(ids[2]))
      let isSame = "\(read(handle)) = \(expected)"
      if name.hasPrefix("cmpxchg_acquire"), !leadsToSlowPath(instruction) {
        owner.triesLocks = true
        output += "IF ~(\(isSame)) THEN \(tryTaken) ELSE\n  "
      }
      bind(instruction, "<<\(read(handle)), \(isSame)>>")
      write(handle, "(IF \(isSame) THEN \(desired) ELSE \(read(handle)))")
    }

    /// Whether the address is that of the storage of a library collection, which asks for it itself.
    private func isLibraryStorage(_ id: Int) -> Bool {
      function.blocks.flatMap(\.instructions).contains {
        $0.results == [id] && $0.text.contains("$*Builtin.NativeObject")
      }
    }

    /// Translates a builtin that takes pointers as numbers. Only what is the same in every run has a
    /// translation: whether they are equal, and how far apart they are in the same memory.
    private func translatePointerBits(
      _ name: String, _ ids: [Int], _ instruction: SilInstruction
    ) throws -> Bool {
      let pointers = try ids.map { id -> String? in
        if case .pointerBits(let pointer) = try symbol(id) { return pointer }
        return nil
      }
      guard let first = pointers.first ?? nil else { return false }
      if name.hasPrefix("sextOrBitCast") || name.hasPrefix("zextOrBitCast") {
        symbols[instruction.results[0]] = .pointerBits(first)
        return true
      }
      guard pointers.count > 1, let second = pointers[1] else { return false }
      if name.hasPrefix("cmp_eq") {
        bind(instruction, "(\(first) = \(second))")
        return true
      }
      if name.hasPrefix("cmp_ne") {
        bind(instruction, "(\(first) # \(second))")
        return true
      }
      guard name.hasPrefix("sub_") || name.hasPrefix("ssub_with_overflow") else { return false }
      let distance = "SilDistance(\(first), \(second))"
      bind(instruction, name.hasPrefix("sub_") ? distance : "SilSubS(\(distance), 0, 64)")
      return true
    }

    func translateBuiltin(_ instruction: SilInstruction) throws {
      guard let name = silBetween(instruction.text, "\"", "\"") else {
        throw fail(instruction.text)
      }
      let ids = instruction.operands
      let parts = name.components(separatedBy: "_")
      let operation = parts[0]
      func width(_ text: String) -> Int? {
        text == "Word" ? 64 : Int(text.replacingOccurrences(of: "Int", with: ""))
      }
      if name == "addressOfRawLayout" {
        symbols[instruction.results[0]] = .address(try place(ids[0]))
        return
      }
      if name == "prepareInitialization" {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if name == "zeroInitializer", instruction.text.hasSuffix("$os_unfair_lock_s") {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if name == "zeroInitializer",
        instruction.text.contains("<Atomic<UInt32>>")
          || instruction.text.contains("<_Cell<")
      {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if name.hasPrefix("atomicrmw_xchg_"), ids.count == 2 {
        try replaceLock(ids, instruction)
        return
      }
      if name.hasPrefix("cmpxchg_"), ids.count == 3 {
        try exchange(name, ids, instruction)
        return
      }
      if name == "startAsyncLetWithLocalBuffer", ids.count == 3 {
        try spawn(ids[1], instruction)
        return
      }
      if name == "initializeDefaultActor" || name == "endAsyncLetLifetime" {
        symbols[instruction.results.first ?? -1] = .nothing
        return
      }
      if name == "is_same_metatype" {
        bind(instruction, "(\(try value(ids[0])) = \(try value(ids[1])))")
        return
      }
      if name == "canBeClass", let element = silBetween(instruction.text, "<", ">").map(concrete),
        ["Any", "String"].contains(element) || SilTranslator.isScalar(element)
      {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if name == "strideof" {
        // Positions in memory are counted in elements, not in bytes.
        symbols[instruction.results[0]] = .stride
        return
      }
      if try translatePointerBits(name, ids, instruction) { return }
      let isAboutStride = try ids.map(symbol).contains { item in
        if case .stride = item { return true }
        return false
      }
      if isAboutStride {
        if name.hasPrefix("sextOrBitCast") || name.hasPrefix("zextOrBitCast") {
          symbols[instruction.results[0]] = .stride
        } else if name.hasPrefix("cmp_eq") || name.hasPrefix("cmp_ne") {
          // Compared with 0 and -1 before dividing.
          symbols[instruction.results[0]] = .constant(name.hasPrefix("cmp_eq") ? "FALSE" : "TRUE")
        } else if name.hasPrefix("sdiv") {
          symbols[instruction.results[0]] = try symbol(ids[0])
        } else {
          throw fail("the size of a type in memory is not translated yet")
        }
        return
      }
      if name.hasSuffix("_RawPointer"), name.hasPrefix("cmp_") {
        let (a, b) = (try value(ids[0]), try value(ids[1]))
        let answers = [
          "cmp_eq_RawPointer": "(\(a) = \(b))", "cmp_ne_RawPointer": "(\(a) # \(b))",
          "cmp_ult_RawPointer": "SilBefore(\(a), \(b))",
          "cmp_ugt_RawPointer": "SilBefore(\(b), \(a))",
          "cmp_ule_RawPointer": "~SilBefore(\(b), \(a))",
          "cmp_uge_RawPointer": "~SilBefore(\(a), \(b))",
        ]
        guard let answer = answers[name] else {
          throw fail("the SIL builtin \(name) is not translated yet")
        }
        bind(instruction, answer)
        return
      }
      if name == "ptrtoint_Word", case .value(let pointer) = try symbol(ids[0]) {
        symbols[instruction.results[0]] = .pointerBits(pointer)
        return
      }
      if name == "ptrtoint_Word" {
        symbols[instruction.results[0]] = .unsupported(
          "a pointer used as a number is not translated yet")
        return
      }
      if name == silUnsetRead { throw fail("it reads itself before Swift has set it") }
      if name == silLateMutex {
        throw fail("a Mutex whose first value depends on when Swift computes it")
      }
      // The first values that don't depend on a use are set before the first call.
      if ["willThrow", "once", "onFastPath"].contains(name) { return }
      if name == "sizeof" {
        let type = silBetween(instruction.text, "<", ">").map(concrete) ?? ""
        let sizes = ["8": 1, "16": 2, "32": 4, "64": 8]
        let bits = type.hasSuffix("Int") ? "64" : String(type.drop { !$0.isNumber })
        guard type.hasPrefix("Int") || type.hasPrefix("UInt"), let size = sizes[bits] else {
          throw fail("the size of \(type) in memory is not translated yet")
        }
        symbols[instruction.results[0]] = .constant("\(size)")
        return
      }
      if name.hasPrefix("int_is_constant") {
        symbols[instruction.results[0]] = .constant("FALSE")
        return
      }
      if name == "bitcast_FPIEEE64_Int64" || name == "bitcast_FPIEEE32_Int32" {
        bind(instruction, try value(ids[0]))
        symbols[instruction.results[0]] = .floatBits(
          "v\(instruction.results[0])", size: name.contains("64") ? 64 : 32)
        return
      }
      if name.hasPrefix("lshr_Int"), case .floatBits(let number, let size) = try symbol(ids[0]),
        try value(ids[1]) == "\(silFractionBits(size))"
      {
        symbols[instruction.results[0]] = .floatHighBits(number, size: size)
        return
      }
      if name.hasPrefix("zext"), ids.count == 1, case .floatHighBits = try symbol(ids[0]) {
        symbols[instruction.results[0]] = try symbol(ids[0])
        return
      }
      if name.hasPrefix("and_Int"), case .constant(let mask) = try symbol(ids[1]),
        !mask.hasPrefix("(-"), !mask.hasPrefix("((-")
      {
        if case .floatHighBits(let number, let size) = try symbol(ids[0]), let high = Int(mask),
          high < 1 << (size - silFractionBits(size) - 1)
        {
          let high =
            "SilLshr(SilFloatBitsOf(\(number), \(size)), \(silFractionBits(size)), \(size))"
          bind(instruction, "SilBitwise(\"and\", \(high), \(mask), \(size))")
          return
        }
        if case .floatBits(let number, let size) = try symbol(ids[0]) {
          bind(
            instruction, "SilBitwise(\"and\", SilFloatBitsOf(\(number), \(size)), \(mask), \(size))"
          )
          return
        }
      }
      if name == "bitcast_Int64_FPIEEE64" || name == "bitcast_Int32_FPIEEE32" {
        bind(
          instruction, "SilFloatFromBits(\(try value(ids[0])), \(name.contains("64") ? 64 : 32))")
        return
      }
      if name == "lshr_Int64", case .indexBits(let index) = try symbol(ids[0]),
        try value(ids[1]) == "14"
      {
        let isMarked = owner.module.textMode != .units
        bind(instruction, isMarked ? "(SilTextPlace(\(index)) * 4)" : "(\(index) * 4)")
        return
      }
      if name.contains("FPIEEE") {
        guard let expression = silFloatBuiltin(name, try ids.map(value)) else {
          throw fail("the SIL builtin \(name) is not translated yet")
        }
        bind(instruction, expression)
        return
      }
      if name == "getEnumTag" {
        bind(instruction, "\(read(try place(ids[0]))).t")
        return
      }
      if name == "assert_configuration" {
        symbols[instruction.results[0]] = .constant("0")
        return
      }
      if name.hasPrefix("assumeNonNegative_") {
        symbols[instruction.results[0]] = try symbol(ids[0])
        return
      }
      if let count = [
        "int_ctlz_": "SilLeading", "int_cttz_": "SilTrailing", "int_ctpop_": "SilOnes",
      ]
      .first(where: { name.hasPrefix($0.key) }), let bits = parts.last.flatMap(width) {
        bind(instruction, "\(count.value)(\(try value(ids[0])), \(bits))")
        return
      }
      if name == "int_expect_Int1" {
        symbols[instruction.results[0]] = try symbol(ids[0])
        return
      }
      if name.hasPrefix("s_to_s_checked_trunc_IntLiteral")
        || name.hasPrefix("s_to_u_checked_trunc_IntLiteral")
      {
        bind(instruction, "<<\(try value(ids[0])), FALSE>>")
        return
      }
      guard let bits = parts.last.flatMap(width) else {
        throw fail("the SIL builtin \(name) is not translated yet")
      }
      if operation == "cmp" {
        let symbolsForComparison = try ids.prefix(2).map(symbol)
        for (index, item) in symbolsForComparison.enumerated() {
          guard case .wide(let isNegative) = item else { continue }
          let isLeft = index == 0
          let kind = parts[1]
          let answer: Bool
          switch kind {
          case "eq": answer = false
          case "ne": answer = true
          case "slt", "sle": answer = isLeft == isNegative
          case "sgt", "sge": answer = isLeft != isNegative
          default: throw fail("the SIL builtin \(name) with a large constant is not translated yet")
          }
          symbols[instruction.results[0]] = .constant(answer ? "TRUE" : "FALSE")
          return
        }
      }
      let values = try ids.map(value)
      let a = values.first ?? "0"
      let b = values.count > 1 ? values[1] : "0"
      let expression: String?
      switch operation {
      case "cmp":
        switch parts[1] {
        case "eq": expression = "(\(a) = \(b))"
        case "ne": expression = "(\(a) # \(b))"
        case "slt": expression = "(\(a) < \(b))"
        case "sle": expression = "(\(a) <= \(b))"
        case "sgt": expression = "(\(a) > \(b))"
        case "sge": expression = "(\(a) >= \(b))"
        case "ult": expression = "SilUlt(\(a), \(b))"
        case "ule": expression = b == "(-1)" ? "TRUE" : "~SilUlt(\(b), \(a))"
        case "ugt": expression = "SilUlt(\(b), \(a))"
        case "uge": expression = a == "(-1)" ? "TRUE" : "~SilUlt(\(a), \(b))"
        default: expression = nil
        }
      case "sadd", "ssub", "smul", "uadd", "usub", "umul":
        let kind = ["add": "Add", "sub": "Sub", "mul": "Mul"][String(operation.dropFirst())] ?? ""
        expression =
          "Sil\(kind)\(operation.hasPrefix("s") ? "S" : "U")(\(a), \(b), \(bits))"
      case "add", "sub", "mul":
        let kind = ["add": "Add", "sub": "Sub", "mul": "Mul"][operation] ?? ""
        expression = "Sil\(kind)(\(a), \(b), \(bits))"
      case "sdiv": expression = "SilNarrow(SilDiv(\(a), \(b)), \(bits))"
      case "srem": expression = "SilRem(\(a), \(b))"
      case "udiv": expression = "SilUdiv(\(a), \(b), \(bits))"
      case "urem": expression = "SilUrem(\(a), \(b), \(bits))"
      case "xor", "and", "or":
        if bits == 1 {
          expression =
            ["xor": "(\(a) # \(b))", "and": "(\(a) /\\ \(b))", "or": "(\(a) \\/ \(b))"][operation]
        } else {
          expression = "SilBitwise(\"\(operation)\", \(a), \(b), \(bits))"
        }
      case "shl": expression = "SilShl(\(a), \(b), \(bits))"
      case "lshr": expression = "SilLshr(\(a), \(b), \(bits))"
      case "ashr": expression = "SilAshr(\(a), \(b))"
      case "truncOrBitCast", "trunc":
        expression = bits == 1 ? "(\(a) % 2 = 1)" : "SilNarrow(\(a), \(bits))"
      case "sextOrBitCast", "sext":
        expression = name.contains("_Int1_") ? "(IF \(a) THEN -1 ELSE 0)" : a
      case "zextOrBitCast" where name.contains("_Int1_"), "zext" where name.contains("_Int1_"):
        expression = "(IF \(a) THEN 1 ELSE 0)"
      case "zextOrBitCast", "zext":
        expression = parts.count > 2 ? width(parts[1]).map { "SilU(\(a), \($0))" } : nil
      default: expression = nil
      }
      guard let expression else { throw fail("the SIL builtin \(name) is not translated yet") }
      bind(instruction, expression)
    }
  }

  fileprivate static let ignored: Set<String> = [
    "debug_value", "debug_step", "retain_value", "release_value", "autorelease_value",
    "strong_retain",
    "strong_release", "end_access", "dealloc_stack", "destroy_addr", "destroy_value", "end_borrow",
    "alloc_global", "fix_lifetime", "dealloc_existential_box", "dealloc_box", "set_deallocating",
    "dealloc_partial_ref",
  ]
}

extension SilFunction {
  /// The closure that a function returns when it does nothing else, and the parameters in it.
  fileprivate var returnedClosure: (target: String, captured: [Int])? {
    guard blocks.count == 1, let block = blocks.first,
      type.contains(" -> @owned @callee_guaranteed "),
      let end = block.instructions.last, end.name == "return"
    else { return nil }
    let others = ["function_ref", "partial_apply", "thin_to_thick_function", "return"]
    guard
      block.instructions.allSatisfy({
        others.contains($0.name) || SilTranslator.ignored.contains($0.name)
      }),
      let made = block.instructions.first(where: { $0.results == end.operands }),
      ["partial_apply", "thin_to_thick_function"].contains(made.name),
      let target = block.instructions.first(where: {
        $0.name == "function_ref" && $0.results.first == made.operands.first
      })
    else { return nil }
    let captured = made.operands.dropFirst().compactMap { id in
      block.parameters.firstIndex { $0.id == id }
    }
    guard captured.count == made.operands.count - 1 else { return nil }
    return (String(target.text.prefix { $0 != " " }), captured)
  }

  fileprivate var registersMemoryPressure: Bool { blocks.contains(where: registersMemoryPressure) }

  fileprivate func registersMemoryPressure(_ block: SilBlock) -> Bool {
    name.contains(".init(")
      && block.instructions.contains {
        $0.name == "function_ref"
          && $0.text.hasPrefix("@$sSo18OS_dispatch_sourceC8DispatchE24makeMemoryPressureSource")
      }
  }

  func targets(_ block: SilBlock, in blocks: [SilBlock]) -> [String] {
    if registersMemoryPressure(block) { return [] }
    guard let last = block.instructions.last,
      [
        "br", "cond_br", "switch_enum", "switch_enum_addr", "try_apply", "yield",
        "checked_cast_br", "checked_cast_addr_br", "await", "hop", "join", "pause", "try_await",
        "child_branch", "main_run",
      ]
      .contains(last.name)
    else { return [] }
    if last.name == "yield" {
      return ["resume ", "unwind "].compactMap { silBetween(last.text + ",", $0, ",") }
    }
    if ["await", "hop", "join", "pause"].contains(last.name) {
      return silBetween(last.text + ",", "resume ", ",").map { [$0] } ?? []
    }
    var found: [String] = []
    let labels = Set(blocks.map(\.label))
    for word in last.text.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(
      String.init)
    where labels.contains(word) && !found.contains(word) { found.append(word) }
    return found
  }

  func requireAcyclicBlocks() throws {
    var remaining = Set(blocks.map(\.label))
    while !remaining.isEmpty {
      let start = remaining.count
      for block in blocks.reversed() where remaining.contains(block.label) {
        if remaining.isDisjoint(with: targets(block, in: blocks)) { remaining.remove(block.label) }
      }
      guard remaining.count < start else {
        throw SilError(description: "loops in \(name) are not translated yet")
      }
    }
  }
}

extension SilBlock {
  /// The block without the branch that `#available` does not take on this system.
  fileprivate var branchForThisSystem: SilBlock? {
    guard let last = instructions.last, last.name == "cond_br", let answer = last.operands.first,
      let call = instructions.first(where: { $0.results == [answer] && $0.name == "apply" }),
      let callee = instructions.first(where: { $0.results == call.operands.prefix(1).map { $0 } }),
      callee.text.hasPrefix("@$ss26_stdlib_isOSVersionAtLeast")
        || callee.text.hasPrefix("@$ss042_stdlib_isOSVersionAtLeastOrVariantVersion")
    else { return nil }
    let version = call.operands.dropFirst().prefix(3).compactMap { id in
      instructions.first { $0.results == [id] && $0.name == "integer_literal" }
        .flatMap { silSplit($0.text).last }.flatMap { Int($0) }
    }
    let branches = silSplit(last.text)
    guard version.count == 3, branches.count == 3 else { return nil }
    let isAvailable = ProcessInfo.processInfo.isOperatingSystemAtLeast(
      OperatingSystemVersion(
        majorVersion: version[0], minorVersion: version[1], patchVersion: version[2]))
    var chosen = self
    chosen.instructions[instructions.count - 1] = SilInstruction(
      results: [], name: "br", text: branches[isAvailable ? 1 : 2], isTupleResult: false)
    chosen.instructions.removeAll { $0.results == [answer] }
    return chosen
  }
}
