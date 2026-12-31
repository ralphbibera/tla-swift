import Foundation

private func isAsyncType(_ type: String) -> Bool {
  var text = type[...]
  while text.hasPrefix("@") {
    if text.hasPrefix("@async ") { return true }
    let end = text.hasPrefix("@convention(") ? text.range(of: ") ") : text.range(of: " ")
    guard let end else { return false }
    text = text[end.upperBound...]
  }
  return false
}

/// `Task.init` and `Task.detached`.
func isSilTaskInit(_ symbol: String) -> Bool {
  symbol.hasPrefix("@$sScT") && symbol.contains("operation")
    && (symbol.contains("cfC") || symbol.contains("8detached"))
    && !symbol.contains("executorPreference")
}

let silMainActorSymbol = "@$sScM6sharedScMvgZ"
let silYieldSymbol = "@$sScTss5NeverORszABRs_rlE5yieldyyYaFZ"

/// `Task.sleep` in all its forms, and the default arguments of these.
func isSilSleep(_ symbol: String) -> Bool {
  symbol.hasPrefix("@$sScTss5NeverORszABRs_rlE5sleep")
}

private func isTaskValue(_ symbol: Substring) -> Bool {
  ["@$sScTss5NeverORs_rlE5valuexvg", "@$sScT5valuexvg", "@$sScT6_valuexvg"].contains {
    symbol.hasPrefix($0)
  }
}

private func isMainActorRun(_ symbol: Substring) -> Bool {
  symbol.hasPrefix("@$sScM3run10resultType4body") && !symbol.contains("FZfA_")
}

/// The parts of Swift's concurrency library that the scheduler does itself.
func isSilConcurrency(_ symbol: String) -> Bool {
  isSilTaskInit(symbol) || isSilSleep(symbol) || isTaskValue(symbol[...])
    || isMainActorRun(symbol[...]) || symbol == silMainActorSymbol
}

func checkSilConcurrency(_ functions: [SilFunction]) throws {
  // Without await, a call runs from start to end, and then a lock changes nothing.
  let isConcurrent = functions.contains { $0.isAsync || $0.startsChildren }
  let tasks = [
    "ThrowingTaskGroup", "DiscardingTaskGroup", "TaskGroup", "CheckedContinuation",
    "UnsafeContinuation", "CheckedThrowingContinuation", "UnsafeThrowingContinuation",
    "AsyncStream", "AsyncThrowingStream",
  ]
  let locks = [
    "NSRecursiveLock", "NSLock", "NSCondition", "os_unfair_lock", "OSAllocatedUnfairLock",
    "pthread_mutex", "Mutex",
  ]
  let unsupported = tasks + (isConcurrent ? locks : [])
  for function in functions where !function.isLibrary {
    for instruction in function.blocks.flatMap(\.instructions)
    where ["function_ref", "class_method", "objc_method", "builtin", "witness_method"].contains(
      instruction.name)
    {
      let text = instruction.text
      if let feature = unsupported.first(where: text.contains) {
        throw SilError(description: "\(function.name): \(feature) is not translated yet")
      }
    }
  }
}

/// The actor whose code a function is part of.
enum SilIsolation: Equatable {
  /// Any thread can run it.
  case none
  /// The actor that the function takes as its isolated parameter.
  case parameter
  case global(String)
}

extension SilModule {
  /// Whether other calls can run before everything that a call does is done.
  func canOverlap(_ function: SilFunction) -> Bool {
    findReachable([function.symbol], in: self).contains {
      $0.isAsync || $0.startsChildren || $0.usesDispatchQueue
    }
  }

