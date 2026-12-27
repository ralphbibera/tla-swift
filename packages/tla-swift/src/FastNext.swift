import Foundation

struct FastNextFallback: Error {}

final class FastNextProgram {
  enum Item {
    case check(FastNode)
    case assign(Int, FastNode)
    case assignIn(Int, FastNode)
    case bindSlots([Int], [FastNode])
    case exists([FastBound], [[Item]])
  }

  let branches: [[Item]]
  let slotCount: Int

  init(branches: [[Item]], slotCount: Int) {
    self.branches = branches
    self.slotCount = slotCount
  }
}

enum FastNextCompilation {
  case unchecked, unsupported, program(FastNextProgram)
}

final class NextRunner {
  private let frame = FastFrame()
  private var emitted: [State] = []

  func run(_ program: FastNextProgram, _ current: State, _ count: Int) throws -> [State] {
    if frame.slots.count < program.slotCount {
      frame.slots = Array(repeating: .bool(false), count: program.slotCount)
    }
    frame.next = nil
    frame.control = .keepsLazy
    for branch in program.branches {
      let solution = State(count: count)
      frame.state = current
      frame.next = solution
      _ = try solve(branch, 0, solution)
    }
    return emitted
  }

  private func solve(_ branch: [FastNextProgram.Item], _ index: Int, _ solution: State) throws
    -> Bool
  {
    guard index < branch.count else {
      emitted.append(solution.copy())
      return true
    }
    switch branch[index] {
    case .check(let node):
      let value = try node.evaluate(frame)
      guard case .bool(let isTrue) = value else { throw FastNextFallback() }
      guard isTrue else { return true }
      return try solve(branch, index + 1, solution)
    case .assign(let slot, let node):
      let value = try node.evaluate(frame)
      if let existing = solution.values[slot] {
        guard try existing.isEqual(to: value) else { return true }
        return try solve(branch, index + 1, solution)
      }
      solution.assignValue(value, at: slot)
      defer { solution.assignValue(nil, at: slot) }
      return try solve(branch, index + 1, solution)
    case .assignIn(let slot, let node):
      let domain = try node.evaluate(frame)
      guard domain.isEnumerable else { throw FastNextFallback() }
      if let existing = solution.values[slot] {
        guard try domain.contains(existing) else { return true }
        return try solve(branch, index + 1, solution)
      }
      var keepGoing = true
      try domain.forEachElement { element in
        if let existing = solution.values[slot] {
          if try existing.isEqual(to: element) {
            keepGoing = try solve(branch, index + 1, solution)
          }
          return keepGoing
        }
        solution.assignValue(element, at: slot)
        defer { solution.assignValue(nil, at: slot) }
        keepGoing = try solve(branch, index + 1, solution)
        return keepGoing
      }
      return keepGoing
    case .bindSlots(let slots, let arguments):
      for (slot, argument) in zip(slots, arguments) {
        frame.slots[slot] = try argument.evaluate(frame)
      }
      return try solve(branch, index + 1, solution)
    case .exists(let bounds, let bodyBranches):
      let rest = Array(branch[(index + 1)...])
      return try enumerateBounds(bounds, frame) {
        for body in bodyBranches {
          if try !solve(body + rest, 0, solution) { return false }
        }
        return true
      }
    }
  }
}

final class FastNextCompiler {
  private var budget = 1024
  private var active: Set<ObjectIdentifier> = []
  private let expressions = FastCompiler()
  private var failure: String?

  static func compile(_ expression: Expression) -> FastNextProgram? {
    let compiler = FastNextCompiler()
    guard let branches = compiler.compileBranches(expression) else {
      FastDiagnostics.record(
        "next-compile \(compiler.failure ?? compiler.expressions.failure ?? "unknown")")
      return nil
    }
    return FastNextProgram(branches: branches, slotCount: compiler.expressions.totalSlots)
  }

  private static let excludedNames: Set<String> = [
    "Trace", "AssertError", "TLCCache", "TLCEvalDefinition", "TLCDefer", "TLCEval", "TLCGet",
    "TLCSet", "Print", "PrintT", "RandomElement", "RandomSubset", "JavaTime",
  ]

  private static func containsPrime(_ expression: Expression) -> Bool {
    if expression.operation == .prime { return true }
    if expression.arguments.contains(where: containsPrime) { return true }
    if expression.bounds.contains(where: { $0.domain.map(containsPrime) ?? false }) { return true }
    if let other = expression.other, containsPrime(other) { return true }
    return expression.updates.contains {
      $0.path.contains(where: containsPrime) || containsPrime($0.value)
    }
  }

