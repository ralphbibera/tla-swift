import Foundation
import XCTest

@testable import TLA

private final class ParityTestError: Error {}

private func makePreparedModule(_ text: String, values: OrderedMap<ObjectIdentifier, Value>? = nil)
  throws -> ModuleViewPreparedModule
{
  let tokens = try tokenize(text)
  let module = try parse(text, .tlc, sourceTokens: tokens)
  let levels = ViewLevels(Array(repeating: nil, count: module.definitions.count))
  let viewValues = values.map { ViewValues($0) }
  return ModuleViewPreparedModule(
    name: module.name,
    text: text,
    tokens: tokens,
    module: module,
    levels: levels,
    values: viewValues
  )
}

private func findDefinition(_ module: Module, _ name: String) throws -> Definition {
  guard let definition = module.definitions.first(where: { $0.name == name }) else {
    throw ParityTestError()
  }
  return definition
}

final class ModuleViewParityTests: XCTestCase {
  func testKeepsSharedSourceLineAndFollowsReadsUntilLeaf() throws {
    let text = [
      "---- MODULE SharedLine ----",
      "Unused == 0",
      "Value == 1",
      "First == 2 Second == Value",
      "(* attached *) Alias == Second",
      "Read == Alias",
      "====",
      "",
    ].joined(separator: "\n")
    let view = try createModuleView(try makePreparedModule(text))
    let firstView = try view(["First"], [])
    XCTAssertEqual(
      firstView.module.definitions.map(\.name),
      ["Value", "First", "Second", "Alias"]
    )
    let leafView = try view(["Read"], ["Alias"])
    XCTAssertEqual(
      leafView.module.definitions.map(\.name),
      ["First", "Second", "Alias", "Read"]
    )
    let expectedLeafText =
      text
      .replacingOccurrences(of: "Unused == 0", with: "")
      .replacingOccurrences(of: "Value == 1", with: "")
    XCTAssertEqual(leafView.text, expectedLeafText)
    let combined = try view(["First", "Alias"], ["Alias"])
    XCTAssertEqual(combined.text, firstView.text)
  }

  func testSharesValueDefinitionAcrossViewsAndUnitLists() throws {
    let text = [
      "---- MODULE Prepared ----",
      "Kept == 1",
      "LeftOut == 2",
      "Read(x) == Kept + x",
      "====",
      "",
    ].joined(separator: "\n")
    let tokens = try tokenize(text)
    let module = try parse(text, .tlc, sourceTokens: tokens)
    let keptDef = try findDefinition(module, "Kept")
    let leftOutDef = try findDefinition(module, "LeftOut")
    let map = OrderedMap<ObjectIdentifier, Value>()
    map.set(ObjectIdentifier(keptDef), .number(1))
    map.set(ObjectIdentifier(leftOutDef), .number(2))
    let prepared = ModuleViewPreparedModule(
      name: module.name,
      text: text,
      tokens: tokens,
      module: module,
      levels: ViewLevels(Array(repeating: nil, count: module.definitions.count)),
      values: ViewValues(map)
    )
    let view = try createModuleView(prepared)
    let keptView = try view(["Kept"], [])
    let readView = try view(["Read"], [])
    let kept = keptView.module.definitions[0]
    XCTAssertTrue(readView.module.definitions[0] === kept)
    let unit = readView.module.units[0]
    XCTAssertEqual(unit.kind, .definition)
    XCTAssertTrue(unit.definition === kept)
    if case .number(let number)? = readView.values?.get(kept) {
      XCTAssertEqual(number, 1)
    } else {
      XCTFail("Expected kept value 1 in readView")
    }
  }

  func testKeepsOnlyValuesAndLevelsOfRetainedDefinitions() throws {
    let text = [
      "---- MODULE Prepared ----",
      "Kept == 1",
      "LeftOut == 2",
      "Read(x) == Kept + x",
      "====",
      "",
    ].joined(separator: "\n")
    let tokens = try tokenize(text)
    let module = try parse(text, .tlc, sourceTokens: tokens)
    let keptDef = try findDefinition(module, "Kept")
    let leftOutDef = try findDefinition(module, "LeftOut")
    let map = OrderedMap<ObjectIdentifier, Value>()
    map.set(ObjectIdentifier(keptDef), .number(1))
    map.set(ObjectIdentifier(leftOutDef), .number(2))
    let prepared = ModuleViewPreparedModule(
      name: module.name,
      text: text,
      tokens: tokens,
      module: module,
      levels: ViewLevels(Array(repeating: nil, count: module.definitions.count)),
      values: ViewValues(map)
    )
    let readView = try createModuleView(prepared)(["Read"], [])
    XCTAssertEqual(readView.module.definitions.map(\.name), ["Kept", "Read"])
    XCTAssertEqual(readView.levels?.count, 2)
    XCTAssertNil(readView.levels?[0])
    XCTAssertNil(readView.levels?[1])
    let entries = readView.values?.entries() ?? []
    XCTAssertEqual(entries.count, 1)
    XCTAssertEqual(entries[0].key.name, "Kept")
    if case .number(let value) = entries[0].value {
      XCTAssertEqual(value, 1)
    } else {
      XCTFail("Expected numeric value for Kept")
    }
  }

