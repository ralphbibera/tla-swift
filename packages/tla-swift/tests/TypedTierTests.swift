import XCTest

@testable import TLA

final class TypedTierTests: XCTestCase {
  private func runCheck(
    source: String, config: String, workers: Int = 1, disableTyped: Bool = false,
    isWide: Bool = false, onProgress: ((CheckProgress) throws -> Void)? = nil
  ) throws -> CheckResult {
    var options = CheckOptions(source: .text(source), config: .text(config))
    options.allowsWideIntegers = isWide
    options.onProgress = onProgress
    options.workers = workers
    options.isTypedTierDisabled = disableTyped
    return try parallelCheck(options)
  }

  private func compileTyped(source: String, config: String) throws -> TypedProgram {
    var options = CheckOptions(source: .text(source), config: .text(config))
    options.workers = 1
    let parsedConfig = try getModelConfig(options)
    let created = try createCheckEnvironment(parsedConfig, options, { _ in })
    let search = try createSearch(
      parsedConfig, created.specification.environment, created, nil,
      created.specification.moduleOperators)
    let compiler = TypedCompiler(
      search: search, environment: created.specification.environment, config: parsedConfig)
    return try compiler.compile()
  }

  private func describe(_ result: CheckResult) throws -> String {
    var lines = [
      "\(result.status) \(result.generatedStates) \(result.distinctStates) \(result.queuedStates) \(result.depth)",
      "\(result.outDegrees ?? []) \(result.violationOutDegrees ?? [])",
      "\(result.fingerprintDistance.map(String.init) ?? "")",
      "\(result.violation?.name ?? "") \(result.failure?.message ?? "")",
      "\(result.violation?.loopStart ?? -1)",
    ]
    for step in result.violation?.trace ?? [] {
      lines.append("\(step.label ?? step.action ?? "")\n\(try formatInitialState(step.state))")
    }
    return lines.joined(separator: "\n")
  }

  /// Checks a spec that the typed engine takes, once as it is and once with an invariant that fails.
  private func assertTyped(
    _ body: String, _ config: String, violated: String, extends: String = "Integers",
    file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let source = """
      ---- MODULE Construct ----
      EXTENDS \(extends)
      \(body)
      Broken == \(violated)
      ====
      """
    for invariant in ["", "\nINVARIANT Broken"] {
      _ = try compileTyped(source: source, config: config + invariant)
      let typed = try runCheck(source: source, config: config + invariant)
      let general = try runCheck(source: source, config: config + invariant, disableTyped: true)
      XCTAssertEqual(
        typed.status, invariant.isEmpty ? .success : .invariantViolation, file: file, line: line)
      XCTAssertEqual(try describe(typed), try describe(general), file: file, line: line)
    }
  }

  private func assertMatchesGeneral(
    source: String, config: String, expectedDistinct: Int? = nil, file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    let typed = try runCheck(source: source, config: config, workers: 1, disableTyped: false)
    let general = try runCheck(source: source, config: config, workers: 1, disableTyped: true)
    XCTAssertEqual(typed.status, general.status, file: file, line: line)
    XCTAssertEqual(typed.generatedStates, general.generatedStates, file: file, line: line)
    XCTAssertEqual(typed.distinctStates, general.distinctStates, file: file, line: line)
    XCTAssertEqual(typed.depth, general.depth, file: file, line: line)
    XCTAssertEqual(typed.outDegrees, general.outDegrees, file: file, line: line)
    XCTAssertEqual(
      typed.fingerprintDistance, general.fingerprintDistance, file: file, line: line)
    if let expectedDistinct {
      XCTAssertEqual(typed.distinctStates, expectedDistinct, file: file, line: line)
    }
  }

  func testTypedFingerprintMatchesTlcBitForBit() throws {
    let shapes = TypedShapes()
    let hello = Value.string(TlaString.get("hello"))
    let prepared = Value.string(TlaString.get("prepared"))
    let first = Value.object(try createModelValue("p1"))
    let second = Value.object(try createModelValue("p2"))
    let kind = TlaString.get("kind")
    let prepare = Value.object(
      try createRecord([(kind, prepared), (TlaString.get("from"), first)]))
    let commit = Value.object(try createRecord([(kind, .string(TlaString.get("commit")))]))
    func number(_ range: ClosedRange<Int>) -> [Value] { range.map { .number($0) } }
    let strings = try shapes.joinValues([hello, prepared])
    let messages = try shapes.getUniverse([prepare, commit])
    let models = try shapes.joinValues([first, second])
    let wide = TypedShape.set(try shapes.getUniverse(number(-50...100)))
    let packedFunction = TypedShape.function(
      TypedFunctionShape(domain: try shapes.getUniverse(number(0...1)), range: strings))
    let wideFunction = TypedShape.function(
      TypedFunctionShape(domain: try shapes.getUniverse(number(3...4)), range: .int(nil)))
    let longFunction = TypedShape.function(
      TypedFunctionShape(
        domain: try shapes.getUniverse(number(1...40)),
        range: .int(try shapes.getUniverse(number(-3...4)))))
    func getFunction(_ keys: [Value], _ values: [Value]) -> Value {
      .object(createSortedFunction(ValueArray(keys), ValueArray(values)))
    }
    let record = TypedShape.product(
      TypedProduct(names: ["from", "kind"], components: [models, .set(messages)]))
    let cases: [(TypedShape, Value)] = [
      (.int(nil), .number(42)),
      (.int(try shapes.getUniverse(number(-20...(-10)))), .number(-17)),
      (.int(try shapes.getUniverse([.number(2), .number(70)])), .number(70)),
      (.bool, .boolean(true)),
      (strings, hello),
      (models, first),
      (packedFunction, getFunction(number(0...1), [prepared, hello])),
      (wideFunction, getFunction(number(3...4), [.number(9), .number(-9)])),
      (longFunction, getFunction(number(1...40), (1...40).map { .number($0 % 8 - 3) })),
      (.set(messages), .object(createSortedSet(ValueArray(messages.values)))),
      (wide, .object(createSortedSet(ValueArray([.number(-50), .number(20), .number(100)])))),
      (try shapes.getSequence(models), .object(createTuple(ValueArray([second, first])))),
      (
        record,
        .object(
          createSortedRecord(
            ValueArray([.string(TlaString.get("from")), .string(kind)]),
            ValueArray([second, .object(createSortedSet(ValueArray([commit])))])))
      ),
      (
        .product(TypedProduct(names: nil, components: [.int(nil), .bool])),
        .object(createTuple(ValueArray([.number(7), .boolean(false)])))
      ),
    ]
    let layout = TypedLayout(shapes: cases.map(\.0), tlcOrder: Array(cases.indices))
    var words: [Int64] = []
    for (index, (shape, value)) in cases.enumerated() {
      let encoded = try XCTUnwrap(shape.encode(value), "case \(index)")
      let decoded = encoded.withUnsafeBufferPointer { shape.decode($0.baseAddress!, nil) }
      XCTAssertTrue(try isEqualLikeTlc(decoded, value), "case \(index)")
      words += encoded
    }
    for polynomial in [0, 1, 7] {
      setFingerprintPolynomial(polynomial)
      defer { setFingerprintPolynomial(0) }
      let fingerprinter = try TypedStateFingerprinter(
        tables: TypedFingerprintTables(polynomialIndex: polynomial), layout: layout)
      let actual = words.withUnsafeBufferPointer {
        fingerprinter.fingerprintState($0.baseAddress!, nil)
      }
      XCTAssertEqual(
        actual, try getTlcFingerprint(ValueArray(cases.map(\.1))), "polynomial \(polynomial)")
    }
  }

