import Foundation

/// The operators that TLC computes in Java instead of from their TLA+ definitions.
public enum StandardModules {
  static func readResource(_ name: String) -> String? {
    if let source = EmbeddedModules.sources[name] { return source }
    let local = URL(fileURLWithPath: CommandLine.arguments.first ?? "")
      .deletingLastPathComponent().appendingPathComponent("modules/\(name).tla")
    return try? String(contentsOf: local, encoding: .utf8)
  }

  public static func isStandardModule(_ name: String) -> Bool {
    getSanyStandardModuleText(name) != nil
  }

  static func read(_ name: String) -> String? {
    readResource(name) ?? CommunityModules.read(name) ?? getSanyStandardModuleText(name)
  }

  static func addBuiltins(to module: Module) {
    Bags.addBuiltins(to: module)
    JSON.addBuiltins(to: module)
    if CheckSession.current.communityModulesOverrides,
      CommunityModules.addBuiltins(to: module)
    {
      return
    }
    guard let builtins = table[module.name] else { return }
    for symbol in module.definitions {
      guard let definition = symbol.definition,
        definition.module == module.name
          || (module.name == "Integers" && definition.module == "Naturals"),
        let builtin = builtins[symbol.name]
      else { continue }
      definition.builtin = wrap(builtin)
    }
  }

  private struct Entry {
    let name: String
    let result: String
    let parameters: [String]
    let run: Builtin
  }

  private enum ParameterKind {
    case any
    case integer
    case boolean

    func matches(_ value: Value) -> Bool {
      switch self {
      case .any: return true
      case .integer:
        if case .integer = value { return true }
        return false
      case .boolean:
        if case .bool = value { return true }
        return false
      }
    }
  }

  private static func wrap(_ entry: (String, Entry)) -> Builtin {
    let types = entry.1.parameters.map { "tlc2.value.impl.\($0)" }
    let kinds = entry.1.parameters.map { parameter -> ParameterKind in
      switch parameter {
      case "IntValue": return .integer
      case "IBoolValue": return .boolean
      default: return .any
      }
    }
    let method =
      entry.0 == "TLC" && entry.1.name == "TLCGet"
      ? "public static tlc2.value.impl.Value tlc2.module.TLCGetSet.TLCGetEval(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      : entry.0 == "TLCExt" && entry.1.name == "TLCFP"
      ? "public static synchronized tlc2.value.impl.IntValue tlc2.module.TLCExt.tlcFingerprint(tlc2.value.impl.Value)"
      : "public static tlc2.value.\(entry.1.result) tlc2.module.\(entry.0).\(entry.1.name)(\(types.joined(separator: ",")))"
    let run = entry.1.run
    return { arguments in
      do {
        if arguments.count != kinds.count {
          throw EvaluationError("array is not of length \(kinds.count)")
        }
        let count = min(kinds.count, arguments.count)
        if count > 0 {
          for index in stride(from: count - 1, through: 0, by: -1)
          where !kinds[index].matches(arguments[index]) {
            throw EvaluationError(
              "Cannot cast \(arguments[index].javaClassName) to \(types[index])")
          }
        }
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        if error.bypassesOverrideWrap { throw error }
        throw EvaluationError(
          Code.moduleValueJavaMethodOverride, [method, error.message])
      }
    }
  }

  private static func integer(_ value: Value) -> Int {
    guard case .integer(let number) = value else { return 0 }
    return Int(number)
  }

  private static func checked(_ number: Int, _ description: @autoclosure () -> String) throws
    -> Value
  {
    guard let result = Int32(exactly: number) else {
      throw EvaluationError.module(Code.moduleOverflow, description())
    }
    return .integer(result)
  }

  private static func arithmetic(
    _ name: String, _ run: @escaping (Int, Int) throws -> Value
  ) -> Entry {
    Entry(name: name, result: "impl.IntValue", parameters: ["IntValue", "IntValue"]) {
      try run(integer($0[0]), integer($0[1]))
    }
  }

  private static func comparison(
    _ name: String, _ symbol: String, _ run: @escaping (Int32, Int32) -> Bool
  ) -> Entry {
    Entry(name: name, result: "IBoolValue", parameters: ["Value", "Value"]) { arguments in
      for argument in arguments { try argument.normalizeDeeply() }
      var numbers: [Int32] = []
      for (position, argument) in zip(["first", "second"], arguments) {
        guard case .integer(let number) = argument else {
          throw EvaluationError.module(
            Code.moduleArgumentErrorAn, position, symbol, "integer", argument.printed)
        }
        numbers.append(number)
      }
      return .bool(run(numbers[0], numbers[1]))
    }
  }

  private static func constant(_ name: String, _ kind: InfiniteSet.Kind) -> Entry {
    Entry(name: name, result: "impl.Value", parameters: []) { _ in .infinite(InfiniteSet(kind)) }
  }

  private static func value(
    _ name: String, _ count: Int, result: String = "impl.Value", _ run: @escaping Builtin
  ) -> Entry {
    Entry(
      name: name, result: result, parameters: Array(repeating: "Value", count: count), run: run)
  }