  /// The async functions that use variables from any thread, by themselves or through a call.
  func parallelFunctions(_ functions: [SilFunction]) -> [String] {
    let names = functions.filter { root in
      guard root.isAsync, root.isolation == .none, !root.isLibrary else { return false }
      var seen: Set<String> = []
      var pending = [root]
      while let function = pending.popLast() {
        guard seen.insert(function.symbol).inserted else { continue }
        let instructions = function.blocks.flatMap(\.instructions)
        // A weak reference that a closure captured is never set again.
        let weak = Set(
          instructions.filter { $0.name == "project_box" && function.isWeakBox($0.operands[0]) }
            .flatMap(\.results))
        let usesVariables = instructions.contains {
          $0.name == "begin_access" && $0.text.contains("[dynamic]")
            && weak.isDisjoint(with: $0.operands)
        }
        if usesVariables { return true }
        pending += references(function).compactMap { self.functions[$0] }.filter {
          !$0.isAsync && $0.isolation == .none
        }
      }
      return false
    }.map(\.name)
    return Set(names).sorted()
  }
}

extension SilFunction {
  var isAsync: Bool { isAsyncType(type) }

  var isolation: SilIsolation {
    // With `nonisolated(nonsending)` the caller's actor is passed on. A fake can stand for code that
    // waits, so other calls are let in there as for any function without an actor.
    if type.contains("@sil_implicit_leading_param ") { return .none }
    if type.contains("@sil_isolated ") { return .parameter }
    if let actor = silBetween(isolationNote + "\n", "global_actor. type: ", "\n") {
      return .global(actor)
    }
    return .none
  }

  func isWeakBox(_ id: Int) -> Bool {
    let isWeakParameter = blocks.first?.parameters.contains {
      $0.id == id && $0.type.contains("@sil_weak ")
    }
    return isWeakParameter == true
      || blocks.flatMap(\.instructions).contains {
        $0.name == "alloc_box" && $0.results == [id] && $0.text.contains("@sil_weak ")
      }
  }

  fileprivate var usesDispatchQueue: Bool {
    // Dispatch is an Objective-C class on Apple's systems and a Swift class elsewhere.
    let owners = ["@$sSo17OS_dispatch_queueC8DispatchE", "@$s8Dispatch0A5QueueC"]
    return blocks.flatMap(\.instructions).contains { instruction in
      instruction.name == "function_ref"
        && owners.contains { owner in
          ["5async", "10asyncAfter"].contains { instruction.text.hasPrefix(owner + $0) }
        }
    }
  }

  /// Where the function goes on after an await, for an actor that only a hop names.
  var executor: SilExecutor? {
    if isThunk { return nil }
    switch isolation {
    case .none: return .anywhere
    case .global("MainActor"): return .main
    case .global, .parameter: return nil
    }
  }

  /// The parameter that the function is isolated to.
  var isolatedParameter: (index: Int, isOptional: Bool)? {
    let types = SilTranslator.parameterTypes(type)
    guard let index = types.firstIndex(where: { $0.contains("@sil_isolated ") }),
      let count = blocks.first?.parameters.count
    else { return nil }
    return (index + count - types.count, types[index].contains("Optional<"))
  }

  /// The actors that the values given to `hop_to_executor` stand for.
  private func findExecutors() -> [Int: SilExecutor] {
    var getters: Set<Int> = []
    var found: [Int: SilExecutor] = [:]
    for (id, type) in blocks.first?.parameters ?? [] where type.hasPrefix("Optional<") {
      found[id] = .optional(id)
    }
    for instruction in blocks.flatMap(\.instructions) {
      guard let id = instruction.results.first else { continue }
      let source = instruction.operands.first
      switch instruction.name {
      case "function_ref":
        if instruction.text.hasPrefix(silMainActorSymbol + " ") { getters.insert(id) }
      case "apply":
        if source.map(getters.contains) == true { found[id] = .main }
      case "enum" where instruction.text.contains("#Optional.none"): found[id] = .anywhere
      case "enum", "init_existential_ref":
        if let source { found[id] = found[source] ?? .value(source) }
      default: break
      }
    }
    return found
  }

