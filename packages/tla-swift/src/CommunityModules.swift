/// tla-ts src/community-modules.ts, lines 1-706
import Foundation

private let intValue = "tlc2.value.impl.IntValue"

private func getBitwiseSignature(_ method: String, _ arity: Int) -> String {
  "public static \(intValue) tlc2.overrides.Bitwise.\(method)(\(Array(repeating: intValue, count: arity).joined(separator: ",")))"
}

// TLC's MethodHandle casts all four arguments, from the last to the first.
private func defineBitwisePair(_ name: String, _ compute: @escaping (Int, Int) -> Int) -> Builtin {
  let signature = getBitwiseSignature(name, 4)
  return checkJavaArity(
    defineOperator(name, 4) { args in
      _ = try getJavaInteger(try getValue(args, 3, name), signature)
      _ = try getJavaInteger(try getValue(args, 2, name), signature)
      let right = try getJavaInteger(try getValue(args, 1, name), signature)
      return .number(compute(try getJavaInteger(try getValue(args, 0, name), signature), right))
    },
    signature
  )
}

func invertBits(_ value: Int) -> Int {
  Int(
    ~Int32(truncatingIfNeeded: value)
      & (Int32.max >> ((UInt32(truncatingIfNeeded: value).leadingZeroBitCount - 1) & 31)))
}

func shiftRight(_ value: Int, _ shift: Int) -> Int {
  Int(Int32(bitPattern: UInt32(truncatingIfNeeded: value) >> (shift & 31)))
}

private let notSignature = getBitwiseSignature("NotR", 1)

private let shiftSignature = getBitwiseSignature("shiftR", 2)

// All builtin tables below are read-only after initialization. Overrides modify copies.
nonisolated(unsafe) private let bitwiseOperators: [Builtin] = [
  defineBitwisePair(
    "And",
    { left, right in
      Int(Int32(truncatingIfNeeded: left) & Int32(truncatingIfNeeded: right))
    }),
  defineBitwisePair(
    "Or",
    { left, right in
      Int(Int32(truncatingIfNeeded: left) | Int32(truncatingIfNeeded: right))
    }),
  defineBitwisePair(
    "Xor",
    { left, right in
      Int(Int32(truncatingIfNeeded: left) ^ Int32(truncatingIfNeeded: right))
    }),
  checkJavaArity(
    defineOperator("Not", 1) { args in
      .number(invertBits(try getJavaInteger(try getValue(args, 0, "Not"), notSignature)))
    },
    notSignature
  ),
  checkJavaArity(
    defineBinary("shiftR") { value, position in
      let shift = try getJavaInteger(position, shiftSignature)
      return .number(shiftRight(try getJavaInteger(value, shiftSignature), shift))
    },
    shiftSignature
  ),
]

private let value = "tlc2.value.impl.Value"

private func createCommunityIoUtilsOperators(
  _ files: FileSystem, _ evaluateReplaced: @escaping EvaluateReplaced,
  _ environmentVariables: OrderedMap<String, String>
) -> [Builtin] {
  [
    createSerializeOperator("tlc2.overrides.IOUtils") { args, context in
      try serializeNdJson(files, args)
        ?? (try serializeText(files, args)).map(Value.object)
        ?? (try evaluateReplaced("Serialize", args, context))
    },
    createDeserializeOperator { args, context in
      try deserializeText(files, args).map(Value.object)
        ?? (try evaluateReplaced("Deserialize", args, context))
    },
  ] + createValueFileOperators(files) + [
    overrideWithJava(
      defineOperator("atoi", 1) { args in
        let text = try getValue(args, 0, "atoi")
        let value: Int? =
          if case .string(let string) = text { parseJavaInt(string.units) } else { nil }
        guard let value else {
          throw TlaModuleError(
            "The argument of atoi should be a string, but instead it is:\n\(prettyPrint(try formatValue(text)))"
          )
        }
        return .number(value)
      },
      "public static \(value) tlc2.overrides.IOUtils.atoi(\(value))"
    ),
    overrideWithJava(
      defineOperator("IOEnv", 0) { _ in
        .object(
          try createRecord(
            environmentVariables.entries.map {
              (TlaString.get($0.key), .string(TlaString.get($0.value)))
            }))
      },
      "public static \(value) tlc2.overrides.IOUtils.ioEnv() throws java.io.IOException,java.lang.InterruptedException"
    ),
  ]
}

