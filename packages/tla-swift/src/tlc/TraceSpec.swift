import Foundation

struct TraceSpecInput {
  let module: String
  let specName: String
  let rawConstants: [String]
  let states: [[(String, String)]]
  let loopStart: Int?
  let modelValues: [ModelValue]
  let isDefined: (String) -> Bool

  init(
    module: String,
    specName: String,
    rawConstants: [String] = [],
    states: [[(String, String)]],
    loopStart: Int? = nil,
    modelValues: [ModelValue] = [],
    isDefined: @escaping (String) -> Bool = { _ in false }
  ) {
    self.module = module
    self.specName = specName
    self.rawConstants = rawConstants
    self.states = states
    self.loopStart = loopStart
    self.modelValues = modelValues
    self.isDefined = isDefined
  }
}

private let indentText = "    "
private let separatorText = "\n----\n"
private let closingTag = String(repeating: "=", count: 77) + "\n"
private let lassoStart = "_TTraceLassoStart"
private let lassoEnd = "_TTraceLassoEnd"

private func zeroPad(_ value: Int, _ width: Int = 2) -> String {
  let text = String(value)
  return text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
}

private func formatJavaDate(_ date: Date) -> String {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
  return formatter.string(from: date)
}

private func splitLines(_ text: String) -> [String] {
  var lines = text.components(separatedBy: "\n")
  while lines.count > 1 && lines.last == "" { lines.removeLast() }
  return lines
}

private func indent(_ text: String, _ depth: Int) -> String {
  let prefix = String(repeating: indentText, count: depth)
  return prefix + splitLines(text).joined(separator: "\n" + prefix)
}

private func getPrimer(_ module: String, _ extendedModules: [String]) -> String {
  "---- MODULE \(module) ----\nEXTENDS \(extendedModules.joined(separator: ", "))\n\n"
}

private func getConjunction(_ state: [(String, String)], prefix: String? = nil) -> String {
  var lines: [String] = []
  if let prefix { lines.append(prefix) }
  lines.append(contentsOf: state.map { "\($0.0) = (\($0.1))" })
  return indent(lines.joined(separator: "\n/\\\n"), 2)
}

private func getInstance(_ name: String, _ module: String, _ definition: String) -> String {
  "\(name) ==\n\(indentText)LET \(module) == INSTANCE \(module)\n\(indentText)IN \(module)!\(definition)\n----\n"
}

private func getExpressionStub(_ specName: String, _ variables: [String]) -> String {
  let variable = variables.first
  let examples =
    variable == nil
    ? ""
    : """
      \\* ,_\(variable!)Unchanged |-> \(variable!) = \(variable!)'

      \\* Format the `\(variable!)` variable as Json value.
      \\* ,_\(variable!)Json |->
      \\*     LET J == INSTANCE Json
      \\*     IN J!ToJson(\(variable!))

      \\* Lastly, you may build expressions over arbitrary sets of states by
      \\* leveraging the _TETrace operator.  For example, this is how to
      \\* count the number of times a spec variable changed up to the current
      \\* state in the trace.
      \\* ,_\(variable!)ModCount |->
      \\*     LET F[s \\in DOMAIN _TETrace] ==
      \\*         IF s = 1 THEN 0
      \\*         ELSE IF _TETrace[s].\(variable!) # _TETrace[s-1].\(variable!)
      \\*             THEN 1 + F[s-1] ELSE F[s-1]
      \\*     IN F[_TEPosition - 1]

      """
  let assignments = variables.map { "\($0) |-> \($0)" }.joined(separator: "\n,")
  let body = """
    \\* To hide variables of the `\(specName)` spec from the error trace,
    \\* remove the variables below.  The trace will be written in the order
    \\* of the fields of this record.
    \(assignments)

    \\* Put additional constant-, state-, and action-level expressions here:
    \\* ,_stateNumber |-> _TEPosition
    \(examples)
    """
  return "expression == \n\(indentText)[\n\(indent(body, 2))\n\(indentText)]\n\n"
}

func formatTraceSpecState(_ state: [(String, Value)]) -> [(String, String)] {
  state.map { ($0.0, $0.1.description) }
}