  func testViewLevelsLazyCacheAndReadNames() {
    let sourceLevels = ViewLevels([
      createSignature("Const", 0, [], []),
      createSignature("Action", 2, [1], [0]),
    ])
    let lazy = ViewLevels(source: sourceLevels, positions: [1, 0])
    XCTAssertTrue(lazy.isLazy)
    XCTAssertEqual(lazy.count, 2)
    XCTAssertEqual(lazy[0]?.level, 2)
    XCTAssertEqual(lazy[1]?.level, 0)
    XCTAssertEqual(lazy[0]?.level, 2)

    let reads = getReadNames("Alpha + Beta(Gamma) + Alpha")
    XCTAssertTrue(reads.contains("Alpha"))
    XCTAssertTrue(reads.contains("Beta"))
    XCTAssertTrue(reads.contains("Gamma"))
  }
}

final class ExportTablesParityTests: XCTestCase {
  func testTableStorageOperations() {
    let tables = ExportTables()
    XCTAssertEqual(tables.size, 0)
    XCTAssertFalse(tables.has("first"))
    tables.set("first", 10)
    tables.set("second", 20)
    XCTAssertEqual(tables.size, 2)
    XCTAssertTrue(tables.has("first"))
    XCTAssertEqual(tables.get("first"), 10)
    XCTAssertEqual(tables.entries.map(\.key), ["first", "second"])
    XCTAssertEqual(tables.entries.map(\.value), [10, 20])
    tables.delete("first")
    XCTAssertEqual(tables.size, 1)
    XCTAssertNil(tables.get("first"))
  }

  func testReleaseDropsArgumentOnlyAfterLastReaderAndCompactsCalls() throws {
    let source = [
      "---- MODULE Inputs ----",
      "Arguments == 1",
      "Calls == 2",
      "Early == 3",
      "EarlyCalls == 7",
      "Last == 4",
      "Outcome == 5",
      "Assumption == 6",
      "====",
    ].joined(separator: "\n")
    let spec = try createEnvironment(
      try parseConfig(""),
      EnvironmentOptions(
        source: .text(source),
        print: { _ in },
        files: FileSystem()
      )
    )
    let env = spec.environment
    let argDef = try XCTUnwrap(env.definitions.get(getRootKey("Arguments", env)))
    let callDef = try XCTUnwrap(env.definitions.get(getRootKey("Calls", env)))
    let earlyDef = try XCTUnwrap(env.definitions.get(getRootKey("Early", env)))
    let lastDef = try XCTUnwrap(env.definitions.get(getRootKey("Last", env)))
    let outcomeDef = try XCTUnwrap(env.definitions.get(getRootKey("Outcome", env)))
    let assumptionDef = try XCTUnwrap(env.definitions.get(getRootKey("Assumption", env)))

    let argIndex = try XCTUnwrap(env.facts.ids.get(ObjectIdentifier(argDef)))
    let callIndex = try XCTUnwrap(env.facts.ids.get(ObjectIdentifier(callDef)))
    let outcomeIndex = try XCTUnwrap(env.facts.ids.get(ObjectIdentifier(outcomeDef)))
    let assumptionIndex = try XCTUnwrap(env.facts.ids.get(ObjectIdentifier(assumptionDef)))

    env.startupValues.items[argIndex] = .number(99)
    env.tlcEvalValues.set(argDef.body, .number(99))

    let fullRow = try createRecord([
      (TlaString.get("thrown"), .boolean(false)),
      (TlaString.get("changed"), .boolean(true)),
      (TlaString.get("returned"), .number(7)),
      (TlaString.get("converted"), .number(42)),
    ])
    let callTable = createSortedFunction(ValueArray([.number(1)]), ValueArray([.object(fullRow)]))
    env.startupValues.items[callIndex] = .object(callTable)
    env.tlcEvalValues.set(callDef.body, .object(callTable))

    let tables = ExportTables()
    tables.addReader("Arguments", .argument, "Early")
    tables.addReader("Arguments", .argument, "Last")
    tables.addReader("Calls", .call, "EarlyCalls")
    let earlyCallsDef = try XCTUnwrap(env.definitions.get(getRootKey("EarlyCalls", env)))
    tables.reports = [ExportReport(outcome: "Outcome", assumption: "Assumption")]

    let release = tables.createRelease(env)
    try release(earlyDef)
    try release(earlyCallsDef)

    XCTAssertNotNil(env.startupValues.items[argIndex])
    XCTAssertTrue(env.tlcEvalValues.has(argDef.body))
    XCTAssertFalse(env.tlcEvalValues.has(callDef.body))

    if case .object(let compacted)? = env.startupValues.items[callIndex],
      compacted.kind == .function
    {
      let row = compacted.asFunction.range[0]
      let thrown = try applyFunction(row, .string(TlaString.get("thrown")))
      let changed = try applyFunction(row, .string(TlaString.get("changed")))
      let returned = try applyFunction(row, .string(TlaString.get("returned")))
      XCTAssertTrue(thrown === .boolean(false))
      XCTAssertTrue(changed === .boolean(true))
      XCTAssertTrue(returned === .number(7))
      XCTAssertThrowsError(try applyFunction(row, .string(TlaString.get("converted"))))
    } else {
      XCTFail("Expected compacted call table function")
    }

    try release(lastDef)
    XCTAssertNil(env.startupValues.items[argIndex])
    XCTAssertFalse(env.tlcEvalValues.has(argDef.body))
    XCTAssertEqual(env.deferredStartup.get(argDef), .deferred)

    XCTAssertFalse(tables.hasReportedThrow(env))
    let thrownOutcome = createSortedFunction(
      ValueArray([.number(1), .number(2)]),
      ValueArray([.boolean(false), .boolean(true)])
    )
    env.startupValues.items[outcomeIndex] = .object(thrownOutcome)
    env.startupValues.items[assumptionIndex] = .boolean(false)
    XCTAssertFalse(tables.hasReportedThrow(env))
    env.startupValues.items[assumptionIndex] = .boolean(true)
    XCTAssertTrue(tables.hasReportedThrow(env))
  }
}