private func toSetEnumeration(_ value: Value?) throws -> ObjectValue? {
  guard let value, isTlcEnumerable(value), case .object(let object) = value else { return nil }
  return isEnumeratedSet(value) ? object : try toSetEnumLikeTlc(value)
}

private func toNormalizedSet(_ value: Value) throws -> SetValue {
  let set = try toFiniteSet(.object(try toSetEnumLikeTlc(value)))
  try normalizeShallowly(.object(set))
  return set
}

private func getField(_ record: FunctionValue, _ name: String) throws -> Value? {
  let index = try findSortedIndex(record.domain, .string(TlaString.get(name)))
  return index < 0 ? nil : index < record.range.length ? record.range[index] : nil
}

private func getGraphElements(_ graph: FunctionValue, _ name: String) throws -> ValueArray {
  guard let field = try getField(graph, name) else {
    throw TlaNullPointerError(
      "Cannot invoke \"tlc2.value.impl.Value.toSetEnum()\" because the return value of \"tlc2.value.impl.RecordValue.select(tlc2.value.impl.Value)\" is null"
    )
  }
  if !isTlcEnumerable(field) {
    throw TlaNullPointerError(
      "Cannot invoke \"tlc2.value.impl.Value.normalize()\" because the return value of \"tlc2.value.impl.Value.toSetEnum()\" is null"
    )
  }
  return try toNormalizedSet(field).elements
}

private struct Graph {
  let node: Value
  let edge: Value
  let coverage: Coverage?
}

private struct GraphKind: Sendable {
  enum Mode: String {
    case forward
    case symmetric
    case transpose
  }

  let className: String
  let noun: String
  let mode: Mode
  let getEndpoints: @Sendable (Value, Coverage?) throws -> ValueArray?
}

private func toGraph(
  _ `operator`: String, _ position: String, _ noun: String, _ value: Value, _ context: Context?
) throws -> Graph {
  guard let record = try toTlcRecord(value) else {
    throw try createModuleArgumentError(
      position,
      `operator`,
      "\(noun) record with a node and an edge field",
      value
    )
  }
  guard let node = try getField(record, "node"), try toSetEnumeration(node) != nil else {
    throw try createModuleArgumentError(
      position,
      `operator`,
      "\(noun) record whose node field is a set",
      value
    )
  }
  guard let edge = try getField(record, "edge"), try toSetEnumeration(edge) != nil else {
    throw try createModuleArgumentError(
      position,
      `operator`,
      "\(noun) record whose edge field is a set",
      value
    )
  }
  return Graph(node: node, edge: edge, coverage: context?.environment.coverage)
}

private func chargeDraws(_ coverage: Coverage?, _ set: Value, _ draws: Int) {
  if let coverage { costCoverage(coverage, set, draws) }
}

private func getSetEndpoints(_ edge: Value, _ coverage: Coverage?) throws -> ValueArray? {
  if !isTlcEnumerable(edge) { return nil }
  let set = try toNormalizedSet(edge)
  if set.elements.length == 0 || set.elements.length > 2 { return nil }
  chargeDraws(coverage, edge, 2)
  return [set.elements[0], set.elements[set.elements.length - 1]]
}

private func getTupleEndpoints(_ edge: Value) throws -> ValueArray? {
  let elements = try getSequenceElements(edge)
  return elements?.length == 2 ? elements : nil
}

private let directed = GraphKind(
  className: "Graphs",
  noun: "graph",
  mode: .forward,
  getEndpoints: { edge, _ in try getTupleEndpoints(edge) }
)