func writeTraceSpec(_ input: TraceSpecInput) -> String? {
  let loopStart = input.loopStart
  let states = input.states.map { state in
    getHashMapOrder(state.map { $0.0 }, getJavaHashCode).map { name in
      (name, state.first { $0.0 == name }!.1)
    }
  }
  if states.count + (loopStart == nil ? 0 : 1) <= 1 { return nil }
  let variables = input.states[0].map { $0.0 }
  let specName = input.specName
  let final = states[states.count - 1]
  let isStuttering = loopStart == states.count - 1
  let isLasso = loopStart != nil && !isStuttering

  let declaredNames = Set(input.rawConstants.map { String($0.components(separatedBy: " = ")[0]) })
  let orderedModelValues = getHashMapOrder(input.modelValues, {
    let fingerprint = (try? FP64.valueFingerprint(.model($0))) ?? 0
    return getLongHash(Int64(bitPattern: fingerprint))
  })
  var constantLines: [String] = input.rawConstants.map { indent($0, 1) }
  constantLines += orderedModelValues.filter { !declaredNames.contains($0.name.text) }.map {
    indent("\($0.name.text) = \($0.name.text)", 1)
  }
  if isLasso {
    constantLines.append("\(lassoStart) = \(loopStart! + 1)")
    constantLines.append("\(lassoEnd) = \(states.count)")
  }
  let teConstants =
    input.modelValues.filter { !input.isDefined($0.name.text) }.map { $0.name.text }
    + (isLasso ? [lassoStart, lassoEnd] : [])
  let teConstantsModule = "\(specName)_TEConstants"
  let constantModules = getHashMapOrder(
    ["TLC"] + (teConstants.count > 0 ? [teConstantsModule] : []), getJavaHashCode)
  let extendedModules = getHashMapOrder(
    ["Toolbox", "TLCExt", "Naturals", "Sequences"] + constantModules + [specName],
    getJavaHashCode)
  let expressionModule = "\(specName)_TEExpression"
  let traceModule = "\(specName)_TETrace"

  let property: (config: String, definition: String)
  if isStuttering {
    property = (
      "\nPROPERTY\n    _prop\n",
      "\n_prop ==\n\(indentText)~<>[](\n\(getConjunction(final))\n\(indentText))"
    )
  } else if isLasso {
    let inner =
      "~(([]<>(\n\(getConjunction(final))\n))/\\([]<>(\n\(getConjunction(states[loopStart!]))\n)))"
    property = (
      "\nPROPERTY\n    _prop\n", "\n_prop ==\n\(indent(inner, 1))"
    )
  } else {
    property = (
      "\nINVARIANT\n    _inv\n",
      "\n_inv ==\n\(indentText)~(\n\(getConjunction(final, prefix: "TLCGet(\"level\") = Len(_TETrace)"))\n\(indentText))"
    )
  }
  let lassoStep =
    isLasso
    ? "\(indentText)\(indentText)   \\/ /\\ i = \(lassoEnd)\n\(indentText)\(indentText)      /\\ j = \(lassoStart)\n"
    : ""
  let next =
    "_next ==\n    /\\ \\E i,j \\in DOMAIN _TETrace:\n        /\\ \\/ /\\ j = i + 1\n              /\\ i = TLCGet(\"level\")\n\(lassoStep)"
    + variables.map {
      "        /\\ \($0)  = _TETrace[i].\($0)\n        /\\ \($0)' = _TETrace[j].\($0)\n"
    }.joined()
    + "\n"
    + """
      \\* Uncomment the ASSUME below to write the states of the error trace
      \\* to the given file in Json format. Note that you can pass any tuple
      \\* to `JsonSerialize`. For example, a sub-sequence of _TETrace.
          \\* ASSUME
          \\*     LET J == INSTANCE Json
          \\*         IN J!JsonSerialize("\(input.module).json", _TETrace)

      """ + "\n"
  let view: (config: String, definition: String) =
    isLasso
    ? (
      "\nVIEW\n    _view\n",
      "\n_view ==\n\(indentText)<<\(variables.joined(separator: ", ")), IF TLCGet(\"level\") = \(lassoEnd) + 1 THEN \(lassoStart) ELSE TLCGet(\"level\")>>\n"
    )
    : ("", "")
  let deserializedTrace =
    "\n\(getPrimer(traceModule, getHashMapOrder(["IOUtils"] + constantModules + [specName], getJavaHashCode)))trace == IODeserialize(\"\(input.module).bin\", TRUE)\n\n\(closingTag)"
  var traceFunction: [String] = ["\(indentText)<<\n"]
  for (index, state) in states.enumerated() {
    traceFunction.append("\(index > 0 ? ",\n" : "")\(indentText)([")
    for (position, assignment) in state.enumerated() {
      traceFunction.append("\(position > 0 ? "," : "")\(assignment.0) |-> ")
      traceFunction.append(assignment.1)
    }
    traceFunction.append("])")
  }
  traceFunction.append("\n\(indentText)>>\(separatorText)\n")

  var tla: [String] = [
    getPrimer(input.module, extendedModules),
    "\(getInstance("_expression", expressionModule, "expression"))\n",
    getInstance("_trace", traceModule, "trace"),
    property.definition,
    "\(separatorText)\n",
    "_init ==\n",
    variables.map { "\(indentText)/\\ \($0) = _TETrace[1].\($0)\n" }.joined(),
    "----\n\n",
    next,
    view.definition,
    closingTag,
    "\n",
    " Note that you can extract this module `\(expressionModule)`\n",
    "  to a dedicated file to reuse `expression` (the module in the \n",
    "  dedicated `\(expressionModule).tla` file takes precedence \n",
    "  over the module `\(expressionModule)` below).",
    "\n\n\(getPrimer(expressionModule, extendedModules))\(getExpressionStub(specName, variables))\(closingTag)\n\n",
    "\n",
    "Parsing and semantic processing can take forever if the trace below is long.\n",
    " In this case, it is advised to uncomment the module below to deserialize the\n",
    " trace from a generated binary file.\n",
    "\n\\*\(deserializedTrace.replacingOccurrences(of: "\n", with: "\n\\*"))\n\n",
    getPrimer(traceModule, getHashMapOrder(constantModules + [specName], getJavaHashCode)),
    "trace == \n",
  ]
  tla.append(contentsOf: traceFunction)
  tla.append("\n")
  if teConstants.count > 0 {
    tla.append(contentsOf: [
      closingTag,
      "\n",
      getPrimer(teConstantsModule, [specName]),
      "CONSTANTS \(teConstants.joined(separator: ", "))\n\n",
    ])
  }
  tla.append(closingTag)

  var config: [String] = [
    "\n---- CONFIG \(input.module) ----\n",
    constantLines.count > 0 ? "CONSTANTS\n\(constantLines.map { "\($0)\n" }.joined())" : "",
    property.config,
    "\nCHECK_DEADLOCK\n    \\* CHECK_DEADLOCK off because of PROPERTY or INVARIANT above.\n    FALSE",
    "\n\nINIT\n    _init\n",
    "\nNEXT\n    _next\n",
    view.config,
    "\nCONSTANT\n    _TETrace <- _trace\n",
    "\nALIAS\n    _expression\n",
    closingTag,
    "\\* Generated on \(formatJavaDate(Date()))",
  ]
  return (tla + config).joined()
}

func writeTraceSpecFile(
  states: [State], specification: Specification, options: CheckOptions, reporter: Reporter
) {
  guard !states.isEmpty, let moduleName = options.traceSpecModule,
    let directory = options.traceSpecDirectory, let path = options.traceSpecPath
  else { return }
  let recorded: [[(String, String)]] = states.map { state in
    formatTraceSpecState(
      specification.module.variables.map { ($0.name, state[$0] ?? .string("null")) })
  }
  guard
    let text = writeTraceSpec(
      TraceSpecInput(module: moduleName, specName: specification.module.name, states: recorded))
  else { return }
  let target = URL(fileURLWithPath: path)
  try? FileManager.default.createDirectory(
    at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
  guard (try? text.write(to: target, atomically: true, encoding: .utf8)) != nil else { return }
  reporter.deferReport(
    Code.teSpecGenerationComplete, .none, [options.traceSpecDisplayPath ?? path])
}
