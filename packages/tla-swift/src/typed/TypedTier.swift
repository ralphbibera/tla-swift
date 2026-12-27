import Foundation

/// A small typed execution tier for specifications whose state variables are plain integers.
/// Anything outside the supported fragment declines, leaving the general checker to run.
final class TypedTier {
  enum Value {
    case int(Int32)
    case bool(Bool)

    func equals(_ other: Value) -> Bool {
      switch (self, other) {
      case (.int(let left), .int(let right)): return left == right
      case (.bool(let left), .bool(let right)): return left == right
      default: return false
      }
    }
  }

  struct Unsupported: Error {}

  struct Summary {
    let generated: Int
    let distinct: Int
    let depth: Int
    let fingerprints: Set<UInt64>
  }

  final class Node {
    enum Kind {
      case constant(Value)
      case variable(Int)
      case add(Node, Node)
      case subtract(Node, Node)
      case multiply(Node, Node)
      case divide(Node, Node)
      case modulo(Node, Node)
      case less(Node, Node)
      case lessEqual(Node, Node)
      case greater(Node, Node)
      case greaterEqual(Node, Node)
      case equal(Node, Node)
      case notEqual(Node, Node)
      case and(Node, Node)
      case or(Node, Node)
      case not(Node)
      case ifThenElse(Node, Node, Node)
    }

    let kind: Kind

    init(_ kind: Kind) { self.kind = kind }

    func evaluate(_ words: UnsafePointer<Int64>) throws -> Value {
      switch kind {
      case .constant(let value): return value
      case .variable(let index):
        let stored = words[index]
        guard stored >= Int64(Int32.min), stored <= Int64(Int32.max) else { throw Unsupported() }
        return .int(Int32(stored))
      case .add(let left, let right):
        let (a, b) = (try left.integer(words), try right.integer(words))
        guard let result = Int32(exactly: Int64(a) + Int64(b)) else { throw Unsupported() }
        return .int(result)
      case .subtract(let left, let right):
        let (a, b) = (try left.integer(words), try right.integer(words))
        guard let result = Int32(exactly: Int64(a) - Int64(b)) else { throw Unsupported() }
        return .int(result)
      case .multiply(let left, let right):
        let (a, b) = (try left.integer(words), try right.integer(words))
        guard let result = Int32(exactly: Int64(a) * Int64(b)) else { throw Unsupported() }
        return .int(result)
      case .divide(let left, let right):
        let (a, b) = (try left.integer(words), try right.integer(words))
        guard b != 0 else { throw Unsupported() }
        var quotient = a / b
        if (a < 0) != (b < 0) && quotient * b != a { quotient -= 1 }
        return .int(quotient)
      case .modulo(let left, let right):
        let (a, b) = (try left.integer(words), try right.integer(words))
        guard b > 0 else { throw Unsupported() }
        let remainder = a % b
        return .int(remainder < 0 ? remainder + b : remainder)
      case .less(let left, let right):
        return .bool(try left.integer(words) < right.integer(words))
      case .lessEqual(let left, let right):
        return .bool(try left.integer(words) <= right.integer(words))
      case .greater(let left, let right):
        return .bool(try left.integer(words) > right.integer(words))
      case .greaterEqual(let left, let right):
        return .bool(try left.integer(words) >= right.integer(words))
      case .equal(let left, let right):
        return .bool(try left.evaluate(words).equals(try right.evaluate(words)))
      case .notEqual(let left, let right):
        return .bool(try !left.evaluate(words).equals(try right.evaluate(words)))
      case .and(let left, let right):
        guard try left.boolean(words) else { return .bool(false) }
        return .bool(try right.boolean(words))
      case .or(let left, let right):
        if try left.boolean(words) { return .bool(true) }
        return .bool(try right.boolean(words))
      case .not(let child):
        return .bool(try !child.boolean(words))
      case .ifThenElse(let condition, let whenTrue, let whenFalse):
        return try condition.boolean(words) ? whenTrue.evaluate(words) : whenFalse.evaluate(words)
      }
    }

    func integer(_ words: UnsafePointer<Int64>) throws -> Int32 {
      guard case .int(let value) = try evaluate(words) else { throw Unsupported() }
      return value
    }