final class TransferParityTests: XCTestCase {
  func testRoundTripsPrimitivesCollectionsAndSharedReferences() throws {
    let encoder = try createStateEncoder()
    let decoder = try createStateDecoder(8)
    let sharedRecord = try createRecord([
      (TlaString.get("a"), .number(10)),
      (TlaString.get("b"), .string(TlaString.get("ok"))),
    ])
    let interval = IntervalValue(1, 3)
    let set = try createSet(ValueArray([.number(1), .number(2)]))
    let tuple = createTuple(ValueArray([.number(7), .boolean(true)]))
    let model = try createModelValue("m1")
    let state = ValueArray([
      .boolean(true),
      .number(-42),
      .string(TlaString.get("hello")),
      .object(model),
      .object(set),
      .object(tuple),
      .object(sharedRecord),
      .object(sharedRecord),
    ])
    XCTAssertTrue(try encoder.encode(state))
    let state2 = ValueArray([
      .boolean(false),
      .number(0),
      .string(TlaString.get("hello")),
      .object(model),
      .object(interval),
      .object(tuple),
      .object(sharedRecord),
      .object(sharedRecord),
    ])
    XCTAssertTrue(try encoder.encode(state2))
    let encoded = encoder.finish()
    XCTAssertEqual(encoded.count, 2)
    var objectLists: [[AnyObject]] = []
    let decoded = try decoder(encoded, nil, &objectLists)
    XCTAssertEqual(decoded.count, 2)
    XCTAssertEqual(decoded[0].length, 8)
    XCTAssertTrue(try valuesEqual(decoded[0][0], .boolean(true)))
    XCTAssertTrue(try valuesEqual(decoded[0][1], .number(-42)))
    XCTAssertTrue(try valuesEqual(decoded[0][2], .string(TlaString.get("hello"))))
    XCTAssertTrue(try valuesEqual(decoded[0][3], .object(model)))
    XCTAssertTrue(try valuesEqual(decoded[0][4], .object(set)))
    XCTAssertTrue(try valuesEqual(decoded[0][5], .object(tuple)))
    XCTAssertTrue(try valuesEqual(decoded[0][6], .object(sharedRecord)))
    XCTAssertTrue(try valuesEqual(decoded[1][4], .object(interval)))
    XCTAssertTrue(decoded[0][6] === decoded[0][7])
    XCTAssertTrue(decoded[1][6] === decoded[1][7])
    XCTAssertFalse(decoded[0][6] === decoded[1][6])
  }

