/// tla-ts src/module-view.ts
import Foundation

struct ModuleTexts {
  let parsed: [String]
  let strings: [String]
}

struct ModuleViewPreparedFacts {
  var row: [UInt32]
  var names: [String]
  var edgeFlags: [UInt8]
  var owners: [Int32]
  var letParents: [Int32]
  var letEffects: [UInt32]
  var isWide: Bool
}

protocol ModuleViewLetOwners: AnyObject {
  func has(_ definition: Definition) -> Bool
  func get(_ definition: Definition) -> Definition?
  func set(_ definition: Definition, _ owner: Definition)
}

final class ViewLevels {
  private final class LazyCache {
    let source: ViewLevels
    let positions: [Int32]
    var cache: [OperatorLevels?]
    var isDecoded: [UInt8]

    init(source: ViewLevels, positions: [Int32]) {
      self.source = source
      self.positions = positions
      cache = [OperatorLevels?](repeating: nil, count: positions.count)
      isDecoded = [UInt8](repeating: 0, count: positions.count)
    }
  }

  private enum Storage {
    case eager([OperatorLevels?])
    case lazy(LazyCache)
  }

  let isLazy: Bool
  private let storage: Storage

  init(_ levels: [OperatorLevels?]) {
    isLazy = false
    storage = .eager(levels)
  }

  init(source: ViewLevels, positions: [Int32]) {
    isLazy = true
    storage = .lazy(LazyCache(source: source, positions: positions))
  }

  var count: Int {
    switch storage {
    case .eager(let levels): return levels.count
    case .lazy(let state): return state.positions.count
    }
  }

  subscript(_ index: Int) -> OperatorLevels? {
    switch storage {
    case .eager(let levels):
      return levels[index]
    case .lazy(let state):
      if state.isDecoded[index] == 0 {
        state.isDecoded[index] = 1
        state.cache[index] = state.source[Int(state.positions[index])]
      }
      return state.cache[index]
    }
  }
}

final class ViewValues {
  private enum Storage {
    case direct(OrderedMap<ObjectIdentifier, Value>)
    case view(
      originals: [(key: Definition, original: Definition)],
      positions: [ObjectIdentifier: Int],
      source: ViewValues
    )
  }

  private let storage: Storage

  init(_ values: OrderedMap<ObjectIdentifier, Value>) {
    storage = .direct(values)
  }

  init(
    originals: [(key: Definition, original: Definition)],
    source: ViewValues
  ) {
    var positions: [ObjectIdentifier: Int] = [:]
    positions.reserveCapacity(originals.count)
    for (index, entry) in originals.enumerated() {
      positions[ObjectIdentifier(entry.key)] = index
    }
    storage = .view(originals: originals, positions: positions, source: source)
  }

  var size: Int {
    switch storage {
    case .direct(let map): return map.size
    case .view(let originals, _, _): return originals.count
    }
  }

  func has(_ definition: Definition) -> Bool {
    switch storage {
    case .direct(let map):
      return map.has(ObjectIdentifier(definition))
    case .view(_, let positions, _):
      return positions[ObjectIdentifier(definition)] != nil
    }
  }

  func get(_ definition: Definition) -> Value? {
    switch storage {
    case .direct(let map):
      return map.get(ObjectIdentifier(definition))
    case .view(let originals, let positions, let source):
      guard let position = positions[ObjectIdentifier(definition)] else { return nil }
      return source.get(originals[position].original)
    }
  }

  private func getAll() -> [(key: Definition, value: Value)] {
    switch storage {
    case .direct:
      return []
    case .view(let originals, _, let source):
      var all: [(key: Definition, value: Value)] = []
      all.reserveCapacity(originals.count)
      for entry in originals {
        if let value = source.get(entry.original) {
          all.append((entry.key, value))
        }
      }
      return all
    }
  }

  func forEach(_ callback: (Value, Definition, ViewValues) -> Void) {
    for entry in getAll() { callback(entry.value, entry.key, self) }
  }

  func entries() -> [(key: Definition, value: Value)] { getAll() }

  func keys() -> [Definition] {
    switch storage {
    case .direct: return []
    case .view(let originals, _, _): return originals.map(\.key)
    }
  }

