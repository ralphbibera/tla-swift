import Foundation

/// A small typed execution tier for specifications whose state variables are plain scalars.
/// Anything outside the supported fragment declines, leaving the general checker to run.
final class TypedTier {
  struct Unsupported: Error {}

  struct Summary {
    let generated: Int
    let distinct: Int
    let depth: Int
    let fingerprints: Set<UInt64>
  }

  indirect enum Shape: Equatable {
    case int
    case bool
    case string
    case model

    var words: Int { 1 }

    func matches(_ other: Shape) -> Bool { self == other }
  }

  final class InferredType {
    enum Kind {
      case unknown
      case int
      case bool
      case string
      case model
    }

    var kind: Kind

    init(_ kind: Kind = .unknown) { self.kind = kind }
  }

  final class Node {
    enum Kind {
      case constant(Int64)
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
    let shape: Shape

    init(_ kind: Kind, _ shape: Shape) {
      self.kind = kind
      self.shape = shape
    }

    func evaluate(_ state: UnsafePointer<Int64>) throws -> Int64 {
      switch kind {
      case .constant(let value): return value
      case .variable(let offset):
        let word = state[offset]
        switch shape {
        case .bool:
          guard word == 0 || word == 1 else { throw Unsupported() }
          return word
        case .int:
          guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
          return word
        case .string, .model:
          guard word >= 0 else { throw Unsupported() }
          return word
        }
      case .add(let left, let right):
        let (a, b) = (try left.integer(state), try right.integer(state))
        guard let result = Int32(exactly: Int64(a) + Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .subtract(let left, let right):
        let (a, b) = (try left.integer(state), try right.integer(state))
        guard let result = Int32(exactly: Int64(a) - Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .multiply(let left, let right):
        let (a, b) = (try left.integer(state), try right.integer(state))
        guard let result = Int32(exactly: Int64(a) * Int64(b)) else { throw Unsupported() }
        return Int64(result)
      case .divide(let left, let right):
        let (a, b) = (try left.integer(state), try right.integer(state))
        guard b != 0 else { throw Unsupported() }
        var quotient = a / b
        if (a < 0) != (b < 0) && quotient * b != a { quotient -= 1 }
        return Int64(quotient)
      case .modulo(let left, let right):
        let (a, b) = (try left.integer(state), try right.integer(state))
        guard b > 0 else { throw Unsupported() }
        let remainder = a % b
        return Int64(remainder < 0 ? remainder + b : remainder)
      case .less(let left, let right):
        return try left.integer(state) < right.integer(state) ? 1 : 0
      case .lessEqual(let left, let right):
        return try left.integer(state) <= right.integer(state) ? 1 : 0
      case .greater(let left, let right):
        return try left.integer(state) > right.integer(state) ? 1 : 0
      case .greaterEqual(let left, let right):
        return try left.integer(state) >= right.integer(state) ? 1 : 0
      case .equal(let left, let right):
        return try left.evaluate(state) == right.evaluate(state) ? 1 : 0
      case .notEqual(let left, let right):
        return try left.evaluate(state) != right.evaluate(state) ? 1 : 0
      case .and(let left, let right):
        guard try left.boolean(state) else { return 0 }
        return try right.boolean(state) ? 1 : 0
      case .or(let left, let right):
        if try left.boolean(state) { return 1 }
        return try right.boolean(state) ? 1 : 0
      case .not(let child):
        return try child.boolean(state) ? 0 : 1
      case .ifThenElse(let condition, let whenTrue, let whenFalse):
        return try condition.boolean(state) ? whenTrue.evaluate(state) : whenFalse.evaluate(state)
      }
    }

    func integer(_ state: UnsafePointer<Int64>) throws -> Int32 {
      guard shape == .int else { throw Unsupported() }
      let word = try evaluate(state)
      guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
      return Int32(word)
    }

    func boolean(_ state: UnsafePointer<Int64>) throws -> Bool {
      guard shape == .bool else { throw Unsupported() }
      let word = try evaluate(state)
      guard word == 0 || word == 1 else { throw Unsupported() }
      return word == 1
    }
  }

  struct Branch {
    var guards: [Node] = []
    var assignments: [(slot: Int, value: Node)] = []
  }

  final class Compiler {
    let variables: [String: Int]
    let variableCount: Int
    var atoms = TypedAtoms()
    var expressionTypes: [ObjectIdentifier: InferredType] = [:]
    var variableTypes: [InferredType]
    var layouts: [Shape]
    var offsets: [Int]
    var slots = Set<Int>()
    var initialExpressions: [(slot: Int, expression: Expression)] = []
    var expressionBranches: [(assignments: [(slot: Int, expression: Expression)], guards: [Expression])] = []
    var invariantExpressions: [Expression] = []
    var initializers: [(slot: Int, value: Node)] = []
    var branches: [Branch] = []
    var invariants: [Node] = []
    var visiting: Set<ObjectIdentifier> = []

    init(variables: [String: Int], variableCount: Int) {
      self.variables = variables
      self.variableCount = variableCount
      variableTypes = (0..<variableCount).map { _ in InferredType() }
      layouts = [Shape](repeating: .int, count: variableCount)
      offsets = Array(0..<variableCount)
    }

    func collectAtoms(_ specification: Specification) {
      var visitedSymbols = Set<ObjectIdentifier>()
      func visit(_ raw: Expression) {
        let expression = unwrap(raw)
        if let symbol = expression.symbol {
          if case .value(let value)? = symbol.replacement {
            atoms.collect(value)
          }
          if let definition = symbol.definition, definition.builtin == nil,
            visitedSymbols.insert(ObjectIdentifier(definition)).inserted
          {
            visit(definition.body)
          }
        }
        if expression.operation == .string {
          atoms.addString(expression.text)
        }
        for argument in expression.arguments { visit(argument) }
        for bound in expression.bounds {
          if let domain = bound.domain { visit(domain) }
        }
        for update in expression.updates {
          for step in update.path { visit(step) }
          visit(update.value)
        }
        if let other = expression.other { visit(other) }
      }
      for initial in specification.initial { visit(initial.expression) }
      for action in specification.actions { visit(action.expression) }
      for invariant in specification.invariants { visit(invariant.action.expression) }
    }

    func unwrap(_ expression: Expression) -> Expression {
      var current = expression
      while current.operation == .label, let first = current.arguments.first {
        current = first
      }
      return current
    }

    func resolve(_ type: InferredType) throws -> Shape {
      switch type.kind {
      case .unknown: throw Unsupported()
      case .int: return .int
      case .bool: return .bool
      case .string: return .string
      case .model: return .model
      }
    }

    func inferConstantValue(_ value: Value) throws -> InferredType {
      switch value {
      case .bool: return InferredType(.bool)
      case .integer: return InferredType(.int)
      case .string: return InferredType(.string)
      case .model: return InferredType(.model)
      default: throw Unsupported()
      }
    }

    func encodeConstant(_ value: Value, _ shape: Shape) throws -> Int64 {
      switch (value, shape) {
      case (.bool(let isTrue), .bool): return isTrue ? 1 : 0
      case (.integer(let number), .int): return Int64(number)
      case (.string(let string), .string):
        guard let index = atoms.stringIndex[string.text] else { throw Unsupported() }
        return Int64(index)
      case (.model(let model), .model):
        guard let index = atoms.modelIndex[model.name.text] else { throw Unsupported() }
        return Int64(index)
      default: throw Unsupported()
      }
    }

    func unify(_ left: InferredType, _ right: InferredType) throws {
      if left === right { return }
      switch (left.kind, right.kind) {
      case (.unknown, _): left.kind = right.kind
      case (_, .unknown): right.kind = left.kind
      case (.int, .int): break
      case (.bool, .bool): break
      case (.string, .string): break
      case (.model, .model): break
      default: throw Unsupported()
      }
    }

    func shape(of expression: Expression) throws -> Shape {
      let expression = unwrap(expression)
      guard let type = expressionTypes[ObjectIdentifier(expression)] else {
        throw Unsupported()
      }
      return try resolve(type)
    }

    func infer(_ raw: Expression, allowedVariables: Set<Int>? = nil) throws -> InferredType {
      let expression = unwrap(raw)
      if let existing = expressionTypes[ObjectIdentifier(expression)] {
        return existing
      }
      let type: InferredType
      switch expression.operation {
      case .numeral:
        guard Int32(expression.text) != nil else { throw Unsupported() }
        type = InferredType(.int)
      case .string:
        type = InferredType(.string)
      case .apply:
        guard let symbol = expression.symbol else { throw Unsupported() }
        if expression.arguments.isEmpty, case .value(let value)? = symbol.replacement {
          type = try inferConstantValue(value)
          break
        }
        guard symbol.replacement == nil else { throw Unsupported() }
        if expression.arguments.isEmpty, symbol.name == "TRUE" || symbol.name == "FALSE" {
          type = InferredType(.bool)
          break
        }
        if expression.arguments.isEmpty, symbol.kind == .variable, symbol.index >= 0 {
          if let allowedVariables, !allowedVariables.contains(symbol.index) {
            throw Unsupported()
          }
          type = variableTypes[symbol.index]
          break
        }
        if expression.arguments.isEmpty, symbol.definition == nil {
          throw Unsupported()
        }
        if let definition = symbol.definition, definition.parameters.isEmpty,
          !definition.isRecursive, definition.builtin == nil, definition.module != "TLC"
        {
          let key = ObjectIdentifier(definition)
          if visiting.contains(key) { throw Unsupported() }
          visiting.insert(key)
          defer { visiting.remove(key) }
          type = try infer(definition.body, allowedVariables: allowedVariables)
          break
        }
        if expression.arguments.count == 2 {
          let left = try infer(expression.arguments[0], allowedVariables: allowedVariables)
          let right = try infer(expression.arguments[1], allowedVariables: allowedVariables)
          switch symbol.name {
          case "+", "-", "*", "\\div", "%":
            let int = InferredType(.int)
            try unify(left, int)
            try unify(right, int)
            type = InferredType(.int)
          case "<", "\\leq", ">", "\\geq":
            let int = InferredType(.int)
            try unify(left, int)
            try unify(right, int)
            type = InferredType(.bool)
          default:
            throw Unsupported()
          }
          break
        }
        throw Unsupported()
      case .equal, .notEqual:
        guard expression.arguments.count == 2 else { throw Unsupported() }
        let left = try infer(expression.arguments[0], allowedVariables: allowedVariables)
        let right = try infer(expression.arguments[1], allowedVariables: allowedVariables)
        try unify(left, right)
        type = InferredType(.bool)
      case .not:
        guard expression.arguments.count == 1 else { throw Unsupported() }
        let child = try infer(expression.arguments[0], allowedVariables: allowedVariables)
        try unify(child, InferredType(.bool))
        type = InferredType(.bool)
      case .ifThenElse:
        guard expression.arguments.count == 3 else { throw Unsupported() }
        let condition = try infer(expression.arguments[0], allowedVariables: allowedVariables)
        try unify(condition, InferredType(.bool))
        let whenTrue = try infer(expression.arguments[1], allowedVariables: allowedVariables)
        let whenFalse = try infer(expression.arguments[2], allowedVariables: allowedVariables)
        try unify(whenTrue, whenFalse)
        type = whenTrue
      case .and, .conjunctionList, .or, .disjunctionList:
        guard !expression.arguments.isEmpty else { throw Unsupported() }
        let boolean = InferredType(.bool)
        for argument in expression.arguments {
          try unify(try infer(argument, allowedVariables: allowedVariables), boolean)
        }
        type = InferredType(.bool)
      default:
        throw Unsupported()
      }
      expressionTypes[ObjectIdentifier(expression)] = type
      return type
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

    func inferInitial(_ expression: Expression) -> Bool {
      var initialized = Set<Int>()
      let ok = flattenConjunction(expression) { conjunct in
        let conjunct = unwrap(conjunct)
        guard conjunct.operation == .equal, conjunct.arguments.count == 2 else { return false }
        let left = unwrap(conjunct.arguments[0])
        guard left.operation == .apply, left.arguments.isEmpty, let symbol = left.symbol,
          symbol.kind == .variable, symbol.index >= 0, !initialized.contains(symbol.index)
        else { return false }
        guard let valueType = try? infer(conjunct.arguments[1], allowedVariables: initialized),
          (try? unify(variableTypes[symbol.index], valueType)) != nil
        else { return false }
        initialExpressions.append((symbol.index, conjunct.arguments[1]))
        initialized.insert(symbol.index)
        return true
      }
      return ok && initialized.count == variableCount
    }

    func inferAction(_ expression: Expression) -> Bool {
      let expression = unwrap(expression)
      if expression.operation == .or || expression.operation == .disjunctionList {
        for argument in expression.arguments where !inferAction(argument) { return false }
        return true
      }
      var assignments: [(slot: Int, expression: Expression)] = []
      var guards: [Expression] = []
      let ok = flattenConjunction(expression) { conjunct in
        let conjunct = unwrap(conjunct)
        if conjunct.operation == .equal, conjunct.arguments.count == 2,
          let slot = primedIndex(conjunct.arguments[0])
        {
          guard let valueType = try? infer(conjunct.arguments[1]),
            (try? unify(variableTypes[slot], valueType)) != nil
          else { return false }
          assignments.append((slot, conjunct.arguments[1]))
          return true
        }
        guard let guardType = try? infer(conjunct),
          (try? unify(guardType, InferredType(.bool))) != nil
        else { return false }
        guards.append(conjunct)
        return true
      }
      guard ok else { return false }
      let assigned = Set(assignments.map(\.slot))
      guard assigned.count == variableCount else { return false }
      expressionBranches.append((assignments, guards))
      return true
    }

    func compileProgram() -> Bool {
      for index in 0..<variableCount {
        guard let layout = try? resolve(variableTypes[index]) else { return false }
        layouts[index] = layout
      }
      for (slot, expression) in initialExpressions {
        guard let node = try? compileExpression(expression),
          node.shape.matches(layouts[slot])
        else { return false }
        initializers.append((slot, node))
        slots.insert(slot)
      }
      guard slots.count == variableCount else { return false }
      for (assignments, guards) in expressionBranches {
        var branch = Branch()
        for guardExpression in guards {
          guard let node = try? compileExpression(guardExpression), node.shape == .bool else {
            return false
          }
          branch.guards.append(node)
        }
        for (slot, value) in assignments {
          guard let node = try? compileExpression(value), node.shape.matches(layouts[slot])
          else { return false }
          branch.assignments.append((slot, node))
        }
        branches.append(branch)
      }
      for expression in invariantExpressions {
        guard let node = try? compileExpression(expression), node.shape == .bool else {
          return false
        }
        invariants.append(node)
      }
      return true
    }

    func compileExpression(_ expression: Expression) throws -> Node {
      let expression = unwrap(expression)
      let shape = try shape(of: expression)
      if expression.operation == .numeral {
        guard let value = Int32(expression.text) else { throw Unsupported() }
        return Node(.constant(Int64(value)), .int)
      }
      switch expression.operation {
      case .string:
        guard shape == .string, let index = atoms.stringIndex[expression.text] else {
          throw Unsupported()
        }
        return Node(.constant(Int64(index)), .string)
      case .apply:
        guard let symbol = expression.symbol else { throw Unsupported() }
        if expression.arguments.isEmpty, case .value(let value)? = symbol.replacement {
          return Node(.constant(try encodeConstant(value, shape)), shape)
        }
        guard symbol.replacement == nil else { throw Unsupported() }
        if expression.arguments.isEmpty, symbol.name == "TRUE" {
          return Node(.constant(1), .bool)
        }
        if expression.arguments.isEmpty, symbol.name == "FALSE" {
          return Node(.constant(0), .bool)
        }
        if expression.arguments.isEmpty, symbol.kind == .variable, symbol.index >= 0 {
          return Node(.variable(offsets[symbol.index]), shape)
        }
        if let definition = symbol.definition, definition.parameters.isEmpty,
          !definition.isRecursive, definition.builtin == nil, definition.module != "TLC"
        {
          let key = ObjectIdentifier(definition)
          if visiting.contains(key) { throw Unsupported() }
          visiting.insert(key)
          defer { visiting.remove(key) }
          return try compileExpression(definition.body)
        }
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0]),
          let right = try? compileExpression(expression.arguments[1])
        else { throw Unsupported() }
        switch symbol.name {
        case "+":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.add(left, right), .int)
        case "-":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.subtract(left, right), .int)
        case "*":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.multiply(left, right), .int)
        case "\\div":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.divide(left, right), .int)
        case "%":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.modulo(left, right), .int)
        case "<":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.less(left, right), .bool)
        case "\\leq":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.lessEqual(left, right), .bool)
        case ">":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.greater(left, right), .bool)
        case "\\geq":
          guard left.shape == .int, right.shape == .int else { throw Unsupported() }
          return Node(.greaterEqual(left, right), .bool)
        default:
          throw Unsupported()
        }
      case .equal:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0]),
          let right = try? compileExpression(expression.arguments[1]),
          left.shape.matches(right.shape)
        else { throw Unsupported() }
        return Node(.equal(left, right), .bool)
      case .notEqual:
        guard expression.arguments.count == 2,
          let left = try? compileExpression(expression.arguments[0]),
          let right = try? compileExpression(expression.arguments[1]),
          left.shape.matches(right.shape)
        else { throw Unsupported() }
        return Node(.notEqual(left, right), .bool)
      case .not:
        guard expression.arguments.count == 1,
          let child = try? compileExpression(expression.arguments[0]), child.shape == .bool
        else { throw Unsupported() }
        return Node(.not(child), .bool)
      case .ifThenElse:
        guard expression.arguments.count == 3,
          let condition = try? compileExpression(expression.arguments[0]),
          let whenTrue = try? compileExpression(expression.arguments[1]),
          let whenFalse = try? compileExpression(expression.arguments[2]),
          condition.shape == .bool, whenTrue.shape.matches(whenFalse.shape)
        else { throw Unsupported() }
        return Node(.ifThenElse(condition, whenTrue, whenFalse), whenTrue.shape)
      case .and, .conjunctionList, .or, .disjunctionList:
        guard !expression.arguments.isEmpty else { throw Unsupported() }
        let isAnd = expression.operation == .and || expression.operation == .conjunctionList
        var nodes: [Node] = []
        for argument in expression.arguments {
          guard let compiled = try? compileExpression(argument), compiled.shape == .bool else {
            throw Unsupported()
          }
          nodes.append(compiled)
        }
        var result = nodes[0]
        for node in nodes.dropFirst() {
          result = Node(isAnd ? .and(result, node) : .or(result, node), .bool)
        }
        if nodes.count == 1 {
          return Node(
            isAnd ? .and(result, Node(.constant(1), .bool))
              : .or(result, Node(.constant(0), .bool)), .bool)
        }
        return result
      default:
        throw Unsupported()
      }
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
    let compiler = Compiler(variables: byName, variableCount: variables.count)
    guard let initial = specification.initial.first, specification.initial.count == 1,
      initial.context == nil
    else { return nil }
    compiler.collectAtoms(specification)
    guard (try? compiler.atoms.finalize()) != nil,
      compiler.inferInitial(initial.expression)
    else { return nil }
    for action in specification.actions {
      guard action.context == nil, compiler.inferAction(action.expression) else { return nil }
    }
    guard !compiler.expressionBranches.isEmpty else { return nil }
    for invariant in specification.invariants {
      guard invariant.action.context == nil,
        let node = try? compiler.infer(invariant.action.expression),
        (try? compiler.unify(node, InferredType(.bool))) != nil
      else { return nil }
      compiler.invariantExpressions.append(invariant.action.expression)
    }
    guard compiler.compileProgram(), !compiler.branches.isEmpty,
      compiler.slots.count == variables.count
    else { return nil }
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
        let word = try node.evaluate(pointer.baseAddress!)
        pointer[compiler.offsets[slot]] = word
      }
    }
    let initialFingerprint = try fingerprint(initialWords, specification, options, compiler)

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
            let value = try assignment.value.evaluate(state)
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
          let value = try fingerprint(successorWords, specification, options, compiler)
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
    _ words: [Int64], _ specification: Specification, _ options: CheckOptions,
    _ compiler: Compiler
  ) throws -> UInt64 {
    var fingerprint = try TypedFingerprint(polynomialIndex: options.fingerprintPolynomial)
    fingerprint.reset()
    let variables = specification.module.variables.sorted { $0.index < $1.index }
    for variable in variables {
      let word = words[compiler.offsets[variable.index]]
      switch compiler.layouts[variable.index] {
      case .int:
        guard word >= Int64(Int32.min), word <= Int64(Int32.max) else { throw Unsupported() }
        fingerprint.extend(byte: 1)
        fingerprint.extend(int: Int32(word))
      case .bool:
        guard word == 0 || word == 1 else { throw Unsupported() }
        fingerprint.extendBool(word == 1)
      case .string:
        guard word >= 0, Int(word) < compiler.atoms.strings.count else {
          throw Unsupported()
        }
        fingerprint.extendName(compiler.atoms.strings[Int(word)])
      case .model:
        guard word >= 0, Int(word) < compiler.atoms.models.count else {
          throw Unsupported()
        }
        fingerprint.extendModel(token: compiler.atoms.modelTokens[Int(word)])
      }
    }
    return fingerprint.fingerprint
  }
}
