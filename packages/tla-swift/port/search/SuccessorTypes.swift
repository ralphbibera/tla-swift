/// tla-ts src/successors.ts, the types of lines 104-141.

struct Successor {
  let state: State
  let action: String?
  var fingerprint: [Int32]? = nil
}

final class SuccessorGenerator {
  let random: JavaRandom
  var kept: Int

  init(random: JavaRandom, kept: Int) {
    self.random = random
    self.kept = kept
  }
}

final class SuccessorRun {
  let environment: Environment
  let isInit: Bool
  let isEnabled: Bool
  var current: State?
  var isStopped: Bool
  let generator: SuccessorGenerator?
  var successors: Int
  let onUnsatisfied: ((_ state: State, _ conjunct: Expression) throws -> Void)?
  let onGenerated: ((_ count: Int) throws -> Void)?
  let initPredicates: OrderedMap<ObjectIdentifier, Expression>?

  init(
    environment: Environment, isInit: Bool, isEnabled: Bool, current: State?, isStopped: Bool,
    generator: SuccessorGenerator?, successors: Int,
    onUnsatisfied: ((_ state: State, _ conjunct: Expression) throws -> Void)? = nil,
    onGenerated: ((_ count: Int) throws -> Void)? = nil,
    initPredicates: OrderedMap<ObjectIdentifier, Expression>?
  ) {
    self.environment = environment
    self.isInit = isInit
    self.isEnabled = isEnabled
    self.current = current
    self.isStopped = isStopped
    self.generator = generator
    self.successors = successors
    self.onUnsatisfied = onUnsatisfied
    self.onGenerated = onGenerated
    self.initPredicates = initPredicates
  }
}

typealias Continuation = (_ partial: State, _ action: String?) throws -> Void
typealias Runner = (
  _ run: SuccessorRun, _ scope: Scope?, _ partial: State, _ action: String?, _ isFixed: Bool,
  _ onComplete: @escaping Continuation
) throws -> Void

extension SuccessorRun {
  /// The run as the messages of replay.ts take it.
  var kind: RunKind {
    RunKind(isInit: isInit, isEnabled: isEnabled, initPredicates: initPredicates)
  }
}

enum Conjunct {
  case `guard`(expression: Expression, isAction: Bool)
  case assign(expression: Expression, index: Int, value: Expression, isAction: Bool)
  case unchanged(
    expression: Expression, variables: [UnchangedVariable], enabledVariables: [UnchangedVariable])
  case branch(expression: Expression, runner: Runner)

  var expression: Expression {
    switch self {
    case .guard(let expression, _): return expression
    case .assign(let expression, _, _, _): return expression
    case .unchanged(let expression, _, _): return expression
    case .branch(let expression, _): return expression
    }
  }
}

struct LabelGuard {
  let variable: Int
  let argument: String
  let labels: OrderedSet<[UInt16]>
  let before: ((_ run: SuccessorRun, _ scope: Scope?, _ partial: State) throws -> Void)?
}

/// `boolean | TlaUnassignedError`
enum HeldUnchanged {
  case held(Bool)
  case unassigned(TlaUnassignedError)
}

/// `Successor | TlaIncompleteSuccessorError`
enum GeneratedSuccessor {
  case successor(Successor)
  case incomplete(TlaIncompleteSuccessorError)
}

final class EvaluatorCache {
  var items: [Evaluator?] = []

  func get(_ index: Int, _ expression: Expression, _ environment: Environment) throws -> Evaluator {
    if index >= items.count {
      items.append(contentsOf: repeatElement(nil, count: index - items.count + 1))
    }
    if let evaluator = items[index] { return evaluator }
    let evaluator = try getEntryEvaluator(expression, environment)
    items[index] = evaluator
    return evaluator
  }
}