  /// Ends a block at each place where the function can stop, and starts another one after it.
  func splitSuspensions(isRule: Bool) throws -> [SilBlock] {
    guard isAsync else { return blocks }
    let executors = findExecutors()
    let mainRuns = Set(
      blocks.flatMap(\.instructions).filter {
        $0.name == "function_ref" && isMainActorRun($0.text.prefix { $0 != " " })
      }.flatMap(\.results))
    var arrivals: [String: Int] = [:]
    var answers: Set<String> = []
    for block in blocks {
      let next = targets(block, in: blocks)
      for label in next { arrivals[label, default: 0] += 1 }
      if let last = block.instructions.last, last.name == "try_apply", isAsyncCall(last),
        last.operands.first.map(mainRuns.contains) != true
      {
        answers.formUnion(next)
      }
    }
    var parts: [SilBlock] = []
    var waits: Set<Int> = []
    var finishes: Set<Int> = []
    var taskValues: Set<Int> = []
    var resumptions = 0
    for (index, block) in blocks.enumerated() {
      var part = SilBlock(label: block.label, parameters: block.parameters)
      /// The actor that the part starts on, if it is known here.
      var start: SilExecutor?
      if index == 0 {
        start = executor ?? isolatedParameter.map { .value(block.parameters[$0.index].id) }
      } else if answers.contains(block.label), arrivals[block.label] == 1 {
        start = executor
      }
      func end(
        _ name: String, _ text: String, on next: SilExecutor?, reply: [Int] = []
      ) {
        resumptions += 1
        let label = "resume\(resumptions)"
        part.instructions.append(
          SilInstruction(
            results: [], name: name, text: "\(text), resume \(label)", isTupleResult: false))
        parts.append(part)
        part = SilBlock(label: label, parameters: reply.map { ($0, "") })
        start = next
      }
      for instruction in block.instructions {
        if instruction.name == "function_ref", let id = instruction.results.first {
          if instruction.text.hasPrefix("@swift_asyncLet_get") { waits.insert(id) }
          if instruction.text.hasPrefix("@swift_asyncLet_finish ") { finishes.insert(id) }
          if isTaskValue(instruction.text.prefix { $0 != " " }) { taskValues.insert(id) }
        }
        let callee =
          ["apply", "try_apply"].contains(instruction.name) ? instruction.operands.first : nil
        let isTaskRead = callee.map(taskValues.contains) == true
        let isRead = isTaskRead || callee.map(waits.contains) == true
        let isFinishCall = callee.map(finishes.contains) == true
        let isFinish =
          isFinishCall
          || instruction.name == "builtin" && instruction.text.hasPrefix("\"finishAsyncLet\"")
        if isRead || isFinish {
          let ids = instruction.operands.dropFirst(isRead || isFinishCall ? 1 : 0)
          // A copy of `Task.value` for one type returns the value itself, without a buffer.
          guard startsChildren, ids.count == 2 || isTaskRead && ids.count == 1,
            let first = ids.first, let last = ids.last
          else {
            throw SilError(
              description: "\(name): waiting on a task from another function is not translated yet")
          }
          let handle = isTaskRead ? last : first
          let buffer = ids.count == 1 ? "" : ", %\(isTaskRead ? first : last)"
          end("join", "%\(handle)", on: start)
          let labels = instruction.text.components(separatedBy: ", normal ").dropFirst().last
          part.instructions.append(
            SilInstruction(
              results: instruction.results,
              name: isFinish ? "joined" : labels == nil ? "child_result" : "child_branch",
              text: isFinish
                ? "%\(handle)"
                : "%\(handle)\(buffer)" + (labels.map { ", normal \($0)" } ?? ""),
              isTupleResult: false))
          continue
        }
        if callee.map(mainRuns.contains) == true, !isRule {
          let ids = instruction.operands
          // A copy for one type returns the value itself, without taking a place for it.
          guard ids.count == 2 || ids.count == 3, instruction.name == "try_apply",
            let outcomes = instruction.text.range(of: ", normal ", options: .backwards)
          else {
            throw SilError(description: "\(name): this use of MainActor.run is not translated yet")
          }
          // It hops to the main actor and calls the closure there.
          end("hop", SilExecutor.main.operand, on: .main)
          part.instructions.append(
            SilInstruction(
              results: [], name: "main_run",
              text: ids.dropFirst().reversed().map { "%\($0)" }.joined(separator: ", ")
                + instruction.text[outcomes.lowerBound...],
              isTupleResult: false))
          continue
        }
        if instruction.name == "hop_to_executor" {
          guard !isRule, let id = instruction.operands.first else { continue }
          let next = executors[id] ?? .value(id)
          let isUntouched = !part.instructions.contains {
            ["apply", "try_apply", "begin_apply", "store", "load", "copy_addr", "builtin"]
              .contains($0.name)
          }
          if next == start, next != .anywhere || isUntouched { continue }
          end("hop", next.operand, on: next)
          continue
        }
        guard isAsyncCall(instruction) else {
          part.instructions.append(instruction)
          continue
        }
        if isRule {
          throw SilError(
            description: "\(name): awaiting an async function in a rule is not translated yet")
        }
        if instruction.name == "try_apply" {
          part.instructions.append(
            SilInstruction(
              results: [], name: "try_await", text: instruction.text, isTupleResult: false))
          continue
        }
        end("await", instruction.text, on: executor, reply: instruction.results)
      }
      parts.append(part)
    }
    return parts
  }