  func testCommitMatchesGeneralAndParallel() throws {
    let source = """
      ---- MODULE CommitTest ----
      CONSTANT Participants
      VARIABLES participantState, coordinatorState, prepared, messages
      Messages == [kind : {"prepared"}, from : Participants] \\cup [kind : {"commit", "abort"}]
      TypeOK == /\\ participantState \\in [Participants -> {"working", "prepared", "committed", "aborted"}]
                /\\ coordinatorState \\in {"init", "done"}
                /\\ prepared \\subseteq Participants
                /\\ messages \\subseteq Messages
      Init == /\\ participantState = [participant \\in Participants |-> "working"]
              /\\ coordinatorState = "init"
              /\\ prepared = {}
              /\\ messages = {}
      CoordinatorReceive(participant) ==
        /\\ coordinatorState = "init"
        /\\ [kind |-> "prepared", from |-> participant] \\in messages
        /\\ prepared' = prepared \\cup {participant}
        /\\ UNCHANGED <<participantState, coordinatorState, messages>>
      CoordinatorCommit ==
        /\\ coordinatorState = "init"
        /\\ prepared = Participants
        /\\ coordinatorState' = "done"
        /\\ messages' = messages \\cup {[kind |-> "commit"]}
        /\\ UNCHANGED <<participantState, prepared>>
      CoordinatorAbort ==
        /\\ coordinatorState = "init"
        /\\ coordinatorState' = "done"
        /\\ messages' = messages \\cup {[kind |-> "abort"]}
        /\\ UNCHANGED <<participantState, prepared>>
      Prepare(participant) ==
        /\\ participantState[participant] = "working"
        /\\ participantState' = [participantState EXCEPT ![participant] = "prepared"]
        /\\ messages' = messages \\cup {[kind |-> "prepared", from |-> participant]}
        /\\ UNCHANGED <<coordinatorState, prepared>>
      Decide(participant) ==
        \\/ /\\ [kind |-> "commit"] \\in messages
           /\\ participantState' = [participantState EXCEPT ![participant] = "committed"]
           /\\ UNCHANGED <<coordinatorState, prepared, messages>>
        \\/ /\\ [kind |-> "abort"] \\in messages
           /\\ participantState' = [participantState EXCEPT ![participant] = "aborted"]
           /\\ UNCHANGED <<coordinatorState, prepared, messages>>
      Next == \\/ CoordinatorCommit
              \\/ CoordinatorAbort
              \\/ \\E participant \\in Participants :
                    CoordinatorReceive(participant) \\/ Prepare(participant) \\/ Decide(participant)
      Consistent ==
        \\A first, second \\in Participants :
          ~(participantState[first] = "aborted" /\\ participantState[second] = "committed")
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      CONSTANT Participants = {p1, p2, p3, p4}
      INVARIANTS TypeOK Consistent
      CHECK_DEADLOCK FALSE
      """
    _ = try compileTyped(source: source, config: config)
    try assertMatchesGeneral(source: source, config: config)
    let parallel = try runCheck(source: source, config: config, workers: 4)
    let single = try runCheck(source: source, config: config, workers: 1)
    XCTAssertEqual(parallel.status, .success)
    XCTAssertEqual(parallel.distinctStates, single.distinctStates)
    XCTAssertEqual(parallel.generatedStates, single.generatedStates)
    XCTAssertEqual(parallel.depth, single.depth)
  }

  func testPhilosophersMatchesGeneralAndParallel() throws {
    let source = """
      ---- MODULE PhilTest ----
      EXTENDS Naturals
      CONSTANT Count
      Seats == 0..(Count - 1)
      Left(seat) == seat
      Right(seat) == (seat + 1) % Count
      VARIABLES phase, owner, meals
      TypeOK == /\\ phase \\in [Seats -> {"thinking", "hungry", "eating"}]
                /\\ owner \\in [Seats -> Seats \\cup {Count}]
                /\\ meals \\in [Seats -> 0..2]
      Init == /\\ phase = [seat \\in Seats |-> "thinking"]
              /\\ owner = [fork \\in Seats |-> Count]
              /\\ meals = [seat \\in Seats |-> 0]
      Hunger(seat) == /\\ phase[seat] = "thinking"
                      /\\ meals[seat] < 2
                      /\\ phase' = [phase EXCEPT ![seat] = "hungry"]
                      /\\ UNCHANGED <<owner, meals>>
      Pick(seat, fork) == /\\ phase[seat] = "hungry"
                          /\\ owner[fork] = Count
                          /\\ owner' = [owner EXCEPT ![fork] = seat]
                          /\\ UNCHANGED <<phase, meals>>
      Eat(seat) == /\\ phase[seat] = "hungry"
                   /\\ owner[Left(seat)] = seat
                   /\\ owner[Right(seat)] = seat
                   /\\ phase' = [phase EXCEPT ![seat] = "eating"]
                   /\\ meals' = [meals EXCEPT ![seat] = @ + 1]
                   /\\ UNCHANGED owner
      Finish(seat) == /\\ phase[seat] = "eating"
                      /\\ phase' = [phase EXCEPT ![seat] = "thinking"]
                      /\\ owner' = [fork \\in Seats |-> IF owner[fork] = seat THEN Count ELSE owner[fork]]
                      /\\ UNCHANGED meals
      Next == \\E seat \\in Seats :
                \\/ Hunger(seat)
                \\/ \\E fork \\in {Left(seat), Right(seat)} : Pick(seat, fork)
                \\/ Eat(seat)
                \\/ Finish(seat)
      NoSharedFork == \\A seat \\in Seats : phase[seat] = "eating" =>
                        owner[Left(seat)] = seat /\\ owner[Right(seat)] = seat
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      CONSTANT Count = 3
      INVARIANTS TypeOK NoSharedFork
      CHECK_DEADLOCK FALSE
      """
    _ = try compileTyped(source: source, config: config)
    try assertMatchesGeneral(source: source, config: config)
    let parallel = try runCheck(source: source, config: config, workers: 4)
    let single = try runCheck(source: source, config: config, workers: 1)
    XCTAssertEqual(parallel.distinctStates, single.distinctStates)
    XCTAssertEqual(parallel.generatedStates, single.generatedStates)
  }

  func testQueueWithConstraintMatchesGeneral() throws {
    let source = """
      ---- MODULE QueueTest ----
      EXTENDS Naturals, Sequences
      CONSTANTS Items, Capacity
      VARIABLES queue, received
      TypeOK == /\\ queue \\in Seq(Items)
                /\\ Len(queue) <= Capacity
                /\\ received \\in Seq(Items)
      Init == /\\ queue = <<>>
              /\\ received = <<>>
      Produce(item) == /\\ Len(queue) < Capacity
                       /\\ queue' = Append(queue, item)
                       /\\ UNCHANGED received
      Consume == /\\ queue # <<>>
                 /\\ received' = Append(received, Head(queue))
                 /\\ queue' = Tail(queue)
      Next == (\\E item \\in Items : Produce(item)) \\/ Consume
      ReceivedIsBounded == Len(received) <= 3
      ====
      """
    let config = """
      INIT Init
      NEXT Next
      CONSTANTS
        Items = {a, b, c}
        Capacity = 2
      CONSTRAINT ReceivedIsBounded
      INVARIANT TypeOK
      CHECK_DEADLOCK FALSE
      """
    _ = try compileTyped(source: source, config: config)
    try assertMatchesGeneral(source: source, config: config)
  }

  func testInvariantViolationAndDeadlockTracesMatchGeneral() throws {
    let source = """
      ---- MODULE ViolTest ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x < 3 /\\ x' = x + 1
      Small == x < 2
      ====
      """
    let invConfig = "INIT Init\nNEXT Next\nINVARIANT Small\nCHECK_DEADLOCK FALSE\n"
    _ = try compileTyped(source: source, config: invConfig)
    let typedInv = try runCheck(source: source, config: invConfig)
    let generalInv = try runCheck(source: source, config: invConfig, disableTyped: true)
    XCTAssertEqual(typedInv.status, .invariantViolation)
    XCTAssertEqual(typedInv.violation?.name, generalInv.violation?.name)
    XCTAssertEqual(typedInv.generatedStates, generalInv.generatedStates)
    XCTAssertEqual(typedInv.distinctStates, generalInv.distinctStates)
    XCTAssertEqual(typedInv.queuedStates, generalInv.queuedStates)
    XCTAssertEqual(typedInv.depth, generalInv.depth)
    XCTAssertEqual(typedInv.outDegrees, generalInv.outDegrees)
    XCTAssertEqual(typedInv.violation?.trace.count, generalInv.violation?.trace.count)

    let dlConfig = "INIT Init\nNEXT Next\nCHECK_DEADLOCK TRUE\n"
    let typedDl = try runCheck(source: source, config: dlConfig)
    let generalDl = try runCheck(source: source, config: dlConfig, disableTyped: true)
    XCTAssertEqual(typedDl.status, .deadlock)
    XCTAssertEqual(typedDl.generatedStates, generalDl.generatedStates)
    XCTAssertEqual(typedDl.distinctStates, generalDl.distinctStates)
    XCTAssertEqual(typedDl.queuedStates, generalDl.queuedStates)
    XCTAssertEqual(typedDl.depth, generalDl.depth)
    XCTAssertEqual(typedDl.outDegrees, generalDl.outDegrees)
    XCTAssertEqual(typedDl.violation?.trace.count, generalDl.violation?.trace.count)
  }

  func testDeoptOnOverflowMatchesGeneral() throws {
    let source = """
      ---- MODULE OverflowTest ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 2147483646
      Next == x' = x + 1
      ====
      """
    let config = "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\n"
    let typed = try runCheck(source: source, config: config)
    let general = try runCheck(source: source, config: config, disableTyped: true)
    XCTAssertEqual(typed.status, .error)
    XCTAssertEqual(typed.failure?.message, general.failure?.message)
  }

