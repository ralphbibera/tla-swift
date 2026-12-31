import Foundation

private func isAsyncType(_ type: String) -> Bool {
  type.split(separator: " ").prefix { $0.hasPrefix("@") }.contains("@async")
}

func isSilTaskInit(_ symbol: String) -> Bool {
  symbol.hasPrefix("@$sScT") && symbol.contains("operation") && symbol.contains("cfC")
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
        let usesVariables = function.blocks.flatMap(\.instructions).contains {
          $0.name == "begin_access" && $0.text.contains("[dynamic]")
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
    if type.contains("@sil_isolated ") { return .parameter }
    if let actor = silBetween(isolationNote + "\n", "global_actor. type: ", "\n") {
      return .global(actor)
    }
    return .none
  }

  fileprivate var usesDispatchQueue: Bool {
    blocks.flatMap(\.instructions).contains { instruction in
      instruction.name == "function_ref"
        && ["5async", "10asyncAfter"].contains {
          instruction.text.hasPrefix("@$sSo17OS_dispatch_queueC8DispatchE" + $0)
        }
    }
  }

  func splitSuspensions(isRule: Bool) throws -> [SilBlock] {
    guard isAsync else { return blocks }
    var parts: [SilBlock] = []
    var waits: Set<Int> = []
    var finishes: Set<Int> = []
    var taskValues: Set<Int> = []
    for block in blocks {
      var part = SilBlock(label: block.label, parameters: block.parameters)
      for instruction in block.instructions {
        if instruction.name == "function_ref", let id = instruction.results.first {
          if instruction.text.hasPrefix("@swift_asyncLet_get ") { waits.insert(id) }
          if instruction.text.hasPrefix("@swift_asyncLet_finish ") { finishes.insert(id) }
          if instruction.text.hasPrefix("@$sScTss5NeverORs_rlE5valuexvg ") { taskValues.insert(id) }
        }
        let callee = instruction.name == "apply" ? instruction.operands.first : nil
        let isTaskRead = callee.map(taskValues.contains) == true
        let isRead = isTaskRead || callee.map(waits.contains) == true
        let isFinishCall = callee.map(finishes.contains) == true
        let isFinish =
          isFinishCall
          || instruction.name == "builtin" && instruction.text.hasPrefix("\"finishAsyncLet\"")
        if isRead || isFinish {
          let ids = instruction.operands.dropFirst(isRead || isFinishCall ? 1 : 0)
          guard startsChildren, ids.count == 2, let first = ids.first, let last = ids.last else {
            throw SilError(
              description: "\(name): waiting on a task from another function is not translated yet")
          }
          let (handle, buffer) = isTaskRead ? (last, first) : (first, last)
          let label = "resume\(parts.count)"
          part.instructions.append(
            SilInstruction(
              results: [], name: "join",
              text: "%\(handle), resume \(label)", isTupleResult: false))
          parts.append(part)
          part = SilBlock(label: label, parameters: [])
          if isRead {
            part.instructions.append(
              SilInstruction(
                results: instruction.results, name: "child_result",
                text: "%\(handle), %\(buffer)", isTupleResult: false))
          }
          continue
        }
        if instruction.name == "hop_to_executor" {
          if isRule || part.instructions.isEmpty || part.instructions.last?.name == "child_result"
            || (parts.isEmpty
              && !part.instructions.contains(where: {
                ["apply", "store", "load", "copy_addr", "builtin"].contains($0.name)
              }))
          {
            continue
          }
        } else {
          guard ["apply", "try_apply"].contains(instruction.name),
            let type = instruction.text.components(separatedBy: " : $").last,
            isAsyncType(type)
          else {
            part.instructions.append(instruction)
            continue
          }
          if isRule {
            throw SilError(
              description: "\(name): awaiting an async function in a rule is not translated yet")
          }
          guard instruction.name == "apply", instruction.results.count <= 1 else {
            throw SilError(
              description: "\(name): throwing or multiple-result await is not translated yet")
          }
        }
        let label = "resume\(parts.count)"
        part.instructions.append(
          SilInstruction(
            results: [], name: instruction.name == "apply" ? "await" : "hop",
            text: instruction.text + ", resume " + label, isTupleResult: false))
        parts.append(part)
        part = SilBlock(label: label, parameters: instruction.results.map { ($0, "") })
      }
      parts.append(part)
    }
    return parts
  }
}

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

  mutating func frame(
    _ pc: String, live: [String], parameters: [String], takesReply: Bool = false,
    wait: String? = nil
  ) -> String {
    if !continuations.contains(where: { $0.pc == pc }) {
      var index = 0
      var passed = takesReply ? ["silReply"] : []
      for parameter in parameters {
        switch parameter {
        case "kids": passed.append("SilChildren")
        case "g": passed.append("G")
        case "h": passed.append("H")
        default:
          index += 1
          passed.append("silFrame.live[\(index)]")
        }
      }
      let call = passed.isEmpty ? pc : "\(pc)(\(passed.joined(separator: ", ")))"
      continuations.append((pc, call))
    }
    let waiting = wait.map { ", wait |-> \($0)" } ?? ""
    return "[pc |-> \"\(pc)\", live |-> <<\(live.joined(separator: ", "))>>\(waiting)]"
  }

  var definitions: String {
    let dispatch = continuations.map {
      "IF silFrame.pc = \"\($0.pc)\" THEN \($0.call) ELSE"
    }.joined(separator: "\n  ")
    return """
      SilResume(silFrame, silReply) ==
        \(dispatch)
        Assert(FALSE, "tla-swift can't model an unknown suspension point")

      SilIdle == [action |-> "", stack |-> <<>>, reply |-> 0]

      SilAdvance(silName, silRest, silDone) ==
        IF silDone.k = "await" THEN
          [action |-> silName, stack |-> silDone.r \\o silRest, reply |-> 0]
        ELSE IF silRest = <<>> THEN SilIdle
        ELSE IF silDone.k = "ret" THEN
          [action |-> silName, stack |-> silRest, reply |-> silDone.r]
        ELSE Assert(FALSE, "tla-swift can't model a throwing await")
      """
        + (hasChildren
          ? """

          SilReady(silTask) ==
            LET firstFrame == Head(silTask.stack) IN
            IF "wait" \\in DOMAIN firstFrame THEN SilChildren[firstFrame.wait].stack = <<>> ELSE TRUE

          SilSpawned(silDone) ==
            IF "kids" \\in DOMAIN silDone THEN silDone.kids ELSE SilChildren
          """ : "")
  }
}