  private static func getNumbers(module: String) -> [String: Entry] {
    let isIntegers = module == "Integers"
    let greaterOrEqual = isIntegers ? ">=" : ">"
    return [
      "Nat": constant("Nat", .naturals),
      "+": arithmetic("Plus") { left, right in try checked(left + right, "\(left)+\(right)") },
      "-": arithmetic("Minus") { left, right in try checked(left - right, "\(left)-\(right)") },
      "*": arithmetic("Times") { left, right in try checked(left * right, "\(left)*\(right)") },
      "^": arithmetic("Expt") { base, exponent in
        guard exponent >= 0 else {
          throw EvaluationError.module(
            Code.moduleArgumentError, "second", "^", "natural number", String(exponent))
        }
        if exponent == 0 {
          guard base != 0 else { throw EvaluationError.module(Code.moduleNullPowerNull) }
          return .integer(1)
        }
        guard base > 1 || base < -1 else {
          return .integer(Int32(base == -1 && exponent % 2 == 0 ? 1 : base))
        }
        var result = base
        for _ in 1..<exponent {
          result *= base
          _ = try checked(result, "\(base)^\(exponent)")
        }
        return .integer(Int32(result))
      },
      "\\div": arithmetic("Divide") { left, right in
        let n1 = Int32(left)
        let n2 = Int32(right)
        guard n2 != 0 else { throw EvaluationError.module(Code.moduleDivisionByZero) }
        if n1 == Int32.min && n2 == -1 {
          throw EvaluationError.module(Code.moduleOverflow, "-2147483648 \\div -1")
        }
        var quotient = n1 / n2
        if ((n1 < 0 && n2 > 0) || (n1 > 0 && n2 < 0)) && quotient * n2 != n1 {
          quotient -= 1
        }
        return .integer(quotient)
      },
      "%": arithmetic("Mod") { left, right in
        guard right > 0 else {
          throw EvaluationError.module(
            Code.moduleArgumentError, "second", "%", "positive number", String(right))
        }
        let remainder = left % right
        return .integer(Int32(remainder < 0 ? remainder + right : remainder))
      },
      "..": Entry(
        name: "DotDot", result: "impl.IntervalValue", parameters: ["IntValue", "IntValue"]
      ) {
        let low = Int32(integer($0[0]))
        let high = Int32(integer($0[1]))
        return .interval(Interval(low, high))
      },
      "<": comparison("LT", "<", <),
      "\\leq": comparison("LE", "<=", <=),
      ">": comparison("GT", ">", >),
      "\\geq": comparison("GEQ", greaterOrEqual, >=),
    ]
  }

  private static func forceLazySetForTypeError(_ value: Value) throws {
    switch value {
    case .set, .filtered, .union, .intersection, .difference, .bigUnion:
      do {
        try value.forceForFormatting()
      } catch let error as EvaluationError where error.bypassesOverrideWrap {
        throw EvaluationError(error.message)
      }
    default:
      break
    }
  }

  private static func sequence(_ value: Value, _ code: Int, _ parameters: String...) throws
    -> [Value]
  {
    guard let tuple = try value.toTuple() else {
      try forceLazySetForTypeError(value)
      throw EvaluationError(code, parameters + ["sequence", value.printed], isFromModule: true)
    }
    return tuple.elements
  }

  private static let sequences: [String: Entry] = [
    "Seq": value("Seq", 1) { .infinite(InfiniteSet(.sequences($0[0]))) },
    "Len": value("Len", 1, result: "impl.IntValue") { arguments in
      if case .string(let string) = arguments[0] {
        return .integer(Int32(string.text.utf16.count))
      }
      return .integer(
        Int32(try sequence(arguments[0], Code.moduleOneArgumentError, "Len").count))
    },
    "Head": value("Head", 1) { arguments in
      let elements = try sequence(arguments[0], Code.moduleOneArgumentError, "Head")
      guard let first = elements.first else {
        throw EvaluationError.module(Code.moduleApplyEmptySeq, "Head")
      }
      return first
    },
    "Tail": value("Tail", 1) { arguments in
      if case .string(let string) = arguments[0] {
        guard !string.text.isEmpty else {
          throw EvaluationError.module(Code.moduleApplyEmptySeq, "Tail")
        }
        return .string(String(string.text.dropFirst()))
      }
      let elements = try sequence(arguments[0], Code.moduleOneArgumentError, "Tail")
      guard !elements.isEmpty else {
        throw EvaluationError.module(Code.moduleApplyEmptySeq, "Tail")
      }
      return .tuple(TupleValue(Array(elements.dropFirst())))
    },
    "Append": value("Append", 2) {
      .tuple(
        TupleValue(try sequence($0[0], Code.moduleEvaluating, "Append(s, v)") + [$0[1]]))
    },
    "\\o": value("Concat", 2) { arguments in
      if case .string(let left) = arguments[0] {
        guard case .string(let right) = arguments[1] else {
          throw EvaluationError.module(
            Code.moduleEvaluating, "t \\o s", "string", arguments[1].printed)
        }
        return .string(left.text + right.text)
      }
      return .tuple(
        TupleValue(
          try sequence(arguments[0], Code.moduleEvaluating, "s \\o t")
            + sequence(arguments[1], Code.moduleEvaluating, "t \\o s")))
    },
    "SubSeq": value("SubSeq", 3) { arguments in
      let elements: [Value]?
      if case .string = arguments[0] {
        elements = nil
      } else {
        elements = try sequence(arguments[0], Code.moduleArgumentError, "first", "SubSeq")
      }
      var limits: [Int] = []
      for (position, argument) in zip(["second", "third"], arguments.dropFirst()) {
        guard case .integer(let number) = argument else {
          throw EvaluationError.module(
            Code.moduleArgumentError, position, "SubSeq", "natural number", argument.printed)
        }
        limits.append(Int(number))
      }
      var characters: [UInt16] = []
      if case .string(let string) = arguments[0] { characters = Array(string.text.utf16) }
      if limits[0] > limits[1] { return elements == nil ? .string("") : .emptyTuple }
      for (position, limit) in zip(["second", "third"], limits)
      where limit < 1 || limit > elements?.count ?? characters.count {
        throw EvaluationError.module(
          Code.moduleArgumentNotInDomain, position, "SubSeq", "first", arguments[0].printed,
          String(limit))
      }
      let range = limits[0] - 1..<limits[1]
      guard let elements else {
        return .string(String(decoding: characters[range], as: UTF16.self))
      }
      return .tuple(TupleValue(Array(elements[range])))
    },
    "SelectSeq": value("SelectSeq", 2) { arguments in
      let elements = try sequence(arguments[0], Code.moduleArgumentError, "first", "SelectSeq")
      guard !elements.isEmpty else { return .emptyTuple }
      guard case .operation(let test) = arguments[1] else {
        throw EvaluationError.module(
          Code.moduleArgumentError, "second", "SelectSeq", "operator", arguments[1].printed)
      }
      return .tuple(
        TupleValue(
          try elements.filter {
            guard case .bool(let isKept) = try test.apply([$0], control: []) else {
              throw EvaluationError.module(
                Code.moduleArgumentError, "second", "SelectSeq", "boolean-valued operator",
                arguments[1].printed)
            }
            return isKept
          }))
    },
  ]

