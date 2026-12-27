import Foundation

enum ProofAttempt {
  case decided(
    method: ProofMethod, verdict: Verdict, ending: ProcessEnding, timeUsedMs: Double, proof: String?,
    note: String?, errorOutput: String)
  case error(method: ProofMethod)
  case refused(method: ProofMethod, reason: String)
  case unencoded(method: ProofMethod, reason: String)
  case unavailable(method: ProofMethod, warning: String, shipped: String)
  case skipped(method: ProofMethod, reason: String)
  case missing(method: ProofMethod, reason: String, hint: String)
  case cached(method: ProofMethod, isProved: Bool, reason: String?)
  case stored(method: ProofMethod, isLegacy: Bool, isProved: Bool, reason: String?)
  case reused(method: ProofMethod, isProved: Bool, reason: String?, shipped: String?)

  var method: ProofMethod {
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

typealias ResultTable = [String: [String: ProofAttempt]]

func isProvedAttempt(_ attempt: ProofAttempt) -> Bool {
  attempt.isProved
}

func getFailureReason(_ attempt: ProofAttempt) -> String? {
  attempt.failureReason
}

final class ObligationResults {
  let fingerprint: ProofFingerprint
  let isFingerprinted: Bool
  var table: ResultTable
  let cache: ProofCache?

  init(
    fingerprint: ProofFingerprint, isFingerprinted: Bool, table: ResultTable, cache: ProofCache?
  ) {
    self.fingerprint = fingerprint
    self.isFingerprinted = isFingerprinted
    self.table = table
    self.cache = cache
  }

  private func findByKey<Result>(
    _ find: (String) -> Result?
  ) -> Result? {
    if let result = find(fingerprint.key) { return result }
    guard let failureKey = fingerprint.failureKey else { return nil }
    return find(failureKey)
  }

  private func findCached(_ method: ProofMethod) -> ProofAttempt? {
    let found = findByKey { key in cache?.find(key, method) }
    guard let found else { return nil }
    return .cached(method: method, isProved: found.failure == nil, reason: found.failure)
  }

  @discardableResult
  private func addAttempts(_ key: String) -> [String: ProofAttempt] {
    if let attempts = table[key] { return attempts }
    let attempts: [String: ProofAttempt] = [:]
    table[key] = attempts
    return attempts
  }

  func find(_ method: ProofMethod) -> ProofAttempt? {
    if !isFingerprinted {
      table.removeValue(forKey: fingerprint.key)
      if let failureKey = fingerprint.failureKey { table.removeValue(forKey: failureKey) }
    }
    let prior = findByKey { key in table[key]?[method.prover] }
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

  func add(_ attempt: ProofAttempt, failure: String?) {
    guard attempt.isStored else { return }
    let key = attempt.isProved ? fingerprint.key : (fingerprint.failureKey ?? fingerprint.key)
    var attempts = addAttempts(key)
    attempts[attempt.method.prover] = attempt
    table[key] = attempts
    if case .decided(let method, _, let ending, _, _, _, _) = attempt, ending != .cutOff {
      cache?.add(key, method, failure)
    }
  }

  func addTrivial() {
    _ = addAttempts(fingerprint.key)
  }
}

func openObligationResults(
  fingerprint: ProofFingerprint, isFingerprinted: Bool, table: ResultTable, cache: ProofCache?
) -> ObligationResults {
  ObligationResults(
    fingerprint: fingerprint, isFingerprinted: isFingerprinted, table: table, cache: cache)
}