private let undirected = GraphKind(
  className: "UndirectedGraphs",
  noun: "undirected graph",
  mode: .symmetric,
  getEndpoints: { edge, coverage in try getSetEndpoints(edge, coverage) }
)

private func getAdjacency(
  _ graph: Graph, _ nodes: SetValue, _ getEndpoints: (Value, Coverage?) throws -> ValueArray?,
  _ mode: GraphKind.Mode
) throws -> [[Int]] {
  var adjacency = nodes.elements.items.map { _ in [Int]() }
  for edge in try toNormalizedSet(graph.edge).elements {
    chargeDraws(graph.coverage, graph.edge, 1)
    guard let endpoints = try getEndpoints(edge, graph.coverage) else { continue }
    let source = try getElementIndexLikeTlc(endpoints[0], nodes)
    if source < 0 { continue }
    let target = try getElementIndexLikeTlc(endpoints[1], nodes)
    if target < 0 { continue }
    if mode == .transpose {
      adjacency[target].append(source)
    } else {
      adjacency[source].append(target)
    }
    if mode == .symmetric && source != target { adjacency[target].append(source) }
  }
  chargeDraws(graph.coverage, graph.edge, 1)
  return adjacency
}

private func getReachable(_ source: Int, _ adjacency: [[Int]]) -> [Bool] {
  var isVisited = adjacency.map { _ in false }
  isVisited[source] = true
  var frontier = [source]
  var index = 0
  while index < frontier.count {
    for successor in adjacency[frontier[index]] {
      if isVisited[successor] { continue }
      isVisited[successor] = true
      frontier.append(successor)
    }
    index += 1
  }
  return isVisited
}

private func extendSimplePath(
  _ nodes: ValueArray, _ adjacency: [[Int]], _ path: inout [Int], _ isVisited: inout [Bool],
  _ paths: ValueArray
) {
  paths.push(.object(createTuple(ValueArray(path.map { node in nodes[node] }))))
  for successor in adjacency[path[path.count - 1]] {
    if isVisited[successor] { continue }
    isVisited[successor] = true
    path.append(successor)
    extendSimplePath(nodes, adjacency, &path, &isVisited, paths)
    _ = path.popLast()
    isVisited[successor] = false
  }
}

private func findRoot(_ parents: inout [Int], _ node: Int) -> Int {
  var root = node
  while parents[root] != root { root = parents[root] }
  var current = node
  while current != root {
    let parent = parents[current]
    parents[current] = root
    current = parent
  }
  return root
}

private func getGraphSignature(_ graphKind: GraphKind, _ method: String, _ arity: Int) -> String {
  "public static \(value) tlc2.overrides.\(graphKind.className).\(method)(\(Array(repeating: value, count: arity).joined(separator: ",")))"
}

private func createPathOperators(_ graphKind: GraphKind) -> [Builtin] {
  [
    overrideWithJava(
      defineContextOperator("SimplePath", 1) { args, context in
        let value = try getValue(args, 0, "SimplePath")
        let graph = try toGraph("SimplePath", "first", graphKind.noun, value, context)
        let nodes = try toNormalizedSet(graph.node)
        let adjacency = try getAdjacency(graph, nodes, graphKind.getEndpoints, graphKind.mode)
        let paths = ValueArray()
        var isVisited = adjacency.map { _ in false }
        chargeDraws(graph.coverage, graph.node, nodes.elements.length + 1)
        for start in 0..<nodes.elements.length {
          isVisited[start] = true
          var path = [start]
          extendSimplePath(nodes.elements, adjacency, &path, &isVisited, paths)
          isVisited[start] = false
        }
        return .object(try createEnumeratedSet(paths))
      },
      getGraphSignature(graphKind, "simplePath", 1)
    ),
    overrideWithJava(
      defineContextOperator("AreConnectedIn", 3) { args, context in
        let value = try getValue(args, 2, "AreConnectedIn")
        let graph = try toGraph("AreConnectedIn", "third", graphKind.noun, value, context)
        let nodes = try toNormalizedSet(graph.node)
        let source = try getElementIndexLikeTlc(try getValue(args, 0, "AreConnectedIn"), nodes)
        if source < 0 { return .boolean(false) }
        let target = try getElementIndexLikeTlc(try getValue(args, 1, "AreConnectedIn"), nodes)
        if target < 0 { return .boolean(false) }
        if source == target { return .boolean(true) }
        let adjacency = try getAdjacency(graph, nodes, graphKind.getEndpoints, graphKind.mode)
        return .boolean(getReachable(source, adjacency)[target])
      },
      getGraphSignature(graphKind, "areConnectedIn", 3)
    ),
  ]
}

