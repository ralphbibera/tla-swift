/// tla-ts src/typescript/spec/refinement.ts
import Foundation

struct ModelRefinement {
  let name: String
  let target: String
  let spec: String?
}

struct RefinementJsTlaSpec {
  let name: String
  let source: String
  let config: String
  let loadModule: (String) -> String?
}

struct CompiledAbstractRefinement {
  let spec: RefinementJsTlaSpec
  let variables: [String]
  let hasView: Bool
}

protocol RefinementProgramSystem {
  var isHost: Bool { get }
  var useCaseSensitiveFileNames: Bool { get }
  func fileExists(_ path: String) -> Bool
  func directoryExists(_ path: String) -> Bool
  func readFile(_ path: String) -> String?
  func realpath(_ path: String) -> String
  func resolvePath(_ path: String) -> String
}

struct PreparedRefinement {
  let name: String
  let index: Int
  let moduleName: String
  let variables: [String]
  let constants: [String]
  let spec: String?
  let initName: String
  let nextName: String
  let hasLiveness: Bool
  let fingerprint: String
  let extraConfigLines: [String]
  let loadModule: (String) -> String?
}

private func refinementSha256Hex(_ parts: [String]) -> String {
  let k: [UInt32] = [
    0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4,
    0xab1c_5ed5, 0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe,
    0x9bdc_06a7, 0xc19b_f174, 0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f,
    0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da, 0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7,
    0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967, 0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc,
    0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85, 0xa2bf_e8a1, 0xa81a_664b,
    0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070, 0x19a4_c116,
    0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
    0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7,
    0xc671_78f2,
  ]
  var h: [UInt32] = [
    0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab,
    0x5be0_cd19,
  ]
  var bytes: [UInt8] = []
  for part in parts {
    let prefix = "\(part.utf16.count):"
    bytes.append(contentsOf: prefix.utf8)
    bytes.append(contentsOf: part.utf8)
  }
  let bitLength = UInt64(bytes.count) * 8
  bytes.append(0x80)
  while bytes.count % 64 != 56 { bytes.append(0) }
  for shift in stride(from: 56, through: 0, by: -8) {
    bytes.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
  }
  func rotr(_ value: UInt32, _ amount: UInt32) -> UInt32 {
    (value >> amount) | (value << (32 - amount))
  }
  var offset = 0
  while offset < bytes.count {
    var w = Array(repeating: UInt32(0), count: 64)
    for index in 0..<16 {
      let base = offset + index * 4
      w[index] =
        (UInt32(bytes[base]) << 24)
        | (UInt32(bytes[base + 1]) << 16)
        | (UInt32(bytes[base + 2]) << 8)
        | UInt32(bytes[base + 3])
    }
    for index in 16..<64 {
      let s0 = rotr(w[index - 15], 7) ^ rotr(w[index - 15], 18) ^ (w[index - 15] >> 3)
      let s1 = rotr(w[index - 2], 17) ^ rotr(w[index - 2], 19) ^ (w[index - 2] >> 10)
      w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
    }
    var a = h[0]
    var b = h[1]
    var c = h[2]
    var d = h[3]
    var e = h[4]
    var f = h[5]
    var g = h[6]
    var hh = h[7]
    for index in 0..<64 {
      let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
      let ch = (e & f) ^ ((~e) & g)
      let temp1 = hh &+ s1 &+ ch &+ k[index] &+ w[index]
      let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 &+ maj
      hh = g
      g = f
      f = e
      e = d &+ temp1
      d = c
      c = b
      b = a
      a = temp1 &+ temp2
    }
    h[0] = h[0] &+ a
    h[1] = h[1] &+ b
    h[2] = h[2] &+ c
    h[3] = h[3] &+ d
    h[4] = h[4] &+ e
    h[5] = h[5] &+ f
    h[6] = h[6] &+ g
    h[7] = h[7] &+ hh
    offset += 64
  }
  let hex = Array("0123456789abcdef".utf8)
  var out: [UInt8] = []
  out.reserveCapacity(64)
  for word in h {
    for shift in stride(from: 28, through: 0, by: -4) {
      out.append(hex[Int((word >> UInt32(shift)) & 0x0f)])
    }
  }
  return String(decoding: out, as: UTF8.self)
}