  private static let sequencesExt: [String: Entry] = [
    "SetToSeq": value("SetToSeq", 1) { try SequencesExt.setToSeq($0[0]) },
    "SetToSeqs": value("SetToSeqs", 1) { try SequencesExt.setToSeqs($0[0]) },
    "Contains": value("Contains", 2, result: "impl.BoolValue") {
      try SequencesExt.contains($0[0], $0[1])
    },
    "LongestCommonPrefix": value("LongestCommonPrefix", 1) {
      try SequencesExt.longestCommonPrefix($0[0])
    },
    "FoldSeq": value("FoldSeq", 3) {
      try SequencesExt.foldSeq($0[0], $0[1], $0[2])
    },
    "FoldLeft": value("FoldLeft", 3) {
      try SequencesExt.foldLeft($0[0], $0[1], $0[2])
    },
    "FoldRight": value("FoldRight", 3) {
      try SequencesExt.foldRight($0[0], $0[1], $0[2])
    },
    "FoldLeftDomain": value("FoldLeftDomain", 3) {
      try SequencesExt.foldLeftDomain($0[0], $0[1], $0[2])
    },
    "FoldRightDomain": value("FoldRightDomain", 3) {
      try SequencesExt.foldRightDomain($0[0], $0[1], $0[2])
    },
    "SelectInSeq": value("SelectInSeq", 2, result: "impl.IntValue") {
      try SequencesExt.selectInSeq($0[0], $0[1])
    },
    "SelectLastInSeq": value("SelectLastInSeq", 2, result: "impl.IntValue") {
      try SequencesExt.selectLastInSeq($0[0], $0[1])
    },
    "SelectInSubSeq": value("SelectInSubSeq", 4, result: "impl.IntValue") {
      try SequencesExt.selectInSubSeq($0[0], from: $0[1], to: $0[2], $0[3])
    },
    "SelectLastInSubSeq": value("SelectLastInSubSeq", 4, result: "impl.IntValue") {
      try SequencesExt.selectLastInSubSeq($0[0], from: $0[1], to: $0[2], $0[3])
    },
    "SubSeqs": value("SubSeqs", 1) { try SequencesExt.subSeqs($0[0]) },
    "AllSubSeqs": value("AllSubSeqs", 1) { try SequencesExt.allSubSeqs($0[0]) },
    "Suffixes": value("Suffixes", 1) { try SequencesExt.suffixes($0[0]) },
    "IndexFirstSubSeq": value("IndexFirstSubSeq", 2, result: "impl.IntValue") {
      try SequencesExt.indexFirstSubSeq($0[0], in: $0[1])
    },
    "ReplaceSubSeqAt": value("ReplaceSubSeqAt", 4) {
      try SequencesExt.replaceSubSeqAt($0[0], $0[1], $0[2], $0[3])
    },
    "ReplaceFirstSubSeq": value("ReplaceFirstSubSeq", 3) {
      try SequencesExt.replaceFirstSubSeq($0[0], $0[1], $0[2])
    },
    "ReplaceAllSubSeqs": value("ReplaceAllSubSeqs", 3) {
      try SequencesExt.replaceAllSubSeqs($0[0], $0[1], $0[2])
    },
    "IsPrefix": value("IsPrefix", 2, result: "impl.BoolValue") {
      try SequencesExt.isPrefix($0[0], $0[1])
    },
    "IsSuffix": value("IsSuffix", 2, result: "impl.BoolValue") {
      try SequencesExt.isSuffix($0[0], $0[1])
    },
    "RemoveFirst": value("RemoveFirst", 2) {
      try SequencesExt.removeFirst($0[0], $0[1])
    },
    "RemoveFirstMatch": value("RemoveFirstMatch", 2) {
      try SequencesExt.removeFirstMatch($0[0], $0[1])
    },
    "Remove": value("Remove", 2) { try SequencesExt.remove($0[0], $0[1]) },
    "ReplaceAll": value("ReplaceAll", 3) {
      try SequencesExt.replaceAll($0[0], $0[1], $0[2])
    },
    "ReplaceAt": value("ReplaceAt", 3) {
      try SequencesExt.replaceAt($0[0], $0[1], $0[2])
    },
    "InsertAt": value("InsertAt", 3) {
      try SequencesExt.insertAt($0[0], $0[1], $0[2])
    },
    "RemoveAt": value("RemoveAt", 2) { try SequencesExt.removeAt($0[0], $0[1]) },
    "Front": value("Front", 1) { try SequencesExt.front($0[0]) },
    "Last": value("Last", 1) { try SequencesExt.last($0[0]) },
    "Reverse": value("Reverse", 1) { try SequencesExt.reverse($0[0]) },
  ]