  func values() -> [Value] { getAll().map(\.value) }
}

private final class LazyModuleText {
  private let build: () -> String
  private var built: String?

  init(_ build: @escaping () -> String) {
    self.build = build
  }

  func get() -> String {
    if let built { return built }
    let text = build()
    built = text
    return text
  }
}

struct ModuleViewPreparedModule {
  var name: String
  private var storedText: String
  private let lazyText: LazyModuleText?
  var tokens: [Token]
  var module: Module
  var levels: ViewLevels?
  var texts: ModuleTexts?
  var values: ViewValues?
  var valueOrder: ValueOrder?
  var facts: OrderedMap<String, ModuleViewPreparedFacts>?
  var letOwners: ModuleViewLetOwners?
  var hasLetInstances: Bool?
  var hasRuntimeVariables: Bool?
  var viewTables: ViewTables?

  var text: String {
    get { lazyText?.get() ?? storedText }
    set { storedText = newValue }
  }

  init(
    name: String,
    text: String,
    tokens: [Token],
    module: Module,
    levels: ViewLevels? = nil,
    texts: ModuleTexts? = nil,
    values: ViewValues? = nil,
    valueOrder: ValueOrder? = nil,
    facts: OrderedMap<String, ModuleViewPreparedFacts>? = nil,
    letOwners: ModuleViewLetOwners? = nil,
    hasLetInstances: Bool? = nil,
    hasRuntimeVariables: Bool? = nil,
    viewTables: ViewTables? = nil
  ) {
    self.name = name
    self.storedText = text
    self.lazyText = nil
    self.tokens = tokens
    self.module = module
    self.levels = levels
    self.texts = texts
    self.values = values
    self.valueOrder = valueOrder
    self.facts = facts
    self.letOwners = letOwners
    self.hasLetInstances = hasLetInstances
    self.hasRuntimeVariables = hasRuntimeVariables
    self.viewTables = viewTables
  }

  fileprivate init(
    name: String,
    buildText: @escaping () -> String,
    tokens: [Token],
    module: Module,
    levels: ViewLevels?,
    texts: ModuleTexts?,
    values: ViewValues?,
    valueOrder: ValueOrder?,
    facts: OrderedMap<String, ModuleViewPreparedFacts>?,
    letOwners: ModuleViewLetOwners?,
    hasLetInstances: Bool?,
    hasRuntimeVariables: Bool?,
    viewTables: ViewTables?
  ) {
    self.name = name
    self.storedText = ""
    self.lazyText = LazyModuleText(buildText)
    self.tokens = tokens
    self.module = module
    self.levels = levels
    self.texts = texts
    self.values = values
    self.valueOrder = valueOrder
    self.facts = facts
    self.letOwners = letOwners
    self.hasLetInstances = hasLetInstances
    self.hasRuntimeVariables = hasRuntimeVariables
    self.viewTables = viewTables
  }
}

struct ViewTables {
  let nameIds: OrderedMap<String, Int>
  let prefixBits: [UInt32]
  let minNameLen: Int
  let maxNameLen: Int
  let nameUnitOffsets: [Int32]
  let nameUnitData: [Int32]
  let unitNameOffsets: [Int32]
  let unitNameData: [Int32]
  let unitReadOffsets: [Int32]
  let unitReadData: [Int32]
  let rootReadIds: [Int32]
  let lineUnits: [Int32]
  let unitStarts: [Int32]
  let unitTextsInOrder: [ModuleTexts]?
  let unitTokenStarts: [Int32]
  let isStoodIn: [UInt8]
}

private let standInSource =
  "---- MODULE StandIn ----\nStandIn == CHOOSE value \\in {} : TRUE\n===="

private func withBody(_ definition: Definition, _ body: Expression) -> Definition {
  let copy = Definition(
    kind: definition.kind,
    name: definition.name,
    body: body,
    isLocal: definition.isLocal,
    isRecursive: definition.isRecursive,
    location: definition.location
  )
  copy.sourceName = definition.sourceName
  copy.params = definition.params
  copy.bodyRange = definition.bodyRange
  copy.head = definition.head
  copy.theoremRange = definition.theoremRange
  copy.bounds = definition.bounds
  copy.isSelfReferential = definition.isSelfReferential
  copy.statement = definition.statement
  copy.isLetSubstitute = definition.isLetSubstitute
  copy.standardDefinition = definition.standardDefinition
  return copy
}

