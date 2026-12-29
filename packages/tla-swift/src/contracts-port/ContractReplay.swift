/// tla-ts src/contracts/replay.ts
import Foundation

struct ContractCounterexample: Equatable, Sendable {
  let owner: String
  let text: String
}

/// Renamed from `Replay` to avoid colliding with `src/tlc/ReplayTypes.swift`.
struct ContractReplay: Equatable, Sendable {
  let names: [String]
  let skipped: [String]
  let states: Int
  var counterexample: ContractCounterexample?
  var problem: String?
}

struct ContractReplayInput {
  let source: String
  let fileName: String
  let files: OrderedMap<String, String>
}

/// Hook for compiling and checking the generated harness module (the TypeScript-to-TLA
/// front end from `tla-ts/src/compile.ts` is replaced by `SwiftMultiFileCompiler` in tla-swift).
struct ContractReplayBackend {
  let run: (ContractReplayInput) async throws -> CheckResult
}

private func getCallLimit(_ contracts: [ContractEntry]) -> Int {
  contracts.contains { $0.subject.isWriting } ? 2 : 1
}

private let harnessVariables = ["contractCall", "contractDepth"]

private func describeValue(_ value: Value) throws -> String {
  contractCollapseWhitespace(try formatValue(value))
}

private func describeExit(_ exit: Value) throws -> String {
  let isReturned = try describeValue(applyFunction(exit, .string(TlaString.get("ok")))) == "TRUE"
  let field = isReturned ? "value" : "error"
  let value = try describeValue(applyFunction(exit, .string(TlaString.get(field))))
  let formatted = value == "\"undefined\"" ? "undefined" : value
  return "\(isReturned ? "returns" : "throws") \(formatted)"
}

private func sliceTrim(_ text: String, start: Int, endOffset: Int) -> String {
  let units = Array(text.utf16)
  let end = units.count - endOffset
  guard start >= 0 && start <= end && end <= units.count else { return "" }
  return String(decoding: units[start..<end], as: UTF16.self)
}

private func getStateValue(_ state: StateRecord, _ name: String) -> Value? {
  let target = TlaString.get(name)
  for index in state.names.indices where state.names[index] === target {
    return state.values.indices.contains(index) ? state.values[index] : nil
  }
  return nil
}

private func describeCounterexample(_ violation: Violation) throws -> ContractCounterexample {
  var calls: [(name: String, text: String)] = []
  for step in violation.trace {
    guard let call = getStateValue(step.state, "contractCall") else { continue }
    func getField(_ name: String) throws -> String {
      try describeValue(applyFunction(call, .string(TlaString.get(name))))
    }
    let name = sliceTrim(try getField("name"), start: 1, endOffset: 1)
    if name.isEmpty { continue }
    let args = sliceTrim(try getField("args"), start: 2, endOffset: 2).trimmingCharacters(
      in: .whitespacesAndNewlines
    )
    let exitText = try describeExit(applyFunction(call, .string(TlaString.get("exit"))))
    calls.append((name: name, text: "\(name)(\(args)) \(exitText)"))
  }
  guard let last = calls.last else {
    return ContractCounterexample(owner: "init", text: "the module starts")
  }
  return ContractCounterexample(
    owner: last.name,
    text: calls.map(\.text).joined(separator: ", then ")
  )
}

private func getObserved(_ source: ContractBoundSource) -> String {
  switch source {
  case .calls:
    return "contractCall'.calls"
  case .argument(let position):
    return "contractCall'.args[\(position)]"
  case .ok:
    return "contractCall'.exit.ok"
  case .value:
    return "contractCall'.exit.value"
  case .error:
    return "contractCall'.exit.error"
  }
}

