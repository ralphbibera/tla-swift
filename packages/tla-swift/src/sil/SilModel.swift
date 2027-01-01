import Foundation

/// The operators that every translated program uses, apart from it so that they don't move its lines.
let silLibraryModuleName = "SwiftLibrary"
let silLibraryModule = makeLibrary(silNone, silRuntimeModule, silStringModule)

private let silUnicodeLibraryModule = makeLibrary(
  silNone + "\n" + silUnicodeTextModule, silUnicodeRuntimeModule, silUnicodeStringModule)

private let silBytesLibraryModule = silUnicodeLibraryModule.replacingOccurrences(
  of: "\n====\n", with: "\n  SilReadsBytes == TRUE\n\n====\n")

/// The library for the text that a program has.
func getSilLibrary(_ mode: SwiftTextMode) -> String {
  switch mode {
  case .units: return silLibraryModule
  case .characters: return silUnicodeLibraryModule
  case .charactersAndBytes: return silBytesLibraryModule
  }
}

private func makeLibrary(_ start: String, _ runtime: String, _ strings: String) -> String {
  [
    "---- MODULE \(silLibraryModuleName) ----\nEXTENDS Integers, Sequences, FiniteSets, TLC\n",
    start, runtime, silPointerModule, silSliceModule, silFloatModule, strings,
    silSortingModule, silUnorderedModule, silKeyModule, silSequenceModule, silFormatModule,
    silFoundationModule, silValueModule, silCallbackModule, silObjectModule, "\n====\n",
  ].joined(separator: "\n")
}

struct SilModel {
  var module: String
  let config: String
  var notes: [String]
  var view: SilView?
  /// The parameters and values of each action, and the rules.
  var frame: SilFrame?
  var modules = [silLibraryModuleName: silLibraryModule]
  /// Whether a search with fewer values is possible.
  var canNarrow = false
  /// Whether calls overlap, so that the search needs the fewest values at once.
  var isScheduled = false
  /// The same program with fewer values for each argument, for a search that is too long.
  var narrowed: [SilModel] = []
  /// Whether the search stops when a call reaches code that can't be translated.
  var didDefer = false
  /// The same program without the functions that hold such code.
  var strict: [SilModel] = []
  /// The rules that this is about, when the program has rules about several states.
  var group: SilRuleGroup?
  /// Functions with bounds or fairness that this state has no use for.
  var unusedTags: Set<String> = []
  /// The calls that the search makes, to say which one crashed.
  var calls: [SilSearchedCall] = []
  /// The rules that take values besides the state, to say which one breaks a rule.
  var valueRules: [String: SilSearchedCall] = [:]
  /// The functions that fail the check when they throw, by the names of their tags.
  var watched: Set<String> = []
  /// What the model is about when there is no rule.
  var subject: SilSubject?
  /// The type that the check starts from, if it is about one.
  var state: String?
  /// Whether it has no state that a trace can follow.
  var isStateless = false
  /// The functions that this check calls, or says why it doesn't.
  var considered: Set<String> = []
  /// The functions that this check calls, and those in which it found nothing that can crash.
  var checked: Set<String> = []
  /// What the checks of a file in a package call of that file.
  var given: SilGivenCalls?
  /// The loop invariants that no call of this check tests.
  var untestedLoops: Set<String> = []
  /// What the first model says about the whole file.
  var fileNotes: [String] = []

  var title: String? { group?.title ?? subject?.title }
  /// A folder name for the files of this check.
  var folder: String {
    if let group { return group.folder }
    return subject?.folder ?? "Program"
  }
}

/// The compiler leaves out an init that it makes itself and that nothing calls.
struct SilMissingInit: Error {
  let type: String
}

/// TLC compares the fields of records in the order in which it first read their names. The case of an
/// enum must come before its payload, because payloads of different types can't be compared.
private let silNone = "SilNone == [t |-> \"none\"]"

private let wholeNumberTypes: Set<String> = ["Double", "Float", "CGFloat", "TimeInterval", "Date"]

func removeAttributes(_ type: String) -> (type: String, isInout: Bool) {
  var text = type
  var isInout = false
  var isAsync = false
  while text.hasPrefix("@"), let space = text.firstIndex(of: " ") {
    if text.hasPrefix("@inout") { isInout = true }
    if text.hasPrefix("@async ") { isAsync = true }
    if text.hasPrefix("@convention("), let close = text.range(of: ") ") {
      text = String(text[close.upperBound...])
    } else {
      text = String(text[text.index(after: space)...])
    }
  }
  return (isAsync ? "@async " + text : text, isInout)
}

/// The first place outside brackets where the text continues with `mark`.
func findOutsideBrackets(_ mark: String, in text: String) -> Range<String.Index>? {
  var depth = 0
  var previous: Character = " "
  for index in text.indices {
    let character = text[index]
    if depth == 0, text[index...].hasPrefix(mark) {
      return index..<text.index(index, offsetBy: mark.count)
    }
    if "([{<".contains(character) { depth += 1 }
    if ")]}".contains(character) || (character == ">" && previous != "-") { depth -= 1 }
    previous = character
  }
  return nil
}

func isGeneric(_ function: SilFunction) -> Bool {
  !splitGenericClause(function.type).names.isEmpty
}

/// The names in `<A, B where A : P>` and the type after it.
func splitGenericClause(
  _ type: String
) -> (names: [String], requirements: [String], rest: String) {
  let plain = removeAttributes(type).type
  let text = plain.hasPrefix("@async ") ? String(plain.dropFirst(7)) : plain
  guard text.hasPrefix("<"), let end = findOutsideBrackets(" ", in: text) else {
    return ([], [], text)
  }
  let clause = String(text[text.index(after: text.startIndex)..<text.index(before: end.lowerBound)])
  let parts = clause.components(separatedBy: " where ")
  return (
    silSplit(parts[0]), parts.count > 1 ? silSplit(parts[1]) : [], String(text[end.upperBound...])
  )
}

func resultTypes(_ function: SilFunction) -> [String] {
  let type = splitGenericClause(function.type).rest
  guard let arrow = findOutsideBrackets(" -> ", in: type) else { return [] }
  let text = String(type[arrow.upperBound...])
  let parts = text.hasPrefix("(") ? silSplit(String(text.dropFirst().dropLast())) : [text]
  return parts.filter { !$0.hasPrefix("@error") }
}

func errorType(_ function: SilFunction) -> String? {
  let type = splitGenericClause(function.type).rest
  guard let arrow = findOutsideBrackets(" -> ", in: type) else { return nil }
  let text = String(type[arrow.upperBound...])
  let parts = text.hasPrefix("(") ? silSplit(String(text.dropFirst().dropLast())) : [text]
  return parts.first { $0.hasPrefix("@error") }.map { removeAttributes($0).type }
}

func returnedType(_ function: SilFunction) -> String {
  let types = resultTypes(function)
  return types.count == 1 ? removeAttributes(types[0]).type : "(\(types.joined(separator: ", ")))"
}

/// Where a finished call keeps what the function returned.
func returnedValue(_ function: SilFunction, _ call: String) -> String {
  guard resultTypes(function).first?.hasPrefix("@out ") == true,
    let address = function.blocks.first?.parameters.first
  else { return "\(call).r" }
  return "\(call).c\(address.id)"
}

/// Swift types as the compiler prints them in declarations, spelled as in SIL.
func canonicalType(_ type: String) -> String {
  var text = removeAttributes(type).type
  if let value = findOutsideBrackets(" = ", in: text) { text = String(text[..<value.lowerBound]) }
  if findOutsideBrackets(" -> ", in: text) != nil { return text }
  if text.hasSuffix("?") { return "Optional<\(canonicalType(String(text.dropLast())))>" }
  if text.hasPrefix("["), text.hasSuffix("]") {
    let inner = String(text.dropFirst().dropLast())
    guard let colon = findOutsideBrackets(" : ", in: inner) else {
      return "Array<\(canonicalType(inner))>"
    }
    return
      "Dictionary<\(canonicalType(String(inner[..<colon.lowerBound]))), \(canonicalType(String(inner[colon.upperBound...])))>"
  }
  if text.hasPrefix("("), text.hasSuffix(")") {
    let parts = tupleTypes(String(text.dropFirst().dropLast()))
    return parts.count == 1 ? parts[0] : "(\(parts.joined(separator: ", ")))"
  }
  return text
}

func tupleTypes(_ list: String) -> [String] {
  silSplit(list).map { part in
    canonicalType(labelLength(part).map { String(part.dropFirst($0)) } ?? part)
  }
}

/// The length of the `name: ` that a part of a tuple starts with.
func labelLength(_ part: String) -> Int? {
  let label = part.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
  return !label.isEmpty && part.dropFirst(label.count).hasPrefix(": ") ? label.count + 2 : nil
}

private func isAccessor(_ name: String) -> Bool {
  [
    ".getter", ".setter", ".modify", ".read", ".didset", ".willset", ".unsafeMutableAddressor",
    ".unsafeAddressor", ".deinit", ".__deallocating_deinit", ".__isolated_deallocating_deinit",
    ".__ivar_initializer", ".__ivar_destroyer",
  ].contains(where: name.hasSuffix)
}

/// The type that an init such as `T.init(x:)` or `T.init<A>(_:)` makes.
func initializedType(_ name: String) -> String? {
  guard let mark = name.range(of: ".init(") ?? name.range(of: ".init<") else { return nil }
  return String(name[..<mark.lowerBound])
}

/// `Queue.push<A>(_:)` and `Queue<>.push(_:)` as `Queue.push(_:)`.
func silWithoutArguments(_ name: String) -> String {
  var depth = 0
  return name.filter { character in
    if character == "<" { depth += 1 }
    defer { if character == ">" { depth -= 1 } }
    return depth == 0
  }
}

/// Whether the compiler wrote this init, which gives every stored property a value.
private func isMemberwise(_ start: SilFunction) -> Bool {
  start.lines.contains { $0.hasPrefix("// %0 \"$implicit_value\"") }
}

/// The type arguments in a type such as `Queue<Int>.Index`.
func silArguments(_ type: String) -> [String] {
  guard let open = type.firstIndex(of: "<") else { return [] }
  var depth = 0
  for index in type[open...].indices {
    if type[index] == "<" { depth += 1 }
    if type[index] == ">", type[type.index(before: index)] != "-" { depth -= 1 }
    if depth == 0 { return silSplit(String(type[type.index(after: open)..<index])) }
  }
  return []
}

/// Functions that code outside the file can call.
func callableFunctions(_ module: SilModule) -> [SilFunction] {
  module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isPrivate && !isSilCopy(function.symbol) && !function.isLibrary
      && !module.isMadeForObservation(function)
      && !function.isGlobalAccessor && !function.isForeign
      && !isAccessor(function.name) && !function.name.contains(".__derived_")
      && ![
        "closure #", "implicit closure #", "default argument ",
        "variable initialization expression ",
        "one-time initialization ", "protocol witness ", "property wrapper backing initializer ",
        "key path ", "globalinit", "vtable thunk for ", "specialized ",
      ].contains(where: function.name.hasPrefix)
  }
}

func findReachable(_ roots: [String], in module: SilModule) -> [SilFunction] {
  var seen: Set<String> = []
  var found: [SilFunction] = []
  var pending = roots
  while let symbol = pending.popLast() {
    guard seen.insert(symbol).inserted, !module.isDescribed(symbol),
      let function = module.functions[symbol]
    else { continue }
    found.append(function)
    pending += module.references(function)
  }
  return found
}

/// The deinits with code of their own, for the classes and the structs that can't be copied that
/// these functions make. Those of subclasses call the one of the superclass.
private func writtenDeinits(_ functions: [SilFunction], in module: SilModule) -> [String] {
  // An init that sets each property alone never makes the whole struct at once.
  let started = functions.compactMap { function in
    initializedType(
      silWithoutArguments(function.name).replacingOccurrences(of: "specialized ", with: ""))
  }.filter { module.nominals[$0]?.kind == .structure }
  let made = Set(
    functions.flatMap(\.blocks).flatMap(\.instructions).compactMap { instruction -> String? in
      switch instruction.name {
      case "alloc_ref":
        return instruction.text.split(separator: "$").last.map { silWithoutArguments(String($0)) }
      case "struct":
        let type = silWithoutArguments(String(instruction.text.dropFirst()))
        return String(type.prefix { $0 != " " })
      default: return nil
      }
    }.flatMap(module.superclasses)
  ).union(started)
  return module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isLibrary && made.contains(String(function.name.dropLast(7)))
      && isWrittenDeinit(function, in: module)
  }.map(\.name)
}

/// Whether it is the name of a deinit. That of a function inside one ends in the same way, such as
/// `$defer #1 () in Guard.deinit`.
func isDeinit(_ name: String) -> Bool { name.hasSuffix(".deinit") && !name.contains(" in ") }

/// The compiler lets the deinit of a subclass call the one of its superclass.
func isWrittenDeinit(_ function: SilFunction, in module: SilModule) -> Bool {
  isDeinit(function.name)
    && function.blocks.flatMap(\.instructions).contains { instruction in
      if ["try_apply", "begin_apply", "store", "global_addr", "cond_fail"].contains(
        instruction.name)
      {
        return true
      }
      let symbol = String(instruction.text.prefix { $0 != " " })
      return instruction.name == "function_ref"
        && module.functions[symbol].map { isDeinit($0.name) } != true
    }
}

func globalSymbols(_ functions: [SilFunction]) -> Set<String> {
  var found: Set<String> = []
  for instruction in functions.flatMap(\.blocks).flatMap(\.instructions)
  where instruction.name == "global_addr" {
    found.insert(String(instruction.text.prefix { $0 != " " }))
  }
  return found
}

/// Swift checks access to a global variable when the program runs, but not to a constant.
func usesVariables(_ functions: [SilFunction]) -> Bool {
  functions.flatMap(\.blocks).flatMap(\.instructions).contains {
    $0.name == "begin_access" && $0.text.contains("[dynamic]")
  }
}

/// The types whose fields or cases the functions use.
private func openedTypes(_ functions: [SilFunction]) -> Set<String> {
  var found: Set<String> = []
  for instruction in functions.flatMap(\.blocks).flatMap(\.instructions) {
    for part in instruction.text.split(separator: "#", omittingEmptySubsequences: false).dropFirst()
    {
      let path = part.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
      if let dot = path.lastIndex(of: ".") { found.insert(String(path[..<dot])) }
    }
  }
  return found
}

func silReplaceNames(_ text: String, _ names: [String: String]) -> String {
  var output = ""
  var word = ""
  var isQuoted = false
  var previous: Character = " "
  for character in text {
    if character.isLetter || character.isNumber || character == "_" {
      word.append(character)
    } else {
      output += isQuoted ? word : names[word] ?? word
      word = ""
      if character == "\"", previous != "\\" { isQuoted.toggle() }
      output.append(character)
    }
    previous = character
  }
  return output + (names[word] ?? word)
}

/// Chooses the values to try for each type.
private final class SilValues {
  let module: SilModule
  let translator: SilTranslator
  /// Types that only earlier calls make, because an action returns them.
  let returned: Set<String>
  /// Types whose insides the checked code uses.
  let opened: Set<String>
  /// C structs, which Swift makes from their fields.
  let imported: Set<String>
  private(set) var definitions: [String] = []
  private(set) var pools: [String: String] = [:]
  private(set) var omittedCases: Set<String> = []
  private(set) var existentialSamples: Set<String> = []
  private(set) var samplesAny = false
  private(set) var nilParents: Set<String> = []
  private(set) var standIns: Set<String> = []
  private(set) var wholeNumbers: Set<String> = []
  /// Constants that the inits of sample values read.
  private(set) var constants: Set<String> = []
  private var samples: [String: SilDomain] = [:]
  private var sets = 0
  private var visiting: Set<String> = []
  private var binders = 0
  private var operators = 0
  private let functions: [String: SilFunction]
  private let starts: [String: [SilFunction]]
  private let lowered: Set<String>
  /// How many strings there are to try.
  private let strings: Int
  private let rung: SilRung
  /// Whether plain values take only a few samples too on the last rung.
  private let reducesPlainValues: Bool
  /// Objects that code outside can read, or nil when calls can't take objects.
  let readable: SilReadableObjects?
  /// Classes whose objects some call can take from the start.
  private(set) var objects: Set<String> = []
  /// The inits that make objects for calls.
  private(set) var makers: [SilFunction] = []
  private(set) var canNarrow = false
  /// How many types the values are being chosen inside of.
  private var depth = 0
  /// Types whose values can hold values of the same type.
  private var recursive: Set<String> = []
  /// The values that one of them takes inside itself while its next level is made.
  private var innerSamples: [String: SilDomain] = [:]
  /// Keeps the names of these sets apart from those of other values.
  private let prefix: String

  init(
    _ module: SilModule, _ translator: SilTranslator, returned: Set<String>, opened: Set<String>,
    imported: Set<String>, strings: Int, rung: SilRung, reducesPlainValues: Bool,
    readable: SilReadableObjects?, prefix: String = ""
  ) {
    self.readable = readable
    self.prefix = prefix
    self.rung = rung
    self.reducesPlainValues = reducesPlainValues
    self.strings = strings
    self.module = module
    self.translator = translator
    self.returned = returned
    self.opened = opened
    self.imported = imported
    var functions: [String: SilFunction] = [:]
    var starts: [String: [SilFunction]] = [:]
    var lowered: Set<String> = []
    for function in module.order.compactMap({ module.functions[$0] }) {
      if !(function.isForeign && function.isHidden), let type = initializedType(function.name) {
        starts[type, default: []].append(function)
      }
      functions[function.name] = functions[function.name] ?? function
      lowered.formUnion(silNames(in: function.type))
    }
    self.functions = functions
    self.starts = starts
    self.lowered = lowered
  }

  func parameter(
    _ type: String, isBeforeCalls: Bool, takesObjects: Bool = false, isInSubscript: Bool = false
  ) throws -> SilDomain {
    do {
      if takesObjects, readable == nil, findObject(in: type, module.nominals) != nil {
        throw SilError(
          description:
            "passing an object is not translated yet together with async calls, @refines, @view or a rule that compares objects"
        )
      }
      let made = takesObjects ? try prepared(type, isBeforeCalls) : nil
      return reduce(try made ?? argument(type, isBeforeCalls), type, isInSubscript)
    } catch let error
      as SilError
    {
      let reason = error.description == unknown(type).description ? "" : ": \(error.description)"
      throw SilError(
        description: "takes a \(type), and tla-swift doesn't know which values to try\(reason)")
    }
  }

  /// On the last rung, an argument made of parts takes only a few samples.
  private func reduce(
    _ made: SilDomain, _ type: String, _ isInSubscript: Bool
  ) -> SilDomain {
    let nominal = module.nominals[canonicalType(type)]
    let isPlainEnum =
      nominal?.kind == .enumeration && nominal?.cases.allSatisfy { $0.payload == nil } == true
    guard rung.rawValue >= SilRung.few.rawValue, made.fewSize < made.size,
      reducesPlainValues || isInSubscript || !isLeaf(canonicalType(type)), !isPlainEnum
    else { return made }
    return SilDomain(
      all: made.few, few: made.few, size: made.fewSize, fewSize: made.fewSize,
      fewText: made.fewText, limits: made.keptLimits + ["only \(made.fewText)"],
      needs: made.needs, maker: made.maker)
  }

  private func isLeaf(_ type: String) -> Bool {
    SilTranslator.isScalar(type) || wholeNumberTypes.contains(type) || type == "String"
  }

  /// `nil` or an empty collection, for an init whose other values can't be made.
  func emptyParameter(_ type: String) -> SilDomain? {
    let kinds = [
      ("Optional<", ">", "{SilNone}"), ("Array<", ">", "{<<>>}"), ("Set<", ">", "{{}}"),
      ("Dictionary<", ">", "[{} -> {}]"), ("Dictionary<", ">.Keys", "{{}}"),
      ("Dictionary<", ">.Values", "{[silDictionary |-> <<>>]}"),
    ]
    let type = canonicalType(type)
    guard let kind = kinds.first(where: { type.hasPrefix($0.0) && type.hasSuffix($0.1) }) else {
      return nil
    }
    return SilDomain(all: kind.2, few: kind.2, size: 1, fewSize: 1, fewText: "")
  }

  private func basic(
    _ all: String, few: String? = nil, size: Int, fewSize: Int? = nil, _ fewText: String = "",
    isComplete: Bool = false
  ) -> SilDomain {
    SilDomain(
      all: all, few: few ?? all, size: size, fewSize: fewSize ?? size, fewText: fewText,
      isComplete: isComplete)
  }

  /// Names a set, so that the checker works it out once.
  private func named(_ made: SilDomain) -> SilDomain {
    func name(_ set: String) -> String {
      sets += 1
      definitions.append("Sil\(prefix)Sample\(sets) == \(set)")
      return "Sil\(prefix)Sample\(sets)"
    }
    let all = name(made.all)
    var result = SilDomain(
      all: all, few: made.few == made.all ? all : name(made.few), size: made.size,
      fewSize: made.fewSize, fewText: made.fewText, some: made.some, limits: made.limits,
      needs: made.needs, isComplete: made.isComplete, isPinned: made.isPinned, maker: made.maker,
      keptLimits: made.keptLimits)
    if let some = made.some, some.size < made.size {
      result.some = (name(some.set), some.size, some.limit)
    }
    return result
  }