private func copyUnitWithDefinition(_ unit: ModuleUnit, _ definition: Definition) -> ModuleUnit {
  let copy = ModuleUnit(kind: unit.kind, location: unit.location)
  copy.declarations = unit.declarations
  copy.definition = definition
  copy.instance = unit.instance
  copy.assumption = unit.assumption
  copy.theorem = unit.theorem
  copy.use = unit.use
  copy.module = unit.module
  return copy
}

private func isWideToken(_ text: String) -> Bool {
  if text == "JsonDeserialize" || text == "ndJsonDeserialize" { return true }
  for unit in text.utf16 where unit >= 0x0100 {
    return true
  }
  return false
}

private func isAsciiWord(_ unit: UInt16) -> Bool {
  (unit >= 0x41 && unit <= 0x5A)
    || (unit >= 0x61 && unit <= 0x7A)
    || (unit >= 0x30 && unit <= 0x39)
    || unit == 0x5F
}

private func isJsWhitespace(_ unit: UInt16) -> Bool {
  switch unit {
  case 0x0009, 0x000A, 0x000B, 0x000C, 0x000D, 0x0020, 0x00A0, 0x1680,
    0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
    return true
  default:
    return false
  }
}

private func splitNewlines(_ text: String) -> [[UInt16]] {
  let units = Array(text.utf16)
  var lines: [[UInt16]] = []
  var start = 0
  for index in 0..<units.count where units[index] == 0x000A {
    lines.append(Array(units[start..<index]))
    start = index + 1
  }
  lines.append(Array(units[start..<units.count]))
  return lines
}

private func joinNewlines(_ lines: ArraySlice<[UInt16]>) -> String {
  var units: [UInt16] = []
  var isFirst = true
  for line in lines {
    if !isFirst { units.append(0x000A) }
    isFirst = false
    units.append(contentsOf: line)
  }
  return String(decoding: units, as: UTF16.self)
}

func getReadNames(_ text: String) -> [String] {
  let units = Array(text.utf16)
  var names: [String] = []
  var index = 0
  while index < units.count {
    if isAsciiWord(units[index]) {
      let start = index
      index += 1
      while index < units.count && isAsciiWord(units[index]) {
        index += 1
      }
      let first = units[start]
      if first >= 0x41 && first <= 0x5A {
        names.append(String(decoding: units[start..<index], as: UTF16.self))
      }
    } else {
      index += 1
    }
  }
  return names
}

private func getUnitNames(_ unit: ModuleUnit) -> [String] {
  switch unit.kind {
  case .definition:
    return unit.definition.map { [$0.name] } ?? []
  case .recursive:
    return unit.declarations.map(\.name)
  default:
    return []
  }
}

private func getModuleView(_ module: Module, _ isKept: (SourceLocation) -> Bool) -> Module {
  let copy = Module(name: module.name, location: module.location)
  copy.modules = module.modules.filter { isKept($0.location) }
  copy.extends = module.extends
  copy.extendsRanges = module.extendsRanges
  copy.constants = module.constants.filter { isKept($0.location) }
  copy.variables = module.variables.filter { isKept($0.location) }
  copy.definitions = module.definitions.filter { isKept($0.location) }
  copy.instances = module.instances.filter { isKept($0.location) }
  copy.assumptions = module.assumptions.filter { isKept($0.location) }
  copy.theorems = module.theorems.filter { isKept($0.location) }
  copy.uses = module.uses.filter { isKept($0.location) }
  copy.units = module.units.filter { isKept(getModuleUnitLocation($0)) }
  copy.hasRecursiveLet = module.hasRecursiveLet
  copy.recordFields = module.recordFields
  return copy
}

