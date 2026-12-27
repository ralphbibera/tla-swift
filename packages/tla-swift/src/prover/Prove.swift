import Foundation

private let backendWaitMs = 3000.0

private let failingFrontends = [
  "expandenabled", "expandcdot", "lambdify", "enabledaxioms", "levelcomparison",
]

struct BackendSettings {
  var defaultMethods: [ProofMethod]? = nil
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
}

struct ProverSettings {
  var defaultMethods: [ProofMethod]? = nil
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
  var onInput: ((String, String) -> Void)? = nil
  var onOutput: ((String, String) -> Void)? = nil
  var smtCommand: String? = nil
}

struct ObligationProofReport {
  let obligation: ProofObligation
  let attempts: [ProofAttempt]
  let warnings: [ObligationWarning]
}

/// The result of checking a module's proofs.
public struct ProveResult: Sendable, Equatable {
  public let obligations: [ProofObligation]
  public let missingProofCount: Int
  public let omittedProofCount: Int

  public init(obligations: [ProofObligation], missingProofCount: Int, omittedProofCount: Int) {
    self.obligations = obligations
    self.missingProofCount = missingProofCount
    self.omittedProofCount = omittedProofCount
  }
}

public enum ProveCache: Sendable {
  case disabled
  case directory(String)
}

public enum ProveBackends: Sendable {
  case tlapm
  case list([BackendLimit])
}

/// Options for checking proofs.
public struct ProveOptions: Sendable {
  public var source: String
  public var workers: Int?
  public var backends: ProveBackends?
  public var cache: ProveCache?
  public var onObligation: (@Sendable (ProofObligation) -> Void)?
  var loadModule: ((String) -> String?)? = nil
  var signal: CascadeSignal? = nil

  public init(source: String = "") {
    self.source = source
  }
}

struct ObligationsOptions {
  var defaultMethods: [ProofMethod]? = nil
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
  var workers: Int? = nil
  var signal: CascadeSignal? = nil
  var onReport: ((ObligationProofReport, PrintedObligation) -> Void)? = nil
  var results: ResultTable? = nil
  var isFingerprinted: ((PrintedObligation) -> Bool)? = nil
  var isProving: Bool? = nil
  var cacheDirectory: String? = nil
  var onInput: ((String, String) -> Void)? = nil
  var onOutput: ((String, String) -> Void)? = nil
  var smtCommand: String? = nil
  var onResults: ((ResultTable) -> Void)? = nil
}

private func getEnforcedLimit(_ method: ProofMethod) -> Double {
  method.isLimitExact == true ? method.timeLimitMs : max(method.timeLimitMs, backendWaitMs)
}

private func getProofLocation(_ obligation: PrintedObligation) -> String {
  obligation.locus.map { "file \(jsonString($0.file)), \(getLocusPosition($0))" }
    ?? "<unknown location>"
}

private func getTemporaryName() -> String {
  String(format: "tlapm_%06x", Int.random(in: 0..<0x1000000))
}

private func getModuleName(_ source: String) -> String {
  guard let expression = try? NSRegularExpression(pattern: "-{4,}\\s*MODULE\\s+(\\w+)"),
    let match = expression.firstMatch(
      in: source, range: NSRange(source.startIndex..., in: source)),
    let range = Range(match.range(at: 1), in: source)
  else { return "Main" }
  return String(source[range])
}

private func shipFirstOrder(_ sequent: Sequent, _ isFlattened: Bool) throws -> Sequent {
  let processed = try processObligation(sequent)
  return isFlattened ? try flatten(processed) : processed
}

private func getMethodObligation(_ obligation: PrintedObligation) -> MethodObligation {
  MethodObligation(
    sequent: obligation.sequent, isEnabledAxiomsSound: obligation.isEnabledAxiomsSound,
    method: obligation.method)
}

