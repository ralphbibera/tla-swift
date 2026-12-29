/// tla-ts src/compile.ts
// `getJsTlaRuntime` and `compile` (JS.tla runtime compilation) are omitted because Swift does not run JS.tla.
import Foundation

struct CompileOptions {
  var source: String
  var fileName: String?
  var libraries: OrderedMap<String, String>?
  var files: OrderedMap<String, String>?
}

struct CompiledSpec {
  var name: String
  var source: String
  var config: String
  var loadModule: ModuleLoader
  var preparedModules: AnyObject
  var learnKeys: ((_ keys: [Value?]) throws -> CompiledSpec)?
  var answerHost: ((_ key: Value) -> String?)?
}

final class AcceptedCompiledSpec {
  let source: String
  let config: String
  let program: CompileOptions?
  let loadModule: ModuleLoader?
  let recompile: ((_ stopMessage: String) -> CompiledSpec?)?

  init(
    source: String,
    config: String,
    program: CompileOptions? = nil,
    loadModule: ModuleLoader? = nil,
    recompile: ((_ stopMessage: String) -> CompiledSpec?)? = nil
  ) {
    self.source = source
    self.config = config
    self.program = program
    self.loadModule = loadModule
    self.recompile = recompile
  }
}

private final class AcceptedCompiledSpecStore: @unchecked Sendable {
  // Guarded by `lock` for safe lookup across concurrent checks.
  private let lock = NSLock()
  private let entries = WeakMap<AnyObject, AcceptedCompiledSpec>()

  func set(_ preparedModules: AnyObject, _ entry: AcceptedCompiledSpec) {
    lock.lock()
    defer { lock.unlock() }
    entries.set(preparedModules, entry)
  }

  func get(_ preparedModules: AnyObject) -> AcceptedCompiledSpec? {
    lock.lock()
    defer { lock.unlock() }
    return entries.get(preparedModules)
  }
}

private let acceptedCompiledSpecs = AcceptedCompiledSpecStore()

func markAcceptedCompiledSpec(
  _ preparedModules: AnyObject,
  _ source: String,
  _ config: String,
  _ program: CompileOptions? = nil,
  _ loadModule: ModuleLoader? = nil,
  _ recompile: ((_ stopMessage: String) -> CompiledSpec?)? = nil
) {
  acceptedCompiledSpecs.set(
    preparedModules,
    AcceptedCompiledSpec(
      source: source,
      config: config,
      program: program,
      loadModule: loadModule,
      recompile: recompile
    )
  )
}

func getAcceptedCompiledSpec(_ preparedModules: AnyObject) -> AcceptedCompiledSpec? {
  acceptedCompiledSpecs.get(preparedModules)
}

func getCompiledProgram(_ spec: ProveOptions, preparedModules: AnyObject? = nil) -> CompileOptions?
{
  guard let preparedModules, let accepted = acceptedCompiledSpecs.get(preparedModules) else {
    return nil
  }
  return accepted.source == spec.source ? accepted.program : nil
}

private func quoteJsonString(_ text: String) -> String {
  var result = "\""
  for unit in text.utf16 {
    switch unit {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x08: result += "\\b"
    case 0x09: result += "\\t"
    case 0x0a: result += "\\n"
    case 0x0c: result += "\\f"
    case 0x0d: result += "\\r"
    case 0..<0x20:
      let hex = String(unit, radix: 16)
      result += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    default:
      result += String(decoding: [unit], as: UTF16.self)
    }
  }
  return result + "\""
}

private func serializeConfigValue(_ value: ConfigValue) -> String {
  switch value {
  case .number(let number):
    return "{\"kind\":\"Number\",\"value\":\(number)}"
  case .string(let text):
    return "{\"kind\":\"String\",\"value\":\(quoteJsonString(text))}"
  case .boolean(let flag):
    return "{\"kind\":\"Boolean\",\"value\":\(flag ? "true" : "false")}"
  case .modelValue(let name):
    return "{\"kind\":\"ModelValue\",\"name\":\(quoteJsonString(name))}"
  case .set(let elements):
    return
      "{\"kind\":\"Set\",\"elements\":[\(elements.map(serializeConfigValue).joined(separator: ","))]}"
  }
}

