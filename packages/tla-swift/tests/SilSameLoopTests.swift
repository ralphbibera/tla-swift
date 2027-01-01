import Foundation
import XCTest

@testable import TLA

final class SilSameLoopTests: XCTestCase {
  private let source = """
    enum Bad: Error { case low(Int) }
    enum Mode { case idle, on(Int), off }
    func sum(_ xs: [Int]) -> Int { var s = 0; for x in xs { s += x }; return s }
    func sumReduced(_ xs: [Int]) -> Int { xs.reduce(0) { $1 + $0 } }
    func sumFrom1(_ xs: [Int]) -> Int { var s = 0; var i = 1; while i <= xs.count { s += xs[i - 1]; i += 1 }; return s }
    func sumBut5th(_ xs: [Int]) -> Int { var s = 0; var i = 0; for x in xs { s += x; if i == 5 { s += 1 }; i += 1 }; return s }
    func sumStop(_ xs: [Int]) -> Int { var s = 0; for x in xs { if s == 777 { break }; s += x }; return s }
    func find(_ xs: [Int], _ k: Int) -> Int? { for x in xs { if x == k { return x } }; return nil }
    func findFirst(_ xs: [Int], _ k: Int) -> Int? { xs.first { $0 == k } }
    func check(_ xs: [Int]) throws -> Int { for x in xs { if x < 0 { throw Bad.low(x) } }; return xs.count }
    func checkFirst(_ xs: [Int]) throws -> Int { if let bad = xs.first(where: { $0 < 0 }) { throw Bad.low(bad) }; return xs.count }
    func double(_ xs: [Int]) -> [Int] { xs.map { $0 * 2 } }
    func doubleEach(_ xs: [Int]) -> [Int] { var o: [Int] = []; xs.forEach { o.append($0 + $0) }; return o }
    func doubleBut(_ xs: [Int]) -> [Int] { var o: [Int] = []; for x in xs { o.append(x == 999 ? 0 : x * 2) }; return o }
    func kept(_ xs: [Int]) -> [Int] { xs.filter { $0 > 0 }.map { $0 * 2 } }
    func keptInOneLoop(_ xs: [Int]) -> [Int] { var o: [Int] = []; for x in xs { if !(x > 0) { continue }; o.append(x * 2) }; return o }
    func keptFew(_ xs: [Int]) -> [Int] { var o: [Int] = []; for x in xs { if x > 0 && o.count < 2 { o.append(x * 2) } }; return o }
    func tidy(_ xs: [Int]) throws -> [Int] { try xs.map { if $0 < 0 { throw Bad.low($0) }; return $0 }.map { $0 * 2 } }
    func tidyInOneLoop(_ xs: [Int]) throws -> [Int] { var o: [Int] = []; for x in xs { if x < 0 { throw Bad.low(x) }; o.append(x * 2) }; return o }
    func pairs(_ xs: [Int]) -> Int { var c = 0; for x in xs { for y in xs { if x < y { c += 1 } } }; return c }
    func pairsTurned(_ xs: [Int]) -> Int { var c = 0; for x in xs { for y in xs { if y > x { c += 1 } } }; return c }
    func lastOn(_ ms: [Mode]) -> Mode { var m = Mode.idle; for x in ms { if case .on = x { m = x } }; return m }
    func lastOnAgain(_ ms: [Mode]) -> Mode { var m = Mode.idle; for x in ms { switch x { case .on(let n): m = .on(n); default: break } }; return m }
    func count(_ n: Int) -> Int { var i = 0; while i < n { i += 1 }; return i }
    func countAgain(_ n: Int) -> Int { var i = 0; while n > i { i += 1 }; return i }
    func countPast100(_ n: Int) -> Int { var i = 0; while i < n { i += 1; if i == 100 { i += 1 } }; return i }
    func countForever(_ n: Int) -> Int { var i = 0; while i < n { if i != 100 { i += 1 } }; return i }
    func spin(_ n: Int) -> Int { while n > 50 {}; return n }
    func plain(_ n: Int) -> Int { n }
    func join(_ xs: [String]) -> String { var s = ""; for x in xs { s += x }; return s }
    func joinReduced(_ xs: [String]) -> String { xs.reduce("") { $0 + $1 } }
    func joinBack(_ xs: [String]) -> String { var s = ""; for x in xs { s = x + s }; return s }
    func greet(_ a: String) -> String { "hi " + a }
    func greetAgain(_ a: String) -> String { "hi" + " " + a }
    func atMost(_ a: String, _ b: String) -> Bool { a <= b }
    func notAfter(_ a: String, _ b: String) -> Bool { !(b < a) }
    func before(_ a: String, _ b: String) -> Bool { a < b }
    func rare(_ x: Int, _ y: Int) -> Bool { x * 3 + y == 54321 && y > 7 }
    func never(_ x: Int, _ y: Int) -> Bool { false }
    """

  private func compare(_ left: String, _ right: String) throws -> Int {
    let lines = source.components(separatedBy: "\n").filter { line in
      !line.hasPrefix("func ") || [left, right].contains { line.hasPrefix("func \($0)(") }
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".swift")
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    try Data(lines.joined(separator: "\n").utf8).write(to: file)
    return runSame(["\(file.path):\(left)", "\(file.path):\(right)"])
  }

  func testLoopsThatDoTheSame() throws {
    try requireSolver()
    for (left, right) in [
      ("sum", "sumReduced"), ("sum", "sumFrom1"), ("find", "findFirst"), ("check", "checkFirst"),
      ("double", "doubleEach"), ("pairs", "pairsTurned"), ("lastOn", "lastOnAgain"),
    ] {
      XCTAssertEqual(try compare(left, right), 0, "\(left) \(right)")
    }
  }

  func testLoopsOverTextAndInARowThatDoTheSame() throws {
    try requireSolver()
    for (left, right) in [
      ("count", "countAgain"), ("join", "joinReduced"), ("greet", "greetAgain"),
      ("atMost", "notAfter"), ("kept", "keptInOneLoop"), ("keptInOneLoop", "kept"),
    ] {
      XCTAssertEqual(try compare(left, right), 0, "\(left) \(right)")
    }
  }

  func testLoopsThatDiffer() throws {
    try requireSolver()
    for (left, right) in [
      ("sum", "sumStop"), ("double", "doubleBut"), ("join", "joinBack"), ("atMost", "before"),
      ("rare", "never"), ("kept", "keptFew"),
      // Two passes throw before the second can crash.
      ("tidy", "tidyInOneLoop"),
    ] {
      XCTAssertEqual(try compare(left, right), 12, "\(left) \(right)")
    }
  }

  /// These differ only after many turns, or one of them never ends.
  func testLoopsThatItCanNotTell() throws {
    for (left, right) in [
      ("sum", "sumBut5th"), ("count", "countPast100"), ("count", "countForever"),
      ("countForever", "count"), ("spin", "plain"), ("plain", "spin"), ("spin", "spin"),
    ] {
      XCTAssertEqual(try compare(left, right), 75, "\(left) \(right)")
    }
  }
}