    func boolean(_ words: UnsafePointer<Int64>) throws -> Bool {
      guard case .bool(let value) = try evaluate(words) else { throw Unsupported() }
      return value
    }

    func referencedVariables() -> Set<Int> {
      switch kind {
      case .constant: return []
      case .variable(let index): return [index]
      case .add(let left, let right), .subtract(let left, let right),
        .multiply(let left, let right), .divide(let left, let right),
        .modulo(let left, let right), .less(let left, let right),
        .lessEqual(let left, let right), .greater(let left, let right),
        .greaterEqual(let left, let right), .equal(let left, let right),
        .notEqual(let left, let right), .and(let left, let right), .or(let left, let right):
        return left.referencedVariables().union(right.referencedVariables())
      case .not(let child): return child.referencedVariables()
      case .ifThenElse(let condition, let whenTrue, let whenFalse):
        return condition.referencedVariables().union(whenTrue.referencedVariables())
          .union(whenFalse.referencedVariables())
      }
    }
  }

  struct Branch {
    var guards: [Node] = []
    var assignments: [(slot: Int, value: Node)] = []
  }

  final class Compiler {
    let variables: [String: Int]
    var slots = Set<Int>()
    var initializers: [(slot: Int, value: Node)] = []
    var branches: [Branch] = []
    var invariants: [Node] = []

    init(variables: [String: Int]) {
      self.variables = variables
    }

    func unwrap(_ expression: Expression) -> Expression {
      var current = expression
      while current.operation == .label, let first = current.arguments.first {
        current = first
      }
      return current
    }

    func compile(_ expression: Expression) -> Node? {
      let expression = unwrap(expression)
      if expression.operation == .numeral {
        guard let value = Int32(expression.text) else { return nil }
        return Node(.constant(.int(value)))
      }
      switch expression.operation {
      case .apply:
        guard let symbol = expression.symbol, symbol.replacement == nil else { return nil }
        if expression.arguments.isEmpty, symbol.kind == .variable, symbol.index >= 0 {
          return Node(.variable(symbol.index))
        }
        if expression.arguments.isEmpty, symbol.definition == nil {
          return nil
        }
        if let definition = symbol.definition, definition.parameters.isEmpty,
          !definition.isRecursive, definition.builtin == nil, definition.module != "TLC"
        {
          return compile(definition.body)
        }
        if expression.arguments.count == 2,
          let left = compile(expression.arguments[0]),
          let right = compile(expression.arguments[1])
        {
          switch symbol.name {
          case "+": return Node(.add(left, right))
          case "-": return Node(.subtract(left, right))
          case "*": return Node(.multiply(left, right))
          case "\\div": return Node(.divide(left, right))
          case "%": return Node(.modulo(left, right))
          case "<": return Node(.less(left, right))
          case "\\leq": return Node(.lessEqual(left, right))
          case ">": return Node(.greater(left, right))
          case "\\geq": return Node(.greaterEqual(left, right))
          default: return nil
          }
        }
        return nil
      case .equal:
        guard expression.arguments.count == 2, let left = compile(expression.arguments[0]),
          let right = compile(expression.arguments[1])
        else { return nil }
        return Node(.equal(left, right))
      case .notEqual:
        guard expression.arguments.count == 2, let left = compile(expression.arguments[0]),
          let right = compile(expression.arguments[1])
        else { return nil }
        return Node(.notEqual(left, right))
      case .not:
        guard expression.arguments.count == 1, let child = compile(expression.arguments[0])
        else { return nil }
        return Node(.not(child))
      case .ifThenElse:
        guard expression.arguments.count == 3, let condition = compile(expression.arguments[0]),
          let whenTrue = compile(expression.arguments[1]),
          let whenFalse = compile(expression.arguments[2])
        else { return nil }
        return Node(.ifThenElse(condition, whenTrue, whenFalse))
      case .and, .conjunctionList, .or, .disjunctionList:
        guard !expression.arguments.isEmpty else { return nil }
        let isAnd = expression.operation == .and || expression.operation == .conjunctionList
        var nodes: [Node] = []
        for argument in expression.arguments {
          guard let compiled = compile(argument) else { return nil }
          nodes.append(compiled)
        }
        var result = nodes[0]
        for node in nodes.dropFirst() {
          result = Node(isAnd ? .and(result, node) : .or(result, node))
        }
        if nodes.count == 1 {
          return Node(isAnd ? .and(result, Node(.constant(.bool(true))))
            : .or(result, Node(.constant(.bool(false)))))
        }
        return result
      default:
        return nil
      }
    }

