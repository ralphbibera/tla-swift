import Foundation

/// A request from `-dumpTrace` to write a trace once the checker finds a violation.
public struct TraceExportRequest: Sendable {
  public let format: String
  public let path: String

  public init(format: String, path: String) {
    self.format = format
    self.path = path
  }
}

/// One state of an error trace, with the action that reached it from the state before it.
struct TraceExportStep {
  let state: State
  let action: Action?

  init(state: State, action: Action? = nil) {
    self.state = state
    self.action = action
  }
}

enum TraceExportError: Error, Equatable, CustomStringConvertible {
  case unsupportedValue(String)
  case missingVariable(String)
  case invalidFingerprintPolynomial(Int)
  case invalidLoopStart(Int)

  var description: String {
    switch self {
    case .unsupportedValue(let kind):
      return "Trace export cannot serialize a value of kind \(kind)."
    case .missingVariable(let name):
      return "Trace state has no value for variable \(name)."
    case .invalidFingerprintPolynomial(let index):
      return "Fingerprint polynomial index \(index) is out of range."
    case .invalidLoopStart(let index):
      return "Lasso loop start \(index) is out of range."
    }
  }
}

/// Exports a trace as TLC's `-dumpTrace json` or `-dumpTrace dot` format.
struct TraceExport {
  let module: Module
  let steps: [TraceExportStep]
  /// The order TLC's state record uses for fields. Defaults to the declaration order.
  let stateOrder: [Symbol]?
  /// The 1-based state that a liveness lasso closes back to, if any.
  let loopStart: Int?
  let loopAction: Action?
  let fingerprintPolynomial: Int

  init(
    module: Module, steps: [TraceExportStep], stateOrder: [Symbol]? = nil,
    loopStart: Int? = nil, loopAction: Action? = nil, fingerprintPolynomial: Int = 0
  ) {
    self.module = module
    self.steps = steps
    self.stateOrder = stateOrder
    self.loopStart = loopStart
    self.loopAction = loopAction
    self.fingerprintPolynomial = fingerprintPolynomial
  }

  private var variables: [Symbol] { module.variables }
  private var fields: [Symbol] { stateOrder ?? variables }

  private func checkLoop() throws {
    guard let loopStart else { return }
    guard loopStart >= 1, loopStart <= steps.count else {
      throw TraceExportError.invalidLoopStart(loopStart)
    }
  }

  // MARK: JSON

  func json() throws -> String {
    try checkLoop()
    var pairs: [String] = []
    for (index, step) in steps.enumerated() {
      let record = try stateRecord(step.state)
      pairs.append("[\(index + 1),\(record)]")
    }
    var edges: [String] = []
    if steps.count > 1 {
      for index in 1..<steps.count {
        edges.append(try edgeJSON(pairs[index - 1], pairs[index], steps[index].action))
      }
    }
    if let loopStart, let last = pairs.last {
      let closing = loopAction ?? steps[0].action
      edges.append(try edgeJSON(last, pairs[loopStart - 1], closing))
    }
    let actions = "[" + edges.joined(separator: ",") + "]"
    let states = "[" + pairs.joined(separator: ",") + "]"
    let names = "[" + variables.map { TraceJSON.string($0.name) }.joined(separator: ",") + "]"
    return "{\"counterexample\":{\"action\":\(actions),\"state\":\(states)},\"vars\":\(names)}"
  }

  private func stateRecord(_ state: State) throws -> String {
    for variable in variables { _ = InternedString.get(variable.name) }
    var fields: [(String, Value)] = []
    fields.reserveCapacity(self.fields.count)
    for variable in self.fields {
      guard let value = state[variable] else {
        throw TraceExportError.missingVariable(variable.name)
      }
      fields.append((variable.name, value))
    }
    return try TraceJSON.object(fields)
  }

  private func edgeJSON(_ source: String, _ target: String, _ action: Action?) throws -> String {
    let text = try actionRecord(action)
    return "[\(source),\(text),\(target)]"
  }

  private func actionRecord(_ action: Action?) throws -> String {
    let name = action?.definition?.name ?? "UnnamedAction"
    let location = action?.expression.location ?? .unknown
    var text = "{\"name\":\(TraceJSON.string(name)),\"location\":\(locationRecord(location))"
    if let definition = action?.definition {
      var parameters: [(String, Value)] = []
      for parameter in definition.parameters {
        guard case .value(let value)? = action?.context?.lookup(parameter) else { continue }
        parameters.append((parameter.name, value))
      }
      if !parameters.isEmpty {
        text += ",\"context\":\(try TraceJSON.object(parameters))"
        text += ",\"parameters\":["
        text += parameters.map { TraceJSON.string($0.0) }.joined(separator: ",")
        text += "]"
      }
    }
    return text + "}"
  }

