/// tla-ts src/tlc/order.ts, lines 132-144, 148-148, 509-514, 979-1095, 1113-1236, 1441-1445

private func sortUnits(_ units: [OrderUnit]) throws -> [OrderUnit] {
  var isSorted = true
  var index = 1
  while index < units.count {
    if isBefore(units[index].location, units[index - 1].location) {
      isSorted = false
      break
    }
    index += 1
  }
  if isSorted { return units }
  return try ArraySort.sort(units) { left, right in
    isBefore(left.location, right.location) ? -1 : isBefore(right.location, left.location) ? 1 : 0
  }
}

private let theoremKeywords: Set<String> = ["THEOREM", "LEMMA", "COROLLARY", "PROPOSITION"]

private let declarationKinds: [String: OrderSymbolKind] = [
  "CONSTANT": .constant,
  "CONSTANTS": .constant,
  "VARIABLE": .variable,
  "VARIABLES": .variable,
]

private func createStaticUnits(_ unit: ParsedModule, _ module: Module) throws -> [OrderUnit] {
  let tokens = unit.tokens
  var units: [OrderUnit] = []
  var statementLocations: [SourceLocation] = []
  func declare(_ index: Int, _ kind: OrderSymbolKind) {
    let names = getDeclarations(tokens, index + 1)
    units.append(
      OrderUnit(
        location: getLocation(tokens, index),
        apply: { table in
          for name in names { table.put(createEntry(name, kind, false)) }
        }
      ))
  }
  var recursiveNames = Set<String>()
  let defs = module.definitions
  for index in 0..<defs.count {
    if defs[index].isRecursive { recursiveNames.insert(defs[index].name) }
  }
  var declarationKeywords: [Int] = []
  let moduleUnits = module.units
  for index in 0..<moduleUnits.count {
    let moduleUnit = moduleUnits[index]
    if moduleUnit.kind == .constants || moduleUnit.kind == .variables {
      declarationKeywords.append(moduleUnit.location.line * 0x100000 + moduleUnit.location.column)
    }
  }
  if tokens.length == 0 {
    for moduleUnit in module.units {
      if moduleUnit.kind != .constants && moduleUnit.kind != .variables
        && moduleUnit.kind != .recursive
      {
        continue
      }
      let names = moduleUnit.declarations.map(\.name)
      let kind: OrderSymbolKind =
        moduleUnit.kind == .constants
        ? .constant
        : moduleUnit.kind == .variables
          ? .variable
          : .definition
      if kind == .definition && !names.allSatisfy({ recursiveNames.contains($0) }) { continue }
      units.append(
        OrderUnit(
          location: moduleUnit.location,
          apply: { table in
            for name in names { table.put(createEntry(name, kind, false)) }
          }
        ))
    }
  }
  var depth = 0
  for index in unit.start..<max(unit.start, unit.end) {
    let tokenKind = tokens.getKind(index)
    let text = tokens.getText(index) ?? ""
    if tokenKind == .separator && tokens.getText(index + 1) == "MODULE" {
      depth += 1
      if depth == 2 {
        let name = tokens.getText(index + 2) ?? ""
        units.append(
          OrderUnit(
            location: getLocation(tokens, index),
            apply: { table in table.put(createEntry(name, .module, false)) }
          ))
      }
      continue
    }
    if tokenKind == .moduleEnd { depth -= 1 }
    if depth != 1 || tokenKind != .keyword { continue }
    if let kind = declarationKinds[text],
      declarationKeywords.contains(tokens.getLine(index) * 0x100000 + tokens.getColumn(index))
    {
      declare(index, kind)
    }
    if text == "RECURSIVE" {
      let names = getDeclarations(tokens, index + 1)
      if names.allSatisfy({ recursiveNames.contains($0) }) { declare(index, .definition) }
    }
    let isNamedTheorem =
      theoremKeywords.contains(text) && tokens.getKind(index + 1) == .identifier
      && tokens.getText(index + 2) == "=="
    if isNamedTheorem {
      let name = tokens.getText(index + 1) ?? ""
      statementLocations.append(getLocation(tokens, index))
      units.append(
        OrderUnit(
          location: getLocation(tokens, index),
          apply: { table in table.put(createEntry(name, .theorem, false)) }
        ))
    }
  }
  for assumption in module.assumptions {
    statementLocations.append(assumption.location)
    guard let name = assumption.name else { continue }
    units.append(
      OrderUnit(
        location: assumption.location,
        apply: { table in table.put(createEntry(name, .theorem, false)) }
      ))
  }
  let hasStatements = statementLocations.count > 0
  func isStatement(_ location: SourceLocation) -> Bool {
    hasStatements
      && statementLocations.contains(where: {
        $0.line == location.line && $0.column == location.column
      })
  }
  for index in 0..<defs.count {
    let definition = defs[index]
    if isStatement(definition.location) { continue }
    units.append(
      OrderUnit(
        location: definition.location,
        entry: createEntry(getCanonicalName(definition.name), .definition, definition.isLocal)
      ))
  }
  return try sortUnits(units)
}

