import Foundation

/// Checks a specification with depth-first iterative deepening, following TLC's
/// `DFIDModelChecker` and `DFIDWorker` ordering, state status bookkeeping, invariant and
/// deadlock detection.
final class DepthFirstChecker {
  private struct Entry {
    let state: State
    let fingerprint: UInt64
    let level: Int
  }

  private struct Stop: Error {
    let code: Int
  }

  private enum CheckerState {
    case searching, done, error
  }

  private static let done = 1
  private static let leveledBit = 2

  private let specification: Specification
  private let evaluator: Evaluator
  private let options: CheckOptions
  private let reporter: Reporter
  private let maxDepth: Int

  /// Maps a state fingerprint to its status bits. The low two bits hold DONE and the
  /// current level's "leveled" marker; the remaining bits hold the level where the
  /// fingerprint was first discovered.
  private var statuses: [UInt64: Int] = [:]
  private var fingerprintLevel = 1
  private var leveled = 0
  private var generatedCount = 0
  private var bucketCount = 1 << 16
  private var initialEntries: [Entry] = []
  private var stack: [Entry] = []
  private var checkerState = CheckerState.searching
  private var isMoreLevel = false
  private var continuedCode = 0
  private var failedInitialState: State?
  private var stateWriter: StateWriter?
  private var possibleStates: [UInt64: State] = [:]

  init(
    _ specification: Specification, _ options: CheckOptions, _ reporter: Reporter,
    maxDepth: Int = 1000
  ) {
    self.specification = specification
    evaluator = specification.evaluator
    self.options = options
    self.reporter = reporter
    self.maxDepth = maxDepth
    CheckSession.current.fingerprintState = { state in
      try specification.fingerprint(of: state, polynomialIndex: options.fingerprintPolynomial)
    }
  }

  /// Returns the TLC message code of the error found, or 0. Pass the result to
  /// `ExitStatus.get(for:)` for TLC's exit status.
  func run() -> Int {
    runWithLargeStack(session: CheckSession.current) {
      self.runBody()
    }
  }

  private func runBody() -> Int {
    if let path = options.dumpPath {
      var dump = StateDump(path: path)
      dump.dot = options.dumpIsDot
      dump.colorize = options.dumpDotColorize
      dump.actionLabels = options.dumpDotActionLabels
      dump.snapshot = options.dumpDotSnapshot
      dump.constrained = options.dumpDotConstrained
      dump.stuttering = options.dumpDotStuttering
      dump.strict = options.dumpDotStrict
      dump.isDiffTrace = options.diffTrace
      stateWriter = try? createStateWriter(
        dump: dump,
        writeFile: { path, data in try data.write(to: URL(fileURLWithPath: path)) },
        version: .master)
    }
    defer { try? stateWriter?.close() }
    CheckSession.current.checkerStarted = true
    if let code = checkAssumptions() { return code }
    CheckSession.current.level = 1
    do {
      try computeInitialStates()
    } catch let stop as Stop {
      return stop.code
    } catch {
      return reportInitialFailure(error)
    }
    reporter.report(
      Code.initGenerated4, .none, [String(generatedCount), String(initialEntries.count)])
    if specification.actions.isEmpty {
      reportSuccess()
      reportSummary()
      return 0
    }
    var isTerminated = false
    var isSucceeded = false
    var levelCode = Code.general
    var level = 2
    while level <= maxDepth {
      if isTerminated {
        if levelCode == 0 { isSucceeded = true }
        break
      }
      reporter.report(
        Code.progressStartStatsDfid, .none,
        [String(level), String(generatedCount), String(statuses.count)])
      fingerprintLevel += 1
      leveled = Self.leveledBit - leveled
      do {
        try searchLevel(upTo: level)
        levelCode = 0
      } catch let stop as Stop {
        levelCode = stop.code
        break
      } catch {
        levelCode = Code.general
        reporter.error(Code.general, [Self.describe(error)])
        break
      }
      isTerminated = checkerState == .error || !isMoreLevel
      level += 1
    }
    var postconditionCode = 0
    if levelCode == 0 {
      do {
        try specification.resolvePostconditions()
      } catch let error as ConfigError {
        reporter.error(error.code, error.parameters)
        reportSummary()
        return error.code
      } catch {
        reporter.error(Code.general, [Self.describe(error)])
        reportSummary()
        return Code.general
      }
      if let code = checkPostconditions() { postconditionCode = code }
    }
    let possibleCode = checkPossible()
    if isSucceeded && postconditionCode == 0 && continuedCode == 0 && possibleCode == nil {
      reportSuccess()
    }
    reportSummary()
    if levelCode != 0 { return levelCode }
    if postconditionCode != 0 { return postconditionCode }
    if continuedCode != 0 { return continuedCode }
    return possibleCode ?? 0
  }

