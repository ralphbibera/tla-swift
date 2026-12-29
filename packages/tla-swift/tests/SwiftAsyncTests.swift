import XCTest

@testable import TLA

final class SwiftAsyncTests: XCTestCase {
  func testConditionalAsyncLetWaitTracksAwaitedFlagAndEmitsCachedPath() throws {
    let source = """
      var count: Int = 0
      private func work() async -> Int {
        count += 1
        return count
      }
      func go(flag: Bool) async -> Int {
        async let a = work()
        var r: Int = 0
        if flag {
          r = await a
        }
        let s = await a
        return r + s
      }
      /// @always
      func ok() -> Bool { return count <= 2 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "CondAwait")
    let initialFrame = contract.initial["asyncFrame_go_0"]?.text ?? ""
    XCTAssertTrue(initialFrame.contains("awaited_a |-> FALSE"), initialFrame)

    let blockingWaits = contract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && !$0.name.hasSuffix("_cached")
    }
    let cachedWaits = contract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && $0.name.hasSuffix("_cached")
    }
    XCTAssertEqual(blockingWaits.count, 2, contract.actions.map(\.name).description)
    XCTAssertEqual(cachedWaits.count, 2, contract.actions.map(\.name).description)

    for wait in blockingWaits {
      let guardText = wait.condition.text
      XCTAssertTrue(guardText.contains("awaited_a"), guardText)
      XCTAssertTrue(guardText.contains("state = 2"), guardText)
      XCTAssertTrue(guardText.contains("parent ="), guardText)
      let updateText = wait.updates["asyncFrame_go_0"]?.text ?? ""
      XCTAssertTrue(updateText.contains("awaited_a"), updateText)
    }

    for cached in cachedWaits {
      let guardText = cached.condition.text
      XCTAssertTrue(guardText.contains("awaited_a"), guardText)
      XCTAssertFalse(guardText.contains("state = 2"), guardText)
      let updateText = cached.updates["asyncFrame_go_0"]?.text ?? ""
      XCTAssertTrue(updateText.contains("v_a"), updateText)
    }

    let translated = try contract.translate()
    XCTAssertTrue(translated.module.contains("awaited_a"), translated.module)
  }

  func testEarlyReturnDrainsUnawaitedAsyncLet() throws {
    let source = """
      var done: Int = 0
      private func work() async -> Int {
        done += 1
        return done
      }
      func go(stop: Bool) async -> Int {
        async let a = work()
        if stop {
          return 0
        }
        return await a
      }
      /// @always
      func ok() -> Bool { return done <= 2 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "EarlyReturnDrain")
    let startActions = contract.actions.filter { $0.name == "async_go_start_0" }
    XCTAssertEqual(startActions.count, 1, contract.actions.map(\.name).description)
    let startUpdate = startActions[0].updates["asyncFrame_go_0"]?.text ?? ""
    XCTAssertTrue(startUpdate.contains("pc"), startUpdate)

    let drainWaits = contract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && !$0.name.hasSuffix("_cached")
    }
    XCTAssertGreaterThanOrEqual(drainWaits.count, 2, contract.actions.map(\.name).description)
    let clearsChild = drainWaits.contains { action in
      guard let childUpdate = action.updates["asyncFrame_work_0"]?.text else { return false }
      return childUpdate.contains("state") && childUpdate.contains("parent")
    }
    XCTAssertTrue(clearsChild, drainWaits.map(\.name).description)