  private func isAsyncCall(_ instruction: SilInstruction) -> Bool {
    guard ["apply", "try_apply"].contains(instruction.name),
      let type = instruction.text.components(separatedBy: " : $").last
    else { return false }
    return isAsyncType(type)
  }
}

/// What code runs on. Two pieces of code on the same actor never run at the same time.
enum SilExecutor: Equatable {
  case anywhere, main
  /// The actor that a value refers to.
  case value(Int)
  case optional(Int)

  /// How a `hop` instruction names it.
  var operand: String {
    switch self {
    case .anywhere: return "none"
    case .main: return "main"
    case .value(let id): return "%\(id)"
    case .optional(let id): return "optional %\(id)"
    }
  }
}

/// Where a task goes on, in TLA+. An actor goes by the number of its object in the heap.
enum SilPlace {
  static let anywhere = "0"
  static let main = "(-1)"
  /// The actor on which the code before it ran.
  static let same = "(-2)"
  /// Any actor, because the code there uses nothing that other code can see. Running it at once
  /// hides no order of events.
  static let apart = "(-3)"
}

/// The child tasks. `held` has those that a function can still wait for, by number. `loose` has the
/// others, with how many of each there are, because nothing can tell two equal ones apart. The names
/// of the places where a loose task goes on come first in it, so that two tasks with values of
/// different types are never compared.
let silTaskModule = #"""
  SilNoChildren == [held |-> <<>>, loose |-> <<>>]
  SilFreeId(silKids) == CHOOSE silId \in 1..(Cardinality(DOMAIN silKids.held) + 1) :
    silId \notin DOMAIN silKids.held /\ \A silOther \in 1..(silId - 1) : silOther \in DOMAIN silKids.held
  SilSpawn(silKids, silFrame) ==
    LET new == SilFreeId(silKids) IN
    [silKids EXCEPT !.held = TLCEval([silId \in DOMAIN silKids.held \cup {new} |->
      IF silId = new THEN [stack |-> <<silFrame>>, reply |-> 0, didReturn |-> TRUE] ELSE silKids.held[silId]])]
  SilLoose(silStack, silReply) == <<TLCEval([silI \in 1..Len(silStack) |-> silStack[silI].pc]), silStack, silReply>>
  SilLooseAdd(silBag, silTask) ==
    TLCEval([silItem \in DOMAIN silBag \cup {silTask} |->
      (IF silItem \in DOMAIN silBag THEN silBag[silItem] ELSE 0) + (IF silItem = silTask THEN 1 ELSE 0)])
  SilLooseTake(silBag, silTask) ==
    IF silBag[silTask] > 1 THEN [silBag EXCEPT ![silTask] = @ - 1]
    ELSE TLCEval([silItem \in DOMAIN silBag \ {silTask} |-> silBag[silItem]])
  SilRelease(silKids, silId) ==
    LET task == silKids.held[silId] IN
    [held |-> TLCEval([silOther \in DOMAIN silKids.held \ {silId} |-> silKids.held[silOther]]),
     loose |-> IF task.stack = <<>> THEN silKids.loose
               ELSE SilLooseAdd(silKids.loose, SilLoose(task.stack, task.reply))]
  """#

struct SilAsync {
  private var continuations: [(pc: String, call: String)] = []
  private var callees: [String: Set<String>] = [:]
  var childResults: [String: String] = [:]
  var hasChildren: Bool { !childResults.isEmpty }
  var hasSuspensions: Bool { !continuations.isEmpty }

  mutating func recordCall(from caller: String, to target: String) throws {
    var seen: Set<String> = []
    var pending = [target]
    while let next = pending.popLast() {
      guard seen.insert(next).inserted else { continue }
      guard next != caller else {
        throw SilError(description: "recursive async calls are not translated yet")
      }
      pending += callees[next] ?? []
    }
    callees[caller, default: []].insert(target)
  }

  /// A place where a task can go on, as fields of a record.
  mutating func point(
    _ pc: String, live: [String], parameters: [String], takesReply: Bool = false
  ) -> String {
    if !continuations.contains(where: { $0.pc == pc }) {
      var index = 0
      var passed = takesReply ? ["silReply"] : []
      for parameter in parameters {
        switch parameter {
        case "kids": passed.append("silKids")
        case "g": passed.append("silG")
        case "h": passed.append("silH")
        default:
          index += 1
          passed.append("silFrame.live[\(index)]")
        }
      }
      let call = passed.isEmpty ? pc : "\(pc)(\(passed.joined(separator: ", ")))"
      continuations.append((pc, call))
    }
    return "pc |-> \"\(pc)\", live |-> <<\(live.joined(separator: ", "))>>"
  }

  var definitions: String {
    let dispatch = continuations.map {
      "IF silFrame.pc = \"\($0.pc)\" THEN \($0.call) ELSE"
    }.joined(separator: "\n  ")
    return """
      SilResume(silFrame, silReply, silKids, silG, silH) ==
        \(dispatch)
        Assert(FALSE, "tla-swift can't model an unknown suspension point")

      SilIdle == [stack |-> <<>>, reply |-> 0]

      RECURSIVE SilThen(_, _, _, _, _, _)
      SilRun(silStack, silReply, silOn, silKids, silG, silH) ==
        SilThen(SilResume(Head(silStack), silReply, silKids, silG, silH), Tail(silStack), silOn, silKids, silG, silH)

      SilThen(silDone, silRest, silOn, silKids, silG, silH) ==
        LET kids == IF "kids" \\in DOMAIN silDone THEN silDone.kids ELSE silKids
            g == IF "g" \\in DOMAIN silDone THEN silDone.g ELSE silG
            h == IF "h" \\in DOMAIN silDone THEN silDone.h ELSE silH
            stop(k, stack, reply) == [k |-> k, stack |-> stack, reply |-> reply, kids |-> kids, g |-> g, h |-> h]
            enter(stack, reply) ==
              LET on == Head(stack).on
                  next == IF on = \(SilPlace.same) \\/ (on = \(SilPlace.apart) /\\ silOn = \(SilPlace.apart)) THEN silOn
                          ELSE IF on = \(SilPlace.apart) THEN \(SilPlace.anywhere) ELSE on
              IN
              IF on \\in {\(SilPlace.same), \(SilPlace.apart)} \\/ silOn = \(SilPlace.apart) \\/ (on = silOn /\\ on # \(SilPlace.anywhere))
              THEN SilRun(stack, reply, next, kids, g, h)
              ELSE stop("await", stack, reply)
        IN
        IF silDone.k = "go" THEN enter(silDone.r \\o silRest, 0)
        ELSE IF silDone.k = "await" THEN
          stop("await", [silDone.r EXCEPT ![1].on = IF @ = \(SilPlace.same) THEN silOn ELSE @] \\o silRest, 0)
        ELSE IF silDone.k \\notin {"ret", "throw"} THEN stop(SilTrap("a call that is not allowed").k, <<>>, 0)
        ELSE IF silRest = <<>> THEN stop(silDone.k, <<>>, silDone.r)
        ELSE IF silDone.k = "ret" THEN enter(silRest, silDone.r)
        ELSE LET top == Head(silRest) IN
          enter(<<[pc |-> top.err.pc, live |-> top.err.live, on |-> top.on]>> \\o Tail(silRest), silDone.r)

      SilTask(silNext) == [stack |-> silNext.stack, reply |-> IF silNext.stack = <<>> THEN 0 ELSE silNext.reply]
      """
        + (hasChildren
          ? """


          SilReady(silStack, silKids) ==
            LET first == Head(silStack) IN
            IF "wait" \\in DOMAIN first THEN silKids.held[first.wait].stack = <<>> ELSE TRUE

          SilRunHeld(silId, silKids, silG, silH) ==
            LET task == silKids.held[silId]
                next == SilRun(task.stack, task.reply, Head(task.stack).on, silKids, silG, silH)
            IN [next EXCEPT !.kids.held[silId] =
                 [stack |-> next.stack, reply |-> next.reply, didReturn |-> next.k # "throw"]]

          SilRunLoose(silTask, silKids, silG, silH) ==
            LET others == [silKids EXCEPT !.loose = SilLooseTake(@, silTask)]
                next == SilRun(silTask[2], silTask[3], Head(silTask[2]).on, others, silG, silH)
            IN IF next.stack = <<>> THEN next
               ELSE [next EXCEPT !.kids.loose = SilLooseAdd(@, SilLoose(next.stack, next.reply))]
          """
          : """


          SilReady(silStack, silKids) == TRUE
          """)
  }
}

struct SilSchedule {
  let hasChildren: Bool
  /// The most calls of each async function at the same time.
  let slots: Int
  /// The most calls in all.
  let starts: Int
  var definitions: [String] = []
  var steps: [String] = []
  var labels: [String: String] = [:]
  /// The async functions, each with slots of its own.
  private(set) var names: [String] = []

  var initialTasks: String {
    let idle = Array(repeating: "SilIdle", count: slots).joined(separator: ", ")
    return names.isEmpty
      ? "<<>>" : "[" + names.map { "\($0) |-> <<\(idle)>>" }.joined(separator: ", ") + "]"
  }

  private func join(_ updates: [String]) -> String { updates.joined(separator: "\n     /\\ ") }

  /// Adds the step in which any child task goes on.
  mutating func addChildren(updates: [String]) {
    let updates =
      updates + ["SilStarted' = SilStarted", "SilTasks' = SilTasks", "SilChildren' = next.kids"]
      + observe()
    definitions.append(
      """
      SilHeldChild(i) ==
        /\\ SilChildren.held[i].stack # <<>>
        /\\ SilReady(SilChildren.held[i].stack, SilChildren)
        /\\ LET next == SilRunHeld(i, SilChildren, \(memory)) IN
           /\\ next.k # "skip"
           /\\ \(join(updates))
      """)
    definitions.append(
      """
      SilLooseChild(task) ==
        /\\ SilReady(task[2], SilChildren)
        /\\ LET next == SilRunLoose(task, SilChildren, \(memory)) IN
           /\\ next.k # "skip"
           /\\ \(join(updates))
      """)
    definitions.append(
      """
      SilRunChild ==
        \\/ \\E i \\in DOMAIN SilChildren.held : SilHeldChild(i)
        \\/ \\E task \\in DOMAIN SilChildren.loose : SilLooseChild(task)
      """)
    steps.append("SilRunChild")
    for name in ["SilRunChild", "SilHeldChild", "SilLooseChild"] {
      labels[name] = "child task runs"
    }
  }

  let memory: String
  /// Whether `SilCalls` follows the orders that the calls could have run in.
  let isOrderChecked: Bool
  /// How each call starts when it runs alone.
  private(set) var alone: [String] = []

  private func observe(started: String = "{}", returned: String = "{}") -> [String] {
    guard isOrderChecked else { return [] }
    let parts = memory.components(separatedBy: ", ").map { $0 == "0" ? "0" : $0 + "'" }
    return [
      "SilCalls' = SilObserve(\(started), \(returned), SilTasks', \(hasChildren ? "SilChildren'" : "0"), \(parts.joined(separator: ", ")))"
    ]
  }

  private func identity(_ name: String, _ slot: Int, _ arguments: String) -> String {
    "<<\"\(name)\", \(slot), <<\(arguments.dropFirst().dropLast())>>>>"
  }

  private mutating func addAlone(_ name: String, _ call: String, _ executor: String) {
    guard isOrderChecked else { return }
    alone.append(
      "IF silCall[1] = \"\(name)\" THEN LET done == \(call) IN IF done.k = \"skip\" THEN {} ELSE SilEnds(SilThen(done, <<>>, \(executor), \(hasChildren ? "SilNoChildren" : "0"), silG, silH)) ELSE"
    )
  }
  private var children: String { hasChildren ? "SilChildren" : "0" }

  /// Adds a function that runs from start to end, whatever else is waiting.
  mutating func addCall(
    _ name: String, arguments: String, quantify: String, call: String, alone: String,
    updates: [String]
  ) {
    let invocation = call
    addAlone(name, alone, SilPlace.anywhere)
    var updates = updates + ["SilStarted' = SilStarted + 1", "SilTasks' = SilTasks"]
    if hasChildren {
      updates.append(
        "SilChildren' = IF \"kids\" \\in DOMAIN done THEN done.kids ELSE SilChildren")
    }
    let call = identity(name, 0, arguments)
    updates += observe(started: "{\(call)}", returned: "{<<\(call), <<done.k, done.r>>>>}")
    definitions.append(
      """
      \(name)\(arguments) ==
        /\\ SilStarted < \(starts)
        /\\ LET done == \(invocation) IN
           /\\ \(join(updates))
      """)
    steps.append(quantify + name + arguments)
  }

  /// Adds an async function. `executor` is what its first piece of code runs on.
  mutating func addTask(
    _ name: String, arguments: String, quantify: String, call: String, executor: String,
    alone: String, updates: [String]
  ) {
    names.append(name)
    addAlone(name, alone, executor)
    let updates = updates + (hasChildren ? ["SilChildren' = next.kids"] : [])
    for slot in 1...slots {
      let task = "SilTasks.\(name)[\(slot)]"
      let start = "\(name)_call\(slot)_starts"
      let earlier = (1..<slot).map { "SilTasks.\(name)[\($0)].stack # <<>> /\\ " }.joined()
      let change = "SilTasks' = [SilTasks EXCEPT !.\(name)[\(slot)] = SilTask(next)]"
      let identity = identity(name, slot, arguments)
      let begun = observe(started: "{\(identity)}", returned: "SilResult(\(identity), next)")
      let resumed = observe(returned: "SilResult(SilRunning(\"\(name)\", \(slot)), next)")
      definitions.append(
        """
        \(start)\(arguments) ==
          /\\ SilStarted < \(starts) /\\ \(earlier)\(task).stack = <<>>
          /\\ LET done == \(call)
                 next == SilThen(done, <<>>, \(executor), \(children), \(memory))
             IN
             /\\ done.k # "skip"
             /\\ next.k # "skip"
             /\\ \(join(updates + ["SilStarted' = SilStarted + 1", change] + begun))
        """)
      labels[start] = "\(name) (call \(slot)) starts"
      steps.append(quantify + start + arguments)
      let resume = "\(name)_call\(slot)_resumes"
      let ready = hasChildren ? " /\\ SilReady(\(task).stack, SilChildren)" : ""
      definitions.append(
        """
        \(resume) ==
          /\\ \(task).stack # <<>>\(ready)
          /\\ LET next == SilRun(\(task).stack, \(task).reply, Head(\(task).stack).on, \(children), \(memory)) IN
             /\\ next.k # "skip"
             /\\ \(join(updates + ["SilStarted' = SilStarted", change] + resumed))
        """)
      labels[resume] = "\(name) (call \(slot)) resumes"
      steps.append(resume)
    }
  }
}
