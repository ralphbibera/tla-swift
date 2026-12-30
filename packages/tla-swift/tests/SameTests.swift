import XCTest

@testable import TLA

final class SameTests: XCTestCase {
  private var directory: URL!
  private var sourcePath: String!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    sourcePath = directory.appendingPathComponent("functions.swift").path
    let source = """
      func sum(x: Int) -> Int { return x + x }
      func doubled(x: Int) -> Int { return 2 * x }
      func less(x: Int) -> Bool { return x < 0 }
      func atMost(x: Int) -> Bool { return x <= 0 }
      func lessFour(x: Int) -> Bool { return x < 4 }
      func lessFive(x: Int) -> Bool { return x < 5 }
      func lessMillion(x: Int) -> Bool { return x < 1000000 }
      func lessMillionInclusive(x: Int) -> Bool { return x <= 1000000 }
      func minusOne(x: Int) -> Int { return (x + 1) - 1 }
      func identity(x: Int) -> Int { return x }
      func overlapping(x: Int) -> Int { return x + 2147483647 }
      func alsoOverlapping(x: Int) -> Int { return x + 2147483647 }
      func absIf(x: Int) -> Int { if x < 0 { return -x }; return x }
      func absTernary(x: Int) -> Int { return x < 0 ? -x : x }
      func incrementTwice(x: Int) -> Int { let y = x + 1; return y * 2 }
      func twiceIncrement(x: Int) -> Int { return 2 * (x + 1) }
      func textIsA(x: String) -> Bool { return x == "a" }
      func textIsAlsoA(x: String) -> Bool { return x == "a" }
      func unsupported(x: Int) -> Int { return abs(x) }
      func doubleHit(x: Int) -> Int { if x > 0 && x < 20000 && x * 2 == 24690 { return 1 }; return 0 }
      func neverHit(x: Int) -> Int { return 0 }
      func above(x: Int) -> Bool { return x / 2 > 1200000000 }
      func never(x: Int) -> Bool { return false }
      func tooBig(x: Int) -> Bool { return x > 3000000000 }
      func int32TimesTwo(x: Int32) -> Int32 { return x * 2 }
      func int32PlusSelf(x: Int32) -> Int32 { return x + x }
      func int32MinusOne(x: Int32) -> Int32 { return (x + 1) - 1 }
      func int32Identity(x: Int32) -> Int32 { return x }
      func divideByZero(x: Int) -> Int { return x / 0 }
      func divideByZeroToo(x: Int) -> Int { return x / 0 }
      func boolParameter(x: Bool) -> Bool { return x }
      func boolNotNot(x: Bool) -> Bool { return !(!x) }
      func mutableAddOne(x: Int) -> Int { var y = x; y = y + 1; return y }
      func mutableAddOneExceptMax(x: Int) -> Int {
        var y = x
        if y == 9223372036854775807 { return 0 }
        y = y + 1
        return y
      }
      func plainAddOne(x: Int) -> Int { return x + 1 }
      func guardNonnegative(x: Int) -> Int {
        guard x >= 0 else { return 0 }
        return x
      }
      func ternaryNonnegative(x: Int) -> Int { return x >= 0 ? x : 0 }
      func guardMin(x: Int) -> Int {
        guard x == -9223372036854775808 else { return x }
        return 0
      }
      func guardIdentity(x: Int) -> Int { return x }
      func helperDouble(x: Int) -> Int { return x * 2 }
      func callerPlusOne(x: Int) -> Int { return helperDouble(x) + 1 }
      func inlinePlusOne(x: Int) -> Int { return x + x + 1 }
      func helperFour(x: Int) -> Int { return x == 4 ? 1 : 0 }
      func callerFour(x: Int) -> Int { return helperFour(x) }
      func inlineFourDifferent(x: Int) -> Int { return x == 4 ? 2 : 0 }
      enum Color { case red, green, blue }
      func codeSwitch(c: Color) -> Int {
        switch c {
        case .red: return 1
        case .green: return 2
        default: return 3
        }
      }
      func codeIf(c: Color) -> Int {
        if c == .red { return 1 }
        if c == .green { return 2 }
        return 3
      }
      func codeBlueFour(c: Color) -> Int {
        switch c {
        case .red: return 1
        case .green: return 2
        default: return 4
        }
      }
      struct Flag { let on: Bool; let off: Bool }
      func flagAnd(f: Flag) -> Bool { return f.on && !f.off }
      func flagDeMorgan(f: Flag) -> Bool { return !(f.off || !f.on) }
      func flagOr(f: Flag) -> Bool { return f.on || f.off }
      func flagOrExceptBoth(f: Flag) -> Bool {
        if f.on && f.off { return false }
        return f.on || f.off
      }
      struct Point { let x: Int; let y: Int }
      func pointX(p: Point) -> Int { return p.x }
      func pointXPlusZero(p: Point) -> Int { return p.x + 0 }
      func headOrZero(a: [Int]) -> Int { return a.isEmpty ? 0 : a[0] }
      func headOrZeroCount(a: [Int]) -> Int { return a.count == 0 ? 0 : a[0] }
      func headOrLastAtFour(a: [Int]) -> Int {
        if a.count == 4 { return a[3] }
        return a.isEmpty ? 0 : a[0]
      }
      func sumLoop(x: Int) -> Int {
        var total = 0
        for i in 0..<x { total += i }
        return total
      }
      func sumFive(x: Int) -> Int {
        var total = 0
        for i in 0..<5 { total += i }
        return total + x
      }
      func sumFiveOther(x: Int) -> Int { return x + 10 }
      func sumFiveWrong(x: Int) -> Int {
        var total = 0
        for i in 0..<4 { total += i }
        return total + x
      }
      func sumArray(a: [Int]) -> Int {
        var total = 0
        for x in a { total += x }
        return total
      }
      func sumArray2(a: [Int]) -> Int {
        var total = 0
        for x in a { total = total + x }
        return total
      }
      func sumArrayWrong(a: [Int]) -> Int {
        var total = 0
        for x in a { total = total + x }
        return total + 1
      }
      func countArrayHelper(a: [Int]) -> Int {
        var total = 0
        for x in a { total += 1 }
        return total
      }
      func countArrayCaller(a: [Int]) -> Int { return countArrayHelper(a) }
      func countArrayCapped(a: [Int]) -> Int {
        if a.count > 5 { return 3 }
        return countArrayHelper(a)
      }
      func whileFive(x: Int) -> Int {
        var n = 0
        while n < 5 { n += 1 }
        return n + x
      }
      func whileFiveOther(x: Int) -> Int { return x + 5 }
      func minRemainder(x: Int) -> Int { return x % -1 }
      func minRemainderToo(x: Int) -> Int { return x % -1 }
      func zeroAtMinRemainder(x: Int) -> Int {
        if x == -9223372036854775808 { return 0 }
        return x % -1
      }
      func optUnwrap(x: Int?) -> Int { if let value = x { return value }; return 0 }
      func optUnwrapOther(x: Int?) -> Int { return x ?? 0 }
      func optUnwrapWrong(x: Int?) -> Int { return x ?? 1 }
      func optCompareNil(x: Int?) -> Bool { return x == nil }
      func optCompareNilOther(x: Int?) -> Bool { return x == nil }
      func optCompareNilWrong(x: Int?) -> Bool { return x != nil }
      func stringSame(x: String) -> Bool { return x == "a" }
      func stringSameOther(x: String) -> Bool { return "a" == x }
      func stringSameWrong(x: String) -> Bool { return x == "b" }
      func concatSame(x: String) -> String { return x + "b" + "c" }
      func concatSameOther(x: String) -> String { return x + "bc" }
      func concatWrong(x: String) -> String { return x + "bd" }
      func dictLookup(d: [String: Int], k: String) -> Int { return d[k] ?? 0 }
      func dictLookupOther(d: [String: Int], k: String) -> Int {
        if let value = d[k] { return value }
        return 0
      }
      func dictLookupWrong(d: [String: Int], k: String) -> Int { return d[k] ?? 1 }
      func dictSet(d: [String: Int], k: String, v: Int) -> Int {
        var copy = d
        copy[k] = v
        return copy[k] ?? 0
      }
      func dictSetOther(d: [String: Int], k: String, v: Int) -> Int { return v }
      func dictKeys(d: [String: Int], k: String) -> Bool { return d.keys.contains(k) }
      func dictKeysOther(d: [String: Int], k: String) -> Bool { return d[k] != nil }
      func dictKeysWrong(d: [String: Int], k: String) -> Bool { return d[k] == nil }
      func tupleFirst(t: (Int, Bool)) -> Int { return t.0 }
      func tupleFirstOther(t: (Int, Bool)) -> Int { return t.0 + 0 }
      func tupleFirstWrong(t: (Int, Bool)) -> Int { return t.0 + 1 }
      func throwNeg(x: Int) throws -> Int {
        if x < 0 { throw "negative" }
        return x
      }
      func throwNegSame(x: Int) throws -> Int {
        if x < 0 { throw "negative" }
        return x
      }
      func throwNegOther(x: Int) throws -> Int {
        if x < 0 { throw "bad" }
        return x
      }
      func mapSame(a: [Int]) -> [Int] { return a.map { x in x + 1 } }
      func mapSame2(a: [Int]) -> [Int] { return a.map { y in y + 1 } }
      func mapWrong(a: [Int]) -> [Int] { return a.map { z in z + 2 } }
      func filterLiteral() -> [Int] { return [1, 2, 3].filter { x in x > 1 } }
      func filterLiteral2() -> [Int] { return [1, 2, 3].filter { y in 1 < y } }
      func filterLiteralWrong() -> [Int] { return [1, 2, 3].filter { z in z >= 1 } }
      func reduceLiteral() -> Int { return [1, 2, 3].reduce(0) { s, x in s + x } }
      func reduceLiteral2() -> Int { return 6 }
      func reduceLiteralWrong() -> Int { return 5 }
      func anySame(a: [Int]) -> Bool { return a.contains { x in x > 0 } }
      func anyOther(a: [Int]) -> Bool { return a.contains(where: { x in x > 0 }) }
      func allSame(a: [Int]) -> Bool { return a.allSatisfy { x in x >= 0 } }
      func allOther(a: [Int]) -> Bool { return !a.contains { x in x < 0 } }
      func allWrong(a: [Int]) -> Bool { return !a.contains { x in x <= 0 } }
      """
    try source.write(toFile: sourcePath, atomically: true, encoding: .utf8)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func reference(_ name: String) -> String { "\(sourcePath!):\(name)" }