  private static let transitiveClosure: [String: Entry] = [
    "Warshall": value("Warshall", 1) { arguments in
      let relation = arguments[0]
      guard relation.isEnumerable else {
        throw EvaluationError.module(
          Code.moduleApplyingToWrongValue, "TransitiveClosure", "an enumerable set",
          relation.printed)
      }
      _ = try relation.size()
      let edges = try relation.enumerateNormalized()
      var nodes: [Value] = []
      var nodeIndices: [String: Int] = [:]
      func nodeIndex(_ node: Value) throws -> Int {
        let key = node.printed
        if let index = nodeIndices[key] { return index }
        nodes.append(node)
        nodeIndices[key] = nodes.count - 1
        return nodes.count - 1
      }
      var endpoints: [(Int, Int)] = []
      for edge in edges {
        guard let tuple = try edge.toTuple(), tuple.elements.count == 2 else {
          throw EvaluationError.module(Code.moduleTransitiveClosure, edge.printed)
        }
        endpoints.append((try nodeIndex(tuple.elements[0]), try nodeIndex(tuple.elements[1])))
      }
      let count = nodes.count
      var matrix = Array(
        repeating: Array(repeating: false, count: count), count: count)
      for (from, to) in endpoints { matrix[from][to] = true }
      for middle in 0..<count {
        for from in 0..<count where matrix[from][middle] {
          for to in 0..<count where matrix[middle][to] {
            matrix[from][to] = true
          }
        }
      }
      var result: [Value] = []
      for from in 0..<count {
        for to in 0..<count where matrix[from][to] {
          result.append(.tuple(TupleValue([nodes[from], nodes[to]])))
        }
      }
      return .set(EnumeratedSet(result, isNormalized: false))
    }
  ]

  private static let finiteSets: [String: Entry] = [
    "IsFiniteSet": value("IsFiniteSet", 1, result: "IBoolValue") {
      .bool(try $0[0].isFinite())
    },
    "Cardinality": value("Cardinality", 1, result: "impl.IntValue") { arguments in
      let set = arguments[0]
      guard set.isEnumerable else {
        throw EvaluationError.module(Code.moduleComputingCardinality, set.printed)
      }
      return .integer(Int32(try set.size()))
    },
  ]

  private static let randomization: [String: Entry] = [
    "RandomSubset": value("RandomSubset", 2) { arguments in
      CheckSession.current.dynamicVersion &+= 1
      return try CheckSession.current.randomization.randomSubset(arguments[0], arguments[1])
    },
    "RandomSetOfSubsets": value("RandomSetOfSubsets", 3) { arguments in
      CheckSession.current.dynamicVersion &+= 1
      return try CheckSession.current.randomization.randomSetOfSubsets(
        arguments[0], arguments[1], arguments[2])
    },
    "RandomSubsetSet": value("RandomSubsetSet", 3) { arguments in
      try CheckSession.current.randomization.randomSubsetSet(
        arguments[0], arguments[1], arguments[2])
    },
  ]

  private static func recorded(_ fields: [(String, Value)]) -> Value {
    .record(
      RecordValue(
        names: fields.map { InternedString.get($0.0) }, values: fields.map(\.1),
        isNormalized: false))
  }

  private static func registerTuple(_ value: Value) -> Value { .tuple(TupleValue([value])) }