  func testDeoptOnChooseFailureMatchesGeneral() throws {
    let source = """
      ---- MODULE ChooseFailTest ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = CHOOSE v \\in 0..1 : v = 5
      ====
      """
    let config = "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\n"
    let typed = try runCheck(source: source, config: config)
    let general = try runCheck(source: source, config: config, disableTyped: true)
    XCTAssertEqual(typed.status, .error)
    XCTAssertEqual(typed.failure?.message, general.failure?.message)
  }

  func testTwoPhaseAndChooseFnsMatchGeneralAndParallel() throws {
    let twoPhase = try String(
      contentsOfFile: ".github/benchmarks/TwoPhase.tla", encoding: .utf8)
    let twoPhaseCfg = """
      INIT Init
      NEXT Next
      INVARIANT Consistent
      CONSTANT Participants = {1, 2, 3}
      """
    _ = try compileTyped(source: twoPhase, config: twoPhaseCfg)
    try assertMatchesGeneral(source: twoPhase, config: twoPhaseCfg)
    let tpPar = try runCheck(source: twoPhase, config: twoPhaseCfg, workers: 4)
    let tpSeq = try runCheck(source: twoPhase, config: twoPhaseCfg, workers: 1)
    XCTAssertEqual(tpPar.distinctStates, tpSeq.distinctStates)
    XCTAssertEqual(tpPar.generatedStates, tpSeq.generatedStates)

    let chooseFns = try String(
      contentsOfFile: ".github/benchmarks/ChooseFns.tla", encoding: .utf8)
    let chooseFnsCfg = try String(
      contentsOfFile: ".github/benchmarks/ChooseFns.cfg", encoding: .utf8)
    _ = try compileTyped(source: chooseFns, config: chooseFnsCfg)
    let cfPar = try runCheck(source: chooseFns, config: chooseFnsCfg, workers: 4)
    let cfSeq = try runCheck(source: chooseFns, config: chooseFnsCfg, workers: 1)
    XCTAssertEqual(cfPar.distinctStates, 46656)
    XCTAssertEqual(cfPar.distinctStates, cfSeq.distinctStates)
    XCTAssertEqual(cfPar.generatedStates, cfSeq.generatedStates)
    let counter3D = try String(
      contentsOfFile: ".github/benchmarks/Counter3D.tla", encoding: .utf8)
    let counter3DCfg = try String(
      contentsOfFile: ".github/benchmarks/Counter3D.cfg", encoding: .utf8)
    _ = try compileTyped(source: counter3D, config: counter3DCfg)
    try assertMatchesGeneral(
      source: counter3D, config: counter3DCfg, expectedDistinct: 195112)
    let c3Par = try runCheck(source: counter3D, config: counter3DCfg, workers: 4)
    XCTAssertEqual(c3Par.distinctStates, 195112)
  }

  func testLetPrimedConstraintAndParallelDeopt() throws {
    let letSource = """
      ---- MODULE LetNextTest ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      A == x' = 1
      B == x' = 2
      Next == LET unused == 1 IN A \\/ B
      Inv == x = 0
      ====
      """
    let letConfig = "INIT Init\nNEXT Next\nINVARIANT Inv\n"
    try assertMatchesGeneral(source: letSource, config: letConfig)
    let letResult = try runCheck(source: letSource, config: letConfig)
    XCTAssertEqual(letResult.status, .invariantViolation)
    XCTAssertEqual(letResult.violation?.name, "Inv")

    let primedConstraintSource = """
      ---- MODULE PrimedConstraintTest ----
      EXTENDS Naturals
      VARIABLE x
      Init == x = 0
      Next == x' = x + 1
      Con == x' < 2
      ====
      """
    let primedConstraintConfig = "INIT Init\nNEXT Next\nCONSTRAINT Con\n"
    XCTAssertThrowsError(
      try compileTyped(source: primedConstraintSource, config: primedConstraintConfig))
    let primedResult = try runCheck(source: primedConstraintSource, config: primedConstraintConfig)
    XCTAssertEqual(primedResult.status, .error)
    XCTAssertEqual(primedResult.failure?.exitCode, 75)

    let divZeroSource = """
      ---- MODULE DivZeroParallelTest ----
      EXTENDS Integers
      VARIABLE x
      Init == x = 0
      Next == x' = 1 \\div 0
      ====
      """
    let divZeroConfig = "INIT Init\nNEXT Next\n"
    let divZeroResult = try runCheck(source: divZeroSource, config: divZeroConfig, workers: 2)
    XCTAssertEqual(divZeroResult.status, .error)
    XCTAssertEqual(divZeroResult.failure?.exitCode, 255)
  }

  func testConformanceRegressionsMatchGeneral() throws {
    let cases: [(name: String, source: String, config: String)] = [
      (
        "InitReadBeforeAssign",
        """
        ---- MODULE InitReadBeforeAssign ----
        EXTENDS Naturals
        VARIABLES x, y
        Init == x = y /\\ y = 1
        Next == UNCHANGED <<x, y>>
        ====
        """,
        "INIT Init\nNEXT Next\n"
      ),
      (
        "NextReadBeforeAssign",
        """
        ---- MODULE NextReadBeforeAssign ----
        EXTENDS Naturals
        VARIABLES x, y
        Init == x = 0 /\\ y = 0
        Next == y' = x' /\\ x' = 1
        ====
        """,
        "INIT Init\nNEXT Next\n"
      ),
      (
        "NextGuardReadsLaterPrime",
        """
        ---- MODULE NextGuardReadsLaterPrime ----
        EXTENDS Naturals
        VARIABLE x
        Init == x = 0
        Next == x' > 0 /\\ x' = 1
        ====
        """,
        "INIT Init\nNEXT Next\n"
      ),
      (
        "LetPrimeReread",
        """
        ---- MODULE LetPrimeReread ----
        EXTENDS Integers
        VARIABLE x
        Init == x = 0
        Next == LET n == x' IN /\\ x' = (x + 1) % 2 /\\ n = (x + 1) % 2
        Spec == Init /\\ [][Next]_x
        ====
        """,
        "SPECIFICATION Spec\n"
      ),
      (
        "IncomparableIntervalMember",
        """
        ---- MODULE IncomparableIntervalMember ----
        EXTENDS Integers
        VARIABLE x
        Init == x = 0
        Next == UNCHANGED x
        Inv == "a" \\in 1..2
        ====
        """,
        "INIT Init\nNEXT Next\nINVARIANT Inv\n"
      ),
      (
        "IncomparableSetMember",
        """
        ---- MODULE IncomparableSetMember ----
        EXTENDS Integers
        VARIABLE x
        Init == x = 0
        Next == UNCHANGED x
        Inv == "a" \\in {1, 2}
        ====
        """,
        "INIT Init\nNEXT Next\nINVARIANT Inv\n"
      ),
      (
        "ModelValueSetCompare",
        """
        ---- MODULE ModelValueSetCompare ----
        EXTENDS Integers
        CONSTANT mv
        VARIABLE x
        Init == x = 0
        Next == UNCHANGED x
        Inv == {mv} # {1} /\\ {1} # {mv} /\\ mv \\notin {1, 2}
        ====
        """,
        "INIT Init\nNEXT Next\nCONSTANT mv = mv\nINVARIANT Inv\n"
      ),
      (
        "EmptyFirstBoundError",
        """
        ---- MODULE EmptyFirstBoundError ----
        EXTENDS Integers
        VARIABLE x
        Init == x = 0
        Next == UNCHANGED x
        Inv == \\A a \\in {}, b \\in 1 \\div 0 .. 1 : TRUE
        ====
        """,
        "INIT Init\nNEXT Next\nINVARIANT Inv\n"
      ),
      (
        "FunctionToSeqCopy",
        """
        ---- MODULE FunctionToSeqCopy ----
        EXTENDS Integers
        VARIABLES x, y
        Init == x = [e \\in {1} |-> 0] /\\ y = <<>>
        Next == x' = x /\\ y' = x'
        ====
        """,
        "INIT Init\nNEXT Next\n"
      ),
      (
        "InstanceSubPrime",
        """
        ---- MODULE InstanceSubPrime ----
        EXTENDS Naturals
        VARIABLE x
        ---- MODULE Inner ----
        VARIABLE v
        Same == v' = v
        ====
        M == INSTANCE Inner WITH v <- x + 1
        Init == x = 0
        Next == x' = 1 - x /\\ M!Same
        ====
        """,
        "INIT Init\nNEXT Next\n"
      ),
      (
        "InitAllAssignedDisjunction",
        """
        ---- MODULE InitAllAssignedDisjunction ----
        VARIABLE x
        Init == x = 0 /\\ (1 = 1 \\/ 2 = 2 \\/ 3 = 3)
        Next == UNCHANGED x
        ====
        """,
        "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\n"
      ),
    ]
    for item in cases {
      try assertMatchesGeneral(source: item.source, config: item.config)
    }
    let allAssignedResult = try runCheck(
      source: cases[cases.count - 1].source, config: cases[cases.count - 1].config)
    XCTAssertEqual(allAssignedResult.initialStates?.generated, 1)
    XCTAssertEqual(allAssignedResult.initialStates?.distinct, 1)
  }

