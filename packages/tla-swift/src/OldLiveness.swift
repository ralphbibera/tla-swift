struct LiveStep {
  let state: Int
  let action: Action?
  let nextState: State?

  init(_ state: Int, _ action: Action?, nextState: State? = nil) {
    self.state = state
    self.action = action
    self.nextState = nextState
  }
}

final class Liveness {
  private enum Formula {
    case predicate(Expression, Context?, Bool)
    case all([Int]), any([Int])
    case always(Int), eventually(Int)
  }

  private let spec: Specification
  private var formulas: [Formula] = []
  private var requirements: [Int] = []
  private var violations: [Int] = []
  private var recurring: [Int: Int] = [:]
  private var safety: [Bool] = []
  private var boxed: [Bool] = []
  private var depth = 0
  var branches: Int { violations.count }
  var allSafety: Bool { !violations.isEmpty && safety.allSatisfy { $0 } }
  var hasSafety: Bool { safety.contains(true) }

  private func same(_ left: Expression, _ right: Expression) -> Bool {
    guard left.operation == right.operation,
      left.symbol === right.symbol,
      left.text == right.text,
      String(describing: left.value) == String(describing: right.value),
      left.arguments.count == right.arguments.count
    else { return false }
    return zip(left.arguments, right.arguments).allSatisfy { same($0, $1) }
  }


  func evaluateInitial(_ state: State) throws {
    for id in formulas.indices {
      guard case .predicate(let expr, let context, _) = formulas[id],
        spec.getLevel(expr, context) == .state
      else { continue }
      _ = try spec.evaluator.evaluateBoolean(expr, context, state, State(count: state.values.count)) { _ in
        EvaluationError(Code.liveStatePredicateNonBool, [])
      }
    }
  }

  func isSafety(_ name: String) -> Bool {
    guard let index = spec.impliedTemporals.firstIndex(where: { $0.name == name }) else {
      return false
    }
    return index < safety.count ? safety[index] : false
  }

  func hasBox(_ name: String) -> Bool {
    guard let index = spec.impliedTemporals.firstIndex(where: { $0.name == name }) else {
      return false
    }
    return index < boxed.count ? boxed[index] : false
  }

  private func containsBox(_ expr: Expression, _ context: Context?, _ depth: Int = 0) -> Bool {
    guard depth < 96 else { return false }
    switch expr.operation {
    case .always, .leadsTo, .guarantees, .weakFairness, .strongFairness: return true
    case .not: return false
    case .letIn:
      return containsBox(expr.arguments[0], spec.evaluator.bindDefinitions(expr, context), depth + 1)
    case .substitution:
      return containsBox(expr.arguments[0], spec.evaluator.bindSubstitutions(expr, context), depth + 1)
    case .apply:
      guard let symbol = expr.symbol else { return false }
      switch spec.evaluator.lookup(symbol, context) {
      case .lazy(let lazy):
        return containsBox(lazy.expression, lazy.context, depth + 1)
      case .symbol(let found):
        guard let def = found.definition, def.builtin == nil else { return false }
        if def.isRecursive && def.body.operation != .ifThenElse { return false }
        return containsBox(def.body, spec.evaluator.bindParameters(def, expr.arguments, context), depth + 1)
      default: return false
      }
    default:
      return expr.arguments.contains { containsBox($0, context, depth + 1) }
    }
  }