  private static func tlcGet(_ argument: Value) throws -> Value {
    let session = CheckSession.current
    session.dynamicVersion &+= 1
    func undefined(_ display: String) -> EvaluationError {
      EvaluationError(Code.moduleTlcgetUndefined, [display])
    }
    if case .integer(let number) = argument {
      guard number >= 0 else {
        throw EvaluationError(
          Code.moduleOneArgumentError, ["TLCGet", "nonnegative integer", argument.printed])
      }
      guard let value = session.registers[number] else {
        throw undefined(String(number))
      }
      return value
    }
    guard case .string(let string) = argument else {
      throw EvaluationError(
        Code.moduleOneArgumentError, ["TLCGet", "nonnegative integer", argument.printed])
    }
    let key = string.text
    if key.hasPrefix("s:") {
      guard let value = session.namedRegisters[key] else {
        throw undefined(key)
      }
      return value
    }
    if key.hasPrefix("-D") {
      let name = String(key.dropFirst(2))
      return .string(session.properties[name] ?? key)
    }
    if session.isEvaluatingConfig,
      ["diameter", "generated", "distinct", "queue", "stats", "config"].contains(key)
    {
      throw undefined(key)
    }
    switch key {
    case "level":
      return .integer(Int32(session.level))
    case "diameter":
      if !session.checkerStarted && !session.isSimulation { throw undefined(key) }
      return .integer(Int32(session.diameter))
    case "generated":
      if session.isSimulation || !session.checkerStarted { throw undefined(key) }
      return .integer(Int32(session.generated))
    case "distinct":
      if session.isSimulation || !session.checkerStarted { throw undefined(key) }
      return .integer(Int32(session.distinct))
    case "queue":
      if session.isSimulation || !session.checkerStarted { throw undefined(key) }
      return .integer(Int32(session.queue))
    case "duration":
      return .integer(Int32(max(0, Int(Date().timeIntervalSince(session.startedAt)))))
    case "stats":
      if session.isSimulation {
        let actions = getHashMapOrder(
          session.simulationBehaviorActions.map(\.0), getJavaHashCode
        ).map { name in
          (name, session.simulationBehaviorActions.first { $0.0 == name }?.1 ?? 0)
        }
        let actionRecord = actions.isEmpty
          ? .record(RecordValue(names: [], values: [], isNormalized: true))
          : recorded(actions.map { ($0.0, .integer(Int32($0.1))) })
        let behavior = recorded([
          ("id", .integer(Int32(session.simulationTraces))),
          ("actions", actionRecord),
        ])
        return recorded([
          ("behavior", behavior),
          ("worker", .integer(session.simulationWorker)),
          ("traces", .integer(Int32(session.simulationTraces))),
          ("actions", .record(RecordValue(names: [], values: [], isNormalized: true))),
          ("duration", .integer(Int32(max(0, Int(Date().timeIntervalSince(session.startedAt)))))),
          ("generated", .integer(Int32(session.generated))),
          ("distinct", .integer(-1)),
          ("retries", .integer(-1)),
          ("distinctvalues", .integer(-1)),
          ("levelmean", .integer(Int32(session.simulationLevelMean))),
          ("levelvariance", .integer(Int32(session.simulationLevelVariance))),
        ])
      }
      for name in ["worker", "duration", "generated", "diameter", "distinct", "initial", "queue"] {
        _ = InternedString.get(name)
      }
      return recorded([
        ("queue", .integer(Int32(session.queue))),
        ("distinct", .integer(Int32(session.distinct))),
        ("initial", .integer(Int32(session.initial))),
        ("generated", .integer(Int32(session.generated))),
        ("diameter", .integer(Int32(session.diameter))),
        ("duration", .integer(Int32(max(0, Int(Date().timeIntervalSince(session.startedAt)))))),
        ("worker", .integer(0)),
      ])
    case "config":
      if let simulation = session.simulationConfigValue { return simulation }
      for name in ["install", "mode", "deadlock", "seed", "fingerprint", "worker"] {
        _ = InternedString.get(name)
      }
      return recorded([
        ("mode", .string(session.configMode)),
        ("deadlock", .bool(session.checkDeadlock)),
        ("worker", .integer(session.configWorker)),
        ("seed", .string(String(session.seed))),
        ("fingerprint", .string("-7992595565342442794")),
        ("install", .string("<install>")),
      ])
    case "all":
      let keys = session.registers.keys.sorted()
      guard !keys.isEmpty else { return .emptyTuple }
      let domain = keys.map { Value.integer($0) }
      let values = try keys.map { key -> Value in
        guard let value = session.registers[key] else {
          throw undefined(String(key))
        }
        let count = Int(session.configWorker)
        guard count > 1 else { return registerTuple(value) }
        let copies: Value
        if let idle = session.idleRegisters {
          guard let other = idle[key] else { throw undefined(String(key)) }
          copies = other
        } else {
          copies = value
        }
        return .tuple(TupleValue([value] + Array(repeating: copies, count: count - 1)))
      }
      return .function(FunctionValue(domain: domain, values: values, isNormalized: true))
    case "all:named":
      let keys = session.namedRegisters.keys.sorted()
      guard !keys.isEmpty else { return .emptyTuple }
      let domain = keys.map { Value.string($0) }
      let values = try keys.map { key -> Value in
        guard let value = session.namedRegisters[key] else {
          throw undefined(key)
        }
        let count = Int(session.configWorker)
        guard count > 1 else { return registerTuple(value) }
        let copies: Value
        if let idle = session.idleNamedRegisters {
          guard let other = idle[key] else { throw undefined(key) }
          copies = other
        } else {
          copies = value
        }
        return .tuple(TupleValue([value] + Array(repeating: copies, count: count - 1)))
      }
      return .function(FunctionValue(domain: domain, values: values, isNormalized: true))
    case "spec":
      return session.specificationRecord?() ?? .emptyTuple
    case "revision":
      return recorded([
        ("timestamp", .integer(0)),
        ("date", .string("1970-01-01T00:00:00.000Z")),
        ("count", .integer(0)),
        ("tag", .string("development")),
        ("calver", .string("1970.01.01.000000")),
      ])
    case "action":
      let action = session.currentAction
      let location = action?.expression.location
      var fields: [(String, Value)] = [
        ("name", .string(action?.name ?? action?.definition?.name ?? "UnnamedAction")),
        (
          "location",
          recorded([
            ("beginLine", .integer(Int32(location?.beginLine ?? 0))),
            ("beginColumn", .integer(Int32(location?.beginColumn ?? 0))),
            ("endLine", .integer(Int32(location?.endLine ?? 0))),
            ("endColumn", .integer(Int32(location?.endColumn ?? 0))),
            ("module", .string(location?.module ?? "--TLA+ BUILTINS--")),
          ])
        ),
      ]
      if let action, let definition = action.definition,
        action.parameters.count == definition.parameters.count
      {
        fields.append(
          (
            "context",
            .record(
              RecordValue(
                names: definition.parameters.map { InternedString.get($0.name) },
                values: action.parameters, isNormalized: false))
          ))
      }
      return recorded(fields)
    default:
      throw undefined(key)
    }
  }

  private static func tlcSet(_ key: Value, _ value: Value) throws -> Value {
    let session = CheckSession.current
    session.dynamicVersion &+= 1
    if case .integer(let number) = key {
      if number >= 0 {
        session.registers[number] = value
        if session.broadcastsRegisters { session.idleRegisters?[number] = value }
        return .bool(true)
      }
      throw EvaluationError.module(
        Code.moduleArgumentError, "first", "TLCSet", "nonnegative integer", key.printed)
    }
    guard case .string(let string) = key else {
      throw EvaluationError.module(
        Code.moduleArgumentError, "first", "TLCSet", "nonnegative integer", key.printed)
    }
    let name = string.text
    if name == "exit" {
      if case .bool(true) = value {
        session.shouldStop = true
        session.isStopped = true
      }
      return .bool(true)
    }
    if name == "pause" {
      if case .bool(true) = value, !session.isSimulation {
        EvaluationError.reporter.line("Press enter to resume model checking.")
      }
      return .bool(true)
    }
    if name.hasPrefix("s:") || name.hasPrefix("-D") {
      if name.hasPrefix("s:") {
        session.namedRegisters[name] = value
        if session.broadcastsRegisters { session.idleNamedRegisters?[name] = value }
      } else {
        session.properties[String(name.dropFirst(2))] = value.printed
      }
      return .bool(true)
    }
    throw EvaluationError.module(
      Code.moduleArgumentError, "first", "TLCSet", "nonnegative integer", key.printed)
  }