  private let steps = "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE"

  func testMixedValues() throws {
    try assertTyped(
      """
      CONSTANTS nil, ready
      VARIABLES slot, args, owner
      Init == slot = nil /\\ args = <<>> /\\ owner = [i \\in 1..3 |-> nil]
      Take(i) == slot = nil /\\ slot' = i /\\ args' = <<i, "take">>
                 /\\ owner' = [owner EXCEPT ![i] = ready]
      Give == slot # nil /\\ slot' = nil /\\ args' = <<slot>>
              /\\ owner' = [owner EXCEPT ![args[1]] = args[2]]
      Next == Give \\/ \\E i \\in 1..3 : Take(i)
      """, "CONSTANTS nil = nil ready = ready\n" + steps,
      violated: "owner[2] # \"take\" \\/ slot = nil")
  }

  func testSetsOfSetsAndRecords() throws {
    try assertTyped(
      """
      CONSTANTS a1, a2, a3
      Acceptors == {a1, a2, a3}
      Quorums == {{a1, a2}, {a1, a3}, {a2, a3}}
      VARIABLES messages, best
      Init == messages = {} /\\ best = [a \\in Acceptors |-> -1]
      Vote(a, b) == /\\ best[a] < b
                    /\\ best' = [best EXCEPT ![a] = b]
                    /\\ messages' = messages \\cup {[type |-> "vote", bal |-> b, acc |-> a]}
      Decide(b) == /\\ [type |-> "done", bal |-> b] \\notin messages
                   /\\ \\E q \\in Quorums :
                        LET votes == {m \\in messages : m.type = "vote" /\\ m.bal = b /\\ m.acc \\in q}
                        IN \\A a \\in q : \\E m \\in votes : m.acc = a
                   /\\ messages' = messages \\cup {[type |-> "done", bal |-> b]}
                   /\\ UNCHANGED best
      Next == \\/ \\E a \\in Acceptors, b \\in 0..2 : Vote(a, b)
              \\/ \\E b \\in 0..2 : Decide(b)
      """, "CONSTANTS a1 = a1 a2 = a2 a3 = a3\n" + steps,
      violated: "\\A m \\in messages : m.type = \"done\" => m.bal < 2", extends: "Integers")
  }

  func testLargeSet() throws {
    try assertTyped(
      """
      VARIABLES seen, last
      Small == Cardinality(seen) < 6
      Init == seen = {} /\\ last = <<0, 0>>
      Next == \\E x \\in 0..1, y \\in 0..79 :
                /\\ y % 13 = 0 /\\ <<x, y>> \\notin seen
                /\\ seen' = seen \\cup {<<x, y>>} \\cup {<<1 - x, y + 1>>}
                /\\ last' = <<x, y>>
      """, "CONSTRAINT Small\n" + steps,
      violated: "Cardinality(seen) < 5 \\/ last[2] # 78",
      extends: "Integers, FiniteSets")
  }

  func testMappedSetsAndRecursion() throws {
    try assertTyped(
      """
      Maximum(S) == LET Max[T \\in SUBSET S] == IF T = {} THEN -1
                          ELSE LET n == CHOOSE n \\in T : TRUE
                                   rest == Max[T \\ {n}]
                               IN IF n >= rest THEN n ELSE rest
                    IN Max[S]
      RECURSIVE Sum(_, _)
      Sum(f, S) == IF S = {} THEN 0
                   ELSE LET x == CHOOSE x \\in S : TRUE IN f[x] + Sum(f, S \\ {x})
      RECURSIVE Steps(_, _)
      Steps(n, limit) == IF n >= limit THEN n ELSE Steps(n + 2, limit)
      VARIABLES items, top, total
      Init == items = {} /\\ top = -1 /\\ total = [i \\in 1..3 |-> 0]
      Next == \\E i \\in 1..3 :
                /\\ i \\notin items
                /\\ items' = items \\cup {i}
                /\\ top' = Maximum({j * 2 : j \\in items'})
                /\\ total' = [total EXCEPT ![i] = Steps(Sum(total, 1..3) % 3, 5)]
      """, steps, violated: "top < 6")
  }

  func testTuplesAsKeysAndPatterns() throws {
    try assertTyped(
      """
      Cells == {<<x, y>> : x, y \\in 1..2}
      VARIABLE grid
      near[<<x, y>> \\in (0..3) \\X (0..3)] ==
        CASE x = 0 \\/ y = 0 \\/ x > 2 \\/ y > 2 -> 0
          [] grid[<<x, y>>] -> 1
          [] OTHER -> 0
      Score(p) == LET around == {<<p[1] + x, p[2] + y>> : <<x, y>> \\in {<<0, 1>>, <<1, 0>>, <<0, -1>>}}
                  IN Cardinality({q \\in around : near[q] = 1})
      Init == grid \\in [Cells -> BOOLEAN]
      Next == grid' = [p \\in Cells |-> Score(p) = 1 \\/ (grid[p] /\\ Score(p) = 2)]
      """, steps, violated: "Cardinality({p \\in Cells : grid[p]}) # 3",
      extends: "Integers, FiniteSets")
  }

  func testLazyDefinitions() throws {
    try assertTyped(
      """
      VARIABLES queue, out
      Init == queue = <<>> /\\ out = 0
      Take == LET head == Head(queue)
                  double == head * 2
              IN /\\ queue # <<>>
                 /\\ out' = double + head
                 /\\ queue' = Tail(queue)
      Put == /\\ Len(queue) < 3
             /\\ \\E i \\in {2, 5} : queue' = Append(queue, i) /\\ out' = i
      Next == Take \\/ Put
      """, steps, violated: "out # 15 \\/ Len(queue) # 2", extends: "Integers, Sequences")
  }

  /// Checks a spec with a typed engine that has to find the result without the interpreter.
  private func assertStaysTyped(
    _ name: String, _ body: String, config: String? = nil, _ expected: String,
    file: StaticString = #filePath, line: UInt = #line
  ) throws {
    let config = config ?? steps
    let source = """
      ---- MODULE Operators ----
      EXTENDS Integers, Sequences, FiniteSets
      \(body)
      ====
      """
    var options = CheckOptions(source: .text(source), config: .text(config))
    options.workers = 1
    let search = try StateSearch(options, nil, nil, 0, Clock { 0 })
    guard let typed = try withLargeStack({ try runTypedTierIfEligible(search: search) }) else {
      return XCTFail("\(name) went to the interpreter", file: file, line: line)
    }
    let general = try runCheck(source: source, config: config, disableTyped: true)
    XCTAssertEqual(
      "\(typed.status) \(typed.generatedStates) \(typed.distinctStates) \(typed.depth)", expected,
      name, file: file, line: line)
    XCTAssertEqual(try describe(typed), try describe(general), name, file: file, line: line)
  }

