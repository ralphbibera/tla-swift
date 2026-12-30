import Foundation

private func isAsyncType(_ type: String) -> Bool {
  guard let convention = type.range(of: "@convention("),
    let end = type[convention.upperBound...].firstIndex(of: ")")
  else { return false }
  return type[type.index(after: end)...].prefix { $0 != "(" }.split(separator: " ").contains(
    "@async")
}

extension SilFunction {
  var isAsync: Bool { isAsyncType(type) }

  func splitSuspensions(isRule: Bool) throws -> [SilBlock] {
    guard isAsync else { return blocks }
    var parts: [SilBlock] = []
    for block in blocks {
      var part = SilBlock(label: block.label, parameters: block.parameters)
      for instruction in block.instructions {
        if instruction.name == "hop_to_executor" {
          if isRule || part.instructions.isEmpty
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
    _ pc: String, live: [String], parameters: [String], takesReply: Bool = false
  ) -> String {
    if !continuations.contains(where: { $0.pc == pc }) {
      var index = 0
      var passed = takesReply ? ["silReply"] : []
      for parameter in parameters {
        switch parameter {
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
    return "[pc |-> \"\(pc)\", live |-> <<\(live.joined(separator: ", "))>>]"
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
  }
}

struct SilSchedule {
  var definitions: [String] = []
  var steps: [String] = []
  var labels: [String: String] = [:]

  mutating func add(
    _ name: String, arguments: String, quantify: String, call: String, calls: Int,
    updates: [String], canSuspend: Bool
  ) {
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
      let remaining = "Tail(\(task).stack)"
      let next = [
        "SilStarted' = SilStarted",
        "SilTasks' = [SilTasks EXCEPT ![\(slot)] = SilAdvance(\"\(name)\", \(remaining), done)]",
      ]
      let resumeUpdates = (updates + next).joined(separator: "\n     /\\ ")
      definitions.append(
        """
        \(resume) ==
          /\\ \(task).action = "\(name)"
          /\\ LET done == SilResume(Head(\(task).stack), \(task).reply) IN
             /\\ \(resumeUpdates)
        """)
      labels[resume] = "\(name) (call \(slot)) resumes"
      steps.append(resume)
    }
  }
}
