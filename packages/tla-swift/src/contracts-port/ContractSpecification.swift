/// tla-ts src/contracts/specification.ts
import Foundation

struct ContractSection {
  let text: String
  var claim: Claim?
}

enum ContractBoundSource: Equatable, Sendable {
  case argument(position: Int)
  case calls
  case ok
  case value
  case error
}

/// Renamed from `Bound` to avoid colliding with `src/Ast.swift`.
struct ContractBound: Equatable, Sendable {
  let name: String
  let domain: String?
  let source: ContractBoundSource
}

struct ContractActionSpec {
  let contract: ContractEntry
  let bounds: [ContractBound]
  let call: String
}

/// Renamed from `Specification` to avoid colliding with `src/EnvironmentBuilder.swift`.
struct ContractSpecification {
  let definitions: String
  let names: [String]
  let actions: [ContractActionSpec]
}

struct ContractTemporal {
  let kind: String
  let terms: [String]
}

func joinTerms(_ `operator`: String, _ terms: [String]) -> String {
  terms.map { term in
    "\n  \(`operator`) \(term.replacingOccurrences(of: "\n", with: "\n     "))"
  }.joined()
}

func quantifyBounds(_ bounds: [ContractBound], _ body: String) -> String {
  let typed = bounds.filter { $0.domain != nil }
  let open = bounds.filter { $0.domain == nil }
  let inner: String
  if open.isEmpty {
    inner = body
  } else {
    inner = "\\E \(open.map(\.name).joined(separator: ", ")) : \(body)"
  }
  if typed.isEmpty { return inner }
  let typedList = typed.map { "\($0.name) \\in \($0.domain ?? "")" }.joined(separator: ", ")
  return "\\E \(typedList) : \(inner)"
}

func assumeBounds(_ bounds: [ContractBound]) -> [String] {
  bounds.map { bound in
    guard let domain = bound.domain else { return "NEW \(bound.name)" }
    return "NEW \(bound.name) \\in \(domain)"
  }
}

