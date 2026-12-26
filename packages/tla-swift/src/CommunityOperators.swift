import Foundation

/// Java operator overrides bundled with the community modules.
enum CommunityOperators {
  static func addBuiltins(to module: Module) -> Bool {
    switch module.name {
    case "Bitwise":
      attach(module, ["And", "Or", "Xor", "Not", "shiftR"], bitwise)
    case "FiniteSetsExt":
      attach(module, ["FoldSet", "Quantify", "kSubset"], finiteSetsExt)
    case "Functions":
      attach(module, ["IsInjective", "AntiFunction", "FoldFunction", "FoldFunctionOnSet"], functions)
    case "IOUtils":
      attach(module, ["atoi", "IOEnv", "IOSerialize", "IODeserialize"], ioUtils)
    case "UndirectedGraphs":
      attach(module, ["SimplePath", "AreConnectedIn", "ConnectedComponents"], undirectedGraphs)
    default:
      return false
    }
    return true
  }

  private static func attach(_ module: Module, _ names: [String], _ builtins: [String: Builtin]) {
    let wanted = Set(names)
    for symbol in module.definitions {
      guard let definition = symbol.definition, definition.module == module.name,
        wanted.contains(symbol.name), let builtin = builtins[symbol.name]
      else { continue }
      definition.builtin = builtin
    }
  }

  private static func overriding(_ signature: String, _ run: @escaping Builtin) -> Builtin {
    { arguments in
      do {
        return try run(arguments)
      } catch let error as EvaluationError where !error.isFromModule {
        throw EvaluationError(Code.moduleValueJavaMethodOverride, [signature, error.message])
      }
    }
  }

  private static func moduleArgumentError(
    _ position: String, _ name: String, _ expected: String, _ value: Value
  ) -> EvaluationError {
    EvaluationError.module(
      Code.moduleArgumentError, position, name, expected, value.printed)
  }

  private static func operatorArgument(_ value: Value) throws -> OperatorValue {
    guard case .operation(let operation) = value else {
      throw EvaluationError("Expected an operator, but instead got:\n\(value.printed)")
    }
    return operation
  }

  private static func enumerableElements(_ value: Value) throws -> [Value] {
    guard value.isEnumerable else { return [] }
    return try value.enumerateNormalized()
  }

  // MARK: - Bitwise

  private static let bitwise: [String: Builtin] = {
    let intValue = "tlc2.value.impl.IntValue"
    let value = "tlc2.value.impl.Value"
    func pairSignature(_ method: String) -> String {
      "public static \(intValue) tlc2.overrides.Bitwise.\(method)(\(Array(repeating: intValue, count: 4).joined(separator: ",")))"
    }
    func integer(_ value: Value, _ signature: String) throws -> Int32 {
      guard case .integer(let number) = value else {
        throw EvaluationError(
          "Cannot cast \(value.javaClassName) to tlc2.value.impl.IntValue")
      }
      return number
    }
    func definePair(_ name: String, _ compute: @escaping (Int32, Int32) -> Int32) -> Builtin {
      let signature = pairSignature(name)
      return overriding(signature) { arguments in
        _ = try integer(arguments[3], signature)
        _ = try integer(arguments[2], signature)
        let right = try integer(arguments[1], signature)
        let left = try integer(arguments[0], signature)
        return .integer(compute(left, right))
      }
    }
    let notSignature =
      "public static \(intValue) tlc2.overrides.Bitwise.NotR(\(intValue))"
    let shiftSignature =
      "public static \(intValue) tlc2.overrides.Bitwise.shiftR(\(intValue),\(intValue))"
    return [
      "And": definePair("And") { left, right in
        Int32(bitPattern: UInt32(bitPattern: left) & UInt32(bitPattern: right))
      },
      "Or": definePair("Or") { left, right in
        Int32(bitPattern: UInt32(bitPattern: left) | UInt32(bitPattern: right))
      },
      "Xor": definePair("Xor") { left, right in
        Int32(bitPattern: UInt32(bitPattern: left) ^ UInt32(bitPattern: right))
      },
      "Not": overriding(notSignature) { arguments in
        let number = try integer(arguments[0], notSignature)
        let unsigned = UInt32(bitPattern: number)
        let leading = unsigned == 0 ? 32 : unsigned.leadingZeroBitCount
        let shift = leading - 1
        let mask: UInt32 = shift < 0 || shift >= 31 ? 0 : (0x7fffffff >> UInt32(shift))
        return .integer(Int32(bitPattern: (~unsigned) & mask))
      },
      "shiftR": overriding(shiftSignature) { arguments in
        let position = try integer(arguments[1], shiftSignature)
        let number = try integer(arguments[0], shiftSignature)
        let amount = UInt32(bitPattern: position) & 31
        return .integer(Int32(bitPattern: UInt32(bitPattern: number) >> amount))
      },
    ]
  }()

