import Foundation

struct TraceReplayLoadError: Error {
  let path: String
  let reason: String
  var detail: String?
}

/// A trace loaded by `-loadTrace tlc` that constrains states by their level.
struct TraceReplay {
  struct StateAtLevel {
    let level: Int
    let values: [String: Value]
  }

  let states: [StateAtLevel]
  let variables: Set<String>
  let lassoLevel: Int
  private let jsonStates: [Int: [String: Any]]
  private let loadError: TraceReplayLoadError?

  private init(
    states: [StateAtLevel], variables: Set<String>, lassoLevel: Int,
    jsonStates: [Int: [String: Any]] = [:], loadError: TraceReplayLoadError? = nil
  ) {
    self.states = states
    self.variables = variables
    self.lassoLevel = lassoLevel
    self.jsonStates = jsonStates
    self.loadError = loadError
  }

  static func load(path: String) throws -> TraceReplay {
    let value = try ValueStream.readTraceFile(path: path)
    guard let root = try value.toRecord() else {
      throw EvaluationError("The trace file \(path) does not contain a trace record.")
    }
    guard let counterexampleValue = root.get(InternedString.get("counterexample")),
      let counterexample = try counterexampleValue.toRecord(),
      let stateValue = counterexample.get(InternedString.get("state")),
      let varsValue = root.get(InternedString.get("vars"))
    else {
      throw EvaluationError("The trace file \(path) does not contain a counterexample.")
    }
    let vars = try varsValue.convertToCachedSet()
    var variables = Set<String>()
    for element in vars.elements {
      if case .string(let name) = element { variables.insert(name.text) }
    }
    let stateSet = try stateValue.convertToCachedSet()
    var states: [StateAtLevel] = []
    for element in stateSet.elements {
      guard let pair = try element.toTuple(), pair.elements.count == 2,
        case .integer(let level) = pair.elements[0],
        let record = try pair.elements[1].toRecord()
      else { continue }
      record.normalize()
      var values: [String: Value] = [:]
      for (name, item) in zip(record.names, record.values) { values[name.text] = item }
      states.append(StateAtLevel(level: Int(level), values: values))
    }
    states.sort { $0.level < $1.level }
    var lassoLevel = 0
    if let actionValue = counterexample.get(InternedString.get("action")),
      let actionSet = try? actionValue.convertToCachedSet()
    {
      for element in actionSet.elements {
        guard let triple = try? element.toTuple(), triple.elements.count == 3,
          let source = try? triple.elements[0].toTuple(),
          let target = try? triple.elements[2].toTuple(),
          source.elements.count == 2, target.elements.count == 2,
          case .integer(let sourceLevel) = source.elements[0],
          case .integer(let targetLevel) = target.elements[0],
          targetLevel <= sourceLevel
        else { continue }
        lassoLevel = Int(targetLevel)
        break
      }
    }
    return TraceReplay(states: states, variables: variables, lassoLevel: lassoLevel)
  }

  static func loadJSON(path: String) throws -> TraceReplay {
    let data: Data
    do {
      data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
      let ns = error as NSError
      let reason: String
      switch ns.code {
      case NSFileReadNoSuchFileError: reason = "No such file or directory"
      case NSFileReadNoPermissionError: reason = "Permission denied"
      default: reason = ns.localizedDescription
      }
      return TraceReplay(
        states: [], variables: [], lassoLevel: 0,
        loadError: TraceReplayLoadError(path: path, reason: reason))
    }
    let parsed: Any
    do {
      parsed = try JSONSerialization.jsonObject(with: data)
    } catch {
      return TraceReplay(
        states: [], variables: [], lassoLevel: 0,
        loadError: TraceReplayLoadError(
          path: path, reason: error.localizedDescription,
          detail: error.localizedDescription))
    }
    guard let root = parsed as? [String: Any],
      let counterexample = root["counterexample"] as? [String: Any],
      let statePairs = counterexample["state"] as? [[Any]],
      let vars = root["vars"] as? [String]
    else {
      let record = TraceJSON.describe(parsed)
      return TraceReplay(
        states: [], variables: [], lassoLevel: 0,
        loadError: TraceReplayLoadError(
          path: path, reason: "nonexistent field 'counterexample'",
          detail: "Attempted to access nonexistent field 'counterexample' of record\n\(record)"))
    }
    var jsonStates: [Int: [String: Any]] = [:]
    var stateLevels: [Int] = []
    for pair in statePairs {
      guard pair.count == 2, let levelNumber = pair[0] as? NSNumber,
        let record = pair[1] as? [String: Any]
      else { continue }
      let level = levelNumber.intValue
      jsonStates[level] = record
      stateLevels.append(level)
    }
    var lassoLevel = 0
    if let actions = counterexample["action"] as? [[Any]] {
      for triple in actions {
        guard triple.count == 3,
          let source = triple[0] as? [Any], source.count == 2,
          let sourceLevel = source[0] as? NSNumber,
          let target = triple[2] as? [Any], target.count == 2,
          let targetLevel = target[0] as? NSNumber,
          targetLevel.intValue <= sourceLevel.intValue
        else { continue }
        lassoLevel = targetLevel.intValue
        break
      }
    }
    stateLevels.sort()
    return TraceReplay(
      states: stateLevels.map { StateAtLevel(level: $0, values: [:]) },
      variables: Set(vars), lassoLevel: lassoLevel, jsonStates: jsonStates)
  }

  private var byLevel: [Int: [String: Value]] {
    var result: [Int: [String: Value]] = [:]
    for state in states { result[state.level] = state.values }
    return result
  }

  func matches(_ state: State, level: Int, module: Module) throws -> Bool {
    if let loadError { throw loadError }
    if !jsonStates.isEmpty {
      guard let expected = jsonStates[level] else { return true }
      for variable in module.variables {
        guard let expectedValue = expected[variable.name], let current = state[variable] else {
          continue
        }
        let text = try TraceJSON.encode(current)
        let currentJSON = try JSONSerialization.jsonObject(
          with: Data(text.utf8), options: [.fragmentsAllowed])
        guard let left = currentJSON as? NSObject, let right = expectedValue as? NSObject,
          left.isEqual(right)
        else { return false }
      }
      return true
    }
    let levels = byLevel
    guard let expected = levels[level] else { return true }
    for variable in module.variables {
      guard expected[variable.name] != nil, let current = state[variable] else { continue }
      if try !current.isEqual(to: expected[variable.name]!) { return false }
    }
    return true
  }

  func viewLevel(for level: Int) -> Int {
    if !jsonStates.isEmpty {
      return jsonStates[level] != nil ? level : lassoLevel
    }
    return states.contains(where: { $0.level == level }) ? level : lassoLevel
  }
}


extension TraceJSON {
  static func describe(_ value: Any) -> String {
    if let record = value as? [String: Any] {
      let entries = record.keys.sorted().map { key in
        "\(key) |-> \(describe(record[key] ?? NSNull()))"
      }
      return "[" + entries.joined(separator: ", ") + "]"
    }
    if let array = value as? [Any] {
      return "<<" + array.map(describe).joined(separator: ", ") + ">>"
    }
    if let string = value as? String {
      return "\"\(string)\""
    }
    if let number = value as? NSNumber {
      let objCType = String(cString: number.objCType)
      if objCType == "c" || objCType == "B" {
        return number.boolValue ? "TRUE" : "FALSE"
      }
      let double = number.doubleValue
      if double.isFinite && double == double.rounded() && abs(double) < 1e18 {
        return String(number.int64Value)
      }
      return "\(double)"
    }
    if value is NSNull { return "NULL" }
    return "\(value)"
  }
}