  private func locationRecord(_ location: Location) -> String {
    "{\"beginLine\":\(location.beginLine),\"beginColumn\":\(location.beginColumn),"
      + "\"endLine\":\(location.endLine),\"endColumn\":\(location.endColumn),"
      + "\"module\":\(TraceJSON.string(location.module))}"
  }


  // MARK: TLC binary trace

  /// The `CounterExample` record that TLC writes for this trace.
  func tlcCounterexampleValue() throws -> Value {
    try checkLoop()
    var stateTuples: [Value] = []
    var stateRecords: [Value] = []
    for (index, step) in steps.enumerated() {
      let record = try stateRecordValue(step.state)
      stateRecords.append(record)
      stateTuples.append(.tuple(TupleValue([.integer(Int32(index + 1)), record])))
    }
    var actionTuples: [Value] = []
    for index in 1..<max(steps.count, 1) where index < steps.count {
      actionTuples.append(
        .tuple(TupleValue([
          stateTuples[index - 1], try actionValue(steps[index].action), stateTuples[index],
        ])))
    }
    if let loopStart {
      actionTuples.append(
        .tuple(TupleValue([
          stateTuples[steps.count - 1], try actionValue(loopAction ?? steps[0].action),
          stateTuples[loopStart - 1],
        ])))
    }
    let counterexample = RecordValue(
      names: [InternedString.get("action"), InternedString.get("state")],
      values: [
        .set(EnumeratedSet(actionTuples, isNormalized: true)),
        .set(EnumeratedSet(stateTuples, isNormalized: true)),
      ],
      isNormalized: false)
    counterexample.normalize()
    return .record(counterexample)
  }

  /// The value that TLC's `_TLCTraceSerialize` writes for this counterexample.
  func tlcValue() throws -> Value {
    let counterexample = try tlcCounterexampleValue()
    let vars = EnumeratedSet(
      variables.map { Value.string($0.name) }, isNormalized: false)
    try vars.normalize()
    let root = RecordValue(
      names: [InternedString.get("counterexample"), InternedString.get("vars")],
      values: [counterexample, .set(vars)], isNormalized: false)
    root.normalize()
    return .record(root)
  }

  private func stateRecordValue(_ state: State) throws -> Value {
    for variable in variables { _ = InternedString.get(variable.name) }
    var names: [InternedString] = []
    var values: [Value] = []
    for variable in fields {
      guard let value = state[variable] else {
        throw TraceExportError.missingVariable(variable.name)
      }
      names.append(InternedString.get(variable.name))
      values.append(value)
    }
    let record = RecordValue(names: names, values: values, isNormalized: false)
    record.normalize()
    return .record(record)
  }

  private func actionValue(_ action: Action?) throws -> Value {
    let name = action?.definition?.name ?? "UnnamedAction"
    let location = action?.expression.location ?? .unknown
    var names: [InternedString] = [InternedString.get("location"), InternedString.get("name")]
    var values: [Value] = [
      .record(
        RecordValue(
          names: [
            InternedString.get("beginLine"), InternedString.get("beginColumn"),
            InternedString.get("endLine"), InternedString.get("endColumn"),
            InternedString.get("module"),
          ],
          values: [
            .integer(Int32(location.beginLine)), .integer(Int32(location.beginColumn)),
            .integer(Int32(location.endLine)), .integer(Int32(location.endColumn)),
            .string(location.module),
          ], isNormalized: false)),
      .string(name),
    ]
    if let definition = action?.definition {
      var parameterNames: [InternedString] = []
      var parameterValues: [Value] = []
      for parameter in definition.parameters {
        guard case .value(let value)? = action?.context?.lookup(parameter) else { continue }
        parameterNames.append(InternedString.get(parameter.name))
        parameterValues.append(value)
      }
      if !parameterValues.isEmpty {
        let context = RecordValue(
          names: parameterNames, values: parameterValues, isNormalized: false)
        context.normalize()
        names.append(InternedString.get("context"))
        values.append(.record(context))
        names.append(InternedString.get("parameters"))
        values.append(.tuple(TupleValue(parameterNames.map { .string($0) })))
      }
    }
    let record = RecordValue(names: names, values: values, isNormalized: false)
    record.normalize()
    return .record(record)
  }

  // MARK: DOT

  func dot() throws -> String {
    try checkLoop()
    guard FP64.polynomials.indices.contains(fingerprintPolynomial) else {
      throw TraceExportError.invalidFingerprintPolynomial(fingerprintPolynomial)
    }
    var text = "digraph MyGraph {"
    var fingerprints: [Int64] = []
    for (index, step) in steps.enumerated() {
      let value = try stateTuple(step.state, number: index + 1)
      fingerprints.append(
        Int64(
          bitPattern: try FP64.valueFingerprint(value, polynomialIndex: fingerprintPolynomial)))
      let label = try Self.dotNodeLabel(for: step.state, variables: variables)
      text += "\(fingerprints.last!)[label=\(label)];"
    }
    if steps.count > 1 {
      for index in 1..<steps.count {
        let label = dotStringLiteral(actionName(steps[index].action))
        text += "\(fingerprints[index - 1])->\(fingerprints[index])[label=\(label)];"
      }
    }
    if let loopStart {
      let label = dotStringLiteral(actionName(loopAction ?? steps[0].action))
      text += "\(fingerprints.last!)->\(fingerprints[loopStart - 1])[label=\(label)];"
    }
    return text + "}"
  }

