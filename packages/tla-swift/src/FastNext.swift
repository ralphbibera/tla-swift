import Foundation

struct FastNextFallback: Error {}

final class FastNextProgram {
  enum Item {
    case check(FastProgram)
    case assign(Int, FastProgram)
    case assignIn(Int, FastProgram)
  }

  let branches: [[Item]]

  init(branches: [[Item]]) { self.branches = branches }
}

enum FastNextCompilation {
  case unchecked, unsupported, program(FastNextProgram)
}

final class NextRunner {
  private let frame = FastFrame()
  private var emitted: [State] = []

  func run(_ program: FastNextProgram, _ current: State, _ count: Int) throws -> [State] {
    frame.next = nil
    frame.control = .keepsLazy
    for branch in program.branches {
      let solution = State(count: count)
      frame.state = current
      frame.next = solution
      if try !solve(branch, 0, solution) { throw FastNextFallback() }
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
    case .check(let program):
      let value = try program.evaluate(frame)
      guard case .bool(let isTrue) = value else { throw FastNextFallback() }
      guard isTrue else { return true }
      return try solve(branch, index + 1, solution)
    case .assign(let slot, let program):
      let value = try program.evaluate(frame)
      if let existing = solution.values[slot] {
        guard try existing.isEqual(to: value) else { return true }
        return try solve(branch, index + 1, solution)
      }
      solution.assignValue(value, at: slot)
      defer { solution.assignValue(nil, at: slot) }
      return try solve(branch, index + 1, solution)
    case .assignIn(let slot, let program):
      let domain = try program.evaluate(frame)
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
    }
  }

}

final class FastNextCompiler {
  private var budget = 512
  private var active: Set<ObjectIdentifier> = []

  static func compile(_ expression: Expression) -> FastNextProgram? {
    let compiler = FastNextCompiler()
    guard let branches = compiler.compileBranches(expression) else { return nil }
    return FastNextProgram(branches: branches)
  }

  private func unwrap(_ expression: Expression) -> Expression? {
    var current = expression
    while current.operation == .label {
      guard let inner = current.arguments.first else { return nil }
      current = inner
    }
    if current.operation == .apply, current.arguments.isEmpty,
      let symbol = current.symbol, symbol.replacement == nil,
      let definition = symbol.definition, definition.builtin == nil,
      !definition.isRecursive, definition.parameters.isEmpty, symbol.kind == .definition,
      symbol.name != "Trace", symbol.name != "AssertError", symbol.name != "TLCCache",
      symbol.name != "TLCEvalDefinition", symbol.name != "TLCDefer", symbol.name != "TLCEval",
      definition.module != "TLCExt", definition.module != "TLC"
    {
      let key = ObjectIdentifier(definition)
      guard !active.contains(key) else { return nil }
      active.insert(key)
      defer { active.remove(key) }
      guard let body = unwrap(definition.body) else { return nil }
      return body
    }
    return current
  }

  private func compileBranches(_ expression: Expression) -> [[FastNextProgram.Item]]? {
    budget -= 1
    guard budget >= 0, let current = unwrap(expression) else { return nil }
    switch current.operation {
    case .and, .conjunctionList:
      guard !current.arguments.isEmpty else { return nil }
      var result: [[FastNextProgram.Item]] = [[]]
      for argument in current.arguments {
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
      for argument in current.arguments {
        guard let branches = compileBranches(argument) else { return nil }
        result.append(contentsOf: branches)
        if result.count > 64 { return nil }
      }
      return result
    case .equal:
      guard current.arguments.count == 2 else { return nil }
      let left = current.arguments[0]
      let right = current.arguments[1]
      if let variable = primedVariable(left), let program = FastCompiler.compile(right) {
        return [[.assign(variable.index, program)]]
      }
    case .isIn:
      guard current.arguments.count == 2 else { return nil }
      let left = current.arguments[0]
      let right = current.arguments[1]
      if let variable = primedVariable(left), let program = FastCompiler.compile(right) {
        return [[.assignIn(variable.index, program)]]
      }
    default:
      break
    }
    guard let program = FastCompiler.compile(current) else { return nil }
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