private func serializeConstantAssignment(_ assignment: ConstantAssignment) -> String {
  let args =
    assignment.args.map { "[\($0.map(serializeConfigValue).joined(separator: ","))]" } ?? "null"
  let module = assignment.module.map(quoteJsonString) ?? "null"
  return
    "{\"name\":\(quoteJsonString(assignment.name)),\"value\":\(serializeConfigValue(assignment.value)),\"args\":\(args),\"module\":\(module)}"
}

private func serializeConfigSubstitution(_ substitution: ConfigSubstitution) -> String {
  let module = substitution.module.map(quoteJsonString) ?? "null"
  return
    "{\"name\":\(quoteJsonString(substitution.name)),\"target\":\(quoteJsonString(substitution.target)),\"module\":\(module)}"
}

private func getConstantLines(_ configText: String, _ version: TlcVersion?) throws -> Set<String> {
  let parsed = try parseConfig(configText, version ?? .master)
  return getConstantLines(parsed)
}

private func getConstantLines(_ parsed: ModelConfig) -> Set<String> {
  var lines = Set<String>()
  for constant in parsed.constants {
    lines.insert(serializeConstantAssignment(constant))
  }
  for substitution in parsed.substitutions {
    lines.insert(serializeConfigSubstitution(substitution))
  }
  return lines
}

func isProgramReplaced(
  _ preparedModules: AnyObject,
  _ config: String,
  _ version: TlcVersion?
) throws -> Bool {
  guard let generated = acceptedCompiledSpecs.get(preparedModules)?.config, generated != config
  else {
    return false
  }
  let generatedLines = try getConstantLines(generated, version)
  let lines = try getConstantLines(config, version)
  return lines.count != generatedLines.count || lines.contains { !generatedLines.contains($0) }
}

func isProgramReplaced(
  _ preparedModules: AnyObject,
  _ config: ModelConfig,
  _ version: TlcVersion?
) throws -> Bool {
  guard let generated = acceptedCompiledSpecs.get(preparedModules)?.config else {
    return false
  }
  let generatedLines = try getConstantLines(generated, version)
  let lines = getConstantLines(config)
  return lines.count != generatedLines.count || lines.contains { !generatedLines.contains($0) }
}

private func serializeOptionalString(_ value: String?) -> String {
  value.map(quoteJsonString) ?? "null"
}

private func serializeStringList(_ values: [String]) -> String {
  "[\(values.map(quoteJsonString).joined(separator: ","))]"
}