func replayContracts(
  _ contractModule: ContractModule,
  _ formulas: ContractFormulas,
  backend: ContractReplayBackend? = nil
) async throws -> ContractReplay {
  let checker = contractModule.checker
  let subjectFile = contractModule.subjectFile
  let initDef = contractModule.`init`
  let contracts = contractModule.contracts.entries.map(\.value)
  let ghosts = OrderedSet<String>()
  for variable in contractModule.variables where variable.source == nil {
    ghosts.add(variable.field)
  }
  func canReplay(_ contract: ContractEntry) -> Bool {
    guard let body = contract.definition.lambda.body else { return false }
    return formulas.isReplayable(body, ghosts)
      && formulas.get(contract).callbacks.size <= 1
      && (!contract.subject.isWriting || formulas.get(contract).preconditions.isEmpty)
  }
  let replayed = contracts.filter(canReplay)
  let names = replayed.map(\.subject.name)
  let nameSet = OrderedSet(names)
  let skipped = contracts.map(\.subject.name).filter { !nameSet.has($0) }
  if replayed.isEmpty {
    return ContractReplay(names: names, skipped: skipped, states: 0)
  }
  guard let backend else {
    throw TlaTypeScriptError(
      "Contract replay requires a harness compiler/checker backend to execute \(names.count) contract(s)",
      subjectFile
    )
  }
  let specification = try createSpecification(contractModule, formulas, ghosts)
  var variables: [(name: String, exported: String)] = []
  for variable in contractModule.variables {
    guard let source = variable.source else { continue }
    variables.append((name: variable.name, exported: contractBindingNameText(source.name)))
  }
  let baseName: String
  if let slash = subjectFile.fileName.lastIndex(of: "/") {
    baseName = String(subjectFile.fileName[subjectFile.fileName.index(after: slash)...])
  } else {
    baseName = subjectFile.fileName
  }
  let wrappers = replayed.enumerated().map { contractIndex, contract -> String in
    let name = contract.subject.name
    let node = contract.subject.node
    var parameters: [(name: String, declared: String, isCallback: Bool)] = []
    for (index, parameter) in node.parameters.enumerated() {
      let signature = checker.getTypeAtLocation(parameter).getCallSignatures().first
      let type = "Parameters<typeof subject.\(name)>[\(index)]"
      if let signature {
        let returnType = (signature as? any ContractDetailedSignature)?.returnType
        let answerType = returnType.map(isOpaqueType) == true ? "number" : "ReturnType<\(type)>"
        parameters.append(
          (
            name: "callback",
            declared: "isReturning: boolean, answer: \(answerType)",
            isCallback: true
          ))
      } else {
        parameters.append(
          (
            name: "argument\(index)",
            declared: "argument\(index): \(type)",
            isCallback: false
          ))
      }
    }
    let hasCallback = parameters.contains { $0.isCallback }
    let callbackCode =
      hasCallback
      ? """

        const callback = (...args: readonly unknown[]) => {
          calls = [{ args, exit: isReturning ? { ok: true, value: answer } : { ok: false, error: answer } }];
          if (!isReturning) throw answer;
          return answer;
        };
      """
      : ""
    let nonCallbackArgs = parameters.filter { !$0.isCallback }
    let declaredList = parameters.map(\.declared).joined(separator: ", ")
    let passedArgNames = nonCallbackArgs.map(\.name).joined(separator: ", ")
    let callArgNames = parameters.map(\.name).joined(separator: ", ")
    return
      "export const call\(contractIndex) = (\(declaredList)) => {\(callbackCode)\n  run(\"\(name)\", [\(passedArgNames)], () => subject.\(name)(\(callArgNames)));\n};"
  }
  let stateExportFields = variables.map { ", \($0.name): subject.\($0.exported)" }.joined()
  let harness = """
    import * as subject from "./\(baseName)";
    let contractDepth = 0;
    let calls: readonly object[] = [];
    let contractCall: object = { name: "", args: [], exit: {}, calls: [] };
    const getErrorValue = (error: unknown) => (error instanceof Error ? error.constructor.name : error);
    const run = (name: string, args: readonly unknown[], body: () => unknown) => {
      if (contractDepth === \(getCallLimit(replayed))) return;
      contractDepth += 1;
      let exit: object;
      try {
        const value = body();
        exit = { ok: true, value: value === undefined ? "undefined" : value };
      } catch (error) {
        exit = { ok: false, error: getErrorValue(error) };
      }
      contractCall = { name, args, exit, calls };
      calls = [];
    };
    \(wrappers.joined(separator: "\n"))
    /** @refines ./TlaTsContract.tla ContractSpec */
    export const contract = () => ({ contractCall, contractDepth\(stateExportFields) });
    """
  let steps = try replayed.map { contract -> String in
    guard
      let action = specification.actions.first(where: {
        ObjectIdentifier($0.contract) == ObjectIdentifier(contract)
      })
    else {
      throw TlaInvariantError("Missing specification action for \(contract.definition.name)")
    }
    let args = action.bounds.map { getObserved($0.source) }
    let callText =
      args.isEmpty
      ? contract.definition.name
      : "\(contract.definition.name)(\(args.joined(separator: ", ")))"
    return "contractCall'.name = \"\(contract.subject.name)\" -> \(callText)"
  }
  let isInitChecked =
    initDef.flatMap { $0.lambda.body }.map { formulas.isReplayable($0, ghosts) } ?? false
  let initExpr = isInitChecked ? (initDef?.name ?? "TRUE") : "TRUE"
  let abstractVars = (harnessVariables + variables.map(\.name)).joined(separator: ", ")
  let abstract = """
    ---- MODULE TlaTsContract ----
    EXTENDS Integers, Sequences, FiniteSets
    VARIABLES \(abstractVars)

    \(specification.definitions)

    ContractInit == \(initExpr)
    ContractNext == CASE \(steps.joined(separator: "\n  [] "))
    ContractSpec == ContractInit /\\ [][ContractNext]_contractDepth
    ====
    """
  let directory = getParentDirectory(subjectFile.fileName)
  let fileName = "\(directory)/tla-ts-contract-harness.ts"
  let files = OrderedMap<String, String>()
  for file in contractModule.sourceFiles {
    let text = (file as? any ContractTextSourceFile)?.fileText ?? file.getText()
    files.set(file.fileName, text)
  }
  files.set("\(directory)/TlaTsContract.tla", abstract)
  let result = try await backend.run(
    ContractReplayInput(source: harness, fileName: fileName, files: files)
  )
  let counterexample = try result.violation.map(describeCounterexample)
  return ContractReplay(
    names: names,
    skipped: skipped,
    states: result.distinctStates,
    counterexample: counterexample,
    problem: result.failure?.message
  )
}