private func isStronglyConnected(_ value: Value, _ context: Context?) throws -> Bool {
  let graph = try toGraph("IsStronglyConnected", "first", directed.noun, value, context)
  let nodes = try toNormalizedSet(graph.node)
  if nodes.elements.length == 0 { return true }
  chargeDraws(graph.coverage, graph.node, 1)
  let successors = try getAdjacency(
    graph, nodes, { edge, _ in try getTupleEndpoints(edge) }, .forward)
  if getReachable(0, successors).contains(false) { return false }
  let predecessors = try getAdjacency(
    graph, nodes, { edge, _ in try getTupleEndpoints(edge) }, .transpose)
  return !getReachable(0, predecessors).contains(false)
}

nonisolated(unsafe) private let graphsOperators: [Builtin] =
  createPathOperators(directed) + [
    overrideWithJava(
      defineContextOperator("IsStronglyConnected", 1) { args, context in
        .boolean(try isStronglyConnected(try getValue(args, 0, "IsStronglyConnected"), context))
      },
      getGraphSignature(directed, "isStronglyConnected", 1)
    )
  ]

nonisolated(unsafe) private let undirectedGraphsOperators: [Builtin] =
  createPathOperators(undirected) + [
    overrideWithJava(
      defineContextOperator("ConnectedComponents", 1) { args, context in
        let graph = try toGraph(
          "ConnectedComponents",
          "first",
          undirected.noun,
          try getValue(args, 0, "ConnectedComponents"),
          context
        )
        let nodes = try toNormalizedSet(graph.node)
        chargeDraws(graph.coverage, graph.node, nodes.elements.length + 1)
        var parents = Array(nodes.elements.items.indices)
        for edge in try toNormalizedSet(graph.edge).elements {
          chargeDraws(graph.coverage, graph.edge, 1)
          guard let endpoints = try getSetEndpoints(edge, graph.coverage) else { continue }
          let source = try getElementIndexLikeTlc(endpoints[0], nodes)
          if source < 0 { continue }
          let target = try getElementIndexLikeTlc(endpoints[1], nodes)
          if target < 0 { continue }
          let sourceRoot = findRoot(&parents, source)
          let targetRoot = findRoot(&parents, target)
          if sourceRoot != targetRoot { parents[targetRoot] = sourceRoot }
        }
        chargeDraws(graph.coverage, graph.edge, 1)
        chargeDraws(graph.coverage, graph.node, nodes.elements.length + 1)
        let components = OrderedMap<Int, ValueArray>()
        for node in 0..<nodes.elements.length {
          let root = findRoot(&parents, node)
          let component = components.get(root)
          if let component {
            component.push(nodes.elements[node])
          } else {
            components.set(root, [nodes.elements[node]])
          }
        }
        return .object(
          try createSet(
            ValueArray(
              try components.entries.map { component in
                .object(try createSet(component.value))
              })))
      },
      getGraphSignature(undirected, "connectedComponents", 1)
    )
  ]

private func getNatural(_ args: ValueArray, _ index: Int, _ position: String, _ name: String)
  throws -> Int
{
  let value = try getValue(args, index, name)
  guard case .number(let number) = value, number >= 0 else {
    throw try createModuleArgumentError(position, name, "natural number", value)
  }
  return number
}

