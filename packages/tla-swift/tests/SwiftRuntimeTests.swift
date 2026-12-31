import Foundation
import XCTest

@testable import TLA

/// The checker goes on in the same step at some awaits, because Swift's runtime lets no other call in
/// there. This runs them, so that a version of Swift that changes it is noticed.
final class SwiftRuntimeTests: XCTestCase {
  private static let waits = [
    "await empty()",
    "await work()",
    "await nested()",
    "do { try await fail() } catch {}",
    "_ = try? await fail()",
    "let change = { () async -> Void in self.count += 1 }; await change()",
    "_ = await value",
    "await withCheckedContinuation { $0.resume() }",
    "try? await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in c.resume() }",
    "await withUnsafeContinuation { $0.resume() }",
  ]
  /// On the main actor this lets another call in nearly every time, so a run without one is broken.
  private static let control = "await MainActor.run {}"

  private func makeShop(_ head: String) -> String {
    let waits = Self.waits + [Self.control]
    let cases = waits.enumerated().map { "    case \($0): \($1)" }.joined(separator: "\n")
    return """
      \(head) {
        private var left = 1
        private var sold = 0
        private var count = 0
        init() {}
        private func empty() async {}
        private func work() async { count += 1 }
        private func nested() async { await empty(); count += 1; await work() }
        private func fail() async throws { count += 1; throw Fault() }
        private var value: Int { get async { count } }
        func restock() -> Bool { let isWrong = sold > 1; left = 1; sold = 0; return isWrong }
        func buy(_ wait: Int) async {
          if left == 0 { return }
          switch wait {
      \(cases)
          default: break
          }
          left -= 1
          sold += 1
        }
      }

      """
  }

  private func countSwitches(_ mode: String) throws -> [String] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
      do { try FileManager.default.removeItem(at: folder) } catch { XCTFail("\(error)") }
    }
    let source = folder.appendingPathComponent("main.swift")
    let program = folder.appendingPathComponent("waits").path
    let run = """
      func repeatCalls(_ buy: @escaping @Sendable () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
          for _ in 0..<4 { group.addTask { await buy() } }
        }
      }
      let shop = Shop()
      let mainShop = await MainShop()
      for wait in 0...\(Self.waits.count) {
        var found = 0
        var foundOnMain = 0
        for _ in 0..<10000 {
          await repeatCalls { await shop.buy(wait) }
          if await shop.restock() { found += 1 }
          await repeatCalls { await mainShop.buy(wait) }
          if await mainShop.restock() { foundOnMain += 1 }
        }
        print(found, foundOnMain)
      }

      """
    let text =
      "struct Fault: Error {}\n" + makeShop("actor Shop")
      + makeShop("@MainActor final class MainShop") + run
    try text.write(to: source, atomically: true, encoding: .utf8)
    let built = try runSwiftTool(["swiftc", mode, source.path, "-o", program])
    XCTAssertEqual(built.status, 0, built.errors)
    let result = try runSwiftTool([program])
    XCTAssertEqual(result.status, 0, result.errors)
    return String(decoding: result.output, as: UTF8.self).split(separator: "\n").map(String.init)
  }

  private func assertOthersStayOut(_ mode: String) throws {
    let counts = try countSwitches(mode)
    XCTAssertEqual(counts.count, Self.waits.count + 1)
    for (wait, count) in zip(Self.waits, counts) {
      XCTAssertEqual(count, "0 0", "another call got in at \(wait)")
    }
    let onMain = counts.last?.split(separator: " ").last.flatMap { Int($0) } ?? 0
    XCTAssertGreaterThan(onMain, 0, "the calls of \(Self.control) never overlapped")
  }

  func testAwaitsThatGoOnWithoutOptimization() throws { try assertOthersStayOut("-Onone") }

  func testAwaitsThatGoOnWithOptimization() throws { try assertOthersStayOut("-O") }
}