  private func isSafety(
    _ expr: Expression, _ context: Context?, _ depth: Int = 0
  ) -> Bool {
    guard depth < 96 else { return false }
    if spec.getLevel(expr, context) != .temporal { return true }
    let args = expr.arguments
    let argsSafety = { args.allSatisfy { self.isSafety($0, context, depth + 1) } }
    switch expr.operation {
    case .always, .label: return isSafety(args[0], context, depth + 1)
    case .not: return false
    case .eventually, .leadsTo, .guarantees, .weakFairness, .strongFairness: return false
    case .and, .conjunctionList:
      let always = args.compactMap { argument -> Expression? in
        argument.operation == .always ? argument.arguments[0] : nil
      }
      return args.allSatisfy { argument in
        if argument.operation == .eventually {
          return always.contains { same($0, argument.arguments[0]) }
        }
        return isSafety(argument, context, depth + 1)
      }
    case .or, .disjunctionList, .implies: return argsSafety()
    case .ifThenElse: return argsSafety()
    case .letIn:
      return isSafety(args[0], spec.evaluator.bindDefinitions(expr, context), depth + 1)
    case .substitution:
      return isSafety(args[0], spec.evaluator.bindSubstitutions(expr, context), depth + 1)
    case .boundedForall, .boundedExists:
      return argsSafety()
    case .apply:
      guard let symbol = expr.symbol else { return false }
      switch spec.evaluator.lookup(symbol, context) {
      case .lazy(let lazy):
        guard symbol.kind == .definition else { return false }
        return isSafety(lazy.expression, lazy.context, depth + 1)
      case .symbol(let found):
        guard let def = found.definition, def.builtin == nil else { return false }
        if def.isRecursive && def.body.operation != .ifThenElse { return false }
        return isSafety(
          def.body, spec.evaluator.bindParameters(def, args, context), depth + 1)
      default: return false
      }
    default: return false
    }
  }

  init(_ spec: Specification) throws {
    self.spec = spec
    for (_, action) in spec.temporals {
      requirements.append(try compile(action.expression, action.context, false))
    }
    for (_, action) in spec.impliedTemporals {
      violations.append(try compile(action.expression, action.context, true))
      safety.append(isSafety(action.expression, action.context))
      boxed.append(containsBox(action.expression, action.context))
    }
    for root in requirements + violations { try validate(root) }
    if try requirements.contains(where: { try constant($0) == false })
      || violations.allSatisfy({ try constant($0) == false }) {
      throw ConfigError(Code.liveFormulaTautology)
    }
  }

  private func constant(_ id: Int) throws -> Bool? {
    switch formulas[id] {
    case .predicate(let expr, let context, let negated):
      guard spec.getLevel(expr, context) == .constant else { return nil }
      return try spec.evaluator.evaluateBoolean(expr, context, nil, nil) {
        _ in EvaluationError(Code.liveStatePredicateNonBool, [])
      } != negated
    case .all(let ids), .any(let ids):
      let all: Bool
      if case .all = formulas[id] { all = true } else { all = false }
      let values = try ids.map(constant)
      if values.contains(!all) { return !all }
      return values.contains(nil) ? nil : all
    default: return nil
    }
  }

  private func isLocal(_ id: Int) -> Bool {
    switch formulas[id] {
    case .predicate: return true
    case .all(let ids), .any(let ids): return ids.allSatisfy(isLocal)
    default: return false
    }
  }

  private func validate(_ id: Int, outer: Bool = true) throws {
    switch formulas[id] {
    case .all(let ids), .any(let ids):
      for child in ids { try validate(child, outer: outer) }
    case .always(let child):
      if case .eventually(let body) = formulas[child], isLocal(body) {
        recurring[id] = body
        if outer { return }
      }
      try validate(child, outer: false)
    case .eventually(let child):
      if outer, case .always(let body) = formulas[child], isLocal(body) { return }
      try validate(child, outer: false)
    case .predicate(let expr, let context, _):
      if spec.getLevel(expr, context) == .action { throw ConfigError(Code.liveWrongFormulaFormat) }
    }
  }

  private func add(_ formula: Formula) -> Int {
    if case .always(let id) = formula, case .always = formulas[id] { return id }
    if case .eventually(let id) = formula, case .eventually = formulas[id] { return id }
    formulas.append(formula)
    return formulas.count - 1
  }