private func resolveHiddenActiveDefinition(_ sequent: Sequent) -> Sequent {
  var current = sequent
  for _ in 0..<64 {
    guard case .ix(let index) = current.active.kind else { break }
    let position = current.context.count - index
    guard position >= 0, position < current.context.count,
      case .defn(let definition, _, _, _, _) = current.context[position].kind,
      case .operator(_, let body, _) = definition.kind
    else { break }
    current.active = body
  }
  return current
}

private func getUnprovedReport(
  _ obligation: PrintedObligation, _ status: ProofStatus, _ reason: String,
  _ attempts: [ProofAttempt] = []
) -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
  let outcome: ProofOutcome = status == .unsupported ? .unsupported(reason: reason) : .failed(reason: reason)
  return (makeProofObligation(obligation, outcome), attempts)
}

func formatNormalized(
  _ obligation: PrintedObligation, _ attempt: ProofAttempt, _ options: PrinterOptions
) throws -> String {
  let isReused: Bool
  if case .reused = attempt { isReused = true } else { isReused = false }
  let sequent: Sequent
  if isReused || FRONTENDS.contains(attempt.method.prover) {
    sequent = try normalizeSequent(try expandDefs(obligation.sequent, !isReused))
  } else {
    sequent = try normalizeExpand(getMethodObligation(obligation), obligation.locus, nil, { _ in }, options.isShowingHidden)
  }
  return formatObligation(sequent, options) + "\n"
}

func encodeProofTheory(
  _ name: String, _ reports: [ObligationProofReport], _ obligations: [PrintedObligation],
  _ settings: BackendSettings
) throws -> String {
  var proofs: [IsabelleProof] = []
  for (index, report) in reports.enumerated() {
    for attempt in report.attempts {
      guard case .decided(_, _, _, _, let proof, _, _) = attempt, let proof, !proof.isEmpty else { continue }
      let sequent = try normalizeExpand(getMethodObligation(obligations[index]), obligations[index].locus)
      proofs.append(
        IsabelleProof(
          id: report.obligation.id,
          sequent: try shipFirstOrder(sequent, settings.isFlattened),
          proof: proof))
    }
  }
  return try encodeIsabelleTheory(name, proofs)
}

private struct BackendInput {
  let obligation: PrintedObligation
  let sequent: Sequent
  let shipped: Sequent
  let method: ProofMethod
  let session: SmtEncodingSession
  let name: String
  let settings: ProverSettings
  let isHeaderOmitted: Bool
  let write: (String) -> Void
}

private struct Encoder {
  var encode: (BackendInput) throws -> Void
  var suffix: String
  var getProof: ((ProofMethod, String, Decision) -> String?)? = nil
  var getNote: ((Decision) -> String?)? = nil
}

private func encodeSmtProblem(_ input: BackendInput) throws {
  let encoding = try encodeSmt(
    input.shipped, input.session,
    SmtHeader(
      version: TLAPM_VERSION, id: input.obligation.id,
      location: getProofLocation(input.obligation), logic: input.settings.smtLogic),
    input.settings.smtEncoding, input.isHeaderOmitted)
  let header: String
  if input.isHeaderOmitted {
    header = ""
  } else {
    let printed = renderDoc(printSequent(input.shipped))
    let commented = printed.split(separator: "\n", omittingEmptySubsequences: false)
      .map { ";;\t\($0)" }.joined(separator: "\n")
    header = ";; Proof obligation:\n\(commented)\n"
  }
  let rlimit = input.method.rlimit.map { "(set-option :rlimit \($0))\n" } ?? ""
  input.write(header + rlimit + encoding)
}

private func getSmtNote(_ decision: Decision) -> String? {
  guard let expression = try? NSRegularExpression(pattern: "^(sat|unknown)") else { return nil }
  let range = NSRange(decision.output.startIndex..., in: decision.output)
  guard expression.firstMatch(in: decision.output, range: range) != nil else { return nil }
  return "\n(* SMT failed with status = \(decision.output) *)\n"
}