  private func compileBranches(_ expression: Expression) -> [[FastNextProgram.Item]]? {
    if let branches = compileBranchesImpl(expression) { return branches }
    if failure == nil { failure = "\(expression.operation) at \(expression.location)" }
    return nil
  }

  private func compileBranchesImpl(_ expression: Expression) -> [[FastNextProgram.Item]]? {
    budget -= 1
    guard budget >= 0 else { return nil }
    if expression.operation == .label {
      guard let inner = expression.arguments.first else { return nil }
      return compileBranches(inner)
    }
    if expression.operation == .apply, let symbol = expression.symbol,
      symbol.replacement == nil, let definition = symbol.definition, definition.builtin == nil,
      !definition.isRecursive, !Self.containsPrime(definition.body),
      definition.module != "TLCExt", definition.module != "TLC",
      !Self.excludedNames.contains(symbol.name),
      definition.parameters.count == expression.arguments.count,
      definition.parameters.allSatisfy({ $0.arity == 0 })
    {
      let key = ObjectIdentifier(definition)
      guard !active.contains(key) else { return nil }
      active.insert(key)
      defer { active.remove(key) }
      if definition.parameters.isEmpty { return compileBranches(definition.body) }
      var arguments: [FastNode] = []
      for argument in expression.arguments {
        guard let compiled = expressions.compileNode(argument) else { return nil }
        arguments.append(compiled)
      }
      var slots: [Int] = []
      var saved: [(Symbol, Int?)] = []
      for parameter in definition.parameters {
        let slot = expressions.allocateSlot()
        saved.append((parameter, expressions.saveBinding(parameter, slot)))
        slots.append(slot)
      }
      defer {
        for (symbol, previous) in saved { expressions.restoreBinding(symbol, previous) }
      }
      guard let bodyBranches = compileBranches(definition.body) else { return nil }
      return bodyBranches.map { [.bindSlots(slots, arguments)] + $0 }
    }
    switch expression.operation {
    case .and, .conjunctionList:
      guard !expression.arguments.isEmpty else { return nil }
      var result: [[FastNextProgram.Item]] = [[]]
      for argument in expression.arguments {
        guard let next = compileBranches(argument) else { return nil }
        var combined: [[FastNextProgram.Item]] = []
        for prefix in result {
          for suffix in next {
            combined.append(prefix + suffix)
            if combined.count > 64 { return nil }
          }
        }
        result = combined
      }
      return result
    case .or, .disjunctionList:
      var result: [[FastNextProgram.Item]] = []
      for argument in expression.arguments {
        guard let branches = compileBranches(argument) else { return nil }
        result.append(contentsOf: branches)
        if result.count > 64 { return nil }
      }
      return result
    case .boundedExists:
      guard expression.arguments.count == 1, let bounds = expressions.compileBounds(expression),
        !bounds.isEmpty, let bodyBranches = compileBranches(expression.arguments[0])
      else { return nil }
      return [[.exists(bounds, bodyBranches)]]
    case .equal:
      guard expression.arguments.count == 2 else { return nil }
      if let variable = primedVariable(expression.arguments[0]),
        let program = expressions.compileNode(expression.arguments[1])
      {
        return [[.assign(variable.index, program)]]
      }
    case .isIn:
      guard expression.arguments.count == 2 else { return nil }
      if let variable = primedVariable(expression.arguments[0]),
        let program = expressions.compileNode(expression.arguments[1])
      {
        return [[.assignIn(variable.index, program)]]
      }
    default:
      break
    }
    guard let program = expressions.compileNode(expression) else { return nil }
    return [[.check(program)]]
  }

  private func primedVariable(_ expression: Expression) -> Symbol? {
    var current = expression
    while current.operation == .label {
      guard let inner = current.arguments.first else { return nil }
      current = inner
    }
    guard current.operation == .prime, current.arguments.count == 1 else { return nil }
    current = current.arguments[0]
    while current.operation == .label {
      guard let inner = current.arguments.first else { return nil }
      current = inner
    }
    guard current.operation == .apply, current.arguments.isEmpty, let symbol = current.symbol,
      symbol.kind == .variable, symbol.arity == 0, symbol.index >= 0, symbol.replacement == nil
    else { return nil }
    return symbol
  }
}