struct SilSchedule {
  let hasChildren: Bool
  var definitions: [String] = []
  var steps: [String] = []
  var labels: [String: String] = [:]

  mutating func add(
    _ name: String, arguments: String, quantify: String, call: String, calls: Int,
    updates: [String], canSuspend: Bool
  ) {
    if hasChildren, definitions.isEmpty {
      let updates = updates.joined(separator: "\n     /\\ ")
      definitions.append(
        """
        SilChild(i) ==
          /\\ SilChildren[i].stack # <<>>
          /\\ SilReady(SilChildren[i])
          /\\ LET task == SilChildren[i]
                 done == SilResume(Head(task.stack), task.reply)
                 next == IF done.k = "ret" /\\ Len(task.stack) = 1
                         THEN [SilIdle EXCEPT !.reply = done.r]
                         ELSE SilAdvance(task.action, Tail(task.stack), done)
             IN
             /\\ \(updates)
             /\\ SilStarted' = SilStarted
             /\\ SilTasks' = SilTasks
             /\\ SilChildren' = [SilSpawned(done) EXCEPT ![i] = next]
        """)
      definitions.append("SilRunChild == \\E i \\in DOMAIN SilChildren : SilChild(i)")
      steps.append("SilRunChild")
      labels["SilRunChild"] = "child task runs"
    }
    let updates = updates + (hasChildren ? ["SilChildren' = SilSpawned(done)"] : [])
    for slot in 1...2 {
      let task = "SilTasks[\(slot)]"
      let start = "\(name)_call\(slot)_starts"
      let head = start + arguments
      let free = slot == 1 ? "\(task) = SilIdle" : "SilTasks[1] # SilIdle /\\ \(task) = SilIdle"
      let allowed = "SilStarted < \(calls) /\\ \(free)"
      let initial = [
        "SilStarted' = SilStarted + 1",
        "SilTasks' = [SilTasks EXCEPT ![\(slot)] = SilAdvance(\"\(name)\", <<>>, done)]",
      ]
      let startUpdates = (updates + initial).joined(separator: "\n     /\\ ")
      definitions.append(
        """
        \(head) ==
          /\\ \(allowed)
          /\\ LET done == \(call) IN
             /\\ \(startUpdates)
        """)
      labels[start] = "\(name) (call \(slot)) starts"
      steps.append(quantify + head)
      guard canSuspend else { continue }
      let resume = "\(name)_call\(slot)_resumes"
      let ready = hasChildren ? " /\\ SilReady(\(task))" : ""
      let remaining = "Tail(\(task).stack)"
      let next = [
        "SilStarted' = SilStarted",
        "SilTasks' = [SilTasks EXCEPT ![\(slot)] = SilAdvance(\"\(name)\", \(remaining), done)]",
      ]
      let resumeUpdates = (updates + next).joined(separator: "\n     /\\ ")
      definitions.append(
        """
        \(resume) ==
          /\\ \(task).action = "\(name)"\(ready)
          /\\ LET done == SilResume(Head(\(task).stack), \(task).reply) IN
             /\\ \(resumeUpdates)
        """)
      labels[resume] = "\(name) (call \(slot)) resumes"
      steps.append(resume)
    }
  }
}
