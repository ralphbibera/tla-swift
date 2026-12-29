/// tla-ts src/environment-config.ts, lines 88-217

private func toValue(_ value: ConfigValue) throws -> Value {
  switch value {
  case .number(let number):
    if !isTlcInteger(number) {
      throw setExitCode(
        TlaModuleError("TLC can't handle a number this big.\n\(number)"),
        ExitStatus.error)
    }
    return .number(number)
  case .string(let text):
    return .string(TlaString.get(text))
  case .boolean(let truth):
    return .boolean(truth)
  case .modelValue(let name):
    return .object(try createModelValue(name))
  case .set(let elements):
    return .object(try toFiniteSet(.object(MixedSetValue(ValueArray(try elements.map(toValue))))))
  }
}

func toConstantValue(_ value: ConfigValue) throws -> Value {
  do {
    return try toValue(value)
  } catch {
    guard let error = error as? TlaEvaluationError, !(error is TlaModuleError),
      !(error is TlaFeatureUnsupportedError)
    else { throw error }
    throw createUnexpectedError(try error.message)
  }
}

// TLC normalizes only the value of a constant, and keeps a definition's as written, like a set literal.
func toLiteralValue(_ value: ConfigValue) throws -> Value {
  if case .set(let elements) = value {
    return .object(try createEnumeratedSet(ValueArray(try elements.map(toLiteralValue))))
  }
  return try toValue(value)
}

func createOperatorTable(
  _ name: String, _ arity: Int, _ rows: [(args: ValueArray, value: Value)]
) -> Builtin {
  func getTable() throws -> String {
    let texts = try rows.map { row -> String in
      let values = row.args.items + [row.value]
      let formatted = try values.map { try formatValue($0) }
      return "<" + formatted.joined(separator: ", ") + ">"
    }
    return "{ " + texts.joined(separator: ", ") + "}"
  }
  let builtin = Builtin(
    name: name, arity: arity,
    evaluate: { args, _ in
      var row: (args: ValueArray, value: Value)? = nil
      for candidate in rows {
        if candidate.args.length != args.length {
          throw TlaEvaluationError(
            "Attempted to apply the operator \(try getTable())\nwith wrong number of arguments.")
        }
        var matches = true
        for index in 0..<candidate.args.length {
          let argument = args[index]
          if case .object(let object) = argument, object.kind == .operator {
            matches = false
            break
          }
          if !(try isEqualLikeTlc(candidate.args[index], argument)) {
            matches = false
            break
          }
        }
        if matches {
          row = candidate
          break
        }
      }
      if let row { return row.value }
      let arguments = try args.items.map { argument -> String in
        if case .object(let object) = argument, object.kind == .operator {
          return object.asOperator.name
        }
        return try formatValue(argument)
      }.joined(separator: ", ")
      throw TlaEvaluationError(
        "Attempted to apply operator:\n\(try getTable())\nto arguments (\(arguments)), which is undefined."
      )
    })
  builtin.isLazy = arity == 0
  return builtin
}

func createReusedTargetError(_ target: String) -> TlaConfigError {
  TlaConfigError(
    "In the configuration file, the identifier \(target) appears\non the right-hand side of a <- after already appearing on the\nleft-hand side of one."
  )
}

func createArityError(_ name: String, _ target: String) -> TlaConfigError {
  TlaConfigError(
    "The configuration file substitutes for \(name) with \(target) of different number of arguments."
  )
}

func createMissingError(_ name: String) -> TlaConfigError {
  TlaConfigError(
    "In the configuration file, the identifier \(name) does not appear in the specification.")
}

func getModuleOrder(_ module: LinkedModule, _ visited: inout Set<ObjectIdentifier>)
  -> [LinkedModule]
{
  if !visited.insert(ObjectIdentifier(module)).inserted { return [] }
  var order: [LinkedModule] = []
  for extended in module.extended {
    order += getModuleOrder(extended, &visited)
  }
  order.append(module)
  return order
}

func createModelValues(_ value: ConfigValue) throws {
  if case .modelValue(let name) = value { _ = try createModelValue(name) }
  if case .set(let elements) = value {
    for item in elements { try createModelValues(item) }
  }
}

// TLC's instance copy has an OpDefNode of its own, so it reads the [Mod] entries on the body but not a plain entry.
func getCopyKey(_ key: String) -> String { "\(key)\(keySeparator)" }

func getModuleEntryKeys(
  _ config: ModelConfig, _ getSymbols: (_ module: String) -> (any Symbols)?
) -> OrderedSet<String> {
  var entries: [(name: String, module: String?)] = []
  for constant in config.constants {
    entries.append((name: constant.name, module: constant.module))
  }
  for substitution in config.substitutions {
    entries.append((name: substitution.name, module: substitution.module))
  }
  let keys = OrderedSet<String>()
  for entry in entries {
    if let module = entry.module, let symbol = getSymbols(module)?.get(entry.name),
      symbol.kind == .definition, let key = symbol.key
    {
      keys.add(key)
    }
  }
  return keys
}

func createScopedOverrides(
  _ config: ModelConfig, _ getSymbols: (_ module: String) -> (any Symbols)?,
  _ copySources: OrderedMap<String, CopySource>
) -> (_ key: String, _ prefix: Int) -> (source: String, prefix: Int)? {
  let scopedKeys = getModuleEntryKeys(config, getSymbols)
  // Deviation from TLC: a copy passes an override its instance's arguments too, and the ArrayIndexOutOfBoundsException crashes TLC.
  func getOverride(_ key: String, _ prefix: Int) -> (source: String, prefix: Int)? {
    if scopedKeys.has(key) { return (source: getCopyKey(key), prefix: prefix) }
    guard let copy = copySources.get(key) else { return nil }
    return getOverride(copy.source, prefix + copy.prefix)
  }
  return getOverride
}
