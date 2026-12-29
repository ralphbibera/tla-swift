/// tla-ts src/tlc/trace-spec.ts
import Foundation

struct TraceSpecInput {
  var module: String
  var specName: String
  var rawConstants: [String]
  var states: [OrderedMap<String, String>]
  var loopStart: Int?
  var modelValues: [ModelValue]
  var isDefined: (String) -> Bool
}

private let traceSpecIndent = "    "
private let traceSpecSeparator = "\n----\n"
private let traceSpecClosingTag = String(repeating: "=", count: 77) + "\n"
private let lassoStart = "_TTraceLassoStart"
private let lassoEnd = "_TTraceLassoEnd"
private let englishWeekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
private let englishMonths = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
]

private func formatJavaDate(_ date: Date) -> String {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .current
  let parts = calendar.dateComponents(
    [.weekday, .month, .day, .hour, .minute, .second, .year], from: date)
  let weekday = englishWeekdays[(parts.weekday ?? 1) - 1]
  let month = englishMonths[(parts.month ?? 1) - 1]
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US")
  formatter.calendar = calendar
  formatter.timeZone = calendar.timeZone
  formatter.dateFormat = "zzz"
  let timeZoneName = formatter.string(from: date)
  return
    "\(weekday) \(month) \(zeroPad(parts.day ?? 0)) \(zeroPad(parts.hour ?? 0)):\(zeroPad(parts.minute ?? 0)):\(zeroPad(parts.second ?? 0)) \(timeZoneName) \(parts.year ?? 0)"
}

private func splitTraceSpecLines(_ text: String) -> [String] {
  var lines = text.components(separatedBy: "\n")
  while lines.count > 1 && lines.last == "" { lines.removeLast() }
  return lines
}

private func indent(_ text: String, _ depth: Int) -> String {
  let prefix = String(repeating: traceSpecIndent, count: depth)
  return prefix + splitTraceSpecLines(text).joined(separator: "\n\(prefix)")
}

private func getPrimer(_ module: String, _ extendedModules: [String]) -> String {
  "---- MODULE \(module) ----\nEXTENDS \(extendedModules.joined(separator: ", "))\n\n"
}

private func getConjunction(_ state: [(String, String)], _ prefix: String? = nil) -> String {
  var parts: [String] = []
  if let prefix { parts.append(prefix) }
  for assignment in state { parts.append("\(assignment.0) = (\(assignment.1))") }
  return indent(parts.joined(separator: "\n/\\\n"), 2)
}

private func getInstance(_ name: String, _ module: String, _ definition: String) -> String {
  "\(name) ==\n\(traceSpecIndent)LET \(module) == INSTANCE \(module)\n\(traceSpecIndent)IN \(module)!\(definition)\n----\n"
}

private func getExpressionStub(_ specName: String, _ variables: [String]) -> String {
  let examples: String
  if let variable = variables.first {
    examples = """
      \\* ,_\(variable)Unchanged |-> \(variable) = \(variable)'

      \\* Format the `\(variable)` variable as Json value.
      \\* ,_\(variable)Json |->
      \\*     LET J == INSTANCE Json
      \\*     IN J!ToJson(\(variable))

      \\* Lastly, you may build expressions over arbitrary sets of states by
      \\* leveraging the _TETrace operator.  For example, this is how to
      \\* count the number of times a spec variable changed up to the current
      \\* state in the trace.
      \\* ,_\(variable)ModCount |->
      \\*     LET F[s \\in DOMAIN _TETrace] ==
      \\*         IF s = 1 THEN 0
      \\*         ELSE IF _TETrace[s].\(variable) # _TETrace[s-1].\(variable)
      \\*             THEN 1 + F[s-1] ELSE F[s-1]
      \\*     IN F[_TEPosition - 1]

      """
  } else {
    examples = ""
  }
  let fields = variables.map { "\($0) |-> \($0)" }.joined(separator: "\n,")
  let body = """
    \\* To hide variables of the `\(specName)` spec from the error trace,
    \\* remove the variables below.  The trace will be written in the order
    \\* of the fields of this record.
    \(fields)

    \\* Put additional constant-, state-, and action-level expressions here:
    \\* ,_stateNumber |-> _TEPosition
    \(examples)
    """
  return "expression == \n\(traceSpecIndent)[\n\(indent(body, 2))\n\(traceSpecIndent)]\n\n"
}