  func testOperatorArguments() throws {
    let counter = "VARIABLE x\nInit == x = 0\n"
    let apply = "Apply(op(_), a) == op(a)\nJoin(op(_, _), a, b) == op(a, b)\n"
    try assertStaysTyped(
      "definition", counter + apply + "Up(n) == (n + 1) % 4\nNext == x' = Apply(Up, x)",
      "success 5 4 4")
    try assertStaysTyped(
      "definition that reads the state",
      counter + apply + "Up(n) == (n + x + 1) % 4\nNext == x' = Apply(Up, 0)", "success 5 4 4")
    try assertStaysTyped(
      "definition that reads the next state",
      counter + "VARIABLE y\nFirst == Init /\\ y = 0\n" + apply
        + "Sum(n) == (n + x) % 4\nNext == x' = (x + 1) % 4 /\\ y' = Apply(Sum, 2)'",
      config: "INIT First\nNEXT Next", "success 6 5 5")
    try assertStaysTyped(
      "lambda that reads the names of its caller",
      counter + "Twice(op(_), n) == LET step == op(n) IN op(step)\n"
        + "Next == \\E step \\in 1..2 : x' = Twice(LAMBDA n : (n + step) % 5, x)", "success 11 5 3")
    try assertStaysTyped(
      "lambda that reads @",
      "VARIABLE f\nInit == f = [i \\in 1..2 |-> 0]\n" + apply
        + "Next == \\E i \\in 1..2 : f' = [f EXCEPT ![i] = Apply(LAMBDA n : (@ + n) % 3, i)]",
      "success 19 9 5")
    try assertStaysTyped(
      "built-in operators",
      counter + apply
        + "Next == x' = Join(+, x, 1) % 4 /\\ Join(<, x, 9) /\\ Join(=>, x = 9, x = x)",
      "success 5 4 4")
    try assertStaysTyped(
      "built-in operators by name",
      "VARIABLES q, s\nInit == q = <<>> /\\ s = {}\n" + apply
        + "TypeOK == q \\in Seq(0..2) /\\ s \\in SUBSET (0..2)\n"
        + "Next == /\\ Apply(Len, q) < 3 /\\ q' = Append(q, Apply(Len, q)) /\\ s' = Join(\\cup, s, {Apply(Len, q)})",
      config: "INVARIANT TypeOK\n" + steps, "success 4 4 4")
    try assertStaysTyped(
      "operator passed on",
      counter + apply + "Outer(op(_), n) == Apply(op, Apply(LAMBDA m : op(m), n))\n"
        + "Up(n) == (n + 1) % 5\nNext == x' = Outer(Up, x)", "success 6 5 5")
    try assertStaysTyped(
      "operators of a LET",
      counter + apply + "Next == LET up(n) == (n + x + 1) % 7\n"
        + "            both(op(_), n) == op(op(n))\n        IN x' = both(up, Apply(up, 1))",
      "success 7 6 6")
    try assertStaysTyped(
      "action",
      counter + "VARIABLE y\nFirst == Init /\\ y = 0\nBoth(act(_)) == act(1) \\/ act(2)\n"
        + "Step(n) == \\E m \\in 0..n : x' = (x + m) % 3 /\\ y' = n\nNext == Both(Step)",
      config: "INIT First\nNEXT Next", "success 36 7 3")
    try assertStaysTyped(
      "operators of a LET under a quantifier",
      counter + apply
        + "Good(n) == LET up(m) == m + n\n               both(op(_), m) == Apply(op, op(m))\n           IN both(up, x) >= x\n"
        + "Next == (\\A n \\in 0..x : Good(n)) /\\ x' = (x + 1) % 4", "success 5 4 4")
    try assertStaysTyped(
      "branches under a quantifier over a set of the state",
      "VARIABLES s, n\nInit == s = {1} /\\ n = 0\nTypeOK == s \\in SUBSET (0..3)\n" + apply
        + "Above(m) == \\E k \\in {0, m} : n # k \\/ n = m\nOuter(op(_), m) == Apply(op, m)\n"
        + "Next == \\E m \\in s : Outer(Above, m) /\\ n' = m /\\ s' = s \\cup {(m + 1) % 4}",
      config: "INVARIANT TypeOK\n" + steps, "success 49 8 5")
    try assertStaysTyped(
      "largest element",
      "VARIABLE s\nInit == s = <<0, 0, 0>>\nTypeOK == s \\in [1..3 -> 0..2]\n"
        + "Less(a, b) == a < b\n"
        + "Largest(q, less(_, _)) == q[CHOOSE i \\in 1..Len(q) : \\A j \\in 1..Len(q) : ~less(q[i], q[j])]\n"
        + "Next == \\E i \\in 1..3 : s[i] < 2 /\\ s' = [s EXCEPT ![i] = @ + 1]\n"
        + "Ok == \\A n \\in 0..2 : Largest(s, Less) = n => s \\in [1..3 -> 0..n] \\ [1..3 -> 0..(n - 1)]",
      config: "INVARIANTS TypeOK Ok\n" + steps, "success 55 27 7")
  }

  /// `List(x)` has no typed form, because its domain depends on the state.
  private let readers = """
    VARIABLE x
    List(n) == [i \\in 1..n |-> i * i]
    Init == x = 0
    Up == x < 4 /\\ x' = x + 1
    Back == x = 4 /\\ x' = 0

    """

  func testReaderWithoutTypedCodeKeepsTheTypedSearch() throws {
    try assertStaysTyped(
      "reader that is false",
      readers + "Read == \\E n \\in 1..3 : Len(List(x)) = 7 + n\nNext == Up \\/ Read \\/ Back",
      "success 6 5 5")
    try assertStaysTyped(
      "reader that fails in no state",
      readers
        + "Read == \\E n \\in 1..3 : LET m == List(x + n)[n] IN m # n * n\nNext == Read \\/ Up \\/ Back",
      "success 6 5 5")
    try assertStaysTyped(
      "reader under a temporal property",
      readers
        + "Read == Len(List(x)) > 4\nNext == Up \\/ Back \\/ Read\nSpec == Init /\\ [][Next]_x /\\ WF_x(Next)\nLive == []<>(x = 4)",
      config: "SPECIFICATION Spec\nPROPERTY Live", "success 6 5 5")
  }

  func testReadersPrintWhatTheInterpreterPrints() throws {
    let cases = [
      "Read == List(x) = <<1, 4, 9>>",
      "Read == x = 3 /\\ Assert(List(x) = <<1, 4>>, \"no\")",
      "Read == x = 3 /\\ List(x)[4] = 1",
      "Read == \\E n \\in 1..2 : x = 2 /\\ List(x)[n] = 4",
      "Read == x = 2 /\\ PrintT(List(x)) /\\ FALSE",
      "Read == TLCGet(\"level\") = 3 /\\ List(x) = <<1, 4>>",
      "Read == TLCGet(\"distinct\") = 3 /\\ List(x) = <<1, 4>>",
      "Read == TLCSet(7, List(x)) /\\ FALSE",
      "Read == x = 2 /\\ [[List(x) EXCEPT ![1] = 2] EXCEPT ![9] = 2] = <<>>",
      "Read == List(x)",
      "Read == x = 4 /\\ List(x) = 1",
      "Read == List(x) = <<9>> /\\ x' = 1",
      "RECURSIVE Down(_)\nDown(n) == Down(n + 1)\nRead == x = 2 /\\ Down(Len(List(x))) = 1",
      "Read == (x > 2 /\\ Len(List(x)) < 0) \\/ Len(List(x)) = 4",
    ]
    for read in cases {
      for (next, config) in [
        ("Up \\/ Read \\/ Back", steps), ("Read \\/ Up", "INIT Init\nNEXT Next"),
        ("Up \\/ Read", "INIT Init\nNEXT Next"),
      ] {
        let source =
          "---- MODULE Readers ----\nEXTENDS Integers, Sequences, TLC\n\(readers)\(read)\nNext == \(next)\n====\n"
        // Each run of the recursion fills the stack.
        let isDeep = read.hasPrefix("RECURSIVE")
        if isDeep && config != steps { continue }
        for workers in isDeep ? [1] : [1, 2] {
          var logs: [[String]] = []
          for isDisabled in [false, true] {
            var options = CheckOptions(source: .text(source), config: .text(config))
            var log: [String] = []
            options.workers = workers
            options.isTypedTierDisabled = isDisabled
            options.onPrint = { log.append("print \($0)") }
            options.onProgress = { if case .warning(let text) = $0 { log.append("\(text)") } }
            log.append(try describe(try parallelCheck(options)))
            logs.append(log)
          }
          XCTAssertEqual(logs[0], logs[1], "\(read) in \(next) with \(workers) workers")
        }
      }
    }
  }

  func testOperatorArgumentsThatFail() throws {
    let cases = [
      "x' = Apply(LAMBDA n : Head(<<>>), 1)",
      "x' = x + 1 /\\ (x = 2 => Apply(LAMBDA n : 1 \\div (x - 2), 1) = 1)",
      "x' = x /\\ Join(=>, x = 1, 1 \\div x = 1)",
      "x' = x /\\ Join(=>, FALSE, 1 \\div x = 1)",
      "x' = x /\\ Join(/\\, x = 1, 1 \\div x = 1)",
      "x' = x /\\ Join(\\/, x = 0, 1 \\div x = 1)",
      "x' = Skip(LAMBDA n : n, 1 \\div x)",
      "x' = Skip(LAMBDA n : 1, 1 \\div x)",
      "x' = Apply(TLCGet, \"level\") % 3",
      "x' = Apply(Same, {3}) /\\ x < 9",
      "x < 3 /\\ Join(=, x', x + 1)",
      "Join(\\/, x' = 0, x' = 1)",
      "x < 3 /\\ Join(LAMBDA a, b : a = b, x', x + 1)",
      "\\A i \\in 1..2 : Apply(Act, i)",
      "x' = 1 /\\ \\A i \\in 1..2 : Apply(Act, i)",
      "LET a == Apply(Act, 1) IN a \\/ a",
      "x < 3 /\\ CASE Apply(Act, 1) -> TRUE",
      "x' = Down(Same, 20)",
      "x' = Down(Same, 20 + x)",
    ]
    for next in cases {
      let source = """
        ---- MODULE Failing ----
        EXTENDS Integers, Sequences, TLC
        VARIABLE x
        Apply(op(_), a) == op(a)
        Join(op(_, _), a, b) == op(a, b)
        Skip(op(_), a) == op(a)
        Same(a) == a
        Act(n) == \\E m \\in {1, 2} : x' = m \\/ x' = n
        RECURSIVE Down(_, _)
        Down(op(_), n) == IF n = 0 THEN op(0) ELSE Down(op, n - 1)
        Init == x = 0
        Next == \(next)
        ====
        """
      let typed = try runCheck(source: source, config: steps)
      let general = try runCheck(source: source, config: steps, disableTyped: true)
      XCTAssertEqual(try describe(typed), try describe(general), next)
    }
  }