  /// The label TLC's `_DotTrace` gives a state: the state values, each printed as TLA+,
  /// in the reverse of the record domain order, each followed by a newline.
  static func dotNodeLabel(for state: State, variables: [Symbol]) throws -> String {
    for variable in variables { _ = InternedString.get(variable.name) }
    let ordered = variables.sorted {
      InternedString.get($0.name).compare(InternedString.get($1.name)) < 0
    }
    var content = ""
    for variable in ordered {
      guard let value = state[variable] else {
        throw TraceExportError.missingVariable(variable.name)
      }
      content = value.description + "\n" + content
    }
    return "\"" + Value.escape(content) + "\""
  }

  private func actionName(_ action: Action?) -> String {
    action?.definition?.name ?? "UnnamedAction"
  }

  private func dotStringLiteral(_ text: String) -> String {
    "\"" + Value.escape(text) + "\""
  }

  private func stateTuple(_ state: State, number: Int) throws -> Value {
    for variable in variables { _ = InternedString.get(variable.name) }
    var names: [InternedString] = []
    var values: [Value] = []
    for variable in variables {
      guard let value = state[variable] else {
        throw TraceExportError.missingVariable(variable.name)
      }
      names.append(InternedString.get(variable.name))
      values.append(value)
    }
    let record = RecordValue(names: names, values: values, isNormalized: false)
    return .tuple(TupleValue([.integer(Int32(number)), .record(record)]))
  }
}

enum TraceJSON {
  static func object(_ fields: [(String, Value)]) throws -> String {
    var entries: [String] = []
    entries.reserveCapacity(fields.count)
    for (name, value) in fields {
      entries.append(string(name) + ":" + (try encode(value)))
    }
    return "{" + entries.joined(separator: ",") + "}"
  }

  static func encode(_ value: Value) throws -> String {
    switch value {
    case .bool(let isTrue):
      return isTrue ? "true" : "false"
    case .integer(let number):
      return String(number)
    case .string(let string):
      return Self.string(string.text)
    case .model(let model):
      return Self.string(model.name.text)
    case .tuple(let tuple):
      return try array(tuple.elements)
    case .record(let record):
      return try object(zip(record.names, record.values).map { ($0.0.text, $0.1) })
    case .function(let function):
      return try functionNode(function)
    case .lambda(let lambda):
      return try functionNode(lambda.convert())
    case .interval(let interval):
      let elements = interval.isEmpty ? [] : (interval.low...interval.high).map { Value.integer($0) }
      return try array(elements)
    case .set, .functionSet, .recordSet, .tupleSet, .powerset, .kSubset, .filtered, .union,
      .intersection, .difference, .bigUnion:
      let set = try value.convertToCachedSet()
      return try array(set.elements)
    case .infinite(let set):
      throw TraceExportError.unsupportedValue(set.name)
    case .operation:
      throw TraceExportError.unsupportedValue("operator")
    }
  }

  private static func array(_ values: [Value]) throws -> String {
    "[" + (try values.map { try encode($0) }).joined(separator: ",") + "]"
  }

  private static func functionNode(_ function: FunctionValue) throws -> String {
    if let interval = function.interval {
      if interval.isEmpty || interval.low == 1 {
        return try array(function.values)
      }
      let fields = zip(function.domainElements, function.values).map {
        ($0.0.description, $0.1)
      }
      return try object(fields)
    }
    let domain = function.domain
    if domain.allSatisfy({
      if case .integer = $0 { return true }
      return false
    }) {
      try function.normalize()
    }
    var fields: [(String, Value)] = []
    for (key, value) in zip(function.domain, function.values) {
      let name: String
      if case .string(let string) = key { name = string.text } else { name = key.description }
      fields.append((name, value))
    }
    return try object(fields)
  }

  static func string(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
      switch scalar.value {
      case 0x22: result += "\\\""
      case 0x5C: result += "\\\\"
      case 0x08: result += "\\b"
      case 0x0C: result += "\\f"
      case 0x0A: result += "\\n"
      case 0x0D: result += "\\r"
      case 0x09: result += "\\t"
      case 0..<0x20, 0x2028, 0x2029:
        result += String(format: "\\u%04x", scalar.value)
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    return result + "\""
  }
}