nonisolated(unsafe) private let combinatoricsOperators: [Builtin] = [
  overrideWithJava(
    defineOperator("choose", 2) { args in
      let size = try getNatural(args, 0, "first", "choose")
      let chosen = try getNatural(args, 1, "second", "choose")
      // Deviation from TLC: its table index overflows from a size of 46345, and choose fails with an ArrayIndexOutOfBoundsException.
      let factors = min(chosen, size - chosen)
      if factors < 0 { return .number(0) }
      var result = 1.0
      var index = 1
      while index <= factors {
        result = (result * Double(size - index + 1)) / Double(index)
        if result > Double(maximumInteger) { throw createOverflowError("\(size)choose\(chosen)") }
        index += 1
      }
      return .number(Int(result))
    },
    "public static \(value) tlc2.overrides.Combinatorics.chse(\(value),\(value))"
  )
]

private func getInteger(_ record: Value, _ name: String) throws -> Int {
  let value = try applyFunction(record, .string(TlaString.get(name)))
  guard case .number(let number) = value else {
    throw createClassCastError("tlc2.value.impl.\(getJavaClassName(value))", intValue)
  }
  return number
}

private func getGreatestCommonDivisor(_ left: Int, _ right: Int) -> Int {
  right == 0 ? abs(left) : getGreatestCommonDivisor(right, left % right)
}

nonisolated(unsafe) private let dyadicRationalsOperators: [Builtin] = [
  overrideWithJava(
    defineOperator("Reduce", 1) { args in
      let rational = try getValue(args, 0, "Reduce")
      let denominator = try getInteger(rational, "den")
      let numerator = try getInteger(rational, "num")
      let divisor = getGreatestCommonDivisor(numerator, denominator)
      if divisor == 0 { throw TlaEvaluationError("/ by zero") }
      if divisor > maximumInteger {
        let pair =
          "\(numerator.formatted(.number.locale(Locale(identifier: "en_US")))), \(denominator.formatted(.number.locale(Locale(identifier: "en_US"))))"
        throw TlaEvaluationError("overflow: gcd(\(pair)) is 2^31")
      }
      if divisor == 1 { return rational }
      return .object(
        try createRecord([
          (TlaString.get("den"), .number(denominator / divisor)),
          (TlaString.get("num"), .number(numerator / divisor)),
        ]))
    },
    "public static \(value) tlc2.overrides.DyadicRationals.reduce(\(value))"
  )
]

private let causalOrderSignature =
  "public static \(value) tlc2.overrides.VectorClocks.causalOrder(tlc2.value.impl.TupleValue,tlc2.value.impl.OpValue,tlc2.value.impl.OpValue,tlc2.value.impl.OpValue)"

private final class HostLog {
  let host: Value
  var entries: [Int]
  var head: Int
  var time: Value

  init(_ host: Value, _ entries: [Int], _ head: Int, _ time: Value) {
    self.host = host
    self.entries = entries
    self.head = head
    self.time = time
  }
}

private struct LogEntry {
  let value: Value
  let clock: Value
  let time: Value
  let hosts: ValueArray
  let parents: OrderedSet<Int>
  let children: OrderedSet<Int>
}

private func getHostLog(_ logs: OrderedMap<String, HostLog>, _ host: Value) throws -> HostLog {
  guard let log = logs.get(try getValueKey(host)) else {
    throw TlaNullPointerError(
      "Cannot invoke \"tlc2.value.impl.Value.compareTo(Object)\" because the return value of \"java.util.Map.get(Object)\" is null"
    )
  }
  return log
}