  private func compile(_ expr: Expression, _ context: Context?, _ negated: Bool) throws -> Int {
    let evaluator = spec.evaluator
    let args = expr.arguments
    let unsupported = ConfigError(Code.liveCannotHandleFormula, expr.location.description)
    if callsPickSuccessor(expr) {
      throw ConfigError(Code.liveWrongFormulaFormat)
    }
    guard depth < 96 else { throw unsupported }
    depth += 1
    defer { depth -= 1 }
    if expr.operation == .apply, let symbol = expr.symbol, symbol.kind == .definition,
      case .lazy(let lazy) = evaluator.lookup(symbol, context)
    {
      return try compile(lazy.expression, lazy.context, negated)
    }
    if spec.getLevel(expr, context) != .temporal {
      if expr.operation == .apply, let symbol = expr.symbol,
        case .symbol(let found) = evaluator.lookup(symbol, context),
        let def = found.definition, def.builtin == nil, !def.isRecursive,
        spec.getLevel(expr, context) == .action
      {
        let bound = evaluator.bindParameters(def, args, context)
        if spec.getLevel(def.body, bound) != .action {
          return try compile(def.body, bound, negated)
        }
      }
      return add(.predicate(expr, context, negated))
    }
    func combine(_ all: Bool, _ ids: [Int]) -> Int {
      add(all != negated ? .all(ids) : .any(ids))
    }
    func modal(_ always: Bool, _ id: Int) -> Int {
      add(always != negated ? .always(id) : .eventually(id))
    }
    func child(_ index: Int, invert: Bool = false) throws -> Int {
      try compile(args[index], context, negated != invert)
    }
    switch expr.operation {
    case .apply:
      guard let symbol = expr.symbol else { throw unsupported }
      switch evaluator.lookup(symbol, context) {
      case .lazy(let lazy):
        guard symbol.kind == .definition else { throw unsupported }
        return try compile(lazy.expression, lazy.context, negated)
      case .symbol(let found):
        guard let def = found.definition, def.builtin == nil else { throw unsupported }
        if def.isRecursive && def.body.operation != .ifThenElse { throw unsupported }
        return try compile(def.body, evaluator.bindParameters(def, args, context), negated)
      default: throw unsupported
      }
    case .label: return try child(0)
    case .letIn: return try compile(args[0], evaluator.bindDefinitions(expr, context), negated)
    case .substitution: return try compile(args[0], evaluator.bindSubstitutions(expr, context), negated)
    case .not: return try child(0, invert: true)
    case .always, .eventually: return try modal(expr.operation == .always, child(0))
    case .and, .conjunctionList, .or, .disjunctionList:
      return try combine(expr.operation == .and || expr.operation == .conjunctionList,
                         args.map { try compile($0, context, negated) })
    case .implies: return try combine(false, [child(0, invert: true), child(1)])
    case .leadsTo:
      return try modal(true, combine(false, [child(0, invert: true), modal(false, child(1))]))
    case .ifThenElse:
      if spec.getLevel(args[0], context) == .constant {
        let value = try evaluator.evaluateBoolean(args[0], context, nil, nil) { _ in
          EvaluationError(Code.liveStatePredicateNonBool, [])
        }
        return try child(value ? 1 : 2)
      }
      let yes = try combine(true, [child(0), child(1)])
      let no = try combine(true, [child(0, invert: true), child(2)])
      return combine(false, [yes, no])
    case .boundedForall, .boundedExists:
      guard expr.bounds.allSatisfy({ $0.domain.map { spec.getLevel($0, context) == .constant } == true })
      else { throw unsupported }
      var ids: [Int] = []
      do {
        _ = try evaluator.forEachContext(expr, context, nil, nil, []) { inner in
          ids.append(try self.compile(args[0], inner, negated))
          return true
        }
      } catch let error as EvaluationError {
        throw ConfigError(
          Code.liveCannotHandleFormula, expr.location.description, error.message)
      }
      return combine(expr.operation == .boundedForall, ids)
    case .weakFairness, .strongFairness:
      let taken = Expression(.angleAction, [args[1], args[0]], at: expr.location)
      let enabled = Expression(.enabled, [taken], at: expr.location)
      let disabled = add(.predicate(enabled, context, !negated))
      let occurs = add(.predicate(taken, context, negated))
      if expr.operation == .weakFairness {
        return modal(true, modal(false, combine(false, [disabled, occurs])))
      }
      return combine(false, [modal(false, modal(true, disabled)), modal(true, modal(false, occurs))])
    default: throw unsupported
    }
  }

  private struct Expansion {
    var pending: [Int]
    var processed: Set<Int> = []
    var next: Set<Int> = []
    var postponed: Set<Int> = []
  }