  private func checkPossible() -> Int? {
    guard !specification.possibleChecks.isEmpty else { return nil }
    var counts: [Int] = []
    var failed: [(name: String, location: String)] = []
    for (name, action) in specification.possibleChecks {
      let count = possibleStates.values.filter { (try? holds(action, $0)) == true }.count
      counts.append(count)
      if count == 0 { failed.append((name, action.expression.location.description)) }
    }
    guard !failed.isEmpty else { return nil }
    reporter.line(
      "["
        + zip(specification.possibleChecks, counts).map { "\($0.0.name) |-> \($0.1)" }
        .joined(separator: ", ") + "]")
    for (name, location) in failed {
      reporter.error(Code.possibleUnwitnessed, [name, location])
    }
    return Code.possibleUnwitnessed
  }

  private func emit(_ code: Int, _ severity: Severity, _ body: String) {
    reporter.line(reporter.wrap(code, severity, body))
  }

  private func unexpectedHeader(_ cause: String, _ error: Error) -> String {
    let exception =
      error is TooManyPossibleStatesError
      || (error as? EvaluationError)?.code == Code.configUndefinedOrNoOperator
      ? "java.lang.RuntimeException" : "tlc2.tool.EvalException"
    let message =
      error is TooManyPossibleStatesError
      ? "\(Code.tooMnyPossibleStates):0 \(reporter.format(Code.tooMnyPossibleStates, []))"
      : Self.describe(error)
    return "TLC threw an unexpected exception.\n"
      + "This was probably caused by an error in the spec or model.\n"
      + "The error occurred when TLC was computing \(cause).\n"
      + "The exception was a \(exception)\n"
      + ":\n\(message)"
  }

  private func nestedExpressionsText() -> String {
    var previous: Location?
    var lines: [String] = []
    for location in evaluator.reportedTrace where location != previous {
      lines.append("\(lines.count). \(location.stackDescription)")
      previous = location
    }
    return "The error occurred when TLC was evaluating the nested\n"
      + "expressions at the following positions:\n" + lines.joined(separator: "\n")
  }

  private func failNextState(
    _ error: Error, depth: Int, successor: State?, stopCode: Int
  ) -> Stop {
    if error is StackOverflow {
      emit(
        Code.systemStackOverflow, .error,
        """
        This was a Java StackOverflowError. It was probably the result
        of an incorrect recursive function definition that caused TLC to enter
        an infinite loop when trying to compute the function or its application
        to an element in its putative domain.
        """)
      reportTrace(code: Code.systemStackOverflow, depth: depth, successor: successor)
      return Stop(code: Code.systemStackOverflow)
    }
    emit(Code.general, .error, unexpectedHeader("the set of next states", error))
    reportTrace(code: Code.general, depth: depth, successor: successor)
    if !(error is TooManyPossibleStatesError) {
      emit(Code.nestedExpression, .error, nestedExpressionsText())
    }
    return Stop(code: stopCode)
  }

  // MARK: Assumptions and postconditions