    let translated = try contract.translate()
    XCTAssertTrue(translated.module.contains("asyncFrame_work_0"), translated.module)
  }

  func testConditionalFallthroughAndGuardEarlyReturnDrainAsyncLet() throws {
    let fallthroughSource = """
      var done: Int = 0
      private func work() async -> Int {
        done += 1
        return done
      }
      func go(flag: Bool) async {
        async let a = work()
        if flag {
          let _ = await a
        }
      }
      /// @always
      func ok() -> Bool { return done <= 2 }
      """
    let fallthroughContract = try SwiftSourceCompiler.compile(
      source: fallthroughSource, moduleName: "FallthroughDrain")
    let fallthroughWaits = fallthroughContract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && !$0.name.hasSuffix("_cached")
    }
    XCTAssertEqual(
      fallthroughWaits.count, 2, fallthroughContract.actions.map(\.name).description)
    let fallthroughCached = fallthroughContract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && $0.name.hasSuffix("_cached")
    }
    XCTAssertEqual(
      fallthroughCached.count, 2, fallthroughContract.actions.map(\.name).description)

    let guardSource = """
      var done: Int = 0
      private func work() async -> Int {
        done += 1
        return done
      }
      func go(okFlag: Bool) async {
        async let a = work()
        guard okFlag else { return }
        let _ = await a
      }
      /// @always
      func ok() -> Bool { return done <= 2 }
      """
    let guardContract = try SwiftSourceCompiler.compile(
      source: guardSource, moduleName: "GuardDrain")
    let guardWaits = guardContract.actions.filter {
      $0.name.hasPrefix("async_go_0_letwait_") && !$0.name.hasSuffix("_cached")
    }
    XCTAssertGreaterThanOrEqual(
      guardWaits.count, 2, guardContract.actions.map(\.name).description)
  }

  func testAwaitedLetsSavedAndRestoredInLoops() throws {
    let whileSource = """
      var n: Int = 0
      private func work() async -> Int {
        n += 1
        return n
      }
      func go(runLoop: Bool) async -> Int {
        async let a = work()
        var keep: Bool = runLoop
        while keep {
          let _ = await a
          keep = false
        }
        return a
      }
      """
    let whileProgram = try SwiftAsyncNormalize.normalize(SwiftSourceParser.parse(whileSource))
    let whileGo = try XCTUnwrap(whileProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(whileGo.body, name: "a"), 2)

    let repeatSource = """
      var n: Int = 0
      private func work() async -> Int {
        n += 1
        return n
      }
      func go(stop: Bool) async -> Int {
        async let a = work()
        var keep: Bool = false
        repeat {
          if stop { break }
          let _ = await a
        } while keep
        return a
      }
      """
    let repeatProgram = try SwiftAsyncNormalize.normalize(SwiftSourceParser.parse(repeatSource))
    let repeatGo = try XCTUnwrap(repeatProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(repeatGo.body, name: "a"), 2)

    let forSource = """
      var n: Int = 0
      private func work() async -> Int {
        n += 1
        return n
      }
      func go(limit: Int) async -> Int {
        async let a = work()
        for i in 0..<limit {
          let _ = await a
        }
        return a
      }
      """
    let forProgram = try SwiftAsyncNormalize.normalize(SwiftSourceParser.parse(forSource))
    let forGo = try XCTUnwrap(forProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(forGo.body, name: "a"), 2)
  }

  func testAwaitedLetsIntersectedInSwitch() throws {
    let allCasesAwaitSource = """
      enum Choice { case zero, one }
      func work() async -> Int { return 1 }
      func go(x: Choice) async -> Int {
        async let a = work()
        switch x {
        case .zero:
          let _ = await a
        default:
          let _ = await a
        }
        return a
      }
      """
    let allCasesProgram = try SwiftAsyncNormalize.normalize(
      SwiftSourceParser.parse(allCasesAwaitSource))
    let allCasesGo = try XCTUnwrap(allCasesProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(allCasesGo.body, name: "a"), 2)

    let partialCasesSource = """
      enum Choice { case zero, one }
      func work() async -> Int { return 1 }
      func go(x: Choice) async -> Int {
        async let a = work()
        switch x {
        case .zero:
          let _ = await a
        default:
          let _ = 0
        }
        return a
      }
      """
    let partialProgram = try SwiftAsyncNormalize.normalize(
      SwiftSourceParser.parse(partialCasesSource))
    let partialGo = try XCTUnwrap(partialProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(partialGo.body, name: "a"), 2)

    let noDefaultSource = """
      enum Choice { case zero, one }
      func work() async -> Int { return 1 }
      func go(x: Choice) async -> Int {
        async let a = work()
        switch x {
        case .zero:
          let _ = await a
        case .one:
          let _ = await a
        }
        return a
      }
      """
    let noDefaultProgram = try SwiftAsyncNormalize.normalize(
      SwiftSourceParser.parse(noDefaultSource))
    let noDefaultGo = try XCTUnwrap(noDefaultProgram.functions.first(where: { $0.name == "go" }))
    XCTAssertEqual(countAsyncLetAwaitBinds(noDefaultGo.body, name: "a"), 3)
  }

  func testFunctionReferencesGlobalFollowsCalleesWithCycleGuard() throws {
    let source = """
      var x: Int = 0
      private func leaf() async {
        x += 1
      }
      private func middle() async {
        await leaf()
      }
      func trigger() async {
        Task { await middle() }
      }
      private func ping() async {
        await pong()
      }
      private func pong() async {
        await ping()
      }
      func pureCycle() async {
        Task { await ping() }
      }
      /// @always
      func ok() -> Bool { return x >= 0 }
      """
    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "CalleeGlobals")
    XCTAssertTrue(
      contract.actions.contains(where: { $0.name == "async_trigger_start_0" }),
      contract.actions.map(\.name).description)
    XCTAssertFalse(
      contract.actions.contains(where: { $0.name == "async_pureCycle_start_0" }),
      contract.actions.map(\.name).description)
  }

  func testTernaryLoweringPlacesAwaitsInsideBranchesAndAssignsLoweredValues() throws {
    let source = """
      var flag: Bool = false
      private func left() async -> Bool { return true }
      private func right() async -> Bool { return false }
      func pick() async -> Bool {
        let v = flag ? (await left()) : (await right())
        return v
      }
      /// @always
      func ok() -> Bool { return true }
      """
    let normalized = try SwiftAsyncNormalize.normalize(SwiftSourceParser.parse(source))
    let pick = try XCTUnwrap(normalized.functions.first(where: { $0.name == "pick" }))

    var foundTempBind = false
    var foundBranch = false
    for statement in pick.body {
      switch statement {
      case .bind(let name, let type, let value, _, _) where name.hasPrefix("__await"):
        foundTempBind = true
        XCTAssertEqual(type, .bool)
        if case .awaitExpression = value {
          XCTFail("ternary temp binding must not contain unlowered await: \(value)")
        }
      case .branch(_, let thenBody, let otherwiseBody, _, _):
        foundBranch = true
        XCTAssertEqual(countCallAwaits(thenBody, callee: "left"), 1)
        XCTAssertEqual(countCallAwaits(thenBody, callee: "right"), 0)
        XCTAssertEqual(countCallAwaits(otherwiseBody, callee: "left"), 0)
        XCTAssertEqual(countCallAwaits(otherwiseBody, callee: "right"), 1)
        guard case .assign(_, "=", let thenAssigned, _, _)? = thenBody.last,
          case .variable(let thenVar) = thenAssigned
        else {
          return XCTFail("then branch must assign lowered variable, got \(thenBody)")
        }
        XCTAssertTrue(thenVar.hasPrefix("__await"), thenVar)
        guard case .assign(_, "=", let elseAssigned, _, _)? = otherwiseBody.last,
          case .variable(let elseVar) = elseAssigned
        else {
          return XCTFail("else branch must assign lowered variable, got \(otherwiseBody)")
        }
        XCTAssertTrue(elseVar.hasPrefix("__await"), elseVar)
      default:
        break
      }
    }
    XCTAssertTrue(foundTempBind, "\(pick.body)")
    XCTAssertTrue(foundBranch, "\(pick.body)")

    let contract = try SwiftSourceCompiler.compile(source: source, moduleName: "TernaryAwait")
    XCTAssertTrue(
      contract.actions.contains(where: { $0.name.hasPrefix("async_pick_") }),
      contract.actions.map(\.name).description)
  }

  private func countAsyncLetAwaitBinds(_ statements: [SwiftSourceStatement], name: String) -> Int {
    var count = 0
    for statement in statements {
      switch statement {
      case .bind(_, _, .awaitExpression(.variable(let target)), _, _) where target == name:
        count += 1
      case .branch(_, let thenBody, let otherwiseBody, _, _),
        .optionalBranch(_, _, let thenBody, let otherwiseBody, _, _),
        .caseBranch(_, _, let thenBody, let otherwiseBody, _, _):
        count += countAsyncLetAwaitBinds(thenBody, name: name)
        count += countAsyncLetAwaitBinds(otherwiseBody, name: name)
      case .whileLoop(_, let body, _, _), .repeatWhile(_, let body, _, _),
        .forLoop(_, _, _, _, let body, _, _), .block(let body):
        count += countAsyncLetAwaitBinds(body, name: name)
      case .switchStatement(_, let cases, _, _):
        for item in cases { count += countAsyncLetAwaitBinds(item.body, name: name) }
      default:
        break
      }
    }
    return count
  }

  private func countCallAwaits(_ statements: [SwiftSourceStatement], callee: String) -> Int {
    var count = 0
    for statement in statements {
      switch statement {
      case .bind(_, _, .awaitExpression(.call(let name, _)), _, _) where name == callee:
        count += 1
      case .branch(_, let thenBody, let otherwiseBody, _, _):
        count += countCallAwaits(thenBody, callee: callee)
        count += countCallAwaits(otherwiseBody, callee: callee)
      default:
        break
      }
    }
    return count
  }
}