    func primedIndex(_ expression: Expression) -> Int? {
      let expression = unwrap(expression)
      guard expression.operation == .prime, let inner = expression.arguments.first else {
        return nil
      }
      let target = unwrap(inner)
      guard target.operation == .apply, target.arguments.isEmpty, let symbol = target.symbol,
        symbol.kind == .variable, symbol.index >= 0
      else { return nil }
      return symbol.index
    }

    func flattenConjunction(_ expression: Expression, _ body: (Expression) -> Bool) -> Bool {
      let expression = unwrap(expression)
      if expression.operation == .and || expression.operation == .conjunctionList {
        for argument in expression.arguments where !flattenConjunction(argument, body) {
          return false
        }
        return true
      }
      return body(expression)
    }

    func compileInitial(_ expression: Expression) -> Bool {
      flattenConjunction(expression) { conjunct in
        let conjunct = unwrap(conjunct)
        guard conjunct.operation == .equal, conjunct.arguments.count == 2 else { return false }
        let left = unwrap(conjunct.arguments[0])
        guard left.operation == .apply, left.arguments.isEmpty, let symbol = left.symbol,
          symbol.kind == .variable, symbol.index >= 0, !slots.contains(symbol.index),
          let value = compile(conjunct.arguments[1]),
          value.referencedVariables().isSubset(of: slots)
        else { return false }
        initializers.append((symbol.index, value))
        slots.insert(symbol.index)
        return true
      }
    }

    func compileAction(_ expression: Expression) -> Bool {
      let expression = unwrap(expression)
      if expression.operation == .or || expression.operation == .disjunctionList {
        for argument in expression.arguments where !compileAction(argument) { return false }
        return true
      }
      var branch = Branch()
      let ok = flattenConjunction(expression) { conjunct in
        let conjunct = unwrap(conjunct)
        if conjunct.operation == .equal, conjunct.arguments.count == 2,
          let slot = primedIndex(conjunct.arguments[0]),
          let value = compile(conjunct.arguments[1])
        {
          branch.assignments.append((slot, value))
          return true
        }
        guard let guardNode = compile(conjunct) else { return false }
        branch.guards.append(guardNode)
        return true
      }
      if !ok { return false }
      let assigned = Set(branch.assignments.map(\.slot))
      guard assigned.count == variables.count else { return false }
      branches.append(branch)
      return true
    }
  }

