/// tla-ts src/prover/prove.ts
import Foundation

private enum ProofLaunch {
  case lookup(SolverLookup)
  case shell(String)
}

private func getLaunch(
  _ backend: Backend, _ method: Method, _ solvers: SolverLookups, _ smtCommand: String?
) -> ProofLaunch {
  if backend != "smt" {
    return .lookup(
      solvers[backend]
        ?? .missing(MissingSolver(solver: backend, executable: backend, searchPath: "")))
  }
  if let smtCommand { return .shell(smtCommand) }
  // An rlimit counts Z3's own steps.
  return .lookup(
    method.rlimit == nil
      ? findSmtSolver(solvers)
      : (solvers["z3"] ?? .missing(MissingSolver(solver: "z3", executable: "z3", searchPath: ""))))
}

private struct MethodFailure: Sendable {
  let reason: String
  let isDecided: Bool
}

private struct Attempted: Sendable {
  let attempt: ProofAttempt
  let failure: MethodFailure?
}

// Lazy value is computed and cached under lock.
private final class LazyShipped: @unchecked Sendable {
  private let lock = NSLock()
  private let compute: () throws -> Sequent
  private var value: Sequent?

  init(_ compute: @escaping () throws -> Sequent) {
    self.compute = compute
  }

  func get() throws -> Sequent {
    lock.lock()
    defer { lock.unlock() }
    if let value { return value }
    let computed = try compute()
    value = computed
    return computed
  }
}

// Mutable tracking dictionaries and results table access are guarded by lock; encoding uses encodeLock.
private final class ProofRun: @unchecked Sendable {
  private let lock = NSLock()
  private let encodeLock = NSLock()
  private var running: [Int: Task<Void, Never>] = [:]
  private var lastByFingerprint: [String: Int] = [:]
  let session: EncodingSession
  let results: ResultTable
  let isFingerprinted: (PrintedObligation) -> Bool
  let solving: SolvingSession?
  let slots: CascadeSlots
  let cache: ProofCache?
  let settings: ProverSettings

  init(
    session: EncodingSession, results: ResultTable,
    isFingerprinted: @escaping (PrintedObligation) -> Bool,
    solving: SolvingSession?, slots: CascadeSlots,
    cache: ProofCache?, settings: ProverSettings
  ) {
    self.session = session
    self.results = results
    self.isFingerprinted = isFingerprinted
    self.solving = solving
    self.slots = slots
    self.cache = cache
    self.settings = settings
  }

  func registerFingerprint(_ key: String, _ index: Int) -> Task<Void, Never>? {
    lock.lock()
    defer { lock.unlock() }
    let earlier = lastByFingerprint[key]
    lastByFingerprint[key] = index
    return earlier.flatMap { running[$0] }
  }

  func startRunning(_ index: Int, _ makeTask: () -> Task<Void, Never>) {
    lock.lock()
    running[index] = makeTask()
    lock.unlock()
  }

  func deleteRunning(_ index: Int) {
    lock.lock()
    running.removeValue(forKey: index)
    lock.unlock()
  }

  func isRunning(_ index: Int) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return running[index] != nil
  }

  private func snapshotRunning() -> [Task<Void, Never>] {
    lock.lock()
    defer { lock.unlock() }
    return Array(running.values)
  }

  func waitAllRunning() async {
    while true {
      let pending = snapshotRunning()
      if pending.isEmpty { return }
      for task in pending { await task.value }
    }
  }

  func withResultsLock<Result>(_ body: () -> Result) -> Result {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  func withEncodeLock<Result>(_ body: () throws -> Result) rethrows -> Result {
    encodeLock.lock()
    defer { encodeLock.unlock() }
    return try body()
  }
}

private struct CascadeMethod: Hashable, Sendable {
  let method: Method