  func testOperatorArgumentsOfAnInstance() throws {
    try assertTyped(
      """
      VARIABLES a, b
      ---- MODULE Inner ----
      EXTENDS Integers
      CONSTANTS Limit, Change(_)
      VARIABLE v
      Apply(op(_), n) == op(n)
      Below(n) == n + v <= Limit + v
      Next == Apply(Below, v + 1) /\\\\ v' = Apply(Change, v)
      ====
      Up(n) == n + 1
      First == INSTANCE Inner WITH v <- a, Limit <- 3, Change <- Up
      Second(by) == INSTANCE Inner WITH v <- b, Limit <- 2, Change <- LAMBDA n : n + by
      Init == a = 0 /\\\\ b = 0
      Next == (First!Next /\\\\ UNCHANGED b) \\\\/ (\\\\E by \\\\in {1, 2} : Second(by)!Next /\\\\ UNCHANGED a)
      """.replacingOccurrences(of: "\\\\", with: "\\"), steps, violated: "a + b < 4")
  }

  func testSequencesOfRecords() throws {
    try assertTyped(
      """
      Message == {[type |-> "ack", clock |-> 0]} \\union {[type |-> "req", clock |-> c] : c \\in 1..3}
      VARIABLES network, clock
      TypeOK == network \\in [1..2 -> [1..2 -> Seq(Message)]] /\\ clock \\in [1..2 -> 1..4]
      Init == network = [p \\in 1..2 |-> [q \\in 1..2 |-> <<>>]] /\\ clock = [p \\in 1..2 |-> 1]
      Send(p, q) == /\\ Len(network[p][q]) < 2 /\\ clock[p] < 4
                    /\\ network' = [network EXCEPT ![p][q] = Append(@, [type |-> "req", clock |-> clock[p]])]
                    /\\ clock' = [clock EXCEPT ![p] = @ + 1]
      Receive(p, q) == /\\ network[q][p] # <<>>
                       /\\ LET m == Head(network[q][p])
                          IN /\\ m.type = "req"
                             /\\ network' = [network EXCEPT ![q][p] = Tail(@), ![p][q] = Append(@, [type |-> "ack", clock |-> 0])]
                             /\\ clock' = [clock EXCEPT ![p] = IF m.clock > @ THEN m.clock ELSE @]
      Next == \\E p \\in 1..2 : \\E q \\in 1..2 \\ {p} : Send(p, q) \\/ Receive(p, q)
      """, "INVARIANT TypeOK\n" + steps,
      violated: "network[2][1] = <<>> \\/ network[2][1][1].type = \"req\"",
      extends: "Integers, Sequences")
  }

  func testBranchesOfActions() throws {
    // TLC counts a successor for each witness under a \A, but tests what follows the last assignment.
    try assertTyped(
      """
      VARIABLES x, y
      Init == x \\in 0..2 /\\ y = 0 /\\ (x < 5 \\/ y < 5)
      Many == /\\ \\A i \\in {1, 2} : \\E j \\in 0..3 : j >= x + i
              /\\ x' = (x + 1) % 3 /\\ y' = y
      Tested == /\\ x' = x /\\ y' = (y + 1) % 4
                /\\ (x = 0 \\/ y = 0 \\/ TRUE) /\\ \\E k \\in 1..3 : k > x
      Implied == /\\ x > 0 => (y' = 0 \\/ y' = 1) /\\ x' = 0
                 /\\ x = 0 => x' = 1 /\\ y' = 0
      Picked == CASE x = 0 -> x' = 1 /\\ UNCHANGED y
                  [] OTHER -> (x' = 0 \\/ x' = 2) /\\ y' = y
      Next == Many \\/ Tested \\/ Implied \\/ Picked
      """, steps, violated: "y < 3")
  }

  func testInstanceWithSubstitution() throws {
    try assertTyped(
      """
      VARIABLES a, b
      ---- MODULE Inner ----
      EXTENDS Integers
      CONSTANT Limit
      VARIABLE v
      Next == v < Limit /\\ v' = v + 1
      Low == v <= Limit
      ====
      First == INSTANCE Inner WITH v <- a, Limit <- 3
      Second == INSTANCE Inner WITH v <- b, Limit <- 2
      Init == a = 0 /\\ b = 0
      Next == (First!Next /\\ UNCHANGED b) \\/ (Second!Next /\\ UNCHANGED a)
      Both == First!Low /\\ Second!Low
      """, "INVARIANT Both\n" + steps, violated: "a + b < 4")
  }

  func testActionPropertyAndInitialPredicate() throws {
    let source = """
      ---- MODULE Properties ----
      EXTENDS Integers
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Next == \\/ x' = (x + 1) % 4 /\\ UNCHANGED y
              \\/ y < 3 /\\ y' = y + 1 /\\ UNCHANGED x
      Spec == Init /\\ [][Next]_<<x, y>>
      Grows == y = 0 /\\ [][y' >= y]_y
      Stops == [][y' # 3]_y
      Starts == x = 1
      ====
      """
    for (property, status) in [
      ("Grows", CheckStatus.success), ("Stops", .livenessViolation), ("Starts", .livenessViolation),
    ] {
      let config = "SPECIFICATION Spec\nPROPERTY \(property)\n"
      _ = try compileTyped(source: source, config: config)
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertEqual(typed.status, status, property)
      XCTAssertEqual(try describe(typed), try describe(general), property)
    }
  }

  func testLiveness() throws {
    let source = """
      ---- MODULE Live ----
      EXTENDS Integers
      VARIABLES x, on
      vars == <<x, on>>
      Init == x = 0 /\\ on = FALSE
      Step == x < 4 /\\ x' = x + 1 /\\ UNCHANGED on
      Flip == on' = ~on /\\ UNCHANGED x
      Reset == x = 4 /\\ on /\\ x' = 0 /\\ UNCHANGED on
      Next == Step \\/ Flip \\/ Reset
      Spec == Init /\\ [][Next]_vars /\\ WF_vars(Step)
      Fair == Spec /\\ SF_vars(Reset) /\\ WF_vars(Flip)
      Arrives == <>(x = 4)
      Returns == []<>(x = 0)
      Leads == (x = 1) ~> (x = 3)
      ====
      """
    for (spec, property, status) in [
      ("Spec", "Arrives", CheckStatus.success), ("Spec", "Leads", .success),
      ("Spec", "Returns", .livenessViolation), ("Fair", "Returns", .success),
      ("Next", "Arrives", .livenessViolation),
    ] {
      let config =
        spec == "Next"
        ? "INIT Init\nNEXT Next\nPROPERTY \(property)\n"
        : "SPECIFICATION \(spec)\nPROPERTY \(property)\n"
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertEqual(typed.status, status, "\(spec) \(property)")
      XCTAssertEqual(try describe(typed), try describe(general), "\(spec) \(property)")
    }
  }

  func testSymmetry() throws {
    let source = """
      ---- MODULE Symmetric ----
      EXTENDS Integers, TLC
      CONSTANTS Nodes, Values, none
      VARIABLES votes, sent, leader
      Init == votes = [n \\in Nodes |-> none] /\\ sent = {} /\\ leader = none
      Vote(n, v) == /\\ votes[n] = none
                    /\\ votes' = [votes EXCEPT ![n] = v]
                    /\\ sent' = sent \\cup {[from |-> n, value |-> v]}
                    /\\ UNCHANGED leader
      Lead(n) == /\\ leader = none /\\ votes[n] # none /\\ leader' = n /\\ UNCHANGED <<votes, sent>>
      Forget(m) == sent' = sent \\ {m} /\\ UNCHANGED <<votes, leader>>
      Next == \\/ \\E n \\in Nodes, v \\in Values : Vote(n, v)
              \\/ \\E n \\in Nodes : Lead(n)
              \\/ \\E m \\in sent : Forget(m)
      Same == Permutations(Nodes) \\cup Permutations(Values)
      Spec == Init /\\ [][Next]_<<votes, sent, leader>>
      Once == [][leader = none]_leader
      Broken == leader = none \\/ sent # {}
      ====
      """
    let base = """
      SPECIFICATION Spec
      CONSTANTS Nodes = {n1, n2, n3} Values = {v1, v2} none = none
      SYMMETRY Same
      PROPERTY Once
      CHECK_DEADLOCK FALSE

      """
    for (config, status) in [
      (base, CheckStatus.success), (base + "INVARIANT Broken\n", .invariantViolation),
    ] {
      _ = try compileTyped(source: source, config: config)
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertEqual(typed.status, status)
      XCTAssertEqual(try describe(typed), try describe(general))
    }
  }