private func withUninterpretedSettings(_ settings: ProverSettings) -> ProverSettings {
  var next = settings
  next.smtLogic = "UF"
  next.smtEncoding = SmtEncoding(
    isArithmetic: false, rewriteLevel: settings.smtEncoding.rewriteLevel,
    isSetExtensional: settings.smtEncoding.isSetExtensional, isTyped: false)
  return next
}

private func encodeUninterpreted(_ input: BackendInput) throws {
  let next = BackendInput(
    obligation: input.obligation, sequent: input.sequent, shipped: input.shipped,
    method: input.method, session: input.session, name: input.name,
    settings: withUninterpretedSettings(input.settings), isHeaderOmitted: input.isHeaderOmitted,
    write: input.write)
  try encodeSmtProblem(next)
}

private func encodeTptp(_ input: BackendInput) throws {
  var chunks: [String] = []
  let next = BackendInput(
    obligation: input.obligation, sequent: input.sequent, shipped: input.shipped,
    method: input.method, session: input.session, name: input.name, settings: input.settings,
    isHeaderOmitted: input.isHeaderOmitted, write: { chunks.append($0) })
  try encodeUninterpreted(next)
  input.write(try convertToTptp(chunks.joined()))
}

private let smtEncoder = Encoder(
  encode: encodeSmtProblem, suffix: "", getNote: getSmtNote)

private func getEncoderForBackend(_ backend: Backend) -> Encoder {
  switch backend {
  case .z3:
    var encoder = smtEncoder
    encoder.suffix = ".smt2"
    return encoder
  case .cvc5:
    var encoder = smtEncoder
    encoder.suffix = ".smt"
    return encoder
  case .verit:
    var encoder = smtEncoder
    encoder.suffix = ".smt2"
    encoder.encode = { input in
      var settings = input.settings
      settings.smtLogic = settings.smtEncoding.isArithmetic ? "UFLIA" : "UF"
      let next = BackendInput(
        obligation: input.obligation, sequent: input.sequent, shipped: input.shipped,
        method: input.method, session: input.session, name: input.name, settings: settings,
        isHeaderOmitted: input.isHeaderOmitted, write: input.write)
      try encodeSmtProblem(next)
    }
    return encoder
  case .yices:
    var encoder = smtEncoder
    encoder.suffix = ".ys"
    encoder.encode = encodeUninterpreted
    return encoder
  case .spass:
    return Encoder(encode: encodeTptp, suffix: ".tptp")
  case .tptp:
    return Encoder(encode: encodeTptp, suffix: ".tptp")
  case .zipper:
    return Encoder(encode: encodeTptp, suffix: ".p")
  case .zenon:
    return Encoder(
      encode: { input in input.write(try encodeZenon(input.obligation.id, input.shipped)) },
      suffix: ".znn",
      getProof: { _, input, decision in
        "\n(* BEGIN ZENON INPUT\n;; zenon -p0 -x tla -oisar -max-time 1d\n\(input)\nEND ZENON  INPUT *)\n\(decision.output)"
      })
  case .isabelle:
    return Encoder(
      encode: { input in
        try encodeIsabelle(
          input.obligation.id, input.shipped, input.method.tactic ?? "auto", input.name,
          ObligationSource(
            location: getProofLocation(input.obligation),
            fingerprint: try getIsabelleFingerprint(input.obligation.sequent)),
          input.write)
      },
      suffix: ".thy",
      getProof: { method, _, _ in "using assms by \(method.tactic ?? "auto")\n" })
  case .ls4:
    return Encoder(
      encode: { input in input.write(try encodePtl(input.sequent)) }, suffix: ".ls4")
  case .smt:
    return smtEncoder
  }
}

private func getEncoder(_ backend: Backend, _ solver: SolverName) -> Encoder {
  if backend == .smt {
    let encoder = getEncoderForBackend(Backend(rawValue: solver.rawValue)!)
    var adjusted = encoder
    adjusted.suffix = ".smt"
    return adjusted
  }
  return getEncoderForBackend(backend)
}

