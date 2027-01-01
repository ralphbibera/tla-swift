import Foundation

struct SilError: Error, CustomStringConvertible {
  let description: String
}

struct SilInstruction {
  let results: [Int]
  let name: String
  let text: String
  let isTupleResult: Bool

  var operands: [Int] { silValues(text) }
}

struct SilBlock {
  let label: String
  let parameters: [(id: Int, type: String)]
  var instructions: [SilInstruction] = []

  var isThrowing: Bool { ["throw", "throw_addr"].contains(instructions.last?.name ?? "") }
}

/// A module holds thousands of functions and a check needs a few, so bodies are parsed when used.
final class SilFunction {
  let symbol: String
  let name: String
  let isPrivate: Bool
  let isHidden: Bool
  let isLibrary: Bool
  let isGlobalAccessor: Bool
  let type: String
  /// Belongs to another module, so its name says nothing about what the file under test offers.
  var isForeign = false
  /// What the compiler says about the actor that the function runs on, such as `nonisolated`.
  var isolationNote = ""
  /// Made by the compiler to pass a call on.
  var isThunk = false
  var lines: [Substring] = []
  lazy var blocks: [SilBlock] = parseBlocks(lines)
  lazy var usesUnsafeCode = lines.contains { $0.contains("Unsafe") }
  lazy var startsChildren = blocks.contains { block in
    block.instructions.contains {
      ($0.name == "builtin" && $0.text.hasPrefix("\"startAsyncLet"))
        || ($0.name == "function_ref" && isSilTaskInit($0.text))
    }
  }

  init(
    symbol: String, name: String, isPrivate: Bool, isHidden: Bool = false, isLibrary: Bool,
    isGlobalAccessor: Bool,
    type: String
  ) {
    self.symbol = symbol
    self.name = name
    self.isPrivate = isPrivate
    self.isHidden = isHidden
    self.isLibrary = isLibrary
    self.isGlobalAccessor = isGlobalAccessor
    self.type = type
  }
}

extension SilFunction {
  func renamed(_ name: String) -> SilFunction {
    let copy = SilFunction(
      symbol: symbol, name: name, isPrivate: isPrivate, isHidden: isHidden, isLibrary: isLibrary,
      isGlobalAccessor: isGlobalAccessor, type: type)
    copy.lines = lines
    copy.isolationNote = isolationNote
    copy.isThunk = isThunk
    return copy
  }

  func replacing(_ lines: [Substring]) -> SilFunction {
    let copy = renamed(name)
    copy.lines = lines
    copy.isForeign = isForeign
    return copy
  }
}

extension SilModule {
  /// Lists the stored properties of objects in the key paths of a function like those that its code
  /// takes the address of, so that what it reads is found in one way.
  fileprivate func listKeyPathFields() {
    for function in functions.values
    where function.lines.contains(where: { $0.contains("= keypath $") }) {
      for block in function.blocks.indices {
        function.blocks[block].instructions = function.blocks[block].instructions.flatMap {
          instruction -> [SilInstruction] in
          guard instruction.name == "keypath", let path = instruction.results.first else {
            return [instruction]
          }
          let fields = instruction.text.components(separatedBy: "stored_property #").dropFirst()
            .map { String($0.prefix { $0 != " " }) }
          return fields.filter { field in
            let type = field.split(separator: ".").dropLast().joined(separator: ".")
            return nominals[type]?.kind == .object
          }.map {
            SilInstruction(
              results: [], name: "ref_element_addr", text: "%\(path), #\($0)", isTupleResult: false)
          } + [instruction]
        }
      }
    }
  }
}

