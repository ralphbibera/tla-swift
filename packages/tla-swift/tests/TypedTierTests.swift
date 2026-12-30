import XCTest

@testable import TLA

final class TypedTierTests: XCTestCase {
  private func runCheck(
    source: String, config: String, workers: Int = 1, disableTyped: Bool = false
  ) throws -> CheckResult {
    var options = CheckOptions(source: .text(source), config: .text(config))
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
    setFingerprintPolynomial(0)
    let atoms = TypedAtoms()
    let strHello = TlaString.get("hello")
    let strPrepared = TlaString.get("prepared")
    let modelP1 = try createModelValue("p1")
    let modelP2 = try createModelValue("p2")
    let idHello = atoms.internString(strHello)
    let idPrepared = atoms.internString(strPrepared)
    let idP1 = atoms.internModel(modelP1)
    let idP2 = atoms.internModel(modelP2)
    atoms.finalize()

    let recA = try createRecord([
      (TlaString.get("kind"), .string(strPrepared)),
      (TlaString.get("from"), .object(modelP1)),
    ])
    let recB = try createRecord([
      (TlaString.get("kind"), .string(TlaString.get("commit")))
    ])
    let setSorted = try sortLikeTlc(ValueArray([.object(recA), .object(recB)]))
    var setValues: [Value] = []
    for item in setSorted { setValues.append(item) }
    guard let hetSetShape = makeTypedSetShape(from: setValues, atoms: atoms, seqPool: nil) else {
      return XCTFail("Failed to construct heterogeneous set shape")
    }
    let fnShape = TypedFunctionShape(
      domainShape: .int,
      domainValues: [.number(0), .number(1)],
      domainKeys: [0, 1],
      flatDomainKeys: [0, 1],
      range: .string,
      packedRangeValues: [.string(strHello), .string(strPrepared)],
      packedRangeIDs: [Int64(idHello), Int64(idPrepared)],
      bitsPerEntry: 2)
    let seqShape = TypedSeqShape(
      elementShape: .model,
      isPacked: true,
      bitsPerElement: 4,
      maxPackedLength: 15,
      alphabetValues: [.object(modelP1), .object(modelP2)],
      alphabetIDs: [Int64(idP1), Int64(idP2)])
    let shapes: [TypedShape] = [
      .int,
      .int,
      .bool,
      .string,
      .model,
      .function(fnShape),
      .bitSet(hetSetShape),
      .smallSeq(seqShape),
    ]
    let seqVal = Value.object(createTuple(ValueArray([.object(modelP2), .object(modelP1)])))
    guard let packedSeqWord = shapes[7].encodeValue(seqVal, atoms: atoms, seqPool: nil)?.first
    else {
      return XCTFail("Failed to encode packed sequence")
    }
    let packedFnVal = Value.object(
      createSortedFunction(
        ValueArray([.number(0), .number(1)]),
        ValueArray([.string(strPrepared), .string(strHello)])))
    guard
      let packedFnWord = shapes[5].encodeValue(packedFnVal, atoms: atoms, seqPool: nil)?.first
    else {
      return XCTFail("Failed to encode packed function")
    }
    let hetSetVal = Value.object(createSortedSet(setSorted))
    guard let hetSetWord = shapes[6].encodeValue(hetSetVal, atoms: atoms, seqPool: nil)?.first
    else {
      return XCTFail("Failed to encode heterogeneous set")
    }
    let stateWords: [Int64] = [
      42,
      -17,
      1,
      Int64(idHello),
      Int64(idP1),
      packedFnWord,
      hetSetWord,
      packedSeqWord,
    ]
    let tlcValues = ValueArray([
      .number(42),
      .number(-17),
      .boolean(true),
      .string(strHello),
      .object(modelP1),
      packedFnVal,
      hetSetVal,
      seqVal,
    ])
    for polyIndex in [0, 1, 7] {
      setFingerprintPolynomial(polyIndex)
      defer { setFingerprintPolynomial(0) }
      let expected = try getTlcFingerprint(tlcValues)
      let tables = try TypedFingerprintTables(polynomialIndex: polyIndex)
      let fp = try TypedStateFingerprinter(
        tables: tables, atoms: atoms, shapes: shapes, order: Array(shapes.indices))
      let actual = stateWords.withUnsafeBufferPointer { buffer -> UInt64 in
        guard let base = buffer.baseAddress else { return 0 }
        return fp.fingerprintState(base, nil)
      }
      XCTAssertEqual(actual, expected, "FP64 mismatch for polynomial \(polyIndex)")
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

  func testSelfMergeHintDoesNotBlowUpAndSwiftModelDefersToGeneral() throws {
    var expr = "grid.a"
    for _ in 0..<6 {
      expr = "IF grid.flag THEN \(expr) ELSE \(expr)"
    }
    let nestedSource = """
      ---- MODULE NestedHintTest ----
      VARIABLE grid
      Init == grid = [a |-> FALSE, flag |-> FALSE]
      Next == grid' = [a |-> \(expr), flag |-> ~grid.flag]
      ====
      """
    let nestedConfig = "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\n"
    _ = try compileTyped(source: nestedSource, config: nestedConfig)
    try assertMatchesGeneral(source: nestedSource, config: nestedConfig, expectedDistinct: 2)

    let recordSetSource = """
      ---- MODULE NestedRecordSetTest ----
      VARIABLE grid
      Init == grid \\in [a : BOOLEAN, flag : BOOLEAN]
      Next == grid' = [a |-> \(expr), flag |-> ~grid.flag]
      ====
      """
    XCTAssertThrowsError(try compileTyped(source: recordSetSource, config: nestedConfig))

    let counterSource = "var count: Int = 0\nfunc inc() { count += 1 }\n"
    let contract = try SwiftSourceCompiler.compile(source: counterSource, moduleName: "SwiftEnd")
    let translated = try contract.translate()
    var swiftOptions = CheckOptions(
      source: .text(translated.module), config: .text(translated.config))
    swiftOptions.isSwiftModel = true
    let parsedConfig = try getModelConfig(swiftOptions)
    let created = try createCheckEnvironment(parsedConfig, swiftOptions, { _ in })
    let search = try createSearch(
      parsedConfig, created.specification.environment, created, nil,
      created.specification.moduleOperators)
    XCTAssertFalse(
      try isTypedTierEligible(
        options: swiftOptions, config: parsedConfig, search: search,
        hasPostconditions: false, hasLiveness: false))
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
}
