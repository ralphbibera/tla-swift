/// tla-ts src/successor-worker.ts
import Foundation

private struct QueuedExpansion {
  let state: ValueArray?
  let level: Int
  let table: ObjectTable
}

func runSuccessorWorker(_ data: WorkerData) throws {
  let start = data.start
  let control = start.control
  let port = data.port
  let claimWord = getClaimWord(data.worker)

  func finishWorker() {
    control.store(getStatusWord(data.worker), successorWorkerGone)
    control.notify(successorControlResults)
  }

  var modules: [String: String?] = [:]
  for entry in start.modules {
    modules[entry.name] = entry.text
  }
  var classes: [String: [UInt8]?] = [:]
  for entry in start.classes {
    classes[entry.name] = entry.bytes
  }
  var isShown = false
  var options = CheckOptions(source: .text(start.source), config: .model(start.config))
  options.loadModule = { name in modules[name] ?? nil }
  options.loadClass = { name in classes[name] ?? nil }
  options.seed = start.settings.seed
  options.fingerprintPolynomial = start.settings.fingerprintPolynomial
  options.isLazyValueExpanded = start.settings.isLazyValueExpanded
  options.isViewPrinted = start.settings.isViewPrinted
  options.maxSetSize = start.settings.maxSetSize
  options.isTool = start.settings.isTool
  options.traceSpec = start.settings.traceSpec
  options.isSanyReported = start.settings.isSanyReported
  options.settings.isSanyAccepted = start.settings.isSanyAccepted
  options.isWarningEnabled = start.settings.isWarningEnabled
  options.version = start.settings.version
  options.moduleOperators = start.settings.moduleOperators
  options.settings.runtimeInvariants = start.settings.runtimeInvariants
  options.settings.hasUserFile = start.settings.hasUserFile
  options.settings.errorCodes = start.settings.errorCodes

  let created = try createCheckEnvironment(start.config, options) { _ in
    isShown = true
  }
  let specification = created.specification
  let environment = specification.environment

  control.wait(successorControlStarted, expected: 0)
  guard control.load(successorControlStopped) != 1,
    let startup = port.receiveMessage() as? WorkerStartup
  else {
    finishWorker()
    return
  }
  for entry in startup.modules {
    modules[entry.name] = entry.text
  }
  for entry in startup.classes {
    classes[entry.name] = entry.bytes
  }
  if !extendStringOrder(startup.strings) {
    finishWorker()
    return
  }
  try reportStartup(specification, start.config) { progress in
    if case .warning = progress { isShown = true }
  }
  let search = try createSearch(
    start.config,
    environment,
    created,
    nil,
    specification.moduleOperators
  )
  guard let next = search.spec.next, getRankedCount() <= startup.strings.count else {
    finishWorker()
    return
  }
  raiseValueFlags(startup.flags)
  guard getValueFlags() == startup.flags else {
    finishWorker()
    return
  }
  let decode = try createStateDecoder(environment.variables.count)
  var queued: [Int: QueuedExpansion] = [:]
  var table = createObjectTable(-1)
  var seenSlots = start.seen.snapshot()

  func receiveUpdates() throws {
    while let incoming = port.receiveMessage() as? WorkerUpdate {
      for item in incoming.strings {
        rankString(TlaString.get(item))
      }
      raiseValueFlags(incoming.flags)
      if let updatedSeen = incoming.seen {
        seenSlots = updatedSeen
      }
      if incoming.epoch != table.epoch {
        table = createObjectTable(incoming.epoch)
      }
      for offset in 0..<incoming.states.count {
        var objectLists: [[AnyObject]] = []
        let decoded = try decode(incoming.states[offset], table.base, &objectLists)
        let state = decoded.first
        if state != nil, let firstObjects = objectLists.first {
          addTableObjects(table, firstObjects)
        }
        let level = offset < incoming.levels.count ? incoming.levels[offset] : 0
        queued[incoming.first + offset] = QueuedExpansion(state: state, level: level, table: table)
      }
    }
  }

  func sendResult(_ result: WorkerResult) {
    port.postMessage(WorkerMessage.expanded(result))
    control.store(claimWord, -1)
    control.notify(successorControlResults)
  }

  func claim() -> Int {
    while true {
      if control.load(successorControlStopped) == 1 { return -1 }
      if Thread.current.isCancelled { return -1 }
      let signal = control.load(successorControlSignal)
      let index = control.load(successorControlClaim)
      let bound = min(
        control.load(successorControlPublished),
        control.load(successorControlLimit)
      )
      if index < bound {
        control.store(claimWord, index)
        if control.compareExchange(
          successorControlClaim,
          expected: index,
          replacement: index + 1
        ) == index {
          return Int(index)
        }
        control.store(claimWord, -1)
        continue
      }
      control.wait(successorControlSignal, expected: signal)
    }
  }

  func expand(_ index: Int) throws -> Bool {
    try receiveUpdates()
    let staleKeys = queued.keys.filter { $0 < index }
    for key in staleKeys {
      queued.removeValue(forKey: key)
    }
    guard let entry = queued.removeValue(forKey: index) else {
      return false
    }
    let flags = getValueFlags()
    let modelValueCount = getModelValueCount()
    guard let parent = entry.state else {
      sendResult(
        WorkerResult(
          index: index,
          epoch: entry.table.epoch,
          overhead: 0,
          successors: nil,
          hashes: nil,
          fingerprints: nil,
          actions: [],
          strings: [],
          marks: [],
          flags: flags
        )
      )
      return true
    }
    let rankedCount = getRankedCount()
    freezeStringOrder()
    isShown = false
    environment.runtime.getLevel = { state in
      state === parent ? entry.level : entry.level + 1
    }
    environment.runtime.getCurrentState = { parent }
    var actions: [String?] = []
    var marks: [Int] = []
    let successors = try createSuccessorList(seenSlots, startup.isRepeatSkipped)
    var isThrown = false
    do {
      try forEachSuccessor(
        next,
        parent,
        environment,
        { successor in
          actions.append(successor.action)
          marks.append(getRankedCount() - rankedCount)
          try successors.add(successor.state)
          return false
        },
        search.spec.scope
      )
    } catch let error as TlaWithheldValueError {
      throw error
    } catch {
      isThrown = true
    }
    let expandedAt = getThreadTime()
    let strings = getRankedStrings(rankedCount).map(\.text)
    let isOrdered = getUnorderedString() == nil
    truncateStringOrder(rankedCount)
    let isKept =
      !isThrown && !isShown && isOrdered && getValueFlags() == flags
      && getModelValueCount() == modelValueCount
    var encoded: [EncodedStates?] = []
    var isEncoded = isKept
    if isKept {
      encoded.reserveCapacity(successors.states.count)
      for position in 0..<successors.states.count {
        guard let state = successors.states[position] else {
          let earlier = successors.repeats[position]
          encoded.append(earlier == -1 || earlier >= encoded.count ? nil : encoded[earlier])
          continue
        }
        let encoder = try createStateEncoder()
        if try !encoder.encode(state, entry.table.base) {
          isEncoded = false
          break
        }
        encoded.append(encoder.finish())
      }
    }
    let result = WorkerResult(
      index: index,
      epoch: entry.table.epoch,
      overhead: getThreadTime() - expandedAt,
      successors: isEncoded ? encoded : nil,
      hashes: isEncoded ? successors.hashes : nil,
      fingerprints: isEncoded ? successors.fingerprints : nil,
      actions: actions,
      strings: strings,
      marks: marks,
      flags: flags
    )
    sendResult(result)
    return !isThrown
  }

  control.store(getStatusWord(data.worker), successorWorkerReady)
  while true {
    let index = claim()
    if index == -1 { break }
    let shouldContinue = try expand(index)
    if !shouldContinue { break }
  }
  finishWorker()
}