  func testErrorsGoToTheInterpreter() throws {
    let cases = [
      ("subsequence past the end", "x' = Len(SubSeq(<<x>>, 1, 2))"),
      ("missing field", "\\E m \\in {[a |-> 1], [b |-> 2]} : x' = m.a"),
      ("application outside of the domain", "x' = [i \\in 1..2 |-> i][x + 3]"),
      ("argument outside of a definition's domain", "x' = Half[x + 3]"),
      ("comparison of kinds", "x' = IF x = \"a\" THEN 1 ELSE 2"),
      ("no case", "x' = CASE x = 7 -> 1"),
      ("message of an assertion that holds", "Assert(TRUE, Head(<<>>)) /\\ x' = x"),
      ("assertion that fails", "x' = x + 1 /\\ Assert(x < 3, <<\"x\", x>>)"),
      ("lazy definition that is read", "LET bad == Head(<<>>) IN x = 0 /\\ x' = bad"),
    ]
    for (name, next) in cases {
      let source = """
        ---- MODULE Failing ----
        EXTENDS Integers, Sequences, TLC
        Half[i \\in 0..2] == i \\div 2
        VARIABLE x
        Init == x = 0
        Next == \(next)
        ====
        """
      let typed = try runCheck(source: source, config: steps)
      let general = try runCheck(source: source, config: steps, disableTyped: true)
      XCTAssertEqual(general.status, .error, name)
      XCTAssertEqual(try describe(typed), try describe(general), name)
    }
  }

  func testFallbackPrintsWhatTheInterpreterPrints() throws {
    let cases = [
      (
        "printed constant", "Init == x = 0\nNext == x' = PrintT(<<1, 2>>) /\\ x' = x",
        "INIT Init\nNEXT Next"
      ),
      (
        "endless recursion",
        "RECURSIVE Down(_)\nDown(n) == Down(n - 1)\nInit == x = 0\nNext == x' = Down(3)",
        "INIT Init\nNEXT Next"
      ),
      (
        "no initial state",
        "Init == x \\in {}\nNext == x < 2 /\\ x' = x + 1\nSpec == Init /\\ [][Next]_x /\\ WF_x(Next)\nP == []<>(x = 9)",
        "SPECIFICATION Spec\nPROPERTY P"
      ),
      (
        "predicate that is not a boolean",
        "Init == x \\in 0..4\nNext == x' = x\nSpec == Init /\\ [][Next]_x\nP == <>(x + 1)",
        "SPECIFICATION Spec\nPROPERTY P"
      ),
      (
        "error after the initial states", "Init == x \\in 0..4\nNext == x' = 1 \\div (4 - x)",
        "INIT Init\nNEXT Next"
      ),
    ]
    for (name, body, config) in cases {
      let source =
        "---- MODULE Fallback ----\nEXTENDS Integers, TLC\nVARIABLE x\n\(body)\n====\n"
      var logs: [[String]] = []
      for isDisabled in [false, true] {
        var options = CheckOptions(source: .text(source), config: .text(config))
        var log: [String] = []
        options.workers = 1
        options.isTypedTierDisabled = isDisabled
        options.onPrint = { log.append("print \($0)") }
        options.onProgress = { event in
          switch event {
          case .initialStatesStarted: log.append("started")
          case .initialStatesProgress(let progress): log.append("progress \(progress.count)")
          case .initialStatesComputed(let states): log.append("computed \(states.distinct)")
          case .livenessStarted, .livenessFinished: log.append("liveness")
          default: break
          }
        }
        log.append(try describe(try parallelCheck(options)))
        logs.append(log)
      }
      XCTAssertEqual(logs[0], logs[1], name)
    }
  }

  func testCountsAfterFallback() throws {
    // The typed search reports its progress before the interpreter starts over.
    let source = """
      ---- MODULE Late ----
      EXTENDS Integers
      VARIABLES x, y
      Init == x = 0 /\\ y = 0
      Next == \\/ x < 60 /\\ x' = x + 1 /\\ UNCHANGED y
              \\/ y < 60 /\\ y' = y + 1 /\\ UNCHANGED x
              \\/ x = 60 /\\ y = 60 /\\ x' = 1 \\div (x - y) /\\ UNCHANGED y
      Spec == Init /\\ [][Next]_<<x, y>>
      Never == <>(x = 61)
      ====
      """
    for config in [steps, "SPECIFICATION Spec\nPROPERTY Never\nCHECK_DEADLOCK FALSE"] {
      _ = try compileTyped(source: source, config: config)
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertGreaterThan(general.distinctStates, 1024)
      XCTAssertEqual(try describe(typed), try describe(general))
    }
  }

  func testRandomSetsKeepTheirDrawOrder() throws {
    let source = """
      ---- MODULE Drawn ----
      EXTENDS Integers, Randomization
      VARIABLES x, y
      Init == x \\in RandomSubset(3, 1..1000) /\\ y \\in RandomSubset(2, (1..50) \\X (1..50))
      Next == x' = x + 1 /\\ UNCHANGED y
      Never == x < 0
      ====
      """
    let config = steps + "\nINVARIANT Never"
    XCTAssertThrowsError(try compileTyped(source: source, config: config))
    let typed = try runCheck(source: source, config: config)
    let general = try runCheck(source: source, config: config, disableTyped: true)
    XCTAssertEqual(typed.status, .invariantViolation)
    XCTAssertEqual(try describe(typed), try describe(general))
  }

  func testUpdateOfValuesWithSeveralShapes() throws {
    try assertTyped(
      """
      top == [top |-> "top"]
      VARIABLES s, n
      TypeOK == s \\in {top} \\cup [id : {"wait"}, val : 1..2]
      Init == s = top /\\ n = 0
      Next == \\/ s = top /\\ n < 3 /\\ n' = n + 1 /\\ s' = [id |-> "wait", val |-> 2]
              \\/ s # top /\\ UNCHANGED n
                 /\\ s' = IF s.val = 1 THEN top ELSE [s EXCEPT !.val = @ - 1]
      """, "INVARIANT TypeOK\n" + steps, violated: "n < 3 \\/ s = top")
    let source = """
      ---- MODULE Ragged ----
      EXTENDS Integers
      VARIABLE f
      Init == f = [i \\in 1..3 |-> [j \\in 1..i |-> 0]]
      Next == \\E i \\in 1..3 : \\E j \\in 1..i : f[i][j] = 0 /\\ f' = [f EXCEPT ![i][j] = 1]
      ====
      """
    let typed = try runCheck(source: source, config: steps)
    let general = try runCheck(source: source, config: steps, disableTyped: true)
    XCTAssertEqual(general.distinctStates, 64)
    XCTAssertEqual(try describe(typed), try describe(general))
  }

  func testWorkersShareSymmetryAndActionProperties() throws {
    let source = """
      ---- MODULE Shared ----
      EXTENDS Integers, TLC
      CONSTANTS Nodes, none
      VARIABLES owner, count, seen
      vars == <<owner, count, seen>>
      Init == owner = none /\\ count = [n \\in Nodes |-> 0] /\\ seen = {}
      Take(n) == /\\ owner = none /\\ count[n] < 3
                 /\\ owner' = n /\\ count' = [count EXCEPT ![n] = @ + 1] /\\ seen' = seen \\cup {n}
      Give == owner # none /\\ owner' = none /\\ UNCHANGED <<count, seen>>
      Next == Give \\/ \\E n \\in Nodes : Take(n)
      Spec == Init /\\ [][Next]_vars
      Same == Permutations(Nodes)
      Starts == owner = none
      Grows == Starts /\\ [][\\A n \\in Nodes : count'[n] >= count[n]]_vars
      Few == [][\\A n \\in Nodes : count'[n] < 3]_vars
      ====
      """
    let base =
      "SPECIFICATION Spec\nCONSTANTS Nodes = {n1, n2, n3, n4, n5} none = none\nCHECK_DEADLOCK FALSE\n"
    for symmetry in ["", "SYMMETRY Same\n"] {
      for (property, status) in [("Grows", CheckStatus.success), ("Few", .livenessViolation)] {
        let config = base + symmetry + "PROPERTY \(property)\n"
        var hasNote = false
        let shared = try runCheck(source: source, config: config, workers: 4) { progress in
          if case .oneWorker = progress { hasNote = true }
        }
        let single = try runCheck(source: source, config: config)
        XCTAssertFalse(hasNote)
        XCTAssertEqual(shared.status, status)
        XCTAssertEqual(shared.violation?.trace.count, single.violation?.trace.count)
        XCTAssertEqual(shared.fingerprintDistance, single.fingerprintDistance)
        XCTAssertEqual(shared.distinctStates, single.distinctStates)
        XCTAssertEqual(shared.generatedStates, single.generatedStates)
        XCTAssertEqual(shared.depth, single.depth)
      }
    }
  }

