/// tla-ts src/export-tables.ts

enum ExportInputKind {
  case argument
  case call
}

private final class ExportInput {
  let kind: ExportInputKind
  var readers: [String]

  init(kind: ExportInputKind, readers: [String]) {
    self.kind = kind
    self.readers = readers
  }
}

struct ExportReport {
  let outcome: String
  let assumption: String
}

private func getRoot(_ name: String, _ environment: Environment) -> Definition? {
  environment.definitions.get(getRootKey(name, environment))
}

final class ExportTables {
  private let table = OrderedMap<String, Int>()
  private let inputs = OrderedMap<String, ExportInput>()
  var reports: [ExportReport] = []

  var size: Int { table.size }
  var entries: [(key: String, value: Int)] { table.entries }

  func has(_ key: String) -> Bool { table.has(key) }
  func get(_ key: String) -> Int? { table.get(key) }
  func set(_ key: String, _ value: Int) { table.set(key, value) }
  func delete(_ key: String) { table.delete(key) }

  func hasReportedThrow(_ environment: Environment) -> Bool {
    func getStored(_ name: String) -> Value? {
      guard let definition = getRoot(name, environment),
        let index = environment.facts.ids.get(ObjectIdentifier(definition))
      else { return nil }
      return environment.startupValues.items[index]
    }
    return reports.contains { report in
      guard let outcome = getStored(report.outcome),
        case .object(let object) = outcome,
        object.kind == .function
      else { return false }
      let function = object.asFunction
      guard function.range.length > 1,
        case .boolean(true) = function.range[1],
        let assumption = getStored(report.assumption),
        case .boolean(true) = assumption
      else { return false }
      return true
    }
  }

  func addReader(_ name: String, _ kind: ExportInputKind, _ reader: String) {
    if let input = inputs.get(name) {
      input.readers.append(reader)
      return
    }
    inputs.set(name, ExportInput(kind: kind, readers: [reader]))
  }

  func createRelease(_ environment: Environment) -> (Definition) throws -> Void {
    let readers = OrderedMap<ObjectIdentifier, () throws -> Void>()
    for entry in inputs.entries {
      let name = entry.key
      let input = entry.value
      guard let definition = getRoot(name, environment),
        definition.kind == .operatorDef,
        let index = environment.facts.ids.get(ObjectIdentifier(definition))
      else { continue }
      var remaining = input.readers.count
      let release: () throws -> Void = {
        remaining -= 1
        if remaining != 0 { return }
        environment.tlcEvalValues.delete(definition.body)
        if input.kind == .argument {
          environment.startupValues.items[index] = nil
          environment.deferredStartup.set(definition, .deferred)
          return
        }
        guard let tableValue = environment.startupValues.items[index],
          case .object(let tableObject) = tableValue,
          tableObject.kind == .function
        else { return }
        let table = tableObject.asFunction
        let outcomes = createSortedFunction(
          table.domain,
          try table.range.map { row in
            .object(
              try createRecord([
                (TlaString.get("thrown"), try applyFunction(row, .string(TlaString.get("thrown")))),
                (
                  TlaString.get("changed"),
                  try applyFunction(row, .string(TlaString.get("changed")))
                ),
                (
                  TlaString.get("returned"),
                  try applyFunction(row, .string(TlaString.get("returned")))
                ),
              ]))
          }
        )
        try normalizeDeeply(.object(outcomes))
        try markNormalized(.object(outcomes))
        environment.startupValues.items[index] = .object(outcomes)
      }
      for reader in input.readers {
        if let target = getRoot(reader, environment) {
          readers.set(ObjectIdentifier(target), release)
        }
      }
    }
    return { definition in
      let key = ObjectIdentifier(definition)
      guard let release = readers.get(key) else { return }
      readers.delete(key)
      try release()
    }
  }
}