  static func run(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter
  ) -> Int? {
    guard specification.supportsTypedSearch, options.workers == 1, !options.isSimulation,
      options.depthFirstDepth == nil,
      options.loadTracePath == nil, options.coverage == nil, options.dumpPath == nil,
      options.traceExports.isEmpty, specification.temporals.isEmpty,
      specification.impliedTemporals.isEmpty, specification.impliedActions.isEmpty,
      specification.impliedInitials.isEmpty, specification.module.assumptions.isEmpty,
      options.postConditions.isEmpty, !specification.hasPostconditions,
      specification.possibleChecks.isEmpty,
      specification.constraints.isEmpty, specification.actionConstraints.isEmpty,
      specification.symmetry == nil, specification.view == nil, specification.alias == nil,
      specification.postconditions.isEmpty, specification.periodic == nil,
      specification.rlReward == nil, !options.checkTypes
    else { return nil }
    let variables = specification.module.variables
    guard !variables.isEmpty, variables.count <= 16 else { return nil }
    var byName: [String: Int] = [:]
    for variable in variables { byName[variable.name] = variable.index }
    let compiler = Compiler(variables: byName)
    guard let initial = specification.initial.first, specification.initial.count == 1,
      initial.context == nil, compiler.compileInitial(initial.expression),
      !specification.actions.isEmpty
    else { return nil }
    for action in specification.actions {
      guard action.context == nil, compiler.compileAction(action.expression) else { return nil }
    }
    guard !compiler.branches.isEmpty else { return nil }
    for invariant in specification.invariants {
      guard invariant.action.context == nil, let node = compiler.compile(invariant.action.expression)
      else { return nil }
      compiler.invariants.append(node)
    }
    guard compiler.slots.count == variables.count else { return nil }
    let width = variables.count

    do {
      if ProcessInfo.processInfo.environment["TLA_VERIFY_FAST"] == "1" {
        var typedOutput = ""
        let typedReporter = Reporter { typedOutput += $0 }
        typedReporter.isToolMode = reporter.isToolMode
        typedReporter.showsWarnings = reporter.showsWarnings
        typedReporter.suppressedCodes = reporter.suppressedCodes
        let (code, typedSummary) = try search(
          specification, options, typedReporter, compiler, width)
        var generalOutput = ""
        let generalReporter = Reporter { generalOutput += $0 }
        generalReporter.isToolMode = reporter.isToolMode
        generalReporter.showsWarnings = reporter.showsWarnings
        generalReporter.suppressedCodes = reporter.suppressedCodes
        let checker = Checker(specification, options, generalReporter)
        let generalCode = checker.run()
        let generalSummary = checker.verificationSummary
        func normalize(_ text: String) -> String {
          text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("Progress") }
            .map { line in
              String(line).replacingOccurrences(
                of: #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#, with: "(time)",
                options: .regularExpression)
            }
            .joined(separator: "\n")
        }
        var problems: [String] = []
        if code != generalCode {
          problems.append("exit code typed \(code) vs general \(generalCode)")
        }
        if typedSummary.generated != generalSummary.generated {
          problems.append(
            "generated typed \(typedSummary.generated) vs general \(generalSummary.generated)")
        }
        if typedSummary.distinct != generalSummary.distinct {
          problems.append(
            "distinct typed \(typedSummary.distinct) vs general \(generalSummary.distinct)")
        }
        if typedSummary.depth != generalSummary.depth {
          problems.append("depth typed \(typedSummary.depth) vs general \(generalSummary.depth)")
        }
        if typedSummary.fingerprints != generalSummary.fingerprints {
          let missing = typedSummary.fingerprints.subtracting(generalSummary.fingerprints).first
          let extra = generalSummary.fingerprints.subtracting(typedSummary.fingerprints).first
          problems.append(
            "state sets differ; first typed-only \(missing.map { String($0, radix: 16) } ?? "none"), general-only \(extra.map { String($0, radix: 16) } ?? "none")")
        }
        if normalize(typedOutput) != normalize(generalOutput) {
          problems.append("output differs:\ntyped:\n\(typedOutput)\ngeneral:\n\(generalOutput)")
        }
        if !problems.isEmpty {
          fatalError("TLA_VERIFY_FAST typed mismatch: " + problems.joined(separator: "; "))
        }
        reporter.append(generalOutput)
        if let outcome = options.outcome, code == 0 {
          outcome.generatedStates = generalSummary.generated
          outcome.distinctStates = generalSummary.distinct
          outcome.queuedStates = 0
          outcome.depth = generalSummary.depth
          outcome.status = .success
        }
        return code
      }
      let (code, _) = try search(specification, options, reporter, compiler, width)
      return code
    } catch {
      return nil
    }
  }

  private static func search(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter,
    _ compiler: Compiler, _ width: Int
  ) throws -> (Int, Summary) {
    reporter.report(Code.computingInit)
    var initialWords = [Int64](repeating: 0, count: width)
    try initialWords.withUnsafeMutableBufferPointer { pointer in
      for (slot, node) in compiler.initializers {
        pointer[slot] = Int64(try node.integer(pointer.baseAddress!))
      }
    }
    let initialFingerprint = try fingerprint(initialWords, specification, options)

    var arena = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width) * 64)
    var capacity = 64
    var count = 0
    var seen: [UInt64: Int] = [:]
    var queue: [Int] = []
    var head = 0
    var generated = 0
    var levels: [Int] = []
    var outDegreeCounts: [Int: Int] = [:]

    func store(_ words: [Int64]) -> Int {
      if count == capacity {
        let newCapacity = capacity * 2
        let next = UnsafeMutablePointer<Int64>.allocate(capacity: max(1, width) * newCapacity)
        next.initialize(from: arena, count: width * count)
        arena.deallocate()
        arena = next
        capacity = newCapacity
      }
      let base = arena.advanced(by: count * width)
      for index in 0..<width { base[index] = words[index] }
      let id = count
      count += 1
      return id
    }

    initialWords.withUnsafeBufferPointer { store(Array($0)) }
    seen[initialFingerprint] = 0
    queue.append(0)
    levels.append(1)
    generated = 1
    let initialDistinct = 1
    let plural = initialDistinct == 1 ? "" : "s"
    if generated == initialDistinct {
      reporter.report(Code.initGenerated1, .none, [String(generated), plural])
    } else {
      reporter.report(
        Code.initGenerated2, .none, [String(generated), plural, String(initialDistinct)])
    }

    var branchAssignments = [Int64?](repeating: nil, count: width)
    var successorWords = [Int64](repeating: 0, count: width)
    do {
      while head < queue.count {
        let id = queue[head]
        head += 1
        var state = arena.advanced(by: id * width)
        var produced = 0
        var newlySeen = 0
        for branch in compiler.branches {
          state = arena.advanced(by: id * width)
          var passes = true
          for guardNode in branch.guards {
            if try !guardNode.boolean(state) {
              passes = false
              break
            }
          }
          if !passes { continue }
          for index in 0..<width { branchAssignments[index] = nil }
          var consistent = true
          for assignment in branch.assignments {
            let value = Int64(try assignment.value.integer(state))
            if let existing = branchAssignments[assignment.slot] {
              if existing != value {
                consistent = false
                break
              }
            } else {
              branchAssignments[assignment.slot] = value
            }
          }
          if !consistent { continue }
          guard branchAssignments.allSatisfy({ $0 != nil }) else { throw Unsupported() }
          for index in 0..<width { successorWords[index] = branchAssignments[index]! }
          state = arena.advanced(by: id * width)
          generated += 1
          produced += 1
          let value = try fingerprint(successorWords, specification, options)
          if seen[value] == nil {
            let newID = store(successorWords)
            seen[value] = newID
            queue.append(newID)
            levels.append(levels[id] + 1)
            newlySeen += 1
            state = arena.advanced(by: id * width)
          }
        }
        if produced == 0, options.checksDeadlock { throw Unsupported() }
        outDegreeCounts[newlySeen, default: 0] += 1
        state = arena.advanced(by: id * width)
        for invariant in compiler.invariants {
          if try !invariant.boolean(state) { throw Unsupported() }
        }
      }
    }
    let distinct = seen.count
    let depth = levels.max() ?? 1
    reporter.report(
      Code.success, .none,
      Reporter.successParameters(
        distinct: distinct, generated: generated, fingerprints: Array(seen.keys)))
    reporter.report(
      Code.stats, .none, [String(generated), String(distinct), "0"])
    reporter.report(Code.searchDepth, .none, [String(depth)])
    if let minimum = outDegreeCounts.keys.min(), let maximum = outDegreeCounts.keys.max() {
      let totalCount = outDegreeCounts.values.reduce(0, +)
      let total = outDegreeCounts.reduce(0) { $0 + $1.key * $1.value }
      var cumulative = 0
      let percentile = outDegreeCounts.keys.sorted().first { degree in
        cumulative += outDegreeCounts[degree, default: 0]
        return cumulative > totalCount * 95 / 100
      } ?? maximum
      reporter.report(Code.stateGraphOutdegree, .none, [
        String(minimum), String((total + totalCount / 2) / totalCount), String(percentile),
        String(maximum),
      ])
    }
    if let outcome = options.outcome {
      outcome.generatedStates = generated
      outcome.distinctStates = distinct
      outcome.queuedStates = 0
      outcome.depth = depth
      outcome.status = .success
    }
    arena.deallocate()
    return (0, Summary(
      generated: generated, distinct: distinct, depth: depth, fingerprints: Set(seen.keys)))
  }

  private static func fingerprint(
    _ words: [Int64], _ specification: Specification, _ options: CheckOptions
  ) throws -> UInt64 {
    var fingerprint = try FP64(polynomialIndex: options.fingerprintPolynomial)
    fingerprint.reset()
    let variables = specification.module.variables.sorted { $0.index < $1.index }
    for variable in variables {
      let value = words[variable.index]
      guard value >= Int64(Int32.min), value <= Int64(Int32.max) else { throw Unsupported() }
      fingerprint.addTypedInt(Int32(value))
    }
    return fingerprint.fingerprint
  }
}