private enum ProofLaunch {
  case lookup(SolverLookup)
  case shell(String)
}

private func getLaunch(
  _ backend: Backend, _ method: ProofMethod, _ solvers: SolverLookups, _ smtCommand: String?
) -> ProofLaunch {
  if backend != .smt { return .lookup(solvers[backend.solver!]!) }
  if let smtCommand { return .shell(smtCommand) }
  return .lookup(method.rlimit == nil ? findSmtSolver(solvers) : solvers[.z3]!)
}

private struct MethodFailure {
  let reason: String
  let isDecided: Bool
}

private struct Attempted {
  let attempt: ProofAttempt
  let failure: MethodFailure?
}

private final class ProofRun {
  let session: SmtEncodingSession
  var results: ResultTable
  let isFingerprinted: (PrintedObligation) -> Bool
  var lastByFingerprint: [String: Int]
  let solving: SolvingSession?
  let slots: CascadeSlots
  let cache: ProofCache?
  let settings: ProverSettings

  init(
    session: SmtEncodingSession, results: ResultTable,
    isFingerprinted: @escaping (PrintedObligation) -> Bool,
    lastByFingerprint: [String: Int], solving: SolvingSession?, slots: CascadeSlots,
    cache: ProofCache?, settings: ProverSettings
  ) {
    self.session = session
    self.results = results
    self.isFingerprinted = isFingerprinted
    self.lastByFingerprint = lastByFingerprint
    self.solving = solving
    self.slots = slots
    self.cache = cache
    self.settings = settings
  }
}

private func attemptMethod(
  _ input: BackendInput, _ solving: SolvingSession, _ signal: CascadeSignal
) async throws -> Attempted {
  let method = input.method
  func skip(_ reason: String) -> Attempted {
    Attempted(
      attempt: .skipped(method: method, reason: reason),
      failure: MethodFailure(reason: reason, isDecided: false))
  }
  if method.prover == "cooper" {
    let warning = "Cooper's method is not available any more.\n"
    return Attempted(
      attempt: .unavailable(
        method: method, warning: warning,
        shipped: "\(formatObligation(input.shipped))\n"),
      failure: MethodFailure(reason: warning.trimmingCharacters(in: .whitespacesAndNewlines), isDecided: true))
  }
  guard let backend = Backend(rawValue: method.prover) else {
    return skip("tla-swift has no \(method.prover) backend")
  }
  let launch: SolverLaunch
  switch getLaunch(backend, method, solving.solvers, input.settings.smtCommand) {
  case .lookup(.missing(let missing)):
    let hint = getMissingMessage(method.rlimit == nil ? backend : .z3)
    let reason =
      "Executable \(jsonString(missing.executable)) not found in this PATH:\n\(missing.searchPath)\n"
    return Attempted(
      attempt: .missing(method: method, reason: reason, hint: hint),
      failure: MethodFailure(reason: hint, isDecided: false))
  case .lookup(.installed(let installed)):
    launch = .installed(installed)
  case .shell(let command):
    launch = .shell(command: command)
  }
  let solver: SolverName
  switch launch {
  case .installed(let installed): solver = installed.solver
  case .shell: solver = .z3
  }
  let encoder = getEncoder(backend, solver)
  let name = getTemporaryName()
  let file = "\(name)\(encoder.suffix)"
  var chunks: [String] = []
  func saveInput() -> String {
    let text = chunks.joined()
    input.settings.onInput?(file, text)
    return text
  }
  let isHeaderOmitted =
    input.settings.onInput == nil && { if case .installed = launch { return true } else { return false } }()
  let encodeInput = BackendInput(
    obligation: input.obligation, sequent: input.sequent, shipped: input.shipped,
    method: input.method, session: input.session, name: name, settings: input.settings,
    isHeaderOmitted: isHeaderOmitted, write: { chunks.append($0) })
  do {
    try encoder.encode(encodeInput)
  } catch let error as TlaUnsupportedError {
    _ = saveInput()
    return skip("\(method.prover) can't encode \(error.message)")
  } catch let error as TlaProverError {
    _ = saveInput()
    return Attempted(
      attempt: .unencoded(method: method, reason: error.message),
      failure: MethodFailure(
        reason: "\(method.prover) failed: \(error.message)", isDecided: true))
  }
  let text = saveInput()
  do {
    let enforcedLimit = getEnforcedLimit(method)
    let limitMs =
      enforcedLimit.isFinite
      ? Int(min(max(0, enforcedLimit.rounded()), Double(Int32.max)))
      : Int(Int32.max) + 1
    let decision = try await solving.solve(
      SolveRequest(
        backend: backend, launch: launch, file: file, text: text,
        timeLimitMs: limitMs, rlimit: method.rlimit,
        signal: signal))
    input.settings.onOutput?("\(file).out", decision.output)
    let isProved = decision.verdict == .unsat
    let proof = isProved ? (encoder.getProof?(method, text, decision) ?? "") : nil
    let note = isProved ? nil : encoder.getNote?(decision)
    let attempt: ProofAttempt = .decided(
      method: method, verdict: decision.verdict, ending: decision.ending,
      timeUsedMs: decision.timeUsedMs, proof: proof, note: note,
      errorOutput: decision.errorOutput)
    if isProved { return Attempted(attempt: attempt, failure: nil) }
    return Attempted(
      attempt: attempt,
      failure: MethodFailure(
        reason: "\(method.prover) \(decision.failure ?? "answered \(decision.verdict.rawValue)")",
        isDecided: true))
  } catch let error as TlaProverError {
    return Attempted(
      attempt: .error(method: method),
      failure: MethodFailure(
        reason: "\(method.prover) failed: \(error.message)", isDecided: true))
  }
}