  func testProvesEqualRewritesOverTheWholeIntDomain() throws {
    try requireSolver()
    let output = SameCommand.run(arguments: [reference("sum"), reference("doubled")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: sum and doubled do the same for every input\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testProvesIfAndLocalLetEquality() throws {
    try requireSolver()
    let conditional = SameCommand.run(
      arguments: [reference("absIf"), reference("absTernary")])
    XCTAssertEqual(conditional.status, 0, conditional.stderr)
    XCTAssertEqual(
      conditional.stdout,
      "same: absIf and absTernary do the same for every input\n")
    XCTAssertEqual(conditional.stderr, "")

    let localLet = SameCommand.run(
      arguments: [reference("incrementTwice"), reference("twiceIncrement")])
    XCTAssertEqual(localLet.status, 0, localLet.stderr)
    XCTAssertEqual(
      localLet.stdout,
      "same: incrementTwice and twiceIncrement do the same for every input\n")
  }

  func testProvesBoolFunctionsExhaustively() {
    let output = SameCommand.run(
      arguments: [reference("boolParameter"), reference("boolNotNot")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: boolParameter and boolNotNot do the same for every input\n")
  }

  func testUsesSolverCounterexampleOutsideSampledValues() throws {
    try requireSolver()
    let output = SameCommand.run(
      arguments: [reference("doubleHit"), reference("neverHit")])
    XCTAssertEqual(output.status, 12, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "different: doubleHit and neverHit differ for (12345)\n  doubleHit returns 1\n  neverHit returns 0\n"
    )
  }

  func testUsesRealIntWidthAndLargeLiterals() {
    let division = SameCommand.run(arguments: [reference("above"), reference("never")])
    XCTAssertEqual(division.status, 12, division.stderr)
    XCTAssertTrue(
      division.stdout.contains("9223372036854775807") || division.stdout.contains("3000000000"),
      division.stdout)

    let literal = SameCommand.run(arguments: [reference("tooBig"), reference("never")])
    XCTAssertEqual(literal.status, 12, literal.stderr)
    XCTAssertTrue(literal.stdout.contains("differ for (3000000001)"), literal.stdout)
  }

  func testUsesInt32BoundsForInt32() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("int32TimesTwo"), reference("int32PlusSelf")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("int32MinusOne"), reference("int32Identity")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (2147483647)"), different.stdout)
  }

  func testFindsBoundaryDifference() {
    let output = SameCommand.run(arguments: [reference("less"), reference("atMost")])
    XCTAssertEqual(output.status, 12)
    XCTAssertEqual(
      output.stdout,
      "different: less and atMost differ for (0)\n  less returns false\n  atMost returns true\n")
    XCTAssertEqual(output.stderr, "")
  }

  func testFindsDifferenceAtLiteralBoundary() {
    let nearby = SameCommand.run(arguments: [reference("lessFour"), reference("lessFive")])
    XCTAssertEqual(nearby.status, 12)
    XCTAssertEqual(
      nearby.stdout,
      "different: lessFour and lessFive differ for (4)\n  lessFour returns false\n  lessFive returns true\n"
    )

    let large = SameCommand.run(
      arguments: [reference("lessMillion"), reference("lessMillionInclusive")])
    XCTAssertEqual(large.status, 12)
    XCTAssertTrue(large.stdout.contains("differ for (1000000)"), large.stdout)
  }

  func testTracksIntegerOverflowAsATrap() throws {
    try requireSolver()
    let difference = SameCommand.run(
      arguments: [reference("minusOne"), reference("identity")])
    XCTAssertEqual(difference.status, 12, difference.stderr)
    XCTAssertTrue(difference.stdout.contains("differ for (9223372036854775807)"), difference.stdout)
    XCTAssertTrue(difference.stdout.contains("minusOne traps"), difference.stdout)

    let same = SameCommand.run(
      arguments: [reference("overlapping"), reference("alsoOverlapping")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout,
      "same: overlapping and alsoOverlapping do the same for every input\n")
  }

  func testDivisionByZeroIsATrapForBothFunctions() throws {
    try requireSolver()
    let output = SameCommand.run(
      arguments: [reference("divideByZero"), reference("divideByZeroToo")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout,
      "same: divideByZero and divideByZeroToo do the same for every input\n")
  }

  func testProvesStringEquality() throws {
    try requireSolver()
    let output = SameCommand.run(
      arguments: [reference("textIsA"), reference("textIsAlsoA")])
    XCTAssertEqual(output.status, 0, output.stderr)
    XCTAssertEqual(
      output.stdout, "same: textIsA and textIsAlsoA do the same for every input\n")
  }

  func testMutableLocalAssignment() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("mutableAddOne"), reference("plainAddOne")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: mutableAddOne and plainAddOne do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("mutableAddOne"), reference("mutableAddOneExceptMax")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (9223372036854775807)"), different.stdout)
  }

  func testGuardWithReturnValue() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("guardNonnegative"), reference("ternaryNonnegative")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: guardNonnegative and ternaryNonnegative do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("guardMin"), reference("guardIdentity")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (-9223372036854775808)"), different.stdout)
  }

  func testHelperCallsAreInlined() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("callerPlusOne"), reference("inlinePlusOne")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: callerPlusOne and inlinePlusOne do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("callerFour"), reference("inlineFourDifferent")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (4)"), different.stdout)
  }

  func testEnumSwitch() {
    let same = SameCommand.run(
      arguments: [reference("codeSwitch"), reference("codeIf")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(same.stdout, "same: codeSwitch and codeIf do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("codeSwitch"), reference("codeBlueFour")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (\"blue\")"), different.stdout)
  }

  func testStructFields() throws {
    let same = SameCommand.run(
      arguments: [reference("flagAnd"), reference("flagDeMorgan")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: flagAnd and flagDeMorgan do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("flagOr"), reference("flagOrExceptBoth")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("off: true, on: true"), different.stdout)

    try requireSolver()
    let intFields = SameCommand.run(
      arguments: [reference("pointX"), reference("pointXPlusZero")])
    XCTAssertEqual(intFields.status, 0, intFields.stderr)
  }

  func testArrays() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("headOrZero"), reference("headOrZeroCount")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: headOrZero and headOrZeroCount do the same for every input\n")

    let different = SameCommand.run(
      arguments: [reference("headOrZero"), reference("headOrLastAtFour")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (["), different.stdout)
  }

  func testSignedMinDivideAndRemainderTraps() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("minRemainder"), reference("minRemainderToo")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("minRemainder"), reference("zeroAtMinRemainder")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (-9223372036854775808)"), different.stdout)
    XCTAssertTrue(different.stdout.contains("minRemainder traps"), different.stdout)
  }

  func testLiteralRangeLoopUnrolls() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("sumFive"), reference("sumFiveOther")])
    XCTAssertEqual(same.status, 0, same.stderr)
    XCTAssertEqual(
      same.stdout, "same: sumFive and sumFiveOther do the same for every input\n")
    let different = SameCommand.run(
      arguments: [reference("sumFive"), reference("sumFiveWrong")])
    XCTAssertEqual(different.status, 12, different.stderr)
  }

  func testArrayLoopReportsItsBound() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("sumArray"), reference("sumArray2")])
    XCTAssertEqual(same.status, 75)
    XCTAssertEqual(same.stdout, "")
    XCTAssertTrue(
      same.stderr.contains(
        "they do the same for every array of up to 3 elements, but it found no proof for longer ones"
      ),
      same.stderr)
    let different = SameCommand.run(
      arguments: [reference("sumArray"), reference("sumArrayWrong")])
    XCTAssertEqual(different.status, 12, different.stderr)
  }

  func testArrayLoopInsideHelperReportsItsBound() throws {
    try requireSolver()
    let output = SameCommand.run(
      arguments: [reference("countArrayCaller"), reference("countArrayCapped")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(
      output.stderr.contains(
        "they do the same for every array of up to 3 elements, but it found no proof for longer ones"
      ),
      output.stderr)
  }

  func testWhileLoopIsRefused() {
    let output = SameCommand.run(
      arguments: [reference("whileFive"), reference("whileFiveOther")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("it doesn't unroll while loops"), output.stderr)
  }

  func testRefusesUnprovenLoop() {
    let output = SameCommand.run(
      arguments: [reference("sumLoop"), reference("sumLoop")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("more than 64 times"), output.stderr)
  }

  func testOptionals() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("optUnwrap"), reference("optUnwrapOther")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("optUnwrap"), reference("optUnwrapWrong")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("differ for (nil)"), different.stdout)
    let nilSame = SameCommand.run(
      arguments: [reference("optCompareNil"), reference("optCompareNilOther")])
    XCTAssertEqual(nilSame.status, 0, nilSame.stderr)
    let nilDifferent = SameCommand.run(
      arguments: [reference("optCompareNil"), reference("optCompareNilWrong")])
    XCTAssertEqual(nilDifferent.status, 12, nilDifferent.stderr)
  }

  func testStrings() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("stringSame"), reference("stringSameOther")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("stringSame"), reference("stringSameWrong")])
    XCTAssertEqual(different.status, 12, different.stderr)
    let concat = SameCommand.run(
      arguments: [reference("concatSame"), reference("concatSameOther")])
    XCTAssertEqual(concat.status, 0, concat.stderr)
    let concatDifferent = SameCommand.run(
      arguments: [reference("concatSame"), reference("concatWrong")])
    XCTAssertEqual(concatDifferent.status, 12, concatDifferent.stderr)
  }

