import XCTest

@testable import TLA

final class SilAsyncTests: XCTestCase {
  private func check(_ source: String, calls: Int = 2) throws -> CheckResult {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try source.write(to: file, atomically: true, encoding: .utf8)
    defer {
      do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") }
    }
    let model = try compileSil([file.path], calls: calls)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { $0 == silLibraryModuleName ? silLibraryModule : nil }
    return try parallelCheck(options)
  }

  func testNestedAwaitKeepsLocalsAndSeesSharedWrites() throws {
    let source = """
      var count = 0
      var finished = 0
      private func increment(_ old: Int) async -> Int {
        await Task.yield()
        return old + 1
      }
      func change() async {
        let next = await increment(count)
        count = next
        finished += 1
      }
      /// @always
      func noLostUpdate() -> Bool { count == finished }
      """
    XCTAssertEqual(try check(source, calls: 1).status, .success)
    XCTAssertEqual(try check(source).violation?.name, "noLostUpdate")
    let fixed = source.replacingOccurrences(of: "count = next", with: "count += 1")
    XCTAssertEqual(try check(fixed).status, .success)
  }

  func testActorRechecksAfterAwait() throws {
    let source = """
      actor Cache {
        var loads = 0
        private func fetch() async {}
        func load() async {
          if loads > 0 { return }
          await fetch()
          loads += 1
        }
        /// @always
        func once() -> Bool { loads <= 1 }
      }
      """
    XCTAssertEqual(try check(source).violation?.name, "once")
    let fixed = source.replacingOccurrences(of: "loads += 1", with: "if loads == 0 { loads += 1 }")
    XCTAssertEqual(try check(fixed).status, .success)
  }

  func testReferenceStateSharesOneHeapAcrossCalls() throws {
    for (kind, isolation) in [("actor", "isolated "), ("class", "")] {
      let source = """
        \(kind) Store {
          var total = 0
          func update() async {
            let previous = total
            await Task.yield()
            total += 1
            if total != previous + 1 { total = -1 }
          }
        }
        /// @always
        func valid(_ store: \(isolation)Store) -> Bool { store.total >= 0 }
        """
      XCTAssertEqual(try check(source).violation?.name, "valid")
    }
  }
}