func createSpecification(
  _ contractModule: ContractModule,
  _ formulas: ContractFormulas,
  _ erasedGhosts: OrderedSet<String>? = nil
) throws -> ContractSpecification {
  let checker = contractModule.checker
  let variables = contractModule.variables.filter { variable in
    erasedGhosts?.has(variable.field) != true
  }
  var names: [String] = []
  let moduleWriter = try createWriter(
    WriterOptions(
      program: contractModule.specProgram,
      specFile: contractModule.main,
      variables: variables.map { ModuleVariable(field: $0.field, name: $0.name) },
      erasedGhosts: erasedGhosts,
      getStepName: { definition in
        throw TlaTypeScriptError(
          "A contract's name stands for its step only in Fairness",
          definition.node
        )
      }
    )
  )

  func defineAs(_ name: String, _ parameters: [String], _ body: String) {
    names.append(name)
    let paramList = parameters.isEmpty ? "" : "(\(parameters.joined(separator: ", ")))"
    let separator = body.hasPrefix("\n") ? "" : "\n  "
    moduleWriter.addSection("\(name)\(paramList) ==\(separator)\(body)")
  }

  func defineAction(_ contract: ContractEntry) throws -> ContractActionSpec {
    let subject = contract.subject
    let callbacks = formulas.get(contract).callbacks
    if callbacks.size > 0 && !contractModule.liveness.isEmpty {
      throw TlaTypeScriptError(
        "tla-ts can't prove liveness of a module with a callback: other steps can run while \(subject.name) waits for it",
        contract.definition.node
      )
    }
    let scope = try moduleWriter.createScope()
    guard let detailedChecker = checker as? any ContractDetailedTypeChecker,
      let signature = detailedChecker.getSignatureFromDeclaration(subject.node),
      let detailedSignature = signature as? any ContractDetailedSignature
    else {
      throw TlaTypeScriptError("Missing signature for \(subject.name)", subject.node)
    }
    var argumentCount = 0
    var args: [ContractBound] = []
    for (index, parameter) in subject.node.parameters.enumerated() {
      let isCallback = callbacks.has(index)
      let domain: String?
      let source: ContractBoundSource
      if isCallback {
        domain = nil
        source = .calls
      } else {
        domain = try getValueDomain(checker, checker.getTypeAtLocation(parameter), parameter)
        argumentCount += 1
        source = .argument(position: argumentCount)
      }
      args.append(
        ContractBound(
          name: scope.names.getFresh(contractBindingNameText(parameter.name)),
          domain: domain,
          source: source
        )
      )
    }
    let outcome = ContractBound(
      name: scope.names.getFresh("exitOk"),
      domain: "BOOLEAN",
      source: .ok
    )
    let value = ContractBound(
      name: scope.names.getFresh("exitValue"),
      domain: try getValueDomain(checker, detailedSignature.returnType, subject.node),
      source: .value
    )
    let error = ContractBound(
      name: scope.names.getFresh("exitError"),
      domain: nil,
      source: .error
    )
    let bound = try formulas.bindContract(
      contract,
      scope,
      args.map { ContractTerm(value: simple($0.name)) },
      (pre: moduleWriter.writer.current, post: moduleWriter.writer.next),
      (
        isReturned: simple(outcome.name),
        value: ContractTerm(value: simple(value.name)),
        error: ContractTerm(value: simple(error.name))
      )
    )
    let precondition = try formulas.lowerPreconditions(contract, bound)
    let promise = try formulas.lowerPromise(contract, bound)
    func getConstrained(_ symbols: ContractSymbols) throws -> ContractValue {
      try formulas.getContractConstrained(contract, symbols, bound)
    }
    let body: ContractValue
    if erasedGhosts == nil {
      body = getAnd(precondition, promise)
    } else {
      var joined = getAnd(
        getOr(simple(outcome.name), try getConstrained(formulas.get(contract).exit)),
        promise
      )
      for (index, argument) in args.enumerated() {
        guard let callback = callbacks.get(index) else { continue }
        let emptyCheck = getBinary(EQUAL, simple(argument.name), simple("<<>>"))
        joined = getAnd(joined, getOr(emptyCheck, try getConstrained(callback)))
      }
      body = getImplication(precondition, joined)
    }
    let usedNames = OrderedSet(contractSplitNonWord(body.text))
    var bounds: [ContractBound] = []
    for argument in args {
      if case .argument = argument.source {
        bounds.append(argument)
      } else if usedNames.has(argument.name) {
        bounds.append(argument)
      }
    }
    for hidden in [outcome, value, error] where usedNames.has(hidden.name) {
      bounds.append(hidden)
    }
    let name = contract.definition.name
    defineAs(name, bounds.map(\.name), body.text)
    let call =
      bounds.isEmpty
      ? name
      : "\(name)(\(bounds.map(\.name).joined(separator: ", ")))"
    return ContractActionSpec(contract: contract, bounds: bounds, call: call)
  }

  if !variables.isEmpty {
    let typeTerms = try variables.map { variable -> String in
      guard let domain = try getValueDomain(checker, variable.type, variable.node) else {
        throw TlaTypeScriptError("Give this variable a type", variable.node)
      }
      return "\(variable.name) \\in \(domain)"
    }
    defineAs(contractModule.generated.typeOk, [], joinTerms("/\\", typeTerms))
  }
  let actions = try contractModule.contracts.entries.map { try defineAction($0.value) }
  if erasedGhosts == nil {
    if let initDef = contractModule.`init` {
      _ = try moduleWriter.writer.define(.operator(initDef))
    }
    for invariant in contractModule.invariants {
      _ = try moduleWriter.writer.define(.operator(invariant))
    }
  } else if let initDef = contractModule.`init`,
    let initBody = initDef.lambda.body,
    let erasedGhosts,
    formulas.isReplayable(initBody, erasedGhosts)
  {
    _ = try moduleWriter.writer.define(.operator(initDef))
  }
  var allNames = names
  allNames.append(contentsOf: moduleWriter.getDefinedNames())
  return ContractSpecification(
    definitions: moduleWriter.getSections().joined(separator: "\n\n"),
    names: allNames,
    actions: actions
  )
}

func lowerPredicate(
  _ lowering: Lowering,
  _ definition: OperatorDefinition,
  _ state: ContractTerm,
  _ scope: ContractScope
) throws -> ContractValue {
  let stateArgs = definition.lambda.parameters.map { _ in state }
  let locals = try lowering.bindParameters(definition.lambda.parameters, stateArgs)
  var boundScope = scope
  boundScope.locals = locals
  boundScope.moduleState = state
  guard let body = definition.lambda.body else {
    throw TlaTypeScriptError("Missing body for \(definition.name)", definition.lambda)
  }
  return try lowering.lowerBody(body, boundScope).value
}