  func testDictionaries() throws {
    try requireSolver()
    let lookup = SameCommand.run(
      arguments: [reference("dictLookup"), reference("dictLookupOther")])
    XCTAssertEqual(lookup.status, 0, lookup.stderr)
    let lookupDifferent = SameCommand.run(
      arguments: [reference("dictLookup"), reference("dictLookupWrong")])
    XCTAssertEqual(lookupDifferent.status, 12, lookupDifferent.stderr)
    let set = SameCommand.run(
      arguments: [reference("dictSet"), reference("dictSetOther")])
    XCTAssertEqual(set.status, 0, set.stderr)
    let keys = SameCommand.run(
      arguments: [reference("dictKeys"), reference("dictKeysOther")])
    XCTAssertEqual(keys.status, 0, keys.stderr)
    let keysDifferent = SameCommand.run(
      arguments: [reference("dictKeys"), reference("dictKeysWrong")])
    XCTAssertEqual(keysDifferent.status, 12, keysDifferent.stderr)
  }

  func testTuples() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("tupleFirst"), reference("tupleFirstOther")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("tupleFirst"), reference("tupleFirstWrong")])
    XCTAssertEqual(different.status, 12, different.stderr)
  }

  func testThrownOutcomes() throws {
    try requireSolver()
    let same = SameCommand.run(
      arguments: [reference("throwNeg"), reference("throwNegSame")])
    XCTAssertEqual(same.status, 0, same.stderr)
    let different = SameCommand.run(
      arguments: [reference("throwNeg"), reference("throwNegOther")])
    XCTAssertEqual(different.status, 12, different.stderr)
    XCTAssertTrue(different.stdout.contains("throws \"negative\""), different.stdout)
  }

  func testCollectionClosures() throws {
    try requireSolver()
    let map = SameCommand.run(
      arguments: [reference("mapSame"), reference("mapSame2")])
    XCTAssertEqual(map.status, 0, map.stderr)
    let mapDifferent = SameCommand.run(
      arguments: [reference("mapSame"), reference("mapWrong")])
    XCTAssertEqual(mapDifferent.status, 12, mapDifferent.stderr)
    let filter = SameCommand.run(
      arguments: [reference("filterLiteral"), reference("filterLiteral2")])
    XCTAssertEqual(filter.status, 0, filter.stderr)
    let filterDifferent = SameCommand.run(
      arguments: [reference("filterLiteral"), reference("filterLiteralWrong")])
    XCTAssertEqual(filterDifferent.status, 12, filterDifferent.stderr)
    let reduce = SameCommand.run(
      arguments: [reference("reduceLiteral"), reference("reduceLiteral2")])
    XCTAssertEqual(reduce.status, 0, reduce.stderr)
    let reduceDifferent = SameCommand.run(
      arguments: [reference("reduceLiteral"), reference("reduceLiteralWrong")])
    XCTAssertEqual(reduceDifferent.status, 12, reduceDifferent.stderr)
    let any = SameCommand.run(
      arguments: [reference("anySame"), reference("anyOther")])
    XCTAssertEqual(any.status, 0, any.stderr)
    let all = SameCommand.run(
      arguments: [reference("allSame"), reference("allOther")])
    XCTAssertEqual(all.status, 0, all.stderr)
    let allDifferent = SameCommand.run(
      arguments: [reference("allSame"), reference("allWrong")])
    XCTAssertEqual(allDifferent.status, 12, allDifferent.stderr)
  }

  func testRefusesUnsupportedConstructAndNamesIt() {
    let output = SameCommand.run(arguments: [reference("unsupported"), reference("unsupported")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("doesn't model the call abs"), output.stderr)
  }

  func testRefusesDifferentParameterTypes() {
    let output = SameCommand.run(
      arguments: [reference("sum"), reference("boolParameter")])
    XCTAssertEqual(output.status, 75)
    XCTAssertEqual(output.stdout, "")
    XCTAssertTrue(output.stderr.contains("they take different types for x"), output.stderr)
  }

  func testUsageAndMissingFunctionExit255() {
    let usage = SameCommand.run(arguments: [reference("sum")])
    XCTAssertEqual(usage.status, 255)
    XCTAssertTrue(usage.stderr.contains("Usage: tla same"), usage.stderr)

    let missing = SameCommand.run(arguments: [reference("sum"), reference("missing")])
    XCTAssertEqual(missing.status, 255)
    XCTAssertTrue(missing.stderr.contains("has no top-level function missing"), missing.stderr)
  }
}