private func recordAttempt(
  _ attempted: Attempted, _ attempts: inout [ProofAttempt], _ results: ObligationResults
) {
  attempts.append(attempted.attempt)
  results.add(attempted.attempt, failure: attempted.failure?.reason)
}

private func priorShipped(_ attempt: ProofAttempt) -> String? {
  switch attempt {
  case .unavailable(_, _, let shipped): return shipped
  case .reused(_, _, _, let shipped): return shipped
  default: return nil
  }
}

private func proveWithBackends(
  _ obligation: PrintedObligation, _ index: Int, _ run: ProofRun, _ onWarning: @escaping Warn
) async throws -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
  if case .error(let message) = obligation.kind {
    return getUnprovedReport(obligation, .failed, message)
  }
  let found = try findMethods(
    getMethodObligation(obligation),
    defaultMethods: run.settings.defaultMethods ?? DEFAULT_METHODS)
  let methods = FoundMethods(
    frontends: found.frontends,
    provers: found.provers.map { method in
      var adjusted = method
      adjusted.timeLimitMs *= run.settings.stretch
      return adjusted
    },
    isEnabledAxiomsSound: found.isEnabledAxiomsSound)
  let fingerprint = try getFingerprint(
    SelectedObligation(
      sequent: obligation.sequent, location: obligation.locus, kind: obligation.kind,
      method: obligation.method, isEnabledAxiomsSound: obligation.isEnabledAxiomsSound),
    methods)
  run.lastByFingerprint[fingerprint.key] = index
  let results = openObligationResults(
    fingerprint: fingerprint, isFingerprinted: run.isFingerprinted(obligation),
    table: run.results, cache: run.cache)
  defer { run.results = results.table }
  var attempts: [ProofAttempt] = []
  var failures: [MethodFailure] = []
  func provedReport(_ prover: String) -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
    (makeProofObligation(obligation, .proved(prover: prover)), attempts)
  }
  func reuse(_ prior: ProofAttempt, shipped: String? = nil) {
    attempts.append(
      .reused(
        method: prior.method, isProved: isProvedAttempt(prior),
        reason: getFailureReason(prior), shipped: shipped ?? priorShipped(prior)))
  }
  let firstPrior = results.find(methods.provers[0])
  if let firstPrior, isProvedAttempt(firstPrior) {
    reuse(firstPrior)
    return provedReport(firstPrior.method.prover)
  }
  let expanded: Sequent
  do {
    expanded = try normalizeExpand(getMethodObligation(obligation), obligation.locus, methods, onWarning)
  } catch let error as TlaProverError {
    guard let prover = failingFrontends.first(where: { methods.frontends.contains($0) }) else {
      throw error
    }
    recordAttempt(
      Attempted(
        attempt: .refused(
          method: ProofMethod(prover: prover, timeLimitMs: .infinity), reason: error.message),
        failure: nil),
      &attempts, results)
    var falsified = try normalizeSequent(try expandDefs(obligation.sequent))
    falsified.active = Expr(.internal(.false))
    if case .support = obligation.kind, try isTrivial(falsified) {
      return (makeProofObligation(obligation, .trivial), attempts)
    }
    for (methodIndex, method) in methods.provers.enumerated() {
      let prior = methodIndex == 0 ? firstPrior : results.find(method)
      if let prior, isProvedAttempt(prior) {
        reuse(prior)
        return provedReport(method.prover)
      }
      if let prior, getBudget(prior.method) >= getBudget(method) {
        reuse(
          prior,
          shipped: methods.frontends.contains("expandenabled")
            ? "\(formatObligation(falsified))\n" : nil)
      }
    }
    return getUnprovedReport(
      obligation, .failed, "\(prover) failed: \(error.message)", attempts)
  }
  let sequent = expanded
  if case .support = obligation.kind,
    try isTrivial(sequent) || isTrivial(resolveHiddenActiveDefinition(sequent))
  {
    results.addTrivial()
    return (makeProofObligation(obligation, .trivial), attempts)
  }
  var shipped: Sequent?
  func getShipped() throws -> Sequent {
    if let shipped { return shipped }
    let result = runWithLargeStack(session: CheckSession.current) {
      Result { try shipFirstOrder(sequent, run.settings.isFlattened) }
    }
    let value = try result.get()
    shipped = value
    return value
  }
  let solving = run.solving
  struct CascadeMethod: Hashable {
    let method: ProofMethod
    static func == (left: CascadeMethod, right: CascadeMethod) -> Bool {
      left.method.prover == right.method.prover
        && left.method.timeLimitMs == right.method.timeLimitMs
        && left.method.rlimit == right.method.rlimit
        && left.method.tactic == right.method.tactic
    }
    func hash(into hasher: inout Hasher) {
      hasher.combine(method.prover)
      hasher.combine(method.timeLimitMs)
      hasher.combine(method.rlimit)
      hasher.combine(method.tactic)
    }
  }
  let cascade: Cascade<CascadeMethod, Attempted>? =
    solving.map { solving in
      openCascade(
        CascadeOptions(
          slots: run.slots,
          steps: methods.provers.map(CascadeMethod.init),
          shouldStart: { step in results.find(step.method) == nil },
          start: { step, signal in
            let base = BackendInput(
              obligation: obligation, sequent: sequent, shipped: try getShipped(),
              method: step.method, session: run.session, name: "", settings: run.settings,
              isHeaderOmitted: false, write: { _ in })
            return try await attemptMethod(base, solving, signal)
          }))
    }
  defer { cascade?.close() }
  for method in methods.provers {
    let prior = results.find(method)
    if let prior, isProvedAttempt(prior) {
      reuse(prior)
      return provedReport(method.prover)
    }
    if let prior, getBudget(prior.method) >= getBudget(method) {
      reuse(prior)
      let reason: String
      if case .cached(_, _, let cachedReason) = prior {
        reason = "\(cachedReason ?? "") on an earlier run"
      } else {
        reason = "\(method.prover) failed on an obligation with the same fingerprint"
      }
      failures.append(MethodFailure(reason: reason, isDecided: true))
      continue
    }
    guard let cascade else { continue }
    if method.prover == "trivial" {
      return getUnprovedReport(obligation, .failed, "the trivial method", attempts)
    }
    if method.prover == "fail" {
      failures.append(MethodFailure(reason: "the fail method", isDecided: true))
      continue
    }
    let attempted = try await cascade.run(CascadeMethod(method: method))
    recordAttempt(attempted, &attempts, results)
    if attempted.failure == nil {
      return provedReport(method.prover)
    }
    if let failure = attempted.failure { failures.append(failure) }
  }
  return getUnprovedReport(
    obligation,
    failures.contains(where: { $0.isDecided }) ? .failed : .unsupported,
    failures.map(\.reason).joined(separator: ", "), attempts)
}