private func parseBlocks(_ lines: [Substring]) -> [SilBlock] {
  var blocks: [SilBlock] = []
  for raw in lines {
    let line = withoutComment(String(raw))
    if line.isEmpty { continue }
    guard raw.hasPrefix("bb") else {
      if blocks.isEmpty { continue }
      let instruction = parseInstruction(line)
      // Listed as references so that everything a key path calls is reached like any other call.
      if instruction.name == "keypath" {
        blocks[blocks.count - 1].instructions += instruction.text.components(
          separatedBy: ", getter "
        )
        .dropFirst().map {
          SilInstruction(
            results: [], name: "function_ref", text: String($0.prefix { $0 != "," && $0 != ")" }),
            isTupleResult: false)
        }
      }
      blocks[blocks.count - 1].instructions.append(instruction)
      continue
    }
    var parameters: [(Int, String)] = []
    if let open = line.firstIndex(of: "("), let close = line.lastIndex(of: ")") {
      for part in silSplit(String(line[line.index(after: open)..<close])) {
        guard let id = silValues(part).first, let dollar = part.firstIndex(of: "$") else {
          continue
        }
        parameters.append((id, String(part[part.index(after: dollar)...])))
      }
    }
    blocks.append(
      SilBlock(label: String(line.prefix { $0 != ":" && $0 != "(" }), parameters: parameters))
  }
  return blocks
}

struct SilNominal {
  /// The generic parameters of the type itself, without those of the types around it.
  var generics: [String] = []
  enum Kind { case structure, enumeration, object }
  let kind: Kind
  let name: String
  var fields: [(name: String, type: String)] = []
  /// For a class, the first type it inherits from, which can also be a protocol.
  var superclass: String?
  var inheritsInits = false
  var hasInheritedFields = false
  /// What the model calls private properties whose name a subclass uses again.
  var renamedFields: [String: String] = [:]
  /// The classes that declare the inherited stored properties.
  var fieldOwners: [String: String] = [:]
  /// Why the stored properties of an object of the class are not known.
  var layoutRefusal: String?
  var isFinalClass = false
  var isActor = false
  var isObjC = false
  var methods: [String: String] = [:]
  var cases: [(name: String, payload: String?)] = []
  /// Fields that code outside the file can't set.
  var protectedFields: Set<String> = []
  var constantFields: Set<String> = []
  var isForeign = false
  /// The properties with a publisher, which `@Published` adds.
  var publishedFields: [String] = []
}

struct SilGlobal {
  let symbol: String
  let name: String
  let type: String
  var initializer: [SilInstruction] = []
  var isConstant = false
  var isPrivate = false
  /// The variable that says whether the first value is computed, if the model has to know.
  var mark: String?
  /// Whether the files that the user gave use it.
  var isReached = true
  var isMark = false
}

struct SilModule {
  /// The accessors of variables whose first use changes another one, which code outside can cause.
  var firstUses: Set<String> = []
  var textMode = SwiftTextMode.units
  var dispatch = SilDispatch()
  var functions: [String: SilFunction] = [:]
  var order: [String] = []
  var nominals = SilNominals()
  /// The classes and protocols that each type names after its colon, also in extensions.
  var parents: [String: Set<String>] = [:]
  var declarations: [SilDeclaration] = []
  /// The computed properties and subscripts, written as functions that take nothing or the index.
  var getters: [SilDeclaration] = []
  var globals: [SilGlobal] = []
  var externalNames: [String: String] = [:]
  var imports: [String] = []
  /// What compares and hashes the values of the program in a collection, if some are objects.
  var objectKeys: [String] = []
  var sequenceFunctions: [String] = []
  /// Whether the program starts a task anywhere. If not, there is none to cancel.
  private(set) var startsTasks = false
  /// Generic functions that the compiler copied for certain types.
  var copies: [String: SilCopy] = [:]
  /// The names of library functions whose symbols differ between compilers and systems.
  var libraryNames: [String: String] = [:]
  /// Finds calls that Swift can stop because two accesses overlap.
  var exclusivity: SilExclusivity?
  /// The functions that `@Observable` added, such as `Model.access`.
  var observationFunctions: Set<String> = []
  /// The protocols that the program declares.
  var protocols: Set<String> = []
  /// What became of each generic function that code outside can call.
  var genericCalls: [String: SilGenericCalls.Outcome] = [:]
  /// The function types that code outside can pass closures of.
  var callbacks: [String: SilCallback] = [:]
  /// Names such as `Queue.push(_:)` that are declared public.
  var publicNames: Set<String> = []
  /// Setters that code outside the file can't use, although it can read the property.
  var protectedSetters: Set<String> = []
  /// Global variables that code outside the file can't set.
  var protectedGlobals: Set<String> = []
  /// Types that more than one declaration has the name of.
  var repeatedTypes: Set<String> = []
  /// The words in the code that the user gave, when it is only a part of the module.
  var givenWords: Set<Substring>?
  /// The code of the files that the user gave.
  var sourceText = ""
}