private func getDistinctUnitTexts(_ tokens: [Token]) -> ModuleTexts {
  let list = TokenList(tokens)
  let parsedSet = OrderedSet<String>()
  for item in getTokenTexts(list) { parsedSet.add(item) }
  let stringSet = OrderedSet<String>()
  for item in getStrings(list) { stringSet.add(item) }
  return ModuleTexts(parsed: parsedSet.items, strings: stringSet.items)
}

private func packIntArrays(_ lists: [[Int]]) -> (offsets: [Int32], data: [Int32]) {
  var offsets = [Int32](repeating: 0, count: lists.count + 1)
  var total = 0
  for index in 0..<lists.count {
    offsets[index] = Int32(total)
    total += lists[index].count
  }
  offsets[lists.count] = Int32(total)
  var data = [Int32](repeating: 0, count: total)
  for index in 0..<lists.count {
    let base = Int(offsets[index])
    let list = lists[index]
    for inner in 0..<list.count {
      data[base + inner] = Int32(list[inner])
    }
  }
  return (offsets, data)
}

func getViewTables(_ prepared: ModuleViewPreparedModule) throws -> ViewTables {
  let moduleLines = splitNewlines(prepared.text)
  var firstColumns = [Int32](repeating: -1, count: moduleLines.count)
  var reverseIndex = prepared.tokens.count - 1
  while reverseIndex >= 0 {
    let token = prepared.tokens[reverseIndex]
    firstColumns[token.line - 1] = Int32(token.column)
    reverseIndex -= 1
  }
  func isCleanStart(_ line: Int) -> Bool {
    let units = moduleLines[line]
    let rawEnd = Int(firstColumns[line]) - 1
    let end = rawEnd < 0 ? max(0, units.count + rawEnd) : min(units.count, rawEnd)
    for index in 0..<end where !isJsWhitespace(units[index]) {
      return false
    }
    return true
  }
  let unitStartNames = OrderedMap<Int, [String]>()
  unitStartNames.set(0, [])
  var lastStart = 0
  func addUnitStart(_ line: Int, _ names: [String]) {
    let start = isCleanStart(line) ? line : lastStart
    if start > lastStart { lastStart = start }
    if var existing = unitStartNames.get(start) {
      for name in names { existing.append(name) }
      unitStartNames.set(start, existing)
      return
    }
    unitStartNames.set(start, names)
  }
  for unit in prepared.module.units {
    addUnitStart(getModuleUnitLocation(unit).line - 1, getUnitNames(unit))
  }
  if let lastToken = prepared.tokens.last {
    addUnitStart(lastToken.line - 1, [])
  }
  let units = try ArraySort.sort(unitStartNames.entries) { left, right in
    left.key < right.key ? -1 : left.key > right.key ? 1 : 0
  }
  let unitStarts = units.map { Int32($0.key) }
  let unitNames = units.map(\.value)
  let nameIds = OrderedMap<String, Int>()
  var prefixBits = [UInt32](repeating: 0, count: 128)
  var minNameLen = Int.max
  var maxNameLen = 0
  var nameUnits: [[Int]] = []
  for position in 0..<unitNames.count {
    for name in unitNames[position] {
      if let id = nameIds.get(name) {
        nameUnits[id].append(position)
      } else {
        nameIds.set(name, nameUnits.count)
        nameUnits.append([position])
        let codeUnits = Array(name.utf16)
        let len = codeUnits.count
        if len < minNameLen { minNameLen = len }
        if len > maxNameLen { maxNameLen = len }
        if len > 0 {
          let c0 = codeUnits[0]
          let c1: UInt16 = len > 1 ? codeUnits[1] : 0
          if c0 < 128 && c1 < 128 {
            let bitIndex = Int(((c0 & 63) << 6) | (c1 & 63))
            prefixBits[bitIndex >> 5] |= UInt32(1) << (bitIndex & 31)
          }
        }
      }
    }
  }
  var seen = [UInt8](repeating: 0, count: nameIds.size)
  func getNameIds(_ names: [String]) -> [Int] {
    var ids: [Int] = []
    for name in names {
      guard let id = nameIds.get(name), seen[id] != 1 else { continue }
      seen[id] = 1
      ids.append(id)
    }
    for id in ids { seen[id] = 0 }
    return ids
  }
  let unitNameIds = unitNames.map(getNameIds)
  var unitReadIds = [[Int]](repeating: [], count: unitStarts.count)
  var rootReadIds: [Int32] = []
  var isRootRead = [UInt8](repeating: 0, count: nameIds.size)
  var lineUnits = [Int32](repeating: 0, count: moduleLines.count)
  var unitTokenStarts = [Int32](repeating: 0, count: unitStarts.count + 1)
  let recursivePrefix: [UInt16] = Array("RECURSIVE ".utf16)
  var tokenIndex = 0
  for position in 0..<unitStarts.count {
    let start = Int(unitStarts[position])
    let end = position + 1 < unitStarts.count ? Int(unitStarts[position + 1]) : moduleLines.count
    for line in start..<end {
      lineUnits[line] = Int32(position)
    }
    let startLine = moduleLines[start]
    let isRecursiveLine =
      startLine.count >= recursivePrefix.count
      && startLine[0..<recursivePrefix.count].elementsEqual(recursivePrefix)
    let reads: [Int] =
      isRecursiveLine
      ? []
      : getNameIds(getReadNames(joinNewlines(moduleLines[start..<end])))
    unitReadIds[position] = reads
    if unitNames[position].isEmpty {
      for id in reads where isRootRead[id] != 1 {
        isRootRead[id] = 1
        rootReadIds.append(Int32(id))
      }
    }
    while tokenIndex < prepared.tokens.count && prepared.tokens[tokenIndex].line <= end {
      tokenIndex += 1
    }
    unitTokenStarts[position + 1] = Int32(tokenIndex)
  }
  let values = prepared.values ?? ViewValues(OrderedMap())
  let unitTextsInOrder: [ModuleTexts]?
  if values.size > 0 && prepared.texts != nil {
    unitTextsInOrder = nil
  } else {
    var collected: [ModuleTexts] = []
    collected.reserveCapacity(unitNames.count)
    for unit in 0..<unitNames.count {
      let from = Int(unitTokenStarts[unit])
      let to = Int(unitTokenStarts[unit + 1])
      collected.append(getDistinctUnitTexts(Array(prepared.tokens[from..<to])))
    }
    unitTextsInOrder = collected
  }
  let definitions = OrderedMap<String, Definition>()
  for definition in prepared.module.definitions {
    definitions.set(definition.name, definition)
  }
  var isStoodIn = [UInt8](repeating: 0, count: unitNames.count)
  for position in 0..<unitNames.count {
    let names = unitNames[position]
    if names.isEmpty { continue }
    let allZeroArgValues = names.allSatisfy { name in
      guard let definition = definitions.get(name) else { return false }
      return definition.kind == .operatorDef && definition.params.isEmpty && values.has(definition)
    }
    if !allZeroArgValues { continue }
    let from = Int(unitTokenStarts[position])
    let to = Int(unitTokenStarts[position + 1])
    var hasWide = false
    for index in from..<to where isWideToken(prepared.tokens[index].text) {
      hasWide = true
      break
    }
    if !hasWide {
      isStoodIn[position] = 1
      unitReadIds[position] = []
    }
  }
  let packedNameUnits = packIntArrays(nameUnits)
  let packedUnitNames = packIntArrays(unitNameIds)
  let packedUnitReads = packIntArrays(unitReadIds)
  return ViewTables(
    nameIds: nameIds,
    prefixBits: prefixBits,
    minNameLen: minNameLen,
    maxNameLen: maxNameLen,
    nameUnitOffsets: packedNameUnits.offsets,
    nameUnitData: packedNameUnits.data,
    unitNameOffsets: packedUnitNames.offsets,
    unitNameData: packedUnitNames.data,
    unitReadOffsets: packedUnitReads.offsets,
    unitReadData: packedUnitReads.data,
    rootReadIds: rootReadIds,
    lineUnits: lineUnits,
    unitStarts: unitStarts,
    unitTextsInOrder: unitTextsInOrder,
    unitTokenStarts: unitTokenStarts,
    isStoodIn: isStoodIn
  )
}