  private func checkAssumptions() -> Int? {
    for assumption in specification.module.assumptions where !assumption.isAxiom {
      let location = assumption.expression.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(assumption.expression, nil, nil, nil) { _ in
          EvaluationError(Code.expectedValue, ["boolean", location])
        }
        guard isTrue else {
          reporter.error(Code.assumptionFalse, [location])
          return Code.assumptionFalse
        }
      } catch {
        reporter.error(Code.assumptionEvaluationError, [location, Self.describe(error)])
        return Code.assumptionEvaluationError
      }
    }
    return nil
  }

  private func checkPostconditions() -> Int? {
    let session = CheckSession.current
    let savedLevel = session.level
    session.level = 0
    defer { session.level = savedLevel }
    session.tlcLevel = 0
    session.tlcDistinct = Int32(statuses.count)
    session.tlcGenerated = Int32(generatedCount)
    session.tlcQueue = 0
    session.tlcDiameter = 0
    if let missing = specification.missingPostconditions.first {
      reporter.unexpectedRuntimeError(
        "Could not find operator: \(missing.operator) in module: \(missing.module)")
      return 255
    }
    for condition in specification.postconditions {
      let location = condition.body.location.description
      do {
        let isTrue = try evaluator.evaluateBoolean(condition.body, nil, nil, nil) { _ in
          EvaluationError(Code.expectedValue, ["boolean", location])
        }
        guard !isTrue else { continue }
        reporter.error(Code.postconditionFalse, [condition.name, location])
        return Code.postconditionFalse
      } catch {
        reporter.error(
          Code.postconditionEvaluationError, [condition.name, location, Self.describe(error)])
        return Code.postconditionEvaluationError
      }
    }
    return nil
  }

  private static let stackOverflowMessage = """
    This was a Java StackOverflowError. It was probably the result
    of an incorrect recursive function definition that caused TLC to enter
    an infinite loop when trying to compute the function or its application
    to an element in its putative domain.
    """

  private static func describe(_ error: Error) -> String {
    (error as? EvaluationError)?.message ?? stackOverflowMessage
  }

  private func describe(_ state: State) -> String {
    let variables = specification.module.variables
    let prefix = variables.count == 1 ? "" : "/\\ "
    return variables.map { variable in
      "\(prefix)\(variable.name) = \(state[variable]?.printed ?? "null")\n"
    }.joined()
  }

  private func holds(_ action: Action, _ state: State, _ next: State? = nil) throws -> Bool {
    try evaluator.evaluateBoolean(
      action.expression, action.context, state, next ?? State(count: state.values.count)
    ) { _ in
      EvaluationError(Code.expectedValue, ["boolean", action.expression.booleanErrorMessageDescription])
    }
  }

  private func satisfiesConstraints(_ state: State) throws -> Bool {
    try specification.constraints.allSatisfy { try holds(Action($0.body, nil, $0), state) }
  }

  private func satisfiesConstraints(_ successor: State, from current: State) throws -> Bool {
    guard try satisfiesConstraints(successor) else { return false }
    return try specification.actionConstraints.allSatisfy {
      try holds(Action($0.body, nil, $0), current, successor)
    }
  }

  // MARK: Initial states

  private func computeInitialStates(forcesChecks: Bool = false) throws {
    var states: [State] = []
    try evaluator.forEachInitialState(
      specification.initial, variableCount: specification.module.variables.count
    ) { state in
      if states.count == SetBound.value { throw TooManyPossibleStatesError() }
      states.append(state)
      return true
    }
    generatedCount = states.count
    for state in states {
      failedInitialState = state
      try addInitialState(state, forcesChecks: forcesChecks)
      failedInitialState = nil
    }
  }

  private func addInitialState(_ state: State, forcesChecks: Bool) throws {
    guard state.isComplete else {
      reporter.error(Code.stateNotCompletelySpecifiedInitial, [describe(state)])
      throw Stop(code: Code.stateNotCompletelySpecifiedInitial)
    }
    let isInModel = try satisfiesConstraints(state)
    if isInModel {
      let fingerprint = try specification.fingerprint(of: state)
      let status = setStatus(fingerprint, 0)
      possibleStates[fingerprint] = state
      if status == 0 {
        initialEntries.append(Entry(state: state, fingerprint: fingerprint, level: 1))
        try stateWriter?.writeInitialState(
          graphState(state, fingerprint: fingerprint, level: 1))
      } else if !forcesChecks {
        return
      }
    }
    for (name, invariant) in specification.invariants {
      let violated: Bool
      do {
        violated = try !holds(invariant, state)
      } catch {
        emit(
          Code.initialState, .error,
          "While working on the initial state:\n" + describe(state))
        reporter.line(Self.describe(error))
        reportSummary()
        throw Stop(code: Code.nestedExpression)
      }
      guard violated else { continue }
      reporter.error(Code.invariantViolatedInitial, [name, describe(state)])
      if options.continuesAfterViolation {
        continuedCode = Code.invariantViolatedInitial
        continue
      }
      throw Stop(code: Code.invariantViolatedInitial)
    }
    for (name, property) in specification.impliedInitials {
      guard try !holds(property, state) else { continue }
      reporter.error(Code.propertyViolatedInitial, [name, describe(state)])
      throw Stop(code: Code.propertyViolatedInitial)
    }
  }

  private func reportInitialFailure(_ error: Error) -> Int {
    generatedCount = 0
    initialEntries.removeAll()
    statuses.removeAll()
    emit(Code.general, .error, unexpectedHeader("initial states", error))
    emit(
      Code.nestedExpression, .error,
      "The error occurred when TLC was evaluating the nested\n"
        + "expressions at the following positions:\n"
        + "tlc2.tool.impl.FastTool@10000000")
    reportSummary()
    return Code.nestedExpression
  }

  // MARK: Fingerprint status

  private func setStatus(_ fingerprint: UInt64, _ status: Int) -> Int {
    if let old = statuses[fingerprint] {
      statuses[fingerprint] = old | status
      return old
    }
    if statuses.count >= bucketCount * 20 { bucketCount *= 2 }
    statuses[fingerprint] = (fingerprintLevel << 2) | leveled | status
    return 0
  }

  private func getStatus(_ fingerprint: UInt64) -> Int {
    statuses[fingerprint] ?? 0
  }

  private func isCompleted(_ status: Int) -> Bool {
    (status & Self.leveledBit) == leveled || (status & Self.done) == Self.done
  }

  private func isLeafStatus(_ status: Int) -> Bool {
    status == 0 || (status >> 2) == fingerprintLevel
  }

  // MARK: Deepening levels

  private func searchLevel(upTo toLevel: Int) throws {
    var initials = initialEntries
    checkerState = .searching
    isMoreLevel = false
    var stackLevel = 0
    while checkerState == .searching {
      while !initials.isEmpty && isCompleted(getStatus(initials[0].fingerprint)) {
        initials[0] = initials[initials.count - 1]
        initials.removeLast()
      }
      if initials.isEmpty {
        checkerState = .done
        return
      }
      if stack.isEmpty {
        stack = [initials[0]]
      } else {
        stack[0] = initials[0]
      }
      var initialSuccessors: [Entry] = []
      let isInitialLeaf = toLevel < 2
      let isInitialNoLeaf = try expandState(
        depth: 0, entry: initials[0], isLeaf: isInitialLeaf, successors: &initialSuccessors)
      if !isInitialNoLeaf { isMoreLevel = true }
      stackLevel = 1
      var successorsAtLevel = [initialSuccessors]
      while !isInitialLeaf {
        if stackLevel - 1 >= successorsAtLevel.count {
          successorsAtLevel.append([])
        }
        if !hasNext(&successorsAtLevel[stackLevel - 1], level: stackLevel) {
          let entry = stack[stackLevel - 1]
          statuses[entry.fingerprint] =
            (getStatus(entry.fingerprint) & ~Self.leveledBit) | leveled
          if stackLevel == 1 { break }
          stackLevel -= 1
          continue
        }
        let nextEntry = successorsAtLevel[stackLevel - 1][0]
        if stackLevel < stack.count {
          stack[stackLevel] = nextEntry
        } else {
          stack.append(nextEntry)
        }
        while successorsAtLevel.count <= stackLevel { successorsAtLevel.append([]) }
        successorsAtLevel[stackLevel] = []
        let isLeaf = stackLevel >= toLevel - 1
        var levelSuccessors: [Entry] = []
        let isNoLeaf = try expandState(
          depth: stackLevel, entry: stack[stackLevel], isLeaf: isLeaf,
          successors: &levelSuccessors)
        successorsAtLevel[stackLevel] = levelSuccessors
        if !isNoLeaf { isMoreLevel = true }
        stackLevel += 1
        if isLeaf { break }
      }
    }
  }

  private func hasNext(_ successors: inout [Entry], level: Int) -> Bool {
    while !successors.isEmpty {
      let status = getStatus(successors[0].fingerprint)
      if !isCompleted(status) && level < (status >> 2) {
        return true
      }
      successors[0] = successors[successors.count - 1]
      successors.removeLast()
    }
    return false
  }

  // MARK: Expanding a state

  private func expandState(
    depth: Int, entry: Entry, isLeaf: Bool, successors: inout [Entry]
  ) throws -> Bool {
    let state = entry.state
    var isDeadlocked = true
    var isAllDone = true
    var isNoLeaf = true
    let wasTracing = evaluator.isTracing
    evaluator.isTracing = true
    let savedLevel = evaluator.traceLevel
    let savedSessionLevel = CheckSession.current.level
    evaluator.traceLevel = depth + 1
    CheckSession.current.level = depth + 1
    defer {
      if !wasTracing { evaluator.isTracing = false }
      evaluator.traceLevel = savedLevel
      CheckSession.current.level = savedSessionLevel
    }
    var expandedCount = 0
    for action in specification.actions {
      var states: [State] = []
      do {
        try evaluator.forEachSuccessor(of: state, action) { next in
          if expandedCount == SetBound.value { throw TooManyPossibleStatesError() }
          expandedCount += 1
          states.append(next)
          return true
        }
      } catch {
        throw failNextState(error, depth: depth, successor: nil, stopCode: Code.general)
      }
      generatedCount += states.count
      if !states.isEmpty { isDeadlocked = false }
      var incomplete: State?
      for successor in states where !successor.isComplete {
        if incomplete == nil { incomplete = successor }
      }
      for successor in states where successor.isComplete {
        var isInModel = false
        do {
          isInModel = try satisfiesConstraints(successor, from: state)
          if isInModel {
            for (_, possible) in specification.possibleChecks {
              if specification.isStateLevel(possible) {
                _ = try evaluator.withOwnTrace({ try holds(possible, successor) })
              } else {
                _ = try evaluator.withOwnTrace({ try holds(possible, state, successor) })
              }
            }
          }
        } catch {
          throw failNextState(error, depth: depth, successor: nil, stopCode: Code.general)
        }
        let status: Int
        if isInModel {
          let fingerprint: UInt64
          do {
            fingerprint = try specification.fingerprint(of: successor)
          } catch {
            throw failNextState(error, depth: depth, successor: nil, stopCode: Code.general)
          }
          status = setStatus(fingerprint, 0)
          possibleStates[fingerprint] = successor
          try stateWriter?.writeUnlabeledSuccessor(
            graphState(entry.state, fingerprint: entry.fingerprint, level: entry.level),
            graphState(successor, fingerprint: fingerprint, level: depth + 2),
            isSeen: (status & Self.done) == Self.done)
          if (status & Self.done) != Self.done { isAllDone = false }
          if isLeafStatus(status) { isNoLeaf = false }
          if !isCompleted(status) {
            successors.append(Entry(state: successor, fingerprint: fingerprint, level: depth + 2))
          }
        } else {
          status = 0
        }
        try checkSuccessor(
          state, successor, isNew: isInModel ? status == 0 : true, depth: depth,
          successorCount: states.count)
      }
      if let incomplete {
        reportIncomplete(incomplete, action)
        reportTrace(
          code: Code.stateNotCompletelySpecifiedNext, depth: depth, successor: incomplete)
        throw Stop(code: Code.stateNotCompletelySpecifiedNext)
      }
    }
    if isDeadlocked && options.checksDeadlock {
      reporter.error(Code.deadlockReached)
      reportTrace(code: Code.deadlockReached, depth: depth, successor: nil)
      throw Stop(code: Code.deadlockReached)
    }
    if isAllDone || (isLeaf && isNoLeaf) {
      _ = setStatus(entry.fingerprint, Self.done)
    }
    return isNoLeaf
  }

  private func graphRecord(for state: State) -> GraphRecord {
    specification.module.variables.map { ($0.name, state[$0]) }
  }

  private func graphAlias(for state: State) -> GraphRecord? {
    guard let alias = specification.alias,
      let value = try? evaluator.evaluate(alias.body, nil, state, nil, []),
      let record = try? value.toRecord()
    else { return nil }
    record.normalize()
    guard !record.names.isEmpty else { return nil }
    return zip(record.names, record.values).map { ($0.text, $1) }
  }

  private func graphState(_ state: State, fingerprint: UInt64, level: Int) -> GraphState {
    GraphState(
      level: level, getFingerprint: { fingerprint },
      getRecord: { self.graphRecord(for: state) },
      getAlias: { self.graphAlias(for: state) })
  }

  private func checkSuccessor(
    _ state: State, _ successor: State, isNew: Bool, depth: Int, successorCount: Int
  ) throws {
    let savedLevel = CheckSession.current.level
    CheckSession.current.level = depth + 2
    defer { CheckSession.current.level = savedLevel }
    if isNew {
      for (name, invariant) in specification.invariants {
        let violated: Bool
        do {
          violated = try !holds(invariant, successor)
        } catch {
          generatedCount += successorCount
          reporter.error(Code.invariantEvaluationFailed, [name])
          reportTrace(code: Code.invariantEvaluationFailed, depth: depth, successor: successor)
          throw Stop(code: Code.invariantEvaluationFailed)
        }
        guard violated else { continue }
        reporter.error(Code.invariantViolatedBehavior, [name])
        reportTrace(code: Code.invariantViolatedBehavior, depth: depth, successor: successor)
        if options.continuesAfterViolation {
          continuedCode = Code.invariantViolatedBehavior
          continue
        }
        throw Stop(code: Code.invariantViolatedBehavior)
      }
    }
    for (name, property) in specification.impliedActions {
      let violated: Bool
      do {
        violated = try !holds(property, state, successor)
      } catch {
        generatedCount += successorCount
        reporter.error(Code.actionPropertyEvaluationFailed, [name])
        reportTrace(
          code: Code.actionPropertyEvaluationFailed, depth: depth, successor: successor)
        emit(Code.nestedExpression, .error, nestedExpressionsText())
        throw Stop(code: Code.actionPropertyEvaluationFailed)
      }
      guard violated else { continue }
      reporter.error(Code.actionPropertyViolatedBehavior, [name])
      reportTrace(code: Code.actionPropertyViolatedBehavior, depth: depth, successor: successor)
      if options.continuesAfterViolation {
        continuedCode = Code.actionPropertyViolatedBehavior
        continue
      }
      throw Stop(code: Code.actionPropertyViolatedBehavior)
    }
  }

  private func reportIncomplete(_ state: State, _ action: Action) {
    let missing = specification.module.variables.filter { state[$0] == nil }.map(\.name)
    let verb = missing.count > 1 ? "s are" : " is"
    var parameters = [verb, missing.joined(separator: ", ")]
    if specification.actions.count > 1 {
      parameters.insert(action.definition?.name ?? "Action", at: 0)
    }
    reporter.error(Code.stateNotCompletelySpecifiedNext, parameters)
  }

  private func reportTrace(code: Int, depth: Int, successor: State?) {
    reporter.error(Code.behaviorUpToThisPoint)
    var states: [State] = []
    if depth < stack.count {
      states.append(contentsOf: stack.prefix(depth + 1).map(\.state))
    }
    if let successor { states.append(successor) }
    let isInvariant = code == Code.invariantViolatedBehavior
    for (index, state) in states.enumerated() {
      if isInvariant {
        reporter.report(Code.statePrint2, .state, [String(index + 1), "", describe(state)])
      } else {
        reporter.report(Code.statePrint1, .state, [String(index + 1), describe(state)])
      }
    }
    writeTraceSpecFile(
      states: states, specification: specification, options: options, reporter: reporter)
  }

  // MARK: Output

  private func reportSuccess() {
    let distinct = Double(statuses.count)
    let optimistic = distinct * (Double(generatedCount) - distinct) / 18_446_744_073_709_551_616
    let actual =
      statuses.isEmpty && generatedCount == 0 ? "0.0" : actualProbability(fingerprintDistance())
    let value =
      "val = \(formatProbability(optimistic))"
      + "\n  based on the actual fingerprints:  val = \(actual)"
    reporter.report(Code.success, .none, [value])
  }

  private func reportSummary() {
    if reporter.isToolMode {
      reporter.report(
        Code.progressStatsDepthFirst, .none,
        [String(generatedCount), String(statuses.count)])
    }
    reporter.report(
      Code.statsDfid, .none, [String(generatedCount), String(statuses.count)])
  }

  private func divideScaledPowerOfTen(
    _ distance: UInt64, _ exponent: Int
  ) -> (quotient: UInt64, remainder: UInt64) {
    var quotient: UInt64 = 0
    var remainder: UInt64 = 0
    for index in 0...exponent {
      let digit: UInt64 = index == 0 ? 1 : 0
      let product = remainder.multipliedFullWidth(by: 10)
      var low = product.low
      var high = product.high
      let added = low.addingReportingOverflow(digit)
      low = added.partialValue
      if added.overflow { high += 1 }
      let division = distance.dividingFullWidth((high: high, low: low))
      quotient = quotient * 10 + division.quotient
      remainder = division.remainder
    }
    return (quotient, remainder)
  }

  private func formatProbability(_ value: Double) -> String {
    if value == 0 { return "0.0" }
    let magnitude = abs(value)
    if magnitude >= 1e-3 && magnitude < 1e7 {
      let text = String(value)
      return text.contains(".") ? text : text + ".0"
    }
    let raw = String(format: "%.15e", value)
    let parts = raw.split(separator: "e")
    var digits: [Int] = []
    for character in parts[0] where character.isNumber {
      digits.append(Int(String(character))!)
      if digits.count == 3 { break }
    }
    while digits.count < 3 { digits.append(0) }
    var first = digits[0]
    var second = digits[1]
    if digits[2] >= 5 {
      second += 1
      if second == 10 {
        second = 0
        first += 1
      }
    }
    let exponent = parts.count > 1 ? parts[1].replacingOccurrences(of: "+", with: "") : "0"
    return "\(first).\(second)E\(exponent)"
  }

  private func fingerprintDistance() -> UInt64 {
    let fingerprints = Array(statuses.keys)
    if fingerprints.isEmpty { return 0 }
    let longMax = UInt64(Int64.max)
    var minimum = longMax
    let signed = fingerprints.map { Int64(bitPattern: $0) }.sorted()
    if signed.count > 1 {
      for index in 1..<signed.count {
        let (difference, overflow) = signed[index].subtractingReportingOverflow(signed[index - 1])
        if !overflow {
          let gap = UInt64(difference)
          if gap <= longMax && gap < minimum { minimum = gap }
        }
      }
    }
    var ranges: [UInt64: (min: Int64, max: Int64)] = [:]
    for fingerprint in fingerprints {
      let bucket = fingerprint & UInt64(bucketCount - 1)
      let value = Int64(bitPattern: fingerprint)
      if var range = ranges[bucket] {
        if value < range.min { range.min = value }
        if value > range.max { range.max = value }
        ranges[bucket] = range
      } else {
        ranges[bucket] = (value, value)
      }
    }
    for range in ranges.values {
      let difference = UInt64(bitPattern: range.max) &- UInt64(bitPattern: range.min)
      if difference > longMax {
        let wrap = UInt64(0) &- difference
        if wrap < minimum { minimum = wrap }
      }
    }
    return minimum
  }

  private func actualProbability(_ distance: UInt64) -> String {
    if distance == 0 { return "0.0" }
    let digits = String(distance).count
    let division = divideScaledPowerOfTen(distance, digits + 1)
    let rounded = division.quotient + (division.remainder >= distance - division.remainder ? 1 : 0)
    let text = String(rounded)
    let mantissa: String
    let exponent: Int
    if text.count == 1 {
      mantissa = "\(text).0"
      exponent = -(digits + 1)
    } else {
      let first = text[text.startIndex]
      let second = text[text.index(after: text.startIndex)]
      mantissa = "\(first).\(second)"
      exponent = -(digits + 1) + (text.count - 1)
    }
    return "\(mantissa)E\(exponent)"
  }
}
