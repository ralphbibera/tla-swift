/// tla-ts src/prover/results.ts
import Foundation

enum ProofAttempt: Sendable {
  case decided(
    method: Method, verdict: Verdict, ending: ProcessEnding, timeUsedMs: Double, proof: String?,
    note: String?, errorOutput: String)
  case error(method: Method)
  case refused(method: Method, reason: String)
  case unencoded(method: Method, reason: String)
  // Cooper's method, which tlapm warns it no longer has.
  case unavailable(method: Method, warning: String, shipped: String)
  case skipped(method: Method, reason: String)
  case missing(method: Method, reason: String, hint: String)
  case cached(method: Method, isProved: Bool, reason: String?)
  case stored(method: Method, isLegacy: Bool, isProved: Bool, reason: String?)
  case reused(method: Method, isProved: Bool, reason: String?, shipped: String?)

  var method: Method {
    switch self {
    case .decided(let method, _, _, _, _, _, _), .error(let method),
      .refused(let method, _), .unencoded(let method, _),
      .unavailable(let method, _, _), .skipped(let method, _), .missing(let method, _, _),
      .cached(let method, _, _), .stored(let method, _, _, _), .reused(let method, _, _, _):
      return method
    }
  }

  var failureReason: String? {
    switch self {
    case .decided(_, let verdict, let ending, _, _, _, _):
      if verdict == .unsat { return nil }
      return ending == .timedOut ? "timeout" : "false"
    case .error:
      return "false"
    case .unavailable:
      return nil
    case .refused(_, let reason), .unencoded(_, let reason), .skipped(_, let reason),
      .missing(_, let reason, _):
      return reason
    case .cached(_, _, let reason), .stored(_, _, _, let reason),
      .reused(_, _, let reason, _):
      return reason
    }
  }

  var isProved: Bool {
    switch self {
    case .decided(_, let verdict, _, _, _, _, _):
      return verdict == .unsat
    case .cached(_, let isProved, _), .stored(_, _, let isProved, _),
      .reused(_, let isProved, _, _):
      return isProved
    default:
      return false
    }
  }

  var isStored: Bool {
    switch self {
    case .decided, .refused, .unencoded, .unavailable:
      return true
    default:
      return false
    }
  }
}

typealias ResultTable = OrderedMap<String, OrderedMap<Prover, ProofAttempt>>

struct ObligationResultsOptions {
  var fingerprint: ProofFingerprint
  var isFingerprinted: Bool
  var table: ResultTable
  var cache: ProofCache?
}

func isProvedAttempt(_ attempt: ProofAttempt) -> Bool {
  attempt.isProved
}

func getFailureReason(_ attempt: ProofAttempt) -> String? {
  attempt.failureReason
}

final class ObligationResults {
  let fingerprint: ProofFingerprint
  let isFingerprinted: Bool
  let table: ResultTable
  let cache: ProofCache?

  init(_ options: ObligationResultsOptions) {
    self.fingerprint = options.fingerprint
    self.isFingerprinted = options.isFingerprinted
    self.table = options.table
    self.cache = options.cache
  }

  private func findByKey<Result>(
    _ find: (String) -> Result?
  ) -> Result? {
    if let result = find(fingerprint.key) { return result }
    guard let failureKey = fingerprint.failureKey else { return nil }
    return find(failureKey)
  }

  private func findCached(_ method: Method) -> ProofAttempt? {
    let found = findByKey { key in cache?.find(key, method) }
    guard let found else { return nil }
    return .cached(method: method, isProved: found.failure == nil, reason: found.failure)
  }

  @discardableResult
  private func addAttempts(_ key: String) -> OrderedMap<Prover, ProofAttempt> {
    if let attempts = table.get(key) { return attempts }
    let attempts = OrderedMap<Prover, ProofAttempt>()
    table.set(key, attempts)
    return attempts
  }

  func find(_ method: Method) -> ProofAttempt? {
    if !isFingerprinted {
      table.delete(fingerprint.key)
      if let failureKey = fingerprint.failureKey { table.delete(failureKey) }
    }
    let prior = findByKey { key in table.get(key)?.get(method.prover) }
    if case .stored(_, let isLegacy, let isProved, _)? = prior, isLegacy {
      if fingerprint.legacyResults == .none
        || (fingerprint.legacyResults == .failures && isProved)
      {
        return nil
      }
    }
    if let prior, prior.method.tactic == method.tactic { return prior }
    return findCached(method)
  }

  func add(_ attempt: ProofAttempt, _ failure: String?) {
    guard attempt.isStored else { return }
    let key = attempt.isProved ? fingerprint.key : (fingerprint.failureKey ?? fingerprint.key)
    addAttempts(key).set(attempt.method.prover, attempt)
    if case .decided(let method, _, let ending, _, _, _, _) = attempt, ending != .cutOff {
      cache?.add(key, method, failure)
    }
  }

  func addTrivial() {
    _ = addAttempts(fingerprint.key)
  }
}

func openObligationResults(_ options: ObligationResultsOptions) -> ObligationResults {
  ObligationResults(options)
}