nonisolated(unsafe) private let vectorClocksOperators: [Builtin] = [
  overrideWithJava(
    defineHigherOrderOperator("CausalOrder", 4) { args, _ in
      let log = try getValue(args, 0, "CausalOrder")
      if getJavaClassName(log) != "TupleValue" {
        throw TlaEvaluationError(
          "Cannot cast tlc2.value.impl.\(getJavaClassName(log)) to tlc2.value.impl.TupleValue"
        )
      }
      let getClock = try getOperator(args, 1, "CausalOrder")
      let getNode = try getOperator(args, 2, "CausalOrder")
      let getDomain = try getOperator(args, 3, "CausalOrder")
      var entries: [LogEntry] = []
      let logs = OrderedMap<String, HostLog>()
      for value in try toFiniteFunction(log).range {
        let host = try getNode.call([value])
        let clock = try getClock.call([value])
        let time = try applyFunction(clock, host)
        let hosts = try toFiniteSet(try getDomain.call([clock])).elements
        let key = try getValueKey(host)
        let hostLog = logs.get(key) ?? HostLog(host, [], 0, .number(0))
        logs.set(key, hostLog)
        hostLog.entries.append(entries.count)
        entries.append(
          LogEntry(
            value: value, clock: clock, time: time, hosts: hosts,
            parents: OrderedSet(), children: OrderedSet()
          ))
      }
      // VectorClocks keeps each host's log in a HashMap, whose order follows TLC's fingerprints.
      let hostLogs = try getHashMapOrder(
        logs.entries.indices,
        { index in
          getLongHash(Int64(bitPattern: try getTlcFingerprint([logs.entries[index].value.host])))
        }
      ).map { logs.entries[$0].value }
      for hostLog in hostLogs {
        hostLog.entries = try ArraySort.sort(hostLog.entries) { left, right in
          try compareValues(entries[left].time, entries[right].time)
        }
      }
      for hostLog in hostLogs {
        for other in hostLogs { other.time = .number(0) }
        for index in hostLog.entries {
          let entry = entries[index]
          hostLog.time = entry.time
          for otherHost in entry.hosts {
            let time = try applyFunction(entry.clock, otherHost)
            let otherLog = try getHostLog(logs, otherHost)
            if try compareValues(otherLog.time, time) >= 0 { continue }
            otherLog.time = time
            guard case .number(let number) = time else {
              throw createClassCastError(
                "tlc2.value.impl.\(getJavaClassName(time))",
                "tlc2.value.impl.IntValue"
              )
            }
            guard let parent = getItem(otherLog.entries, number - 1) else {
              throw TlaEvaluationError("Index: \(number - 1), Size: \(otherLog.entries.count)")
            }
            entry.parents.add(parent)
            entries[parent].children.add(index)
          }
        }
      }
      let sorted = ValueArray()
      for _ in 0..<entries.count {
        for hostLog in hostLogs {
          if hostLog.head == hostLog.entries.count { continue }
          let index = hostLog.entries[hostLog.head]
          if entries[index].parents.size > 0 { continue }
          hostLog.head += 1
          for child in entries[index].children { entries[child].parents.delete(index) }
          sorted.push(entries[index].value)
        }
      }
      return .object(createTuple(sorted))
    },
    causalOrderSignature
  )
]

private func getDotFingerprint(_ value: Value) throws -> Int64 {
  Int64(bitPattern: try getTlcFingerprint([value]))
}

nonisolated(unsafe) private let graphVizOperators: [Builtin] = [
  overrideWithJava(
    defineHigherOrderOperator("DotDiGraph", 3) { args, _ in
      let graph = try getValue(args, 0, "DotDiGraph")
      if getJavaClassName(graph) != "RecordValue" {
        throw TlaEvaluationError(
          "An DiGraph must be a record. Value given is of type: tlc2.value.impl.\(getJavaClassName(graph))"
        )
      }
      let getNodeLabel = try getOperator(args, 1, "DotDiGraph")
      let getEdgeLabel = try getOperator(args, 2, "DotDiGraph")
      let record = try toFiniteFunction(graph)
      var text = "digraph MyGraph {"
      for node in try getGraphElements(record, "node") {
        text += try
          "\(getDotFingerprint(node))[label=\(formatValue(try getNodeLabel.call([node])))];"
      }
      for edge in try getGraphElements(record, "edge") {
        guard let ends = try getSequenceElements(edge) else {
          throw TlaNullPointerError("Cannot read field \"elems\" because \"<local9>\" is null")
        }
        if ends.length < 2 {
          throw TlaEvaluationError("Index \(ends.length) out of bounds for length \(ends.length)")
        }
        let label = try formatValue(try getEdgeLabel.call([.object(createTuple(ends))]))
        text += try "\(getDotFingerprint(ends[0]))->\(getDotFingerprint(ends[1]))[label=\(label)];"
      }
      return .string(rankString(TlaString.get("\(text)}")))
    },
    "public static \(value) tlc2.overrides.GraphViz.dotDiGraph(\(value),tlc2.value.impl.OpValue,tlc2.value.impl.OpValue) throws java.lang.Exception"
  )
]