private func hashParts(_ parts: [String]) -> String {
  refinementSha256Hex(parts)
}

private func hasLivenessInExpression(
  _ expression: Expression,
  _ operators: OrderedMap<String, Expression>,
  _ visited: OrderedSet<String>
) -> Bool {
  switch expression.kind {
  case .eventually, .weakFairness, .strongFairness, .angleAction:
    return true
  case .and, .or:
    return expression.operands.contains {
      hasLivenessInExpression($0, operators, visited)
    }
  case .always:
    guard let inner = expression.expression else { return false }
    if inner.kind == .boxAction { return false }
    return hasLivenessInExpression(inner, operators, visited)
  case .boxAction:
    return false
  case .identifier:
    guard let name = expression.name,
      let target = operators.get(name),
      !visited.has(name)
    else {
      return false
    }
    visited.add(name)
    return hasLivenessInExpression(target, operators, visited)
  case .apply:
    let operatorName = expression.operatorName ?? ""
    if operatorName == "~>" || operatorName == "-+->" { return true }
    if expression.args.contains(where: { hasLivenessInExpression($0, operators, visited) }) {
      return true
    }
    guard let target = operators.get(operatorName), !visited.has(operatorName) else {
      return false
    }
    visited.add(operatorName)
    return hasLivenessInExpression(target, operators, visited)
  case .letIn:
    if expression.definitions.contains(where: {
      $0.kind == .operatorDef && hasLivenessInExpression($0.body, operators, visited)
    }) {
      return true
    }
    guard let body = expression.body else { return false }
    return hasLivenessInExpression(body, operators, visited)
  case .ifThenElse:
    if let condition = expression.condition,
      hasLivenessInExpression(condition, operators, visited)
    {
      return true
    }
    if let consequent = expression.consequent,
      hasLivenessInExpression(consequent, operators, visited)
    {
      return true
    }
    if let alternative = expression.alternative,
      hasLivenessInExpression(alternative, operators, visited)
    {
      return true
    }
    return false
  case .forall, .exists, .unboundedQuantifier, .label:
    guard let body = expression.body else { return false }
    return hasLivenessInExpression(body, operators, visited)
  default:
    return false
  }
}

private func specHasLiveness(_ parsed: Module, _ specName: String?) -> Bool {
  guard let specName else { return false }
  let operators = OrderedMap<String, Expression>()
  for definition in parsed.definitions where definition.kind == .operatorDef {
    operators.set(definition.name, definition.body)
  }
  guard let body = operators.get(specName) else { return true }
  return hasLivenessInExpression(body, operators, OrderedSet([specName]))
}

private func refinementGetPathRoot(_ path: String) -> String? {
  path.hasPrefix("/") ? "/" : nil
}

private func refinementJoinPath(_ directory: String, _ entry: String) -> String {
  if directory.isEmpty { return entry }
  if directory.hasSuffix("/") { return directory + entry }
  return directory + "/" + entry
}

private func resolveTargetPath(
  _ fileName: String, _ target: String, _ system: any RefinementProgramSystem
) -> String {
  let resolvedEntry = system.resolvePath(fileName)
  let directory = getParentDirectory(resolvedEntry)
  let candidate =
    refinementGetPathRoot(target) != nil ? target : refinementJoinPath(directory, target)
  let resolved = system.resolvePath(candidate)
  if system.fileExists(resolved) { return resolved }
  if system.fileExists(candidate) { return candidate }
  let fallback = system.resolvePath(target)
  if system.fileExists(fallback) { return fallback }
  return resolved
}

private func isTlaPath(_ path: String) -> Bool {
  path.lowercased().hasSuffix(".tla")
}

private func isTypeScriptPath(_ path: String) -> Bool {
  let lower = path.lowercased()
  let suffixes = [".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs"]
  return suffixes.contains { lower.hasSuffix($0) }
}