  private func expand(_ ids: [Int], _ state: State, _ next: State) throws -> [Expansion] {
    var stack = [Expansion(pending: ids)]
    var results: [Expansion] = []
    var predicates: [Int: Bool] = [:]
    branch: while var work = stack.popLast() {
      while let id = work.pending.popLast() {
        guard work.processed.insert(id).inserted else { continue }
        switch formulas[id] {
        case .predicate(let expr, let context, let negated):
          if predicates[id] == nil {
            predicates[id] = try spec.evaluator.evaluateBoolean(expr, context, state, next) { _ in
              EvaluationError(Code.liveEncounteredNonboolPredicate, [])
            }
          }
          if predicates[id] == negated { continue branch }
        case .all(let children): work.pending += children.reversed()
        case .any(let children):
          for child in children.reversed() {
            var alternative = work
            alternative.pending.append(child)
            stack.append(alternative)
          }
          continue branch
        case .always(let child):
          work.next.insert(id)
          if let body = recurring[id] {
            if try expand([body], state, next).isEmpty { work.postponed.insert(id) }
          } else {
            work.pending.append(child)
          }
        case .eventually(let child):
          var later = work
          later.next.insert(id)
          later.postponed.insert(id)
          stack.append(later)
          work.pending.append(child)
        }
      }
      results.append(work)
    }
    return results
  }

  struct Witness {
    let names: [String]
    let path: [LiveStep]
    let loop: Int
    var isFinite: Bool { loop == path.count - 1 }
  }

  private func truth(_ id: Int, _ path: [LiveStep], _ loop: Int, _ states: [State]) throws -> [Bool] {
    let positions = 0..<(path.count - 1)
    switch formulas[id] {
    case .predicate(let expr, let context, let negated):
      return try positions.map { index in
        try spec.evaluator.evaluateBoolean(expr, context, states[path[index].state], states[path[index + 1].state]) {
          _ in EvaluationError(Code.liveEncounteredNonboolPredicate, [])
        } != negated
      }
    case .all(let ids), .any(let ids):
      let all: Bool
      if case .all = formulas[id] { all = true } else { all = false }
      var result = Array(repeating: all, count: positions.count)
      for child in ids {
        let values = try truth(child, path, loop, states)
        for index in positions where values[index] != all { result[index] = !all }
      }
      return result
    case .always(let child), .eventually(let child):
      let always: Bool
      if case .always = formulas[id] { always = true } else { always = false }
      var values = try truth(child, path, loop, states)
      var suffix = values[loop...].contains(!always) ? !always : always
      for index in positions.reversed() {
        if values[index] != always { suffix = !always }
        values[index] = suffix
      }
      return values
    }
  }

  private struct Node: Hashable {
    let state: Int
    let obligations: [Int]
  }

  private struct Edge {
    let from: Int
    let to: Int
    let action: Action?
    let postponed: Set<Int>
  }

  func safetyViolations(
    path: [LiveStep], loop: Int, states: [State]
  ) throws -> [String]? {
    var names: [String] = []
    for index in violations.indices where index < safety.count && safety[index] {
      if try truth(violations[index], path, loop, states)[0] {
        let name = spec.impliedTemporals[index].name
        if !names.contains(name) { names.append(name) }
      }
    }
    return names.isEmpty ? nil : names
  }

  func checkSafety(_ states: [State], _ steps: [[LiveStep]], _ initial: [Int]) throws -> Witness? {
    try check(states, steps, initial, safetyOnly: true)
  }