func carryConfigEdits(_ edited: ModelConfig, _ generated: ModelConfig, _ recompiled: ModelConfig)
  -> ModelConfig?
{
  var carried = recompiled

  func carryOptionalString(
    _ editedValue: String?, _ generatedValue: String?, _ recompiledValue: String?,
    _ assign: (inout ModelConfig, String?) -> Void
  ) -> Bool {
    let generatedText = serializeOptionalString(generatedValue)
    if serializeOptionalString(editedValue) == generatedText { return true }
    if serializeOptionalString(recompiledValue) != generatedText { return false }
    assign(&carried, editedValue)
    return true
  }

  func carryStringList(
    _ editedValue: [String], _ generatedValue: [String], _ recompiledValue: [String],
    _ assign: (inout ModelConfig, [String]) -> Void
  ) -> Bool {
    let generatedText = serializeStringList(generatedValue)
    if serializeStringList(editedValue) == generatedText { return true }
    if serializeStringList(recompiledValue) != generatedText { return false }
    assign(&carried, editedValue)
    return true
  }

  if !carryOptionalString(edited.`init`, generated.`init`, recompiled.`init`, { $0.`init` = $1 }) {
    return nil
  }
  if !carryOptionalString(edited.next, generated.next, recompiled.next, { $0.next = $1 }) {
    return nil
  }
  if !carryOptionalString(
    edited.specification, generated.specification, recompiled.specification,
    { $0.specification = $1 })
  {
    return nil
  }
  if !carryStringList(
    edited.invariants, generated.invariants, recompiled.invariants, { $0.invariants = $1 })
  {
    return nil
  }
  if !carryStringList(
    edited.properties, generated.properties, recompiled.properties, { $0.properties = $1 })
  {
    return nil
  }
  if !carryStringList(
    edited.constraints, generated.constraints, recompiled.constraints, { $0.constraints = $1 })
  {
    return nil
  }
  if !carryStringList(
    edited.actionConstraints, generated.actionConstraints, recompiled.actionConstraints,
    { $0.actionConstraints = $1 })
  {
    return nil
  }
  let generatedConstants =
    "[\(generated.constants.map(serializeConstantAssignment).joined(separator: ","))]"
  let editedConstants =
    "[\(edited.constants.map(serializeConstantAssignment).joined(separator: ","))]"
  if editedConstants != generatedConstants {
    let recompiledConstants =
      "[\(recompiled.constants.map(serializeConstantAssignment).joined(separator: ","))]"
    if recompiledConstants != generatedConstants { return nil }
    carried.constants = edited.constants
  }
  let generatedSubstitutions =
    "[\(generated.substitutions.map(serializeConfigSubstitution).joined(separator: ","))]"
  let editedSubstitutions =
    "[\(edited.substitutions.map(serializeConfigSubstitution).joined(separator: ","))]"
  if editedSubstitutions != generatedSubstitutions {
    let recompiledSubstitutions =
      "[\(recompiled.substitutions.map(serializeConfigSubstitution).joined(separator: ","))]"
    if recompiledSubstitutions != generatedSubstitutions { return nil }
    carried.substitutions = edited.substitutions
  }
  if !carryStringList(
    edited.rawConstants, generated.rawConstants, recompiled.rawConstants, { $0.rawConstants = $1 })
  {
    return nil
  }
  if edited.checkDeadlock != generated.checkDeadlock {
    if recompiled.checkDeadlock != generated.checkDeadlock { return nil }
    carried.checkDeadlock = edited.checkDeadlock
  }
  if !carryOptionalString(
    edited.symmetry, generated.symmetry, recompiled.symmetry, { $0.symmetry = $1 })
  {
    return nil
  }
  if !carryOptionalString(edited.view, generated.view, recompiled.view, { $0.view = $1 }) {
    return nil
  }
  if !carryOptionalString(edited.alias, generated.alias, recompiled.alias, { $0.alias = $1 }) {
    return nil
  }
  if !carryStringList(
    edited.postconditions, generated.postconditions, recompiled.postconditions,
    { $0.postconditions = $1 })
  {
    return nil
  }
  if !carryStringList(
    edited.possible, generated.possible, recompiled.possible, { $0.possible = $1 })
  {
    return nil
  }
  if !carryOptionalString(
    edited.periodic, generated.periodic, recompiled.periodic, { $0.periodic = $1 })
  {
    return nil
  }
  if !carryOptionalString(
    edited.rlReward, generated.rlReward, recompiled.rlReward, { $0.rlReward = $1 })
  {
    return nil
  }
  return carried
}

func carryConfigEdits<Config>(_ edited: Config, _ generated: Config, _ recompiled: Config)
  -> Config?
{
  guard let editedConfig = edited as? ModelConfig,
    let generatedConfig = generated as? ModelConfig,
    let recompiledConfig = recompiled as? ModelConfig,
    let result = carryConfigEdits(editedConfig, generatedConfig, recompiledConfig)
  else {
    return nil
  }
  return result as? Config
}