private let bloomWords = 1024
private let bloomMask: UInt32 = UInt32((bloomWords << 5) - 1)

private func buildNameBloom(_ nameIds: OrderedMap<String, Int>) -> [UInt32] {
  var bits = [UInt32](repeating: 0, count: bloomWords)
  for entry in nameIds.entries {
    let units = Array(entry.key.utf16)
    let len = units.count
    let len32 = UInt32(truncatingIfNeeded: len)
    let c0: UInt32 = len > 0 ? UInt32(units[0]) : 0
    let c1: UInt32 = len > 1 ? UInt32(units[1]) : 0
    let cLast: UInt32 = len > 0 ? UInt32(units[len - 1]) : 0
    let cMid: UInt32 = len > 2 ? UInt32(units[len >> 1]) : 0
    let h1 =
      ((len32 ^ (c0 << 7) ^ (cLast << 14)) &* 0x9e37_79b1)
      ^ ((c1 ^ (cMid << 8)) &* 0x85eb_ca6b)
    let h2 =
      ((cLast ^ (c1 << 6) ^ (len32 << 13)) &* 0xc2b2_ae35)
      ^ ((c0 ^ (cMid << 9)) &* 0x27d4_eb2f)
    let b1 = Int(h1 & bloomMask)
    let b2 = Int(h2 & bloomMask)
    bits[b1 >> 5] |= UInt32(1) << (b1 & 31)
    bits[b2 >> 5] |= UInt32(1) << (b2 & 31)
  }
  return bits
}