func claimInitialState(
  _ contractModule: ContractModule,
  _ lowering: Lowering,
  _ formulas: ContractFormulas
) throws -> [Claim] {
  guard let initDef = contractModule.`init` else { return [] }
  guard let initBody = initDef.lambda.body else {
    throw TlaTypeScriptError("Missing body for \(initDef.name)", initDef.lambda)
  }
  let names = try contractModule.createLocalNames()
  let state = ContractTerms()
  let fields = OrderedMap<String, ContractTerm>()
  for variable in contractModule.variables {
    guard let source = variable.source else { continue }
    guard let initializer = source.initializer else {
      throw TlaTypeScriptError("Missing initializer for \(variable.field)", source)
    }
    let value = try lowering.lower(
      initializer,
      ContractScope(kind: .code, locals: ContractTerms(), names: names, state: state)
    )
    guard let symbol = getValueSymbol(contractModule.checker, source.name) else {
      throw TlaTypeScriptError("Missing symbol for \(variable.field)", source.name)
    }
    state.set(ObjectIdentifier(symbol), value)
    fields.set(variable.field, value)
  }
  let symbols = try formulas.getStateSymbols(initDef)
  for variable in contractModule.variables {
    if variable.source != nil { continue }
    let current = getState(fields, .current)
    let entered = try lowering.enterBody(
      initBody,
      ContractScope(
        kind: .formula,
        locals: try lowering.bindParameters(initDef.lambda.parameters, [current]),
        names: names,
        moduleState: current
      )
    )
    guard
      let value = try formulas.getWitness(
        entered.result,
        variable.field,
        symbols,
        entered.scope,
        nil
      )
    else {
      throw TlaTypeScriptError(
        "\(initDef.name) doesn't say what \(variable.field) starts at, and no code does: add \(variable.field) === …",
        initDef.node
      )
    }
    fields.set(variable.field, value)
  }
  let goal = try lowerPredicate(
    lowering,
    initDef,
    getState(fields, .current),
    ContractScope(kind: .formula, locals: ContractTerms(), names: names)
  )
  return [
    Claim(
      owner: "init",
      message: "The module starts in a state that \(initDef.name) doesn't allow",
      node: initDef.node,
      assumptions: [],
      goal: goal
    )
  ]
}

func readTemporal(
  _ contractModule: ContractModule,
  _ lowering: Lowering,
  _ definition: OperatorDefinition
) throws -> ContractTemporal {
  guard let body = definition.lambda.body else {
    throw TlaTypeScriptError("Missing body for \(definition.name)", definition.lambda)
  }
  let call: (any ContractSyntaxExpression)?
  if body is any ContractBlock {
    call = nil
  } else if let expr = body as? any ContractSyntaxExpression {
    call = skipWrappers(expr)
  } else {
    call = nil
  }
  let callExpr = call as? any ContractCallExpression
  let kind = callExpr.flatMap { contractGetOperatorName(contractModule, $0.expression) }
  guard let callExpr, let kind,
    kind == "always" || kind == "eventually" || kind == "leadsTo"
  else {
    throw TlaTypeScriptError(
      "tla-ts proves a temporal property of a module as TLA.always(…), TLA.eventually(…) or TLA.leadsTo(…, …)",
      body
    )
  }
  let fields = OrderedMap<String, ContractTerm>()
  for variable in contractModule.variables {
    fields.set(variable.field, ContractTerm(value: simple(variable.name)))
  }
  let current = getState(fields, .current)
  let scope = ContractScope(
    kind: .formula,
    locals: ContractTerms(),
    names: try contractModule.createLocalNames(),
    moduleState: current
  )
  let terms = try callExpr.arguments.map { outer -> String in
    let node = skipWrappers(outer)
    if contractModule.checker.getTypeAtLocation(node).getCallSignatures().isEmpty {
      return try lowering.lower(node, scope).value.text
    }
    let callable = try lowering.getCallable(node, scope)
    if callable.names.count > 1 {
      throw TlaTypeScriptError(
        "tla-ts proves a temporal property of a module over one state at a time: state the step in the contracts",
        node
      )
    }
    return try callable.apply(callable.names.map { _ in current }).value.text
  }
  return ContractTemporal(kind: kind, terms: terms)
}