private func replaceTlaSuffixWithCfg(_ path: String) -> String {
  guard path.lowercased().hasSuffix(".tla"), path.count >= 4 else { return path }
  return String(path.dropLast(4)) + ".cfg"
}

private func prepareTlaRefinement(
  _ refinement: ModelRefinement,
  _ index: Int,
  _ targetPath: String,
  _ system: any RefinementProgramSystem
) throws -> PreparedRefinement {
  guard let source = system.readFile(targetPath) else {
    throw TlaTypeScriptPortError(
      "@refines can't read \(refinement.target) (resolved to \(targetPath))")
  }
  let parsed = try parseModule(source)
  let moduleName = parsed.name
  let variables = parsed.variables.map(\.name)
  if variables.isEmpty {
    throw TlaTypeScriptPortError(
      "@refines target \(refinement.target) declares no VARIABLES to map to")
  }
  let directory = getParentDirectory(targetPath)
  let cfgPath = replaceTlaSuffixWithCfg(targetPath)
  let cfgText = system.readFile(cfgPath)
  let parsedCfg = try cfgText.map { try parseConfig($0) }
  let initName = parsedCfg?.`init` ?? "Init"
  let nextName = parsedCfg?.next ?? "Next"
  let spec: String?
  if let explicitSpec = refinement.spec {
    spec = explicitSpec
  } else if parsedCfg?.`init` == nil && parsedCfg?.next == nil {
    spec = parsedCfg?.specification
  } else {
    spec = nil
  }
  let definedNames = OrderedSet<String>()
  for definition in parsed.definitions where definition.kind == .operatorDef {
    definedNames.add(definition.name)
  }
  if let spec {
    if !definedNames.has(spec) {
      throw TlaTypeScriptPortError(
        "@refines target \(refinement.target) doesn't define \(spec)")
    }
  } else {
    if !definedNames.has(initName) {
      throw TlaTypeScriptPortError(
        "@refines target \(refinement.target) doesn't define \(initName)")
    }
    if !definedNames.has(nextName) {
      throw TlaTypeScriptPortError(
        "@refines target \(refinement.target) doesn't define \(nextName)")
    }
  }
  let extraConfigLines = parsedCfg.map { $0.rawConstants.map { "CONSTANT \($0)" } } ?? []
  let constants = parsed.constants
    .map(\.name)
    .filter { $0 != "TsNull" && $0 != "TsUndefined" }
  var fingerprintParts: [String] = [
    "tla",
    targetPath,
    spec ?? "",
    initName,
    nextName,
    source,
    cfgText ?? "",
  ]
  for ext in parsed.extends {
    let sibling = refinementJoinPath(directory, "\(ext).tla")
    if let siblingSource = system.readFile(sibling) {
      fingerprintParts.append(ext)
      fingerprintParts.append(siblingSource)
    }
  }
  let loadModule: (String) -> String? = { name in
    if name == moduleName { return source }
    let sibling = refinementJoinPath(directory, "\(name).tla")
    return system.readFile(sibling)
  }
  return PreparedRefinement(
    name: refinement.name,
    index: index,
    moduleName: moduleName,
    variables: variables,
    constants: constants,
    spec: spec,
    initName: initName,
    nextName: nextName,
    hasLiveness: specHasLiveness(parsed, spec),
    fingerprint: hashParts(fingerprintParts),
    extraConfigLines: extraConfigLines,
    loadModule: loadModule)
}

private func compareRefinementUtf16(_ left: String, _ right: String) -> Int {
  let a = Array(left.utf16)
  let b = Array(right.utf16)
  let count = min(a.count, b.count)
  for index in 0..<count {
    if a[index] != b[index] {
      return a[index] < b[index] ? -1 : 1
    }
  }
  if a.count != b.count {
    return a.count < b.count ? -1 : 1
  }
  return 0
}