private func getKeptUnits(
  _ tables: ViewTables,
  _ bloomBits: [UInt32],
  _ names: [String],
  _ leaves: [String]
) -> [UInt8] {
  let nameIds = tables.nameIds
  let nameCount = nameIds.size
  var isLeaf = [UInt8](repeating: 0, count: nameCount)
  for leaf in leaves {
    if let id = nameIds.get(leaf) { isLeaf[id] = 1 }
  }
  var keptNames = [UInt8](repeating: 0, count: nameCount)
  var pending = [Int32](repeating: 0, count: nameCount)
  var pendingTop = 0
  let minNameLen = tables.minNameLen
  let maxNameLen = tables.maxNameLen
  for name in names {
    let units = Array(name.utf16)
    let len = units.count
    if len < minNameLen || len > maxNameLen { continue }
    let len32 = UInt32(truncatingIfNeeded: len)
    let c0 = UInt32(units[0])
    let c1: UInt32 = len > 1 ? UInt32(units[1]) : 0
    let cLast = UInt32(units[len - 1])
    let cMid: UInt32 = len > 2 ? UInt32(units[len >> 1]) : 0
    let h1 =
      ((len32 ^ (c0 << 7) ^ (cLast << 14)) &* 0x9e37_79b1)
      ^ ((c1 ^ (cMid << 8)) &* 0x85eb_ca6b)
    let b1 = Int(h1 & bloomMask)
    if (bloomBits[b1 >> 5] & (UInt32(1) << (b1 & 31))) == 0 { continue }
    let h2 =
      ((cLast ^ (c1 << 6) ^ (len32 << 13)) &* 0xc2b2_ae35)
      ^ ((c0 ^ (cMid << 9)) &* 0x27d4_eb2f)
    let b2 = Int(h2 & bloomMask)
    if (bloomBits[b2 >> 5] & (UInt32(1) << (b2 & 31))) == 0 { continue }
    if let id = nameIds.get(name), keptNames[id] == 0 {
      keptNames[id] = 1
      if isLeaf[id] == 0 {
        pending[pendingTop] = Int32(id)
        pendingTop += 1
      }
    }
  }
  let rootReadIds = tables.rootReadIds
  for index in 0..<rootReadIds.count {
    let id = Int(rootReadIds[index])
    if keptNames[id] == 0 {
      keptNames[id] = 1
      if isLeaf[id] == 0 {
        pending[pendingTop] = Int32(id)
        pendingTop += 1
      }
    }
  }
  let nameUnitOffsets = tables.nameUnitOffsets
  let nameUnitData = tables.nameUnitData
  let unitReadOffsets = tables.unitReadOffsets
  let unitReadData = tables.unitReadData
  let unitNameOffsets = tables.unitNameOffsets
  let unitNameData = tables.unitNameData
  var keptUnits = [UInt8](repeating: 0, count: unitNameOffsets.count - 1)
  while pendingTop > 0 {
    pendingTop -= 1
    let name = Int(pending[pendingTop])
    let end = Int(nameUnitOffsets[name + 1])
    for position in Int(nameUnitOffsets[name])..<end {
      let unit = Int(nameUnitData[position])
      if keptUnits[unit] == 1 { continue }
      keptUnits[unit] = 1
      let readEnd = Int(unitReadOffsets[unit + 1])
      for read in Int(unitReadOffsets[unit])..<readEnd {
        let readId = Int(unitReadData[read])
        if keptNames[readId] == 0 {
          keptNames[readId] = 1
          if isLeaf[readId] == 0 {
            pending[pendingTop] = Int32(readId)
            pendingTop += 1
          }
        }
      }
    }
  }
  for unit in 0..<keptUnits.count {
    if keptUnits[unit] == 1 { continue }
    let start = Int(unitNameOffsets[unit])
    let end = Int(unitNameOffsets[unit + 1])
    if start == end {
      keptUnits[unit] = 1
      continue
    }
    for position in start..<end where keptNames[Int(unitNameData[position])] == 1 {
      keptUnits[unit] = 1
      break
    }
  }
  return keptUnits
}

