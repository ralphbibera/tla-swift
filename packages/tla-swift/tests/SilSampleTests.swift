import Foundation
import XCTest

@testable import TLA

final class SilSampleTests: XCTestCase {
  private func check(_ body: String, rule: String = "true") throws -> (
    result: CheckResult, notes: [String]
  ) {
    let text = "var out = 0\n\(body)\n/// @always\nfunc ok() -> Bool { \(rule) }\n"
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: 2)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return (
      try parallelCheck(options), model.notes.filter { $0.hasPrefix("NOT COVERED") }
    )
  }

  func testZeroInsideAnotherValueIsTried() throws {
    let types = """
      struct Amount { var value: Int }
      struct Order { var a: Amount; var b: Int; var c: Int; var d: Int; var e: Int; var f: Int }
      enum Request { case none, pay(Int) }
      """
    for (parameter, value) in [
      ("Amount", "x.value"), ("[Int]", "(x.first ?? 1)"), ("[Amount]", "(x.last?.value ?? 1)"),
      ("Order", "x.a.value"), ("[Order]", "(x.count == 3 ? x[2].f : 1)"), ("Int?", "(x ?? 1)"),
      ("[Bool: Int]", "(x[true] ?? 1)"),
      ("Request", "{ if case .pay(let n) = x { return n }; return 1 }()"),
      ("(Int, Bool)", "x.0"),
    ] {
      let broken = try check("\(types)\nfunc split(_ x: \(parameter)) { out = 100 / \(value) }")
      XCTAssertEqual(broken.result.status, .error, parameter)
      XCTAssertTrue(broken.result.failure?.message.contains("Swift traps") == true, parameter)
      let correct = try check(
        "\(types)\nfunc split(_ x: \(parameter)) { let n = \(value); if n != 0 { out = 100 / n } }")
      XCTAssertEqual(correct.result.status, .success, parameter)
    }
  }

  func testEveryCombinationOfTheFieldsIsTried() throws {
    let found = try check(
      """
      struct Pair { var a: Int; var b: Int }
      func set(_ p: Pair) { if p.a == 3 && p.b == -3 { out = 1 } }
      """, rule: "out == 0")
    XCTAssertEqual(found.result.violation?.name, "ok")
    XCTAssertEqual(found.notes, [])
  }

  func testArraysOfThreeAreTried() throws {
    let found = try check(
      "func set(_ xs: [Int]) { if xs == [3, 1, -2] { out = 1 } }", rule: "out == 0")
    XCTAssertEqual(found.result.violation?.name, "ok")
    XCTAssertEqual(found.notes, [])
  }

  func testOneOfManyArgumentsTakesEveryValue() throws {
    for name in ["a", "e"] {
      let broken = try check(
        "func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int) { out = 100 / (\(name) - 3) }")
      XCTAssertEqual(broken.result.status, .error, name)
    }
    let correct = try check(
      "func mix(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int) { out = a == 3 ? 0 : 1 / (a - 3) }"
    )
    XCTAssertEqual(correct.result.status, .success)
    XCTAssertEqual(
      correct.notes,
      [
        "NOT COVERED by this result: other values of mix(_:_:_:_:_:), tried with one argument at a time outside -1, 0 and 2 while the others are 3 samples"
      ])
  }

  func testNarrowedValuesAreNamedOncePerCall() throws {
    let result = try check(
      """
      struct Pair { var a: Int; var b: Int }
      func whole(_ a: Int, _ b: Int, _ c: Int) {}
      func many(_ all: [Pair]) {}
      /// @range(0...50)
      func bounded(_ all: [Int]) {}
      func ranged(_ range: Range<Int>) {}
      """)
    XCTAssertEqual(
      result.notes,
      [
        "NOT COVERED by this result: other values of many(_:), tried with Array<Pair> with more than one element only from 3 samples of Pair",
        "NOT COVERED by this result: other values of bounded(_:), tried with Array<Int> of up to 2 elements",
        "NOT COVERED by this result: other values of ranged(_:), tried with Range<Int> as an empty one from 0 and one from -1 to 2",
      ])
  }

  func testAnInitThatRefusesMostValuesStillMakesSome() throws {
    let source = """
      struct Month { let n: Int; init(_ n: Int) { precondition(n >= 3); self.n = n } }
      func set(_ a: Month, _ all: [Month]) { out = a.n }
      """
    XCTAssertEqual(try check(source, rule: "out != 3").result.violation?.name, "ok")
    XCTAssertEqual(try check(source).result.status, .success)
  }

  func testALongSearchStartsAgainWithFewerValues() throws {
    let source = """
      struct List {
        private(set) var items: [Int] = []
        init() {}
        mutating func replace(_ all: [Int]) { items = all }
        mutating func append(_ x: Int) { if items.count < 3 { items.append(x) } }
      }
      /// @always
      func ok(_ list: List) -> Bool { RULE }
      """
    func search(_ rule: String) throws -> (result: CheckResult, narrowed: SilModel?) {
      let text = source.replacingOccurrences(of: "RULE", with: rule)
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
      try text.write(to: file, atomically: true, encoding: .utf8)
      defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
      let model = try compileSil([file.path], calls: 4)
      var options = CheckOptions(source: .text(model.module), config: .text(model.config))
      options.allowsWideIntegers = true
      options.loadModule = { model.modules[$0] }
      var narrowed: SilModel?
      let result = try checkSilSearch(
        options, narrowed: model.narrowed.first, check: parallelCheck,
        isRestarting: { next, _ in narrowed = next }, bounded: { _ in })
      return (result, narrowed)
    }
    let long = try search("list.items.count < 4")
    XCTAssertEqual(long.result.status, .success)
    XCTAssertEqual(
      long.narrowed?.notes.filter { $0.hasPrefix("NOT COVERED") },
      [
        "NOT COVERED by this result: other values of List.replace(_:), tried with Int inside another value only from -1, 0 and 2; Array<Int> of up to 2 elements"
      ])
    // The first search still finds what the second one can't.
    let broken = try search("list.items != [3, 3, 3]")
    XCTAssertEqual(broken.result.violation?.trace.count, 2)
    XCTAssertNil(broken.narrowed)
  }

  func testTheLastRungTakesAFewSamplesOfEachArgument() throws {
    let model = try compile(
      """
      var out = 0
      func set(_ all: [Int], _ n: Int) { out = n }
      /// @always
      func ok() -> Bool { true }
      """)
    let last = model.narrowed.first?.narrowed.first
    XCTAssertEqual(
      last?.notes.filter { $0.hasPrefix("NOT COVERED") },
      [
        "NOT COVERED by this result: other values of set(_:_:), tried with only 5 samples of Array<Int>"
      ])
    XCTAssertEqual(last?.module.contains("p2 \\in -3..3"), true)
    XCTAssertEqual(last?.narrowed.count, 0)
  }

  private func compile(_ text: String) throws -> SilModel {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    return try compileSil([file.path], calls: 2)
  }
}