func getErrorReport(
  _ obligation: PrintedObligation, _ error: Error, _ onWarning: Warn
) throws -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
  if let methodError = error as? TlaMethodError {
    onWarning(
      ObligationWarning(
        text: "\(getLocusPrefix(methodError.locus))\(methodError.message)",
        channel: .toolbox, locus: nil))
    return getUnprovedReport(obligation, .failed, methodError.message)
  }
  if let unsupported = error as? TlaUnsupportedError {
    return getUnprovedReport(obligation, .unsupported, unsupported.message)
  }
  if let proverError = error as? TlaProverError {
    return getUnprovedReport(obligation, .failed, proverError.message)
  }
  if let bugError = error as? TlapmBugError {
    onWarning(ObligationWarning(text: bugError.message, channel: .toolbox, locus: obligation.locus))
    return getUnprovedReport(obligation, .failed, bugError.message)
  }
  throw error
}

func proveObligations(
  _ obligations: [PrintedObligation], _ options: ObligationsOptions = ObligationsOptions()
) async throws -> [ObligationProofReport] {
  var reports: [ObligationProofReport] = []
  if obligations.isEmpty { return reports }
  try options.signal?.throwIfAborted()
  let solving: SolvingSession?
  if options.isProving == false {
    solving = nil
  } else {
    solving = try startSolving(
      SolvingOptions(workers: options.workers, signal: options.signal))
  }
  defer { solving?.close() }
  let results = options.results ?? [:]
  let cache: ProofCache?
  if let solving, let cacheDirectory = options.cacheDirectory {
    cache = openProofCache(cacheDirectory, solving.solvers)
  } else {
    cache = nil
  }
  let settings = ProverSettings(
    defaultMethods: options.defaultMethods, stretch: options.stretch,
    isFlattened: options.isFlattened, smtLogic: options.smtLogic,
    smtEncoding: options.smtEncoding, onInput: options.onInput,
    onOutput: options.onOutput, smtCommand: options.smtCommand)
  let run = ProofRun(
    session: SmtEncodingSession(caseErrors: 0), results: results,
    isFingerprinted: options.isFingerprinted ?? { _ in true }, lastByFingerprint: [:],
    solving: solving, slots: createSlots(solving?.workers ?? 1), cache: cache,
    settings: settings)
  for (index, obligation) in obligations.enumerated() {
    await run.slots.take(.obligation)
    defer { run.slots.release() }
    try options.signal?.throwIfAborted()
    var warnings: [ObligationWarning] = []
    let onWarning: Warn = { warnings.append($0) }
    let result: (obligation: ProofObligation, attempts: [ProofAttempt])
    do {
      result = try await proveWithBackends(obligation, index, run, onWarning)
    } catch {
      result = try getErrorReport(obligation, error, onWarning)
    }
    let report = ObligationProofReport(
      obligation: result.obligation, attempts: result.attempts, warnings: warnings)
    reports.append(report)
    options.onReport?(report, obligation)
  }
  options.onResults?(run.results)
  return reports
}