  func testSearchThatWorkersCannotShareTakesOne() throws {
    let source = """
      ---- MODULE Alone ----
      EXTENDS Integers, Sequences
      VARIABLES log, n
      Init == log = <<>> /\\ n = 1
      Next == Len(log) < 5 /\\ log' = Append(log, n) /\\ n' = n * 7
      ====
      """
    var notes = 0
    let result = try runCheck(source: source, config: steps, workers: 4) { progress in
      if case .oneWorker = progress { notes += 1 }
    }
    XCTAssertEqual(notes, 1)
    XCTAssertEqual(result.distinctStates, 6)
  }

  func testInterpreterGoesOnWhereTypedSearchStops() throws {
    // A sequence outgrows its word after more than 1,024 states, and the search is not over.
    let source = """
      ---- MODULE Outgrown ----
      EXTENDS Integers, Sequences
      VARIABLES queue, n
      TypeOK == queue \\in Seq(1..3) /\\ n \\in 0..60
      Init == queue = <<>> /\\ n = 0
      Next == \\/ n < 60 /\\ n' = n + 1 /\\ UNCHANGED queue
              \\/ Len(queue) < 20 /\\ queue' = Append(queue, (Len(queue) % 3) + 1) /\\ UNCHANGED n
      Short == Len(queue) < 19 \\/ n < 40
      ====
      """
    for invariant in ["TypeOK", "Short"] {
      let config = steps + "\nINVARIANT \(invariant)"
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertGreaterThan(general.distinctStates, 1024)
      XCTAssertEqual(typed.status, invariant == "TypeOK" ? .success : .invariantViolation)
      XCTAssertEqual(try describe(typed), try describe(general))
    }
  }

  func testInterpreterSearchesFromTheStartAfterADeopt() throws {
    let source = """
      ---- MODULE Q2 ----
      EXTENDS Integers, FiniteSets
      VARIABLES y, s
      Init == y = 0 /\\ s = {}
      Next == (y' = IF Cardinality(s) = 0 THEN 1 ELSE 0) /\\ UNCHANGED s
      Fair == Init /\\ [][Next]_<<y, s>> /\\ WF_<<y, s>>(Next)
      Spec == Init /\\ [][Next]_<<y, s>>
      False == <>(y = 5)
      Holds == <>(y = 1)
      Small == y < 2
      ====
      """
    let expected: [(config: String, status: CheckStatus)] = [
      ("SPECIFICATION Spec\nPROPERTY False", .livenessViolation),
      ("SPECIFICATION Fair\nPROPERTY False", .livenessViolation),
      ("SPECIFICATION Fair\nPROPERTY Holds", .success),
      ("SPECIFICATION Fair\nPROPERTY Holds\nCONSTRAINT Small", .success),
      ("SPECIFICATION Spec\nINVARIANT Small", .success),
    ]
    for (config, status) in expected {
      for workers in [1, 4] {
        let typed = try runCheck(source: source, config: config, workers: workers)
        let general = try runCheck(
          source: source, config: config, workers: workers, disableTyped: true)
        XCTAssertEqual(typed.status, status, config)
        XCTAssertEqual(typed.distinctStates, 2, config)
        XCTAssertEqual(try describe(typed), try describe(general), config)
      }
    }
  }

  func testSearchWithoutItsInitialStatesIsAnError() throws {
    func createStateSearch(_ initial: String, _ constraint: String) throws -> StateSearch {
      let source = """
        ---- MODULE Missed ----
        EXTENDS Integers
        VARIABLE x
        Init == \(initial)
        Next == x' = x
        In == \(constraint)
        ====
        """
      let options = CheckOptions(
        source: .text(source), config: .text("INIT Init\nNEXT Next\nCONSTRAINT In"))
      return try StateSearch(options, nil, nil, 0, Clock { 0 })
    }
    XCTAssertThrowsError(try createStateSearch("x = 0", "TRUE").requireNoInitialState()) {
      XCTAssertTrue($0 is TlaInvariantError)
    }
    XCTAssertNoThrow(try createStateSearch("x = 0", "x > 0").requireNoInitialState())
    XCTAssertNoThrow(try createStateSearch("x \\in {}", "TRUE").requireNoInitialState())
  }

  func testThousandsOfSequencesMatchGeneral() throws {
    let source = """
      ---- MODULE Arr ----
      EXTENDS Integers, Sequences
      VARIABLE s
      Init == s = <<>>
      Next == \\E x \\in 0..2 : Len(s) < 7 /\\ s' = Append(s, x)
      TypeOK == s \\in Seq(Int)
      ====
      """
    let config = "INIT Init\nNEXT Next\nINVARIANT TypeOK\nCHECK_DEADLOCK FALSE"
    XCTAssertTrue(try compileTyped(source: source, config: config).usesSeqPool)
    try assertMatchesGeneral(source: source, config: config, expectedDistinct: 3280)
  }

  func testPoolKeepsItsSequencesWhenItGrows() {
    let pool = TypedSeqPool(initialCapacity: 16)
    let handles = (0..<5_000).map { number in
      withUnsafePointer(to: Int64(number)) {
        pool.intern(words: $0, length: 1, elementWordCount: 1)
      }
    }
    XCTAssertEqual(Set(handles).count, 5_000)
    for (number, handle) in handles.enumerated() {
      XCTAssertEqual(pool.readWord(handle: Int(handle), wordIndex: 0), Int64(number))
      let found = withUnsafePointer(to: Int64(number)) {
        pool.intern(words: $0, length: 1, elementWordCount: 1)
      }
      XCTAssertEqual(found, handle)
    }
  }

  func testWideIntegers() throws {
    let source = """
      ---- MODULE Wide ----
      EXTENDS Integers, TLC
      VARIABLES x, y
      Low == -4611686018427387904 - 4611686018427387904
      High == 2147483647 * 4294967296 + 4294967295
      Init == x \\in {0, High, Low} /\\ y = 5
      Next == \\/ x < 100 /\\ x > -100 /\\ x' = x + 1 /\\ y' = x % 7
              \\/ x = High /\\ x' = x - 1 /\\ y' = (x \\div 10) % 1000
              \\/ x = Low /\\ x' = x + 3 /\\ y' = (x \\div 10) % 1000
              \\/ x = High - 1 /\\ x' = x \\div 4294967296 /\\ UNCHANGED y
              \\/ x = 50 /\\ x' = High - 7 /\\ y' = 0
      Known == x \\in Int /\\ y \\in Nat /\\ Assert(y < 1000, "large")
      Small == x # Low + 3
      Over == x < 99 \\/ x + High > 0
      ====
      """
    for (invariant, status) in [
      ("Known", CheckStatus.success), ("Small", .invariantViolation), ("Over", .error),
    ] {
      let config = steps + "\nINVARIANT \(invariant)"
      let typed = try runCheck(source: source, config: config, isWide: true)
      let general = try runCheck(source: source, config: config, disableTyped: true, isWide: true)
      XCTAssertEqual(general.status, status, invariant)
      XCTAssertEqual(try describe(typed), try describe(general), invariant)
    }
  }

  func testConstraintReadsTheCounters() throws {
    for constraint in [
      "TLCGet(\"level\") <= 4", "Assert(TLCGet(\"distinct\") <= 40, \"too many\")",
      "TLCGet(\"distinct\") < 30",
    ] {
      let source = """
        ---- MODULE Counted ----
        EXTENDS Integers, TLC
        VARIABLES x, y
        Init == x = 0 /\\ y = 0
        Next == (x' = x + 1 /\\ UNCHANGED y) \\/ (y' = y + 1 /\\ UNCHANGED x)
        Limit == x < 9 /\\ y < 9 /\\ \(constraint)
        ====
        """
      let config = steps + "\nCONSTRAINT Limit"
      _ = try compileTyped(source: source, config: config)
      let typed = try runCheck(source: source, config: config)
      let general = try runCheck(source: source, config: config, disableTyped: true)
      XCTAssertEqual(try describe(typed), try describe(general), constraint)
    }
  }
}
