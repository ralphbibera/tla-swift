/// tla-ts src/cli/runtime-invariants.ts
import Foundation

private func isUserDefinition(_ symbol: SymbolNode) -> OpDefNode? {
  guard case .opDef(let opDef) = symbol,
    opDef.defKind != .builtIn && opDef.defKind != .moduleInstance
  else { return nil }
  return opDef
}

private func findDefinition(_ module: ModuleNode, _ name: String) -> OpDefNode? {
  for symbol in module.context.symbols {
    if let opDef = isUserDefinition(symbol), opDef.name == name {
      return opDef
    }
  }
  return nil
}

private func createParsingFailure(_ detail: String) -> TlaEvaluationError {
  setExitCode(
    TlaEvaluationError(
      "Parsing or semantic analysis failed.Parsing or semantic analysis failed.\(detail)"),
    ExitStatus.specParseError)
}

private enum DebuggerParseResult {
  case module(Module)
  case failure(TlaEvaluationError)
}

private func parseDebuggerModule(_ source: String, _ expression: String) throws
  -> DebuggerParseResult
{
  do {
    return .module(try parseModule(source))
  } catch is TlaSyntaxError {
    return .failure(
      createParsingFailure("Syntax error while parsing breakpoint expression \"\(expression)\""))
  }
}

private func isDefinitionName(_ module: Module, _ name: String) -> Bool {
  module.definitions.contains { definition in
    definition.kind == .operatorDef
      && definition.name == name
      && definition.body.kind == .identifier
  }
}

private func getDebuggerExpressionFailure(
  _ source: String,
  _ moduleName: String,
  _ name: String,
  _ expression: String,
  _ loadModule: (String) throws -> String?,
  _ version: TlcVersion
) throws -> TlaEvaluationError? {
  func createFailure(_ message: String) -> TlaEvaluationError {
    createParsingFailure(
      "Unknown location\n\n\(message) while parsing breakpoint expression \"\(expression)\"")
  }
  var isSemanticCorrect = false
  var isLevelCorrect = false
  let specification: SanySpecification?
  do {
    let parsed = try parseSanySpecification(
      source, loadModule, SanyParseOptions(version: version)
    ).map { ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens) }
    specification = try generateSanySpecification(
      parsed,
      SanyGenerationOptions(
        onModule: { module, messages in
          let isCorrect = { messages.items.allSatisfy(\.isWarning) }
          if !isCorrect() { return }
          let isLevelChecked = checkSanyModuleLevels(
            module, SanyLevelCheck(messages: messages, isTlc174: version == .v174))
          if module.name != moduleName { return }
          isSemanticCorrect = true
          isLevelCorrect = isLevelChecked && isCorrect()
        },
        version: version))
  } catch is TlaSyntaxError {
    specification = nil
  }
  guard let specification, isSemanticCorrect else {
    return createFailure("Semantic error")
  }
  if !isLevelCorrect {
    return createFailure("Level-checking error")
  }
  let level = findDefinition(specification.root, name)?.fields.level ?? constantLevel
  return level == temporalLevel
    ? createParsingFailure(
      "Unknown location\n\nDebug expressions must be action-level or below; actual level: \(level) (Temporal)"
    )
    : nil
}

func getRuntimeInvariants(
  _ source: String,
  _ rootName: String,
  _ root: ModuleNode?,
  _ invariants: [RuntimeInvariantTemplate],
  _ loadModule: (String) throws -> String?,
  _ version: TlcVersion
) throws -> [(name: String, module: String?, source: String?, failure: TlaEvaluationError?)] {
  let loadDependency: (String) throws -> String? = { name in
    name == rootName ? source : try loadModule(name)
  }
  // Deviation from TLC: TLC reads the clock for each name, which no fixed output can match; one reading plus an index keeps the names apart.
  let stamp = Int(Date().timeIntervalSince1970 * 1000)
  var results: [(name: String, module: String?, source: String?, failure: TlaEvaluationError?)] = []
  results.reserveCapacity(invariants.count)
  for (index, invariant) in invariants.enumerated() {
    let named: (name: String, module: String?, source: String?, failure: TlaEvaluationError?) = (
      name: invariant.expression, module: nil, source: nil, failure: nil
    )
    if let root, findDefinition(root, invariant.expression) != nil {
      results.append(named)
      continue
    }
    let module = "__DebuggerModule__\(stamp + index)"
    let name = "__DebuggerExpr__\(stamp + index)"
    let text =
      "---- MODULE \(module) ----\nEXTENDS \(rootName)\n\n\(name) == \(invariant.expression)\n===="
    let parsed = try parseDebuggerModule(text, invariant.expression)
    switch parsed {
    case .failure(let failure):
      results.append((name: name, module: nil, source: nil, failure: failure))
    case .module(let parsedModule):
      if root == nil {
        results.append(
          isDefinitionName(parsedModule, name)
            ? named
            : (name: name, module: module, source: text, failure: nil))
        continue
      }
      let failure = try getDebuggerExpressionFailure(
        text, module, name, invariant.expression, loadDependency, version)
      if let failure {
        results.append((name: name, module: nil, source: nil, failure: failure))
      } else {
        results.append((name: name, module: module, source: text, failure: nil))
      }
    }
  }
  return results
}