  static func == (left: CascadeMethod, right: CascadeMethod) -> Bool {
    left.method.prover == right.method.prover
      && left.method.timeLimitMs == right.method.timeLimitMs
      && left.method.isLimitExact == right.method.isLimitExact
      && left.method.rlimit == right.method.rlimit
      && left.method.tactic == right.method.tactic
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(method.prover)
    hasher.combine(method.timeLimitMs)
    hasher.combine(method.isLimitExact)
    hasher.combine(method.rlimit)
    hasher.combine(method.tactic)
  }
}

private func runOnProverStack<Result>(
  _ body: @escaping () throws -> Result
) async throws -> Result {
  try await withCheckedThrowingContinuation { continuation in
    let thread = Thread {
      configureEngineStackLimit(
        stackSize: largeStackSize, guardMargin: UInt(largeStackSize) / 2)
      do {
        continuation.resume(returning: try body())
      } catch {
        continuation.resume(throwing: error)
      }
    }
    thread.stackSize = largeStackSize
    thread.start()
  }
}

/// A theorem that Z3 can refute, it refutes at once.
private let refutationLimitMs = 1000

private func attemptMethod(
  _ input: BackendInput, _ solving: SolvingSession, _ signal: CascadeSignal,
  _ run: ProofRun
) async throws -> Attempted {
  let method = input.method
  func skip(_ reason: String) -> Attempted {
    Attempted(
      attempt: .skipped(method: method, reason: reason),
      failure: MethodFailure(reason: reason, isDecided: false))
  }
  if method.prover == "cooper" {
    let warning = "Cooper's method is not available any more.\n"
    let shipped = try await runOnProverStack { "\(try formatObligation(try input.getShipped()))\n" }
    return Attempted(
      attempt: .unavailable(
        method: method, warning: warning,
        shipped: shipped),
      failure: MethodFailure(
        reason: warning.trimmingCharacters(in: .whitespacesAndNewlines), isDecided: true))
  }
  guard isBackend(method.prover) else {
    return skip("tla-swift has no \(method.prover) backend")
  }
  let backend = method.prover
  let launch: SolverLaunch
  switch getLaunch(backend, method, solving.solvers, input.settings.smtCommand) {
  case .lookup(.missing(let missing)):
    let hint = getMissingMessage(method.rlimit == nil ? backend : "z3")
    let reason =
      "Executable \(toJsonText(missing.executable)) not found in this PATH:\n\(missing.searchPath)\n"
    // Deviation from tlapm: it stores this as a failed proof, and skips the prover even once it is installed.
    return Attempted(
      attempt: .missing(method: method, reason: reason, hint: hint),
      failure: MethodFailure(reason: hint, isDecided: false))
  case .lookup(.installed(let installed)):
    launch = .installed(installed)
  case .shell(let command):
    launch = .shell(command: command)
  }
  let solver: Solver
  let isInstalled: Bool
  switch launch {
  case .installed(let installed):
    solver = installed.solver
    isInstalled = true
  case .shell:
    solver = "z3"
    isInstalled = false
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
  let encodeInput = BackendInput(
    obligation: input.obligation, sequent: input.sequent, getShipped: input.getShipped,
    method: input.method, session: input.session, name: name, settings: input.settings,
    isHeaderOmitted: input.settings.onInput == nil && isInstalled,
    write: { chunks.append($0) })
  do {
    try await runOnProverStack {
      try run.withEncodeLock {
        try encoder.encode(encodeInput)
      }
    }
  } catch let error as TlaUnsupportedError {
    _ = saveInput()
    return skip("\(method.prover) can't encode \(try error.message)")
  } catch let error as TlaProverError {
    _ = saveInput()
    let message = try error.message
    return Attempted(
      attempt: .unencoded(method: method, reason: message),
      failure: MethodFailure(reason: "\(method.prover) failed: \(message)", isDecided: true))
  }
  let text = saveInput()
  do {
    let enforcedLimit = getEnforcedLimit(method)
    let limitMs =
      enforcedLimit.isFinite
      ? Int(min(max(0, enforcedLimit.rounded()), Double(Int32.max)))
      : Int(Int32.max) + 1
    if input.settings.smtEncoding.isRefuted, method.prover == "z3",
      let question = try await runOnProverStack({ encodeRefutation(try input.getShipped()) })
    {
      let refuted = try await solving.solve(
        SolveRequest(
          backend: backend, launch: launch, file: file, text: question,
          timeLimitMs: refutationLimitMs, rlimit: method.rlimit, signal: signal))
      // Z3 skips an assertion that it can't read and still answers.
      if refuted.output.trimmingCharacters(in: .whitespacesAndNewlines) == "sat" {
        return Attempted(
          attempt: .decided(
            method: method, verdict: .sat, ending: .complete, timeUsedMs: refuted.timeUsedMs,
            proof: nil, note: encoder.getNote?(refuted), errorOutput: refuted.errorOutput),
          failure: MethodFailure(reason: "\(method.prover) answered sat", isDecided: true))
      }
    }
    let decision = try await solving.solve(
      SolveRequest(
        backend: backend, launch: launch, file: file, text: text,
        timeLimitMs: limitMs, rlimit: method.rlimit, signal: signal))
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
    // Deviation from tlapm: it stores this as a failed proof, and skips the prover even once it can start.
    return Attempted(
      attempt: .error(method: method),
      failure: MethodFailure(
        reason: "\(method.prover) failed: \(try error.message)", isDecided: true))
  }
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
    return try getUnprovedReport(obligation, .failed, message)
  }
  let (methods, fingerprint) = try await runOnProverStack {
    let found = try findMethods(
      try getMethodObligation(obligation),
      run.settings.defaultMethods ?? defaultMethods)
    let methods = FindMethods(
      frontends: found.frontends,
      provers: found.provers.map { method in
        var adjusted = method
        adjusted.timeLimitMs *= run.settings.stretch
        return adjusted
      },
      isEnabledAxiomsSound: found.isEnabledAxiomsSound)
    let fingerprint = try getFingerprint(obligation, methods)
    return (methods, fingerprint)
  }
  let earlier = run.registerFingerprint(fingerprint.key, index)
  if let earlier { await earlier.value }
  let results = openObligationResults(
    ObligationResultsOptions(
      fingerprint: fingerprint,
      isFingerprinted: run.isFingerprinted(obligation),
      table: run.results,
      cache: run.cache))
  var attempts: [ProofAttempt] = []
  var failures: [MethodFailure] = []
  func provedReport(_ prover: String) throws -> (
    obligation: ProofObligation, attempts: [ProofAttempt]
  ) {
    (try makeProofObligation(obligation, .proved(prover: prover)), attempts)
  }
  func reuse(_ prior: ProofAttempt, _ shipped: String? = nil) {
    attempts.append(
      .reused(
        method: prior.method, isProved: isProvedAttempt(prior),
        reason: getFailureReason(prior), shipped: shipped ?? priorShipped(prior)))
  }
  func record(_ attempted: Attempted) {
    attempts.append(attempted.attempt)
    run.withResultsLock {
      results.add(attempted.attempt, attempted.failure?.reason)
    }
  }
  let firstPrior = run.withResultsLock { results.find(methods.provers[0]) }
  if let firstPrior, isProvedAttempt(firstPrior) {
    reuse(firstPrior)
    return try provedReport(firstPrior.method.prover)
  }
  let expanded: Sequent
  let isExpandedTrivial: Bool
  do {
    (expanded, isExpandedTrivial) = try await runOnProverStack {
      let expanded = try normalizeExpand(
        try getExpandedObligation(obligation), methods, onWarning)
      let trivial: Bool
      if case .support = obligation.kind {
        trivial = try isTrivial(expanded)
      } else {
        trivial = false
      }
      return (expanded, trivial)
    }
  } catch let error as TlaProverError {
    guard let prover = failingFrontends.first(where: { methods.frontends.has($0) }) else {
      throw error
    }
    let message = try error.message
    record(
      Attempted(
        attempt: .refused(method: Method(prover: prover, timeLimitMs: .infinity), reason: message),
        failure: nil))
    // tlapm's Prep.ship goes on with the obligation normalize_expand left, whose goal is FALSE.
    let (falsified, isFalsifiedTrivial) = try await runOnProverStack {
      let normalized = try normalizeSequent(try expandDefs(try obligation.sequent))
      let falsified = Sequent(context: normalized.context, active: Expr(.internal(.false)))
      let trivial: Bool
      if case .support = obligation.kind {
        trivial = try isTrivial(falsified)
      } else {
        trivial = false
      }
      return (falsified, trivial)
    }
    if isFalsifiedTrivial {
      return (try makeProofObligation(obligation, .trivial), attempts)
    }
    for (methodIndex, method) in methods.provers.enumerated() {
      let prior =
        methodIndex == 0 ? firstPrior : run.withResultsLock { results.find(method) }
      if let prior, isProvedAttempt(prior) {
        reuse(prior)
        return try provedReport(method.prover)
      }
      if let prior, getBudget(prior.method) >= getBudget(method) {
        let shipped =
          methods.frontends.has("expandenabled")
          ? try await runOnProverStack { "\(try formatObligation(falsified))\n" }
          : nil
        reuse(prior, shipped)
      }
    }
    return try getUnprovedReport(obligation, .failed, "\(prover) failed: \(message)", attempts)
  }
  let sequent = expanded
  if isExpandedTrivial {
    run.withResultsLock { results.addTrivial() }
    return (try makeProofObligation(obligation, .trivial), attempts)
  }
  let lazyShipped = LazyShipped { try shipFirstOrder(sequent, run.settings.isFlattened) }
  let solving = run.solving
  let cascade: Cascade<CascadeMethod, Attempted>? = solving.map { solving in
    openCascade(
      CascadeOptions(
        slots: run.slots,
        steps: methods.provers.map(CascadeMethod.init),
        shouldStart: { step in run.withResultsLock { results.find(step.method) == nil } },
        start: { step, signal in
          let base = BackendInput(
            obligation: obligation, sequent: sequent,
            getShipped: { try lazyShipped.get() },
            method: step.method, session: run.session, name: "", settings: run.settings,
            isHeaderOmitted: false, write: { _ in })
          return try await attemptMethod(base, solving, signal, run)
        }))
  }
  defer { cascade?.close() }
  for method in methods.provers {
    let prior = run.withResultsLock { results.find(method) }
    if let prior, isProvedAttempt(prior) {
      reuse(prior)
      return try provedReport(method.prover)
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
      return try getUnprovedReport(obligation, .failed, "the trivial method", attempts)
    }
    if method.prover == "fail" {
      failures.append(MethodFailure(reason: "the fail method", isDecided: true))
      continue
    }
    let attempted = try await cascade.run(CascadeMethod(method: method))
    record(attempted)
    if attempted.failure == nil {
      return try provedReport(method.prover)
    }
    if let failure = attempted.failure { failures.append(failure) }
  }
  return try getUnprovedReport(
    obligation,
    failures.contains(where: { $0.isDecided }) ? .failed : .unsupported,
    failures.map(\.reason).joined(separator: ", "), attempts)
}