/// The names in a clause such as `<Key : Hashable, Value>`.
private func silGenericClause(_ text: String) -> [String]? {
  var depth = 0
  for index in text.indices {
    if text[index] == "<" { depth += 1 }
    if text[index] == ">" { depth -= 1 }
    guard depth == 0 else { continue }
    return silSplit(String(text[text.index(after: text.startIndex)..<index])).map {
      String($0.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
    }
  }
  return nil
}

private func declaredProtocol(_ line: String) -> String? {
  let words = line.split(separator: " ")
  guard let mark = words.firstIndex(of: "protocol"), words.indices.contains(mark + 1) else {
    return nil
  }
  return String(words[mark + 1].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
}

/// The name of a function or init in its declaration, such as `push(_:)`.
func declaredName(_ line: String) -> String? {
  guard let start = line.range(of: "func ")?.upperBound ?? line.range(of: "init")?.lowerBound,
    let open = line[start...].firstIndex(of: "(")
  else { return nil }
  let name = line[start..<open].prefix { $0 != "<" && $0 != "?" }
  var depth = 0
  var end = open
  for index in line[open...].indices {
    if line[index] == "(" { depth += 1 }
    if line[index] == ")" { depth -= 1 }
    if depth == 0 {
      end = index
      break
    }
  }
  guard end > open else { return nil }
  let labels = silSplit(String(line[line.index(after: open)..<end])).map {
    $0.prefix { $0 != ":" && $0 != " " } + ":"
  }
  return name + "(" + labels.joined() + ")"
}

/// `var last: E { get }` as `func last() -> E`, and a subscript as `func subscript(_ i: Int) -> E`.
private func declaredGetter(_ line: String) -> String? {
  guard let body = line.range(of: " { get", options: .backwards), !line.contains("@_hasStorage")
  else { return nil }
  let text = line[..<body.lowerBound]
  if let start = text.range(of: "var "), let colon = text.range(of: ": ") {
    return "\(text[..<start.lowerBound])func \(text[start.upperBound..<colon.lowerBound])() -> "
      + text[colon.upperBound...]
  }
  guard let start = text.range(of: "subscript("),
    let close = findClosing(text.index(before: start.upperBound), in: String(text))
  else { return nil }
  let parameters = silSplit(String(text[start.upperBound..<close])).map { parameter in
    parameter.prefix { $0 != ":" }.contains(" ") ? parameter : "_ \(parameter)"
  }
  return
    "\(text[..<start.lowerBound])func subscript(\(parameters.joined(separator: ", ")))\(text[text.index(after: close)...])"
}

/// The numbers of the `%n` values in a piece of SIL, in order.
func silValues(_ text: String) -> [Int] {
  var values: [Int] = []
  var number: Int?
  var isQuoted = false
  for character in text.utf8 {
    if character == 0x22 { isQuoted.toggle() }
    if let digits = number {
      if character >= 0x30 && character <= 0x39 {
        number = max(digits, 0) * 10 + Int(character - 0x30)
        if digits == -1 { number = Int(character - 0x30) }
        continue
      }
      if digits >= 0 { values.append(digits) }
      number = nil
    }
    if character == 0x25 && !isQuoted { number = -1 }
  }
  if let number, number >= 0 { values.append(number) }
  return values
}

/// The name of a method in a table of its class, with its signature, because methods can share a name.
func silMethodKey(_ text: Substring) -> String { text.replacingOccurrences(of: " : ", with: ": ") }

/// The method that a class_method or super_method looks up.
func silLookedUpMethod(_ instruction: SilInstruction) -> String? {
  guard ["class_method", "super_method"].contains(instruction.name),
    let mark = instruction.text.firstIndex(of: "#"),
    let end = instruction.text.range(of: ", $@")
  else { return nil }
  return silMethodKey(instruction.text[instruction.text.index(after: mark)..<end.lowerBound])
}

/// Splits at commas outside brackets and quotes.
func silSplit(_ text: String) -> [String] {
  var parts: [String] = []
  var part = ""
  var depth = 0
  var isQuoted = false
  var isEscaped = false
  var previous: Character = " "
  for character in text {
    if character == "\"", !isEscaped { isQuoted.toggle() }
    isEscaped = isQuoted && character == "\\" && !isEscaped
    if !isQuoted {
      if "([{<".contains(character) { depth += 1 }
      if ")]}".contains(character) || (character == ">" && previous != "-") { depth -= 1 }
      if character == ",", depth == 0 {
        parts.append(part.trimmingCharacters(in: .whitespaces))
        part = ""
        previous = character
        continue
      }
    }
    part.append(character)
    previous = character
  }
  let last = part.trimmingCharacters(in: .whitespaces)
  if !last.isEmpty { parts.append(last) }
  return parts
}

func silBetween(_ text: String, _ start: String, _ end: String) -> String? {
  guard let from = text.range(of: start) else { return nil }
  guard let to = text.range(of: end, range: from.upperBound..<text.endIndex) else { return nil }
  return String(text[from.upperBound..<to.lowerBound])
}

func withoutComment(_ line: String) -> String {
  var isQuoted = false
  var isEscaped = false
  for index in line.indices {
    let character = line[index]
    if character == "\"", !isEscaped { isQuoted.toggle() }
    isEscaped = isQuoted && character == "\\" && !isEscaped
    if !isQuoted, character == "/", line[index...].hasPrefix("//") {
      return String(line[..<index]).trimmingCharacters(in: .whitespaces)
    }
  }
  return line.trimmingCharacters(in: .whitespaces)
}

private func parseInstruction(_ line: String) -> SilInstruction {
  var text = line
  var results: [Int] = []
  var isTuple = false
  if text.hasPrefix("%") || text.hasPrefix("(%"), let equals = text.range(of: " = ") {
    isTuple = text.hasPrefix("(")
    results = silValues(String(text[..<equals.lowerBound]))
    text = String(text[equals.upperBound...])
  }
  let name = String(text.prefix { $0 != " " })
  return SilInstruction(
    results: results, name: name,
    text: String(text.dropFirst(name.count)).trimmingCharacters(in: .whitespaces),
    isTupleResult: isTuple)
}

extension SilModule {
  mutating func findTaskStarts() {
    startsTasks = functions.values.contains { function in
      !function.isLibrary
        && function.lines.contains { line in
          if line.contains("\"startAsyncLet") { return true }
          guard let start = line.range(of: "function_ref ")?.upperBound else { return false }
          let symbol = String(line[start...].prefix { $0 != " " })
          if case .with? = SilGroupCall(symbol) { return true }
          if case .with? = SilContinuationCall(symbol) { return true }
          if SilStreamCall(symbol) != nil { return true }
          return isSilTaskInit(symbol)
        }
    }
  }

  /// Adds the code of a module that this one imports. A type name that both declare differently is
  /// left out, with the functions that use it, because SIL prints no module with a type.
  mutating func add(_ other: SilModule) {
    dispatch.methods.merge(other.dispatch.methods, uniquingKeysWith: +)
    copies.merge(other.copies) { mine, _ in mine }
    var clashing: Set<String> = []
    for (name, nominal) in other.nominals.declared {
      guard let known = nominals[name] else {
        nominals[name] = nominal
        nominals[name]?.isForeign = true
        continue
      }
      let isSame =
        known.fields.map(\.name) == nominal.fields.map(\.name)
        && known.fields.map(\.type) == nominal.fields.map(\.type)
        && known.cases.map(\.name) == nominal.cases.map(\.name)
      if !isSame { clashing.insert(name) }
    }
    for symbol in other.order {
      guard functions[symbol] == nil, let function = other.functions[symbol] else { continue }
      if !clashing.isEmpty {
        let isAmbiguous = function.lines.contains { line in
          clashing.contains {
            line.contains("$\($0)") || line.contains("#\($0).") || line.contains("<\($0)")
          }
        }
        if isAmbiguous || clashing.contains(where: function.type.contains) { continue }
      }
      function.isForeign = true
      functions[symbol] = function
      order.append(symbol)
    }
    let known = Set(globals.map(\.symbol))
    globals += other.globals.filter { !known.contains($0.symbol) }
    externalNames.merge(other.externalNames) { mine, _ in mine }
  }
}

func parseSil(_ compiled: String) throws -> SilModule {
  let text = silSpelled(compiled, escapesText: true)
  // The compiler's name for what a lazy property keeps isn't one in TLA+.
  let source = text.replacingOccurrences(of: "$__lazy_storage_$_", with: "lazy_storage_")
  var module = SilModule()
  module.nominals["FloatingPointRoundingRule"] = SilNominal(
    kind: .enumeration, name: "FloatingPointRoundingRule",
    cases: [
      "toNearestOrAwayFromZero", "toNearestOrEven", "up", "down", "towardZero", "awayFromZero",
    ]
    .map { ($0, nil) })
  module.nominals["CancellationError"] = SilNominal(kind: .structure, name: "CancellationError")
  for stream in ["AsyncStream", "AsyncThrowingStream"] {
    let name = "\(stream).Continuation.BufferingPolicy"
    module.nominals[name] = SilNominal(
      kind: .enumeration, name: name,
      cases: [("unbounded", nil), ("bufferingOldest", "Int"), ("bufferingNewest", "Int")])
  }
  for library in silLibraryStructs {
    var nominal = SilNominal(kind: .structure, name: library.name, fields: library.fields)
    nominal.generics = library.generics
    module.nominals[library.name] = nominal
  }
  var scope: [String] = []
  /// The modifiers of each property that is a variable.
  var accessedProperties: [String: Set<Substring>] = [:]
  var observedStorage: Set<String> = []
  var ownObservation: Set<String> = []
  var extensionAccess = ""
  var comment = ""
  var isolationNote = ""
  var reference: String?
  var function: SilFunction?
  var global: SilGlobal?
  var isInHeader = true
  var table: String?
  var methods: [String: String] = [:]
  var witnessType: String?
  for raw in source.split(separator: "\n", omittingEmptySubsequences: true) {
    if let current = function {
      if raw.hasPrefix("}") {
        module.functions[current.symbol] = current
        module.order.append(current.symbol)
        function = nil
      } else {
        // On Linux some functions have a readable name only where they are used.
        if reference != nil, let start = raw.range(of: " = function_ref @") {
          let symbol = "@" + raw[start.upperBound...].prefix { $0 != " " }
          module.externalNames[symbol] = module.externalNames[symbol] ?? reference
        }
        reference = nil
        if raw.hasPrefix("  // function_ref ") {
          comment = String(raw.dropFirst(18))
          reference = comment
        }
        current.lines.append(raw)
      }
      continue
    }
    if raw.hasPrefix("// ") || raw.hasPrefix("  // function_ref ") {
      if raw.hasPrefix("// Isolation: ") {
        isolationNote = String(raw.dropFirst(14))
      } else if raw.hasPrefix("// "), !raw.hasPrefix("// %") {
        comment = String(raw.dropFirst(3))
      } else if raw.hasPrefix("  // function_ref ") {
        comment = String(raw.dropFirst(18))
      }
      continue
    }
    let text = withoutComment(String(raw))
    if text.isEmpty { continue }
    let line = isInHeader ? silWithoutBackticks(text) : text
    if line.hasPrefix("sil_vtable "), let type = line.split(separator: " ").dropLast().last {
      table = String(type)
      continue
    }
    if let type = table {
      if line == "}" {
        module.nominals[type]?.methods = methods
        table = nil
        methods = [:]
      } else if let owner = silBetween(line, "#", ".deinit!deallocator") {
        // SIL leaves out the types around a class before its table, but not here.
        table = owner
      } else if let mark = line.firstIndex(of: "#"), let marker = line.range(of: " : @") {
        var method = silMethodKey(line[line.index(after: mark)..<marker.lowerBound])
        while methods[method] != nil { method += silSecondEntry }
        let target = line[line.index(before: marker.upperBound)...].prefix { !$0.isWhitespace }
        methods[method] = String(target)
      }
      continue
    }
    if raw.hasPrefix("sil_witness_table ") {
      isInHeader = false
      if line.hasSuffix("{"), let end = line.range(of: ": ", options: .backwards),
        let type = line[..<end.lowerBound].split(separator: " ").last, !type.contains(">")
      {
        witnessType = String(type)
      }
      if let mark = line.range(of: ": "),
        let type = line[..<mark.lowerBound].split(separator: " ").last,
        let name = line[mark.upperBound...].split(separator: " ").first
      {
        module.dispatch.conformances[String(type.prefix { $0 != "<" }), default: []]
          .insert(String(name))
      }
      continue
    }
    if let type = witnessType {
      if line == "}" {
        witnessType = nil
      } else if line.hasPrefix("method #") {
        module.dispatch.addWitness(line, for: type)
      }
      continue
    }
    if raw.hasPrefix("sil_global ") {
      isInHeader = false
      guard let at = line.range(of: "@"), let colon = line.range(of: " : $") else { continue }
      let symbol = String(line[at.lowerBound..<colon.lowerBound])
      var type = String(line[colon.upperBound...])
      let hasInitializer = type.hasSuffix(" = {")
      if hasInitializer { type = String(type.dropLast(4)) }
      global = SilGlobal(symbol: symbol, name: comment, type: type)
      global?.isConstant = line.contains(" [let] ") && !isSilMutex(type)
      global?.isPrivate = line.hasPrefix("sil_global private ")
      if !hasInitializer, let finished = global {
        module.globals.append(finished)
        global = nil
      }
      continue
    }
    if var current = global {
      if line == "}" {
        module.globals.append(current)
        global = nil
      } else {
        let fixed = line.replacingOccurrences(of: "%initval", with: "%999999")
        current.initializer.append(parseInstruction(fixed))
        global = current
      }
      continue
    }
    if raw.hasPrefix("sil ") {
      isInHeader = false
      guard let colon = line.range(of: " : $") else { throw SilError(description: "SIL: \(line)") }
      let head = String(line[..<colon.lowerBound])
      let symbol = String(
        head[(head.range(of: "@", options: .backwards)?.lowerBound ?? head.endIndex)...])
      let type = String(line[colon.upperBound...])
      if type.hasSuffix(" {") {
        function = SilFunction(
          symbol: symbol, name: comment, isPrivate: head.contains("sil private"),
          isHidden: head.contains("sil hidden"),
          isLibrary: head.contains("_external") || head.contains("sil shared"),
          isGlobalAccessor: head.contains("[global_init]"), type: String(type.dropLast(2)))
        function?.isolationNote = isolationNote
        function?.isThunk = head.contains("thunk]")
      } else {
        module.externalNames[symbol] = comment
      }
      isolationNote = ""
      continue
    }
    if raw.hasPrefix("sil_"), !raw.hasPrefix("sil_stage") { isInHeader = false }
    guard isInHeader else { continue }
    if line.hasPrefix("import ") { module.imports.append(String(line.dropFirst(7))) }
    // Declarations are indented by scope. Deeper lines are the code of a default argument.
    let level = raw.prefix { $0 == " " }.count / 2
    if level == 0 { extensionAccess = "" }
    if level < scope.count { scope.removeLast(scope.count - level) }
    if level > scope.count || line == "}" { continue }
    let owner = scope.filter { !$0.isEmpty }.joined(separator: ".")
    let words = line.split(separator: " ")
    if words.contains("private(set)") || words.contains("fileprivate(set)"),
      let property = line.range(of: "var ")
    {
      let name = line[property.upperBound...].prefix { $0 != ":" && $0 != " " }
      module.protectedSetters.insert((owner.isEmpty ? "" : owner + ".") + name + ".setter")
    }
    if words.contains("public") || words.contains("open") || extensionAccess == "public " {
      if let property = line.range(of: "var ") ?? line.range(of: "let ") {
        let name = line[property.upperBound...].prefix { $0 != ":" && $0 != " " }
        module.publicNames.insert("\(owner).\(name).getter")
      } else if line.contains("subscript(") {
        module.publicNames.insert("\(owner).subscript.getter")
      }
      if !words.contains(where: { $0.hasSuffix("(set)") }) {
        if let property = line.range(of: "var ") {
          let name = line[property.upperBound...].prefix { $0 != ":" && $0 != " " }
          module.publicNames.insert("\(owner).\(name).setter")
        } else if line.contains("subscript(") {
          module.publicNames.insert("\(owner).subscript.setter")
        }
      }
    }
    if let name = declaredProtocol(line) { module.protocols.insert(name) }
    let isStatic = line.contains(" static ")
    if line.contains("@_hasStorage"), isStatic || owner.isEmpty,
      let marker = line.range(of: " var ")
    {
      let modifiers = line[..<marker.lowerBound].split(separator: " ")
      if modifiers.contains(where: { $0.hasPrefix("private") || $0.hasPrefix("fileprivate") }) {
        let name = line[marker.upperBound...].prefix { $0 != ":" }
        module.protectedGlobals.insert(isStatic ? "static \(owner).\(name)" : String(name))
      }
    }
    if let name = declaredName(line).map({ $0.prefix { $0 != "(" } }),
      ["access", "withMutation", "shouldNotifyObservers"].contains(name)
    {
      if isWrittenByObservable(line) {
        module.observationFunctions.insert("\(owner).\(name)")
      } else {
        ownObservation.insert("\(owner).\(name)")
      }
    }
    if line.hasSuffix(") init(initialValue)"),
      let name = silBetween(line, "@storageRestrictions(initializes: ", ")")
    {
      observedStorage.insert("\(owner).\(name)")
    }
    if !isStatic, let property = line.range(of: " var ") {
      let name = line[property.upperBound...].prefix { $0 != ":" }
      accessedProperties["\(owner).\(name)"] = Set(
        line[..<property.lowerBound].split(separator: " "))
    }
    if line.contains("@_hasStorage"), !isStatic {
      let marker = line.contains(" let ") ? " let " : " var "
      if let range = line.range(of: marker),
        let colon = line.range(of: ": ", range: range.upperBound..<line.endIndex)
      {
        var type = String(line[colon.upperBound...]).components(separatedBy: " { ")[0]
        if type.hasSuffix(" {") { type.removeLast(2) }
        let name = String(line[range.upperBound..<colon.lowerBound])
        module.nominals[owner]?.fields.append((name, type))
        if marker == " let " { module.nominals[owner]?.constantFields.insert(name) }
        let modifiers = line[..<range.lowerBound].split(separator: " ")
        if marker == " let "
          || !Set(modifiers).isDisjoint(with: [
            "private", "fileprivate", "private(set)", "fileprivate(set)",
          ])
        {
          module.nominals[owner]?.protectedFields.insert(name)
        }
      }
      // The accessors of a property with observers are listed on lines of their own.
      if line.hasSuffix("{") { scope.append("") }
      continue
    }
    if line.hasSuffix("{") {
      module.recordParents(line, in: scope)
      var name = ""
      for (word, kind) in [
        ("struct ", SilNominal.Kind.structure), ("class ", .object), ("actor ", .object),
        ("enum ", .enumeration),
      ] {
        guard let range = line.range(of: word),
          range.lowerBound == line.startIndex
            || line[line.index(before: range.lowerBound)] == " "
        else { continue }
        name = String(line[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" })
        let full = (scope.filter { !$0.isEmpty } + [name]).joined(separator: ".")
        var nominal = SilNominal(kind: kind, name: full)
        nominal.isFinalClass =
          word == "class " && line[..<range.lowerBound].split(separator: " ").contains("final")
        nominal.isActor = word == "actor "
        nominal.inheritsInits = line.contains("@_inheritsConvenienceInitializers")
        nominal.isObjC = line[..<range.lowerBound].split(separator: " ").contains("@objc")
        let after = line[range.upperBound...].dropFirst(name.count)
        if after.hasPrefix("<"), let clause = silGenericClause(String(after)) {
          nominal.generics = clause
        }
        if kind == .object, let colon = after.range(of: ": ") {
          let parents = silWithoutArguments(String(after[colon.upperBound...]))
          nominal.superclass = String(parents.prefix { $0 != "," && $0 != " " })
        }
        if module.nominals[full] != nil { module.repeatedTypes.insert(full) }
        module.nominals[full] = nominal
        break
      }
      if let range = line.range(of: "extension ") {
        name = String(line[range.upperBound...].prefix { $0 != " " && $0 != ":" })
        extensionAccess = String(line[..<range.lowerBound])
      }
      scope.append(name)
      continue
    }
    let access = ["private", "fileprivate", "internal", "public", "package", "open"]
    let inheritsAccess =
      level == 1 && !extensionAccess.isEmpty
      && !line.split(separator: " ").contains { access.contains(String($0)) }
    let declaration = inheritsAccess ? extensionAccess + line : line
    if line.contains("func ") || line.contains("init") || line.contains("subscript(") {
      module.declarations.append(SilDeclaration(owner: owner, text: declaration))
    }
    if let getter = declaredGetter(declaration) {
      module.getters.append(SilDeclaration(owner: owner, text: getter))
    }
    if declaration.split(separator: " ").contains("public"), let name = declaredName(declaration) {
      module.publicNames.insert(owner.isEmpty ? name : "\(owner).\(name)")
      continue
    }
    if line.hasPrefix("case ") || line.hasPrefix("indirect case ") {
      let text = String(line[(line.range(of: "case ")?.upperBound ?? line.startIndex)...])
      for item in silSplit(text) {
        let name = String(item.prefix { $0 != "(" && $0 != " " })
        let payload = item.contains("(") ? silBetween(item, "(", ")") : nil
        module.nominals[owner]?.cases.append((name, payload))
      }
    }
  }
  module.observationFunctions.subtract(ownObservation)
  module.nameObservedStorage(accessedProperties, storage: observedStorage)
  module.inheritFields()
  module.adaptConvertedFunctions()
  module.findObjectKeys()
  module.findSequenceFunctions()
  if text.contains("= keypath $") { module.listKeyPathFields() }
  return module
}
