/// tla-ts src/check-trace.ts

private struct FoundPositionAction {
  var action: SpecAction?
  var state: ValueArray?
  var isMissed: Bool
  var error: TlaEvaluationError?
}

private struct PrintedViewInfo {
  var rebuilt: [OutputLine]
  var printed: [OutputLine]
  var error: TlaEvaluationError?
}

private struct TracedActionEntry {
  var result: FoundPositionAction
  var lines: [OutputLine]
  var aliased: (result: StateRecord, lines: [OutputLine])?
  var view: PrintedViewInfo?
}

private func hasRecordField(_ record: StateRecord, _ name: String) -> Bool {
  record.names.contains { $0.text == name }
}

private func getRecordField(_ record: StateRecord, _ name: String) -> Value? {
  guard let index = record.names.firstIndex(where: { $0.text == name }) else { return nil }
  return record.values[index]
}

extension TraceBuilder {
  func toTrace(
    _ initialSteps: [Successor], _ path: [Int], _ traceOptions: TraceOptions = TraceOptions()
  ) throws -> Behavior {
    var steps = initialSteps
    let states = context.states()
    let alias = config.alias
    let known = traceOptions.known ?? 1
    let loopStart = traceOptions.loopStart
    let rebuilt = is174 && loopStart != nil ? loopStart! + 1 : steps.count - known
    let isRuntimePure = isTraceRuntimePure()
    let isRebuiltAgain =
      known > 0 && !is174 && traceOptions.isPrintedOnly != true && steps.count > 1
    func reseedRandom() throws {
      if config.view == nil {
        try runtime.reseedRandom()
      } else {
        _ = try runtime.getRandom()
      }
    }
    // Under -continue, TLC skips setErrState, which clears the current state, so RandomEnumerableValues reseeds from that state as ConcurrentTLCTrace#getTrace swaps generators before and after its loop.
    let isCurrentReseeded = traceOptions.isCurrentKept == true && rebuilt > 0 && !is174
    var initialOutput: [OutputLine] = []
    if rebuilt > 0 && !(isRuntimePure && !isCurrentReseeded) {
      if isCurrentReseeded {
        initialOutput.append(contentsOf: try context.output.captureOutput(reseedRandom).lines)
      }
      try runtime.runWithNewRandom {
        let initialLines = try context.output.captureOutput {
          _ = try rebuildInitialState(
            path[0], traceOptions.isCurrentKept == true ? runtime.getCurrentState() : nil)
        }.lines
        initialOutput.append(contentsOf: initialLines)
        if isCurrentReseeded && rebuilt == 1 {
          initialOutput.append(contentsOf: try context.output.captureOutput(reseedRandom).lines)
        }
      }
    }
    let last = steps.count - 1
    let foundState = steps[last].state
    let isPrintFingerprinted =
      known > 0 && !is174 && (last > 0 || traceOptions.incomplete != nil)

    func findPositionAction(
      _ position: Int, _ stepSearch: PositionSearch = PositionSearch()
    ) throws -> (result: FoundPositionAction, lines: [OutputLine]) {
      let isSuccessor = known == 2 && position == last
      let isHeld = stepSearch.isHeld ?? isSuccessor
      let printedState = traceOptions.isSearchPath == true ? steps[position].state : nil
      if position == 0 || steps[position].action == "Stuttering" {
        return (
          FoundPositionAction(action: nil, state: nil, isMissed: false, error: nil), []
        )
      }
      return try context.output.captureOutput {
        let source = path[position - 1]
        let held = isSuccessor ? foundState : states[path[position]]
        func findAction(_ stateObject: AnyObject?) throws -> (
          action: SpecAction?, state: ValueArray?
        ) {
          try findStepAction(
            source,
            // TLC's TLCTrace#printTrace rebuilds the violating step from the search's own state, not from the state it rebuilt and printed before it.
            isSuccessor ? states[source] : steps[position - 1].state,
            position,
            isHeld ? held : context.fingerprintStates.items[path[position]],
            StepSearch(isHeld: isHeld, stateObject: stateObject, printedState: printedState))
        }
        do {
          let found = try findAction(stepSearch.drawnFrom ?? stepSearch.stateObject)
          let isMissed = found.action == nil && stepSearch.drawnFrom != nil
          // Deviation from TLC: when TLCTrace#printTrace and Worker#doPostCondition draw on and miss the step, printTrace leaks a NullPointerException or reports a bug(4) or bug(5), and doPostCondition skips the postcondition.
          let isRedrawn = isMissed && stepSearch.isMissKept != true
          let step = isRedrawn ? try runtime.runWithNewRandom { try findAction(nil) } : found
          return FoundPositionAction(
            action: step.action, state: step.state, isMissed: isMissed, error: nil)
        } catch let error as TlaEvaluationError {
          let isKept = traceOptions.isRebuildFailureKept == true && isSuccessor
          if !isKept { throw error }
          return FoundPositionAction(action: nil, state: nil, isMissed: false, error: error)
        }
      }
    }

    // TLC's TLCTrace#printTrace evaluates each ALIAS on a new state object, except on the search's own initial state for an error in the first step, and rebuilds the step after getTrace's prefix from the prefix's last object.
    let stateObjects: [AnyObject] = steps.enumerated().map { position, step in
      known == 2 && last == 1 && position == 0 ? step.state as AnyObject : StateObjectToken()
    }
    let rebuiltObjects: [AnyObject] = steps.map { _ in StateObjectToken() }
    // TLC's TLCTrace#printTrace rebuilds the step to a known successor from the state object the search found it in, so it draws on from where the search stopped unless a rebuilt state drew since.
    func getTraceDrawnFrom(_ position: Int) -> AnyObject? {
      if known == 2 && position == last && !is174 {
        return position > 0 ? states[path[position - 1]] : nil
      }
      if position == rebuilt && alias != nil {
        return position > 0 ? stateObjects[position - 1] : nil
      }
      return nil
    }
    let isUnconstrainedAtRuntime = !search.isConstrained || !context.hasExcludedState()
    var lastStateFingerprintChecked = false
    var lastStateFingerprintClean = false
    func isLastStateFingerprintClean() throws -> Bool {
      if !lastStateFingerprintChecked {
        lastStateFingerprintChecked = true
        let state = steps[last].state
        var clean = true
        for index in 0..<state.length {
          if try getFingerprintError(state[index]) != nil {
            clean = false
            break
          }
        }
        lastStateFingerprintClean = clean
      }
      return lastStateFingerprintClean
    }
    let canSkipActionSearch =
      isRuntimePure && isUnconstrainedAtRuntime && known > 0 && traceOptions.incomplete == nil
    func toKnownStep(
      _ position: Int, _ action: SpecAction
    ) -> (result: FoundPositionAction, lines: [OutputLine]) {
      (
        FoundPositionAction(
          action: action, state: steps[position].state, isMissed: false, error: nil),
        []
      )
    }
    func findTraceAction(_ position: Int) throws -> (
      result: FoundPositionAction, lines: [OutputLine]
    ) {
      let parents = context.parents()
      let stepActions = context.stepActions()
      if options.isTakenStepTraced == true, position > 0, position < path.count,
        parents[path[position]] == path[position - 1],
        let taken = stepActions[path[position]]
      {
        return toKnownStep(position, taken)
      }
      if canSkipActionSearch && position > 0 && steps[position].action != "Stuttering" {
        if position < last {
          if let resolved = resolvePureStepAction(
            stepActions[path[position]], steps[position].action)
          {
            return toKnownStep(position, resolved)
          }
        } else if position == last && known == 2 && alias != nil
          && traceOptions.isSuccessorWritten == true
        {
          if let resolved = resolvePureStepAction(traceOptions.specAction, steps[last].action),
            try isLastStateFingerprintClean()
          {
            return toKnownStep(position, resolved)
          }
        }
      }
      return try findPositionAction(
        position,
        PositionSearch(
          stateObject: position > 0 ? rebuiltObjects[position - 1] : nil,
          drawnFrom: getTraceDrawnFrom(position)))
    }
    func getAlias(
      _ name: String, _ position: Int, _ stateObject: AnyObject, _ isPathRebuilt: Bool = false
    ) throws -> (result: StateRecord, lines: [OutputLine]) {
      let nextState =
        (position + 1 < steps.count ? steps[position + 1].state : nil)
        ?? traceOptions.incomplete
        ?? steps[loopStart ?? position].state
      return try runAtState(steps[position].state, position + 1) {
        try runtime.runWithStateObject(stateObject) {
          try getAliasState(
            name, steps[position].state, nextState, position + 1,
            // Deviation from TLC: printTrace gives ALIAS an empty Trace, or one without the lasso's prefix.
            {
              if isPathRebuilt && position > 0 {
                try self.rebuildPath(path[position - 1], steps[position].state)
              }
              return Array(steps.prefix(position + 1).map(\.state))
            },
            traceOptions.aliasEnvironment)
        }
      }
    }
    let loopPosition = loopStart ?? 0
    let isLasso = known == 0 && !is174
    let rebuiltFirst = isLasso ? loopPosition + 1 : rebuilt
    let aliasLag = isLasso ? 1 : 0
    let isAliasedInTurn = (known > 0 || isLasso) && alias != nil
    // TLC's RandomEnumerableValues reseeds each generator TLCTrace#getTrace swaps for the state object TLC has current, unless it last drew for that object, and fingerprints the state, which evaluates the VIEW.
    func getReseedOutput(
      _ position: Int, _ stateObject: AnyObject, _ state: ValueArray? = nil
    ) throws -> [OutputLine] {
      let target = state ?? steps[position].state
      return try runtime.runWithStateObject(stateObject) {
        var lines: [OutputLine] = []
        if config.view == nil {
          lines.append(contentsOf: try getStateFingerprint(target, position + 1).lines)
        }
        lines.append(contentsOf: try captureAtState(target, position + 1, reseedRandom).lines)
        return lines
      }
    }
    let prefix = try runtime.runWithNewRandom {
      () throws -> (
        actions: [(result: FoundPositionAction, lines: [OutputLine])],
        seedOutput: [OutputLine]
      ) in
      var actions: [(result: FoundPositionAction, lines: [OutputLine])] = []
      for position in 0..<rebuiltFirst {
        actions.append(try findTraceAction(position))
      }
      let seedOutput =
        isPrintFingerprinted && rebuilt > 1
        ? try getReseedOutput(rebuilt - 2, rebuiltObjects[rebuilt - 2]) : []
      return (actions, seedOutput)
    }
    let prefixActions = prefix.actions
    let isFormatted = !path.isEmpty && !isRuntimePure && !is174 && options.isViewPrinted != true
    let isRecorded = isFormatted && (config.view != nil || alias != nil)
    var printedRecords = [StateRecord?](repeating: nil, count: steps.count)
    var printedTexts = [String?](repeating: nil, count: steps.count)
    var isUnprinted = false
    func printState(
      _ position: Int, _ aliased: StateRecord?
    ) throws -> (result: TlaEvaluationError?, lines: [OutputLine]) {
      guard isFormatted else { return (nil, []) }
      let state = steps[position].state
      let record = try aliased ?? search.toRecord(state)
      printedRecords[position] = record
      let isDiffed = options.isDiffTrace == true && position > 0 && (isLasso || position < last)
      var text: String?
      let formatted = try captureAtState(state, position + 1) { () -> TlaEvaluationError? in
        do {
          let previous = isDiffed ? printedRecords[position - 1] : nil
          let diffBase = try previous.map { try getDiffBase(record, $0) }
          text = try formatState(record, diffBase)
          return nil
        } catch let error as TlaEvaluationError {
          isUnprinted = true
          return error
        }
      }
      if coverage != nil || !formatted.lines.isEmpty { printedTexts[position] = text }
      return formatted
    }
    // Deviation from TLC: MCState formats the state itself, also when StatePrinter prints its ALIAS, so a value that TLC can't print ends the trace of an ALIAS that leaves it out.
    func getRecordedOutput(_ position: Int) throws -> [OutputLine] {
      guard isRecorded && !isUnprinted else { return [] }
      let state = steps[position].state
      return try captureAtState(state, position + 1) {
        do {
          try formatValues(state)
        } catch is TlaEvaluationError {
        }
      }.lines
    }
    // TLC's StatePrinter fingerprints the state it prints. With an ALIAS, that state binds each variable to the alias's field of its name, and StatePrinter skips it unless the fields name every variable.
    func getPrintedFingerprint(
      _ position: Int, _ aliased: StateRecord?
    ) throws -> (error: TlaEvaluationError?, lines: [OutputLine]) {
      let state = steps[position].state
      let printedState: ValueArray
      if let aliased {
        printedState = ValueArray.unassignedState(environment.variables.count)
        for (variableIndex, name) in environment.variables.enumerated() {
          printedState.setAssigned(variableIndex, getRecordField(aliased, name))
        }
        // TLC's StatePrinter formats each state before it fingerprints it, which sorts its records in place.
        for fieldIndex in 0..<aliased.values.count {
          aliased.values[fieldIndex] = getPrintedCopy(aliased.values[fieldIndex])
        }
      } else {
        printedState = state
      }
      if isLasso { return (nil, []) }
      let formatted = try printState(position, aliased)
      if let error = formatted.result { return (error, formatted.lines) }
      let isFingerprinted =
        isPrintFingerprinted
        && (position > 0 || rebuilt == 0)
        && (aliased == nil
          || environment.variables.allSatisfy { hasRecordField(aliased!, $0) })
      if !isFingerprinted {
        return (nil, formatted.lines + (try getRecordedOutput(position)))
      }
      // TLC's RecordValue#toState builds the alias's state at the initial level.
      let fingerprinted = try getStateFingerprint(
        printedState, aliased == nil ? position + 1 : 1)
      let isSame = try printedState.length == state.length && isSameState(printedState, state)
      return (
        // Deviation from TLC: a VIEW that fails on the alias's values stops TLC's trace, where tla-swift prints the rest.
        isSame ? fingerprinted.result : nil,
        formatted.lines + fingerprinted.lines + (try getRecordedOutput(position))
      )
    }

    var prefixPrinted: [TracedActionEntry] = []
    for position in 0..<prefixActions.count {
      let step = prefixActions[position]
      if isUnprinted {
        prefixPrinted.append(
          TracedActionEntry(result: step.result, lines: step.lines, aliased: nil, view: nil))
        continue
      }
      let aliased =
        isAliasedInTurn && position >= aliasLag
        ? try getAlias(alias!, position - aliasLag, stateObjects[position - aliasLag]) : nil
      let fingerprinted = try getPrintedFingerprint(position, aliased?.result)
      prefixPrinted.append(
        TracedActionEntry(
          result: step.result, lines: step.lines, aliased: aliased,
          view: PrintedViewInfo(
            rebuilt: [], printed: fingerprinted.lines, error: fingerprinted.error)))
    }

    let isKnownFingerprinted = isPrintFingerprinted && rebuilt > 0
    // TLC's TLCTrace#printTrace fingerprints the search's own copy of the first state it knows, which TLCStateMut#fingerPrint sorted in place.
    let knownFingerprint =
      isKnownFingerprinted && search.isFingerprintedFirst
        && !(isRuntimePure && options.isViewPrinted != true)
      ? try getStateFingerprint(states[path[rebuilt]], rebuilt + 1) : nil
    var knownActions: [TracedActionEntry] = []
    for position in rebuiltFirst..<steps.count {
      // TLC's TLCTrace#printTrace ends at a state it can't print, before it rebuilds the next step.
      if isUnprinted {
        knownActions.append(
          TracedActionEntry(
            result: FoundPositionAction(action: nil, state: nil, isMissed: false, error: nil),
            lines: [], aliased: nil, view: nil))
        continue
      }
      let rebuiltOutput: [OutputLine]
      if isKnownFingerprinted && position == rebuilt && !isRuntimePure {
        rebuiltOutput =
          try knownFingerprint?.lines ?? getViewOutput(states[path[position]], position + 1)
      } else {
        rebuiltOutput = []
      }
      let step = try findTraceAction(position)
      if step.result.error != nil {
        knownActions.append(
          TracedActionEntry(result: step.result, lines: step.lines, aliased: nil, view: nil))
        continue
      }
      // TLC's TLCTrace#printTrace prints the successor Tool#getState rebuilds, not the one the search found.
      if known == 2 && position == last, let rebuiltState = step.result.state {
        steps[last] = Successor(
          state: rebuiltState, action: steps[last].action, fingerprint: steps[last].fingerprint)
      }
      let aliased: (result: StateRecord, lines: [OutputLine])?
      if !isAliasedInTurn {
        aliased = nil
      } else if step.result.isMissed {
        // TLC stops printing the trace at a step it misses, so it never evaluates that step's ALIAS.
        aliased = try runtime.runWithNewRandom {
          try getAlias(alias!, position - aliasLag, stateObjects[position - aliasLag])
        }
      } else {
        aliased = try getAlias(alias!, position - aliasLag, stateObjects[position - aliasLag])
      }
      if aliased != nil && traceOptions.isCurrentKept == true && position == last
        && !step.result.isMissed
      {
        runtime.keepStateObject(
          states[path[last - 1]],
          StateObject(stateObject: stateObjects[last], state: steps[last].state))
      }
      let fingerprinted = try getPrintedFingerprint(position, aliased?.result)
      knownActions.append(
        TracedActionEntry(
          result: step.result, lines: step.lines, aliased: aliased,
          view: PrintedViewInfo(
            rebuilt: rebuiltOutput, printed: fingerprinted.lines, error: fingerprinted.error)))
    }
    let lastAliases =
      isAliasedInTurn && isLasso ? [try getAlias(alias!, last, stateObjects[last])] : []
    let allEntries = prefixPrinted + knownActions
    let inTurnAliases: [(result: StateRecord, lines: [OutputLine])]? =
      isAliasedInTurn ? allEntries.compactMap(\.aliased) + lastAliases : nil
    let outputs = allEntries.map(\.lines)
    let failed = allEntries[last].result.error
    let viewOutputs = allEntries.compactMap(\.view)
    let printFailure =
      known == 2 && traceOptions.isRebuildFailureKept == true
      ? (last < viewOutputs.count ? viewOutputs[last].error : nil) : nil
    let knownFailure: TlaEvaluationError?
    if search.isFingerprintedFirst {
      knownFailure = rebuilt == 0 ? viewOutputs.first?.error : knownFingerprint?.result
    } else {
      knownFailure = nil
    }
    let traceFailure: TraceFailure?
    if let knownFailure {
      traceFailure = try getTraceFailure(knownFailure, [])
    } else if let failed {
      traceFailure = try getTraceFailure(failed, outputs[last])
    } else if let printFailure {
      let lastLines =
        outputs[last] + (knownActions.last?.aliased?.lines ?? []) + viewOutputs[last].printed
      traceFailure = try getTraceFailure(printFailure, lastLines)
    } else {
      traceFailure = nil
    }
    let printed =
      traceFailure != nil ? Array(steps.prefix(knownFailure != nil ? rebuilt : last)) : steps
    // Deviation from TLC: Worker#doPostCondition rebuilds the states it doesn't read from the trace file with no worker id, so Trace in their alias fails with an ArrayIndexOutOfBoundsException.
    let writtenEnd = known == 2 && traceOptions.isSuccessorWritten != true ? last - 1 : last
    let postconditionAliasObjects: [AnyObject] = printed.map { _ in StateObjectToken() }
    func getAliases(
      _ isPostcondition: Bool = false, _ end: Int? = nil
    ) throws -> [(result: StateRecord, lines: [OutputLine])] {
      guard let alias else { return [] }
      let count = min(end ?? printed.count, printed.count)
      var result: [(result: StateRecord, lines: [OutputLine])] = []
      for position in 0..<count {
        let token: AnyObject =
          isPostcondition ? postconditionAliasObjects[position] : StateObjectToken()
        let isPathRebuilt =
          isPostcondition && context.isTraceRebuilt && position > 0 && position < writtenEnd
        result.append(try getAlias(alias, position, token, isPathRebuilt))
      }
      return result
    }
    let aliases = try inTurnAliases ?? getAliases()
    func getAliasOutput(_ position: Int) -> [OutputLine] {
      position < aliases.count ? aliases[position].lines : []
    }
    // TLC's LiveWorker#printTrace rebuilds the lasso, evaluates each ALIAS and finds the violated properties before it prints the first state.
    let aliasedOutput = isLasso ? (try traceOptions.onAliased?() ?? []) : []
    var lassoOutputs: [[OutputLine]] = []
    if isLasso {
      for position in 0..<printed.count {
        var lines: [OutputLine] = []
        if !isUnprinted {
          let aliasedRecord = position < aliases.count ? aliases[position].result : nil
          lines.append(contentsOf: try printState(position, aliasedRecord).lines)
        }
        lines.append(contentsOf: try getRecordedOutput(position))
        lassoOutputs.append(lines)
      }
    }
    // TLC's TLCTrace#printTrace leaves the last state's ALIAS object current, or the object it rebuilt the last step from when it has no ALIAS or misses the last step.
    let isLastAliased = alias != nil && !allEntries[last].result.isMissed
    // Deviation from TLC: it misses a random initial state here and skips the postcondition.
    let seedPosition = isLastAliased ? last : last - 1
    let seedObject: AnyObject =
      isLastAliased
      ? stateObjects[last]
      : (getTraceDrawnFrom(last) ?? (last > 0 ? rebuiltObjects[last - 1] : StateObjectToken()))
    func getSeedState() -> ValueArray? {
      if seedPosition < 0 { return nil }
      return !isLastAliased && known == 2 ? states[path[seedPosition]] : steps[seedPosition].state
    }
    let isMissKept = !context.hasPostconditions
    func rebuildSeededInitialState() throws -> (result: Bool, lines: [OutputLine]) {
      try context.output.captureOutput {
        try runtime.runWithStateObject(seedObject) {
          try rebuildInitialState(path[0], getSeedState())
        }
      }
    }
    // TLC's Worker#doPostCondition reads from the trace file only up to the predecessor of a successor it didn't write there, and rebuilds that predecessor's step outside TLCTrace#getTrace's generator.
    let isSuccessorUnwritten = known == 2 && traceOptions.isSuccessorWritten != true
    let prefixEnd = isSuccessorUnwritten ? last - 1 : last
    // TLC's Worker#doPostCondition reads an initial predecessor from its fingerprint with the search's generator.
    let isInitialRead = isSuccessorUnwritten && last == 1
    let postconditionObjects: [AnyObject] = steps.map { _ in StateObjectToken() }
    // TLC's ConcurrentTLCTrace#getTrace throws a NullPointerException at an initial state it misses, so Worker#doPostCondition rebuilds no step after it unless it read the state itself, and its ALIAS loop throws at the null state.
    func rebuildPrefix() throws -> (lines: [OutputLine], isInitialMissed: Bool) {
      if isInitialRead {
        let viewOutput = try getViewOutput(states[path[0]], 1)
        let initial = try rebuildSeededInitialState()
        return (viewOutput + initial.lines, isMissKept && !initial.result)
      }
      let reseedOutput = try getReseedOutput(seedPosition, seedObject, getSeedState())
      return try runtime.runWithNewRandom {
        let initial = try rebuildSeededInitialState()
        if isMissKept && !initial.result {
          return (reseedOutput + initial.lines, true)
        }
        var lines = reseedOutput + initial.lines
        for position in 0..<max(0, prefixEnd - 1) {
          lines.append(
            contentsOf: try findPositionAction(
              position + 1, PositionSearch(stateObject: postconditionObjects[position])
            ).lines)
        }
        // TLCTrace#getTrace reseeds from the state its loop leaves current, which is the one printTrace left when the trace has one step.
        if prefixEnd > 1 {
          lines.append(
            contentsOf: try getReseedOutput(prefixEnd - 2, postconditionObjects[prefixEnd - 2]))
        } else {
          lines.append(contentsOf: try getReseedOutput(seedPosition, seedObject, getSeedState()))
        }
        return (lines, false)
      }
    }
    let shouldRebuildAgain =
      isRebuiltAgain && !(isRuntimePure && isAliasEffectFree && runtime.printed == 0)
    let rebuiltPrefix =
      shouldRebuildAgain ? try rebuildPrefix() : (lines: [], isInitialMissed: false)
    let isInitialMissed = rebuiltPrefix.isInitialMissed
    let rebuiltCurrent =
      shouldRebuildAgain && isSuccessorUnwritten && last > 1 && !isInitialMissed
      ? try findPositionAction(last - 1, PositionSearch(isHeld: true)) : nil
    let rebuiltLast =
      shouldRebuildAgain && (isInitialRead || !isInitialMissed)
      ? try findPositionAction(
        last,
        PositionSearch(
          isHeld: true,
          stateObject: last > 0 ? postconditionObjects[last - 1] : nil,
          drawnFrom: known == 2 && last > 0 ? states[path[last - 1]] : nil,
          isMissKept: isMissKept))
      : nil
    let rebuiltOutput =
      rebuiltPrefix.lines + (rebuiltCurrent?.lines ?? []) + (rebuiltLast?.lines ?? [])
    // TLC's Worker#doPostCondition adds a step it misses to its trace as null, so its ALIAS loop throws a NullPointerException at the state before it.
    let missedPosition: Int?
    if let rebuiltCurrent, rebuiltCurrent.result.action == nil {
      missedPosition = last - 1
    } else if rebuiltLast?.result.isMissed == true {
      missedPosition = last
    } else {
      missedPosition = nil
    }
    let postconditionAliasEnd =
      isMissKept && missedPosition != nil ? missedPosition! - 1 : printed.count
    // TLC's Worker#doPostCondition evaluates the alias of each state again after it rebuilds the trace.
    let postconditionAliases =
      shouldRebuildAgain && traceFailure == nil && !isInitialMissed
      ? try getAliases(true, postconditionAliasEnd) : []
    var prefixOutput: [OutputLine] = []
    if isLasso {
      prefixOutput.append(contentsOf: initialOutput)
      if loopPosition + 1 > 1 {
        for index in 1..<min(loopPosition + 1, outputs.count) {
          prefixOutput.append(contentsOf: outputs[index])
        }
      }
      for index in 0..<min(loopPosition, aliases.count) {
        prefixOutput.append(contentsOf: aliases[index].lines)
      }
      if loopPosition + 1 < outputs.count {
        for index in (loopPosition + 1)..<outputs.count {
          prefixOutput.append(contentsOf: outputs[index])
          prefixOutput.append(contentsOf: getAliasOutput(index - 1))
        }
      }
      prefixOutput.append(contentsOf: getAliasOutput(last))
      prefixOutput.append(contentsOf: aliasedOutput)
    } else if rebuilt > 0 {
      prefixOutput.append(contentsOf: initialOutput)
      for index in 1..<min(rebuilt, outputs.count) {
        prefixOutput.append(contentsOf: outputs[index])
      }
      prefixOutput.append(contentsOf: prefix.seedOutput)
    }
    // TLC's setErrState clears the current state, and printTrace and Worker#doPostCondition make current each state they rebuild a step from or evaluate the ALIAS on.
    if known > 0 && !is174 && traceOptions.isCurrentKept != true && !path.isEmpty
      && traceFailure == nil && missedPosition == nil
    {
      let aliasEnd = postconditionAliases.count - 1
      let keptObject: StateObject?
      if aliasEnd >= 0 {
        keptObject = StateObject(
          stateObject: postconditionAliasObjects[aliasEnd], state: steps[aliasEnd].state)
      } else if isRebuiltAgain {
        keptObject = StateObject(
          stateObject: known == 2 ? states[path[last - 1]] : postconditionObjects[last - 1],
          state: steps[last - 1].state)
      } else if last == 0 {
        keptObject = nil
      } else {
        keptObject = StateObject(stateObject: seedObject, state: steps[seedPosition].state)
      }
      runtime.keepStateObject(states[path[path.count - 1]], keptObject)
    }
    var trace: [TraceStep] = []
    for position in 0..<printed.count {
      let step = printed[position]
      let action = allEntries[position].result.action
      var aliasOutput = known == 0 ? [] : getAliasOutput(position)
      if position < viewOutputs.count {
        aliasOutput.append(contentsOf: viewOutputs[position].printed)
      }
      if position < lassoOutputs.count {
        aliasOutput.append(contentsOf: lassoOutputs[position])
      }
      let output: [OutputLine]
      if position == 0 {
        output = prefixOutput
      } else if position < rebuilt {
        output = []
      } else {
        output =
          (position < viewOutputs.count ? viewOutputs[position].rebuilt : []) + outputs[position]
      }
      let stateRecord = try search.toRecord(step.state)
      let aliasRecord = position < aliases.count ? aliases[position].result : nil
      let traceStep = TraceStep(
        action: step.action,
        // Deviation from TLC: when the next-state relation no longer yields a step, as it reads TLCGet("stats"), TLCTrace#printTrace fails with a TLC bug(2) or bug(4).
        label: try action.map { try getActionLabel($0, ActionLabel(version: options.version)) },
        state: aliasRecord ?? stateRecord,
        text: printedTexts[position],
        output: output,
        aliasOutput: aliasOutput.isEmpty ? nil : aliasOutput)
      if alias != nil || action != nil {
        let postAlias =
          position < postconditionAliases.count ? postconditionAliases[position].result : nil
        context.tracedSteps.set(
          traceStep, TracedStep(state: stateRecord, action: action, alias: postAlias))
      }
      trace.append(traceStep)
    }
    let traceOutput = rebuiltOutput + postconditionAliases.flatMap(\.lines)
    return Behavior(trace: trace, traceOutput: traceOutput, traceFailure: traceFailure)
  }
}