private func formatRecordValue(
  _ record: OrderedMap<String, Value>, _ variables: [String]
) throws -> String {
  var fields: [String] = []
  fields.reserveCapacity(variables.count)
  for name in variables {
    guard let value = record.get(name) else {
      throw TlaTypeScriptPortError("missing value for variable \(name) in refinement record")
    }
    fields.append("\(name) |-> \(try formatValue(value))")
  }
  return "[\(fields.joined(separator: ", "))]"
}

private func stateRecordToMap(_ record: StateRecord) -> OrderedMap<String, Value> {
  let map = OrderedMap<String, Value>()
  let count = min(record.names.count, record.values.count)
  for index in 0..<count {
    map.set(record.names[index].text, record.values[index])
  }
  return map
}

private func valueToRecordFields(_ value: Value) throws -> OrderedMap<String, Value>? {
  guard isFunctionValue(value) else { return nil }
  let fn = try toFiniteFunction(value)
  let record = OrderedMap<String, Value>()
  if fn.domain.length == 0 { return record }
  let count = min(fn.domain.length, fn.range.length)
  for index in 0..<count {
    let key = fn.domain[index]
    guard case .string(let text) = key else { return nil }
    record.set(text.text, fn.range[index])
  }
  return record
}

private func prepareTsRefinement(
  _ refinement: ModelRefinement,
  _ index: Int,
  _ targetPath: String,
  _ system: any RefinementProgramSystem,
  _ compileAbstract: (String, String, OrderedSet<String>) throws -> CompiledAbstractRefinement,
  _ refiningStack: OrderedSet<String>
) throws -> PreparedRefinement {
  if refiningStack.has(targetPath) {
    throw TlaTypeScriptPortError("@refines forms a cycle involving \(refinement.target)")
  }
  if let spec = refinement.spec, spec != "Spec" {
    throw TlaTypeScriptPortError(
      "@refines target \(refinement.target) is a TypeScript model; omit the spec name or use Spec")
  }
  guard let source = system.readFile(targetPath) else {
    throw TlaTypeScriptPortError(
      "@refines can't read \(refinement.target) (resolved to \(targetPath))")
  }
  let nextStack = OrderedSet(refiningStack.items)
  nextStack.add(targetPath)
  let compiled = try compileAbstract(source, targetPath, nextStack)
  var variables = compiled.hasView ? [] : compiled.variables
  if !compiled.hasView && variables.isEmpty {
    throw TlaTypeScriptPortError(
      "@refines target \(refinement.target) has no state variables or @view to map to")
  }

  var stateByFp: [UInt64: String] = [:]
  let initialStates = OrderedSet<String>()
  let edges = OrderedMap<String, OrderedSet<String>>()

  func recordState(_ state: GraphState) throws -> String {
    let fingerprint = try state.getFingerprint()
    if let existing = stateByFp[fingerprint] { return existing }
    let record: OrderedMap<String, Value>
    if compiled.hasView {
      guard let getView = state.getView, let viewVal = try getView() else {
        throw TlaTypeScriptPortError(
          "@refines target \(refinement.target) produced a state without a @view value")
      }
      guard let fields = try valueToRecordFields(viewVal) else {
        throw TlaTypeScriptPortError(
          "@refines target \(refinement.target)'s @view must return an object to refine against")
      }
      record = fields
      if variables.isEmpty {
        variables = try ArraySort.sort(record.entries.map(\.key), compareRefinementUtf16)
        if variables.isEmpty {
          throw TlaTypeScriptPortError(
            "@refines target \(refinement.target)'s @view returned an empty object with no fields to map to"
          )
        }
      }
    } else {
      guard let aliasRecord = try state.getAlias() else {
        throw TlaTypeScriptPortError(
          "@refines target \(refinement.target) produced a state without an alias record")
      }
      record = stateRecordToMap(aliasRecord)
    }
    let formatted = try formatRecordValue(record, variables)
    stateByFp[fingerprint] = formatted
    return formatted
  }

  let stateGraph = StateGraph(
    addInitialState: { state in
      initialStates.add(try recordState(state))
    },
    addStep: { state, successor, _ in
      let from = try recordState(state)
      let to = try recordState(successor)
      let targets: OrderedSet<String>
      if let existing = edges.get(from) {
        targets = existing
      } else {
        targets = OrderedSet<String>()
        edges.set(from, targets)
      }
      targets.add(to)
    })

  var checkOptions = CheckOptions(
    source: .text(compiled.spec.source),
    config: .text(compiled.spec.config))
  checkOptions.loadModule = { name in compiled.spec.loadModule(name) }
  checkOptions.stateGraph = stateGraph
  checkOptions.onPrint = { _ in }
  checkOptions.onProgress = { _ in }

  let nowMs = Date().timeIntervalSince1970 * 1000
  let result = try checkSequentially(
    checkOptions, nowMs, Clock(now: { Date().timeIntervalSince1970 * 1000 }))

  if result.status != .success {
    throw TlaTypeScriptPortError(
      "@refines target \(refinement.target) failed model checking: \(result.failure?.message ?? result.status.rawValue)"
    )
  }
  if variables.isEmpty {
    throw TlaTypeScriptPortError(
      "@refines target \(refinement.target) has no reachable states to map to")
  }

  let moduleName = "RefinementAbstract\(index + 1)"
  let stateTuple = "[\(variables.map { "\($0) |-> \($0)" }.joined(separator: ", "))]"
  let nextTuple = "[\(variables.map { "\($0) |-> \($0)'" }.joined(separator: ", "))]"
  let varsTuple = "<<\(variables.joined(separator: ", "))>>"
  let initBody =
    initialStates.size == 0
    ? "FALSE"
    : "\(stateTuple) \\in {\(initialStates.items.joined(separator: ", "))}"
  let edgeEntries = edges.entries.map { entry in
    "<<\(entry.key), {\(entry.value.items.joined(separator: ", "))}>>"
  }
  let edgesDef =
    edgeEntries.isEmpty
    ? "AbstractEdges == <<>>"
    : "AbstractEdges == <<\n  \(edgeEntries.joined(separator: ",\n  "))\n>>"
  let nextBody =
    edgeEntries.isEmpty
    ? "FALSE"
    : "RefinementStepHolds(AbstractEdges, \(stateTuple), \(nextTuple))"

  let abstractModuleSource = [
    "---- MODULE \(moduleName) ----",
    "EXTENDS TLC, ESCanonical",
    "CONSTANTS TsNull, TsUndefined",
    "VARIABLES \(variables.joined(separator: ", "))",
    edgesDef,
    "Init == \(initBody)",
    "Next == \(nextBody)",
    "Spec == Init /\\ [][Next]_\(varsTuple)",
    "====",
  ].joined(separator: "\n")

  return PreparedRefinement(
    name: refinement.name,
    index: index,
    moduleName: moduleName,
    variables: variables,
    constants: [],
    spec: refinement.spec,
    initName: "Init",
    nextName: "Next",
    hasLiveness: false,
    fingerprint: hashParts(["ts", targetPath, refinement.spec ?? "", abstractModuleSource]),
    extraConfigLines: [],
    loadModule: { name in name == moduleName ? abstractModuleSource : nil })
}

func prepareRefinements(
  _ refinements: [ModelRefinement],
  _ fileName: String,
  _ system: any RefinementProgramSystem,
  _ compileAbstract: (String, String, OrderedSet<String>) throws -> CompiledAbstractRefinement,
  _ refiningStack: OrderedSet<String>
) throws -> [PreparedRefinement] {
  var prepared: [PreparedRefinement] = []
  prepared.reserveCapacity(refinements.count)
  for (index, refinement) in refinements.enumerated() {
    let targetPath = resolveTargetPath(fileName, refinement.target, system)
    if isTlaPath(targetPath) {
      prepared.append(try prepareTlaRefinement(refinement, index, targetPath, system))
    } else if isTypeScriptPath(targetPath) {
      prepared.append(
        try prepareTsRefinement(
          refinement, index, targetPath, system, compileAbstract, refiningStack))
    } else {
      throw TlaTypeScriptPortError(
        "@refines target \(refinement.target) must be a .tla or TypeScript/JavaScript file")
    }
  }
  return prepared
}