func formatTraceSpecState(_ state: StateRecord) throws -> OrderedMap<String, String> {
  let result = OrderedMap<String, String>()
  for index in 0..<min(state.names.count, state.values.count) {
    result.set(state.names[index].text, try formatValue(state.values[index]))
  }
  return result
}

func writeTraceSpec(_ input: TraceSpecInput) throws -> String? {
  let loopStart = input.loopStart
  let states: [[(String, String)]] = input.states.map { state in
    getHashMapOrder(state.entries.map(\.key), { getJavaHashCode(TlaString.get($0)) }).map { name in
      (name, state.get(name) ?? "")
    }
  }
  if states.count + (loopStart == nil ? 0 : 1) <= 1 { return nil }
  let variables = input.states[0].entries.map(\.key)
  let specName = input.specName
  let final = states[states.count - 1]
  let isStuttering = loopStart == states.count - 1
  let isLasso = loopStart != nil && !isStuttering

  let declaredNames = Set(
    input.rawConstants.map { $0.components(separatedBy: " = ")[0] })
  var constantLines: [String] = input.rawConstants.map { indent($0, 1) }
  // Deviation from TLC: TraceExplorationSpec#generate drops its filter's result, so TLC repeats a model value the configuration assigns.
  let modelIndices = try getHashMapOrder(input.modelValues.indices) { index in
    getLongHash(Int64(bitPattern: try getTlcFingerprint([.object(input.modelValues[index])])))
  }
  for index in modelIndices {
    let value = input.modelValues[index]
    if !declaredNames.contains(value.name.text) {
      constantLines.append(indent("\(value.name.text) = \(value.name.text)", 1))
    }
  }
  if let loopStart, isLasso {
    constantLines.append("\(lassoStart) = \(loopStart + 1)")
    constantLines.append("\(lassoEnd) = \(states.count)")
  }
  var teConstants = input.modelValues
    .filter { !input.isDefined($0.name.text) }
    .map(\.name.text)
  if isLasso {
    teConstants.append(lassoStart)
    teConstants.append(lassoEnd)
  }
  let teConstantsModule = "\(specName)_TEConstants"
  let constantModules = getHashMapOrder(
    ["TLC"] + (teConstants.isEmpty ? [] : [teConstantsModule]),
    { getJavaHashCode(TlaString.get($0)) })
  let extendedModules = getHashMapOrder(
    ["Toolbox", "TLCExt", "Naturals", "Sequences"] + constantModules + [specName],
    { getJavaHashCode(TlaString.get($0)) })
  let expressionModule = "\(specName)_TEExpression"
  let traceModule = "\(specName)_TETrace"

  let propertyConfig: String
  let propertyDefinition: String
  if isStuttering {
    propertyConfig = "\nPROPERTY\n    _prop\n"
    propertyDefinition =
      "\n_prop ==\n\(traceSpecIndent)~<>[](\n\(getConjunction(final))\n\(traceSpecIndent))"
  } else if let loopStart, isLasso {
    propertyConfig = "\nPROPERTY\n    _prop\n"
    propertyDefinition =
      "\n_prop ==\n\(indent("~(([]<>(\n\(getConjunction(final))\n))/\\([]<>(\n\(getConjunction(states[loopStart]))\n)))", 1))"
  } else {
    propertyConfig = "\nINVARIANT\n    _inv\n"
    propertyDefinition =
      "\n_inv ==\n\(traceSpecIndent)~(\n\(getConjunction(final, "TLCGet(\"level\") = Len(_TETrace)"))\n\(traceSpecIndent))"
  }
  let lassoStep =
    isLasso
    ? "\(traceSpecIndent)\(traceSpecIndent)   \\/ /\\ i = \(lassoEnd)\n\(traceSpecIndent)\(traceSpecIndent)      /\\ j = \(lassoStart)\n"
    : ""
  let nextVariables = variables.map { name in
    "        /\\ \(name)  = _TETrace[i].\(name)\n        /\\ \(name)' = _TETrace[j].\(name)\n"
  }.joined()
  let next = """
    _next ==
        /\\ \\E i,j \\in DOMAIN _TETrace:
            /\\ \\/ /\\ j = i + 1
                  /\\ i = TLCGet("level")
    \(lassoStep)\(nextVariables)
    \\* Uncomment the ASSUME below to write the states of the error trace
    \\* to the given file in Json format. Note that you can pass any tuple
    \\* to `JsonSerialize`. For example, a sub-sequence of _TETrace.
        \\* ASSUME
        \\*     LET J == INSTANCE Json
        \\*         IN J!JsonSerialize("\(input.module).json", _TETrace)


    """
  // MCError#isLassoWithDuplicates counts the state a lasso goes back to, so TLC views every lasso.
  let viewConfig = isLasso ? "\nVIEW\n    _view\n" : ""
  let viewDefinition =
    isLasso
    ? "\n_view ==\n\(traceSpecIndent)<<\(variables.joined(separator: ", ")), IF TLCGet(\"level\") = \(lassoEnd) + 1 THEN \(lassoStart) ELSE TLCGet(\"level\")>>\n"
    : ""
  let deserializedTrace =
    "\n\(getPrimer(traceModule, getHashMapOrder(["IOUtils"] + constantModules + [specName], { getJavaHashCode(TlaString.get($0)) })))trace == IODeserialize(\"\(input.module).bin\", TRUE)\n\n\(traceSpecClosingTag)"
  var traceFunction: [String] = ["\(traceSpecIndent)<<\n"]
  for (index, state) in states.enumerated() {
    traceFunction.append("\(index > 0 ? ",\n" : "")\(traceSpecIndent)([")
    for (position, assignment) in state.enumerated() {
      traceFunction.append("\(position > 0 ? "," : "")\(assignment.0) |-> ")
      traceFunction.append(assignment.1)
    }
    traceFunction.append("])")
  }
  traceFunction.append("\n\(traceSpecIndent)>>\(traceSpecSeparator)\n")

  let initBody = variables.map { "\(traceSpecIndent)/\\ \($0) = _TETrace[1].\($0)\n" }.joined()
  let traceModules = getHashMapOrder(
    constantModules + [specName], { getJavaHashCode(TlaString.get($0)) })
  var tla: [String] = [
    getPrimer(input.module, extendedModules),
    "\(getInstance("_expression", expressionModule, "expression"))\n",
    getInstance("_trace", traceModule, "trace"),
    propertyDefinition,
    "\(traceSpecSeparator)\n",
    "_init ==\n",
    initBody,
    "----\n\n",
    next,
    viewDefinition,
    traceSpecClosingTag,
    "\n",
    " Note that you can extract this module `\(expressionModule)`\n",
    "  to a dedicated file to reuse `expression` (the module in the \n",
    "  dedicated `\(expressionModule).tla` file takes precedence \n",
    "  over the module `\(expressionModule)` below).",
    "\n\n\(getPrimer(expressionModule, extendedModules))\(getExpressionStub(specName, variables))\(traceSpecClosingTag)\n\n",
    "\n",
    "Parsing and semantic processing can take forever if the trace below is long.\n",
    " In this case, it is advised to uncomment the module below to deserialize the\n",
    " trace from a generated binary file.\n",
    "\n\\*\(deserializedTrace.replacingOccurrences(of: "\n", with: "\n\\*"))\n\n",
    getPrimer(traceModule, traceModules),
    "trace == \n",
  ]
  tla.append(contentsOf: traceFunction)
  tla.append("\n")
  if !teConstants.isEmpty {
    tla.append(traceSpecClosingTag)
    tla.append("\n")
    tla.append(getPrimer(teConstantsModule, [specName]))
    tla.append("CONSTANTS \(teConstants.joined(separator: ", "))\n\n")
  }
  tla.append(traceSpecClosingTag)
  let config: [String] = [
    "\n---- CONFIG \(input.module) ----\n",
    constantLines.isEmpty ? "" : "CONSTANTS\n\(constantLines.map { "\($0)\n" }.joined())",
    propertyConfig,
    "\nCHECK_DEADLOCK\n    \\* CHECK_DEADLOCK off because of PROPERTY or INVARIANT above.\n    FALSE",
    "\n\nINIT\n    _init\n",
    "\nNEXT\n    _next\n",
    viewConfig,
    "\nCONSTANT\n    _TETrace <- _trace\n",
    "\nALIAS\n    _expression\n",
    traceSpecClosingTag,
    "\\* Generated on \(formatJavaDate(Date()))",
  ]
  return (tla + config).joined()
}