extension OrderContexts {
  private func getUnits(_ unit: ParsedModule) throws -> [OrderUnit] {
    let module = try unit.getModule()
    let units = try createStaticUnits(unit, module)
    if module.instances.count == 0 { return units }
    var items = units
    for instance in module.instances {
      items.append(
        OrderUnit(
          location: instance.location,
          apply: { [self] table in try putInstance(table, instance) }
        ))
    }
    return try sortUnits(items)
  }
}

extension OrderContexts {
  private func putInstance(_ table: SymbolTable, _ instance: Instance) throws {
    let prefix = instance.name == nil ? "" : "\(instance.name!)!"
    for entry in getInstancedEntries(try getContext(instance.module)) {
      if entry.isLocal { continue }
      table.put(createEntry(prefix + entry.name, entry.kind, instance.isLocal))
    }
    if let name = instance.name {
      table.put(createEntry(name, .definition, instance.isLocal))
    }
  }
}

extension OrderContexts {
  func getContext(_ name: String?) throws -> SymbolTable {
    if let cached = contexts.get(name ?? "") { return cached }
    let unit = try modules.getParsed(name)
    let module = try unit.getModule()
    let extended = module.extends
    let table: SymbolTable
    var startExtend = 0
    if !unit.isNested && extended.count > 0 {
      let firstContext = try getContext(extended[0])
      if !firstContext.isNested && !firstContext.hasLocal {
        table = firstContext.clone()
        startExtend = 1
      } else {
        table = SymbolTable()
        for index in 0..<builtinEntries.count {
          table.put(builtinEntries[index])
        }
      }
    } else {
      table = SymbolTable()
      if !unit.isNested {
        for index in 0..<builtinEntries.count {
          table.put(builtinEntries[index])
        }
      }
    }
    table.isNested = unit.isNested
    contexts.set(name ?? "", table)
    for extIndex in startExtend..<extended.count {
      let entries = try getContext(extended[extIndex]).inserted
      for index in 0..<entries.count {
        let entry = entries[index]
        if !entry.isLocal { table.put(entry) }
      }
    }
    table.ownStart = table.inserted.count
    let items = try getUnits(unit)
    for index in 0..<items.count {
      let item = items[index]
      if let entry = item.entry { table.put(entry) } else { try item.apply?(table) }
    }
    return table
  }
}

extension OrderContexts {
  func getOwnEntries(_ name: String?) throws -> [SymbolEntry] {
    let table = try getContext(name)
    return Array(table.inserted.dropFirst(table.ownStart))
  }
}

extension OrderContexts {
  func getLetOrder(_ definitions: [Definition], _ instances: [Instance]) throws -> [String] {
    let table = SymbolTable()
    let units: [OrderUnit] =
      definitions.map { definition in
        OrderUnit(
          location: definition.location,
          entry: createEntry(getCanonicalName(definition.name), .definition, false)
        )
      }
      + (try instances.map { instance in
        OrderUnit(
          location: instance.location,
          apply: { [self] letTable in try putInstance(letTable, instance) }
        )
      })
    let sorted = try sortUnits(units)
    for index in 0..<sorted.count {
      let unit = sorted[index]
      if let entry = unit.entry { table.put(entry) } else { try unit.apply?(table) }
    }
    return table.enumerate().map(\.name)
  }
}

func getHashtableOrder(_ names: [String]) -> [String] {
  let table = SymbolTable()
  for name in names { table.put(createEntry(name, .definition, false)) }
  return table.enumerate().map(\.name)
}