private func checkBackends(_ backends: [BackendLimit], _ solvers: SolverLookups) throws {
  if backends.isEmpty {
    throw TlaMissingBackendError("The list of backends is empty.")
  }
  for limit in backends {
    let backend = limit.name
    let lookup = backend == .smt ? findSmtSolver(solvers) : solvers[backend.solver!]!
    if case .missing = lookup {
      throw TlaMissingBackendError(getMissingMessage(backend))
    }
  }
}

func prove(_ options: ProveOptions) async throws -> ProveResult {
  if let workers = options.workers, workers <= 0 {
    throw TlaProverError("workers must be a positive integer, not \(workers)")
  }
  let source = options.source
  let defaultMethods: [ProofMethod]?
  switch options.backends {
  case .none, .some(.tlapm): defaultMethods = nil
  case .some(.list(let backends)):
    defaultMethods = try backends.map(getBackendMethod)
  }
  var loadedModules: [String: String] = [:]
  let results = try getObligations(
    [ObligationInput(file: "\(getModuleName(source)).tla", source: source)],
    { moduleName in
      let provided = options.loadModule?(moduleName)
      if let provided { loadedModules[moduleName] = provided }
      let loaded = provided ?? TLAPM_LIBRARY[moduleName]
      return loaded.map { ObligationInput(file: "\(moduleName).tla", source: $0) }
    }, ObligationOptions())
  let obligations = results.flatMap(\.obligations)
  let missingProofCount = results.reduce(0) { $0 + $1.summary.absent.count }
  let omittedProofCount = results.reduce(0) { $0 + $1.summary.omitted.count }
  if case .some(.tlapm) = options.backends {
    let rootName = getModuleName(source)
    loadedModules[rootName] = source
    let reports = try await proveWithTlapm(
      TlapmRequest(
        obligations: obligations, modules: loadedModules, rootName: rootName,
        workers: options.workers, signal: options.signal))
    for report in reports { options.onObligation?(report) }
    return ProveResult(
      obligations: reports, missingProofCount: missingProofCount,
      omittedProofCount: omittedProofCount)
  }
  if case .some(.list(let backends)) = options.backends {
    try checkBackends(backends, findSolvers(ProcessInfo.processInfo.environment))
  }
  let cacheDirectory: String?
  switch options.cache {
  case .none: cacheDirectory = ".tla-proofs"
  case .some(.disabled): cacheDirectory = nil
  case .some(.directory(let directory)): cacheDirectory = directory
  }
  let reports = try await proveObligations(
    obligations,
    ObligationsOptions(
      defaultMethods: defaultMethods, workers: options.workers, signal: options.signal,
      onReport: { report, _ in options.onObligation?(report.obligation) },
      cacheDirectory: cacheDirectory))
  return ProveResult(
    obligations: reports.map(\.obligation), missingProofCount: missingProofCount,
    omittedProofCount: omittedProofCount)
}

func encodeForBackend(
  _ obligation: PrintedObligation, _ prover: Backend, _ session: SmtEncodingSession
) throws -> String {
  let methods = try findMethods(getMethodObligation(obligation))
  let method =
    methods.provers.first(where: { $0.prover == prover.rawValue })
    ?? ProofMethod(prover: prover.rawValue, timeLimitMs: .infinity)
  var chunks: [String] = []
  let sequent = try normalizeExpand(getMethodObligation(obligation), obligation.locus, methods)
  let settings = ProverSettings()
  let encoder = getEncoder(prover, .z3)
  let input = BackendInput(
    obligation: obligation, sequent: sequent,
    shipped: try shipFirstOrder(sequent, settings.isFlattened), method: method,
    session: session, name: getTemporaryName(), settings: settings, isHeaderOmitted: false,
    write: { chunks.append($0) })
  try encoder.encode(input)
  return chunks.joined()
}