  private static let toolbox: [String: Entry] = [
    "Print": value("Print", 2) { arguments in
      do {
        try arguments[0].forceForFormatting()
        try arguments[1].forceForFormatting()
      } catch let error as EvaluationError {
        throw error.fingerprinted()
      }
      CheckSession.current.line("\(arguments[0].printed)  \(arguments[1].printed)")
      return arguments[1]
    },
    "PrintT": value("PrintT", 1) { arguments in
      do {
        try arguments[0].forceForFormatting()
      } catch let error as EvaluationError {
        throw error.fingerprinted()
      }
      CheckSession.current.line(arguments[0].printed)
      return .bool(true)
    },
    "ToString": value("ToString", 1) { arguments in
      try arguments[0].forceForFormatting()
      return .string(arguments[0].description)
    },
    "Assert": value("Assert", 2) { arguments in
      if case .bool(true) = arguments[0] { return arguments[0] }
      throw EvaluationError.module(Code.valueAssertFailed, arguments[1].printed)
    },
    "JavaTime": value("JavaTime", 0) { _ in
      .integer(Int32(truncatingIfNeeded: Int(Date().timeIntervalSince1970)) & Int32.max)
    },
    ":>": value("MakeFcn", 2) {
      .function(FunctionValue(domain: [$0[0]], values: [$0[1]], isNormalized: true))
    },
    "@@": value("CombineFcn", 2) { arguments in
      let labels = ["first", "second"]
      var functions: [FunctionValue] = []
      var nonFunction: (index: Int, argument: Value)?
      for (index, argument) in arguments.enumerated() {
        if argument.isFunctionLike {
          guard let function = try argument.toFunction() else {
            nonFunction = nonFunction ?? (index, argument)
            continue
          }
          functions.append(function)
        } else {
          nonFunction = nonFunction ?? (index, argument)
        }
      }
      if let (index, argument) = nonFunction {
        switch argument {
        case .set(let set):
          try set.normalize()
        case .filtered:
          do {
            try argument.forceForFormatting()
          } catch let error as EvaluationError where error.bypassesOverrideWrap {
            throw EvaluationError(error.message)
          }
        default:
          break
        }
        throw EvaluationError.module(
          Code.moduleArgumentError, labels[index], "@@", "function", argument.printed)
      }
      var domain = functions[0].domainElements
      var values = functions[0].values
      let first = domain
      for (key, value) in zip(functions[1].domainElements, functions[1].values)
      where try !first.contains(where: { try key.isEqual(to: $0) }) {
        guard domain.count < SetBound.maximum else { throw EvaluationError(SetBound.message) }
        domain.append(key)
        values.append(value)
      }
      if domain.count > SetBound.maximum { throw EvaluationError(SetBound.message) }
      if let combined = FunctionValue.combine(functions[0], functions[1]) {
        do {
          try FunctionValue.validateCombine(functions[0], functions[1])
        } catch let error as EvaluationError {
          throw error.bypassingOverrideWrap()
        }
        return .function(combined)
      }
      return .function(FunctionValue(domain: domain, values: values, isNormalized: false))
    },
    "SortSeq": value("SortSeq", 2) { arguments in
      guard let tuple = try arguments[0].toTuple() else {
        try forceLazySetForTypeError(arguments[0])
        throw EvaluationError.module(
          Code.moduleArgumentError, "first", "SortSeq", "natural number", arguments[0].printed)
      }
      guard case .operation(let compare) = arguments[1] else {
        throw EvaluationError.module(
          Code.moduleArgumentError, "second", "SortSeq", "operator", arguments[1].printed)
      }
      var sorted: [Value] = []
      for element in tuple.elements {
        var position = sorted.count
        while position > 0 {
          let result = try compare.apply([element, sorted[position - 1]], control: [])
          guard case .bool(let isBefore) = result else {
            throw EvaluationError.module(
              Code.moduleArgumentError, "second", "SortSeq", "boolean function", result.printed)
          }
          guard isBefore else { break }
          position -= 1
        }
        sorted.insert(element, at: position)
      }
      return .tuple(TupleValue(sorted))
    },
    "Permutations": value("Permutations", 1) { arguments in
      guard arguments[0].isEnumerable else {
        throw EvaluationError.module(
          Code.moduleApplyingToWrongValue, "Permutations", "a finite set", arguments[0].printed)
      }
      let domain = try arguments[0].enumerateNormalized()
      var functions: [Value] = []
      func extend(_ chosen: [Value], _ rest: [Value]) {
        guard !rest.isEmpty else {
          functions.append(
            .function(FunctionValue(domain: domain, values: chosen, isNormalized: true)))
          return
        }
        for index in rest.indices {
          var remaining = rest
          extend(chosen + [remaining.remove(at: index)], remaining)
        }
      }
      extend([], domain)
      return .set(EnumeratedSet(functions, isNormalized: domain.isEmpty))
    },
    "RandomElement": value("RandomElement", 1) { arguments in
      try CheckSession.current.randomElement(arguments[0])
    },
    "Any": constant("Any", .any),
    "TLCGet": value("TLCGet", 1) { try tlcGet($0[0]) },
    "TLCSet": value("TLCSet", 2, result: "impl.BoolValue") {
      try tlcSet($0[0], $0[1])
    },
  ]