private func getErrorReport(
  _ obligation: PrintedObligation, _ error: any Error, _ onWarning: Warn
) throws -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
  if let methodError = error as? TlaMethodError {
    let message = try methodError.message
    onWarning(
      ObligationWarning(
        text: "\(getLocusPrefix(methodError.locus))\(message)", channel: .toolbox, locus: nil))
    return try getUnprovedReport(obligation, .failed, message)
  }
  if let unsupported = error as? TlaUnsupportedError {
    return try getUnprovedReport(obligation, .unsupported, try unsupported.message)
  }
  if let proverError = error as? TlaProverError {
    return try getUnprovedReport(obligation, .failed, try proverError.message)
  }
  throw error
}

// Mutable items array is guarded by lock.
private final class WarningBox: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [ObligationWarning] = []

  func append(_ warning: ObligationWarning) {
    lock.lock()
    items.append(warning)
    lock.unlock()
  }

  func snapshot() -> [ObligationWarning] {
    lock.lock()
    defer { lock.unlock() }
    return items
  }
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
    session: EncodingSession(caseErrors: 0), results: options.results ?? ResultTable(),
    isFingerprinted: options.isFingerprinted ?? { _ in true },
    solving: solving, slots: createSlots(solving?.workers ?? 1), cache: cache,
    settings: settings)
  var tasks: [Task<ObligationProofReport, Error>] = []
  func reportSettled() async throws {
    while reports.count < tasks.count && !run.isRunning(reports.count) {
      try options.signal?.throwIfAborted()
      let report = try await tasks[reports.count].value
      reports.append(report)
      if let onReport = options.onReport {
        let obligation = obligations[reports.count - 1]
        try await runOnProverStack { onReport(report, obligation) }
      }
    }
  }
  do {
    for (index, obligation) in obligations.enumerated() {
      await run.slots.take(.obligation)
      try await reportSettled()
      try options.signal?.throwIfAborted()
      let warningBox = WarningBox()
      let onWarning: Warn = { warningBox.append($0) }
      let reportTask = Task<ObligationProofReport, Error> {
        let result: (obligation: ProofObligation, attempts: [ProofAttempt])
        do {
          // The text is kept, and every report reads it from a thread with a small stack.
          try await runOnProverStack { _ = try obligation.text }
          result = try await proveWithBackends(obligation, index, run, onWarning)
        } catch {
          result = try await runOnProverStack { try getErrorReport(obligation, error, onWarning) }
        }
        return ObligationProofReport(
          obligation: result.obligation, attempts: result.attempts, warnings: warningBox.snapshot())
      }
      tasks.append(reportTask)
      run.startRunning(index) {
        Task<Void, Never> {
          _ = await reportTask.result
          run.deleteRunning(index)
          run.slots.release()
        }
      }
    }
    await run.waitAllRunning()
    try await reportSettled()
  } catch {
    solving?.close()
    await run.waitAllRunning()
    throw error
  }
  solving?.close()
  await run.waitAllRunning()
  return reports
}

