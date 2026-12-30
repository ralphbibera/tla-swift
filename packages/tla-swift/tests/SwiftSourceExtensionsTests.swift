import Foundation
import XCTest

@testable import TLA

final class SwiftSourceExtensionsTests: XCTestCase {
  // MARK: - Custom bounds doc tags & composable tags

  func testComposableTagsWithRangeAndValues() throws {
    let source = """
      var total: Int = 0

      /// @fair
      /// @range(0...5)
      func add(delta: Int) {
        if total + delta <= 5 {
          total += delta
        }
      }

      /// @always
      /// @values(0, 5, 100)
      func bounded(limit: Int) -> Bool {
        return total <= limit || limit == 100
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Composable")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("delta \\in 0..5"), output.module)
    XCTAssertTrue(output.module.contains("limit \\in {0, 5, 100}"), output.module)
    XCTAssertTrue(output.module.contains("WF_vars"), output.module)
    let result = try contract.check()
    XCTAssertEqual(result.status, .invariantViolation)
  }

  func testNamedRangeExclusiveValuesAndStrings() throws {
    let source = """
      var x: Int = 0
      var y: Int = 0
      var label: String = "open"

      /// @range(a: 1..<4)
      /// @values(b: -2, 10)
      /// @values(state: "open", "closed")
      func apply(a: Int, b: Int, state: String) {
        x = a
        y = b
        label = state
      }

      /// @always
      func valid() -> Bool {
        return (x == 0 || (x >= 1 && x <= 3))
          && (y == 0 || y == -2 || y == 10)
          && (label == "open" || label == "closed")
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "NamedBounds")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("a \\in 1..3"), output.module)
    XCTAssertTrue(output.module.contains("b \\in {(-2), 10}"), output.module)
    XCTAssertTrue(output.module.contains("state \\in {\"open\", \"closed\"}"), output.module)
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 1 + 3 * 2 * 2)
  }

  func testMaxLengthOverridesCollections() throws {
    let source = """
      var arr: [Int] = []
      var seen: Set<Int> = []
      var dict: [String: Int] = [:]

      /// @range(0...1)
      /// @maxLength(items: 2)
      func setArr(items: [Int]) { arr = items }

      /// @values(1, 2, 3)
      /// @maxLength(tags: 1)
      func setTags(tags: Set<Int>) { seen = tags }

      /// @values("a", "b")
      /// @values(1, 2)
      /// @maxLength(entries: 1)
      func setDict(entries: [String: Int]) { dict = entries }

      /// @always
      func ok() -> Bool {
        return arr.count <= 2 && seen.count <= 1 && dict.count <= 1
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "MaxLen")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("\\in 0..2"), output.module)
    XCTAssertTrue(output.module.contains("Cardinality(") && output.module.contains("<= 1"), output.module)
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  func testMaxLengthZeroAllowsEmptyOnly() throws {
    let source = """
      var arr: [Int] = []
      /// @maxLength(0)
      func setArr(items: [Int]) { arr = items }
      /// @always
      func alwaysEmpty() -> Bool { return arr.isEmpty }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "EmptyArr")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
    XCTAssertEqual(result.distinctStates, 1)
  }

  func testBoundTagErrors() {
    assertError(
      "var x: Int = 0\n/// @range(5...2)\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "lower bound 5 must be <= upper bound 2")
    assertError(
      "var x: Int = 0\n/// @range(2..<2)\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "lower bound 2 must be < upper bound 2")
    assertError(
      "var x: Int = 0\n/// @range(0...2000000)\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "exceeds maximum size")
    assertError(
      "var x: Int = 0\n/// @range(missing: 0...2)\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "unknown parameter 'missing'")
    assertError(
      "var x: Int = 0\n/// @range(0...2)\nfunc step(s: String) {}\n",
      line: 2, column: 5, message: "does not match any integer parameter")
    assertError(
      "var x: Int = 0\n/// @values()\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "cannot be empty")
    assertError(
      "var x: Int = 0\n/// @values(1, \"a\")\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "cannot mix integer and string")
    assertError(
      "var x: Int = 0\n/// @maxLength(17)\nfunc step(a: [Int]) {}\n",
      line: 2, column: 5, message: "between 0 and 16")
    assertError(
      "var x: Int = 0\n/// @maxLength(-1)\nfunc step(a: [Int]) {}\n",
      line: 2, column: 5, message: "between 0 and 16")
    assertError(
      "var x: Int = 0\n/// @range\nfunc step(a: Int) { x = a }\n",
      line: 2, column: 5, message: "requires arguments in parentheses")
    assertError(
      "var x: UInt8 = 0\n/// @range(-1...2)\nfunc step(a: UInt8) { x = a }\n",
      line: 2, column: 5, message: "must be non-negative")
    assertError(
      "var x: Int = 0\n/// @range(0...2)\nprivate func helper(a: Int) -> Int { return a }\n",
      line: 2, column: 5, message: "applies only to exported functions")
  }

  // MARK: - Fixed-width integer types

  func testFixedWidthIntegerTypesAndDefaults() throws {
    let source = """
      struct Packet {
        var header: UInt8
        var offset: Int16
      }
      var i8: Int8 = 0
      var i16: Int16 = 0
      var i32: Int32 = 0
      var i64: Int64 = 0
      var u: UInt = 0
      var u8: UInt8 = 0
      var u16: UInt16 = 0
      var u32: UInt32 = 0
      var u64: UInt64 = 0
      var bytes: [UInt8] = []
      var pkt: Packet = Packet(header: 0, offset: 0)

      func setSigned(a: Int8) { i8 = a }
      func setUnsigned(b: UInt16) { u16 = b }

      /// @range(2...4)
      func setCustomUnsigned(c: UInt64) { u64 = c }

      /// @always
      func valid() -> Bool {
        return i8 >= -3 && i8 <= 3 && u16 >= 0 && u16 <= 3 && (u64 == 0 || (u64 >= 2 && u64 <= 4))
          && i16 == 0 && i32 == 0 && i64 == 0 && u == 0 && u8 == 0 && u32 == 0
          && bytes.isEmpty && pkt.header == 0 && pkt.offset == 0
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "FixedInts")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("a \\in -3..3"), output.module)
    XCTAssertTrue(output.module.contains("b \\in 0..3"), output.module)
    XCTAssertTrue(output.module.contains("c \\in 2..4"), output.module)
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  // MARK: - Array slicing

  func testArraySlicingClampingAndNegativeErrors() throws {
    let source = """
      var items: [Int] = [10, 20, 30]
      var empty: [Int] = []

      private func sliceCheck() -> Bool {
        let p0 = items.prefix(0)
        let p2 = items.prefix(2)
        let p9 = items.prefix(9)
        let s0 = items.suffix(0)
        let s2 = items.suffix(2)
        let s9 = items.suffix(9)
        let d1 = items.dropFirst()
        let d2 = items.dropFirst(2)
        let d9 = items.dropFirst(9)
        let de = empty.dropFirst()
        let l1 = items.dropLast()
        let l2 = items.dropLast(2)
        let l9 = items.dropLast(9)
        let le = empty.dropLast()
        return p0 == [] && p2 == [10, 20] && p9 == [10, 20, 30]
          && s0 == [] && s2 == [20, 30] && s9 == [10, 20, 30]
          && d1 == [20, 30] && d2 == [30] && d9 == [] && de == []
          && l1 == [10, 20] && l2 == [10] && l9 == [] && le == []
      }

      func touch() {
        empty = items.dropFirst(2)
      }

      /// @always
      func ok() -> Bool { return sliceCheck() }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "ArraySlicing")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)

    for call in ["items.prefix(-1)", "items.suffix(-1)", "items.dropFirst(-1)", "items.dropLast(-1)"] {
      let bad = """
        var items: [Int] = [1, 2]
        func step() { items = \(call) }
        """
      let badContract = try SwiftSourceCompiler.compile(source: bad, moduleName: "NegSlice")
      let badResult = try badContract.check()
      XCTAssertNotEqual(badResult.status, .success, "expected error for \(call)")
    }
  }

  // MARK: - Set mutating methods

  func testSetMutatingMethods() throws {
    let source = """
      var s: Set<Int> = [1, 2]
      var oldVal: Int? = nil

      func runUnion() { s.formUnion([2, 3]) }
      func runIntersect() { s.formIntersection([2, 3]) }
      func runSubtract() { s.subtract([1]) }
      func runSymDiff() { s.formSymmetricDifference([2, 3]) }
      func runUpdate() { oldVal = s.update(with: 2) }
      func runUpdateStmt() { s.update(with: 4) }

      /// @always
      func ok() -> Bool {
        return (oldVal == nil || oldVal == 2) && s.count <= 4
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "SetOps")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  // MARK: - Dictionary methods & iteration

  func testDictionaryUpdateRemoveMapValuesAndForLoop() throws {
    let source = """
      var scores: [String: Int] = ["a": 1, "b": 2]
      var previous: Int? = nil
      var doubled: [String: Int] = [:]

      func setA() {
        previous = scores.updateValue(3, forKey: "a")
      }
      func dropB() {
        previous = scores.removeValue(forKey: "b")
      }
      func dropStmt() {
        scores.removeValue(forKey: "a")
      }
      func doubleIt() {
        doubled = scores.mapValues { $0 * 2 }
      }

      private func sumValues() -> Int {
        var total = 0
        for (k, v) in scores {
          if k == "a" || k == "b" {
            total += v
          }
        }
        return total
      }

      /// @always
      func ok() -> Bool {
        return (previous == nil || previous == 1 || previous == 2 || previous == 3)
          && sumValues() >= 0
          && (doubled.isEmpty || doubled["a"] == nil || doubled["a"] == 2 || doubled["a"] == 6)
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "DictOps")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  // MARK: - Optional map / flatMap

  func testOptionalMapAndFlatMap() throws {
    let source = """
      var value: Int? = 2

      private func half(_ x: Int) -> Int? {
        if x % 2 == 0 { return x / 2 }
        return nil
      }

      func step() {
        if value != nil {
          value = value.flatMap { half($0) }
        }
      }

      /// @always
      func ok() -> Bool {
        let mapped = value.map { $0 + 1 }
        return value == nil ? mapped == nil : mapped != nil
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "OptOps")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  // MARK: - Enum CaseIterable.allCases

  func testEnumCaseIterableAllCases() throws {
    let source = """
      enum Phase: CaseIterable {
        case idle
        case running
        case done
      }
      var index: Int = 0

      func advance() {
        let phases = Phase.allCases
        if index + 1 < phases.count {
          index += 1
        }
      }

      /// @always
      func ordered() -> Bool {
        let phases = Phase.allCases
        return phases.count == 3
          && phases[0] == Phase.idle
          && phases[1] == Phase.running
          && phases[2] == Phase.done
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "AllCases")
    let output = try contract.translate()
    XCTAssertTrue(output.module.contains("<<\"idle\", \"running\", \"done\">>"), output.module)
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)

    assertError(
      "enum Plain { case a, b }\nvar x: Int = 0\nfunc step() { x = Plain.allCases.count }\n",
      line: 3, column: 15, message: "does not conform to CaseIterable")
  }

  // MARK: - String interpolation

  func testStringInterpolation() throws {
    let source = """
      enum Mode { case fast, slow }
      var n: Int = 2
      var flag: Bool = true
      var mode: Mode = Mode.fast
      var text: String = ""

      func format() {
        text = "n=\\(n),flag=\\(flag),mode=\\(mode)!"
      }

      /// @always
      func matches() -> Bool {
        return text == "" || text == "n=2,flag=true,mode=fast!"
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Interp")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)

    assertError(
      "struct Box { var x: Int }\nvar b: Box = Box(x: 1)\nvar s: String = \"\"\nfunc step() { s = \"\\(b)\" }\n",
      line: 4, column: 15, message: "string interpolation does not support type Box")
  }

  // MARK: - Int.quotientAndRemainder(dividingBy:)

  func testQuotientAndRemainder() throws {
    let source = """
      var x: Int = -7
      var q: Int = 0
      var r: Int = 0

      func compute() {
        let qr = x.quotientAndRemainder(dividingBy: 3)
        q = qr.quotient
        r = qr.remainder
      }

      /// @always
      func correct() -> Bool {
        return (q == 0 && r == 0) || (q == -2 && r == -1)
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "QuotRem")
    let result = try contract.check()
    XCTAssertEqual(result.status, .success)
  }

  // MARK: - Directory checking in CLI

  func testCliChecksSwiftDirectory() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("tla-swift-dir-\(UUID().uuidString)")
    let hidden = dir.appendingPathComponent(".build")
    let sub = dir.appendingPathComponent("Models")
    try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }

    try "var count: Int = 0\n/// @always\nfunc ok() -> Bool { return count <= 1 }\nfunc inc() { if count < 1 { count = nextVal(count) } }\n"
      .write(to: dir.appendingPathComponent("Model.tla.swift"), atomically: true, encoding: .utf8)
    try "private func nextVal(_ n: Int) -> Int { return n + 1 }\n"
      .write(to: sub.appendingPathComponent("Helper.swift"), atomically: true, encoding: .utf8)
    try "this is not valid swift !!!"
      .write(to: hidden.appendingPathComponent("Ignored.swift"), atomically: true, encoding: .utf8)

    let exitCode = try checkSpecs(
      [dir.path], JavaProperties(systemProperties: OrderedMap(), libraries: []))
    XCTAssertEqual(exitCode, 0)

    let empty = fm.temporaryDirectory.appendingPathComponent("tla-swift-empty-\(UUID().uuidString)")
    try fm.createDirectory(at: empty, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: empty) }
    let emptyCode = try checkSpecs(
      [empty.path], JavaProperties(systemProperties: OrderedMap(), libraries: []))
    XCTAssertNotEqual(emptyCode, 0)
  }

  // MARK: - Sound Swift endless-counter detection

  func testEndlessCounterDetectsUnguardedAndSkipsGuardedOrRead() throws {
    let unguarded = """
      var count: Int = 0
      func inc() { count += 1 }
      """
    let unguardedContract = try SwiftSourceCompiler.compile(source: unguarded, moduleName: "End")
    var found: EndlessCounter?
    var options = CheckOptions(
      source: .text(try unguardedContract.translate().module),
      config: .text(try unguardedContract.translate().config))
    options.isSwiftModel = true
    options.onProgress = { progress in
      if case .endlessCounter(let counter) = progress { found = counter }
    }
    let unguardedResult = try unguardedContract.check(options: options)
    XCTAssertEqual(unguardedResult.status, .success)
    XCTAssertEqual(found?.name, "count")
    XCTAssertEqual(found?.isCountingUp, true)

    let violated = """
      var count: Int = 0
      func inc() { count += 1 }
      /// @always
      func small() -> Bool { return count < 3 }
      """
    let violatedContract = try SwiftSourceCompiler.compile(source: violated, moduleName: "Small")
    var violatedCounter: EndlessCounter?
    var violatedOptions = CheckOptions(
      source: .text(try violatedContract.translate().module),
      config: .text(try violatedContract.translate().config))
    violatedOptions.isSwiftModel = true
    violatedOptions.onProgress = { progress in
      if case .endlessCounter(let counter) = progress { violatedCounter = counter }
    }
    let violatedResult = try violatedContract.check(options: violatedOptions)
    XCTAssertEqual(violatedResult.status, .invariantViolation)
    XCTAssertNil(violatedCounter)

    let guarded = """
      var count: Int = 0
      func inc() {
        if count < 1200 {
          count += 1
        }
      }
      """
    let guardedContract = try SwiftSourceCompiler.compile(source: guarded, moduleName: "Guarded")
    var guardedCounter: EndlessCounter?
    var guardedOptions = CheckOptions(
      source: .text(try guardedContract.translate().module),
      config: .text(try guardedContract.translate().config))
    guardedOptions.isSwiftModel = true
    guardedOptions.onProgress = { progress in
      if case .endlessCounter(let counter) = progress { guardedCounter = counter }
    }
    let guardedResult = try guardedContract.check(options: guardedOptions)
    XCTAssertEqual(guardedResult.status, .success)
    XCTAssertEqual(guardedResult.distinctStates, 1201)
    XCTAssertNil(guardedCounter)

    let down = """
      var count: Int = 10
      func dec() { count -= 1 }
      """
    let downContract = try SwiftSourceCompiler.compile(source: down, moduleName: "Down")
    var downCounter: EndlessCounter?
    var downOptions = CheckOptions(
      source: .text(try downContract.translate().module),
      config: .text(try downContract.translate().config))
    downOptions.isSwiftModel = true
    downOptions.onProgress = { progress in
      if case .endlessCounter(let counter) = progress { downCounter = counter }
    }
    let downResult = try downContract.check(options: downOptions)
    XCTAssertEqual(downResult.status, .success)
    XCTAssertEqual(downCounter?.name, "count")
    XCTAssertEqual(downCounter?.isCountingUp, false)

    let withFault = """
      var count: Int = 0
      var ok: Bool = true
      func inc() { count += 1 }
      func fail() {
        if count > 1050 { ok = false }
      }
      /// @always
      func staysOk() -> Bool { return ok }
      """
    let faultContract = try SwiftSourceCompiler.compile(source: withFault, moduleName: "Fault")
    var faultCounter: EndlessCounter?
    var faultOptions = CheckOptions(
      source: .text(try faultContract.translate().module),
      config: .text(try faultContract.translate().config))
    faultOptions.isSwiftModel = true
    faultOptions.onProgress = { progress in
      if case .endlessCounter(let counter) = progress { faultCounter = counter }
    }
    let faultResult = try faultContract.check(options: faultOptions)
    XCTAssertEqual(faultResult.status, .invariantViolation)
    XCTAssertNil(faultCounter)
  }

  private func assertError(
    _ source: String, line: Int, column: Int, message: String,
    file: StaticString = #filePath, testLine: UInt = #line
  ) {
    XCTAssertThrowsError(
      try SwiftSourceCompiler.compile(source: source, moduleName: "Bad"),
      file: file, line: testLine
    ) { error in
      guard let sourceError = error as? SwiftSourceError else {
        return XCTFail("expected SwiftSourceError, got \(error)", file: file, line: testLine)
      }
      XCTAssertEqual(sourceError.line, line, sourceError.description, file: file, line: testLine)
      XCTAssertEqual(
        sourceError.column, column, sourceError.description, file: file, line: testLine)
      XCTAssertTrue(
        sourceError.message.contains(message), sourceError.message, file: file, line: testLine)
    }
  }
}
