import Foundation
import XCTest

@testable import TLA

final class TransferTests: XCTestCase {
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