  private static let tlcext: [String: Entry] = [
    "TLCNoOp": value("TLCNoOp", 1) { $0[0] },
    "Trace": value("Trace", 0) { _ in
      let session = CheckSession.current
      if let provider = session.simulationTraceProvider { return provider() }
      let records = (session.traceView?.fields() ?? []).map { fields -> Value in
        recorded(fields)
      }
      return .tuple(TupleValue(records))
    },
    "CounterExample": value("CounterExample", 0) { _ in
      let session = CheckSession.current
      if let record = session.counterexampleRecord { return .record(record) }
      let record = RecordValue(
        names: [InternedString.get("action"), InternedString.get("state")],
        values: [.emptySet, .emptySet], isNormalized: false)
      session.counterexampleRecord = record
      return .record(record)
    },
    "ToTrace": value("ToTrace", 1) { arguments in
      guard case .record(let record) = arguments[0],
        record === CheckSession.current.counterexampleRecord
      else {
        throw EvaluationError.module(
          Code.moduleOneArgumentError, "ToTrace", "CounterExample", arguments[0].printed)
      }
      return CheckSession.current.counterexampleTraceValue ?? .emptyTuple
    },
    "TLCGetOrDefault": value("TLCGetOrDefault", 2) { arguments in
      CheckSession.current.dynamicVersion &+= 1
      if case .integer(let number) = arguments[0], number >= 0,
        let stored = CheckSession.current.registers[number]
      {
        return stored
      }
      if case .string(let name) = arguments[0], name.text.hasPrefix("s:"),
        let stored = CheckSession.current.namedRegisters[name.text]
      {
        return stored
      }
      return arguments[1]
    },
    "TLCFP": value("TLCFP", 1) { arguments in
      try arguments[0].normalizeDeeply()
      let fingerprint = try FP64.valueFingerprint(arguments[0])
      return .integer(Int32(truncatingIfNeeded: fingerprint))
    },
    "TLCModelValue": value("TLCModelValue", 1) { arguments in
      guard case .string(let name) = arguments[0] else {
        throw EvaluationError.module(
          Code.moduleOneArgumentError, "ModelValue", "string", arguments[0].printed)
      }
      return .model(ModelValue(name.text))
    },
  ]

  private static let table: [String: [String: (String, Entry)]] = {
    var integers = getNumbers(module: "Integers")
    integers["Int"] = constant("Int", .integers)
    integers["-."] = Entry(name: "Neg", result: "impl.IntValue", parameters: ["IntValue"]) {
      let number = integer($0[0])
      return try checked(-number, "-\(number)")
    }
    let modules: [String: [String: Entry]] = [
      "Naturals": getNumbers(module: "Naturals"), "Integers": integers, "Sequences": sequences,
      "FiniteSets": finiteSets, "TLC": toolbox, "Randomization": randomization,
      "AnySet": ["ANY": constant("ANY", .any)], "SequencesExt": sequencesExt,
      "_Possible": [
        "_Counts": value("_Counts", 0) { _ in
          CheckSession.current.namedRegisters["s:_possible"] ?? .emptyTuple
        }
      ],
      "TransitiveClosure": transitiveClosure,
      "TLCExt": tlcext,
    ]
    var table: [String: [String: (String, Entry)]] = [:]
    for (module, entries) in modules { table[module] = entries.mapValues { (module, $0) } }
    return table
  }()
}

extension Value {
  func forceForFormatting() throws {
    func formatLazySet(_ body: () throws -> Void) throws {
      try body()
    }
    switch self {
    case .filtered(let set):
      try formatLazySet {
        try set.base.forceForFormatting()
        try expandForFormatting()
      }
    case .union(let pair), .intersection(let pair), .difference(let pair):
      try formatLazySet {
        try pair.left.forceForFormatting()
        try pair.right.forceForFormatting()
        try expandForFormatting()
      }
    case .bigUnion(let set):
      try formatLazySet {
        try set.base.forceForFormatting()
        try expandForFormatting()
      }
    case .functionSet(let set):
      try formatLazySet {
        try set.domain.forceForFormatting()
        try set.range.forceForFormatting()
        try expandForFormatting()
      }
    case .powerset(let set):
      try formatLazySet {
        try set.base.forceForFormatting()
        try expandForFormatting()
      }
    case .kSubset(let set):
      try formatLazySet {
        try set.base.forceForFormatting()
        try expandForFormatting()
      }
    case .recordSet(let set):
      for value in set.values {
        if value.isEnumerable, try value.isEmptySet() { return }
        try value.forceForFormatting()
        if case .infinite = value {
          throw EvaluationError(
            "Attempted to compute the number of elements in the overridden value \(value.description).")
        }
      }
      if let elements = try expandedForPrinting() {
        let set = EnumeratedSet(elements, isNormalized: false)
        try set.normalize()
        for element in set.elements { try element.forceForFormatting() }
      } else {
        try validateUnexpandedSetParts()
      }
    case .tupleSet(let set):
      for base in set.sets {
        if base.isEnumerable, try base.isEmptySet() { return }
        try base.forceForFormatting()
        if case .infinite = base {
          throw EvaluationError(
            "Attempted to compute the number of elements in the overridden value \(base.description).")
        }
      }
      if let elements = try expandedForPrinting() {
        let set = EnumeratedSet(elements, isNormalized: false)
        try set.normalize()
        for element in set.elements { try element.forceForFormatting() }
      } else {
        try validateUnexpandedSetParts()
      }
    case .set(let set):
      for element in set.elements { try element.forceForFormatting() }
      try set.normalize()
    case .tuple(let tuple):
      for element in tuple.elements { try element.forceForFormatting() }
    case .record(let record):
      for value in record.values { try value.forceForFormatting() }
      record.normalize()
    case .function(let function):
      for domain in function.domain { try domain.forceForFormatting() }
      for value in function.values { try value.forceForFormatting() }
      try function.normalize()
    case .lambda(let lambda):
      for domain in lambda.domains {
        guard case .set = domain else { continue }
        do {
          try domain.forceForFormatting()
        } catch let error as EvaluationError {
          throw EvaluationError(message: error.message, isFromModule: true)
        }
      }
      guard lambda.domains.allSatisfy(\.isEnumerable) else { break }
      let function = try lambda.convert()
      for value in function.values { try value.forceForFormatting() }
    default: break
    }
  }