  func testEncodeEachAndObjectBaseSeeds() throws {
    let seedEncoder = try createStateEncoder()
    let baseRecord = try createRecord([(TlaString.get("k"), .number(5))])
    let kept = try seedEncoder.encodeEach(ValueArray([.object(baseRecord), .number(9)]))
    XCTAssertEqual(kept, [0, 1])
    let base = ObjectBase(seeds: seedEncoder.getSeeds())
    let seedEncoded = seedEncoder.finish()
    let seedDecoder = try createStateDecoder(2)
    var seedLists: [[AnyObject]] = []
    let decodedSeeds = try seedDecoder(seedEncoded, nil, &seedLists)
    XCTAssertEqual(decodedSeeds.count, 1)

    let encoder = try createStateEncoder()
    XCTAssertTrue(try encoder.encode(ValueArray([.object(baseRecord)]), base))
    let encoded = encoder.finish()
    let decoder = try createStateDecoder(1)
    let decodeBase = ObjectBase(seeds: Seeds(objects: seedLists[0], numbers: [:]))
    var objectLists: [[AnyObject]] = []
    let decoded = try decoder(encoded, decodeBase, &objectLists)
    XCTAssertEqual(decoded.count, 1)
    XCTAssertTrue(try valuesEqual(decoded[0][0], .object(baseRecord)))
    XCTAssertTrue(decoded[0][0] === decodedSeeds[0][0])
  }
}

final class HeldOutputParityTests: XCTestCase {
  func testSharedHoldKeepClearAndOutOfHeapDrop() throws {
    let held = createHeldOutput()
    XCTAssertTrue(isHolding(.shared(held)))
    XCTAssertTrue(try holdWrite(.shared(held), 1, Array("first".utf8)))
    try keepHeldOutput(.shared(held))
    XCTAssertTrue(try holdWrite(.shared(held), 1, Array("second".utf8)))
    XCTAssertTrue(try clearHeldOutput(.shared(held)))
    try markCheckedExport(.shared(held), 3)
    setHeldFiles(.shared(held), 1)
    let exported = try releaseOutOfHeap(held, [1])
    XCTAssertEqual(exported, [1, 3])
    XCTAssertFalse(isHolding(.shared(held)))
    try holdNextFile(.shared(held))
    XCTAssertFalse(isHolding(.shared(held)))
    let reusable = createHeldOutput()
    try releaseHeldOutput(.shared(reusable))
    XCTAssertFalse(isHolding(.shared(reusable)))
    try holdNextFile(.shared(reusable))
    XCTAssertTrue(isHolding(.shared(reusable)))
  }

  func testThreadLocalHeldOutputAndExports() {
    let previous = getHeldOutput()
    defer {
      setThreadHeldOutput(previous)
      setThreadHeldExports([])
    }
    let held = createHeldOutput()
    setThreadHeldOutput(.shared(held))
    XCTAssertNotNil(getHeldOutput())
    setThreadHeldExports([2, 5])
    let exports = getHeldExports()
    XCTAssertEqual(exports.size, 2)
    XCTAssertTrue(exports.has(2))
    XCTAssertTrue(exports.has(5))
    XCTAssertTrue(exports.get(2)?.contains("out of") == true)
  }

  func testRecordReaderHandlesFragmentedChunks() throws {
    var records: [(Int, Int, [UInt8])] = []
    let reader = try createRecordReader { kind, value, payload in
      records.append((kind, value, payload))
    }
    var frame1: [UInt8] = [1, 3, 0, 0, 0]
    frame1.append(contentsOf: Array("abc".utf8))
    let frame2: [UInt8] = [UInt8(PipedRecord.mark), 7, 0, 0, 0]
    let combined = frame1 + frame2
    try reader(Array(combined[0..<3]))
    XCTAssertEqual(records.count, 0)
    try reader(Array(combined[3..<7]))
    XCTAssertEqual(records.count, 0)
    try reader(Array(combined[7...]))
    XCTAssertEqual(records.count, 2)
    XCTAssertEqual(records[0].0, 1)
    XCTAssertEqual(records[0].1, 3)
    XCTAssertEqual(String(decoding: records[0].2, as: UTF8.self), "abc")
    XCTAssertEqual(records[1].0, PipedRecord.mark)
    XCTAssertEqual(records[1].1, 7)
    XCTAssertTrue(records[1].2.isEmpty)
  }
}

