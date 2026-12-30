import Foundation
import XCTest

@testable import TLA

final class SwiftSoundnessTests: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("tla-soundness-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    if let directory {
      try? FileManager.default.removeItem(at: directory)
    }
  }

  private func write(_ name: String, _ contents: String) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  private func captureCheckSpecs(_ args: [String]) throws -> (
    status: Int, stdout: String, stderr: String
  ) {
    let outPipe = Pipe()
    let errPipe = Pipe()
    let outFD = dup(STDOUT_FILENO)
    let errFD = dup(STDERR_FILENO)
    dup2(outPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    dup2(errPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
    var restored = false
    defer {
      if !restored {
        fflush(stdout)
        fflush(stderr)
        dup2(outFD, STDOUT_FILENO)
        dup2(errFD, STDERR_FILENO)
        close(outFD)
        close(errFD)
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
      }
    }
    let status = try checkSpecs(
      args, JavaProperties(systemProperties: OrderedMap(), libraries: []))
    fflush(stdout)
    fflush(stderr)
    dup2(outFD, STDOUT_FILENO)
    dup2(errFD, STDERR_FILENO)
    close(outFD)
    close(errFD)
    try? outPipe.fileHandleForWriting.close()
    try? errPipe.fileHandleForWriting.close()
    restored = true
    let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return (status, stdout, stderr)
  }

  private func checkSwift(_ source: String, name: String = "Model") throws -> TLA.CheckResult {
    let url = try write("\(name).swift", source)
    let spec = try TLA.compile(source: source, fileName: url.path)
    return TLA.check(spec)
  }

  func testLoopMutationIsExposedAndRefusedByProof() throws {
    let source = """
      var n = 0
      func step() { n = 1 }
      func corrupt() -> Int {
        for x in [2] { n = x }
        return n
      }
      func ok() -> Bool { return n < 2 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "Loop")
    XCTAssertTrue(contract.actions.contains { $0.name == "corrupt" })
    let result = try checkSwift(source, name: "Loop")
    XCTAssertEqual(result.status, .invariantViolation)
    XCTAssertEqual(result.violation?.name, "ok")
    XCTAssertThrowsError(try SwiftProofModule.module(source: source, moduleName: "Loop"))
  }

  func testProofManyKeepsActionSymbolicallyAndProofOmitRefuses() throws {
    let many = """
      var n = 0
      func step() { n = 1 }
      func missed(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ e: Int, _ f: Int, _ g: Int, _ h: Int) -> Int {
        n = 2
        return n
      }
      func ok() -> Bool { return n < 2 }
      """
    let contract = try SwiftSourceCompiler.compile(source: many, moduleName: "ProofMany")
    XCTAssertTrue(contract.skippedFunctions.contains { $0.name == "missed" })
    let proof = try SwiftProofModule.module(source: many, moduleName: "ProofMany")
    XCTAssertTrue(proof.contains("missed(a, b, c, d, e, f, g, h)"), proof)
    XCTAssertTrue(proof.contains("Next == \\/ step"), proof)
    XCTAssertTrue(proof.contains("\\/ \\E a \\in Int"), proof)

    let omit = """
      var n = 0
      func step() { n = 1 }
      func missed(_ x: Double) -> Int { n = 2; return n }
      func ok() -> Bool { return n < 2 }
      """
    XCTAssertThrowsError(try SwiftProofModule.module(source: omit, moduleName: "ProofOmit")) {
      error in
      XCTAssertTrue("\(error)".contains("missed"), "\(error)")
      XCTAssertTrue("\(error)".contains("Double"), "\(error)")
    }
  }

  func testLocalVariableMutationKeepsBoolPredicateAsInvariant() throws {
    let source = """
      var n = 0
      func step() { n = 1 }
      func ok() -> Bool {
        var value = n
        value += 1
        return value <= 1
      }
      """
    let tagged = """
      var n = 0
      func step() { n = 1 }
      /// @always
      func ok() -> Bool {
        var value = n
        value += 1
        return value <= 1
      }
      """
    for variant in [source, tagged] {
      let contract = try SwiftSourceCompiler.compile(source: variant, moduleName: "CheckLocal")
      XCTAssertFalse(contract.actions.contains { $0.name == "ok" })
      XCTAssertNotNil(contract.invariants["ok"])
      let result = try checkSwift(variant, name: "CheckLocal")
      XCTAssertEqual(result.status, .invariantViolation)
      XCTAssertEqual(result.violation?.name, "ok")
    }
  }

  func testClassMethodVisibilityAndMutatingReturnMethods() throws {
    let checkClass = """
      final class Store {
        var n = 0
        func step() { self.n = 1 }
        func corrupt() -> Int { self.n = 2; return self.n }
        func ok() -> Bool { return self.n < 2 }
      }
      """
    let checkContract = try SwiftSourceCompiler.compile(
      source: checkClass, moduleName: "CheckClass")
    XCTAssertTrue(checkContract.actions.contains { $0.name == "Store_corrupt" })
    XCTAssertEqual(try checkSwift(checkClass, name: "CheckClass").status, .invariantViolation)

    let privateClass = """
      final class Store {
        var n = 0
        func step() { self.n = 1 }
        private func internalOnly() { self.n = 2 }
        func ok() -> Bool { return self.n < 2 }
      }
      """
    let privateContract = try SwiftSourceCompiler.compile(
      source: privateClass, moduleName: "PrivateClass")
    XCTAssertFalse(privateContract.actions.contains { $0.name == "Store_internalOnly" })
    XCTAssertEqual(try checkSwift(privateClass, name: "PrivateClass").status, .success)
  }

  func testTransitiveAndLoopMutationsAreDetected() throws {
    let helper = """
      var n = 0
      private func write() { n = 2 }
      func corrupt() -> Int { write(); return n }
      func ok() -> Bool { return n < 2 }
      """
    XCTAssertEqual(try checkSwift(helper, name: "Helper").status, .invariantViolation)

    let shadowed = """
      var n = 0
      func step() { n = 1 }
      func ok() -> Bool {
        var n = 0
        n += 1
        return n == 1
      }
      """
    let contract = try SwiftSourceCompiler.compile(source: shadowed, moduleName: "Shadowed")
    XCTAssertFalse(contract.actions.contains { $0.name == "ok" })
    XCTAssertNotNil(contract.invariants["ok"])
  }

  func testApiStripsTlaSuffixEnforcesOverLimitAndUsesProofModule() throws {
    let actorURL = try write(
      "Actor.tla.swift",
      """
      var n = 0
      func step() { n = 1 }
      func bad(x: Double) { n = 2 }
      func ok() -> Bool { return n < 2 }
      """)
    let actorSpec = try TLA.compile(
      source: try String(contentsOf: actorURL, encoding: .utf8), fileName: actorURL.path)
    XCTAssertEqual(actorSpec.name, "Actor")
    XCTAssertThrowsError(try SwiftProofModule.module(file: actorURL)) { error in
      XCTAssertTrue("\(error)".contains("bad"), "\(error)")
    }

    let cleanURL = try write(
      "CleanActor.tla.swift",
      """
      var n = 0
      func step() { n = 1 }
      func ok() -> Bool { return n < 2 }
      """)
    let proofModule = try SwiftProofModule.module(file: cleanURL)
    XCTAssertTrue(proofModule.hasPrefix("---- MODULE CleanActor ----"), proofModule)
  }

  func testApiOverLimitReturnsErrorAndProveCompilesSwift() async throws {
    let overLimit = """
      final class Counter {
        var count: Int = 0
        func increment() {
          if self.count < 1005 { self.count += 1 }
        }
        func small() -> Bool { return self.count < 1004 }
      }
      """
    let overSpec = try TLA.compile(
      source: overLimit, fileName: directory.appendingPathComponent("OverLimit.swift").path)
    let overResult = TLA.check(overSpec)
    XCTAssertEqual(overResult.status, .error)
    XCTAssertEqual(overResult.failure?.exitCode, 75)

    let counter = """
      var n = 0
      func step() { if n < 3 { n += 1 } }
      func ok() -> Bool { return n <= 3 }
      """
    let counterSpec = try TLA.compile(
      source: counter, fileName: directory.appendingPathComponent("Counter.swift").path)
    let proved = try await TLA.prove(counterSpec, options: .init(isCacheDisabled: true))
    XCTAssertGreaterThan(proved.obligations.count, 0)

    let omit = """
      var n = 0
      func step() { n = 1 }
      func missed(_ x: Double) -> Int { n = 2; return n }
      func ok() -> Bool { return n < 2 }
      """
    let omitSpec = try TLA.compile(
      source: omit, fileName: directory.appendingPathComponent("ProofOmit.swift").path)
    do {
      _ = try await TLA.prove(omitSpec, options: .init(isCacheDisabled: true))
      XCTFail("expected TLA.prove to refuse ProofOmit")
    } catch {
      XCTAssertTrue("\(error)".contains("Double"), "\(error)")
    }
  }

  func testSameRefusesWrappingArithmeticAndInout() throws {
    let wrap = try write(
      "Wrap.swift",
      """
      func checked(x: Int) -> Int { return x + 1 }
      func wrapping(x: Int) -> Int { return x &+ 1 }
      """)
    let wrapResult = SameCommand.run(arguments: ["\(wrap.path):checked", "\(wrap.path):wrapping"])
    XCTAssertEqual(wrapResult.status, 75)
    XCTAssertTrue(wrapResult.stderr.contains("wrapping arithmetic"), wrapResult.stderr)

    let inoutFile = try write(
      "Inout.swift",
      """
      func touch(_ x: inout Bool) -> Bool { x = true; return true }
      func leave(_ x: inout Bool) -> Bool { return true }
      """)
    let inoutResult = SameCommand.run(
      arguments: ["\(inoutFile.path):touch", "\(inoutFile.path):leave"])
    XCTAssertEqual(inoutResult.status, 75)
    XCTAssertTrue(inoutResult.stderr.contains("inout parameters"), inoutResult.stderr)
  }

  func testTrapsShortCircuitAndCollectionSemantics() throws {
    let returnTrap = """
      var n = 0
      func step(_ divisor: Int) -> Int {
        n = 1
        return 10 / divisor
      }
      func ok() -> Bool { return n <= 1 }
      """
    XCTAssertEqual(try checkSwift(returnTrap, name: "Return").status, .error)

    let deadTrap = """
      var n = 0
      func step() {
        let q = 1 / n
        n = 1
      }
      func ok() -> Bool { return n <= 1 }
      """
    XCTAssertEqual(try checkSwift(deadTrap, name: "Dead").status, .error)

    let readTrap = """
      var n = 0
      func step() { n = 1 }
      func read() -> Int {
        let divisor = n - 1
        return 1 / divisor
      }
      """
    let readResult = try checkSwift(readTrap, name: "Read")
    XCTAssertEqual(readResult.status, .invariantViolation)
    XCTAssertEqual(readResult.violation?.name, "read")

    let drops = """
      var xs: [Int] = []
      func step() { xs.removeLast() }
      func ok() -> Bool { return xs.isEmpty }
      """
    XCTAssertEqual(try checkSwift(drops, name: "Drops").status, .error)

    let popEmpty = """
      var xs: [Int] = []
      var last: Int? = nil
      func step() { last = xs.popLast() }
      func ok() -> Bool { return xs.isEmpty && last == nil }
      """
    XCTAssertEqual(try checkSwift(popEmpty, name: "PopEmpty").status, .success)

    let arrayGuard = """
      var n = 0
      var a: [Int] = [2]
      func step() { n = 1 }
      func ok(x: Int) -> Bool { return x < 0 || x >= a.count || a[x] == 2 }
      """
    XCTAssertEqual(try checkSwift(arrayGuard, name: "ArrayGuard").status, .success)

    let lazyGuard = """
      var n = 0
      func step() { n = 1 }
      func safe(x: Int) -> Bool { return x == 0 || 10 / x != n }
      """
    XCTAssertEqual(try checkSwift(lazyGuard, name: "LazyGuard").status, .success)

    let firstCase = """
      var values: [Int] = [3, 1, 2]
      var result = 0
      func step() { result = values.first(where: { x in x > 0 }) ?? 0 }
      func ok() -> Bool { return result != 3 }
      """
    XCTAssertEqual(try checkSwift(firstCase, name: "First").status, .invariantViolation)

    let reduceCase = """
      var digits: [Int] = [1, 2, 3]
      var result = 0
      func step() { result = digits.reduce(0) { p, d in p * 10 + d } }
      func ok() -> Bool { return result != 123 }
      """
    XCTAssertEqual(try checkSwift(reduceCase, name: "Reduce").status, .invariantViolation)

    let setMap = """
      var items: Set<Int> = [1, 2]
      var result: [Int] = []
      func step() { result = items.map { x in 0 } }
      func ok() -> Bool { return result.count != 2 }
      """
    XCTAssertEqual(try checkSwift(setMap, name: "SetMap").status, .invariantViolation)

    let prec = """
      var x = 0
      func step() { x = 1 | 2 + 1 }
      func ok() -> Bool { return x <= 3 }
      """
    XCTAssertEqual(try checkSwift(prec, name: "Prec").status, .invariantViolation)

    let nilPrec = """
      var flag: Bool? = true
      var value = true
      func step() { value = flag ?? false && false }
      func ok() -> Bool { return value }
      """
    XCTAssertEqual(try checkSwift(nilPrec, name: "NilPrec").status, .invariantViolation)

    let rangeCase = """
      var values: [Int] = []
      func step() { values = (1...3).filter { $0 > 1 } }
      func ok() -> Bool { return values.count != 2 }
      """
    XCTAssertEqual(try checkSwift(rangeCase, name: "Range").status, .invariantViolation)
  }

  func testMultiFileHidesIndentedAndPublicHelpersAndReportsSkips() throws {
    let model = try write(
      "Hidden.tla.swift",
      """
      var n = 0
      func step() { n = 1 }
      func ok() -> Bool { return n < 2 }
      """)
    let indented = try write("Indented.swift", "  func unused() { n = 2 }\n")
    let publicHelper = try write("Public.swift", "public func unused() { n = 2 }\n")
    for helper in [indented, publicHelper] {
      let contract = try SwiftMultiFileCompiler.compile(paths: [model.path, helper.path])
      XCTAssertFalse(contract.actions.contains { $0.name == "unused" })
      XCTAssertTrue(
        contract.notes.contains { $0.contains("does not run `unused`") }, "\(contract.notes)")
      XCTAssertEqual(try contract.check().status, .success)
    }

    let actor = try write(
      "Actor.tla.swift",
      """
      var n = 0
      func step() { n = 1 }
      func bad(x: Double) { n = 2 }
      func ok() -> Bool { return n < 2 }
      """)
    let empty = try write("Empty.swift", "func helper() -> Int { return 1 }\n")
    let run = try captureCheckSpecs([
      "-noGenerateSpecTE", "-fp", "0", "-seed", "1", actor.path, empty.path,
    ])
    XCTAssertEqual(run.status, 0)
    XCTAssertTrue(run.stdout.contains("TLA-swift calls no bad"), run.stdout)
  }

  func testCliHonorsInvAndSimulateOnSwift() throws {
    let counter = try write(
      "Counter.swift",
      """
      var n = 0
      func step() { if n < 3 { n += 1 } }
      func ok() -> Bool { return n <= 3 }
      """)
    let invRun = try captureCheckSpecs(
      ["-noGenerateSpecTE", "-fp", "0", "-seed", "1", "-inv", "FALSE", counter.path])
    XCTAssertEqual(invRun.status, 12, invRun.stdout)

    let simRun = try captureCheckSpecs(
      [
        "-noGenerateSpecTE", "-fp", "0", "-seed", "1", "-simulate", "num=3", "-depth", "1",
        counter.path,
      ])
    XCTAssertEqual(simRun.status, 0, simRun.stdout)
    XCTAssertTrue(simRun.stdout.contains("Running Random Simulation"), simRun.stdout)
    XCTAssertTrue(simRun.stdout.contains("3 traces generated"), simRun.stdout)
  }

  func testRightAssociativeNilCoalescingAndHalfOpenRange() throws {
    let source = """
      var a: Int? = nil
      var b: Int? = 2
      var c: Int = 5
      var result = 0
      var items: [Int] = []
      func step() {
        result = a ?? b ?? c
        items = Array(1..<3)
      }
      func ok() -> Bool { return (result == 0 && items.isEmpty) || (result == 2 && items.count == 2) }
      """
    XCTAssertEqual(try checkSwift(source, name: "RightAssoc").status, .success)
  }

  func testShortCircuitConditionalSideEffects() throws {
    let cases: [(String, String, TLA.CheckStatus)] = [
      (
        "ShortOr",
        """
        var n: Int = 0
        private func f() -> Bool { n += 1; return true }
        func step() { if n == 0 { let q = true || f(); if q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "ShortAnd",
        """
        var n: Int = 0
        private func f() -> Bool { n += 1; return true }
        func step() { if n == 0 { let q = false && f(); if !q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "ShortIf",
        """
        var n: Int = 0
        private func f() -> Bool { n += 1; return true }
        func step() { if n == 0 { if true || f() { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "ShortVar",
        """
        var n: Int = 0
        var g: Bool = true
        private func f() -> Bool { n += 1; return true }
        func step() { if n == 0 { let q = g || f(); if q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "Lazy2",
        """
        var n: Int = 0
        private func f() -> Bool { n += 1; return true }
        func step() { if n == 0 { let r = false && f(); let q = true || f(); if r || q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "TernCall",
        """
        var n: Int = 0
        var g: Bool = true
        private func f() -> Int { n += 1; return 5 }
        func step() { if n == 0 { let q = g ? 3 : f(); n += q } }
        /// @always
        func ok() -> Bool { return n != 3 }
        """,
        .invariantViolation
      ),
      (
        "NilCall",
        """
        var n: Int = 0
        var g: Int? = 3
        private func f() -> Int { n += 1; return 5 }
        func step() { if n == 0 { let q = g ?? f(); n += q } }
        /// @always
        func ok() -> Bool { return n != 3 }
        """,
        .invariantViolation
      ),
      (
        "ShortPure",
        """
        var n: Int = 0
        private func f() -> Bool { return true }
        func step() { if n == 0 { let q = true || f(); if q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 10 }
        """,
        .invariantViolation
      ),
      (
        "ChainedShortCircuit",
        """
        var n: Int = 0
        var g: Bool = true
        private func lhs() -> Bool { n += 2; return g }
        private func rhs() -> Bool { n += 100; return true }
        func step() { if n == 0 { let q = lhs() || rhs(); if q { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 12 }
        """,
        .invariantViolation
      ),
      (
        "TernBothMutate",
        """
        var n: Int = 0
        var g: Bool = false
        private func a() -> Int { n += 1; return 2 }
        private func b() -> Int { n += 10; return 4 }
        func step() { if n == 0 { let q = g ? a() : b(); n += q } }
        /// @always
        func ok() -> Bool { return n != 14 }
        """,
        .invariantViolation
      ),
      (
        "MutatingGuard",
        """
        var n: Int = 0
        private func bump() -> Bool { n += 1; return false }
        func step() {
          guard bump() else { return }
          n += 10
        }
        /// @always
        func ok() -> Bool { return n == 0 }
        """,
        .invariantViolation
      ),
      (
        "MutatingWhile",
        """
        var n: Int = 0
        private func check() -> Bool { n += 1; return n < 2 }
        func step() { if n == 0 { while check() { n += 10 } } }
        /// @always
        func ok() -> Bool { return n != 12 }
        """,
        .invariantViolation
      ),
      (
        "MutatingRepeatWhile",
        """
        var n: Int = 0
        private func check() -> Bool { n += 1; return n < 2 }
        func step() { if n == 0 { repeat { n += 10 } while check() } }
        /// @always
        func ok() -> Bool { return n != 11 }
        """,
        .invariantViolation
      ),
      (
        "ShortPopLast",
        """
        var xs: [Int] = [1]
        var n: Int = 0
        func step() { if n == 0 { let q = true || xs.popLast() != nil; if q { n = xs.count } } }
        /// @always
        func ok() -> Bool { return n != 1 }
        """,
        .invariantViolation
      ),
    ]
    for (name, source, expected) in cases {
      let result = try checkSwift(source, name: name)
      XCTAssertEqual(result.status, expected, name)
    }
  }

  func testClassAliasingAndReferenceIdentity() throws {
    let cases: [(String, String)] = [
      (
        "ClsPrint",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        var b = Box()
        func step() { b = a; b.v = 5 }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "ClsOne",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        var b = Box()
        func link() { b = a }
        func write() { b.v = 5 }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "ClsLocal",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        func step() { let c = a; c.v = 5 }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "ClsIf",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        var b = Box()
        func step(k: Int) { let t = k > 0 ? a : b; t.v = 5 }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "ClsMethod",
        """
        final class Box {
          var v: Int = 0
          func inc() { v += 1 }
        }
        var a = Box()
        var b = Box()
        func step() { if b.v < 2 { b = a; b.inc() } }
        /// @always
        func ok() -> Bool { return a.v == 0 }
        """
      ),
      (
        "IdentEq",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        var b = Box()
        func step() { a.v = 0 }
        /// @always
        func ok() -> Bool { return a === b }
        """
      ),
      (
        "LocalMethodAlias",
        """
        final class Box {
          var v: Int = 0
          func inc() { v += 1 }
        }
        var a = Box()
        func step() { if a.v == 0 { let c = a; c.inc() } }
        /// @always
        func ok() -> Bool { return a.v == 0 }
        """
      ),
      (
        "MethodParamShadowsGlobal",
        """
        final class Box {
          var v: Int = 0
          func add(_ b: Int) { v += b }
        }
        var a = Box()
        var b = Box()
        func step() { if a.v == 0 { b = a; b.add(2) } }
        /// @always
        func ok() -> Bool { return a.v != 2 }
        """
      ),
      (
        "ValueReturningClassMethodOnAlias",
        """
        final class Box {
          var v: Int = 0
          func incAndGet() -> Int { v += 1; return v }
        }
        var a = Box()
        var b = Box()
        var r: Int = 0
        func step() { if r == 0 { b = a; r = b.incAndGet() } }
        /// @always
        func ok() -> Bool { return a.v != 1 }
        """
      ),
      (
        "HelperTakesClassParameter",
        """
        final class Box { var v: Int = 0 }
        var a = Box()
        private func bump(_ x: Box) { x.v = 5 }
        func step() { bump(a) }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "MethodEscapesSelf",
        """
        final class Box {
          var v: Int = 0
          func alias() { b = self }
        }
        var a = Box()
        var b = Box()
        func step() { a.alias(); b.v = 5 }
        /// @always
        func ok() -> Bool { return a.v != 5 }
        """
      ),
      (
        "OptionalClassIdentityNil",
        """
        final class Box { var v: Int = 0 }
        var a: Box? = nil
        var b = Box()
        func step() { a = b }
        /// @always
        func ok() -> Bool { return a === nil }
        """
      ),
    ]
    for (name, source) in cases {
      let result = try checkSwift(source, name: name)
      XCTAssertEqual(result.status, .invariantViolation, name)
    }

    let clsIdent = """
      final class Box { var v: Int = 0 }
      var a = Box()
      var b = Box()
      /// @always
      func ok() -> Bool { return a !== b }
      func step() { b = a }
      """
    let identResult = try checkSwift(clsIdent, name: "ClsIdent")
    XCTAssertEqual(identResult.status, .invariantViolation)
    XCTAssertGreaterThan(identResult.violation?.trace.count ?? 0, 1)
  }

  func testFixedWidthAndUnsignedIntegersAndWrappingOpsRefused() throws {
    let refused: [(String, String)] = [
      (
        "U8c",
        """
        var n: UInt8 = 0
        var m: UInt8 = 200
        func step() { n = m &+ 100 }
        /// @always
        func ok() -> Bool { return n != 44 }
        """
      ),
      (
        "U8neg",
        """
        var n: UInt8 = 1
        var hit: Bool = false
        func step() { if !hit { n = n &- 2; hit = true } }
        /// @always
        func ok() -> Bool { return n < 10 }
        """
      ),
      (
        "U8not",
        """
        var n: UInt8 = 1
        var done: Bool = false
        func step() { if !done { n = ~n; done = true } }
        /// @always
        func ok() -> Bool { return n != 254 }
        """
      ),
      (
        "U8shift",
        """
        var n: UInt8 = 200
        var done: Bool = false
        func step() { if !done { n = n << 1; done = true } }
        /// @always
        func ok() -> Bool { return n != 144 }
        """
      ),
      (
        "I8",
        """
        var n: Int8 = 127
        var hit: Bool = false
        func step() { if !hit { n = n + 1; hit = true } }
        /// @always
        func ok() -> Bool { return n > 0 }
        """
      ),
      (
        "UIntState",
        """
        var a: UInt = 1
        func step() { a -= 2 }
        /// @always
        func ok() -> Bool { return true }
        """
      ),
      (
        "UIntLocal",
        """
        var a: UInt = 1
        func step() { let k = a - 2; if k > 0 { a = 0 } }
        /// @always
        func ok() -> Bool { return true }
        """
      ),
      (
        "UIntParam",
        """
        var a: UInt = 1
        private func f(_ x: UInt) -> Bool { return x < 5 }
        func step() { if f(a - 2) { a = 0 } }
        /// @always
        func ok() -> Bool { return true }
        """
      ),
      (
        "UIntSub",
        """
        var a: UInt = 1
        var b: UInt = 2
        var d: Bool = false
        func step() { d = (a - b) < 5 }
        /// @always
        func ok() -> Bool { return true }
        """
      ),
      (
        "IntWrapAdd",
        """
        var n: Int = 0
        func step() { n = n &+ 1 }
        /// @always
        func ok() -> Bool { return n < 2 }
        """
      ),
      (
        "IntWrapSub",
        """
        var n: Int = 0
        func step() { n = n &- 1 }
        /// @always
        func ok() -> Bool { return n > -2 }
        """
      ),
      (
        "IntWrapMul",
        """
        var n: Int = 2
        func step() { n = n &* 2 }
        /// @always
        func ok() -> Bool { return n < 8 }
        """
      ),
    ]
    for (name, source) in refused {
      XCTAssertThrowsError(try SwiftSourceCompiler.compile(source: source, moduleName: name), name)
    }

    let shr = """
      var n: Int = -5
      func step() { n = -5 >> 1 }
      /// @always
      func ok() -> Bool { return n != -3 }
      """
    XCTAssertEqual(try checkSwift(shr, name: "U8shr").status, .invariantViolation)
  }

  func testForInLoopSnapshotsCollectionAndStrideBounds() throws {
    let cases: [(String, String)] = [
      (
        "ForLive",
        """
        var xs: [Int] = [1, 2]
        var n: Int = 0
        func step() { if n == 0 { for x in xs { if xs.count < 3 { xs.append(x) }; n += 1 } } }
        /// @always
        func ok() -> Bool { return n != 2 }
        """
      ),
      (
        "ForMut",
        """
        var xs: [Int] = [1, 2]
        var n: Int = 0
        func step() { if n == 0 { for x in xs { xs.append(x); n += 1 } } }
        /// @always
        func ok() -> Bool { return !(n == 2 && xs.count == 4) }
        """
      ),
      (
        "ForReversedMut",
        """
        var xs: [Int] = [1, 2]
        var n: Int = 0
        func step() { if n == 0 { for x in xs.reversed() { xs.append(x); n += x } } }
        /// @always
        func ok() -> Bool { return !(n == 3 && xs.count == 4) }
        """
      ),
      (
        "ForIndicesMut",
        """
        var xs: [Int] = [10, 20]
        var n: Int = 0
        func step() { if n == 0 { for i in xs.indices { xs.append(i); n += 1 } } }
        /// @always
        func ok() -> Bool { return !(n == 2 && xs.count == 4) }
        """
      ),
      (
        "ForEnumeratedMut",
        """
        var xs: [Int] = [1, 2]
        var n: Int = 0
        func step() { if n == 0 { for (i, x) in xs.enumerated() { xs.append(x); n += i + x } } }
        /// @always
        func ok() -> Bool { return !(n == 4 && xs.count == 4) }
        """
      ),
      (
        "ForZipMut",
        """
        var xs: [Int] = [1, 2]
        var ys: [Int] = [10, 20, 30]
        var n: Int = 0
        func step() { if n == 0 { for (a, b) in zip(xs, ys) { xs.append(b); n += a + b } } }
        /// @always
        func ok() -> Bool { return !(n == 33 && xs.count == 4) }
        """
      ),
      (
        "ForStrideMut",
        """
        var n: Int = 2
        var total: Int = 0
        func step() { if total == 0 { for i in stride(from: 0, to: n, by: 1) { n += 1; total += i + 1 } } }
        /// @always
        func ok() -> Bool { return !(total == 3 && n == 4) }
        """
      ),
    ]
    for (name, source) in cases {
      let result = try checkSwift(source, name: name)
      XCTAssertEqual(result.status, .invariantViolation, name)
    }
  }

  func testSliceIndicesAndJoinedCharactersAreRefused() throws {
    let cases = [
      ("let s = xs[1..<3]; n = s[1]", "keeps the indices of its array"),
      ("n = xs.dropFirst()[1]", "keeps the indices of its array"),
      ("let s = xs.suffix(2); let t = s; n = t[2]", "keeps the indices of its array"),
      ("let s = \"👨‍👩‍👧a\"; n = s.count", "several UTF-16 units"),
      ("let s = \"\\r\\n\"; n = s.count", "several UTF-16 units"),
    ]
    for (body, reason) in cases {
      let source = """
        var xs: [Int] = [1, 2, 3, 4]
        var n: Int = 0
        func step() { \(body) }
        /// @always
        func ok() -> Bool { return n != 2 }
        """
      XCTAssertThrowsError(
        try SwiftSourceCompiler.compile(source: source, moduleName: "Refused"), body
      ) {
        XCTAssertTrue("\($0)".contains(reason), "\($0)")
      }
    }
  }

  func testOverloadedMethodsAreRefused() throws {
    let source = """
      struct Box {
        var value: Int
        func sum(first: Int) -> Int { return value + first }
        func sum(second: Bool) -> Int { return value }
      }
      var n: Int = 0
      func step() { n = 1 }
      """
    XCTAssertThrowsError(try SwiftSourceCompiler.compile(source: source, moduleName: "Overload")) {
      XCTAssertTrue("\($0)".contains("duplicate function 'Box.sum'"), "\($0)")
    }
  }
}
