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
  let current: State?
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