private func toChiSquareFunction(_ value: Value, _ position: String) throws -> FunctionValue {
  // Deviation from TLC: the Java method crashes with a NullPointerException instead of reporting the argument.
  guard isFunctionValue(value), case .object(let object) = value else {
    throw try createModuleArgumentError(position, "ChiSquare", "function", value)
  }
  return try toFunctionRecord(object)
}

private func getCounts(_ functionValue: FunctionValue) throws -> [Int] {
  try functionValue.range.items.map { count in
    guard case .number(let number) = count else {
      throw createClassCastError(
        "tlc2.value.impl.\(getJavaClassName(count))",
        "tlc2.value.impl.IntValue"
      )
    }
    return number
  }
}

nonisolated(unsafe) private let statisticsOperators: [Builtin] = [
  overrideWithJava(
    defineOperator("ChiSquare", 3) { args in
      let expected = try toChiSquareFunction(try getValue(args, 0, "ChiSquare"), "first")
      let observed = try toChiSquareFunction(try getValue(args, 1, "ChiSquare"), "second")
      let level = try getValue(args, 2, "ChiSquare")
      guard case .string(let string) = level else {
        throw try createModuleArgumentError(
          "third",
          "ChiSquare",
          "StringValue representing a double in (0, .5]",
          level
        )
      }
      let expectedCounts = try getCounts(expected)
      let observedCounts = try getCounts(observed)
      guard let alpha = parseJavaDouble(string.units) else {
        throw TlaEvaluationError(
          trimJava(string.units).isEmpty ? "empty String" : "For input string: \"\(string.text)\""
        )
      }
      return .boolean(
        try !isChiSquareRejected(
          expectedCounts.map(Double.init), observedCounts.map(Double.init), alpha
        ))
    },
    "public static \(value) tlc2.overrides.Statistics.chiSquare(\(value),\(value),\(value))"
  )
]

func getCommunityOverrides(
  _ name: String, _ files: FileSystem, _ evaluateReplaced: @escaping EvaluateReplaced,
  _ environmentVariables: OrderedMap<String, String>
) -> [Builtin]? {
  if name == "Bitwise" { return bitwiseOperators }
  if name == "BagsExt" { return communityBagsOperators }
  if name == "CBOR" { return createCborOperators(files) }
  if name == "CSV" { return createCsvOperators(files) }
  if name == "Combinatorics" { return combinatoricsOperators }
  if name == "DyadicRationals" { return dyadicRationalsOperators }
  if name == "FiniteSetsExt" { return finiteSetsOperators }
  if name == "Functions" { return functionsOperators }
  if name == "Graphs" { return graphsOperators }
  if name == "GraphViz" { return graphVizOperators }
  if name == "IOUtils" {
    return createCommunityIoUtilsOperators(files, evaluateReplaced, environmentVariables)
  }
  if name == "SequencesExt" { return createSequencesOperators(evaluateReplaced) }
  if name == "Statistics" { return statisticsOperators }
  if name == "SVG" { return svgOperators }
  if name == "VectorClocks" { return vectorClocksOperators }
  return name == "UndirectedGraphs" ? undirectedGraphsOperators : nil
}