  func check(
    _ states: [State], _ steps: [[LiveStep]], _ initial: [Int], safetyOnly: Bool = false
  ) throws -> Witness? {
    var best: Witness?
    for (index, violation) in violations.enumerated() {
      if safetyOnly && (index >= safety.count || !safety[index]) { continue }
      let roots = initial.map { Node(state: $0, obligations: requirements + [violation]) }
      var nodes = roots
      var indices = Dictionary(uniqueKeysWithValues: roots.enumerated().map { ($1, $0) })
      var parents = [Edge?](repeating: nil, count: roots.count)
      var graph: [[Edge]] = []
      while graph.count < nodes.count {
        let from = graph.count
        let node = nodes[from]
        var edges: [Edge] = []
        for step in steps[node.state] {
          for result in try expand(node.obligations, states[node.state], states[step.state]) {
            if result.next.isEmpty && requirements.isEmpty {
              var path: [LiveStep] = []
              var current = from
              while let parent = parents[current] {
                if parent.action != nil { path.append(LiveStep(nodes[current].state, parent.action)) }
                current = parent.from
              }
              path.append(LiveStep(nodes[current].state, nil))
              if best?.isFinite != true || path.count < best!.path.count {
                best = Witness(names: [spec.impliedTemporals[index].name], path: path.reversed(), loop: path.count - 1)
              }
              break
            }
            let target = Node(state: step.state, obligations: result.next.sorted())
            let to = indices[target] ?? nodes.count
            let edge = Edge(from: from, to: to, action: step.action, postponed: result.postponed)
            if to == nodes.count {
              indices[target] = to
              nodes.append(target)
              parents.append(edge)
            }
            edges.append(edge)
          }
          if best?.isFinite == true { break }
        }
        if best?.isFinite == true && best?.names.first == spec.impliedTemporals[index].name { break }
        graph.append(edges)
      }
      if best != nil { continue }
      if let cycle = acceptingCycle(graph) {
        var root = cycle[0].from
        var prefix: [Edge] = []
        while let parent = parents[root] {
          prefix.append(parent)
          root = parent.from
        }
        var path = [LiveStep(nodes[root].state, nil)]
        for edge in prefix.reversed() where edge.action != nil {
          path.append(LiveStep(nodes[edge.to].state, edge.action))
        }
        var loop = path.count - 1
        for edge in cycle where edge.action != nil {
          path.append(LiveStep(nodes[edge.to].state, edge.action))
        }
        if path.count == loop + 1 { path.append(LiveStep(path[loop].state, nil)) }
        var first: [Int: Int] = [:]
        for (index, step) in path.enumerated() {
          if let previous = first[step.state] {
            path = Array(path.prefix(index + 1))
            loop = previous
            break
          }
          first[step.state] = index
        }
        var names: [String] = []
        for (other, root) in violations.enumerated() {
          if safetyOnly && (other >= safety.count || !safety[other]) { continue }
          if try other == index || truth(root, path, loop, states)[0] {
            let name = spec.impliedTemporals[other].name
            if !names.contains(name) { names.append(name) }
          }
        }
        best = Witness(names: names, path: path, loop: loop)
      }
    }
    return best
  }

  private func acceptingCycle(_ graph: [[Edge]]) -> [Edge]? {
    var reverse = [[Int]](repeating: [], count: graph.count)
    var seen = Set<Int>()
    var order: [Int] = []
    for root in graph.indices where seen.insert(root).inserted {
      var stack = [(root, 0)]
      while let (node, offset) = stack.popLast() {
        if offset == graph[node].count {
          order.append(node)
          continue
        }
        stack.append((node, offset + 1))
        let target = graph[node][offset].to
        reverse[target].append(node)
        if seen.insert(target).inserted { stack.append((target, 0)) }
      }
    }
    var best: [Edge]?
    for root in order.reversed() where seen.remove(root) != nil {
      var component: Set<Int> = [root]
      var stack = [root]
      while let node = stack.popLast() {
        for source in reverse[node] where seen.remove(source) != nil {
          component.insert(source)
          stack.append(source)
        }
      }
      let start = component.min()!
      if let best, best[0].from > start { continue }
      let edges = component.sorted().flatMap { graph[$0].filter { component.contains($0.to) } }
      guard let first = edges.first else { continue }
      var required = [first]
      var unmet = first.postponed
      for edge in edges where !unmet.isEmpty {
        if !unmet.isSubset(of: edge.postponed) {
          required.append(edge)
          unmet.formIntersection(edge.postponed)
        }
      }
      guard unmet.isEmpty else { continue }
      var cycle: [Edge] = []
      for edge in required {
        cycle += route(graph, component, cycle.last?.to ?? start, edge.from)
        cycle.append(edge)
      }
      cycle += route(graph, component, cycle.last!.to, start)
      best = cycle
      if start == 0 { break }
    }
    return best
  }

  private func route(_ graph: [[Edge]], _ component: Set<Int>, _ from: Int, _ to: Int) -> [Edge] {
    if from == to { return [] }
    var queue = [from]
    var parents: [Int: Edge] = [:]
    var index = 0
    while parents[to] == nil {
      for edge in graph[queue[index]] where component.contains(edge.to) && edge.to != from {
        if parents[edge.to] == nil {
          parents[edge.to] = edge
          queue.append(edge.to)
        }
      }
      index += 1
    }
    var path: [Edge] = []
    var node = to
    while let edge = parents[node] {
      path.append(edge)
      node = edge.from
    }
    return path.reversed()
  }
}