final class SamePortParityTests: XCTestCase {
  func testBooleanSimplificationSubstituteAndScriptFormatting() throws {
    let terms = try samePortCreateTerms()
    let flag = terms.createSymbol(.bool)
    let x = terms.createSymbol(.num)
    let y = terms.createSymbol(.num)

    XCTAssertTrue(terms.not(terms.trueTerm) === terms.falseTerm)
    XCTAssertTrue(terms.not(terms.not(flag)) === flag)
    XCTAssertTrue(terms.and(flag, terms.not(flag)) === terms.falseTerm)
    XCTAssertTrue(terms.or(flag, terms.not(flag)) === terms.trueTerm)
    XCTAssertTrue(terms.choose(flag, x, x) === x)
    XCTAssertTrue(terms.choose(terms.trueTerm, x, y) === x)
    XCTAssertTrue(terms.choose(terms.falseTerm, x, y) === y)

    let sum = try terms.apply(.add, x, y)
    let replacements = OrderedMap<SamePortTerm, SamePortTerm>()
    replacements.set(x, terms.literal(.num, .number(2)))
    replacements.set(y, terms.literal(.num, .number(3)))
    let folded = try terms.substitute(sum, replacements)
    if case .literal(.number(let value)) = folded.kind {
      XCTAssertEqual(value, 5)
    } else {
      XCTFail("Expected folded constant 5")
    }

    let subterms = samePortGetSubterms([sum])
    let script = samePortFormatScript(subterms, true)
    XCTAssertTrue(script.contains(samePortGetName(x)))
    XCTAssertTrue(script.contains(samePortGetName(y)))
  }

  func testNumericAndStringOperatorsMatchEdgeSemantics() throws {
    let terms = try samePortCreateTerms()
    let negZero = terms.literal(.num, .number(-0.0))
    let posZero = terms.literal(.num, .number(0.0))
    let nan = terms.literal(.num, .number(.nan))
    let posInf = terms.literal(.num, .number(.infinity))
    let negInf = terms.literal(.num, .number(-.infinity))

    XCTAssertTrue(try terms.apply(.isSameNumber, negZero, posZero) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.equal, negZero, posZero) === terms.falseTerm)
    XCTAssertTrue(try terms.apply(.isNaN, nan) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.isSameNumber, nan, nan) === terms.falseTerm)
    XCTAssertTrue(try terms.apply(.equal, nan, nan) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.add, posInf, negInf).kindNameMatchesNaN)

    let leftText = terms.literal(.string, .string(Array("hello".utf16)))
    let prefix = terms.literal(.string, .string(Array("he".utf16)))
    let suffix = terms.literal(.string, .string(Array("lo".utf16)))
    let mid = terms.literal(.string, .string(Array("ell".utf16)))
    let emoji = terms.literal(.string, .string(Array("\u{1F600}".utf16)))

    XCTAssertTrue(try terms.apply(.startsWith, leftText, prefix) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.endsWith, leftText, suffix) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.includes, leftText, mid) === terms.trueTerm)
    XCTAssertTrue(try terms.apply(.isTextLess, prefix, leftText) === terms.trueTerm)
    let len = try terms.apply(.getLength, emoji)
    if case .literal(.number(let count)) = len.kind {
      XCTAssertEqual(count, 2)
    } else {
      XCTFail("Expected UTF-16 length 2 for emoji")
    }
    XCTAssertEqual(samePortUpperCase(Array("ab".utf16)), Array("AB".utf16))
  }

  func testShapesChooseValueAndCompareOutcomes() throws {
    let terms = try samePortCreateTerms()
    let flag = terms.createSymbol(.bool)
    let left: SamePortValue = [
      SamePortCase(
        guardTerm: terms.trueTerm, item: .primitive(.number, terms.literal(.num, .number(1))))
    ]
    let right: SamePortValue = [
      SamePortCase(
        guardTerm: terms.trueTerm, item: .primitive(.number, terms.literal(.num, .number(2))))
    ]
    let chosen = samePortChooseValue(terms, flag, left, right)
    XCTAssertEqual(chosen.count, 1)
    let heapObj = SamePortHeapObject(origin: nil, loopPath: nil, standsFor: 7, content: .record([]))
    XCTAssertEqual(samePortGetSource(12, heapObj), 7)

    let heap = SamePortHeap()
    var nextObjectId = 1
    let machine = SamePortMachine(
      terms: terms,
      undefinedValue: [SamePortCase(guardTerm: terms.trueTerm, item: .undefined)],
      getLoopPath: { nil },
      addObject: { obj in
        let id = nextObjectId
        nextObjectId += 1
        heap.set(id, obj)
        return [SamePortCase(guardTerm: terms.trueTerm, item: .reference(id))]
      },
      getObject: { id in
        guard let object = heap.get(id) else { throw ParityTestError() }
        return object
      },
      canBeOne: { _, _ in false }
    )
    let sameLeft = samePortGetOutcome(machine, left, [])
    let sameRight = samePortGetOutcome(machine, left, [])
    let diffRight = samePortGetOutcome(machine, right, [])
    XCTAssertTrue(try samePortCompareOutcomes(machine, sameLeft, sameRight).same === terms.trueTerm)
    XCTAssertTrue(
      try samePortCompareOutcomes(machine, sameLeft, diffRight).same === terms.falseTerm)
  }

  func testSampleCounterexampleAndInduction() async throws {
    let terms = try samePortCreateTerms()
    let x = terms.createSymbol(.num)
    let symbols = OrderedMap<SamePortTerm, [SamePortConstant]?>()
    symbols.set(x, nil)
    let input = SamePortInput(
      given: [],
      conditions: [],
      symbols: symbols,
      elements: OrderedMap<String, SamePortElementSymbols>()
    )
    let tautology = try terms.apply(.equal, x, x)
    XCTAssertNil(try samePortFindCounterexample(tautology, input, 32))

    let falsifiable = try terms.apply(.isLess, x, terms.literal(.num, .number(0)))
    let counterexample = try samePortFindCounterexample(falsifiable, input, 64)
    XCTAssertNotNil(counterexample)
    if let assignment = counterexample {
      let ordered = samePortGetSubterms([falsifiable])
      let values = try samePortEvaluateTerms(ordered, assignment)
      XCTAssertEqual(values.get(falsifiable), .bool(false))
    }

    let induction = try await samePortCreateInduction(terms, [], input, []) { claims in
      claims.isEmpty ? .impossible : .unknown
    }
    let proved = try await induction.isProved(terms.trueTerm)
    XCTAssertTrue(proved)
    let notProved = try await induction.isProved(flagClaim(terms))
    XCTAssertFalse(notProved)
  }

  private func flagClaim(_ terms: SamePortTerms) -> SamePortTerm {
    terms.createSymbol(.bool)
  }
}

