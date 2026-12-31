import Foundation

enum TypedLiveAtom {
  /// Nil when the shapes of the variables make the predicate true.
  case state(TypedPredicate?)
  case action(TypedPredicate)
  /// Whether a step of the atom's actions was taken.
  case taken
  case enabled(TypedEnabled?, LiveEnabled)
}

/// The steps of an action, of which one that changes the subscript enables it.
struct TypedEnabled {
  let start: Int32
  let end: Int32
  let unchanged: TypedPredicate
}

/// The interpreter has to search instead.
struct TypedDeopt: Error {}

final class TypedLiveState {
  @exclusivity(unchecked) var index: Int
  let words: UnsafeMutablePointer<Int64>

  init(index: Int, wordCount: Int) {
    self.index = index
    words = .allocate(capacity: wordCount)
  }

  deinit { words.deallocate() }
}

/// Adds the states of a typed search to the behavior graph.
final class TypedLiveness {
  private let program: TypedProgram
  private let search: StateSearch
  private let store: TypedStateStore
  private let vm: TypedVMState
  private let fingerprinter: TypedStateFingerprinter
  private let wordCount: Int
  private let atomCount: Int
  /// The predicate of each atom that looks at a step.
  private let steps: [TypedPredicate?]
  /// The actions that tell if an atom is enabled, for each action the variables that have to change.
  @exclusivity(unchecked) private var changes: [[(position: Int, variables: [Int])]]
  @exclusivity(unchecked) private var fingerprints: ContiguousArray<Int32> = []
  /// The truth of each state predicate in each state, or -1.
  @exclusivity(unchecked) private var truths: ContiguousArray<Int8> = []
  @exclusivity(unchecked) private var taken: [Int8]
  @exclusivity(unchecked) private var pool: [LiveSuccessor<TypedLiveState>] = []
  @exclusivity(unchecked) private var used = 0
  private let next: UnsafeMutablePointer<Int64>
  @exclusivity(unchecked) private var graph: LiveGraph<TypedLiveState>!

  init(
    _ program: TypedProgram, _ search: StateSearch, _ store: TypedStateStore, _ vm: TypedVMState,
    _ checker: LivenessChecker, _ plan: TypedLivenessPlan
  ) throws {
    self.program = program
    self.search = search
    self.store = store
    self.vm = vm
    wordCount = program.layout.totalWords
    atomCount = program.liveAtoms.count
    steps = program.liveAtoms.map { atom in
      if case .action(let predicate) = atom { return predicate }
      return nil
    }
    changes = plan.changes
    taken = [Int8](repeating: 0, count: atomCount)
    next = .allocate(capacity: wordCount)
    fingerprinter = try TypedStateFingerprinter(
      tables: TypedFingerprintTables(polynomialIndex: getActiveFingerprintPolynomialIndex()),
      layout: program.layout)
    graph = try createLiveGraph(
      checker.solutions,
      LiveEvaluation(
        holds: { [unowned self] in try holds($0, $1, $2) }, isShared: true, isLevelRead: false,
        isSame: { _, _ in true }, setSource: { _ in }),
      SearchGraph(
        getFingerprint: { [unowned self] in Int(fingerprints[$0.index]) },
        getLevel: { [unowned self] in Int(self.store.depthsPtr[$0]) },
        forEachActionSuccessors: { [unowned self] source, visit, _ in
          try forEachSuccessors(source, visit)
        }),
      search.environment.runtime.version != .v174)
  }

  deinit { next.deallocate() }

  var periodicGraph: any PeriodicGraph { graph }

  private func addStoredStates() {
    while fingerprints.count < store.count {
      let words = store.dataPtr + fingerprints.count * wordCount
      fingerprints.append(
        Int32(truncatingIfNeeded: fingerprinter.fingerprintState(words, nil)))
      for _ in 0..<atomCount { truths.append(-1) }
    }
  }

  private func evaluate(
    _ predicate: TypedPredicate?, _ state: UnsafePointer<Int64>, _ next: UnsafePointer<Int64>
  ) throws -> Bool {
    guard let predicate else { return true }
    guard evalTypedCode(program, predicate.codeStart, predicate.codeEnd, state, next, vm) else {
      throw TypedDeopt()
    }
    return vm.regs[Int(predicate.resultReg)] != 0
  }

  private func holds(_ position: Int, _ state: TypedLiveState, _ next: TypedLiveState) throws
    -> Bool
  {
    if let predicate = steps[position] {
      return try evaluate(predicate, state.words, next.words)
    }
    let cell = state.index * atomCount + position
    if truths[cell] != -1 { return truths[cell] == 1 }
    let result: Bool
    switch program.liveAtoms[position] {
    case .state(let predicate): result = try evaluate(predicate, state.words, state.words)
    case .enabled(let enabled, let atom):
      result =
        try enabled.flatMap { findEnabledStep($0, state.words) }
        ?? isEnabled(
          atom.step,
          Context(
            environment: search.environment, scope: atom.scope,
            state: program.layout.decodeState(state.words, seqPool: nil), next: nil))
    // Only the expansion of a state tells which steps it has.
    case .taken, .action: throw TypedDeopt()
    }
    truths[cell] = result ? 1 : 0
    return result
  }