  func bounded(_ type: String, _ bounds: [SilBound]) throws -> SilDomain {
    let arguments = silArguments(type)
    let bound = bounds.first { $0.matches(type) }
    guard let bound else {
      if type.hasPrefix("Array<") || type.hasPrefix("Set<") || type.hasPrefix("Dictionary<") {
        // More than this many values would make too many collections of three.
        let isSmall = bounds.contains {
          if case .numbers(_, let lower, let upper) = $0 { return upper - lower < 7 }
          return false
        }
        var made = try bounded(type, bounds + [.length(isSmall ? 3 : 2)])
        made.isComplete = false
        if !isSmall { made.limits.append("\(type) of up to 2 elements") }
        return made
      }
      return try domain(type, isBeforeCalls: true)
    }
    let set: String
    var isComplete = true
    switch bound {
    case .numbers(let numbers, let lower, let upper):
      guard let width = integerBitWidth(type),
        type.hasPrefix("U")
          ? lower >= 0 && UInt(upper) <= UInt.max >> (64 - width)
          : lower >= Int.min >> (64 - width) && upper <= Int.max >> (64 - width)
      else {
        throw SilError(description: "integer bound outside the range of \(type)")
      }
      let isStoredSigned = type.hasPrefix("U") && width < 64 && upper >= 1 << (width - 1)
      set =
        isStoredSigned ? "{SilSigned(silOne, \(width)) : silOne \\in \(numbers)}" : numbers
    case .strings(let strings):
      guard type == "String" else {
        throw SilError(description: "string @values requires String, got \(type)")
      }
      set = strings
    case .length(let length):
      let elements = bounds.filter { $0.kind != .collection }
      let parts = try arguments.map { try bounded($0, elements) }
      isComplete = parts.allSatisfy(\.isComplete)
      let arguments = parts.map(\.all)
      if type.hasPrefix("Array<"), let element = arguments.first {
        set = "(UNION {[1..silN -> \(element)] : silN \\in 0..\(length)})"
      } else if type.hasPrefix("Set<"), let element = arguments.first {
        set = "{silSet \\in SUBSET \(element) : Cardinality(silSet) <= \(length)}"
      } else if type.hasPrefix("Dictionary<"), arguments.count == 2 {
        set =
          "(UNION {[silKeys -> \(arguments[1])] : silKeys \\in {silSet \\in SUBSET \(arguments[0]) : Cardinality(silSet) <= \(length)}})"
      } else {
        throw SilError(description: "@maxLength requires a collection, got \(type)")
      }
    }
    var made = basic(set, size: 1, isComplete: isComplete)
    made.isPinned = true
    return made
  }

  /// A closure given to a call is a table, and one inside another value also names its type.
  private func argument(_ type: String, _ isBeforeCalls: Bool) throws -> SilDomain {
    guard let callback = module.callback(type) else {
      return try domain(type, isBeforeCalls: isBeforeCalls)
    }
    return try tables(callback, isBeforeCalls)
  }

  private func tables(_ callback: SilCallback, _ isBeforeCalls: Bool) throws -> SilDomain {
    if let refusal = callback.refusal { throw SilError(description: refusal) }
    depth += 1
    defer { depth -= 1 }
    let values: SilDomain
    if callback.results.isEmpty, !callback.isChanging {
      values = basic("{0}", size: 1)
    } else {
      let type = callback.isChanging ? callback.parameters[0] : callback.result
      values = try domain(removeAttributes(type).type, isBeforeCalls: isBeforeCalls)
    }
    var errors: SilDomain?
    if let error = callback.error {
      errors = try domain(error, isBeforeCalls: isBeforeCalls)
    }
    return named(
      silCallbackTables(callback, keys: try tableKeys(callback), values: values, errors: errors))
  }

  /// The values of the first argument of a closure, unless a table can't list them.
  private func tableKeys(_ callback: SilCallback) throws -> SilDomain? {
    guard let first = callback.parameters.first else { return nil }
    let type = canonicalType(first)
    guard type != "Any", !type.hasPrefix("any "), !type.contains(" -> "),
      !module.nominals.canHoldObjects(type)
    else { return nil }
    do { return try domain(type, isBeforeCalls: true) } catch is SilError { return nil }
  }

  /// Recipes for a value that is an object or holds one, or nil for any other type. The operator in
  /// `maker` carries a recipe out when the call is made.
  private func prepared(_ type: String, _ isBeforeCalls: Bool) throws -> SilDomain? {
    let type = canonicalType(type)
    if type.hasPrefix("any ") {
      let holdsObjects = conformers(type).contains { findObject(in: $0, module.nominals) != nil }
      return holdsObjects ? try existential(type, isBeforeCalls, takesObjects: true) : nil
    }
    guard module.callback(type) == nil, let object = findObject(in: type, module.nominals) else {
      return nil
    }
    if type.hasPrefix("Optional<") {
      guard let part = try prepared(silArguments(type)[0], isBeforeCalls), let maker = part.maker
      else { return nil }
      return SilDomain(
        all: "SilOptionals(\(part.all))", few: "SilOptionals(\(part.few))", size: part.size + 1,
        fewSize: part.fewSize + 1, fewText: "nil, \(part.fewText)", limits: part.limits,
        needs: part.needs, maker: try define("SilNew", silOptionalRecipeOperator(maker)))
    }
    guard let nominal = module.nominals[type], !nominal.isForeign, nominal.kind != .enumeration
    else { throw SilError(description: "it holds a \(object), and only a struct can do that yet") }
    let key = "\(isBeforeCalls ? "before calls " : "")object \(type)"
    if let known = samples[key] { return known }
    let isObject = nominal.kind == .object
    let isInside = visiting.contains(type)
    if isInside, !isObject || isBeforeCalls {
      throw SilError(description: "\(type) contains itself")
    }
    if isObject { try checkClass(nominal, type) }
    let places = isObject && !isBeforeCalls ? readable?.places[type] ?? [] : []
    let limit = rung == .all ? silObjectLimit : 2
    var pool: String?
    if isObject, !isBeforeCalls {
      pool = pools[type] ?? "made\(pools.count + 1)"
      pools[type] = pool
    }
    let known = pool.map { "(\(([$0] + places.map(\.set)).joined(separator: " \\cup ")))" }
    let old = "{[known |-> silOne] : silOne \\in 1..\(limit + 1)}"
    if isInside, let known {
      return SilDomain(
        all: old, few: old, size: limit + 1, fewSize: limit + 1, fewText: "objects of \(type)",
        maker: try define("SilOld") {
          "\($0)(recipe, g, h) == SilKnown(recipe.known, \(known), g, h)"
        })
    }
    visiting.insert(type)
    defer { visiting.remove(type) }
    canNarrow = canNarrow || isObject
    var recipes: [SilRecipe] = []
    var parts: [SilDomain] = []
    var refused: [String] = []
    for start in inits(of: type, nominal) {
      do {
        let (recipe, values) = try makeRecipe(start, isBeforeCalls)
        recipes.append(recipe)
        parts.append(values)
        makers.append(start)
      } catch let error as SilError {
        let (reason, name) = (error.description, publicName(start))
        refused.append(reason.hasPrefix(name) ? reason : "\(name): \(reason)")
      }
    }
    if isObject, !recipes.isEmpty || !places.isEmpty { objects.insert(type) }
    guard !recipes.isEmpty || !places.isEmpty || (pool != nil && returned.contains(type)) else {
      throw SilError(
        description: refused.isEmpty
          ? "every init of \(type) is private or generic" : refused.joined(separator: "; "))
    }
    let name = try define("SilNew") {
      try silRecipeOperator(
        $0, recipes, isObject: isObject, known: known,
        isFull: pool.map { "Cardinality(\($0)) >= \(limit)" })
    }
    func collect(_ sets: [String]) -> String {
      "(\((sets + (pool == nil ? [] : [old])).joined(separator: " \\cup ")))"
    }
    let oldSize = pool == nil ? 0 : limit + 1
    var made = SilDomain(
      all: collect(parts.map(\.all)), few: collect(parts.map(\.few)),
      size: parts.reduce(oldSize) { $0 + $1.size },
      fewSize: parts.reduce(oldSize) { $0 + $1.fewSize },
      fewText: isObject ? "a few objects of \(type)" : "a few samples of \(type)",
      limits: parts.flatMap(\.limits),
      needs: isObject && !objects.contains(type)
        ? [type] : parts.reduce(into: []) { $0.formUnion($1.needs) },
      maker: name)
    made.limits += refused.map { "no \(type) from \($0)" }
    if isObject {
      let paths = places.map { $0.path.isEmpty ? "the state itself" : $0.path }
      made.keptLimits = [
        describeObjects(
          type, paths, new: recipes.isEmpty ? nil : limit, old: pool == nil ? nil : limit + 1)
      ]
      made.limits += made.keptLimits
    }
    let sample = named(made)
    samples[key] = sample
    return sample
  }

  private func conformers(_ type: String) -> [String] {
    module.conformers(to: type.dropFirst(4).components(separatedBy: " & "))
  }

  /// A value of each type of the program that conforms to a protocol.
  private func existential(
    _ type: String, _ isBeforeCalls: Bool, takesObjects: Bool
  ) throws -> SilDomain {
    guard visiting.insert(type).inserted else {
      throw SilError(description: "\(type) contains itself")
    }
    defer { visiting.remove(type) }
    var parts: [SilDomain] = []
    var (all, few): ([String], [String]) = ([], [])
    var makers: [(tag: String, maker: String)] = []
    var limits: [String] = []
    for name in conformers(type) {
      do {
        let recipes = takesObjects ? try prepared(name, isBeforeCalls) : nil
        let made = try recipes ?? domain(name, isBeforeCalls: isBeforeCalls)
        parts.append(made)
        if let maker = made.maker { makers.append((name, maker)) }
        all.append("{[t |-> \"\(name)\", v |-> silValue] : silValue \\in \(made.all)}")
        few.append("{[t |-> \"\(name)\", v |-> silValue] : silValue \\in \(made.few)}")
        existentialSamples.insert("\(name) as \(type)")
      } catch let error as SilError {
        limits.append("no \(name) as \(type): \(error.description)")
      }
    }
    if type == "any Error" {
      parts.append(basic("", size: 1))
      all.append("{[t |-> \"another error\", v |-> 0]}")
      few.append("{[t |-> \"another error\", v |-> 0]}")
    }
    guard !parts.isEmpty else {
      let reasons = limits.isEmpty ? ["no type of the program conforms to it"] : limits
      throw SilError(description: reasons.joined(separator: "; "))
    }
    var made = SilDomain(
      all: "(\(all.joined(separator: " \\cup ")))", few: "(\(few.joined(separator: " \\cup ")))",
      size: parts.reduce(0) { $0 + $1.size }, fewSize: parts.reduce(0) { $0 + $1.fewSize },
      fewText: "a few samples of \(type)", limits: parts.flatMap(\.limits) + limits,
      needs: parts.contains { $0.needs.isEmpty }
        ? [] : parts.reduce(into: []) { $0.formUnion($1.needs) })
    made.keptLimits = parts.flatMap(\.keptLimits) + limits
    if !makers.isEmpty {
      made.maker = try define("SilNew", silExistentialRecipeOperator(makers))
    }
    return made
  }

  private func describeObjects(
    _ type: String, _ paths: [String], new: Int?, old: Int?
  ) -> String {
    var sources: [String] = []
    if let new { sources.append(old == nil ? "a new object" : "one of up to \(new) new objects") }
    if let old {
      let inside =
        paths.isEmpty ? "" : ", or that code outside reads from \(paths.joined(separator: ", "))"
      sources.append("one of the first \(old) that earlier calls took or returned\(inside)")
    }
    return "\(type) as \(sources.joined(separator: ", or ")), which only these calls change"
  }

  private func checkClass(_ nominal: SilNominal, _ type: String) throws {
    if nominal.isActor { throw SilError(description: "\(type) is an actor") }
    if type.contains("<") { throw SilError(description: "\(type) is a generic class") }
    let isInherited =
      nominal.superclass.flatMap { module.nominals[$0] }?.kind == .object
      || module.nominals.declared.contains { $0.value.superclass == type }
    if isInherited { throw SilError(description: "\(type) has a superclass or subclasses") }
  }

  /// The inits that code outside can call. SIL keeps those of a class apart from the code that
  /// sets up an object.
  private func inits(of type: String, _ nominal: SilNominal) -> [SilFunction] {
    let all =
      nominal.kind == .object
      ? module.order.compactMap { module.functions[$0] }.filter {
        $0.name.hasPrefix(type + ".__allocating_init(")
      } : starts[type] ?? []
    return all.filter { start in
      !start.isPrivate && !isGeneric(start) && !start.isAsync
        && [type, "Optional<\(type)>"].contains(returnedType(start))
    }
  }

  private func publicName(_ start: SilFunction) -> String {
    start.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
  }

  private func makeRecipe(
    _ start: SilFunction, _ isBeforeCalls: Bool
  ) throws -> (SilRecipe, SilDomain) {
    let body = findReachable([start.symbol], in: module)
    try checkSilConcurrency(body)
    if let type = openedTypes(body).intersection(standIns).min() {
      throw SilError(
        description: "\(start.name) uses the contents of \(type), which is from another module")
    }
    let parts = try SilTranslator.parameterTypes(start.type).dropLast().map {
      let type = removeAttributes($0).type
      return try prepared(type, isBeforeCalls) ?? argument(type, isBeforeCalls)
    }
    let probe = SilTranslator(module)
    _ = probe.operatorName(start.symbol)
    try probe.translateReachable()
    if let reason = probe.unmodeled.first { throw SilError(description: reason) }
    let name = publicName(start)
    let isOptional = returnedType(start).hasPrefix("Optional<")
    let values = combine(parts, name) {
      "[made |-> \"\(name)\", of |-> <<\($0.joined(separator: ", "))>>]"
    }
    let recipe = SilRecipe(name: name, makers: parts.map(\.maker)) { [translator] in
      let usesGlobals = translator.usesGlobals(start.symbol)
      let usesHeap = translator.usesHeap(start.symbol)
      let given =
        translator.operatorArguments(
          start.symbol, try resultAddresses(start, translator) + $0 + ["0"])
        + (usesGlobals ? [$1] : []) + (usesHeap ? [$2] : [])
      return SilRecipe.SilMade(
        text: "\(translator.operatorName(start.symbol))(\(given.joined(separator: ", ")))",
        value: returnedValue(start, "call"), isOptional: isOptional, usesGlobals: usesGlobals,
        usesHeap: usesHeap)
    }
    return (recipe, values)
  }

  /// Names an operator, once for each text.
  private func define(_ name: String, _ make: (String) throws -> String) throws -> String {
    operators += 1
    let name = "Sil\(prefix)\(name.dropFirst(3))\(operators)"
    definitions.append(try make(name))
    return name
  }

  /// Before the first call there are no values from earlier calls.
  private func domain(_ type: String, isBeforeCalls: Bool) throws -> SilDomain {
    depth += 1
    defer { depth -= 1 }
    let type = canonicalType(type)
    let made = try list(type, isBeforeCalls: isBeforeCalls)
    guard depth > 1, isLeaf(type), made.fewSize < made.size else { return made }
    canNarrow = true
    guard rung != .all else { return made }
    var few = basic(made.few, size: made.fewSize, fewSize: made.fewSize, made.fewText)
    few.limits = ["\(type) inside another value only from \(made.fewText)"]
    return few
  }

  private func integers(_ all: String, _ size: Int) -> SilDomain {
    rung == .fewCalls
      ? basic(all, few: "{0, 2}", size: size, fewSize: 2, "0 and 2")
      : basic(all, few: "{-1, 0, 2}", size: size, fewSize: 3, "-1, 0 and 2")
  }