  // MARK: - FiniteSetsExt

  private static let finiteSetsExt: [String: Builtin] = {
    let foldSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.FiniteSetsExt.foldSet(tlc2.value.impl.OpValue,tlc2.value.impl.Value,tlc2.value.impl.Enumerable)"
    let quantifySignature =
      "public static tlc2.value.impl.Value tlc2.overrides.FiniteSetsExt.quantify(tlc2.value.impl.Value,tlc2.value.impl.OpValue)"
    let kSubsetSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.FiniteSetsExt.kSubset(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    return [
      "FoldSet": overriding(foldSignature) { arguments in
        let set = arguments[2]
        guard set.isEnumerable else {
          throw EvaluationError(
            "Cannot cast \(set.javaClassName) to tlc2.value.impl.Enumerable")
        }
        let operation = try operatorArgument(arguments[0])
        var result = arguments[1]
        for element in try set.enumerateNormalized() {
          result = try operation.apply([element, result], control: [])
        }
        return result
      },
      "Quantify": overriding(quantifySignature) { arguments in
        let set = arguments[0]
        guard set.isEnumerable else {
          throw moduleArgumentError("first", "Quantify", "set", set)
        }
        let test = arguments[1]
        let operation = try operatorArgument(test)
        var count: Int32 = 0
        for element in try set.enumerateNormalized() {
          let value = try operation.apply([element], control: [])
          guard case .bool(let accepted) = value else {
            throw moduleArgumentError(
              "second", "Quantify", "boolean-valued operator", test)
          }
          if accepted { count += 1 }
        }
        return .integer(count)
      },
      "kSubset": overriding(kSubsetSignature) { arguments in
        let sizeValue = arguments[0]
        guard case .integer(let sizeNumber) = sizeValue, sizeNumber >= 0 else {
          throw moduleArgumentError("first", "kSubset", "natural number", sizeValue)
        }
        let base = arguments[1]
        guard base.isEnumerable else {
          throw moduleArgumentError("second", "kSubset", "set", base)
        }
        let elements = try base.enumerateNormalized()
        let size = Int(sizeNumber)
        return .set(
          EnumeratedSet(
            combinations(elements, size).map { combination in
              .set(EnumeratedSet(combination, isNormalized: true))
            }, isNormalized: false))
      },
    ]
  }()

  private static func combinations(_ elements: [Value], _ size: Int) -> [[Value]] {
    if size < 0 || size > elements.count { return [] }
    if size == 0 { return [[]] }
    var result: [[Value]] = []
    func choose(_ start: Int, _ selected: [Value]) {
      if selected.count == size {
        result.append(selected)
        return
      }
      var index = start
      while index < elements.count {
        choose(index + 1, selected + [elements[index]])
        index += 1
      }
    }
    choose(0, [])
    return result
  }

  // MARK: - Functions

  private static let functions: [String: Builtin] = {
    let injectiveSignature =
      "public static tlc2.value.impl.BoolValue tlc2.overrides.Functions.IsInjective(tlc2.value.impl.Value)"
    let antiSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.Functions.antiFunction(tlc2.value.impl.Value)"
    let foldSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.Functions.foldFunction(tlc2.value.impl.OpValue,tlc2.value.impl.Value,tlc2.value.impl.Value)"
    let foldOnSetSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.Functions.foldFunctionOnSet(tlc2.value.impl.OpValue,tlc2.value.impl.Value,tlc2.value.impl.Value,tlc2.value.impl.Value)"
    return [
      "IsInjective": overriding(injectiveSignature) { arguments in
        .bool(try isInjective(arguments[0]))
      },
      "AntiFunction": overriding(antiSignature) { arguments in
        try antiFunction(arguments[0])
      },
      "FoldFunction": overriding(foldSignature) { arguments in
        let value = arguments[2]
        guard let function = try value.toFunction() else {
          throw moduleArgumentError("third", "FoldFunction", "function", value)
        }
        let operation = try operatorArgument(arguments[0])
        try function.normalize()
        var result = arguments[1]
        for key in function.domainElements {
          guard let item = try function.select(key) else {
            throw EvaluationError(
              "The value \(key) is not in the function's domain.")
          }
          result = try operation.apply([item, result], control: [])
        }
        return result
      },
      "FoldFunctionOnSet": overriding(foldOnSetSignature) { arguments in
        let value = arguments[2]
        guard let function = try value.toFunction() else {
          throw moduleArgumentError("third", "FoldFunctionOnSet", "function", value)
        }
        let indices = arguments[3]
        guard indices.isEnumerable else {
          throw moduleArgumentError("fourth", "FoldFunctionOnSet", "set", indices)
        }
        let operation = try operatorArgument(arguments[0])
        var result = arguments[1]
        for index in try indices.enumerateNormalized() {
          guard let item = try function.select(index) else {
            throw EvaluationError(
              "The value \(index.printed) is not in the function's domain.")
          }
          result = try operation.apply([item, result], control: [])
        }
        return result
      },
    ]
  }()

  private static func isInjective(_ value: Value) throws -> Bool {
    if case .recordSet(let set) = value { return try areDistinct(set.values) }
    if let tuple = try value.toTuple() { return try areDistinct(tuple.elements) }
    if let record = try value.toRecord() { return try areDistinct(record.values) }
    if let function = try value.toFunction() { return try areDistinct(function.values) }
    throw EvaluationError.module(
      Code.moduleOneArgumentError, "IsInjective", "function", value.printed)
  }

  private static func areDistinct(_ values: [Value]) throws -> Bool {
    var seen: [Value] = []
    for value in values {
      for other in seen where try value.isEqual(to: other) { return false }
      seen.append(value)
    }
    return true
  }

  private static func antiFunction(_ value: Value) throws -> Value {
    guard let function = try value.toFunction() else {
      throw EvaluationError.module(
        Code.moduleOneArgumentError, "AntiFunction", "functions", value.printed)
    }
    try function.normalize()
    let domain = function.domainElements
    let range = function.values
    var order: [Int] = []
    for index in range.indices {
      var position = order.count
      while position > 0 {
        let comparison = try range[index].compare(range[order[position - 1]])
        if comparison >= 0 { break }
        position -= 1
      }
      order.insert(index, at: position)
    }
    var resultDomain: [Value] = []
    var resultRange: [Value] = []
    for index in order {
      let item = range[index]
      if let last = resultDomain.last, try last.isEqual(to: item) { continue }
      resultDomain.append(item)
      resultRange.append(domain[index])
    }
    return .function(
      FunctionValue(domain: resultDomain, values: resultRange, isNormalized: true))
  }

  // MARK: - IOUtils

  private static let ioUtils: [String: Builtin] = {
    let atoiSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.IOUtils.atoi(tlc2.value.impl.Value)"
    let envSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.IOUtils.ioEnv() throws java.io.IOException,java.lang.InterruptedException"
    let serializeSignature =
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioSerialize(tlc2.value.IValue,tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException"
    let deserializeSignature =
      "public static final tlc2.value.IValue tlc2.overrides.IOUtils.ioDeserialize(tlc2.value.impl.StringValue,tlc2.value.impl.BoolValue) throws java.io.IOException"
    return [
      "atoi": overriding(atoiSignature) { arguments in
        guard case .string(let text) = arguments[0],
          let value = parseJavaInt(text.text)
        else {
          throw EvaluationError.module(
            Code.moduleOneArgumentError, "atoi", "string", arguments[0].printed)
        }
        return .integer(value)
      },
      "IOEnv": overriding(envSignature) { _ in
        let environment = ProcessInfo.processInfo.environment
        let names = environment.keys.sorted()
        return .record(
          RecordValue(
            names: names.map { InternedString.get($0) },
            values: names.map { .string(environment[$0] ?? "") }, isNormalized: false))
      },
      "IOSerialize": overriding(serializeSignature) { arguments in
        guard case .string(let path) = arguments[1] else {
          throw EvaluationError(
            "Cannot cast \(arguments[1].javaClassName) to tlc2.value.impl.StringValue")
        }
        guard case .bool(let compressed) = arguments[2] else {
          throw EvaluationError(
            "Cannot cast \(arguments[2].javaClassName) to tlc2.value.impl.BoolValue")
        }
        try ValueStream.writeFile(
          arguments[0], path: path.text, compress: compressed,
          checkText: ValueStream.checkLatinText)
        return .bool(true)
      },
      "IODeserialize": overriding(deserializeSignature) { arguments in
        guard case .string(let path) = arguments[0] else {
          throw EvaluationError(
            "Cannot cast \(arguments[0].javaClassName) to tlc2.value.impl.StringValue")
        }
        guard case .bool(let compressed) = arguments[1] else {
          throw EvaluationError(
            "Cannot cast \(arguments[1].javaClassName) to tlc2.value.impl.BoolValue")
        }
        return try ValueStream.readFile(path: path.text, compress: compressed)
      },
    ]
  }()

  private static func parseJavaInt(_ text: String) -> Int32? {
    let characters = Array(text)
    guard !characters.isEmpty else { return nil }
    var isNegative = false
    var start = 0
    if characters[0] == "-" || characters[0] == "+" {
      isNegative = characters[0] == "-"
      start = 1
    }
    guard start < characters.count else { return nil }
    let limit: Int64 = isNegative ? 2_147_483_648 : 2_147_483_647
    var result: Int64 = 0
    for character in characters[start...] {
      guard character.unicodeScalars.count == 1,
        let scalar = character.unicodeScalars.first,
        scalar.properties.generalCategory == .decimalNumber,
        let digit = scalar.properties.numericValue
      else { return nil }
      result = result * 10 + Int64(digit)
      if result > limit { return nil }
    }
    if isNegative && result > 0 { return Int32(-result) }
    return Int32(result)
  }

  // MARK: - UndirectedGraphs

  private static let undirectedGraphs: [String: Builtin] = {
    let pathSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.UndirectedGraphs.simplePath(tlc2.value.impl.Value)"
    let connectedSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.UndirectedGraphs.areConnectedIn(tlc2.value.impl.Value,tlc2.value.impl.Value,tlc2.value.impl.Value)"
    let componentsSignature =
      "public static tlc2.value.impl.Value tlc2.overrides.UndirectedGraphs.connectedComponents(tlc2.value.impl.Value)"
    return [
      "SimplePath": overriding(pathSignature) { arguments in
        try simplePaths(arguments[0], operator: "SimplePath", position: "first")
      },
      "AreConnectedIn": overriding(connectedSignature) { arguments in
        let graph = try graphParts(
          arguments[2], operator: "AreConnectedIn", position: "third")
        guard let source = try index(of: arguments[0], in: graph.nodes) else {
          return .bool(false)
        }
        guard let target = try index(of: arguments[1], in: graph.nodes) else {
          return .bool(false)
        }
        if source == target { return .bool(true) }
        let adjacency = try undirectedAdjacency(nodes: graph.nodes, edges: graph.edges)
        let reachable = reachableNodes(from: source, adjacency: adjacency)
        return .bool(reachable[target])
      },
      "ConnectedComponents": overriding(componentsSignature) { arguments in
        let graph = try graphParts(
          arguments[0], operator: "ConnectedComponents", position: "first")
        let adjacency = try undirectedAdjacency(nodes: graph.nodes, edges: graph.edges)
        var parents = Array(graph.nodes.indices)
        func find(_ node: Int) -> Int {
          var root = node
          while parents[root] != root { root = parents[root] }
          var current = node
          while parents[current] != root {
            let parent = parents[current]
            parents[current] = root
            current = parent
          }
          return root
        }
        for node in graph.nodes.indices {
          for target in adjacency[node] {
            let sourceRoot = find(node)
            let targetRoot = find(target)
            if sourceRoot != targetRoot { parents[targetRoot] = sourceRoot }
          }
        }
        var roots: [Int] = []
        var components: [Int: [Value]] = [:]
        for node in graph.nodes.indices {
          let root = find(node)
          if components[root] == nil {
            roots.append(root)
            components[root] = []
          }
          components[root]!.append(graph.nodes[node])
        }
        return .set(
          EnumeratedSet(
            roots.map { root in
              .set(EnumeratedSet(components[root]!, isNormalized: true))
            }, isNormalized: false))
      },
    ]
  }()

  private struct GraphParts {
    let nodes: [Value]
    let edges: Value
  }

  private static func graphParts(_ value: Value, operator name: String, position: String) throws
    -> GraphParts
  {
    guard let record = try value.toRecord() else {
      throw moduleArgumentError(
        position, name, "undirected graph record with a node and an edge field", value)
    }
    func field(_ fieldName: String) -> Value? {
      guard let index = record.names.firstIndex(where: { $0.text == fieldName }) else {
        return nil
      }
      return record.values[index]
    }
    guard let node = field("node"), node.isEnumerable else {
      throw moduleArgumentError(
        position, name, "undirected graph record whose node field is a set", value)
    }
    guard let edge = field("edge"), edge.isEnumerable else {
      throw moduleArgumentError(
        position, name, "undirected graph record whose edge field is a set", value)
    }
    return GraphParts(nodes: try node.enumerateNormalized(), edges: edge)
  }

  private static func index(of element: Value, in nodes: [Value]) throws -> Int? {
    for (index, node) in nodes.enumerated() where try node.isEqual(to: element) {
      return index
    }
    return nil
  }

  private static func setEndpoints(_ edge: Value) throws -> (Value, Value)? {
    guard edge.isEnumerable else { return nil }
    let elements = try edge.enumerateNormalized()
    guard elements.count == 1 || elements.count == 2 else { return nil }
    return (elements[0], elements[elements.count - 1])
  }

  private static func undirectedAdjacency(nodes: [Value], edges: Value) throws -> [[Int]] {
    var adjacency = Array(repeating: [Int](), count: nodes.count)
    for edge in try edges.enumerateNormalized() {
      guard let endpoints = try setEndpoints(edge) else { continue }
      guard let source = try index(of: endpoints.0, in: nodes),
        let target = try index(of: endpoints.1, in: nodes)
      else { continue }
      adjacency[source].append(target)
      if source != target { adjacency[target].append(source) }
    }
    return adjacency
  }

  private static func reachableNodes(from source: Int, adjacency: [[Int]]) -> [Bool] {
    var visited = Array(repeating: false, count: adjacency.count)
    visited[source] = true
    var frontier = [source]
    var index = 0
    while index < frontier.count {
      for target in adjacency[frontier[index]] where !visited[target] {
        visited[target] = true
        frontier.append(target)
      }
      index += 1
    }
    return visited
  }

  private static func simplePaths(_ value: Value, operator name: String, position: String) throws
    -> Value
  {
    let graph = try graphParts(value, operator: name, position: position)
    let adjacency = try undirectedAdjacency(nodes: graph.nodes, edges: graph.edges)
    var paths: [Value] = []
    var visited = Array(repeating: false, count: graph.nodes.count)
    func extend(_ path: [Int]) throws {
      paths.append(.tuple(TupleValue(path.map { graph.nodes[$0] })))
      for next in adjacency[path[path.count - 1]] where !visited[next] {
        visited[next] = true
        try extend(path + [next])
        visited[next] = false
      }
    }
    for start in graph.nodes.indices {
      visited[start] = true
      try extend([start])
      visited[start] = false
    }
    return .set(EnumeratedSet(paths, isNormalized: false))
  }
}