func createModuleView(_ prepared: ModuleViewPreparedModule) throws
  -> ([String], [String]) throws -> ModuleViewPreparedModule
{
  let standInBody = try parseModule(standInSource).definitions[0].body
  let tables = try prepared.viewTables ?? getViewTables(prepared)
  let isStoodIn = tables.isStoodIn
  let lineUnits = tables.lineUnits
  let standIns = OrderedMap<ObjectIdentifier, Definition>()
  for definition in prepared.module.definitions
  where definition.kind == .operatorDef
    && isStoodIn[Int(lineUnits[definition.location.line - 1])] == 1
  {
    standIns.set(ObjectIdentifier(definition), withBody(definition, standInBody))
  }
  func getStandIn(_ definition: Definition) -> Definition {
    standIns.get(ObjectIdentifier(definition)) ?? definition
  }
  let module = Module(name: prepared.module.name, location: prepared.module.location)
  module.modules = prepared.module.modules
  module.extends = prepared.module.extends
  module.extendsRanges = prepared.module.extendsRanges
  module.constants = prepared.module.constants
  module.variables = prepared.module.variables
  module.definitions = prepared.module.definitions.map(getStandIn)
  module.instances = prepared.module.instances
  module.assumptions = prepared.module.assumptions
  module.theorems = prepared.module.theorems
  module.uses = prepared.module.uses
  module.units = prepared.module.units.map { unit in
    guard unit.kind == .definition, let definition = unit.definition else { return unit }
    return copyUnitWithDefinition(unit, getStandIn(definition))
  }
  module.hasRecursiveLet = prepared.module.hasRecursiveLet
  module.recordFields = prepared.module.recordFields
  let unitTextsInOrder = tables.unitTextsInOrder
  let allTexts =
    prepared.texts
    ?? ModuleTexts(
      parsed: (unitTextsInOrder ?? []).flatMap(\.parsed),
      strings: (unitTextsInOrder ?? []).flatMap(\.strings)
    )
  let values = prepared.values ?? ViewValues(OrderedMap())
  let unitTokenStarts = tables.unitTokenStarts
  var splitUnits: (texts: [String], blanks: [String])?
  func buildText(_ keptUnits: [UInt8]) -> String {
    let resolved: (texts: [String], blanks: [String])
    if let existing = splitUnits {
      resolved = existing
    } else {
      let lines = splitNewlines(prepared.text)
      var texts: [String] = []
      var blanks: [String] = []
      texts.reserveCapacity(tables.unitStarts.count)
      blanks.reserveCapacity(tables.unitStarts.count)
      for unit in 0..<tables.unitStarts.count {
        let start = Int(tables.unitStarts[unit])
        let end =
          unit + 1 < tables.unitStarts.count ? Int(tables.unitStarts[unit + 1]) : lines.count
        texts.append(joinNewlines(lines[start..<end]))
        blanks.append(String(repeating: "\n", count: max(0, end - start - 1)))
      }
      resolved = (texts, blanks)
      splitUnits = resolved
    }
    var parts = [String](repeating: "", count: keptUnits.count)
    for unit in 0..<keptUnits.count {
      parts[unit] = keptUnits[unit] == 1 ? resolved.texts[unit] : resolved.blanks[unit]
    }
    return parts.joined(separator: "\n")
  }
  var valueDefinitions: [Definition] = []
  for definition in prepared.module.definitions where values.has(definition) {
    valueDefinitions.append(definition)
  }
  func getValues(_ isKept: (SourceLocation) -> Bool) -> ViewValues {
    var originals: [(key: Definition, original: Definition)] = []
    for definition in valueDefinitions where isKept(definition.location) {
      originals.append((getStandIn(definition), definition))
    }
    return ViewValues(originals: originals, source: values)
  }
  let facts = prepared.facts
  let letOwners = prepared.letOwners
  let hasValues = values.size > 0
  let hasTokens = !prepared.tokens.isEmpty
  let name = prepared.name
  let sourceLevels = prepared.levels
  let isLazyLevels = sourceLevels?.isLazy ?? false
  let hasLetInstances = prepared.hasLetInstances
  let hasRuntimeVariables = prepared.hasRuntimeVariables
  let valueOrder = prepared.valueOrder
  let sourceTokens = prepared.tokens
  var bloomBits: [UInt32]?
  return { names, leaves in
    let resolvedBloom: [UInt32]
    if let existing = bloomBits {
      resolvedBloom = existing
    } else {
      let built = buildNameBloom(tables.nameIds)
      bloomBits = built
      resolvedBloom = built
    }
    let keptUnits = getKeptUnits(tables, resolvedBloom, names, leaves)
    func isKept(_ location: SourceLocation) -> Bool {
      keptUnits[Int(lineUnits[location.line - 1])] == 1
    }
    var tokens: [Token] = []
    if hasTokens {
      for unit in 0..<keptUnits.count where keptUnits[unit] == 1 && isStoodIn[unit] != 1 {
        let end = Int(unitTokenStarts[unit + 1])
        for index in Int(unitTokenStarts[unit])..<end {
          tokens.append(sourceTokens[index])
        }
      }
    }
    let levels: ViewLevels?
    if let sourceLevels {
      let definitions = module.definitions
      if isLazyLevels {
        var keptPositions: [Int32] = []
        for position in 0..<definitions.count where isKept(definitions[position].location) {
          keptPositions.append(Int32(position))
        }
        levels = ViewLevels(source: sourceLevels, positions: keptPositions)
      } else {
        var keptLevels: [OperatorLevels?] = []
        for position in 0..<definitions.count where isKept(definitions[position].location) {
          keptLevels.append(sourceLevels[position])
        }
        levels = ViewLevels(keptLevels)
      }
    } else {
      levels = nil
    }
    let texts: ModuleTexts
    if hasValues {
      texts = allTexts
    } else {
      var parsed: [String] = []
      var strings: [String] = []
      if let unitTextsInOrder {
        for unit in 0..<unitTextsInOrder.count where keptUnits[unit] == 1 {
          parsed.append(contentsOf: unitTextsInOrder[unit].parsed)
          strings.append(contentsOf: unitTextsInOrder[unit].strings)
        }
      }
      texts = ModuleTexts(parsed: parsed, strings: strings)
    }
    return ModuleViewPreparedModule(
      name: name,
      buildText: { buildText(keptUnits) },
      tokens: tokens,
      module: getModuleView(module, isKept),
      levels: levels,
      texts: texts,
      values: getValues(isKept),
      valueOrder: valueOrder,
      facts: facts,
      letOwners: letOwners,
      hasLetInstances: hasLetInstances,
      hasRuntimeVariables: hasRuntimeVariables,
      viewTables: nil
    )
  }
}