  /// Nil when the interpreter has to decide, as it does when a step fails or leaves a variable out.
  private func findEnabledStep(_ enabled: TypedEnabled, _ state: UnsafeMutablePointer<Int64>)
    -> Bool?
  {
    var sink = TypedEnabledSink(program: program, unchanged: enabled.unchanged, vm: vm)
    switch executeTypedStmts(program, enabled.start, enabled.end, state, next, vm, &sink) {
    case .ok: return false
    case .stop: return true
    case .deopt: return nil
    }
  }

  func addInitialState(_ index: Int) throws {
    addStoredStates()
    let state = TypedLiveState(index: index, wordCount: wordCount)
    state.words.update(from: store.dataPtr + index * wordCount, count: wordCount)
    try graph.addInitialState(index, state)
  }

  func startState() {
    used = 0
    for position in taken.indices { taken[position] = 0 }
  }

  /// Records a step to a state of the store.
  func addStep(
    _ action: Int, _ state: UnsafePointer<Int64>, _ next: UnsafePointer<Int64>
  ) {
    guard !changes.isEmpty else { return }
    for (position, variables) in changes[action] where taken[position] == 0 {
      let isChanged = variables.contains { variable in
        let offset = program.layout.wordOffsets[variable]
        return !typedWordsEqual(
          state + offset, next + offset, program.layout.shapes[variable].wordCount)
      }
      if isChanged { taken[position] = 1 }
    }
  }

  func addSuccessor(_ index: Int, _ words: UnsafePointer<Int64>) {
    if used == pool.count {
      pool.append(
        LiveSuccessor(index: index, state: TypedLiveState(index: index, wordCount: wordCount)))
    }
    let successor = pool[used]
    successor.index = index
    successor.state.index = index
    successor.state.words.update(from: words, count: wordCount)
    used += 1
  }

  /// Returns the path to the state when it completes a behavior that violates a property.
  func finishState(_ index: Int, _ source: TypedLiveState) throws -> [Int]? {
    addStoredStates()
    for (position, atom) in program.liveAtoms.enumerated() {
      if case .taken = atom { truths[index * atomCount + position] = taken[position] }
    }
    return try graph.addState(index, source, Array(pool[..<used]), false)
  }

  private func forEachSuccessors(
    _ source: LiveSource<TypedLiveState>, _ visit: ([LiveSuccessor<TypedLiveState>]) throws -> Void
  ) throws {
    for range in program.nextRanges {
      var sink = TypedLiveSink(program: program, store: store, vm: vm)
      let status = executeTypedStmts(
        program, range.start, range.end, source.state.words, next, vm, &sink)
      if status != .ok || sink.isUnknown { throw TypedDeopt() }
      for successor in sink.successors { try visit([successor]) }
    }
  }
}

private struct TypedEnabledSink: TypedSuccessorSink {
  let program: TypedProgram
  let unchanged: TypedPredicate
  let vm: TypedVMState

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    if !evalTypedCode(program, unchanged.codeStart, unchanged.codeEnd, state, next, vm) {
      return .deopt
    }
    return vm.regs[Int(unchanged.resultReg)] == 0 ? .stop : .ok
  }
}

/// Finds the successors that the store holds.
private struct TypedLiveSink: TypedSuccessorSink {
  let program: TypedProgram
  let store: TypedStateStore
  let vm: TypedVMState
  var successors: [LiveSuccessor<TypedLiveState>] = []
  var isUnknown = false

  mutating func emit(
    state: UnsafePointer<Int64>, next: UnsafePointer<Int64>, modifiedVars: UInt64
  ) -> TypedEmitStatus {
    for constraint in program.constraints {
      if !evalTypedCode(program, constraint.codeStart, constraint.codeEnd, next, next, vm) {
        return .deopt
      }
      if vm.regs[Int(constraint.resultReg)] == 0 { return .ok }
    }
    guard let index = store.find(next) else {
      isUnknown = true
      return .stop
    }
    let copy = TypedLiveState(index: index, wordCount: program.layout.totalWords)
    copy.words.update(from: next, count: program.layout.totalWords)
    successors.append(LiveSuccessor(index: index, state: copy))
    return .ok
  }
}

/// What the compiler has to know about the temporal properties.
struct TypedLivenessPlan {
  let actions: [SpecAction]
  let atoms: [LiveAtom]
  let takers: [Bool]
  let changes: [[(position: Int, variables: [Int])]]

  init(_ checker: LivenessChecker, _ actions: [SpecAction], _ environment: Environment) throws {
    atoms = getLiveAtoms(checker.solutions)
    let (atomTakers, enabledTakers, _) = try getStepTakers(atoms, actions, environment)
    takers = atomTakers.map { !$0.isEmpty }
    guard takers.contains(true) else {
      self.actions = []
      changes = []
      return
    }
    self.actions = actions
    changes = actions.map { action in
      (enabledTakers.get(ObjectIdentifier(action)) ?? []).map {
        ($0.position, $0.atom.subscriptVariables ?? [])
      }
    }
  }
}