extension SamePortTerm {
  fileprivate var kindNameMatchesNaN: Bool {
    if case .literal(.number(let value)) = kind { return value.isNaN }
    return false
  }
}

final class ProofPortParityTests: XCTestCase {
  func testExportLinesVariants() {
    let none = getExportLines(
      ExportCounts(called: 0, functions: 0, calledOnLiterals: 0, partlyChecked: 0), "mod.ts")
    XCTAssertEqual(
      none.uncalled,
      "tla-ts can't check any export of mod.ts: it calls only the functions that a module exports by name, and mod.ts exports none"
    )
    XCTAssertNil(none.skipped)

    let uncalled = getExportLines(
      ExportCounts(called: 0, functions: 2, calledOnLiterals: 0, partlyChecked: 0), "mod.ts")
    XCTAssertEqual(
      uncalled.uncalled,
      "tla-ts can't check any export of mod.ts: it calls no function that it exports, for the reasons above"
    )
    XCTAssertNil(uncalled.skipped)

    let partlyOnly = getExportLines(
      ExportCounts(called: 0, functions: 2, calledOnLiterals: 0, partlyChecked: 1), "mod.ts")
    XCTAssertEqual(
      partlyOnly.uncalled,
      "tla-ts can't check any export of mod.ts in every state, for the reasons above"
    )
    XCTAssertNil(partlyOnly.skipped)

    let mixed = getExportLines(
      ExportCounts(called: 1, functions: 4, calledOnLiterals: 1, partlyChecked: 1), "mod.ts")
    XCTAssertNil(mixed.uncalled)
    XCTAssertEqual(
      mixed.skipped,
      "tla-ts checks 1 of the 4 functions that mod.ts exports: the lines above say why it calls none of the rest, and which 1 it called only in the first states of their class, and which 1 it calls only on the program's own literal calls"
    )
  }

