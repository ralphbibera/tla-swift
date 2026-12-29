/// tla-ts src/tlc/order.ts, lines 39-130, 280-365, 390-462, 531-543, 640-643 and 683-687: the types and the two tables

enum OrderSymbolKind { case builtin, constant, variable, definition, theorem, module }

struct SymbolEntry {
  let key: String
  let name: String
  let hash: Int
  let kind: OrderSymbolKind
  let isLocal: Bool
}

/// createSymbolTable: java.util.Hashtable with the order in which it gives its entries.
final class SymbolTable {
  private var capacity = 11
  private var heads: [Int]
  private var next: [Int] = []
  private var threshold = 8
  private(set) var inserted: [SymbolEntry] = []
  var ownStart = 0
  var hasLocal = false
  var isNested = false

  init() {
    heads = Array(repeating: -1, count: capacity)
  }

  private func rehash() {
    let newCapacity = capacity * 2 + 1
    var newHeads = Array(repeating: -1, count: newCapacity)
    for bucket in stride(from: capacity - 1, through: 0, by: -1) {
      var current = heads[bucket]
      while current != -1 {
        let after = next[current]
        let target = inserted[current].hash % newCapacity
        next[current] = newHeads[target]
        newHeads[target] = current
        current = after
      }
    }
    capacity = newCapacity
    heads = newHeads
    threshold = capacity * 3 / 4
  }

  func put(_ entry: SymbolEntry) {
    var bucket = entry.hash % capacity
    var current = heads[bucket]
    while current != -1 {
      if inserted[current].hash == entry.hash && inserted[current].key == entry.key { return }
      current = next[current]
    }
    let index = inserted.count
    if index >= threshold {
      rehash()
      bucket = entry.hash % capacity
    }
    next.append(heads[bucket])
    heads[bucket] = index
    inserted.append(entry)
    if entry.isLocal { hasLocal = true }
  }

  /// The clone starts with ownStart 0 and without hasLocal and isNested, as in tla-ts.
  func clone() -> SymbolTable {
    let table = SymbolTable()
    table.capacity = capacity
    table.heads = heads
    table.next = next
    table.threshold = threshold
    table.inserted = inserted
    return table
  }

  func enumerate() -> [SymbolEntry] {
    var entries: [SymbolEntry] = []
    entries.reserveCapacity(inserted.count)
    for bucket in stride(from: capacity - 1, through: 0, by: -1) {
      var current = heads[bucket]
      while current != -1 {
        entries.append(inserted[current])
        current = next[current]
      }
    }
    return entries
  }
}

/// A part of a module's tokens. Every read outside the part gives nil.
struct TokenList {
  private let tokens: [Token]
  private let start: Int
  let length: Int

  init(_ tokens: [Token]) {
    self.init(tokens, 0, tokens.count)
  }

  private init(_ tokens: [Token], _ start: Int, _ length: Int) {
    self.tokens = tokens
    self.start = start
    self.length = length
  }

  func getKind(_ index: Int) -> TokenKind? {
    index >= 0 && index < length ? tokens[start + index].kind : nil
  }

  /// SANY interns a module's header through MODULE, and each line of dashes or equal signs, as written.
  func getText(_ index: Int) -> String? {
    guard index >= 0 && index < length else { return nil }
    let token = tokens[start + index]
    return token.kind == .separator || token.kind == .moduleEnd
      ? token.spelling ?? token.text : token.text
  }

  func getLine(_ index: Int) -> Int { tokens[start + index].line }

  func getColumn(_ index: Int) -> Int { tokens[start + index].column }

  func slice(_ start: Int, _ end: Int) -> TokenList {
    TokenList(tokens, self.start + start, end - start)
  }
}

struct ModuleRange {
  let start: Int
  let end: Int
}

/// ModuleText of order.ts.
struct ModuleText {
  let tokens: TokenList
  let ranges: OrderedMap<String, ModuleRange>
  let getModule: () throws -> Module
}

/// `string | Module`
enum ModuleSource {
  case text(String)
  case module(Module)
}

typealias ModuleLoader = (_ name: String) throws -> String?

/// ParsedModule and ModuleFile; text and loaded are nil for a nested module.
final class ParsedModule {
  let tokens: TokenList
  let start: Int
  let end: Int
  let isNested: Bool
  let isTreeOnly: Bool
  let isStandard: Bool
  let getModule: () throws -> Module
  let text: String?
  let loaded: String?

  init(
    tokens: TokenList, start: Int, end: Int, isNested: Bool, isTreeOnly: Bool, isStandard: Bool,
    getModule: @escaping () throws -> Module, text: String?, loaded: String?
  ) {
    self.tokens = tokens
    self.start = start
    self.end = end
    self.isNested = isNested
    self.isTreeOnly = isTreeOnly
    self.isStandard = isStandard
    self.getModule = getModule
    self.text = text
    self.loaded = loaded
  }
}

/// What createModuleSet returns. Its functions are in OrderModules.swift.
final class ModuleSet {
  let source: ModuleSource
  let loadModule: ModuleLoader?
  let parsedSources: OrderedMap<String, ParsedSource>
  let files = OrderedMap<String, ParsedModule>()
  let nestedModules = OrderedMap<String, ParsedModule>()

  init(
    _ source: ModuleSource, _ loadModule: ModuleLoader?,
    _ parsedSources: OrderedMap<String, ParsedSource>
  ) {
    self.source = source
    self.loadModule = loadModule
    self.parsedSources = parsedSources
  }
}

/// ModuleUnit of order.ts: exactly one of entry and apply is there.
struct OrderUnit {
  let location: SourceLocation
  var entry: SymbolEntry? = nil
  var apply: ((_ table: SymbolTable) throws -> Void)? = nil
}

/// What createContexts returns. Its functions are in OrderContexts.swift.
final class OrderContexts {
  let modules: ModuleSet
  let contexts = OrderedMap<String, SymbolTable>()

  init(_ modules: ModuleSet) { self.modules = modules }
}

final class ModuleReferences {
  let key: String
  let unit: String?
  var extends: [String]
  var instances: [String]
  var inner: [ModuleReferences] = []
  /// Shared by a module and the modules inside it.
  let allExtends: OrderedSet<String>

  init(
    key: String, unit: String?, extends: [String], instances: [String],
    allExtends: OrderedSet<String>
  ) {
    self.key = key
    self.unit = unit
    self.extends = extends
    self.instances = instances
    self.allExtends = allExtends
  }
}

/// The interface TlcOrder. Its functions are in Order.swift.
final class TlcOrder {
  let source: ModuleSource
  let modules: ModuleSet
  let contexts: OrderContexts

  init(_ source: ModuleSource, _ modules: ModuleSet) {
    self.source = source
    self.modules = modules
    contexts = OrderContexts(modules)
  }
}

/// BUILTIN_ENTRIES
let builtinEntries: [SymbolEntry] = sanyBuiltins.reversed().map {
  createEntry($0, .builtin, false)
}
