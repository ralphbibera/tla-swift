import Foundation
import XCTest

@testable import TLA

/// A file in a package is compiled with its module, and its check is about that file.
final class SilPackageTests: XCTestCase {
  private func withPackage<Result>(
    _ files: [String: String], _ work: (URL) throws -> Result
  ) throws -> Result {
    let name = "tla-package-\(UUID().uuidString)"
    let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
      .appendingPathComponent(name)
    let sources = folder.appendingPathComponent("Sources/Shop")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    defer {
      do {
        try FileManager.default.removeItem(at: folder)
        let caches = try FileManager.default.url(
          for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("tla-swift")
        for built in try FileManager.default.contentsOfDirectory(atPath: caches.path)
        where built.hasPrefix(name) {
          try FileManager.default.removeItem(at: caches.appendingPathComponent(built))
        }
      } catch { XCTFail("\(error)") }
    }
    try """
    // swift-tools-version: 6.0
    import PackageDescription
    let package = Package(name: "Shop", targets: [.target(name: "Shop")])
    """.write(
      to: folder.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
    for (file, text) in files {
      try text.write(to: sources.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    return try work(sources)
  }

  private let till = """
    final class Till {
      private(set) var cash = 0
      func add() { if cash < 3 { cash += 1 } }
      func count() -> Int { 6 / (4 - cash) }
    }
    """
  private let odd = """
    protocol Odd { var value: Int { get } }
    extension Till {
      func first(_ odd: any Odd) -> Int { 6 / odd.value }
      func second(_ odd: any Odd) -> Int { 7 / odd.value }
    }
    """

  func testAFileOfWhichNothingIsCalledIsNotAPass() throws {
    try withPackage(["Till.swift": till, "Odd.swift": odd]) { sources in
      let file = sources.appendingPathComponent("Odd.swift").path
      let result = TLA.check(try TLA.compile(files: [file]))
      XCTAssertEqual(result.status, .error)
      XCTAssertEqual(result.failure?.exitCode, 75)
      XCTAssertEqual(
        result.failure?.message,
        "tla-swift can't check Odd.swift: it doesn't call any of the 2 functions in it that code outside can call, for the reasons above"
      )
      XCTAssertTrue(result.notes.contains { $0.contains("first(_:)") }, "\(result.notes)")
    }
  }

  func testAFileWithoutAFunctionIsNotAPass() throws {
    let files = ["Till.swift": till, "Shown.swift": "protocol Shown { var till: Till { get } }"]
    try withPackage(files) { sources in
      let file = sources.appendingPathComponent("Shown.swift").path
      do {
        let result = TLA.check(try TLA.compile(files: [file]))
        XCTAssertEqual(
          result.failure?.message,
          "tla-swift can't check Shown.swift: it has no function that code outside can call")
      } catch let error as TLA.ApiError {
        XCTAssertTrue("\(error)".contains("no function that code outside can call"), "\(error)")
      }
    }
  }

  func testAViolationElsewhereIsStillFound() throws {
    let files = [
      "Till.swift": till.replacingOccurrences(of: "4 - cash", with: "3 - cash"), "Odd.swift": odd,
    ]
    try withPackage(files) { sources in
      let file = sources.appendingPathComponent("Odd.swift").path
      let result = TLA.check(try TLA.compile(files: [file]))
      XCTAssertNotEqual(result.status, .success)
    }
  }

  func testAFileOfRulesIsCheckedWithItsModule() throws {
    let rules = "/// @always\nfunc isSmall(_ till: Till) -> Bool { till.cash < 4 }"
    try withPackage(["Till.swift": till, "Rules.swift": rules]) { sources in
      let file = sources.appendingPathComponent("Rules.swift").path
      let result = TLA.check(try TLA.compile(files: [file]))
      XCTAssertEqual(result.status, .success, "\(result.failure?.message ?? "")")
    }
  }

  func testAFileOfWhichAPartIsCalledSaysHowMuch() throws {
    let files = ["Till.swift": till + "\n" + odd, "Rest.swift": "func rest() -> Int { 1 }"]
    try withPackage(files) { sources in
      let file = sources.appendingPathComponent("Till.swift").path
      var started: [String] = []
      let models = try compileSilGroups([file], calls: nil, onPackage: { started.append($0) })
      XCTAssertEqual(started.count, 1)
      XCTAssertTrue(
        started[0].hasPrefix("Building Shop (2 files) from the package in "), started[0])
      XCTAssertTrue(started[0].hasSuffix("because Till.swift is a part of it"), started[0])
      XCTAssertFalse(models.flatMap(\.notes).contains { $0.contains("rest()") })
      let result = TLA.check(try TLA.compile(files: [file]))
      XCTAssertEqual(result.status, .success)
      XCTAssertEqual(
        result.notes.last,
        "tla-swift checks 2 of the 4 functions in Till.swift that code outside can call: the lines above say why it checks none of the others"
      )
    }
  }

  func testAFileOfWhichEverythingIsCalledSaysNothing() throws {
    try withPackage(["Till.swift": till, "Odd.swift": odd]) { sources in
      let file = sources.appendingPathComponent("Till.swift").path
      let result = TLA.check(try TLA.compile(files: [file]))
      XCTAssertEqual(result.status, .success)
      XCTAssertFalse(result.notes.contains { $0.hasPrefix("tla-swift checks") }, "\(result.notes)")
    }
  }

  func testAValueThatTheFileDoesNotUseIsNotNamed() throws {
    let files = [
      "Till.swift": till,
      "Names.swift": "enum Names { static let first: Int = [1, 2].map { $0 * 2 }[1] }",
      "Used.swift": """
      nonisolated(unsafe) private(set) var total = 0
      enum Rate { static let current: Int = total + 1 }
      func read() -> Int { Rate.current }
      func grow() { if total < 3 { total += 1 } }
      """,
    ]
    try withPackage(files) { sources in
      func notes(_ name: String) throws -> [String] {
        try compileSilGroups([sources.appendingPathComponent(name).path], calls: nil)
          .flatMap { $0.fileNotes + $0.notes }
      }
      let till = try notes("Till.swift")
      XCTAssertFalse(till.contains { $0.contains("Names.first") || $0.contains("Rate") }, "\(till)")
      let used = try notes("Used.swift")
      XCTAssertTrue(
        used.contains { $0.hasPrefix("computed when a call first uses it: static Rate.current.") },
        "\(used)")
    }
  }
}