private func checkBackends(_ backends: [BackendLimit], _ solvers: SolverLookups) throws {
  if backends.isEmpty {
    throw TlaMissingBackendError("The list of backends is empty.")
  }
  for limit in backends {
    let backend = limit.name
    let lookup =
      backend == "smt"
      ? findSmtSolver(solvers)
      : (solvers[backend]
        ?? .missing(MissingSolver(solver: backend, executable: backend, searchPath: "")))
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
  let defaultMethods: [Method]?
  switch options.backends {
  case .none, .some(.tlapm): defaultMethods = nil
  case .some(.list(let backends)):
    defaultMethods = try backends.map(getBackendMethod)
  }
  let loadedModules = OrderedMap<String, String>()
  let results = try getObligations(
    [ObligationSource(file: "\(getModuleName(source)).tla", source: source)],
    { moduleName in
      let provided = options.loadModule?(moduleName)
      if let provided { loadedModules.set(moduleName, provided) }
      let loaded = provided ?? tlapmLibrary[moduleName]
      return loaded.map { ObligationSource(file: "\(moduleName).tla", source: $0) }
    }, ObligationOptions())
  let obligations = results.flatMap(\.obligations)
  let missingProofCount = results.reduce(0) { $0 + $1.summary.absent.count }
  let omittedProofCount = results.reduce(0) { $0 + $1.summary.omitted.count }
  if case .some(.tlapm) = options.backends {
    let rootName = getModuleName(source)
    loadedModules.set(rootName, source)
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
      defaultMethods: defaultMethods,
      smtEncoding: SmtEncoding(
        isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: options.isTyped,
        isRefuted: options.isTyped),
      workers: options.workers, signal: options.signal,
      onReport: { report, _ in options.onObligation?(report.obligation) },
      cacheDirectory: cacheDirectory))
  return ProveResult(
    obligations: reports.map(\.obligation), missingProofCount: missingProofCount,
    omittedProofCount: omittedProofCount)
}