  private func expandForFormatting() throws {
    if let elements = try expandedForPrinting() {
      let set = EnumeratedSet(elements, isNormalized: false)
      try set.normalize()
      for element in set.elements { try element.forceForFormatting() }
    } else {
      try validateUnexpandedSetParts()
    }
  }

  private func validateUnexpandedSetParts() throws {
    switch self {
    case .functionSet(let set):
      try set.domain.forceForFormatting()
      try set.range.forceForFormatting()
    case .recordSet(let set):
      for value in set.values { try value.forceForFormatting() }
    case .tupleSet(let set):
      for factor in set.sets { try factor.forceForFormatting() }
    case .powerset(let set):
      try set.base.forceForFormatting()
    case .kSubset(let set):
      try set.base.forceForFormatting()
    case .filtered(let set):
      try set.base.forceForFormatting()
    case .bigUnion(let set):
      try set.base.forceForFormatting()
    case .union(let pair), .intersection(let pair), .difference(let pair):
      try pair.left.forceForFormatting()
      try pair.right.forceForFormatting()
    default: break
    }
  }

  func printingCardinality() throws -> Int {
    try size()
  }

  func printingProductSize(_ sets: [Value]) throws -> Int {
    var total = 1
    for set in sets {
      if total == 0 { return 0 }
      total *= try set.printingCardinality()
    }
    return total
  }

  private func expandedForPrinting() throws -> [Value]? {
    switch self {
    case .filtered, .union, .intersection, .difference, .bigUnion:
      return try convertToCachedSet().elements
    case .powerset(let set):
      if try set.base.size() > 6 { return nil }
      return try convertToCachedSet().elements
    case .kSubset(let set):
      let cardinality = try size()
      if cardinality >= 64 { return nil }
      return cardinality == 0 ? [] : try convertToCachedSet().elements
    case .functionSet(let set):
      let size: Int
      if try set.domain.isEmptySet() {
        size = 1
      } else {
        let domainSize = try set.domain.printingCardinality()
        if domainSize == 0 {
          size = 1
        } else {
          let rangeSize = try set.range.printingCardinality()
          if rangeSize <= 1 {
            size = rangeSize
          } else if domainSize >= 11 {
            size = Int.max
          } else {
            size = Int(pow(Double(rangeSize), Double(domainSize)))
          }
        }
      }
      return size <= 1999 ? try convertToCachedSet().elements : nil
    case .recordSet(let set):
      if try printingProductSize(set.values) > 1999 { return nil }
      return try convertToCachedSet().elements
    case .tupleSet(let set):
      if try printingProductSize(set.sets) > 1999 { return nil }
      return try convertToCachedSet().elements
    default:
      return nil
    }
  }

  func validateEnumerableForFormatting() throws {
    switch self {
    case .filtered(let set):
      if case .difference(let pair) = set.base, pair.left.isFunctionLike { break }
      try set.base.validateEnumerableForFormatting()
    case .difference(let pair):
      guard pair.left.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\ T when S:\n\(pair.left.printed)\nis not enumerable."
        ).fingerprinted(pair.source.map { [$0] } ?? [])
      }
      try pair.left.validateEnumerableForFormatting()
    case .union(let pair):
      guard pair.left.isEnumerable && pair.right.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate S \\cup T when S:\n\(pair.left.printed)\nand T:\n\(pair.right.printed)\nare not both enumerable"
        )
      }
      try pair.left.validateEnumerableForFormatting()
      try pair.right.validateEnumerableForFormatting()
    case .intersection(let pair):
      if pair.left.isEnumerable {
        try pair.left.validateEnumerableForFormatting()
      } else if pair.right.isEnumerable {
        try pair.right.validateEnumerableForFormatting()
      } else {
        throw EvaluationError(
          "Attempted to enumerate S \\cap T when neither S:\n\(pair.left.printed)\nnor T:\n\(pair.right.printed)\nis enumerable"
        )
      }
    case .bigUnion(let set):
      guard set.base.isEnumerable else {
        throw EvaluationError(
          "Attempted to enumerate the nonenumerable set:\n\(printed)")
      }
      try set.base.validateEnumerableForFormatting()
    case .set(let set):
      for element in set.elements { try element.validateEnumerableForFormatting() }
    case .tuple(let tuple):
      for element in tuple.elements { try element.validateEnumerableForFormatting() }
    default: break
    }
  }

  func normalizeDeeply() throws {
    switch self {
    case .set(let set):
      for element in set.elements { try element.normalizeDeeply() }
      try set.normalize()
    case .tuple(let tuple): for element in tuple.elements { try element.normalizeDeeply() }
    case .record(let record):
      for value in record.values { try value.normalizeDeeply() }
      record.normalize()
    case .function(let function):
      for value in function.values { try value.normalizeDeeply() }
      try function.normalize()
    case .lambda(let lambda):
      for domain in lambda.domains { try domain.normalizeDeeply() }
    case .functionSet(let set):
      try set.domain.normalizeDeeply()
      try set.range.normalizeDeeply()
    case .recordSet(let set):
      for value in set.values { try value.normalizeDeeply() }
    case .tupleSet(let set):
      for value in set.sets { try value.normalizeDeeply() }
    case .powerset(let set):
      try set.base.normalizeDeeply()
    case .kSubset(let set):
      try set.base.normalizeDeeply()
    case .filtered(let set):
      try set.base.normalizeDeeply()
    case .union(let set), .intersection(let set), .difference(let set):
      try set.left.normalizeDeeply()
      try set.right.normalizeDeeply()
    case .bigUnion(let set):
      try set.base.normalizeDeeply()
    default: break
    }
  }
}
