/// tla-ts src/tlc/replay.ts, the types of lines 107-170.

struct ReplayAction {
  let expression: Expression
  let scope: Scope?
  var node: Int? = nil
}

enum ExpressionItemKind: String {
  case predicate = "Predicate"
  case unchanged = "Unchanged"
  case changed = "Changed"
}

final class ExpressionItem {
  let kind: ExpressionItemKind
  let expression: Expression
  let scope: Scope?
  let node: Int
  let frameDepth: Int
  let rest: ActionItem?

  init(
    kind: ExpressionItemKind, expression: Expression, scope: Scope?, node: Int, frameDepth: Int,
    rest: ActionItem?
  ) {
    self.kind = kind
    self.expression = expression
    self.scope = scope
    self.node = node
    self.frameDepth = frameDepth
    self.rest = rest
  }
}

final class BoundItem {
  let expression: Expression
  let bindings: BoundScopes
  let position: Int
  let node: Int
  let frameDepth: Int
  let rest: ActionItem?

  init(
    expression: Expression, bindings: BoundScopes, position: Int, node: Int, frameDepth: Int,
    rest: ActionItem?
  ) {
    self.expression = expression
    self.bindings = bindings
    self.position = position
    self.node = node
    self.frameDepth = frameDepth
    self.rest = rest
  }
}

enum ActionItem {
  case expression(ExpressionItem)
  case bound(BoundItem)
}

struct RunKind {
  let isInit: Bool
  let isEnabled: Bool
  var initPredicates: OrderedMap<ObjectIdentifier, Expression>? = nil
}

final class Replay {
  let environment: Environment
  let callStack: CallStack?
  let coverage: Coverage?
  let isInit: Bool
  let isEnabled: Bool
  let current: State?
  let onState: (_ state: State) throws -> Void
  let onIncomplete: ((_ state: State) throws -> Bool)?
  let generator: SuccessorGenerator?

  init(
    environment: Environment, callStack: CallStack?, coverage: Coverage?, isInit: Bool,
    isEnabled: Bool, current: State?, onState: @escaping (_ state: State) throws -> Void,
    onIncomplete: ((_ state: State) throws -> Bool)?, generator: SuccessorGenerator?
  ) {
    self.environment = environment
    self.callStack = callStack
    self.coverage = coverage
    self.isInit = isInit
    self.isEnabled = isEnabled
    self.current = current
    self.onState = onState
    self.onIncomplete = onIncomplete
    self.generator = generator
  }

  /// The replay as the `run` that the messages take.
  var run: RunKind { RunKind(isInit: isInit, isEnabled: isEnabled) }
}

/// How createReplay runs.
enum ReplayKind {
  case initial, next, enabled
}

/// What evaluateInPartial gives: a value, or the error of an unassigned variable under ENABLED.
enum PartialResult {
  case value(Value)
  case unassigned(TlaUnassignedError)
}

let literalKinds: Set<ExpressionKind> = [.number, .decimal, .string]

let assignmentOperators: Set<String> = ["=", "\\in", "\\subseteq"]
