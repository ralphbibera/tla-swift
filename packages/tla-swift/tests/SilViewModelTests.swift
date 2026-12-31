import Foundation
import XCTest

@testable import TLA

final class SilViewModelTests: XCTestCase {
  private func check(_ text: String) throws -> (
    result: CheckResult, notes: [String], module: String
  ) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).swift")
    try text.write(to: file, atomically: true, encoding: .utf8)
    defer { do { try FileManager.default.removeItem(at: file) } catch { XCTFail("\(error)") } }
    let model = try compileSil([file.path], calls: nil)
    var options = CheckOptions(source: .text(model.module), config: .text(model.config))
    options.allowsWideIntegers = true
    options.loadModule = { model.modules[$0] }
    return (
      try checkSilSearch(
        options, narrowed: model.narrowed.first, strict: model.strict.first, check: parallelCheck,
        bounded: { _ in }), model.notes, model.module
    )
  }

  private let counter = """
    BEFORE final class Model AFTER {
      WRAP private(set) var count = 0 { didSet { if count > 1 { warnings += 1 } } }
      WRAP var name = "a"
      private(set) var warnings = 0
      private var shown: Int { count * 2 }
      init() {}
      func up() { if count < 3 { count += 1 } }
      func clear() { count = 0 }
      func double() -> Int { shown }
    }
    /// @always
    func ok(_ model: Model) -> Bool { RULE }
    """

  /// Checks one class as it is, and as each kind of view model.
  private func checkEachKind(_ rule: String) throws -> [(kind: String, result: CheckResult)] {
    var kinds = [("plain", "", "", ""), ("@Observable", "import Observation\n@Observable", "", "")]
    #if canImport(Combine)
      kinds.append(("ObservableObject", "import Combine\n", ": ObservableObject", "@Published"))
    #endif
    return try kinds.map { kind, before, after, wrap in
      let text = counter.replacingOccurrences(of: "BEFORE", with: before)
        .replacingOccurrences(of: "AFTER", with: after)
        .replacingOccurrences(of: "WRAP", with: wrap).replacingOccurrences(of: "RULE", with: rule)
      return (kind, try check(text).result)
    }
  }

  func testAViewModelIsCheckedAsAPlainClass() throws {
    for (rule, isBroken) in [
      ("model.count < 3", true), ("model.warnings == 0", true), ("model.double() != 4", true),
      ("model.count < 4", false), ("model.count > 1 || model.count >= 0", false),
      ("model.name == \"a\"", false),
    ] {
      let results = try checkEachKind(rule)
      let plain = results[0].result
      XCTAssertEqual(plain.violation != nil, isBroken, rule)
      for (kind, result) in results.dropFirst() {
        XCTAssertEqual(result.status, plain.status, "\(kind) \(rule)")
        XCTAssertEqual(result.violation?.trace.count, plain.violation?.trace.count, kind)
        XCTAssertEqual(result.distinctStates, plain.distinctStates, "\(kind) \(rule)")
      }
    }
  }

  func testTheStateShowsThePropertiesAndNotTheirStorage() throws {
    let model = try check(
      """
      import Observation
      @Observable final class Model {
        var items: [Int] = []
        @ObservationIgnored private var hits = 0
        func add() { items.append(1); hits += 1 }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.items.isEmpty }
      """)
    XCTAssertTrue(model.module.contains("items |-> ") && model.module.contains("hits |-> "))
    XCTAssertFalse(model.module.contains("_items |->") || model.module.contains("egistrar |->"))
    XCTAssertTrue(
      model.notes.contains("NOT COVERED by this result: code outside that sets items directly"),
      "\(model.notes)")
  }

  func testOwnUseOfTheRegistrarRunsItsClosure() throws {
    let source = """
      import Observation
      @Observable final class Model {
        @ObservationIgnored private var raw = 0
        var count: Int {
          get { access(keyPath: \\.count); return raw }
          set { withMutation(keyPath: \\.count) { raw = newValue } }
        }
        func up() { if count < 2 { count += 1 } }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.count < LIMIT }
      """
    // Code outside can also set the count, and the check calls the setter.
    let broken = try check(source.replacingOccurrences(of: "LIMIT", with: "2"))
    XCTAssertEqual(broken.result.violation?.name, "ok")
    let correct = try check(source.replacingOccurrences(of: "LIMIT", with: "4"))
    XCTAssertEqual(correct.result.status, .success)
  }

  func testAComputedPropertyBesideItsOwnStorageKeepsItsCode() throws {
    let source = """
      import Observation
      @Observable final class Model {
        var _level = 0
        @ObservationIgnored private var _count = 0
        var count: Int { get { _count } set { _count = newValue * 2 } }
        func down() { count = 0 }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.count != 6 }
      """
    let result = try check(source).result
    XCTAssertEqual(result.violation?.trace.last?.action, "set_count")
  }

  func testAnObserverInTheCheckedCodeIsRefusedByName() throws {
    let result = try check(
      """
      import Observation
      @Observable final class Model {
        private(set) var count = 0
        private(set) var seen = 0
        init() {}
        func watch() { withObservationTracking { _ = count } onChange: { [self] in seen += 1 } }
        func up() { if count < 2 { count += 1 } }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.seen == 0 }
      """)
    XCTAssertTrue(
      result.notes.contains { $0.contains("Model.watch()") }
        || result.result.failure?.message.contains("Model.watch()") == true, "\(result)")
  }

  func testASingletonStartsFromItsSharedObject() throws {
    let source = """
      import Observation
      @Observable final class Model {
        static let shared = Model(count: 2)
        private(set) var count: Int
        private init(count: Int) { self.count = count }
        func down() { if count > 0 { count -= 1 } }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.count RULE }
      """
    let broken = try check(source.replacingOccurrences(of: "RULE", with: "> 0"))
    XCTAssertEqual(broken.result.violation?.trace.count, 3)
    let correct = try check(source.replacingOccurrences(of: "RULE", with: "<= 2"))
    XCTAssertEqual(correct.result.status, .success)
  }

  func testARaceInAnAsyncLoadIsFound() throws {
    let source = """
      import Observation
      @Observable @MainActor final class Model {
        private(set) var pages: [Int] = []
        private(set) var isLoading = false
        private var task: Task<Void, Never>?
        func load() async {
          guard !isLoading, pages.isEmpty else { return }
          START
          await Task.yield()
          pages.append(1)
          isLoading = false
        }
        func refresh() { task = Task { await load() } }
      }
      /// @always
      @MainActor func ok(_ model: Model) -> Bool { model.pages.count < 2 }
      """
    let broken = try check(source.replacingOccurrences(of: "START", with: ""))
    XCTAssertEqual(broken.result.violation?.name, "ok")
    let correct = try check(source.replacingOccurrences(of: "START", with: "isLoading = true"))
    XCTAssertEqual(correct.result.status, .success)
  }

  func testAnAsyncFunctionRunsTheClosureThatItsCallerGivesIt() throws {
    let source = """
      var total = 0
      private func with(_ x: Int, _ body: (Int) -> Int) async -> Int {
        await Task.yield()
        return body(x)
      }
      func go() async { let more = total; total = await with(1) { $0 + more } }
      /// @always
      func ok() -> Bool { total RULE }
      """
    let broken = try check(source.replacingOccurrences(of: "RULE", with: "< 2"))
    XCTAssertEqual(broken.result.violation?.name, "ok")
    let correct = try check(source.replacingOccurrences(of: "RULE", with: ">= 0"))
    XCTAssertEqual(correct.result.status, .success)
  }

  func testAnAsyncClosureReturnsOrThrowsLater() throws {
    let source = """
      var isBusy = false
      func run(_ work: () async throws -> Void) async rethrows { BODY }
      /// @always
      func ok() -> Bool { !isBusy }
      """
    let broken = try check(
      source.replacingOccurrences(
        of: "BODY", with: "isBusy = true; try await work(); isBusy = false"))
    XCTAssertEqual(broken.result.violation?.name, "ok")
    let correct = try check(source.replacingOccurrences(of: "BODY", with: "try await work()"))
    XCTAssertEqual(correct.result.status, .success)
  }

  func testAFunctionThatTheClassWritesItselfKeepsItsCode() throws {
    let source = """
      import Observation
      @Observable final class Model {
        private(set) var count = 0
        @ObservationIgnored private(set) var asked = 0
        OWN
        func set() { count = 1 }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.asked == 0 }
      """
    let count = "if asked < 5 { asked += 1 }"
    for own in [
      "func shouldNotifyObservers<T: Equatable>(_ a: T, _ b: T) -> Bool { \(count); return a != b }",
      """
      func withMutation<A, B>(keyPath: KeyPath<Model, A>, _ body: () throws -> B) rethrows -> B {
        \(count)
        return try body()
      }
      """,
    ] {
      let result = try check(source.replacingOccurrences(of: "OWN", with: own)).result
      #if compiler(<6.2)
        if own.contains("shouldNotify") { continue }
      #endif
      XCTAssertEqual(result.violation?.name, "ok", own)
    }
    let without = try check(source.replacingOccurrences(of: "OWN", with: "")).result
    XCTAssertEqual(without.status, .success)
  }

  func testUsingAPropertyWhileItIsLentIsRefusedByName() throws {
    let source = """
      import Observation
      @Observable final class Model {
        private(set) var count = 0
        private(set) var other = 0
        private func hold(_ x: inout Int, _ body: () -> Void) { if x < 3 { x += 1 }; body() }
        func step() { hold(&count) { NAME = 5 } }
        func reset() { count = 0 }
      }
      /// @always
      func ok(_ model: Model) -> Bool { model.other == 0 }
      """
    let same = try check(source.replacingOccurrences(of: "NAME", with: "count"))
    XCTAssertTrue(
      same.notes.contains(
        "NOT COVERED by this result: Model.step(): count is lent by its accessor and also used directly, which Swift can stop at"
      ), "\(same.notes)")
    let apart = try check(source.replacingOccurrences(of: "NAME", with: "other"))
    XCTAssertEqual(apart.result.violation?.name, "ok")
  }

  #if canImport(SwiftUI)
    func testWithAnimationRunsItsClosureAtOnce() throws {
      let source = """
        import SwiftUI
        @MainActor @Observable final class Model {
          private(set) var items: [Int] = [] { didSet { withAnimation(.default) { SET } } }
          private(set) var count = 0
          func add() { if count < 2 { withAnimation { items.append(1) } } }
        }
        /// @always
        @MainActor func ok(_ model: Model) -> Bool { model.count == model.items.count }
        """
      let correct = try check(source.replacingOccurrences(of: "SET", with: "count = items.count"))
      XCTAssertEqual(correct.result.status, .success)
      let broken = try check(source.replacingOccurrences(of: "SET", with: "count = 0"))
      XCTAssertEqual(broken.result.violation?.name, "ok")
    }
  #endif

  #if canImport(Combine)
    func testAPipelineIsRefusedByName() throws {
      let source = """
        import Combine
        final class Model: ObservableObject {
          @Published var count = 0
          @Published private(set) var double = 0
          private var bag = Set<AnyCancellable>()
          CODE
          func set(_ x: Int) { count = x }
        }
        /// @always
        func ok(_ model: Model) -> Bool { model.double == 0 }
        """
      let sink = "$count.sink { [weak self] in self?.double = $0 * 2 }.store(in: &bag)"
      let method = try check(
        source.replacingOccurrences(of: "CODE", with: "func watch() { \(sink) }"))
      XCTAssertTrue(
        method.notes.contains {
          $0.contains("Model.watch()")
            || $0.hasSuffix("what code outside does when it receives $count, $double")
        }, "\(method.notes)")
      let start = try check(source.replacingOccurrences(of: "CODE", with: "init() { \(sink) }"))
      XCTAssertEqual(start.result.status, .error)
      XCTAssertTrue(
        start.result.failure?.message.contains("Publisher<>.sink(receiveValue:)") == true,
        "\(start.result)")
    }

    func testChangesAreAnnouncedWithoutAnEffect() throws {
      let result = try check(
        """
        import Combine
        import SwiftUI
        final class Model: ObservableObject {
          let events = PassthroughSubject<Int, Never>()
          private(set) var count = 0 { willSet { objectWillChange.send() } }
          @MainActor func up() {
            if count < 2 { withAnimation(.default) { count += 1 }; events.send(count) }
          }
        }
        /// @always
        func ok(_ model: Model) -> Bool { model.count < 2 }
        """)
      XCTAssertEqual(result.result.violation?.trace.count, 3)
      XCTAssertTrue(
        result.notes.contains(
          "NOT COVERED by this result: what code outside does when it receives an event of a subject"
        ), "\(result.notes)")
    }

    func testAPublishedPropertyIsChangedOnACopy() throws {
      let source = """
        import Combine
        struct Stop: Error {}
        final class Model: ObservableObject {
          @Published private(set) var count = 0 { didSet { changes += 1 } }
          private(set) var changes = 0
          private(set) var seen = 0
          private func hold(_ x: inout Int, _ body: () throws -> Void) rethrows {
            x += 10
            try body()
            x += 1
          }
          func go() { if changes == 0 { BODY } }
        }
        /// @always
        func ok(_ model: Model) -> Bool { model.changes == 0 || RULE }
        """
      for (body, rule) in [
        // Code that reads or sets the property meanwhile does so on the stored value.
        ("hold(&count) { seen = count; count = 5 }", "(model.count == 11 && model.seen == 0)"),
        // The copy is stored although the call throws.
        ("try? hold(&count) { throw Stop() }", "(model.count == 10 && model.changes == 1)"),
      ] {
        let text = source.replacingOccurrences(of: "BODY", with: body)
        let correct = try check(text.replacingOccurrences(of: "RULE", with: rule)).result
        XCTAssertEqual(correct.status, .success, body)
        let broken = try check(text.replacingOccurrences(of: "RULE", with: "!\(rule)")).result
        XCTAssertEqual(broken.violation?.name, "ok", body)
      }
    }

    func testThePublisherThatAClassWritesItselfRuns() throws {
      let result = try check(
        """
        import Combine
        final class Model: ObservableObject {
          private(set) var asked = 0
          private let own = ObservableObjectPublisher()
          var objectWillChange: ObservableObjectPublisher { asked += 1; return own }
          func tell() { if asked < 3 { objectWillChange.send() } }
        }
        /// @always
        func ok(_ model: Model) -> Bool { model.asked == 0 }
        """)
      XCTAssertEqual(result.result.violation?.name, "ok")
    }

    func testStoredSettingsAreRefusedByName() throws {
      for (property, name) in [
        ("@AppStorage(\"count\") var count = 0", "AppStorage"),
        ("@Published var count = UserDefaults.standard.integer(forKey: \"count\")", "UserDefaults"),
      ] {
        let result = try check(
          """
          import SwiftUI
          final class Model: ObservableObject {
            \(property)
            func up() { if count < 2 { count += 1 } }
          }
          /// @always
          func ok(_ model: Model) -> Bool { model.count < 9 }
          """
        ).result
        XCTAssertEqual(result.status, .error, name)
        XCTAssertTrue(result.failure?.message.contains(name) == true, "\(result)")
      }
    }
  #endif
}