  private func list(_ type: String, isBeforeCalls: Bool) throws -> SilDomain {
    if ["Range<Int>", "ClosedRange<Int>"].contains(type) {
      let ranges = "{[lowerBound |-> 0, upperBound |-> 0], [lowerBound |-> -1, upperBound |-> 2]}"
      var made = basic(ranges, size: 2)
      made.limits = ["\(type) as an empty one from 0 and one from -1 to 2"]
      return made
    }
    // Contents that the checked code never looks at would only multiply the states.
    let isPassedOn =
      module.nominals[type]?.isForeign == true && lowered.contains(type) && !opened.contains(type)
    if !isPassedOn, let nominal = module.nominals[type] {
      return try domain(nominal, type, isBeforeCalls: isBeforeCalls)
    }
    switch type {
    case "Int", "Int32", "Int64": return integers("-3..3", 7)
    case "UInt", "UInt32", "UInt64":
      return basic("0..3", few: "{0, 2}", size: 4, fewSize: 2, "0 and 2")
    // Small types trap at their limits, which few steps reach. SIL keeps the largest unsigned
    // number as -1.
    case "Int8": return integers("(-3..3 \\cup {-128, 127})", 9)
    case "Int16": return integers("(-3..3 \\cup {-32768, 32767})", 9)
    case "UInt8", "UInt16":
      return basic("(0..3 \\cup {-1})", few: "{0, 2}", size: 5, fewSize: 2, "0 and 2")
    case "Character": return basic(#"{"a", "_"}"#, size: 2)
    case _ where type.hasPrefix("any "):
      return try existential(type, isBeforeCalls, takesObjects: false)
    case "NSNull":
      return basic("{[silNull |-> TRUE]}", size: 1)
    case "NSNumber":
      let set = #"{SilNumber("Int", n) : n \in {-1, 0, 2}}"#
      return basic(set, size: 3)
    case "Any":
      samplesAny = true
      let numbers = #"{[t |-> "Int", v |-> n] : n \in {-1, 0, 2}}"#
      let strings = "{[t |-> \"String\", v |-> s] : s \\in SilFew(Sil\(prefix)Strings)}"
      let set = "(\(numbers) \\cup \(strings))"
      return basic(set, size: 5)
    case "Bool": return basic("BOOLEAN", size: 2, isComplete: true)
    case "String":
      return basic(
        "Sil\(prefix)Strings", few: "SilFew(Sil\(prefix)Strings)", size: strings, fewSize: 2,
        "2 strings")
    case "UUID": return basic("{\"uuid 1\", \"uuid 2\"}", size: 2)
    case _ where wholeNumberTypes.contains(type):
      wholeNumbers.insert(type)
      return basic(
        #"{"-1.0", "0.0", "0.5", "1.0"}"#, few: #"{"0.0", "1.0"}"#, size: 4, fewSize: 2, "0 and 1")
    default: break
    }
    if let callback = module.callback(type) {
      let made = try tables(callback, isBeforeCalls)
      func name(_ set: String) -> String {
        "{[t |-> \"\(callback.symbol)\", v |-> <<silTable>>] : silTable \\in \(set)}"
      }
      return SilDomain(
        all: name(made.all), few: name(made.few), size: made.size, fewSize: made.fewSize,
        fewText: made.fewText, limits: made.limits, needs: made.needs)
    }
    if type.hasPrefix("("), findOutsideBrackets(" -> ", in: type) == nil {
      let parts = try tupleTypes(String(type.dropFirst().dropLast())).map {
        try domain($0, isBeforeCalls: isBeforeCalls)
      }
      guard !parts.isEmpty else { throw unknown(type) }
      return combine(parts, type) { "<<\($0.joined(separator: ", "))>>" }
    }
    if let open = type.firstIndex(of: "<"), type.hasSuffix(">") {
      let arguments = silSplit(String(type[type.index(after: open)...].dropLast()))
      let kind = "\(type[..<open]) \(arguments.count)"
      if kind != "Optional 1", arguments.contains(where: { $0.contains(" -> ") }) {
        throw SilError(description: "a closure inside \(type[..<open]) is not translated yet")
      }
      if kind == "KeyPath 2", let root = module.nominals[arguments[0]], root.kind == .structure {
        let paths = root.fields.filter { canonicalType($0.type) == arguments[1] }
          .map { "<<\"\($0.name)\">>" }
        guard !paths.isEmpty else { throw unknown(type) }
        let set = "{\(paths.joined(separator: ", "))}"
        return basic(
          set, few: "SilFew(\(set))", size: paths.count, fewSize: min(2, paths.count),
          "2 key paths")
      }
      guard ["Optional 1", "Array 1", "ContiguousArray 1", "Set 1", "Dictionary 2"].contains(kind)
      else {
        throw unknown(type)
      }
      if kind == "Optional 1", visiting.contains(arguments[0]), innerSamples[arguments[0]] == nil {
        nilParents.insert(arguments[0])
        recursive.insert(arguments[0])
        return basic("{SilNone}", size: 1)
      }
      let missing = arguments.filter { visiting.contains($0) && innerSamples[$0] == nil }
      if !missing.isEmpty, let empty = emptyParameter(type) {
        recursive.formUnion(missing)
        return empty
      }
      // An optional number is narrowed no sooner than a number.
      let isOptional = kind == "Optional 1"
      depth -= isOptional ? 1 : 0
      defer { depth += isOptional ? 1 : 0 }
      let parts = try arguments.map { try domain($0, isBeforeCalls: isBeforeCalls) }
      if kind == "Optional 1" {
        let part = parts[0]
        return SilDomain(
          all: "SilOptionals(\(part.all))", few: "SilOptionals(\(part.few))",
          size: part.size + 1, fewSize: part.fewSize + 1,
          fewText: part.fewText.isEmpty ? "" : "nil, \(part.fewText)",
          some: part.some.map { ("SilOptionals(\($0.set))", $0.size + 1, $0.limit) },
          limits: part.limits, needs: part.needs, isComplete: part.isComplete)
      }
      let isArray = kind.contains("Array")
      var made = silCollectionSamples(
        type, isArray ? "Array" : kind.hasPrefix("Set") ? "Set" : "Dictionary", parts,
        length: rung == .all ? 3 : 2)
      if isArray {
        canNarrow = true
        if rung != .all { made.limits.append("\(type) of up to 2 elements") }
      }
      if kind == "Set 1", module.nominals[arguments[0]]?.kind == .enumeration, parts[0].size <= 12 {
        made = SilDomain(
          all: "(SUBSET \(parts[0].all))", few: made.few, size: 1 << parts[0].size,
          fewSize: made.fewSize, fewText: made.fewText, some: made.some, limits: parts[0].limits,
          needs: made.needs, isComplete: parts[0].isComplete)
      }
      return named(made)
    }
    if type == "Hasher" { return basic("{<<>>}", size: 1) }
    // The module's SIL doesn't declare a type of another module. Two different values stand for
    // all of them while the checked code only passes them on. They are records, because a library
    // function that expects a collection would accept a string.
    guard lowered.contains(type), type != "Never", type.first?.isUppercase == true else {
      throw unknown(type)
    }
    guard !opened.contains(type) else {
      throw SilError(description: "\(type) is from another module and its contents are used")
    }
    standIns.insert(type)
    let pair = "{[standIn |-> \"\(type) 1\"], [standIn |-> \"\(type) 2\"]}"
    return basic(pair, size: 2)
  }

  private func unknown(_ type: String) -> SilError {
    SilError(description: "tla-swift can't make a \(type)")
  }

  private func domain(_ nominal: SilNominal, _ type: String, isBeforeCalls: Bool) throws
    -> SilDomain
  {
    if returned.contains(type), !isBeforeCalls {
      let pool = pools[type] ?? "made\(pools.count + 1)"
      pools[type] = pool
      if starts[type]?.contains(where: {
        module.publicNames.contains($0.name) && !isGeneric($0) && returnedType($0) == type
      }) == true {
        let built = try domain(nominal, type, isBeforeCalls: true)
        let set = "(\(built.all) \\cup \(pool))"
        return SilDomain(
          all: set, few: "SilFew(\(set))", size: built.size + 2, fewSize: 2,
          fewText: "2 samples of \(type)", limits: built.limits)
      }
      return SilDomain(
        all: pool, few: "SilFew(\(pool))", size: 2, fewSize: 2, fewText: "2 samples of \(type)",
        needs: [type])
    }
    let key = isBeforeCalls ? "before calls \(type)" : type
    if let known = samples[key] { return known }
    guard visiting.insert(type).inserted else {
      if let inner = innerSamples[type] { return inner }
      recursive.insert(type)
      throw SilError(description: "\(type) contains itself")
    }
    defer { visiting.remove(type) }
    func make() throws -> SilDomain {
      switch nominal.kind {
      case .enumeration: return try makeEnumeration(nominal, isBeforeCalls)
      case .structure: return try makeStructure(nominal, type, isBeforeCalls)
      case .object: throw SilError(description: "\(type) is a class")
      }
    }
    let before = (samples, omittedCases, nilParents)
    var made = try make()
    if recursive.contains(type), innerSamples[type] == nil {
      made = try nest(made, type) { inner in
        // What was made around the last level holds no deeper values.
        (samples, omittedCases, nilParents) = before
        innerSamples[type] = inner
        return try make()
      }
      innerSamples[type] = nil
      samples = before.0
    }
    let sample = named(made)
    if visiting.isDisjoint(with: recursive.subtracting([type])) { samples[key] = sample }
    return sample
  }

  /// The values of a type that can hold itself, up to a few levels. `first` has those that don't.
  private func nest(
    _ first: SilDomain, _ type: String, _ make: (SilDomain) throws -> SilDomain
  ) rethrows -> SilDomain {
    var levels = [named(first)]
    while levels.count <= silNestedLevels {
      let last = levels[levels.count - 1]
      let isWhole = last.size <= silNestedLimit
      let inner = SilDomain(
        all: isWhole ? last.all : last.few, few: last.few, size: isWhole ? last.size : last.fewSize,
        fewSize: last.fewSize, fewText: last.fewText, needs: last.needs)
      levels.append(named(try make(inner)))
    }
    let last = levels[levels.count - 1]
    return SilDomain(
      all: "(\(levels.map(\.all).joined(separator: " \\cup ")))", few: last.few,
      size: levels.reduce(0) { $0 + $1.size }, fewSize: last.fewSize,
      fewText: "\(last.fewSize) samples of \(type)",
      limits: last.limits + [
        "\(type) of up to \(silNestedLevels) levels inside it, the deeper ones only from a few samples"
      ], needs: last.needs)
  }

  private func makeEnumeration(_ nominal: SilNominal, _ isBeforeCalls: Bool) throws -> SilDomain {
    let omitted = omittedCases.count
    let names = nominal.cases.filter { $0.payload == nil }.map { member in
      let tag = translator.symmetricCases["\(nominal.name).\(member.name)"] ?? "\"\(member.name)\""
      return "[t |-> \(tag)]"
    }
    let plain = "{\(names.joined(separator: ", "))}"
    var made =
      names.isEmpty
      ? []
      : [
        basic(
          plain, few: "SilFew(\(plain))", size: names.count, fewSize: min(2, names.count),
          "2 cases of \(nominal.name)", isComplete: true)
      ]
    for (name, payload) in nominal.cases {
      guard let payload else { continue }
      guard payload.filter({ $0 == "(" }).count == payload.filter({ $0 == ")" }).count else {
        throw SilError(description: "the payload of \(nominal.name).\(name) is not translated yet")
      }
      let parts: [SilDomain]
      do {
        parts = try tupleTypes(payload).map { try domain($0, isBeforeCalls: isBeforeCalls) }
      } catch let error as SilError where !isBeforeCalls || !visiting.isDisjoint(with: recursive) {
        omittedCases.insert("\(nominal.name).\(name) because \(error.description)")
        continue
      }
      made.append(
        combine(parts, "\(nominal.name).\(name)") { values in
          // SIL keeps a single payload with a label as a tuple.
          let value =
            values.count == 1 && labelLength(payload) == nil
            ? values[0] : "<<\(values.joined(separator: ", "))>>"
          return "[t |-> \"\(name)\", v |-> \(value)]"
        })
    }
    guard let first = made.first, let last = made.last else {
      throw SilError(description: "\(nominal.name) has no cases")
    }
    if made.count == 1 { return first }
    // A value can be made as soon as one case can.
    let isFree = made.contains { $0.needs.isEmpty }
    let isNested = innerSamples[nominal.name] != nil
    let one = (isNested ? Array(made.dropLast()) : [first]).map { "SilPick(\($0.few), 1)" }
    return SilDomain(
      all: "(\(made.map(\.all).joined(separator: " \\cup ")))",
      few: "(\((one + [last.few]).joined(separator: " \\cup ")))",
      size: made.reduce(0) { $0 + $1.size }, fewSize: last.fewSize + one.count,
      fewText: "\(last.fewSize + one.count) samples of \(nominal.name)",
      limits: made.flatMap(\.limits),
      needs: isFree ? [] : made.reduce(into: []) { $0.formUnion($1.needs) },
      isComplete: omitted == omittedCases.count && made.allSatisfy(\.isComplete))
  }

  private func makeStructure(
    _ nominal: SilNominal, _ type: String, _ isBeforeCalls: Bool
  ) throws -> SilDomain {
    let known = imported.contains(type) ? [] : starts[type] ?? []
    let own = known.filter { !isMemberwise($0) } + known.filter(isMemberwise)
    guard !own.isEmpty else { return try makeMemberwise(nominal, type, isBeforeCalls) }
    var made: [SilDomain] = []
    var refused: [String] = []
    let open = own.filter { !$0.isPrivate }
    // An init that can stop the check is a last resort.
    let whole = open.filter { translatesWhole($0) }
    for start in whole.isEmpty ? open : whole {
      do { made.append(try makeByCalling(start, isBeforeCalls)) } catch let error as SilError {
        refused.append(error.description)
      }
    }
    if !whole.isEmpty {
      refused += open.filter { start in !whole.contains { $0.symbol == start.symbol } }
        .map { "\($0.name) has code that is not translated yet" }
    }
    guard let widest = made.indices.max(by: { made[$0].size < made[$1].size }) else {
      throw SilError(description: refused.first ?? "every init of \(type) is private")
    }
    let others = made.indices.filter { $0 != widest }.map { "SilPick(\(made[$0].few), 1)" }
    let needs =
      made.contains { $0.needs.isEmpty }
      ? [] : made.reduce(into: Set<String>()) { $0.formUnion($1.needs) }
    let isReady = needs.compactMap { pools[$0] }.sorted().map { "\($0) # {}" }
    // Without a value the search would pass by never calling what takes one.
    let all =
      "SilMade((\(made.map(\.all).joined(separator: " \\cup "))), "
      + (isReady.isEmpty ? "TRUE" : isReady.joined(separator: " /\\ ")) + ", \"\(type)\")"
    let few = ([made[widest].few] + others).joined(separator: " \\cup ")
    let fewSize = made[widest].fewSize + others.count
    return SilDomain(
      all: all, few: "SilFewMade((\(few)), \(all))", size: made.reduce(0) { $0 + $1.size },
      fewSize: fewSize,
      fewText: made.count == 1 ? made[0].fewText : "\(fewSize) samples of \(type)",
      limits: made.flatMap(\.limits) + refused.map { "no \(type) from another init: \($0)" },
      needs: needs)
  }

  private func translatesWhole(_ start: SilFunction) -> Bool {
    let probe = SilTranslator(module)
    _ = probe.operatorName(start.symbol)
    do { try probe.translateReachable() } catch { return true }
    return probe.unmodeled.isEmpty
  }

  private func makeByCalling(_ start: SilFunction, _ isBeforeCalls: Bool) throws -> SilDomain {
    if isGeneric(start) { throw SilError(description: "\(start.name) is generic") }
    let types = SilTranslator.parameterTypes(start.type).map { removeAttributes($0).type }
      .dropLast()
    let sets = try types.map { try argument($0, isBeforeCalls) }
    try checkAlone(start, findReachable([start.symbol], in: module))
    let made = try combine(sets, returnedType(start)) { try callAlone(start, $0 + ["0"]) }
    let calls = named(made)
    let value = returnedValue(start, "silMade")
    let isOptional = returnedType(start).hasPrefix("Optional<")
    func finished(_ calls: String) -> String {
      let isMade = "silCall.k = \"ret\""
      let set = "{\(value) : silMade \\in {silCall \\in \(calls) : \(isMade)}}"
      return isOptional
        ? "{silOne.v : silOne \\in {silTwo \\in \(set) : silTwo.t = \"some\"}}" : set
    }
    return SilDomain(
      all: finished(calls.all), few: finished(calls.few), size: made.size, fewSize: made.fewSize,
      fewText: made.fewText, limits: made.limits, needs: made.needs)
  }

  /// The compiler leaves out the memberwise init when nothing calls it.
  private func makeMemberwise(
    _ nominal: SilNominal, _ type: String, _ isBeforeCalls: Bool
  ) throws -> SilDomain {
    // The compiler leaves out a private init that nothing calls.
    let owner = silWithoutArguments(type)
    if module.declarations.contains(where: {
      $0.owner == owner && $0.isPrivate && $0.text.contains("init(")
    }) {
      throw SilError(description: "every init of \(type) is private")
    }
    var sets: [SilDomain] = []
    var fixed: [String: String] = [:]
    for field in nominal.fields {
      if let start = functions["variable initialization expression of \(type).\(field.name)"] {
        try checkAlone(start, findReachable([start.symbol], in: module))
        fixed[field.name] = returnedValue(start, try callAlone(start, []))
        continue
      }
      let getter = functions["\(type).\(field.name).getter"]
      if getter?.isPrivate == true {
        throw SilError(description: "the memberwise init of \(type) is private")
      }
      sets.append(
        try domain(getter.map(returnedType) ?? field.type, isBeforeCalls: isBeforeCalls))
    }
    var made = combine(sets, type) { values in
      var rest = values[...]
      let fields = nominal.fields.map { "\($0.name) |-> \(fixed[$0.name] ?? rest.removeFirst())" }
      return fields.isEmpty ? "0" : "[\(fields.joined(separator: ", "))]"
    }
    // Its own methods can give a property with a first value another one.
    if !fixed.isEmpty { made.isComplete = false }
    return made
  }

  private func checkAlone(_ start: SilFunction, _ body: [SilFunction]) throws {
    if usesVariables(body) || translator.usesHeap(start.symbol) {
      throw SilError(description: "\(start.name) uses global variables or classes")
    }
    if let type = openedTypes(body).intersection(standIns).min() {
      throw SilError(
        description: "\(start.name) uses the contents of \(type), which is from another module")
    }
    let probe = SilTranslator(module)
    _ = probe.operatorName(start.symbol)
    try probe.translateReachable()
    constants.formUnion(globalSymbols(body))
  }

  private func callAlone(_ function: SilFunction, _ arguments: [String]) throws -> String {
    let values =
      translator.operatorArguments(
        function.symbol, try resultAddresses(function, translator) + arguments)
      + (translator.usesGlobals(function.symbol) ? ["SilFirst.g"] : [])
    let name = translator.operatorName(function.symbol)
    return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
  }

  private func combine(
    _ parts: [SilDomain], _ noun: String, _ build: ([String]) throws -> String
  ) rethrows -> SilDomain {
    binders += 1
    return try combineSamples(parts, id: binders, noun: noun, build)
  }
}

/// A function that returns by address takes the place for its result first.
private func resultAddresses(_ function: SilFunction, _ translator: SilTranslator) throws
  -> [String]
{
  let entry = function.blocks.first?.parameters ?? []
  let count = entry.count - SilTranslator.parameterTypes(function.type).count
  guard count >= 0 else {
    throw SilError(description: "\(function.name) has parameters that are not translated yet")
  }
  return entry.prefix(count).map { translator.initialValue(String($0.type.dropFirst())) }
}

private struct SilContractCase {
  let rule: SilFunction
  let target: SilFunction
  let modified: [String]?

  var isMethod: Bool { target.name.contains(".") }
}

/// A rule about plain values, with the values to try for each parameter.
private struct SilTrial {
  let rule: SilFunction
  let names: [String]
  let sets: [SilDomain]
}

/// Whether a rule takes values and none of them has functions that change it.
func takesPlainValues(_ rule: SilFunction, in module: SilModule) -> Bool {
  let types = SilTranslator.parameterTypes(rule.type).map { removeAttributes($0).type }
  return !types.isEmpty
    && !types.contains { type in
      guard let nominal = module.nominals[type] else { return false }
      let owner = type.prefix { $0 != "<" }
      return nominal.kind == .object
        || module.functions.values.contains { function in
          guard !function.isLibrary, function.type.contains(owner) else { return false }
          let own = silParameters(function).filter { $0.type.prefix { $0 != "<" } == owner }
          if own.contains(where: \.isInout) { return true }
          return !own.isEmpty && module.nominals.canHoldObjects(type)
            && writesObjects(function, in: module)
        }
    }
}

private let silMemberwiseNote = "code in the module that calls "

struct SilStart {
  let field: String
  let function: SilFunction
}

func staticStart(_ global: SilGlobal) -> String { "@init \(global.symbol)" }

/// Makes a function of each first value that the compiler computed itself.
func addStaticStarts(to module: inout SilModule) {
  for global in module.globals where !global.initializer.isEmpty {
    var block = SilBlock(label: "bb0", parameters: [])
    block.instructions = global.initializer
    block.instructions.append(
      SilInstruction(results: [], name: "return", text: "%999999", isTupleResult: false))
    let start = SilFunction(
      symbol: staticStart(global), name: "initial \(global.name)", isPrivate: true,
      isLibrary: false,
      isGlobalAccessor: false, type: "() -> \(global.type)")
    start.blocks = [block]
    module.functions[start.symbol] = start
  }
}

/// Whether a global is a variable of the program, and not one that the compiler adds.
func isSilVariable(_ global: SilGlobal) -> Bool {
  !global.name.hasPrefix("clang name: _swiftEmpty")
    && !global.name.hasPrefix("one-time initialization token") && global.symbol != silEmptyArray
}

/// The functions that give global variables their first values. Swift runs one when its variable
/// is first used, so a variable comes after those that its value needs.
func findGlobalStarts(
  _ wanted: Set<String>?, in module: SilModule, _ translator: SilTranslator
) throws -> [SilStart] {
  var starts: [SilStart] = []
  var done: Set<String> = []
  var visiting: Set<String> = []
  let globals = module.globals.filter(isSilVariable)
  func visit(_ global: SilGlobal) throws {
    guard !done.contains(global.symbol) else { return }
    guard visiting.insert(global.symbol).inserted else {
      throw SilError(description: "the first value of \(global.name) needs itself")
    }
    let field = translator.globalField(global.symbol)
    guard !starts.contains(where: { $0.field == field }) else {
      throw SilError(description: "two global variables are named \(field)")
    }
    let once = module.order.compactMap { module.functions[$0] }.first { function in
      function.lines.contains { $0.hasPrefix("  alloc_global \(global.symbol) ") }
    }
    guard let start = module.functions[staticStart(global)] ?? once else {
      throw SilError(description: "no initial value found for \(global.name)")
    }
    let used = globalSymbols(findReachable([start.symbol], in: module))
    for other in globals where used.contains(other.symbol) && other.symbol != global.symbol {
      try visit(other)
    }
    starts.append(SilStart(field: field, function: start))
    done.insert(global.symbol)
  }
  for global in globals where wanted?.contains(global.symbol) ?? true { try visit(global) }
  return starts
}

/// The labels of an init, such as `init(limit:)`, which its tags are kept by.
func silInitKey(_ name: String) -> String? {
  let plain = name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
  return plain.range(of: ".init(").map { "init(" + plain[$0.upperBound...] }
}

/// The type that the rules take, if they take one.
func stateType(_ module: SilModule, rules: [String]) -> String? {
  callableFunctions(module).first { function in
    !function.name.contains(".") && rules.contains(SilTranslator.identifier(function.name))
      && !silParameters(function).isEmpty
  }.flatMap { SilTranslator.parameterTypes($0.type).first }.map { removeAttributes($0).type }
}

func abstractStates(_ module: SilModule, tags: SilTags) -> [String] {
  var types: [String] = []
  for name in tags.rules {
    guard case .refines(let path)? = tags.properties[name], path.hasSuffix(".swift"),
      let mapping = callableFunctions(module).first(where: {
        !$0.name.contains(".") && SilTranslator.identifier($0.name) == name
      })
    else { continue }
    let type = returnedType(mapping)
    if module.nominals[type] != nil, !type.contains("<"), !types.contains(type) {
      types.append(type)
    }
  }
  return types
}

/// Translates `state` in the program that a rule refines. Its steps say what is allowed, so every
/// value that is left out would report a correct program as wrong, and is refused.
private func makeAbstractModel(
  _ module: SilModule, _ program: SilAbstractProgram, state: String, name: String
) throws -> SilModel {
  func fail(_ reason: String) -> SilError {
    SilError(description: "@refines \(program.file): \(reason)")
  }
  guard program.declares(state), let nominal = module.nominals[state], !nominal.isForeign else {
    throw fail("the mapping returns \(state), which this file doesn't declare")
  }
  guard nominal.kind != .object, !state.contains("<") else {
    throw fail("the abstract state \(state) must be a struct or an enum that isn't generic")
  }
  var tags = program.tags
  tags.rules = []
  tags.properties = [:]
  do {
    return try makeSilModel(module, tags: tags, calls: 0, abstract: (name, state))
  } catch let error as SilError {
    throw fail(error.description)
  } catch is SilMissingInit {
    throw fail("\(state) needs an init that sets its first value")
  }
}

private func checkAbstract(
  _ state: String, calls: [(SilFunction, [String], [SilDomain])], leftOut: [String]
) throws {
  if let reason = leftOut.first {
    throw SilError(description: "every action and init of \(state) must be translated: \(reason)")
  }
  for (function, types, domains) in calls {
    if function.isAsync {
      throw SilError(description: "\(function.name) is async, which is not translated yet")
    }
    for (type, domain) in zip(types, domains) where !domain.isComplete {
      let advice =
        initializedType(function.name) == nil
        ? "Bound it with @range, @values or @maxLength, or make the function private"
        : "Give the first value in an init without this argument, and make this init private"
      throw SilError(
        description:
          "\(function.name) takes a \(type), and trying only some values would report correct steps as wrong. \(advice)"
      )
    }
  }
}

/// Adds to a program what its translation needs, and names the types that it imports. `texts` are
/// those that a check uses besides the ones in the program.
func prepareModule(_ parsed: SilModule, texts: [String] = []) -> (
  module: SilModule, imported: Set<String>
) {
  var module = parsed
  module.textMode = module.findTextMode(texts)
  addStaticStarts(to: &module)
  module.findTaskStarts()
  module.collectClosures()
  module.addCallbacks()
  var imported: Set<String> = []
  for (name, fields) in [
    ("CGPoint", ["x", "y"]), ("CGSize", ["width", "height"]), ("CGVector", ["dx", "dy"]),
  ]
  where module.nominals[name] == nil {
    imported.insert(name)
    module.nominals[name] = SilNominal(
      kind: .structure, name: name, fields: fields.map { ($0, "CGFloat") })
  }
  if module.nominals["CGRect"] == nil {
    imported.insert("CGRect")
    module.nominals["CGRect"] = SilNominal(
      kind: .structure, name: "CGRect", fields: [("origin", "CGPoint"), ("size", "CGSize")])
  }
  return (module, imported)
}

func makeSilModel(
  _ parsed: SilModule, tags: SilTags, driver: SilDriver? = nil, calls givenCalls: Int?,
  isDeadlockChecked: Bool = false, rung: SilRung = .all, isDeferring: Bool = false,
  isPart: Bool = false, trace: [ObservedState]? = nil,
  abstractPrograms: [String: SilAbstractProgram] = [:],
  abstract: (module: String, state: String)? = nil, subject: SilSubject? = nil
) throws -> SilModel {
  let calls = givenCalls ?? silDefaultCalls
  let slots = givenCalls ?? silDefaultSlots
  let asyncStarts = rung == .fewCalls ? silFewCalls : 3 * slots
  let ruleNames = tags.rules
  let isPublicOnly = tags.isPublicOnly
  let areCrashesSkipped = tags.areCrashesSkipped
  let otherTexts =
    tags.bounds.values.joined().flatMap { entry -> [String] in
      if case .strings(let strings) = entry.bound { return [strings] }
      return []
    } + (trace ?? []).flatMap { silTexts(.object($0)) }
  var (module, imported) = prepareModule(parsed, texts: otherTexts)
  func shortName(_ function: SilFunction) -> String { SilTranslator.identifier(function.name) }
  let candidates = callableFunctions(module).filter { silGenericTypes($0.name) == nil }
  let names = SilTranslator(module)
  let globalFields = module.globals.map { (names.globalField($0.symbol), $0.type) }
  var tagged = try ruleNames.map { name -> SilFunction in
    let matches = candidates.filter { shortName($0) == name }
    let topLevel = matches.filter { !$0.name.contains(".") }
    if topLevel.count == 1 { return topLevel[0] }
    guard matches.count == 1, let rule = matches.first,
      let owner = rule.name.split(separator: ".").first,
      module.nominals[String(owner)]?.kind == .object,
      SilTranslator.parameterTypes(rule.type).count == 1,
      rule.type.contains("@convention(method)")
    else {
      throw SilError(
        description:
          "the rule \(name) must be a non-private top-level function or a method of a class or actor"
      )
    }
    return rule
  }
  let settled = tagged.flatMap { rule -> [SilFunction] in
    switch tags.properties[shortName(rule)] {
    case .refines: return []
    case .leadsTo(let target):
      let targets = module.order.compactMap { module.functions[$0] }
      return [rule]
        + targets.filter {
          $0.name.hasPrefix(target + "(") && !$0.isLibrary && $0.type == rule.type
        }
    default: return [rule]
    }
  }
  try module.settleRules(settled)
  tagged = tagged.map { module.functions[$0.symbol] ?? $0 }
  func readsState(_ symbols: [String]) -> Bool {
    usesState(symbols, in: module, names)
  }
  /// The global variables that each rule reads as they were before a call.
  var previousValues: [String: [String]] = [:]
  for rule in tagged where rule.name.contains(":") && !rule.name.contains(".") {
    if case .contract = tags.properties[shortName(rule)] { continue }
    let declared = try declaredParameters(rule, in: module)
    guard let last = declared.last,
      takesPlainValues(rule, in: module) || !tupleParts(last.type).isEmpty,
      let before = try previousState(last, globalFields, in: module)
    else { continue }
    let property = tags.properties[shortName(rule)]
    guard declared.count == 1, property == .always || property == .constraint else {
      throw SilError(
        description:
          "\(rule.name) compares global variables before and after a call, so it must be @always or @constraint and take nothing else"
      )
    }
    previousValues[rule.symbol] = before.values
  }
  let laws = tagged.filter { rule in
    tags.properties[shortName(rule)] == .always && previousValues[rule.symbol] == nil
      && takesPlainValues(rule, in: module)
      && !readsState([rule.symbol])
  }
  let contracts = try tagged.compactMap { rule -> SilContractCase? in
    guard case .contract(let contract) = tags.properties[shortName(rule)] else { return nil }
    return SilContractCase(
      rule: rule, target: try findContractTarget(contract, of: rule, in: candidates, tagged),
      modified: contract.modified)
  }
  for law in laws + contracts.map(\.rule) {
    let copy = makeSpokenCopy(law)
    module.functions[copy.symbol] = copy
  }
  let apart = Set((laws + contracts.map(\.rule)).map(\.symbol))
  // The orders are a choice of the search, which a rule about the future or about a call that is
  // stuck would take for a step of the program.
  let allowsOrder =
    apart.isEmpty && subject != .functions && abstract == nil && !isDeadlockChecked
    && !tags.properties.values.contains(where: \.isTemporal)
    && !module.functions.values.contains { !$0.isLibrary && ($0.isAsync || $0.startsChildren) }
  let rules = tagged.filter { !apart.contains($0.symbol) }
  /// Whether the file has no state that a rule looks at.
  let isStateless =
    subject == .functions
    || rules.isEmpty && !apart.isEmpty && tags.initial.isEmpty
      && contracts.allSatisfy {
        !$0.isMethod
          && !readsState([$0.rule.symbol, $0.target.symbol])
      }
  let hasTried = isStateless || !apart.isEmpty
  let constraints = ruleNames.filter { tags.properties[$0] == .constraint }
  let checks = ruleNames.filter { tags.properties[$0] != .view && !constraints.contains($0) }
  guard
    !tagged.isEmpty || !tags.initial.isEmpty || abstract != nil || tags.linearizable != nil
      || subject != nil
  else {
    throw SilError(
      description: "no rule to check: put /// @always above a function that returns Bool")
  }
  var targets: [String: SilFunction] = [:]
  for rule in tagged {
    let mapping: String?
    switch tags.properties[shortName(rule)] {
    case .refines: mapping = "@refines"
    case .view: mapping = "@view"
    default: mapping = nil
    }
    if let mapping {
      guard !resultTypes(rule).isEmpty, !rule.isAsync, !rule.type.contains("@error"),
        !rule.type.contains("@inout")
      else {
        throw SilError(
          description:
            "\(mapping) must return a value synchronously without throwing or taking inout arguments"
        )
      }
      continue
    }
    guard returnedType(rule) == "Bool" else {
      throw SilError(description: "\(rule.name) must return Bool")
    }
    if apart.contains(rule.symbol) {
      guard !rule.isAsync, !rule.type.contains("@error"), !rule.type.contains("@inout") else {
        throw SilError(
          description: "\(rule.name) must not be async, throw or take inout parameters")
      }
    }
    if case .leadsTo(let target) = tags.properties[shortName(rule)] {
      let found = module.order.compactMap { module.functions[$0] }.filter {
        $0.name.hasPrefix(target + "(") && !$0.isLibrary && !$0.isForeign && $0.type == rule.type
      }
      guard found.count == 1, let function = found.first else {
        throw SilError(
          description:
            "@leadsTo needs a function named \(target) with the same parameters and result as \(rule.name)"
        )
      }
      targets[shortName(rule)] = function
    }
  }
  // Deviation from tla-ts: when a called function changes the state, it prints a note and passes.
  var changers: [String: String] = [:]
  for rule in tagged + targets.values.sorted(by: { $0.symbol < $1.symbol }) {
    try requireReadOnly(rule, in: module)
    if case .possible(let name) = findWrite(of: rule, in: module) { changers[rule.symbol] = name }
  }
  func takesState(_ rule: SilFunction) -> Bool {
    !silParameters(rule).isEmpty && previousValues[rule.symbol] == nil
      && !takesPlainValues(rule, in: module)
  }
  // A constraint can limit the search of a type by the global variables that its calls change.
  let globalLimits =
    rules.contains(where: takesState)
    ? Set(
      rules.filter {
        silParameters($0).isEmpty && tags.properties[shortName($0)] == .constraint
      }.map(\.symbol)) : []
  let stateRules = rules.filter { !globalLimits.contains($0.symbol) }
  let stateType =
    tags.initial.isEmpty
      && !stateRules.contains(where: {
        silParameters($0).isEmpty || previousValues[$0.symbol] != nil
          || takesPlainValues($0, in: module)
      })
    ? abstract?.state ?? subject?.type ?? (rules.isEmpty ? tags.linearizable : nil)
      ?? (stateRules.first ?? contracts.first { $0.isMethod }?.target).flatMap { function in
        let types = silParameters(function)
        return (rules.isEmpty ? types.last : types.first)?.type
      } : nil
  if stateType == nil, let rule = rules.first(where: takesState) {
    let other = rules.first { !takesState($0) }.map { "\($0.name) reads" } ?? "the file has"
    throw SilError(
      description:
        "\(rule.name) takes a \(silParameters(rule)[0].type), but \(other) global variables. Check these rules in separate runs"
    )
  }
  for rule in stateRules where stateType != nil && silParameters(rule).first?.type != stateType {
    throw SilError(description: "every rule must take the same state, but \(rule.name) differs")
  }
  if let name = tags.linearizable, name != stateType {
    throw SilError(
      description: "@linearizable is on \(name), but the rules are about another state")
  }
  /// A rule that takes the state twice compares the states before and after each call.
  func comparesStates(_ rule: SilFunction) -> Bool {
    stateType != nil && silParameters(rule).count == 2
  }
  for rule in rules
  where stateType != nil
    && (silParameters(rule).contains(where: { $0.type != stateType })
      || silParameters(rule).count > 2)
  {
    throw SilError(
      description:
        "the rule \(rule.name) must take the state, or the states before and after a call")
  }
  let stateName = stateType.map { String($0.prefix { $0 != "<" }) }
  let isObject = stateType.flatMap { module.nominals[$0] }?.kind == .object
  let isActor = stateType.flatMap { module.nominals[$0] }?.isActor == true
  if isActor, driver != nil {
    throw SilError(description: "generic actor state is not translated yet")
  }
  let isInherited = isObject && !isActor && stateName.map(module.hasInheritance) == true
  if isInherited, let stateName {
    if driver != nil || module.nominals[stateName]?.generics.isEmpty == false {
      throw SilError(
        description: "class inheritance for the generic \(stateName) is not translated yet")
    }
    if let reason = module.nominals[stateName]?.layoutRefusal {
      throw SilError(description: reason)
    }
  } else if isObject, let stateName, !isActor {
    for symbol in module.order {
      guard let function = module.functions[symbol], !function.isLibrary,
        function.lines.contains(where: { $0.contains("class_method ") })
      else { continue }
      function.blocks = function.blocks.map { block in
        var resolved = block
        resolved.instructions = block.instructions.map { instruction in
          guard instruction.name == "class_method",
            let method = silLookedUpMethod(instruction),
            let target = module.implementations(method).first(where: { $0.tag == stateName })
          else { return instruction }
          return SilInstruction(
            results: instruction.results, name: "function_ref", text: target.symbol,
            isTupleResult: false)
        }
        return resolved
      }
    }
  }
  /// Whether it is a rule about another state. One that only shares its name can change the state.
  func isOtherRule(_ function: SilFunction) -> Bool {
    guard tags.otherRules.contains(shortName(function)), returnedType(function) == "Bool" else {
      return false
    }
    if case .none = findWrite(of: function, in: module) { return true }
    return false
  }
  let proofOnly = Set(tags.loopInvariants.map(\.name) + tags.assumptions.map(\.name))
  var own = callableFunctions(module).filter { function in
    function.name.contains(".")
      || !(proofOnly.contains(shortName(function)) || isOtherRule(function))
  }
  var leftOut = driver?.leftOut ?? []
  var leftOutSymbols: Set<String> = []
  func leaveOut(_ function: SilFunction, _ reason: String) throws {
    guard !module.canOverlap(function) else {
      throw SilError(
        description:
          "\(function.name) can overlap other calls, so it can't be left out, but it \(reason)")
    }
    leftOut.append("\(function.name) \(reason)")
    leftOutSymbols.insert(function.symbol)
  }
  if let name = driver?.asyncFunction {
    throw SilError(
      description:
        "\(name) is async, and a generic state with async functions is not translated yet")
  }
  if let driver, let stateName {
    // The driver calls the functions of a generic state.
    let targets = Dictionary(uniqueKeysWithValues: driver.calls.map { ($0.name, $0.target) })
    own = own.compactMap { function in
      let isStatic = function.name.hasPrefix("static ")
      let name = isStatic ? String(function.name.dropFirst(7)) : function.name
      guard name.hasPrefix(stateName + ".") || name.hasPrefix(stateName + "<") else {
        return function
      }
      let method = silWithoutArguments(name).dropFirst(stateName.count + 1).prefix { $0 != "(" }
      return targets[String(method)].map { function.renamed($0) }
    }
  } else if isPublicOnly, let stateName {
    own.removeAll { function in
      guard function.name.hasPrefix(stateName + ".") || function.name.hasPrefix(stateName + "<")
      else { return false }
      let name = function.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
      return !module.publicNames.contains(silWithoutArguments(name))
    }
  }

  let predicates = tagged + ruleNames.compactMap { targets[$0] }
  let memory = SilTranslator(module, allowsOrder: allowsOrder)
  func methodAction(_ function: SilFunction, _ types: [(type: String, isInout: Bool)]) -> SilAction
  {
    SilAction(
      function: function,
      arguments: types.dropLast().map { .sampled($0.type) } + [.fixed("state")],
      change: isObject ? .none : .parameter(types.count - 1))
  }
  func isOffered(_ function: SilFunction) -> Bool {
    let name =
      function.name.hasPrefix("static ") ? String(function.name.dropFirst(7)) : function.name
    let isListed = [name, silWithoutArguments(name), "." + name].contains {
      module.publicNames.contains(
        $0.replacingOccurrences(of: ".__allocating_init(", with: ".init("))
    }
    return !isPublicOnly || isListed
  }
  /// Adds the objects that code outside can read from the global variables.
  func addGlobals(to found: inout SilReadableObjects) {
    for global in module.globals where !global.isPrivate && !global.type.hasPrefix("Builtin.") {
      let field = memory.globalField(global.symbol)
      guard let mark = global.mark.map(memory.globalField) else {
        found.add(global.type, "G.\(field)", path: field)
        continue
      }
      found.add(
        global.type, "G.\(field)", path: field,
        within: { "(IF G.\(mark) = \(SilMark.done) THEN \($0) ELSE {})" }, isAlways: false)
    }
  }
  func classPrefix(_ function: SilFunction) -> String {
    (module.classOf(function) ?? "").replacingOccurrences(of: ".", with: "_") + "_"
  }
  /// Calls of a method on the objects that run this very code, or nil when it is not a method of the state.
  func objectAction(_ function: SilFunction, _ stateName: String) -> SilAction? {
    let types = silParameters(function)
    guard types.last?.type == module.classOf(function), !isGeneric(function) else { return nil }
    let receivers = module.receivers(of: function, under: stateName)
    guard !receivers.isEmpty else { return nil }
    var action = methodAction(function, types)
    action.limit(to: receivers, of: module.subclasses(stateName), "state")
    return action
  }
  let subjects = SilSubjects(module, isPublicOnly: isPublicOnly)
  let excluded = Set((predicates + contracts.map(\.target)).map(\.symbol))
  var candidateReaders: [SilAction] = []
  var uncalledReaders: [(function: SilFunction, reason: String)] = []
  var calledByRules: [String] = []
  func addReaders(_ functions: [SilFunction]) {
    let made = makeReaders(functions.filter { !excluded.contains($0.symbol) }, in: module)
    candidateReaders += made.calls
    uncalledReaders += made.leftOut
  }
  let throwRules = SilThrowRules(module, tags)
  let callsReaders = abstract == nil && (!areCrashesSkipped || throwRules.isActive)
  if !callsReaders {
    // Nothing that a function does without a change could fail the check.
  } else if isStateless {
    // The rules say which values matter to the functions that they call.
    let reached = Set(findReachable(Array(excluded), in: module).map(\.symbol))
    // The check of the rules about global variables calls every top-level function.
    let plain = subjects.plain.filter { function in
      !isOtherRule(function) && !proofOnly.contains(shortName(function))
        && !(tags.hasGlobalCheck && function.type.contains("@convention(thin)")
          && silPlainName(function.name).firstIndex(of: ".") == nil)
    }
    let own = plain.filter { reached.contains($0.symbol) && !throwRules.isTagged($0) }
    calledByRules = own.filter { !excluded.contains($0.symbol) }.map(\.name)
    addReaders(plain.filter { one in !own.contains { $0.symbol == one.symbol } })
  } else if stateType == nil {
    addReaders(
      subjects.globals.filter { function in
        !acts(function, in: module) && !proofOnly.contains(shortName(function))
          && (subject != nil || function.name.hasSuffix(".getter")
            || function.name.contains(".") && !function.name.hasPrefix("static "))
      })
  }
  var candidateActions: [SilAction] = []
  for function in own
  where !isStateless && !predicates.contains(where: { $0.symbol == function.symbol })
    && !module.isMadeForHashing(function)
  {
    let types = silParameters(function)
    if isInherited, let stateName, !isGeneric(function), let owner = module.classOf(function),
      !Set(module.superclasses(owner)).isDisjoint(with: module.subclasses(stateName))
        || module.superclasses(stateName).contains(owner)
    {
      if initializedType(function.name) == nil, let action = objectAction(function, stateName) {
        candidateActions.append(action)
      }
      continue
    }
    if let stateType, let stateName {
      guard function.name.hasPrefix(stateName + ".") || function.name.hasPrefix(stateName + "<"),
        initializedType(function.name) == nil, let last = types.last, last.isInout || isObject,
        last.type.prefix(while: { $0 != "<" }) == stateName
      else { continue }
      if isGeneric(function) || last.type != stateType {
        if let reason = module.genericRefusal(function) { try leaveOut(function, reason) }
      } else {
        candidateActions.append(methodAction(function, types))
      }
    } else {
      let isStatic = function.name.hasPrefix("static ")
      guard
        isStatic
          ? memory.usesGlobals(function.symbol)
          : function.type.contains("@convention(thin)") && !function.name.contains(".")
      else { continue }
      if subject != nil, !acts(function, in: module) { continue }
      if types.contains(where: \.isInout) {
        guard subject == nil else {
          try leaveOut(function, "takes an inout parameter")
          continue
        }
        throw SilError(
          description:
            "\(function.name) takes an inout parameter; make it private or a rule can't call it")
      }
      if isGeneric(function) {
        if let reason = module.genericRefusal(function) { try leaveOut(function, reason) }
      } else {
        candidateActions.append(
          SilAction(
            function: function,
            arguments: types.map {
              isSilMetatype($0.type) ? .fixed(module.metatypeValue($0.type)) : .sampled($0.type)
            }))
      }
    }
  }
  var settable: [String] = []
  var settableSetters: [SilFunction] = []
  if !isActor, let stateName {
    for function in module.order.compactMap({ module.functions[$0] })
    where !function.isPrivate && !function.isForeign && !function.isLibrary
      && function.name.hasSuffix(".setter")
    {
      let owner = isInherited ? module.classOf(function) ?? stateName : stateName
      guard function.name.hasPrefix(owner + ".") else { continue }
      let field = String(function.name.dropFirst(owner.count + 1).dropLast(7))
      let isPublic = module.publicNames.contains(function.name)
      guard !field.contains("."), !field.hasPrefix("$"),
        module.nominals[owner]?.protectedFields.contains(field) != true,
        !module.protectedSetters.contains(function.name),
        !isPublicOnly || isPublic
      else { continue }
      let types = silParameters(function)
      // A setter with code of its own is a method in all but name.
      let isStored =
        module.nominals[owner]?.fields.contains { $0.name == field } == true
        && module.nominals[owner]?.fieldOwners[field] == nil
      let isCalled = isStored ? isPublic && !isObject : isPublic || abstract == nil
      if isInherited {
        guard !module.receivers(of: function, under: stateName).isEmpty else { continue }
        if !isStored, let action = objectAction(function, stateName) {
          candidateActions.append(action)
        } else {
          settable.append(field)
          settableSetters.append(function)
        }
        continue
      }
      if isCalled, driver == nil, !isGeneric(function),
        let last = types.last, last.isInout || isObject, last.type == stateType
      {
        candidateActions.append(methodAction(function, types))
      } else if !candidateActions.contains(where: { $0.function.name == function.name }) {
        settable.append(field)
        settableSetters.append(function)
      }
    }
  }
  if stateType == nil, !isStateless {
    let stored = Set(module.globals.map(\.name))
    for function in module.order.compactMap({ module.functions[$0] })
    where function.name.hasSuffix(".setter") && function.type.hasPrefix("@convention(thin)")
      && !function.isPrivate && !function.isForeign && !function.isLibrary
    {
      let field = String(function.name.dropLast(7))
      guard !field.contains("."), !stored.contains(field),
        !module.protectedSetters.contains(function.name),
        !isPublicOnly || module.publicNames.contains(".\(function.name)")
      else { continue }
      candidateActions.append(
        SilAction(
          function: function, arguments: silParameters(function).map { .sampled($0.type) }))
    }
  }
  var other = SilOtherPaths()
  if let stateType, let stateName, abstract == nil {
    let known = predicates + candidateActions.map(\.function)
    let family =
      isInherited
      ? module.superclasses(stateName) + module.subclasses(stateName).dropFirst()
      // SIL names the properties of a generic type without its arguments.
      : [driver == nil ? stateType : stateName]
    other = findOtherPaths(
      own, in: module, stateType: stateType, stateName: stateName,
      excluding: Set(known.map(\.symbol)), isPublicOnly: isPublicOnly)
    let shown =
      known + other.actions.map(\.function) + other.makers + other.leftOut.map(\.function)
      + own.filter { function in family.contains { function.name.hasPrefix($0 + ".") } }
    var covered = Set(shown.map(\.symbol)).union(settableSetters.map(\.symbol))
    if isInherited {
      // No object of the state runs what every class under it overrides.
      covered.formUnion(
        module.functions.values.filter { function in
          module.classOf(function).map(family.contains) == true
            && module.receivers(of: function, under: stateName).isEmpty
        }.map(\.symbol))
    }
    if let driver {
      let called = Set(driver.calls.map(\.target))
      for function in module.functions.values {
        let copied = "specialized "
        let isCopy = function.name.hasPrefix(copied)
        let name = silPlainName(
          isCopy ? String(function.name.dropFirst(copied.count)) : function.name)
        if called.contains(name) || driver.leftOut.contains(where: { $0.hasPrefix(name + " ") }) {
          covered.insert(function.symbol)
        }
      }
    }
    for nominal in family.compactMap({ module.nominals[$0] }) {
      let hidden = findHiddenWriters(
        of: nominal, in: module, excluding: covered, isOffered: isOffered)
      // A writer of a generic class can be one of the same class with other types, so it's only named.
      if nominal.kind == .object, driver == nil {
        other.leftOut += hidden.leftOut
      } else {
        // What a call does to a value of its own can't overlap a call on another one.
        leftOut += hidden.leftOut.map { "\($0.function.name) \($0.reason)" }
      }
      let seen = Set(other.deinits.map(\.symbol))
      other.deinits += hidden.deinits.filter { function in
        !seen.contains(function.symbol) && !family.contains { function.name == $0 + ".deinit" }
      }
      covered.formUnion(hidden.leftOut.map(\.function.symbol))
    }
    if callsReaders {
      candidateReaders += other.readers.filter { !excluded.contains($0.function.symbol) }
      uncalledReaders += other.uncalledReaders
    }
  } else if stateType == nil, !isStateless {
    var readable = SilReadableObjects(module, isOffered: isOffered)
    addGlobals(to: &readable)
    other = findGlobalWriters(
      in: module, called: candidateActions.map(\.function),
      excluding: Set((predicates + candidateActions.map(\.function)).map(\.symbol)).union(
        leftOutSymbols),
      readable: readable, isOffered: isOffered)
  }
  for item in other.leftOut { try leaveOut(item.function, item.reason) }
  if candidateActions.isEmpty, other.actions.isEmpty, leftOut.isEmpty, !isStateless,
    subject == nil,
    !contracts.contains(where: \.isMethod)
  {
    if let abstract {
      throw SilError(description: "\(abstract.state) has no function that changes it")
    }
    if stateType == nil { throw SilError(description: "found no function that changes the state") }
    if !settable.isEmpty {
      throw SilError(
        description:
          "found no function that changes the state, and code outside can only set \(settable.joined(separator: ", "))"
      )
    }
  }

  var starts: [SilFunction] = []
  var makers: [SilFunction] = []
  var uncoveredStarts: [String] = []
  /// The object of a class that code outside can't make another one of.
  var shared: SilGlobal?
  var outside = other.outside + module.genericLimits + module.metatypeLimits(own)
  if let stateType, let stateName {
    let madeTypes = isInherited ? module.subclasses(stateName) : [stateType]
    starts = own.filter { function in
      let isInit =
        isObject && driver == nil
        ? madeTypes.contains { function.name.hasPrefix($0 + ".__allocating_init(") }
        : initializedType(function.name) == stateName
      return isInit
        && madeTypes.contains { [$0, "Optional<\($0)>"].contains(returnedType(function)) }
    }
    makers = other.makers
    let canCallInit = module.declarations.contains {
      $0.owner == stateName && !$0.isPrivate && $0.text.contains("init")
    }
    if starts.isEmpty, isObject, driver == nil {
      shared = module.globals.first {
        $0.isConstant && !$0.isPrivate && $0.type == stateType
          && $0.name == "static \(stateName).\(SilTranslator.identifier($0.name))"
      }
    }
    guard
      !starts.isEmpty || shared != nil || module.nominals[stateType]?.kind == .enumeration
        || (!makers.isEmpty && !canCallInit)
    else { throw SilMissingInit(type: stateType) }
    // Any code can write a case, so no init or function makes another value.
    if abstract == nil, let nominal = module.nominals[stateType], nominal.kind == .enumeration,
      nominal.cases.allSatisfy({ $0.payload == nil })
    {
      starts = []
      makers = []
    }
    let written = starts.filter { !isMemberwise($0) }
    guard abstract == nil || !written.isEmpty else { throw SilMissingInit(type: stateType) }
    if !written.isEmpty {
      uncoveredStarts = starts.filter(isMemberwise).map {
        "\(silMemberwiseNote)\($0.name)"
      }
      starts = written
    }
    uncoveredStarts += isInherited ? madeTypes.flatMap(module.inheritedInits) : []
  }
  func refusedCallback(_ function: SilFunction) -> String? {
    for (type, _) in silParameters(function) {
      guard let callback = module.callback(type), let refusal = callback.refusal else { continue }
      return "\(function.name) takes a closure of type \(callback.name), and \(refusal)"
    }
    return nil
  }
  /// Whether the check itself makes a closure, an object or a choice of types for the function. One
  /// that can stop the check would then cost more than it finds.
  func isChosenForCall(_ function: SilFunction) -> Bool {
    silGenericTypes(function.name) != nil || function.name.hasSuffix(".setter")
      || silParameters(function).dropLast(stateType == nil ? 0 : 1).contains { type, _ in
        type.contains(" -> ") || findObject(in: type, module.nominals) != nil
      }
  }
  var loopsInAnyOrder = false
  func untranslated(_ function: SilFunction) -> String? {
    if let reason = refusedCallback(function) { return reason }
    let probe = SilTranslator(
      module, allowsOrder: allowsOrder, isDeferring: isDeferring, probed: function.symbol)
    _ = probe.operatorName(function.symbol)
    do {
      try probe.translateReachable()
      loopsInAnyOrder = loopsInAnyOrder || probe.usesOrder
      return isChosenForCall(function) ? probe.unmodeled.first : nil
    } catch let error as SilError { return error.description } catch { return "\(error)" }
  }
  /// These calls are extra, so one that can't be translated must not stop the check.
  func reasonNotToCall(_ function: SilFunction, isReader: Bool = false) -> String? {
    if function.isAsync { return "\(function.name) is async" }
    if function.startsChildren { return "\(function.name) starts a task" }
    if let reason = refusedCallback(function) { return reason }
    let body = findReachable([function.symbol], in: module)
    do {
      try checkSilConcurrency(body)
      let probe = SilTranslator(
        module, allowsOrder: allowsOrder, isDeferring: isDeferring, probed: function.symbol)
      _ = probe.operatorName(function.symbol)
      for start in try findGlobalStarts(globalSymbols(body), in: module, probe) {
        _ = probe.operatorName(start.function.symbol)
      }
      try probe.translateReachable()
      if isChosenForCall(function), let reason = probe.unmodeled.first {
        return "\(function.name) uses \(reason)"
      }
      if !isReader { loopsInAnyOrder = loopsInAnyOrder || probe.usesOrder }
      return nil
    } catch let error as SilError {
      let reason = error.description
      return reason.hasPrefix(function.name) ? reason : "\(function.name) uses \(reason)"
    } catch { return "\(error)" }
  }
  var offeredHere = candidateActions.map(\.function) + other.actions.map(\.function)
  offeredHere += candidateReaders.map(\.function) + other.makers
  offeredHere += other.leftOut.map(\.function) + uncalledReaders.map(\.function)
  offeredHere += starts + tagged + contracts.map(\.target) + settableSetters
  offeredHere += callableFunctions(module).filter {
    proofOnly.contains(shortName($0)) || leftOutSymbols.contains($0.symbol)
  }
  let considered = Set((offeredHere.map(\.name) + calledByRules).map(silPlainName))
  var safeReaders: [SilAction] = []
  try candidateReaders.removeAll { reader in
    let function = reader.function
    if let reason = reasonNotToCall(function, isReader: true) {
      uncalledReaders.append((function, reason))
      return true
    }
    if try !throwRules.forbids(function) && !canCrash(function, in: module) {
      safeReaders.append(reader)
      return true
    }
    return false
  }
  let targeted = contracts.map(\.target)
  let checked =
    (candidateActions + other.actions.filter { module.canOverlap($0.function) }).map(\.function)
    + tagged + targeted + starts
  try checkSilConcurrency(findReachable(checked.map(\.symbol), in: module))
  try candidateActions.removeAll { action in
    guard let reason = untranslated(action.function) else { return false }
    if module.canOverlap(action.function) {
      throw SilError(description: reason)
    }
    leftOut.append(
      reason.hasPrefix(action.function.name) ? reason : "\(action.function.name) uses \(reason)")
    return true
  }
  for action in other.actions {
    if module.canOverlap(action.function), !action.isReturningState {
      if let reason = untranslated(action.function) { throw SilError(description: reason) }
      candidateActions.append(action)
    } else if let reason = reasonNotToCall(action.function) {
      guard !module.canOverlap(action.function) else { throw SilError(description: reason) }
      leftOut.append(reason)
    } else {
      candidateActions.append(action)
    }
  }
  for maker in makers {
    if let reason = reasonNotToCall(maker) {
      uncoveredStarts.append(reason)
    } else {
      starts.append(maker)
    }
  }
  let reachable = findReachable(
    (candidateActions.map(\.function) + predicates + targeted + starts).map(\.symbol), in: module)
  let opened = openedTypes(reachable)
  func countStrings(_ functions: [SilFunction]) -> Int {
    let literals = functions.filter { !$0.isLibrary }.flatMap(\.blocks).flatMap(\.instructions)
      .filter { $0.name == "string_literal" }.map(\.text)
    return Set(literals).subtracting(["utf8 \"\"", "utf8 \"a\""]).count + 2
  }
  let stringCount = countStrings(reachable)

  var symmetricCases: [String: String] = [:]
  var permutationSets: [String] = []
  var constantsForSymmetry: [String] = []
  for (index, type) in tags.symmetric.enumerated() {
    guard let nominal = module.nominals[type], nominal.kind == .enumeration,
      nominal.cases.count > 1, nominal.cases.allSatisfy({ $0.payload == nil })
    else {
      throw SilError(
        description: "@symmetric needs an enum with at least two cases and no payloads: \(type)")
    }
    let names = nominal.cases.enumerated().map { offset, member in
      let name = "SilSym\(index)Case\(offset)"
      symmetricCases["\(type).\(member.name)"] = name
      return name
    }
    constantsForSymmetry += names
    permutationSets.append("Permutations({\(names.joined(separator: ", "))})")
  }

  // Calls that overlap multiply the states by every order of their steps.
  let overlaps = candidateActions.contains { module.canOverlap($0.function) }
  var actions = candidateActions
  var unmade: Set<String> = []
  var translator = SilTranslator(module, allowsOrder: allowsOrder, isDeferring: isDeferring)
  var values = SilValues(
    module, translator, returned: [], opened: opened, imported: imported,
    strings: stringCount, rung: rung, reducesPlainValues: overlaps, readable: nil)
  var domains: [[SilDomain]] = []
  /// Whether a call can take an object, which only the heap and the state after it can show.
  let canTakeObjects =
    abstract == nil && !overlaps && !starts.contains(where: module.canOverlap)
    && !rules.contains { rule in
      switch tags.properties[shortName(rule)] {
      case .refines, .view: return true
      default: return comparesStates(rule) && memory.usesHeap(rule.symbol)
      }
    }
  var readableObjects: SilReadableObjects?
  if canTakeObjects {
    var found = SilReadableObjects(module) { function in
      !isPublicOnly || module.publicNames.contains(function.name)
    }
    if let stateType {
      found.add(stateType, "state", path: "")
    } else {
      addGlobals(to: &found)
    }
    readableObjects = found
  }
  while true {
    translator = SilTranslator(module, allowsOrder: allowsOrder, isDeferring: isDeferring)
    translator.symmetricCases = symmetricCases
    let returned =
      abstract == nil
      ? Set(
        actions.filter { !$0.isReturningState && $0.isPooled }.map { returnedType($0.function) }
      )
      .subtracting(unmade) : []
    values = SilValues(
      module, translator, returned: returned, opened: opened, imported: imported,
      strings: stringCount, rung: rung, reducesPlainValues: overlaps, readable: readableObjects)
    domains = []
    var kept: [SilAction] = []
    for action in actions {
      do {
        let types = action.parameters.map { canonicalType($0.type) }
        var sets = try types.map {
          // An index and a value multiply each other in every state.
          try values.parameter(
            $0, isBeforeCalls: false, takesObjects: true,
            isInSubscript: action.function.name.hasSuffix(".subscript.setter"))
        }
        for (index, type) in types.enumerated() where sets[index].maker != nil {
          sets[index].repeatArguments(types[..<index].indices.filter { types[$0] == type })
        }
        kept.append(action)
        domains.append(sets)
      } catch let error as SilError {
        try leaveOut(action.function, error.description)
      }
    }
    let didLeaveOut = kept.count < actions.count
    actions = kept
    if didLeaveOut { continue }
    var made: Set<String> = []
    var count = -1
    while count != made.count {
      count = made.count
      for (action, sets) in zip(actions, domains)
      where !action.isReturningState && action.isPooled
        && sets.allSatisfy({ $0.needs.isSubset(of: made) })
      {
        made.insert(returnedType(action.function))
      }
    }
    let empty = Set(values.pools.keys).subtracting(made).subtracting(values.objects)
    if empty.isEmpty { break }
    unmade.formUnion(empty)
  }
  if actions.isEmpty, !leftOut.isEmpty, subject == nil {
    throw SilError(
      description:
        "no function that changes the state can be called: \(leftOut.joined(separator: "; "))")
  }

  // Apart from the actions, so that a function that changes nothing adds no values or states.
  let readTranslator = SilTranslator(
    module, prefix: "Read", allowsOrder: allowsOrder && (subject != nil || loopsInAnyOrder),
    isDeferring: true)
  readTranslator.symmetricCases = symmetricCases
  let readBodies = findReachable(candidateReaders.map(\.function.symbol), in: module)
  let readValues = SilValues(
    module, readTranslator, returned: [], opened: openedTypes(readBodies), imported: imported,
    strings: countStrings(readBodies), rung: .all, reducesPlainValues: false,
    readable: SilReadableObjects(module) { _ in false }, prefix: "Read")
  let sampled = Set((laws + targeted + candidateReaders.map(\.function)).map(shortName))
  var unusedTags: Set<String> = []
  for name in Set(tags.fairness.keys).union(tags.bounds.keys).sorted()
  where subject == nil && !name.hasPrefix("init(")
    && (tags.fairness[name] != nil || !sampled.contains(name))
  {
    let count = actions.filter { shortName($0.function) == name }.count
    if count == 0, isPart {
      unusedTags.insert(name)
      continue
    }
    guard count == 1 else {
      throw SilError(
        description:
          "the tagged action \(name) must identify one translated action: \(leftOut.joined(separator: ", "))"
      )
    }
  }
  func bounded(
    _ name: String, _ parameters: [(index: Int, type: String)], _ sets: [SilDomain],
    from source: SilValues
  ) throws -> [SilDomain] {
    guard let bounds = tags.bounds[name] else { return sets }
    var sets = sets
    var matched: Set<Int> = []
    for (offset, parameter) in parameters.enumerated() {
      let type = parameter.type
      var selected: [SilBound] = []
      for (position, entry) in bounds.enumerated()
      where entry.index == nil || entry.index == parameter.index {
        let collection =
          type.hasPrefix("Array<") || type.hasPrefix("Set<") || type.hasPrefix("Dictionary<")
        guard
          entry.bound.matches(type)
            || (collection && silArguments(type).contains(where: entry.bound.matches))
        else { continue }
        matched.insert(position)
        if entry.index != nil { selected.removeAll { $0.kind == entry.bound.kind } }
        if !selected.contains(where: { $0.kind == entry.bound.kind }) {
          selected.append(entry.bound)
        }
      }
      if !selected.isEmpty { sets[offset] = try source.bounded(type, selected) }
    }
    guard matched.count == bounds.count else {
      throw SilError(
        description: "a bound on \(name) does not match any parameter of the required type")
    }
    return sets
  }
  for (index, action) in actions.enumerated() {
    domains[index] = try bounded(
      shortName(action.function), action.parameters, domains[index], from: values)
  }
  func makeView(_ globals: [SilView.Global]) -> SilView {
    SilView(
      nominals: module.nominals, state: stateType, globals: globals,
      symmetricCases: Dictionary(
        symmetricCases.map { path, constant in
          let name = String(path.split(separator: ".").last ?? "")
          return (constant, (String(path.dropLast(name.count + 1)), name))
        }
      ) { first, _ in first },
      rawValues: tags.rawValues, isScheduled: overlaps, textMode: module.textMode)
  }
  let ownFields = Set(
    module.globals.filter { isSilVariable($0) && !$0.isMark }.map { names.globalField($0.symbol) })
  let recorder = makeView(
    globalFields.filter { ownFields.contains($0.0) }.map {
      SilView.Global(
        name: silWritten($0.0), field: $0.0, type: String($0.1.drop { $0 == "$" }))
    })
  let recorded = try (trace ?? []).enumerated().map {
    try SilRecordedStep($1, $0, variables: recorder.variables)
  }
  // The arguments that the program recorded can be ones that a search would not try.
  for (name, steps) in Dictionary(
    grouping: recorded.enumerated().filter { $0.element.arguments?.isEmpty == false },
    by: { $0.element.name ?? "" }
  ).sorted(by: { $0.key < $1.key }) {
    let targets = actions.indices.filter { index in
      shortName(actions[index].function) == name && domains[index].allSatisfy { $0.maker == nil }
    }
    for index in targets {
      let types = actions[index].parameters.map(\.type)
      do {
        let values: [[String?]] = try steps.filter { $0.element.arguments?.count == types.count }
          .map { step in
            try zip(step.element.arguments ?? [], types).enumerated().map { position, pair in
              if case .null = pair.0, module.callback(pair.1) != nil { return nil }
              return try recorder.encode(
                pair.0, pair.1, "Argument \(position + 1) of step \(step.offset) of the trace")
            }
          }
        for position in types.indices {
          let given = Set(values.compactMap { $0[position] }).sorted()
          if !given.isEmpty { domains[index][position].include(given) }
        }
      } catch let error as SilWrongValue {
        guard targets.count > 1 else { throw TlaTraceError(error.reason) }
      }
    }
  }
  /// The values to try for the parameters of a function that is not an action.
  func sample(_ function: SilFunction, _ types: [String]) throws -> [SilDomain] {
    do {
      return try bounded(
        shortName(function), types.enumerated().map { ($0, $1) },
        types.map { try values.parameter($0, isBeforeCalls: true) }, from: values)
    } catch let error as SilError {
      throw SilError(description: "\(function.name) \(error.description)")
    }
  }
  var readers: [(action: SilAction, sets: [SilDomain])] = []
  for reader in candidateReaders {
    do {
      let sets = try reader.parameters.map {
        try readValues.parameter($0.type, isBeforeCalls: true, takesObjects: true)
      }
      readers.append((reader, sets))
    } catch let error as SilError {
      uncalledReaders.append((reader.function, error.description))
    }
  }
  for index in readers.indices {
    let action = readers[index].action
    readers[index].sets = try bounded(
      silInitKey(action.function.name) ?? shortName(action.function), action.parameters,
      readers[index].sets, from: readValues)
  }
  let trials = try laws.map { law -> SilTrial in
    let names = valueNames(try declaredParameters(law, in: module))
    let sets = try sample(law, silParameters(law).map(\.type))
    guard names.count == sets.count else {
      throw SilError(description: "the parameters of \(law.name) are not translated yet")
    }
    return SilTrial(rule: law, names: names, sets: sets)
  }
  // The values of a plain type come from its inits, and other functions can make more.
  var trialTypes: Set<String> = []
  for trial in trials {
    for (type, domain) in zip(silParameters(trial.rule).map(\.type), trial.sets)
    where !domain.isComplete && module.nominals[type] != nil && trialTypes.insert(type).inserted {
      let makers = findMakers(own, of: type, in: module)
      if !makers.isEmpty {
        outside.append("values of \(type) that these make: \(makers.joined(separator: ", "))")
      }
    }
  }
  let contractSets = try contracts.map { contract -> [SilDomain] in
    let target = contract.target
    let name = shortName(contract.rule)
    if target.isAsync {
      throw SilError(description: "the contract \(name) with async calls is not translated yet")
    }
    if contract.isMethod, isObject {
      throw SilError(
        description:
          "the contract \(name) is for \(target.name), and the state before and after a method of a class is the same object"
      )
    }
    if contract.isMethod, silParameters(target).last?.type != stateType {
      throw SilError(
        description:
          "the contract \(name) is for \(target.name), which is not a method of the struct or enum that the rules take"
      )
    }
    if !contract.isMethod, stateType != nil,
      readsState([target.symbol])
    {
      throw SilError(
        description:
          "the contract \(name) is for \(target.name), which uses global variables, but the rules take a \(stateType ?? "")"
      )
    }
    let types = silParameters(contract.target)
    let count = contract.isMethod ? types.count - 1 : types.count
    if let index = actions.firstIndex(where: {
      $0.function.symbol == contract.target.symbol && $0.parameters.count == count
    }) {
      guard domains[index].allSatisfy({ $0.maker == nil }) else {
        throw SilError(
          description:
            "\(contract.target.name) has a contract and takes objects, which is not translated yet")
      }
      return domains[index]
    }
    let isAction =
      contract.isMethod ? types.last?.isInout == true : !isStateless && stateType == nil
    if isAction {
      let reasons = leftOut.filter { $0.hasPrefix(contract.target.name) }.joined(separator: "; ")
      throw SilError(
        description: "\(contract.target.name) has a contract and can't be called: \(reasons)")
    }
    return try sample(
      contract.target, (contract.isMethod ? types.dropLast() : types[...]).map(\.type))
  }
  func startParameters(_ start: SilFunction) -> [(type: String, isInout: Bool)] {
    silParameters(start).filter { !isSilMetatype($0.type) }
  }
  var startDomains: [[SilDomain]] = []
  var usedStarts: [SilFunction] = []
  for start in starts {
    if isGeneric(start) {
      uncoveredStarts.append("\(start.name) is generic")
      continue
    }
    if let reason = untranslated(start) {
      uncoveredStarts.append(
        reason.hasPrefix(start.name) ? reason : "\(start.name) uses \(reason)")
      continue
    }
    var partial: [String] = []
    do {
      let sets =
        try startParameters(start).map { parameter in
          do {
            return try values.parameter(parameter.type, isBeforeCalls: true, takesObjects: true)
          } catch let error
            as SilError
          {
            guard let empty = values.emptyParameter(parameter.type) else { throw error }
            partial.append("\(start.name) with a value that isn't empty: it \(error.description)")
            return empty
          }
        }
      let types = startParameters(start).enumerated().map { ($0, $1.type) }
      startDomains.append(
        try bounded(silInitKey(start.name) ?? start.name, types, sets, from: values))
      usedStarts.append(start)
      outside += partial
    } catch let error as SilError {
      uncoveredStarts.append("\(start.name) \(error.description)")
    }
  }
  for name in tags.bounds.keys.sorted() where subject == nil && name.hasPrefix("init(") {
    if readers.contains(where: { silInitKey($0.action.function.name) == name }) { continue }
    let count = usedStarts.filter { silInitKey($0.name) == name }.count
    if count == 0, isPart {
      unusedTags.insert(name)
      continue
    }
    guard count == 1 else {
      throw SilError(
        description: "the tagged \(name) must be one init of the type that the rules take")
    }
  }
  var enumStart: SilDomain?
  if let stateType, module.nominals[stateType]?.kind == .enumeration,
    abstract == nil || starts.isEmpty
  {
    do { enumStart = try values.parameter(stateType, isBeforeCalls: true) } catch let error
      as SilError where !usedStarts.isEmpty
    {
      outside.append("a case of \(stateType) written by code outside: it \(error)")
    }
  }
  if enumStart == nil, !starts.isEmpty, usedStarts.isEmpty {
    throw SilError(
      description: "no init of the state can be called: \(uncoveredStarts.joined(separator: "; "))")
  }

  if let abstract {
    var calls: [(SilFunction, [String], [SilDomain])] = []
    for (action, sets) in zip(actions, domains) {
      calls.append((action.function, action.parameters.map(\.type), sets))
    }
    for (start, sets) in zip(usedStarts, startDomains) {
      calls.append((start, startParameters(start).map(\.type), sets))
    }
    let missing = leftOut + uncoveredStarts.filter { !$0.hasPrefix(silMemberwiseNote) }
    try checkAbstract(abstract.state, calls: calls, leftOut: missing)
  }

  let missed =
    leftOut
    + uncalledReaders.map {
      $0.reason.hasPrefix($0.function.name) ? $0.reason : "\($0.function.name) \($0.reason)"
    }
  // As in tla-ts, a file whose functions are all left out isn't a pass.
  if subject != nil, actions.isEmpty, readers.isEmpty, safeReaders.isEmpty,
    let reason = missed.first
  {
    let others = missed.count > 1 ? ", and \(missed.count - 1) more" : ""
    throw SilError(description: "no function can be called: \(reason)\(others)")
  }

  let called = actions.map(\.function) + predicates + targeted + usedStarts + values.makers
  let read = readers.map(\.action.function) + readValues.makers
  let globals = try findGlobalStarts(
    stateType == nil && !isStateless
      ? nil
      : globalSymbols(findReachable((called + read).map(\.symbol), in: module))
        .union(values.constants).union(readValues.constants)
        .union(shared.map { [$0.symbol] } ?? []),
    in: module, translator)
  let hasGlobals =
    !isStateless
    && (stateType == nil || shared != nil
      || !globalSymbols(findReachable(called.map(\.symbol), in: module)).union(values.constants)
        .isEmpty
      || called.contains { translator.usesGlobals($0.symbol) })
  let hasHeap =
    !isStateless && (called + globals.map(\.function)).contains { translator.usesHeap($0.symbol) }
  let globalTypes = globals.map { start in
    module.globals.first { translator.globalField($0.symbol) == start.field }?.type ?? ""
  }
  /// The mark of each variable that its first use fills.
  let markFields = Dictionary(
    uniqueKeysWithValues: module.globals.compactMap { global in
      global.mark.map { (translator.globalField(global.symbol), translator.globalField($0)) }
    })
  let lazyFields = globals.map(\.field).filter {
    markFields[$0] != nil || markFields.values.contains($0)
  }
  let holdsObjects = (globalTypes + (stateType.map { [$0] } ?? [])).contains {
    module.nominals.canHoldObjects(String($0.drop { $0 == "$" }))
  }
  // Objects that nothing in the state leads to can't be seen by a later call.
  let keepsObjects = !values.pools.isEmpty || holdsObjects
  translator.rules = Set(tagged.map(\.symbol))
  for name in tags.loopInvariants.map(\.function) {
    let function = try findNamedFunction(name, in: module)
    if translator.loopTests[function.symbol] != nil { continue }
    let stated = try tags.loopInvariants.filter {
      try findNamedFunction($0.function, in: module) === function
    }
    translator.loopTests[function.symbol] = try matchLoops(
      function, stated.map { try findCondition($0.name, in: module) })
  }
  for function in called { _ = translator.operatorName(function.symbol) }
  try translator.translateReachable()
  for function in read { _ = readTranslator.operatorName(function.symbol) }
  readTranslator.loopTests = translator.loopTests
  try readTranslator.translateReachable()

  // A task that a call starts goes on after it, so its steps are scheduled as well.
  let hasChildren = translator.scheduler.hasChildren
  let isScheduled = translator.scheduler.hasSuspensions || hasChildren
  if isScheduled, stateType != nil, !isObject {
    throw SilError(description: "await with a value type as state is not translated yet")
  }
  if let abstract {
    guard !isScheduled, !hasHeap else {
      throw SilError(
        description: "\(abstract.state) uses classes or async calls, which are not translated yet")
    }
    if usesVariables(findReachable(called.map(\.symbol), in: module)) {
      throw SilError(description: "\(abstract.state) uses a global variable besides its own state")
    }
  }
  let pools = values.pools.sorted { $0.value < $1.value }
  var variables =
    (stateType == nil ? [] : ["state"]) + (hasGlobals ? ["G"] : []) + (hasHeap ? ["H"] : [])
    + pools.map(\.value) + (isScheduled ? ["SilStarted", "SilTasks"] : [])
    + (hasChildren ? ["SilChildren"] : [])
  if hasTried { variables.append(silTried) }
  let usesOrder = translator.usesOrder || readTranslator.usesOrder
  if usesOrder { variables.append(silOrderVariable) }
  let isOrderChecked = isScheduled && tags.linearizable != nil
  let before = previousValues.values.joined().map { value in
    value.dropFirst(2).prefix { $0 != "." && $0 != "[" }
  }
  for field in lazyFields {
    if before.contains(where: { $0 == field }) {
      throw SilError(
        description:
          "before.\(field) is not translated yet, because its first value depends on when Swift computes it"
      )
    }
  }
  if let shared, shared.mark != nil {
    throw SilError(
      description:
        "the rules start from \(shared.name), whose first value depends on when Swift computes it, which is not translated yet"
    )
  }
  if isOrderChecked {
    if let name = lazyFields.first {
      throw SilError(
        description:
          "@linearizable together with \(name), whose first value depends on when Swift computes it, is not translated yet"
      )
    }
    guard apart.isEmpty else {
      throw SilError(
        description: "@linearizable together with rules about plain values is not translated yet")
    }
    for function in actions.map(\.function) {
      let results = resultTypes(function)
      guard !results.contains(where: { $0.hasPrefix("@out ") }),
        !results.contains(where: { module.nominals.canHoldObjects(removeAttributes($0).type) })
      else {
        throw SilError(description: "@linearizable can't compare the results of \(function.name)")
      }
    }
    variables.append("SilCalls")
  }
  let mainTranslator = translator
  func call(
    _ function: SilFunction, _ arguments: [String], globals: String = "G", heap: String = "H",
    children: String = "SilChildren", with translator: SilTranslator? = nil
  ) throws -> String {
    let translator = translator ?? mainTranslator
    var values = translator.operatorArguments(
      function.symbol, try resultAddresses(function, translator) + arguments)
    if translator.usesTasks(function.symbol) { values.append(children) }
    if translator.usesGlobals(function.symbol) { values.append(globals) }
    if translator.usesHeap(function.symbol) { values.append(heap) }
    let name = translator.operatorName(function.symbol)
    return values.isEmpty ? name : "\(name)(\(values.joined(separator: ", ")))"
  }

  var body: [String] = []
  var modules = [silLibraryModuleName: getSilLibrary(module.textMode)]
  var abstractConstants: [String] = []
  var refinementNotes: [String] = []
  var firstGlobals =
    globals.isEmpty
    ? "<<>>"
    : "["
      + zip(globals, globalTypes).map { global, type in
        "\(global.field) |-> \(isSilMutex(type) ? translator.initialValue(type) : "0")"
      }.joined(separator: ", ") + "]"
  var firstHeap = "<<>>"
  var firstValues = ""
  var choices: [String] = []
  var bindings: [String] = []
  func initialDomain(_ type: String, depth: Int = 0) throws -> String {
    guard depth < 32 else {
      throw SilError(description: "initial value of \(type) is too deeply nested")
    }
    if type == "Bool" { return "BOOLEAN" }
    if type.hasPrefix("("), type.hasSuffix(")") {
      let sets = try tupleTypes(String(type.dropFirst().dropLast())).map {
        try initialDomain($0, depth: depth + 1)
      }
      return "(" + sets.joined(separator: " \\X ") + ")"
    }
    if let nominal = module.nominals[type] {
      if nominal.kind == .enumeration, nominal.cases.allSatisfy({ $0.payload == nil }) {
        return try values.parameter(type, isBeforeCalls: true).all
      }
      if nominal.kind == .structure {
        let fields = try nominal.fields.map {
          "\($0.name): \(try initialDomain($0.type, depth: depth+1))"
        }
        return "[" + fields.joined(separator: ", ") + "]"
      }
    }
    throw SilError(description: "an initial value is required for \(type)")
  }
  for (index, start) in globals.enumerated() {
    if let type = tags.initial[start.field] {
      let name = "silInitial\(index)"
      choices.append(name)
      bindings.append("\(name) \\in \(try initialDomain(type))")
      firstValues += "LET g\(index) == [\(firstGlobals) EXCEPT !.\(start.field) = \(name)] IN\n  "
      firstGlobals = "g\(index)"
      continue
    }
    let isOnce = !start.function.symbol.hasPrefix("@init ")
    let made = try call(
      start.function, isOnce ? ["0"] : [], globals: firstGlobals, heap: firstHeap)
    firstValues += "LET s\(index) == \(made) IN\n  "
    if isOnce {
      firstGlobals = "s\(index).g"
      if translator.usesHeap(start.function.symbol) { firstHeap = "s\(index).h" }
    } else {
      firstValues +=
        "LET g\(index) == [\(firstGlobals) EXCEPT !.\(start.field) = s\(index).r] IN\n  "
      firstGlobals = "g\(index)"
    }
  }
  guard choices.count == tags.initial.count else {
    throw SilError(description: "could not identify the uninitialized globals")
  }
  let firstCall = choices.isEmpty ? "SilFirst" : "SilFirst(" + choices.joined(separator: ", ") + ")"
  let first =
    globals.isEmpty
    ? "" : "\(firstCall) ==\n  \(firstValues)[g |-> \(firstGlobals), h |-> \(firstHeap)]\n\n"
  if !globals.isEmpty { (firstGlobals, firstHeap) = ("\(firstCall).g", "\(firstCall).h") }
  var searched: [SilSearchedCall] = []
  var initial: [String] = []
  var refused: [String] = []
  var limited: [String] = []
  /// Chooses the values of a call, and notes what they leave out.
  func choose(_ name: String, _ sets: [SilDomain], _ limit: Int? = nil) -> SilSampleChoice {
    let choice =
      abstract == nil
      ? limit.map { chooseSamples(sets, limit: $0) } ?? chooseSamples(sets)
      : chooseSamples(sets, limit: .max)
    if !choice.limits.isEmpty {
      let limits = choice.limits.enumerated().filter { choice.limits.firstIndex(of: $1) == $0 }
      let line =
        "other values of \(name), tried with \(limits.map(\.element).joined(separator: "; "))"
      if !limited.contains(line) { limited.append(line) }
    }
    return choice
  }
  let noObjects = pools.filter { values.objects.contains($0.key) }.map { " /\\ \($0.value) = {}" }
    .joined()
  for (start, sets) in zip(usedStarts, startDomains) {
    let names = sets.indices.map { "p\($0 + 1)" }
    let prefix = choose(start.name, sets).quantify("\\E", names)
    let metatype = silParameters(start).map(\.type).filter(isSilMetatype).prefix(1).map(
      module.metatypeValue)
    let ready = SilPreparedCall(
      names, sets, globals: hasGlobals ? firstGlobals : "0", heap: firstHeap, indent: " ")
    let made = try call(
      start, ready.arguments + metatype, globals: ready.globals, heap: ready.heap)
    let value = returnedValue(start, "made")
    let isOptional = returnedType(start) != stateType && returnedType(start).hasPrefix("Optional<")
    let isMade = "made.k = \"ret\"" + (isOptional ? " /\\ \(value).t = \"some\"" : "")
    var updates = [isMade, "state = \(value)\(isOptional ? ".v" : "")"]
    if hasGlobals {
      updates.append("G = \(translator.usesGlobals(start.symbol) ? "made.g" : ready.globals)")
    }
    if hasHeap {
      updates.append(
        "H = \(keepsObjects && translator.usesHeap(start.symbol) ? "made.h" : keepsObjects ? ready.heap : firstHeap)"
      )
    }
    updates += pools.filter { values.objects.contains($0.key) }.map {
      "\($0.value) = \(ready.pool("{}", $0.key))"
    }
    initial.append(
      "(\(prefix)\(ready.text)LET made == \(made) IN \(updates.joined(separator: " /\\ ")))"
    )
    searched.append(
      SilSearchedCall(
        shown: describeCall(
          SilAction(
            function: start,
            arguments: silParameters(start).map {
              isSilMetatype($0.type)
                ? .fixed(module.metatypeValue($0.type)) : .sampled($0.type)
            })), lead: "(", choice: "\(prefix)\(ready.text)LET made == ", call: made, names: names))
    refused.append(
      "~\(prefix)\(ready.text)LET made == \(made) IN \(isMade)")
    if abstract == nil, throwRules.forbids(start) {
      initial.append(
        "(\(prefix)\(ready.text)LET made == \(made) IN \(throwRules.condition(start, "made")) /\\ FALSE)"
      )
    }
  }
  let canAllFail =
    translator.skipsMemoryPressure
    || usedStarts.allSatisfy {
      translator.isGuarded($0.symbol) || $0.type.contains("@error")
        || returnedType($0) != stateType
    }
  if let enumStart {
    initial.append(
      "(state \\in \(enumStart.all)" + (hasGlobals ? " /\\ G = \(firstGlobals)" : "")
        + (hasHeap ? " /\\ H = \(firstHeap)" : "") + noObjects + ")")
  }
  if let shared, usedStarts.isEmpty {
    initial.append(
      "(state = \(firstGlobals).\(translator.globalField(shared.symbol)) /\\ G = \(firstGlobals) /\\ H = \(firstHeap)\(noObjects))"
    )
  }
  if let stateType, canAllFail, enumStart == nil, shared == nil {
    let unmade =
      translator.skipsMemoryPressure
      ? " without a handler for memory pressure, which it can't model" : ""
    initial.append(
      "(\(refused.map { "(\($0))" }.joined(separator: " /\\ ")) /\\ Assert(FALSE, \"tla-swift can't check this: no value it tries makes a \(stateType)\(unmade)\"))"
    )
  }
  if isStateless { initial.append("TRUE") }
  if stateType == nil, !isStateless {
    let prefix = bindings.isEmpty ? "" : "\\E " + bindings.joined(separator: ", ") + " : "
    initial.append(
      prefix + "G = \(firstGlobals)" + (hasHeap ? " /\\ H = \(firstHeap)" : "") + noObjects)
  }
  let scheduled = (hasGlobals ? "G" : "0") + ", " + (hasHeap ? "H" : "0")
  let hasLiveness = tags.properties.values.contains(where: \.isTemporal)
  var schedule = SilSchedule(
    hasChildren: hasChildren, slots: slots,
    starts: hasLiveness || trace != nil ? nil : asyncStarts,
    memory: scheduled,
    isOrderChecked: isOrderChecked)
  if isScheduled { body.append(translator.scheduler.definitions) }

  if isDeadlockChecked, isScheduled {
    throw SilError(description: "-checkDeadlock with async calls is not translated yet")
  }
  var fairness: [String] = []
  let tuple = "<<\(variables.joined(separator: ", "))>>"
  var steps: [String] = []
  var usedNames = Set(tagged.map(shortName))
  var shownActions: [String: SilView.Action] = [:]
  var frameActions: [(action: SilView.Action, choice: SilSampleChoice)] = []
  /// What is true in the state after a call.
  func updates(
    _ function: SilFunction, _ change: SilAction.Change, globals: String = "G", heap: String = "H"
  ) throws -> [String] {
    let isTask = isScheduled && function.isAsync
    var updates = isTask ? [] : [#"done.k \in {"ret", "throw"}"#]
    switch change {
    case .none where stateType == nil: break
    case .none: updates.append("state' = state")
    case .parameter(let index):
      let entry = function.blocks.first?.parameters ?? []
      let place = entry.count - silParameters(function).count + index
      guard entry.indices.contains(place) else {
        throw SilError(description: "\(function.name) has parameters that are not translated yet")
      }
      updates.append("state' = done.c\(entry[place].id)")
    case .result where isTask:
      throw SilError(
        description:
          "\(function.name) returns the state after an await, which is not translated yet")
    case .result:
      let value = returnedValue(function, "done")
      let result = returnedType(function)
      let isOptional = result != stateType && result.hasPrefix("Optional<")
      let isMade = "done.k = \"ret\"" + (isOptional ? " /\\ \(value).t = \"some\"" : "")
      updates.append("state' = IF \(isMade) THEN \(value)\(isOptional ? ".v" : "") ELSE state")
    }
    if isTask {
      if hasGlobals { updates.append("G' = next.g") }
      if hasHeap { updates.append("H' = next.h") }
    } else if isScheduled {
      if hasGlobals { updates.append(#"G' = IF "g" \in DOMAIN done THEN done.g ELSE G"#) }
      if hasHeap { updates.append(#"H' = IF "h" \in DOMAIN done THEN done.h ELSE H"#) }
    } else {
      if hasGlobals {
        updates.append(translator.usesGlobals(function.symbol) ? "G' = done.g" : "G' = \(globals)")
      }
      if hasHeap {
        updates.append(
          keepsObjects && translator.usesHeap(function.symbol) ? "H' = done.h" : "H' = \(heap)")
      }
    }
    if usesOrder { updates.append("\(silOrderVariable)' \\in \(silOrders)") }
    return updates
  }
  for (action, sets) in zip(actions, domains) {
    let names = sets.indices.map { "p\($0 + 1)" }
    let function = action.function
    let base: String
    if function.name.hasSuffix(".setter") {
      base = "set_" + SilTranslator.identifier(String(function.name.dropLast(7)))
    } else if function.name.hasSuffix(".getter") {
      base = SilTranslator.identifier(String(function.name.dropLast(7)))
    } else if function.name.hasSuffix(silAddressorEnd) {
      base = SilTranslator.identifier(String(function.name.dropLast(silAddressorEnd.count)))
    } else {
      let holder = action.holder.map { $0.replacingOccurrences(of: ".", with: "_") + "_" } ?? ""
      let owner = action.isOverride(in: module) ? classPrefix(function) : ""
      let types = silGenericTypes(function.name).map { types in
        "_" + types.filter { $0.isLetter || $0.isNumber || $0 == "_" }
      }
      base = "\(holder)\(owner)\(shortName(function))\(types ?? "")"
    }
    var name = base
    var copy = 1
    while !usedNames.insert(name).inserted {
      copy += 1
      name = "\(base)_\(copy)"
    }
    let arguments = names.isEmpty ? "" : "(\(names.joined(separator: ", ")))"
    let head = name + arguments
    let isTask = isScheduled && function.isAsync
    let ready = SilPreparedCall(
      names, sets, globals: hasGlobals ? "G" : "0", heap: "H", indent: "\n  ")
    var updates = try updates(
      function, action.change, globals: ready.globals, heap: ready.heap)
    for (type, pool) in pools {
      let known = ready.pool(pool, type)
      updates.append(
        returnedType(function) == type && !action.isReturningState && action.isPooled
          ? "\(pool)' = IF done.k = \"ret\" THEN \(known) \\cup {\(returnedValue(function, "done"))} ELSE \(known)"
          : "\(pool)' = \(known)")
    }
    if !isTask, abstract == nil, throwRules.forbids(function) {
      updates.insert(throwRules.condition(function, "done"), at: 0)
    }
    if !apart.isEmpty { updates.append("\(silTried)' = <<>>") }
    if isDeadlockChecked { updates.append("\(tuple)' # \(tuple)") }
    let kind = hasLiveness ? tags.fairness[shortName(function)] : nil
    // Each combination of arguments gets a fairness condition of its own.
    let choice = choose(action.label, sets, kind == nil ? nil : silFairLimit)
    let prefix = choice.quantify("\\E", names)
    func isolate(_ given: [String]) throws -> String {
      isScheduled
        ? try translator.place(of: function, resultAddresses(function, translator) + given) : ""
    }
    let plain =
      action.isOverride(in: module)
      ? name.replacingOccurrences(of: classPrefix(function), with: "") : name
    // A name that two classes have needs the one of the class too.
    let owner = (module.classOf(function) ?? "") + "."
    let label =
      action.isOverride(in: module)
      ? name.replacingOccurrences(of: classPrefix(function), with: owner) : name
    let shown = SilView.Action(
      label: label, name: plain, parameters: action.parameters.map(\.type),
      names: silParameterNames(function, in: module), result: returnedType(function))
    shownActions[name] = shown
    if isTask {
      for slot in 1...slots {
        for (key, label) in schedule.labels(name, slot) {
          shownActions[key] = SilView.Action(
            label: label, name: name, parameters: shown.parameters, names: shown.names,
            result: shown.result)
        }
      }
    }
    frameActions.append((shown, choice))
    let place = try isolate(action.values(names))
    let invocation = try call(
      function, action.values(ready.arguments), globals: ready.globals, heap: ready.heap,
      children: "SilActive(SilChildren, 0, FALSE, \(place), 0)")
    if isScheduled {
      guard pools.isEmpty else {
        throw SilError(
          description: "sampling results from asynchronous calls is not translated yet")
      }
      let recorded = action.values(names.indices.map { "silCall[3][\($0 + 1)]" }).map {
        $0.replacingOccurrences(of: "H[", with: "silH[")
          .replacingOccurrences(of: "G.", with: "silG.")
      }
      let alone = try call(
        function, recorded, globals: "silG", heap: "silH",
        children: "SilActive(SilNoChildren, 0, FALSE, \(try isolate(recorded)), 0)")
      if isTask {
        if throwRules.forbids(function) {
          updates.insert(throwRules.condition(function, "next", error: "next.reply"), at: 0)
        }
        schedule.addTask(
          name, action, names: names, arguments: arguments, quantify: prefix,
          condition: action.condition,
          call: invocation, executor: place,
          alone: alone, updates: updates)
      } else {
        schedule.addCall(
          name, action, names: names, arguments: arguments, quantify: prefix,
          condition: action.condition,
          call: invocation, alone: alone,
          updates: updates)
      }
    } else {
      let condition = action.condition.map { "\($0) /\\\n  " } ?? ""
      body.append(
        "\(head) ==\n  \(condition)\(ready.text)LET done == \(invocation) IN\n  /\\ "
          + updates.joined(separator: "\n  /\\ "))
      steps.append(prefix + head)
      searched.append(
        SilSearchedCall(
          shown: describeCall(action), lead: "\(head) ==\n  ",
          choice: "\(condition)\(ready.text)LET done == ", call: invocation, names: names,
          step: prefix + head))
    }
    if let kind {
      guard sets.allSatisfy({ $0.needs.isEmpty && $0.maker == nil }) else {
        throw SilError(description: "fairness needs fixed parameter domains for \(function.name)")
      }
      let start = isTask ? schedule.starts(name, arguments) : head
      fairness.append(
        "(\(choice.quantify("\\A", names))\(kind)_SilVars(\(start)))")
    }
  }
  if hasChildren {
    var updates = isObject ? ["state' = state"] : []
    if !apart.isEmpty { updates.append("\(silTried)' = <<>>") }
    if hasGlobals { updates.append("G' = next.g") }
    if hasHeap { updates.append("H' = next.h") }
    schedule.addChildren(
      updates: updates,
      unchanged: (isObject ? ["state"] : []) + (hasGlobals ? ["G"] : []) + (hasHeap ? ["H"] : [])
        + (apart.isEmpty ? [] : [silTried]))
  }
  var starting =
    ["(\(initial.joined(separator: " \\/ ")))"]
    + pools.filter { !values.objects.contains($0.key) }.map { "\($0.value) = {}" }
  if usesOrder { starting.insert("\(silOrderVariable) \\in \(silOrders)", at: 0) }
  if hasTried { starting.append("\(silTried) = <<>>") }
  if isScheduled { starting += ["SilStarted = 0", "SilTasks = \(schedule.initialTasks)"] }
  if hasChildren { starting.append("SilChildren = SilNoChildren") }
  if isOrderChecked {
    starting.append(
      "SilCalls = [running |-> {}, returned |-> {}, orders |-> {SilNoOrder(\(scheduled))}]")
  }
  body.append("Init ==\n  " + starting.joined(separator: " /\\ "))
  func makeRoots(_ globalValue: String) -> [(type: String, value: String)] {
    zip(globals, globalTypes).map { global, type in
      let (type, value) = (String(type.drop { $0 == "$" }), "\(globalValue).\(global.field)")
      guard let mark = markFields[global.field] else { return (type: type, value: value) }
      let isDone = "\(globalValue).\(mark) = \(SilMark.done)"
      return (
        type: "Optional<\(type)>",
        value: "[t |-> IF \(isDone) THEN \"some\" ELSE \"none\", v |-> \(value)]"
      )
    } + (stateType.map { [(type: $0, value: "state")] } ?? [])
  }
  var leakReason: String?
  var leakDefinitions: String?
  if translator.scheduler.hasContinuations {
    do {
      let leaks = SilLeaks(module: module, roots: makeRoots("G"))
      guard usedNames.insert(silLeakRule).inserted else {
        throw SilError(description: "\(silLeakRule) is the name of a rule of tla-swift")
      }
      leakDefinitions = try leaks.definitions(tasks: schedule.names)
    } catch let error as SilError { leakReason = error.description }
  }
  if isOrderChecked {
    let order = SilOrder(
      module: module,
      roots: makeRoots("silG"),
      hasGlobals: hasGlobals, hasHeap: hasHeap)
    body.append(try order.definitions())
    body.append(
      silOrderSteps(starts: schedule.alone, tasks: schedule.names, hasChildren: hasChildren))
    guard usedNames.insert(silOrderRule).inserted else {
      throw SilError(description: "\(silOrderRule) is the name of the rule of @linearizable")
    }
    body.append("\(silOrderRule) == SilCalls.orders # {}")
  }
  let shownGlobals = zip(globals, globalTypes).compactMap { start, type -> SilView.Global? in
    let global = module.globals.first { translator.globalField($0.symbol) == start.field }
    if global?.isMark == true { return nil }
    return SilView.Global(
      name: silWritten(global?.name ?? start.field), field: start.field,
      type: String(type.drop { $0 == "$" }), mark: global?.mark.map(translator.globalField))
  }
  /// For each recorded call of a function with contracts, what has to hold.
  var recordedCalls: [Int: SilRecordedCall] = [:]
  var silentContracts: [(definition: String, config: String)] = []
  var contractNames: [[String]] = []
  for (contract, sets) in zip(contracts, contractSets) {
    let (rule, target) = (contract.rule, contract.target)
    let name = shortName(rule)
    if isScheduled {
      throw SilError(description: "the contract \(name) with async calls is not translated yet")
    }
    let types = silParameters(target)
    if holdsObjects, translator.usesHeap(rule.symbol) {
      throw SilError(
        description:
          "the contract \(name) reads objects of a class, and the state before a call keeps only values"
      )
    }
    var declared = try declaredParameters(rule, in: module)
    let previous =
      contract.isMethod ? nil : try previousState(declared.last, globalFields, in: module)
    if previous != nil { declared.removeLast() }
    let arguments = (contract.isMethod ? types.dropLast() : types[...]).map(\.type)
    let outcome = outcomeTypes(target)
    let state = stateType.map { [$0, $0] } ?? []
    let form = try SilContractForm(
      rule, of: target, arguments: arguments, outcome: outcome,
      states: contract.isMethod ? state : previous?.types ?? [])
    guard
      form.takesOutcome || form.takesStates
        || readsState([rule.symbol])
    else {
      throw SilError(
        description:
          "the contract \(name) takes neither the outcome of \(target.name) nor a state, so it says nothing"
      )
    }
    let names = sets.indices.map { "p\($0 + 1)" }
    let invocation = try call(
      target, names + (contract.isMethod ? ["state"] : []),
      globals: hasGlobals ? "G" : firstGlobals,
      heap: hasHeap ? "H" : firstHeap)
    let isChanging = contract.isMethod && types.last?.isInout == true
    let updates = try updates(target, isChanging ? .parameter(types.count - 1) : .none)
    let after = updates.first { $0.hasPrefix("state' = ") }.map { String($0.dropFirst(9)) }
    let changesGlobals = hasGlobals && translator.usesGlobals(target.symbol)
    var values = names
    if form.takesOutcome { values += outcomeValues(target, "done") }
    if form.takesStates { values += previous?.values ?? ["state", after ?? "state"] }
    func ask(_ function: SilFunction) throws -> String {
      let globals = changesGlobals ? "done.g" : hasGlobals ? "G" : firstGlobals
      let heap = translator.usesHeap(target.symbol) ? "done.h" : hasHeap ? "H" : firstHeap
      let made = try call(function, values, globals: globals, heap: heap)
      return
        "(LET said == \(made) IN said.k = \"ret\" /\\ said.r)"
    }
    var broken = "~\(try ask(rule))"
    var definitions = "done == \(invocation)"
    var facts = ["call |-> \"\(shortName(target))\""]
    let labels = Array(valueNames(declared).prefix(names.count))
    contractNames.append(labels)
    if !names.isEmpty {
      let pairs = zip(labels, names).map { "\($0) |-> \($1)" }.joined(separator: ", ")
      facts.append("arguments |-> [\(pairs)]")
    }
    if let modified = contract.modified {
      var parts: [String] = []
      var known: [String] = []
      if contract.isMethod, let after, let nominal = stateType.flatMap({ module.nominals[$0] }),
        nominal.kind == .structure, !nominal.fields.isEmpty
      {
        known += nominal.fields.map(\.name)
        parts.append("{silName \\in DOMAIN state : \(after)[silName] # state[silName]}")
      }
      if hasGlobals {
        known += globals.map(\.field)
        if changesGlobals {
          parts.append("{silName \\in DOMAIN G : done.g[silName] # G[silName]}")
        }
      }
      if let unknown = modified.first(where: { !known.contains($0) }) {
        throw SilError(
          description:
            "the contract \(name) says that \(shortName(target)) modifies \(unknown), which is not one of: \(known.joined(separator: ", "))"
        )
      }
      guard !known.isEmpty, !holdsObjects else {
        throw SilError(
          description:
            "the contract \(name) says what \(shortName(target)) modifies, which needs a state of values without objects"
        )
      }
      let allowed = (modified + lazyFields).map { "\"\($0)\"" }.joined(separator: ", ")
      let changed = parts.isEmpty ? "{}" : parts.joined(separator: " \\cup ")
      definitions += "\n      others == (\(changed)) \\ {\(allowed)}"
      broken = "(\(broken) \\/ others # {})"
      facts.append("alsoModified |-> others")
    }
    for (index, step) in recorded.enumerated()
    where index > 0 && [shortName(target), name].contains(step.name) {
      let recorder = makeView(shownGlobals)
      let call: (arguments: [String], done: String, label: String)
      do {
        call = try recorder.record(
          step, index, of: target, arguments: arguments, needsOutcome: form.takesOutcome,
          errors: module.dispatch.conformances.filter { $0.value.contains("Error") }.keys.sorted(),
          callback: module.callback)
      } catch let error as SilWrongValue {
        recordedCalls[index] = SilRecordedCall(
          label: step.call, updates: variables.filter { $0 != silTried }.map { "\($0)' = \($0)" },
          wrongValue: error.reason)
        continue
      }
      let bindings = zip(names, call.arguments).map { "\($0) == \($1)" }
      let others = definitions.split(separator: "\n").dropFirst().map(String.init)
      let head = bindings + others.map { $0.trimmingCharacters(in: .whitespaces) }
      let condition = "~\(broken)"
      recordedCalls[index, default: SilRecordedCall(label: call.label, updates: updates)]
        .conditions.append(
          head.isEmpty
            ? condition : "LET \(head.joined(separator: "\n      "))\n     IN \(condition)")
      recordedCalls[index]?.done = call.done
      if throwRules.forbids(target) {
        recordedCalls[index]?.conditions.append("done.k # \"throw\"")
      }
    }
    let returned = resultTypes(target).isEmpty ? "\"nothing\"" : returnedValue(target, "done")
    let shown = facts.joined(separator: ", ")
    var record = "[\(shown), returned |-> \(returned)]"
    if errorType(target) != nil {
      record = "IF done.k = \"ret\" THEN \(record) ELSE [\(shown), threw |-> done.r]"
    }
    var head = "\(shortName(target))_breaks_\(name)"
    while !usedNames.insert(head).inserted { head += "_" }
    if !names.isEmpty { head += "(\(names.joined(separator: ", ")))" }
    var parts = [updates[0], broken] + updates.dropFirst()
    if throwRules.forbids(target) { parts.insert(throwRules.condition(target, "done"), at: 0) }
    parts += pools.map { "\($0.value)' = \($0.value)" }
    parts.append("\(silTried)' = [\(name) |-> \(record)]")
    let shownTarget = shortName(target)
    shownActions[String(head.prefix { $0 != "(" })] = SilView.Action(
      label: "\(shownTarget) breaks \(name)", name: shownTarget, parameters: arguments, result: nil,
      isTrial: true)
    var guards = "DOMAIN \(silTried) = {}"
    if !contract.isMethod, stateType != nil { guards += " /\\ TLCGet(\"level\") = 1" }
    body.append(
      "\(head) ==\n  /\\ \(guards)\n  /\\ LET \(definitions)\n     IN\n     /\\ \(parts.joined(separator: "\n     /\\ "))"
    )
    let prefix = choose(target.name, sets).quantify("\\E", names)
    steps.append(prefix + head)
    let given = types.enumerated().map { index, parameter in
      contract.isMethod && index == types.count - 1
        ? SilAction.Argument.fixed("state") : .sampled(parameter.type)
    }
    searched.append(
      SilSearchedCall(
        shown: describeCall(SilAction(function: target, arguments: given)),
        lead: "\(head) ==\n  /\\ \(guards)\n  /\\ ", choice: "LET done == ", call: invocation,
        names: names, step: prefix + head))
    let spoken = try ask(makeSpokenCopy(rule))
    silentContracts.append(
      silentInvariant(
        name,
        "DOMAIN \(silTried) = {} => ~(\(prefix)LET done == \(invocation) IN \(updates[0]) /\\ \(spoken))"
      ))
  }
  if !contracts.isEmpty {
    let names = contracts.map { shortName($0.target) }
    let listed = names.indices.filter { names.firstIndex(of: names[$0]) == $0 }.map { names[$0] }
      .joined(separator: ", ")
    for (index, step) in recorded.enumerated().dropFirst() where recordedCalls[index] == nil {
      throw TlaTraceError(
        step.name.map {
          "Step \(index) of the trace names the call \(toJsonText($0)), which has no contract. The calls with one are \(listed)."
        }
          ?? "Step \(index) of the trace names no call. A step after the first is { action, args, state }, whose action is one of \(listed)."
      )
    }
  }
  for (index, call) in recordedCalls.sorted(by: { $0.key < $1.key }) {
    let name = "SilRecorded_\(index)"
    var parts = (call.wrongValue == nil ? [] : ["FALSE"]) + call.conditions.map { "(\($0))" }
    parts += call.updates
    parts += pools.map { "\($0.value)' = \($0.value)" }
    parts.append("\(silTried)' = \(silTried)")
    body.append(
      "\(name) ==\n  LET done == \(call.done) IN\n  /\\ "
        + parts.joined(separator: "\n  /\\ "))
    steps.append(name)
    shownActions[name] = SilView.Action(
      label: call.label, name: call.label, parameters: [], result: nil)
  }
  body += schedule.definitions
  steps += schedule.steps
  searched += schedule.calls
  var lawConfig = ""
  for trial in trials {
    let name = shortName(trial.rule)
    let names = trial.names.indices.map { "p\($0 + 1)" }
    let fields = zip(trial.names, names).map { "\($0) |-> \($1)" }.joined(separator: ", ")
    let head = "SilTry_\(name)(\(names.joined(separator: ", ")))"
    let others = variables.filter { $0 != silTried }.joined(separator: ", ")
    var parts = ["DOMAIN \(silTried) = {}", "\(silTried)' = [\(name) |-> [\(fields)]]"]
    if !isStateless { parts += ["TLCGet(\"level\") = 1", "UNCHANGED <<\(others)>>"] }
    body.append("\(head) ==\n  /\\ \(parts.joined(separator: "\n  /\\ "))")
    steps.append(choose(trial.rule.name, trial.sets).quantify("\\E", names) + head)
    shownActions["SilTry_\(name)"] = SilView.Action(
      label: name, name: name, parameters: silParameters(trial.rule).map(\.type), result: nil,
      isTrial: true)
    let arguments = trial.names.map { "\(silTried).\(name).\($0)" }
    func ask(_ function: SilFunction) throws -> String {
      let made = try call(
        function, arguments, globals: hasGlobals ? "G" : firstGlobals,
        heap: hasHeap ? "H" : firstHeap)
      return "(LET said == \(made) IN said.k = \"ret\" /\\ said.r)"
    }
    let isTried = "\"\(name)\" \\in DOMAIN \(silTried)"
    let silent = silentInvariant(name, "\(isTried) => ~\(try ask(makeSpokenCopy(trial.rule)))")
    body.append("\(name) ==\n  \(isTried) =>\n  \(try ask(trial.rule))")
    body.append(silent.definition)
    lawConfig += "INVARIANT \(name)\n" + silent.config
  }
  var reading = SilReaderModel()
  for (action, sets) in readers {
    let names = sets.indices.map { "p\($0 + 1)" }
    let choice = choose(action.label, sets, isStateless ? nil : silFairLimit)
    let ready = SilPreparedCall(
      names, sets, globals: hasGlobals ? "G" : firstGlobals, heap: hasHeap ? "H" : firstHeap,
      indent: " ")
    let invocation = try call(
      action.function, action.values(ready.arguments), globals: ready.globals, heap: ready.heap,
      with: readTranslator)
    reading.add(
      action, choice, names: names,
      preparation: (action.condition.map { "\($0) /\\ " } ?? "") + ready.text, call: invocation,
      isStateless: isStateless,
      isGuarded: readTranslator.isGuarded(action.function.symbol),
      isRequired: throwRules.isTagged(action.function),
      forbidding: throwRules.forbids(action.function)
        ? throwRules.condition(action.function, "done") : nil)
  }
  body += reading.definitions
  steps += reading.steps
  searched += reading.calls
  if steps.isEmpty { steps.append("UNCHANGED <<\(variables.joined(separator: ", "))>>") }
  body.append("Next ==\n  \\/ " + steps.joined(separator: "\n  \\/ "))
  var config = "INIT Init\nNEXT Next\n"
  if let leakDefinitions {
    body.append(leakDefinitions)
    config += "INVARIANT \(silLeakRule)\n"
  }
  if isOrderChecked { config += "INVARIANT \(silOrderRule)\n" }
  if hasLiveness {
    // Swift runs a call that has started for as long as it can go on.
    fairness += schedule.continuing.map { "WF_SilVars(\($0))" }
  }
  if !fairness.isEmpty {
    body.append("SilVars == \(tuple)")
    body.append(
      "SilSpec == Init /\\ [][Next]_SilVars\n  /\\ " + fairness.joined(separator: "\n  /\\ "))
    config = "SPECIFICATION SilSpec\n"
  }
  if !isDeadlockChecked || isStateless { config += "CHECK_DEADLOCK FALSE\n" }
  var symmetry = ""
  if !permutationSets.isEmpty {
    symmetry = "CONSTANTS " + constantsForSymmetry.joined(separator: ", ") + "\n"
    symmetry += "SilPerms == " + permutationSets.joined(separator: " \\cup ") + "\n"
    config +=
      "CONSTANTS " + constantsForSymmetry.map { "\($0) = \($0)" }.joined(separator: " ")
      + "\nSYMMETRY SilPerms\n"
  }
  config += lawConfig
  for (contract, silent) in zip(contracts, silentContracts) {
    let name = shortName(contract.rule)
    body.append("\(name) == \"\(name)\" \\notin DOMAIN \(silTried)")
    body.append(silent.definition)
    config += "INVARIANT \(name)\n" + silent.config
  }
  if !trials.isEmpty, !isStateless {
    body.append("SilUntried == DOMAIN \(silTried) = {}")
    config += "CONSTRAINT SilUntried\n"
  }
  /// The answer of a rule. One that can change an object is compared with the objects before it.
  func ask(_ rule: SilFunction, _ arguments: [String]) throws -> String {
    let answer = try call(rule, arguments)
    guard let type = changers[rule.symbol] else { return "\(answer).r" }
    let changed = module.nominals[type] == nil ? type : "a \(type)"
    let message = "a rule may only read the state, and \(rule.name) changes \(changed)"
    var changes: [String] = []
    if hasHeap { changes.append("(\"h\" \\in DOMAIN said /\\ SubSeq(said.h, 1, Len(H)) # H)") }
    if hasGlobals {
      let kept = lazyFields.map { "!.\($0) = G.\($0)" }.joined(separator: ", ")
      let after = kept.isEmpty ? "said.g" : "[said.g EXCEPT \(kept)]"
      changes.append("(\"g\" \\in DOMAIN said /\\ \(after) # G)")
    }
    return
      "(LET said == \(answer) IN IF \(changes.joined(separator: " \\/ ")) THEN Assert(FALSE, \"\(message)\") ELSE said.r)"
  }
  var valueRules: [String: SilSearchedCall] = [:]
  for rule in rules {
    let name = shortName(rule)
    let property = tags.properties[name] ?? .always
    var isSimple = previousValues[rule.symbol] == nil && !comparesStates(rule)
    if case .refines = property { isSimple = false }
    if let type = changers[rule.symbol], !isSimple || property == .view {
      throw SilError(
        description: "a rule may only read the state, and \(rule.name) can change a \(type)")
    }
    if let before = previousValues[rule.symbol] {
      guard !holdsObjects || !translator.usesHeap(rule.symbol) else {
        throw SilError(
          description:
            "\(rule.name) reads objects of a class, and the state before a call keeps only values")
      }
      if property == .constraint {
        body.append("\(name) == \(try call(rule, before, globals: "G'")).r")
        config += "ACTION_CONSTRAINT \(name)\n"
        continue
      }
      body.append("\(name) == [][\(try call(rule, before, globals: "G'")).r]_G")
      config += "PROPERTY \(name)\n"
      continue
    }
    if comparesStates(rule) {
      guard property == .always || (property == .constraint && !translator.usesHeap(rule.symbol))
      else {
        throw SilError(
          description: "\(rule.name) compares states in a way that is not translated yet")
      }
      if property == .constraint {
        body.append("\(name) == \(try call(rule, ["state", "state'"])).r")
        config += "ACTION_CONSTRAINT \(name)\n"
        continue
      }
      if translator.usesHeap(rule.symbol) {
        let check = try call(rule, ["state", "state'"], heap: "H'")
        body.append(
          "\(name) == [][IF Len(H') >= Len(H) /\\ SubSeq(H', 1, Len(H)) = H THEN \(check).r ELSE Assert(FALSE, \"tla-swift can't compare states after an existing object changes\")]_<<state, H>>"
        )
      } else {
        body.append("\(name) == [][\(try call(rule, ["state", "state'"])).r]_state")
      }
      config += "PROPERTY \(name)\n"
      continue
    }
    let sets =
      try stateType == nil
      ? silParameters(rule).map { try values.parameter($0.type, isBeforeCalls: true) } : []
    if property == .constraint, !sets.isEmpty {
      throw SilError(
        description:
          "@constraint on \(rule.name) can take only the state, or the states before and after a call"
      )
    }
    let names = sets.indices.map { "p\($0 + 1)" }
    let arguments = stateType == nil ? names : globalLimits.contains(rule.symbol) ? [] : ["state"]
    if case .refines(let path) = property, path.hasSuffix(".swift") {
      guard let program = abstractPrograms[path] else {
        throw SilError(description: "@refines can't read \(path)")
      }
      let state = returnedType(rule)
      guard state != stateType else {
        throw SilError(
          description: "@refines \(program.file) needs a mapping to another type than \(state)")
      }
      guard tags.symmetric.isEmpty else {
        throw SilError(
          description: "@refines \(program.file) together with @symmetric is not translated yet")
      }
      let moduleName = "SilProgram\(name)"
      let target = try makeAbstractModel(parsed, program, state: state, name: moduleName)
      guard stateType != nil, !isScheduled, !hasHeap else {
        throw SilError(
          description:
            "@refines \(program.file) needs a synchronous mapping from a struct or enum without classes or pointers"
        )
      }
      modules[moduleName] = target.module
      let map = "SilMapped\(name)"
      let instance = "SilAbstract\(name)"
      let projection = returnedValue(rule, "projected")
      body.append(
        "\(map) == LET projected == \(try call(rule, arguments)) IN IF projected.k = \"ret\" THEN \(projection) ELSE Assert(FALSE, \"@refines did not return a value\")"
      )
      body.append("\(instance) == INSTANCE \(moduleName) WITH state <- \(map)")
      body.append("\(name)_init == TLCGet(\"level\") > 1 \\/ \(instance)!Init")
      body.append("\(name) == [][\(instance)!Next]_\(map)")
      config += "INVARIANT \(name)_init\nPROPERTY \(name)\n"
      refinementNotes.append(
        "\(name): each step must be a step of \(program.file)\(silStepNoteEnd)")
      refinementNotes += target.notes
      if !program.tags.rules.isEmpty || !program.tags.neverThrowing.isEmpty {
        // Deviation from tla-ts: an abstract program isn't searched, so it can have endless states.
        refinementNotes.append(
          "NOT COVERED by this result: the rules in \(program.file). Check that file on its own")
      }
      continue
    }
    let predicate = try ask(rule, arguments)
    let choice = names.isEmpty ? nil : choose(rule.name, sets)
    let prefix = choice?.quantify("\\A", names) ?? ""
    if let choice, property == .always {
      valueRules[name] = SilSearchedCall(
        shown: describeCall(
          SilAction(function: rule, arguments: silParameters(rule).map { .sampled($0.type) })),
        lead: "", choice: choice.quantify("\\E", names), call: predicate, names: names)
    }
    let expression: String
    switch property {
    case .refines(let path):
      let target = try SilRefinement(path)
      let fields = target.module.variables.map(\.name)
      guard names.isEmpty, !isScheduled, !hasHeap,
        let record = module.nominals[returnedType(rule)], record.kind == .structure,
        Set(record.fields.map(\.name)) == Set(fields)
      else {
        throw SilError(
          description:
            "@refines needs a synchronous value mapping returning a struct with fields: \(fields.joined(separator: ", "))"
        )
      }
      let abstract = target.module.name
      guard modules[abstract] == nil else {
        throw SilError(description: "duplicate @refines module: \(abstract)")
      }
      modules[abstract] = target.source
      let map = "SilMapped\(name)"
      let instance = "SilAbstract\(name)"
      let projection = returnedValue(rule, "projected")
      body.append(
        "\(map) == LET projected == \(try call(rule, arguments)) IN IF projected.k = \"ret\" THEN \(projection) ELSE Assert(FALSE, \"@refines did not return a value\")"
      )
      let substitutions = fields.map { "\($0) <- \(map).\($0)" }.joined(separator: ", ")
      body.append("\(instance) == INSTANCE \(abstract) WITH \(substitutions)")
      if let spec = target.config.specification {
        expression = "\(instance)!\(spec)"
      } else {
        let initial = target.config.`init` ?? "Init"
        let next = target.config.next ?? "Next"
        let tuple = fields.map { "\(map).\($0)" }.joined(separator: ", ")
        expression = "\(instance)!\(initial) /\\ [][\(instance)!\(next)]_<<\(tuple)>>"
      }
      abstractConstants += target.module.constants.map(\.name)
      for line in target.config.rawConstants { config += "CONSTANT \(line)\n" }
    case .view:
      guard names.isEmpty else {
        throw SilError(
          description: "@view \(rule.name) takes more than the state, which is not translated yet")
      }
      guard !module.nominals.canHoldObjects(returnedType(rule)) else {
        throw SilError(
          description:
            "@view \(rule.name) returns an object. Return the values that tell two states apart")
      }
      guard !hasLiveness || !isScheduled && !hasHeap else {
        throw SilError(
          description:
            "@view \(rule.name) can hide what a rule about the future looks for, so it can't be used with one when the state has objects or async calls"
        )
      }
      let projection = returnedValue(rule, "projected")
      // A call or a task that still runs can read a variable that the view leaves out, so the view
      // counts only between them. Other objects always tell two states apart.
      let state = stateType == nil ? "G" : "state"
      let others = variables.filter { isObject || $0 != state }
        .map { isObject && $0 == "H" ? "[H EXCEPT ![state] = 0]" : $0 }
      let key = ([projection] + others).joined(separator: ", ")
      let viewed =
        "LET projected == \(try call(rule, arguments)) IN IF projected.k = \"ret\" THEN <<\(key)>> ELSE Assert(FALSE, \"@view did not return a value\")"
      var running: [String] = []
      if isScheduled {
        running.append(
          "\\E silName \\in DOMAIN SilTasks : \\E silSlot \\in DOMAIN SilTasks[silName] : SilTasks[silName][silSlot].stack # <<>>"
        )
      }
      if hasChildren {
        running += [
          "\\E silId \\in DOMAIN SilChildren.held : SilChildren.held[silId].stack # <<>>",
          "DOMAIN SilChildren.loose # {}",
        ]
      }
      body.append(
        running.isEmpty
          ? "\(name) == \(viewed)"
          : "\(name) ==\n  IF \(running.map { "(\($0))" }.joined(separator: " \\/ "))\n  THEN <<\"running\", \(variables.joined(separator: ", "))>>\n  ELSE \(viewed)"
      )
      config += "VIEW \(name)\n"
      continue
    case .always, .constraint, .contract: expression = predicate
    case .eventually: expression = "<>(\(predicate))"
    case .alwaysEventually: expression = "[]<>(\(predicate))"
    case .eventuallyAlways: expression = "<>[](\(predicate))"
    case .leadsTo(let target):
      guard let function = targets[name] else {
        throw SilError(description: "unknown @leadsTo target \(target)")
      }
      expression = "(\(predicate)) ~> (\(try ask(function, arguments)))"
    }
    body.append("\(name) == \(prefix)\(expression)")
    config +=
      "\(property.isTemporal ? "PROPERTY" : property == .constraint ? "CONSTRAINT" : "INVARIANT") \(name)\n"
  }
  let isBounded = stateType != nil && !hasLiveness
  if !hasLiveness && !isScheduled { body.append("SilWithinCalls == TLCGet(\"level\") <= \(calls)") }
  if !isBounded && (!isScheduled || hasLiveness) && !isStateless {
    let message =
      hasLiveness
      ? "liveness requires a finite state graph, search exceeded 10000 distinct states"
      : silSearchLimit
    body.append("SilWithinStates == Assert(TLCGet(\"distinct\") <= 10000, \"\(message)\")")
  }
  if (!isScheduled || hasLiveness) && !isStateless {
    config += isBounded ? "CONSTRAINT SilWithinCalls\n" : "CONSTRAINT SilWithinStates\n"
  }

  // A bound that the user chose stays.
  let canReduce =
    switch rung {
    case .all, .short: domains.joined().contains { !$0.isPinned && $0.fewSize < $0.size }
    case .few: givenCalls == nil && !hasLiveness
    case .fewCalls: false
    }
  let canNarrow =
    !isStateless
    && (isScheduled
      ? canReduce || rung == .all && givenCalls == nil
      : values.canNarrow && rung.rawValue < SilRung.few.rawValue)
  if canNarrow {
    body.append(
      "SilWithinSamples == Assert(TLCGet(\"generated\") <= \(silRungCallLimit), \"\(silSampleMessage)\")"
    )
    config += "CONSTRAINT SilWithinSamples\n"
  }

  try translator.translateReachable()
  func listStrings(_ translator: SilTranslator) -> String {
    translator.literals.union(["\"\"", "\"a\""]).filter { $0.count <= 40 }.sorted()
      .joined(separator: ", ")
  }
  let constants =
    abstractConstants.isEmpty
    ? "" : "CONSTANTS \(abstractConstants.joined(separator: ", "))\n"
  let trapped = abstract.map { "Swift traps in \($0.state)" } ?? "Swift traps"
  let trap =
    areCrashesSkipped
    ? "[k |-> \"skip\", r |-> message]"
    : "Assert(FALSE, \"\(trapped): \" \\o message)"
  let length = silRefusalStart.count
  let isRefusal =
    "Len(message) > \(length) /\\ SubSeq(message, 1, \(length)) = \"\(silRefusalStart)\""
  // Constants never change, so the program that refines this one doesn't have to map them.
  let mapped = abstract == nil ? variables : ["state"]
  var text = "---- MODULE \(abstract?.module ?? "Program") ----\n"
  text += "EXTENDS \(silLibraryModuleName)\n\nVARIABLES \(mapped.joined(separator: ", "))\n\n"
  text += symmetry
  text += constants
  // A call that the checker can't follow is no crash, wherever it comes from.
  text += "SilTrap(message) == IF \(isRefusal) THEN Assert(FALSE, message) ELSE \(trap)\n"
  text += "SilStrings == {\(listStrings(translator))}\n\n"
  // TLC prints variables in an order that depends on every name, so other programs don't get these.
  if hasChildren { text += silTaskModule + "\n\n" }
  if isOrderChecked { text += silOrderModule + "\n\n" }
  text += translator.declarations.joined(separator: "\n") + "\n\n"
  text += translator.definitions.joined(separator: "\n\n") + "\n\n"
  text += first
  if abstract != nil, hasGlobals { text += "G == \(firstGlobals)\n\n" }
  text += values.definitions.joined(separator: "\n\n") + "\n\n"
  // After the actions, whose places in the module the trace shows.
  let next = body.firstIndex { $0.hasPrefix("Next ==") } ?? body.endIndex
  if !readers.isEmpty {
    let texts =
      ["SilReadStrings == {\(listStrings(readTranslator))}"] + readTranslator.declarations
      + readTranslator.definitions + readValues.definitions
    body.insert(texts.joined(separator: "\n\n"), at: next - reading.definitions.count)
  }
  text += body.joined(separator: "\n\n") + "\n\n====\n"
  let fields = module.globals.filter { !$0.isMark }.map { translator.globalField($0.symbol) }
    .filter { field in
      globals.contains { $0.field == field }
        && field != shared.map { translator.globalField($0.symbol) }
    }
  if let abstract {
    let names = actions.map(\.function.name).joined(separator: ", ")
    return SilModel(
      module: text, config: config, notes: ["actions of \(abstract.state): \(names)"],
      modules: modules)
  }
  func used(_ global: SilGlobal) -> Bool {
    globals.contains { $0.field == translator.globalField(global.symbol) }
  }
  var notes = [
    isStateless
      ? "state: none" + (subject == nil ? ", because no rule reads any" : "")
      : "state: \(stateType ?? fields.joined(separator: ", "))"
  ]
  if isStateless {
    notes.append("actions: none")
  } else if actions.isEmpty {
    notes.append("actions: none, because nothing outside changes it after its init")
  } else {
    notes.append("actions: \(actions.map(\.label).joined(separator: ", "))")
  }
  if !tags.initial.isEmpty {
    notes.append(
      "first values are computed before the first call, in order, because Swift doesn't compile a variable without one"
    )
  }
  if usedStarts.count > 1 {
    let names = usedStarts.map {
      $0.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
    }
    notes.append("starts: \(names.joined(separator: ", "))")
  }
  if translator.usesLocks {
    notes.append(
      isScheduled
        ? "NOT COVERED by this result: what goes wrong when threads overlap between two awaits, such as a lost update outside a lock"
        : "NOT COVERED by this result: what goes wrong when calls overlap, such as a lost update. The checker runs one call at a time, so lock and unlock have no effect"
    )
  }
  if translator.triesLocks {
    notes.append(
      "NOT COVERED by this result: withLockIfAvailable that finds the Mutex taken by another thread"
    )
  }
  let parallel = module.parallelFunctions(
    findReachable(called.map(\.symbol), in: module),
    actions: actions.map(\.function), stateType: stateType)
  if !parallel.isEmpty {
    notes.append(
      "NOT COVERED by this result: code between awaits is treated as one step, although it can run in parallel in \(parallel.joined(separator: ", "))"
    )
  }
  if translator.sleeps || translator.readsCancellation {
    notes.append(
      "NOT COVERED by this result: code outside that cancels a task while it calls an action")
  }
  let repeated = module.repeatedCancellationChecks(
    findReachable(called.map(\.symbol), in: module).filter { !isSilCopy($0.symbol) })
  let senders = module.repeatedYields(
    findReachable(called.map(\.symbol), in: module).filter { !isSilCopy($0.symbol) })
  if !senders.isEmpty {
    notes.append(
      "NOT COVERED by this result: values of two senders that mix within one step of \(senders.joined(separator: ", "))"
    )
  }
  if !repeated.isEmpty {
    notes.append(
      "NOT COVERED by this result: a cancellation that arrives between two checks without an await between them in \(repeated.joined(separator: ", "))"
    )
  }
  if leakDefinitions != nil {
    notes.append("\(silLeakRule): no call waits for a continuation that the program has dropped")
  }
  if let leakReason {
    notes.append(
      "NOT COVERED by this result: a continuation that is never resumed, because \(leakReason)")
  }
  if translator.usesWeak {
    notes.append(
      "NOT COVERED by this result: weak references that become nil, because the heap retains objects"
    )
  }
  if translator.asksWhetherShared || readTranslator.asksWhetherShared {
    notes.append(
      "NOT COVERED by this result: what the code does when isKnownUniquelyReferenced or isUniqueReference returns true, because the checker takes each object as shared"
    )
  }
  if usesOrder {
    notes.append(
      "NOT COVERED by this result: some orders of a set or dictionary with more than 3 elements, and of several with different elements"
    )
  }
  if translator.choosesSystem {
    notes.append(
      "NOT COVERED by this result: code for other versions of the system, behind #available")
  }
  if translator.usesUnmanaged {
    notes.append(
      "NOT COVERED by this result: dangling unowned(unsafe) references, because the heap retains objects"
    )
  }
  if translator.skipsMemoryPressure {
    notes.append(
      "NOT COVERED by this result: initialization that registers a memory pressure source")
  }
  var deinits =
    writtenDeinits(
      findReachable((called + globals.map(\.function)).map(\.symbol), in: module), in: module
    ).filter { name in !other.deinits.contains { $0.name == name } } + other.deinits.map(\.name)
  // What only reads the state can still make an object, and a crash in its deinit counts.
  let tried = findReachable(
    (called + read + safeReaders.map(\.function)).map(\.symbol), in: module)
  deinits += writtenDeinits(tried, in: module).filter { name in
    !deinits.contains(name)
      && module.functions.values.contains {
        $0.name == name && canCrashUnseen($0, in: module, tried: tried)
      }
  }
  if !deinits.isEmpty {
    notes.append(
      "NOT COVERED by this result: what \(deinits.joined(separator: ", ")) does, because the checker never runs a deinit"
    )
  }
  if !tags.assumptions.isEmpty {
    let names = Set(tags.assumptions.map(\.name)).sorted()
    notes.append("only tla tlapm uses \(names.joined(separator: ", "))")
  }
  let testedLoops = translator.testedLoops.union(readTranslator.testedLoops)
  let untestedLoops = Set(
    translator.loopTests.values.joined().map(\.invariant)
      .filter { !testedLoops.contains($0.symbol) }.map(\.name))
  // Another check of the same file can test it.
  if !isPart { notes += describeUntestedLoops(untestedLoops) }
  if areCrashesSkipped {
    notes.append("calls that crash are skipped, as the rule file asks with @skipsCrashes")
  }
  if isPublicOnly {
    notes.append("only public functions are called, as the rule file asks with @public")
  }
  let checkedRules = checks + (tags.linearizable == nil ? [] : [silOrderRule])
  notes.append(
    checkedRules.isEmpty
      ? "rules: none, so only a crash\(throwRules.isActive ? " or a forbidden error" : "") fails this check. To add one, put /// @always above a function that returns Bool"
      : "rules: \(checkedRules.joined(separator: ", "))"
  )
  if trace != nil {
    let contractNames = Set(contracts.map { shortName($0.rule) })
    let skipped = config.split(separator: "\n").filter { $0.hasPrefix("PROPERTY ") }
      .map { String($0.dropFirst("PROPERTY ".count)) }.filter { !contractNames.contains($0) }
    if !skipped.isEmpty {
      notes.append(
        "NOT COVERED by this result: \(skipped.joined(separator: ", ")). A trace check looks only at rules about one state"
      )
    }
  }
  if hasLiveness, isScheduled {
    notes.append("a call that has started goes on when it can, as Swift's runtime runs it")
  }
  if tags.linearizable != nil, !isScheduled {
    notes.append("\(silOrderRule) holds because no call waits, so the checker runs one at a time")
  } else if isOrderChecked {
    notes.append(
      "\(silOrderRule): some order of the calls, run one at a time, must give the results and the final state"
    )
  }
  for name in constraints {
    let isStep =
      rules.contains {
        shortName($0) == name && (previousValues[$0.symbol] != nil || comparesStates($0))
      }
    let effect =
      isStep
      ? "Calls after which it is false are dropped" : "The search stops in states where it is false"
    notes.append("constraint: \(name). \(effect), which can hide a violation")
  }
  notes += refinementNotes
  let pooled = pools.map(\.value)
  /// Whether the values come from earlier calls, so that no list of them holds in every state.
  func isGrown(_ set: String) -> Bool {
    let words = Set(set.split { !($0.isLetter || $0.isNumber) }.map(String.init))
    return pooled.contains(where: words.contains)
      || values.definitions.contains { definition in
        let name = String(definition.prefix { $0 != " " })
        return words.contains(name) && isGrown(String(definition.dropFirst(name.count)))
      }
  }
  let contractTrials = zip(contracts, zip(contractSets, contractNames)).map { contract, inputs in
    SilTrial(rule: contract.rule, names: inputs.1, sets: inputs.0)
  }
  let allTrials = (trials + contractTrials).filter { !$0.names.isEmpty }
  let chosen = allTrials.map { chooseSamples($0.sets).taken }
  var listed =
    try chosen.isEmpty
    ? []
    : listValues(
      chosen.flatMap(\.self).filter { !isGrown($0) }, module: text,
      constants: constantsForSymmetry.map { "CONSTANT \($0) = \($0)\n" }.joined(),
      view: makeView([]), textMode: module.textMode,
      types: zip(allTrials, chosen).flatMap { trial, sets in
        zip(silParameters(trial.rule).map(\.type), sets).filter { !isGrown($0.1) }.map(\.0)
      })[...]
  for (trial, choice) in zip(allTrials, chosen) {
    let values = zip(trial.names, choice).map { name, set in
      "\(name): \(isGrown(set) ? "values that earlier calls returned" : listed.removeFirst())"
    }.joined(separator: "; ")
    notes.append("tried: \(shortName(trial.rule)) with \(values)")
  }
  for type in tags.symmetric {
    notes.append(
      "@symmetric merges permutations of \(type). A rule or call that singles out a case can hide a violation."
    )
  }
  if let view = ruleNames.first(where: { tags.properties[$0] == .view }) {
    notes.append(
      "view: \(view) merges states with the same result. Keep every field that affects later calls or rules."
    )
  }
  let guarded =
    actions.map(\.function).filter { translator.isGuarded($0.symbol) }.map(\.name)
    + readers.map(\.action).filter { readTranslator.isGuarded($0.function.symbol) }.map(\.label)
  if !guarded.isEmpty {
    notes.append("not called when a precondition forbids it: \(guarded.joined(separator: ", "))")
  }
  if let enumStart {
    notes.append("starts from a value of every case")
    let limits = enumStart.limits.joined(separator: "; ")
    if !limits.isEmpty {
      notes.append("NOT COVERED by this result: other first values than \(limits)")
    }
  }
  for item in values.omittedCases.sorted() {
    notes.append("NOT COVERED by this result: \(item)")
  }
  if !values.existentialSamples.isEmpty {
    notes.append(
      "protocol arguments sampled with: \(values.existentialSamples.sorted().joined(separator: ", "))"
    )
  }
  if values.samplesAny { notes.append("Any arguments are sampled with Int and String values") }
  for type in values.nilParents.sorted() {
    notes.append("NOT COVERED by this result: non-nil recursive arguments when building \(type)")
  }
  if !values.standIns.isEmpty {
    notes.append(
      "two stand-in values for each type of another module: \(values.standIns.sorted().joined(separator: ", "))"
    )
  }
  if !values.wholeNumbers.isEmpty {
    notes.append(
      "tried with -1, 0, 0.5 and 1 only: \(values.wholeNumbers.sorted().joined(separator: ", "))"
    )
  }
  for item in limited { notes.append("NOT COVERED by this result: \(item)") }
  for item in uncoveredStarts + leftOut + outside {
    notes.append("NOT COVERED by this result: \(item)")
  }
  if !settable.isEmpty {
    notes.append(
      "NOT COVERED by this result: code outside that sets \(settable.joined(separator: ", ")) directly"
    )
  }
  let usedLate = module.globals.filter { $0.mark != nil && $0.isReached && used($0) }
  if !usedLate.isEmpty {
    notes.append(
      "computed when a call first uses it: \(usedLate.map(\.name).joined(separator: ", ")). An optimized build is allowed to do this earlier"
    )
    let tried = Set(
      actions.map(\.function).filter(\.isGlobalAccessor).flatMap { globalSymbols([$0]) })
    let offered = usedLate.filter { !$0.isPrivate && !tried.contains($0.symbol) }.map(\.name)
    if !offered.isEmpty {
      notes.append(
        "NOT COVERED by this result: code outside that is the first to use \(offered.joined(separator: ", "))"
      )
    }
  }
  let sendsEvents = findReachable(called.map(\.symbol), in: module).flatMap(module.references)
    .contains { SilObservation.isEvent(module.libraryName($0)) }
  let published =
    (module.nominals[stateType ?? ""]?.publishedFields ?? []).map { "$" + $0 }
    + (sendsEvents ? ["an event of a subject"] : [])
  if !published.isEmpty {
    notes.append(
      "NOT COVERED by this result: what code outside does when it receives \(published.joined(separator: ", "))"
    )
  }
  if stateType != nil, !fields.isEmpty,
    usesVariables(findReachable((called + read).map(\.symbol), in: module))
  {
    notes.append(
      "NOT COVERED by this result: other code that changes \(fields.joined(separator: ", "))")
  }
  let throwing = (actions + readers.map(\.action)).filter {
    errorType($0.function) != nil && !throwRules.forbids($0.function)
      && !(tags.isStrictAboutThrows && throwRules.onlyRethrows($0.function))
  }
  let forbidden =
    (actions + readers.map(\.action)).filter { throwRules.forbids($0.function) }.map(\.label)
    + (usedStarts + targeted).filter(throwRules.forbids).map(\.name)
  if !forbidden.isEmpty {
    let names = forbidden.indices.filter { forbidden.firstIndex(of: forbidden[$0]) == $0 }
    notes.append(
      "an error that these throw fails the check: \(names.map { forbidden[$0] }.joined(separator: ", "))"
    )
  }
  let passing = (actions + readers.map(\.action)).filter { throwRules.onlyRethrows($0.function) }
  if tags.isStrictAboutThrows, !passing.isEmpty {
    notes.append(
      "these throw only when the closure that they are given throws, which does not fail the check: \(passing.map(\.label).joined(separator: ", "))"
    )
  }
  if throwRules.isActive,
    findReachable((called + read).map(\.symbol), in: module).contains(where: startsThrowingTask)
  {
    notes.append(
      "NOT COVERED by this result: an error that a task throws, when nothing reads its value")
  }
  if !throwing.isEmpty,
    subject != nil
      || throwing.contains(where: { action in
        readers.contains { $0.action.function.symbol == action.function.symbol }
      })
  {
    notes.append(
      "an error that these throw does not fail the check: \(throwing.map(\.label).joined(separator: ", "))"
    )
  }
  if !calledByRules.isEmpty {
    notes.append(
      "called only by the rules, with their values: \(calledByRules.joined(separator: ", "))")
  }
  notes += describeReaders(
    readers.map(\.action), safe: safeReaders, leftOut: uncalledReaders, isStateless: isStateless)
  let skippedCount = uncoveredStarts.count + leftOut.count + other.deinits.count
  if skippedCount > 0 {
    let calledCount = Set((actions.map(\.function) + usedStarts).map(\.symbol)).count
    let goal = stateType.map { "make or change \($0)" } ?? "change the state"
    notes.append(
      "tla-swift calls \(calledCount) of the \(calledCount + skippedCount) functions that can \(goal): the lines above say why it calls none of the others"
    )
  }
  if isStateless {
    notes.append("search: only the values tried")
  } else if isBounded || (isScheduled && !hasLiveness) {
    notes.append("search: every order of up to \(isScheduled ? asyncStarts : calls) calls")
  } else if hasLiveness {
    notes.append("search: all reachable states, without a call bound")
  } else {
    notes.append(
      "search: all reachable states, or every order of up to \(calls) calls if there are more than 10000"
    )
  }
  if isScheduled {
    notes.append(
      "up to \(slots) \(slots == 1 ? "call" : "calls") of each async function at once, interleaved where an await can let other code run"
    )
  }
  for (key, label) in schedule.labels {
    shownActions[key] = SilView.Action(label: label, name: label, parameters: [], result: nil)
  }
  var view = makeView(shownGlobals)
  view.actions = shownActions
  view.hasContracts = !contracts.isEmpty
  view.wrongValues = recordedCalls.compactMapValues(\.wrongValue)
  let constantAssignments = constantsForSymmetry.map { "CONSTANT \($0) = \($0)\n" }.joined()
  let frame = SilFrame(
    actions: frameActions.map { action, choice in
      (action, choice.taken.map { isGrown($0) ? nil : $0 })
    }, rules: checkedRules, module: text, constants: constantAssignments,
    textMode: module.textMode)
  return SilModel(
    module: text, config: config, notes: notes.map(silWritten), view: view, frame: frame,
    modules: modules,
    canNarrow: canNarrow, isScheduled: isScheduled, didDefer: translator.didDefer,
    unusedTags: unusedTags, calls: searched, valueRules: valueRules,
    watched: Set(
      (actions.map(\.function) + readers.map(\.action.function) + targeted + usedStarts)
        .filter(throwRules.forbids).map(SilThrowRules.key)),
    subject: subject, state: stateType, isStateless: isStateless,
    considered: considered.union(globals.map(\.function.symbol)),
    checked: Set((called + read + safeReaders.map(\.function)).map { silPlainName($0.name) })
      .union(calledByRules.map(silPlainName)),
    untestedLoops: untestedLoops)
}
