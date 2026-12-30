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