  func testWriteBranchesSingleAndFork() {
    let single = ProofBranch(decisions: [], lines: ["<2>1. TRUE OBVIOUS"], forks: [])
    XCTAssertEqual(writeBranches([single]), ["<2>1. TRUE OBVIOUS"])

    let first = ProofBranch(
      decisions: [ProofBranchDecision(text: "x = 1", value: true)],
      lines: ["<2>1. TRUE OBVIOUS", "<2>2. x = 1 BY <0>1"],
      forks: [1]
    )
    let second = ProofBranch(
      decisions: [ProofBranchDecision(text: "x = 1", value: false)],
      lines: ["<2>1. TRUE OBVIOUS", "<2>2. x # 1 BY <0>1"],
      forks: [1]
    )
    let output = writeBranches([first, second])
    XCTAssertEqual(output[0], "<2>1. TRUE OBVIOUS")
    XCTAssertEqual(output[1], "<2>2. CASE (x = 1)")
    XCTAssertEqual(output[2], "  <3>2. x = 1 BY <2>2")
    XCTAssertEqual(output[3], "<2>3. CASE ~(x = 1)")
    XCTAssertEqual(output[4], "  <3>2. x # 1 BY <2>3")
    XCTAssertEqual(output[5], "<2> QED BY JsSMT, <2>2, <2>3, <1>0")
  }

  func testProofLiftMatchesReferenceBehavior() throws {
    let source = [
      "---- MODULE Lifted ----",
      "EXTENDS Integers",
      "Shift(s, n) == [s EXCEPT !.a = [i \\in 1..n |-> @[i] + n]]",
      "Twice(s, n) == [s EXCEPT !.a = [i \\in 1..n |-> i], !.b = @ + n]",
      "Same(n) == n + 1",
      "====",
      "",
    ].joined(separator: "\n")
    let module = try parse(source, .tlc)
    let definitions = OrderedMap<String, Definition>()
    for definition in module.definitions {
      definitions.set(definition.name, definition)
    }

    let twice = try XCTUnwrap(
      try proofLiftOperator(definitions.get("Twice"), "Twice", definitions, OrderedSet<String>()))
    XCTAssertEqual(twice.parts.entries.map(\.key), ["JsPart_Twice_1"])
    XCTAssertTrue(twice.definitions[0].contains("JsPart_Twice_1(jsPart1) =="))
    XCTAssertTrue(twice.definitions.last?.contains("s.b + n") == true)
    XCTAssertFalse(twice.definitions.last?.contains("@") == true)

    let same = try proofLiftOperator(
      definitions.get("Same"), "Same", definitions, OrderedSet<String>())
    XCTAssertNil(same)

    let expanded = try proofLiftExpandParts(twice.body, twice.parts)
    XCTAssertEqual(expanded.kind, .except)
  }

  func testProofModuleFormatIncludesTransitiveHelpers() {
    let parts = ProofModuleParts(
      name: "Counter",
      variables: [ProofModuleVariable(name: "count", domain: "Int", init: "count = 0")],
      definitions: [],
      actions: [
        ProofModuleAction(
          name: "Step",
          parameters: [ProofModuleParameter(name: "d", domain: "Nat")],
          text: "Step(d) == count' = Remainder(count + d, 5)"
        )
      ],
      invariantDefinitions: [
        ProofModuleDefinition(name: "NonNeg", text: "NonNeg == count >= 0")
      ],
      invariants: [ProofModuleOperator(name: "NonNeg", parameters: [])],
      isEachInvariantProved: true
    )
    let text = proofModuleFormat(parts)
    XCTAssertTrue(text.contains("---- MODULE Counter ----"))
    XCTAssertTrue(text.contains("VARIABLE count"))
    XCTAssertTrue(text.contains("Abs(a) =="))
    XCTAssertTrue(text.contains("Remainder(a, b) =="))
    XCTAssertTrue(text.contains("<3>1. (TypeOK)'"))
    XCTAssertTrue(text.contains("<3>2. (NonNeg)'"))
    XCTAssertTrue(text.contains("<3>. QED BY <3>1, <3>2 DEF Inv"))
    XCTAssertEqual(proofModuleFormatCall(ProofModuleOperator(name: "Inv", parameters: [])), "Inv")
    XCTAssertEqual(
      proofModuleFormatCall(
        ProofModuleOperator(
          name: "Check",
          parameters: [
            ProofModuleParameter(name: "a", domain: "Int"),
            ProofModuleParameter(name: "b", domain: "Int"),
          ]
        )
      ),
      "Check(a, b)"
    )
  }

  func testProofArmsJsonNormalFormAndSpecialization() throws {
    XCTAssertEqual(proofJsonString("a\"b\\c\n\t"), "\"a\\\"b\\\\c\\n\\t\"")
    let m1 = try parse("---- MODULE A ----\nX == 1 + 2\n====\n", .tlc)
    let m2 = try parse("---- MODULE B ----\n\n\nY == 1 + 2\n====\n", .tlc)
    XCTAssertEqual(
      proofAstNormalForm(m1.definitions[0].body), proofAstNormalForm(m2.definitions[0].body))

    let smallCase = try parse(
      "---- MODULE Small ----\nF(k) == CASE k = \"a\" -> 1 [] OTHER -> 0\n====\n", .tlc)
    let smallUnfolding = ProofArmUnfolding(
      domain: "STRING", body: "F", unfold: "F", premise: nil, enter: nil, condition: nil)
    XCTAssertNil(
      proofArmCreate(smallCase.definitions[0], smallUnfolding, [.string(TlaString.get("a"))], "_1"))

    var armLines: [String] = []
    for index in 0..<9 {
      armLines.append("k = \"k\(index)\" -> \(index)")
    }
    let bigSource =
      "---- MODULE Big ----\nF(k) == CASE " + armLines.joined(separator: " [] ")
      + " [] OTHER -> 99\n====\n"
    let bigCase = try parse(bigSource, .tlc)
    let arm = try XCTUnwrap(
      proofArmCreate(bigCase.definitions[0], smallUnfolding, [.string(TlaString.get("k3"))], "_3"))
    XCTAssertEqual(arm.body, "JsArm_3")
    XCTAssertEqual(arm.kept, [])
    XCTAssertTrue(arm.definitions[0].contains("JsArm_3 =="))
  }

  func testProofExpressionsTreeLoopsAndLinearizeSurface() throws {
    let module = try parse(
      "---- MODULE Exprs ----\nOp(x) == LET y == x + freeVar IN y + \\E z \\in S : z = x\n====\n",
      .tlc)
    var found = OrderedSet<String>()
    proofExprCollectDefinitionReferences(module.definitions[0], OrderedSet<String>(), &found)
    XCTAssertTrue(found.has("freeVar"))
    XCTAssertTrue(found.has("S"))
    XCTAssertFalse(found.has("x"))
    XCTAssertFalse(found.has("y"))
    XCTAssertFalse(found.has("z"))

    XCTAssertTrue(proofTreeIsUnder("a.b", "a.b.c"))
    XCTAssertFalse(proofTreeIsUnder("a.b", "a.bc"))
    XCTAssertEqual(proofTreeExtendShape("a", ".b"), "a.b")
    XCTAssertEqual(proofTreeGetHeldShape(["a", "b"]), proofTreeAnyShape)
    XCTAssertEqual(proofTreeGetHeldShape(["a"]), "a*")

    let emptyEnv = ProofTreeEnvironment(
      values: OrderedMap<ProofTreeSymbol, ProofPortValue>(),
      functions: OrderedMap<ProofTreeSymbol, ProofTreeClosure>(),
      carried: OrderedMap<ProofTreeSymbol, ProofLoopCarried>(),
      returned: nil,
      returnedClosure: nil
    )
    let tree: ProofTree = .branch(
      condition: proofPortAtom("cond"),
      whenTrue: proofTreeLeaf(emptyEnv, .returnExit),
      whenFalse: proofTreeLeaf(emptyEnv, nil)
    )
    XCTAssertTrue(proofTreeHasExit(tree))
    XCTAssertEqual(proofTreeGetLeaves(tree).count, 2)
    let pruned = try proofTreePrune(tree) { $0.exit == nil }
    XCTAssertNotNil(pruned)
    XCTAssertFalse(proofTreeHasExit(try XCTUnwrap(pruned)))

    let binary = proofPortGetBinary(
      proofPortPlus, proofPortAtom("a"),
      proofPortGetBinary(proofPortTimes, proofPortAtom("b"), proofPortAtom("c")))
    XCTAssertEqual(binary.text, "a + b * c")
    XCTAssertEqual(proofPortGetNot(proofPortTrue).text, "FALSE")
    XCTAssertEqual(proofPortGetAnd(proofPortTrue, proofPortAtom("p")).text, "p")
    XCTAssertEqual(proofPortGetOr(proofPortFalse, proofPortAtom("q")).text, "q")
    XCTAssertEqual(
      proofPortGetChoice(proofPortTrue, proofPortAtom("x"), proofPortAtom("y")).text, "x")
    XCTAssertTrue(proofLoopMentions("x + 1", "x"))
    XCTAssertFalse(proofLoopMentions("xy + 1", "x"))

    let callGraph = try createCallGraph(ServiceVariables(heap: "heap", calls: "calls"))
    XCTAssertNotNil(callGraph.stateGraph)
  }
}
