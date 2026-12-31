import Foundation

/// Random actor programs with awaits, and an interpreter that lists every state they can end in.

enum AsyncOperation {
  case statement(String)
  case asyncLet(name: String, callee: String)
  case task(callee: String)
}

enum AsyncEnd {
  case awaitCall(callee: String, target: String?)
  case awaitLet(name: String, target: String?)
  case scopeEnd(name: String)
  /// `await Task.yield()`, which lets other calls run even on the same actor.
  case yields
  case returns(String?)
}

struct AsyncSegment {
  let operations: [AsyncOperation]
  let end: AsyncEnd
}

struct AsyncFunction {
  let name: String
  var isPublic = false
  var returnsValue = false
  let segments: [AsyncSegment]
}

struct AsyncProgram {
  let id: Int
  let functions: [AsyncFunction]
  /// The first values of x and y.
  let initial: [String: Int]
}

private struct AsyncCall: Hashable {
  let name: String
  let slot: Int
}

private struct AsyncFrame: Hashable {
  var state = 0
  var parent = 0
  var calleeSlot = 0
  var next = 0
  var isWaiting = false
  var result = 0
  var locals: [String: Int] = [:]
  var futures: [String: AsyncCall] = [:]
  var awaitedFuture: String?
  var awaitTarget: String?
  /// Where the result of the awaited call goes.
  var returnTarget: String?
}

private struct AsyncState: Hashable {
  var fields: [String: Int]
  var frames: [AsyncCall: AsyncFrame]
}

private let maximumCalls = 2
/// Enough for the child tasks of every call that the checker starts.
private let maximumTasks = 6

private func freeTaskSlot(_ state: AsyncState, _ callee: String) -> Int? {
  (0..<maximumTasks).first {
    state.frames[AsyncCall(name: callee, slot: $0), default: AsyncFrame()].state == 0
  }
}

private let fieldOperations = [
  "x = 1 - x", "y = 1 - y", "x = y", "y = x", "x = 0", "x = 1", "y = 0", "y = 1",
]
private let localOperations = ["let t = x", "let t = y"]
private let localUses = ["x = t", "y = t", "x = 1 - t", "y = 1 - t"]

private func randomOperations(_ random: inout SeededRandom, _ count: Int, allowLocal: Bool = false)
  -> [AsyncOperation]
{
  var operations: [AsyncOperation] = []
  var local = false
  for _ in 0..<count {
    let op: String
    if allowLocal && !local && random.fraction() < 0.35 {
      op = random.choice(localOperations)
      local = true
    } else if allowLocal && local && random.fraction() < 0.35 {
      op = random.choice(localUses)
    } else {
      op = random.choice(fieldOperations)
    }
    operations.append(.statement(op))
  }
  return operations
}

/// The same operations with another local, for the part of a function after its first operations.
private func withOtherLocal(_ operations: [AsyncOperation]) -> [AsyncOperation] {
  operations.map { operation in
    guard case .statement(let text) = operation else { return operation }
    return .statement(
      text.split(separator: " ").map { $0 == "t" ? "s" : String($0) }.joined(separator: " "))
  }
}

func makeAsyncLetProgram(id: Int, seed: Int) -> AsyncProgram {
  var random = SeededRandom(seed: seed)
  let x = random.integer(in: 0...1)
  let y = random.integer(in: 0...1)
  let initial = ["x": x, "y": y]
  var functions: [AsyncFunction] = []
  let childCount = random.integer(in: 1...2)
  let childOps = randomOperations(&random, childCount)
  let childField = random.choice(["x", "y"])
  functions.append(
    AsyncFunction(
      name: "child",
      isPublic: false,
      returnsValue: true,
      segments: [AsyncSegment(operations: childOps, end: .returns(childField))]
    )
  )
  let preCount = random.integer(in: 0...2)
  let preOps = randomOperations(&random, preCount, allowLocal: true)
  let postCount = random.integer(in: 0...2)
  let postOps = withOtherLocal(randomOperations(&random, postCount, allowLocal: true))
  let awaited = random.fraction() < 0.65
  if awaited {
    let use = random.choice(["x = v", "y = v", "x = 1 - v", "y = 1 - v"])
    functions.append(
      AsyncFunction(
        name: "take",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(
            operations: [.asyncLet(name: "a", callee: "child")] + preOps,
            end: .awaitLet(name: "a", target: "v")
          ),
          AsyncSegment(
            operations: postOps + [.statement(use)],
            end: .returns(nil)
          ),
        ]
      )
    )
  } else {
    functions.append(
      AsyncFunction(
        name: "take",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(
            operations: [.asyncLet(name: "a", callee: "child")] + preOps + postOps,
            end: .scopeEnd(name: "a")
          )
        ]
      )
    )
  }
  return AsyncProgram(id: id, functions: functions, initial: initial)
}

private func makePause(_ operations: [AsyncOperation], _ random: inout SeededRandom)
  -> [AsyncSegment]
{
  guard random.fraction() < 0.6 else {
    return [AsyncSegment(operations: operations, end: .returns(nil))]
  }
  return [
    AsyncSegment(operations: operations, end: .yields),
    AsyncSegment(operations: [], end: .returns(nil)),
  ]
}

func makeTaskProgram(id: Int, seed: Int) -> AsyncProgram {
  var random = SeededRandom(seed: seed)
  let x = random.integer(in: 0...1)
  let y = random.integer(in: 0...1)
  let initial = ["x": x, "y": y]
  var functions: [AsyncFunction] = []
  functions.append(
    AsyncFunction(
      name: "pause",
      isPublic: false,
      returnsValue: false,
      segments: makePause([], &random)
    )
  )
  let childCount = random.integer(in: 1...2)
  let childOps = randomOperations(&random, childCount, allowLocal: true)
  functions.append(
    AsyncFunction(
      name: "child",
      isPublic: false,
      returnsValue: false,
      segments: [AsyncSegment(operations: childOps, end: .returns(nil))]
    )
  )
  let preCount = random.integer(in: 0...2)
  let preOps = randomOperations(&random, preCount, allowLocal: true)
  let postCount = random.integer(in: 0...2)
  let postOps = withOtherLocal(randomOperations(&random, postCount, allowLocal: true))
  functions.append(
    AsyncFunction(
      name: "take",
      isPublic: true,
      returnsValue: false,
      segments: [
        AsyncSegment(
          operations: [.task(callee: "child")] + preOps,
          end: .awaitCall(callee: "pause", target: nil)
        ),
        AsyncSegment(operations: postOps, end: .returns(nil)),
      ]
    )
  )
  return AsyncProgram(id: id, functions: functions, initial: initial)
}

func makeAwaitProgram(id: Int, seed: Int) -> AsyncProgram {
  var random = SeededRandom(seed: seed)
  let x = random.integer(in: 0...1)
  let y = random.integer(in: 0...1)
  let initial = ["x": x, "y": y]
  var functions: [AsyncFunction] = []

  let pauseCount = random.integer(in: 0...1)
  let pauseOps = randomOperations(&random, pauseCount)
  functions.append(
    AsyncFunction(
      name: "pause",
      isPublic: false,
      returnsValue: false,
      segments: makePause(pauseOps, &random)
    )
  )

  let useReturn = random.fraction() < 0.35
  if useReturn {
    let field = random.choice(["x", "y"])
    functions.append(
      AsyncFunction(
        name: "read",
        isPublic: false,
        returnsValue: true,
        segments: [AsyncSegment(operations: [], end: .returns(field))]
      )
    )
  }

  let stepCount = random.integer(in: 0...2)
  let stepOps = randomOperations(&random, stepCount, allowLocal: true)
  let stepAfterCount = random.integer(in: 0...2)
  let stepAfter = withOtherLocal(randomOperations(&random, stepAfterCount, allowLocal: true))
  functions.append(
    AsyncFunction(
      name: "step",
      isPublic: false,
      returnsValue: false,
      segments: [
        AsyncSegment(operations: stepOps, end: .awaitCall(callee: "pause", target: nil)),
        AsyncSegment(operations: stepAfter, end: .returns(nil)),
      ]
    )
  )

  let beforeCount = random.integer(in: 0...2)
  let before = randomOperations(&random, beforeCount, allowLocal: true)
  let afterCount = random.integer(in: 0...2)
  let after = withOtherLocal(randomOperations(&random, afterCount, allowLocal: true))
  if useReturn && random.fraction() < 0.5 {
    let addition = random.fraction() < 0.5 ? "x = v" : "y = v"
    functions.append(
      AsyncFunction(
        name: "take",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(operations: before, end: .awaitCall(callee: "read", target: "v")),
          AsyncSegment(operations: after + [.statement(addition)], end: .returns(nil)),
        ]
      )
    )
  } else if random.fraction() < 0.5 {
    functions.append(
      AsyncFunction(
        name: "take",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(operations: before, end: .awaitCall(callee: "step", target: nil)),
          AsyncSegment(operations: after, end: .returns(nil)),
        ]
      )
    )
  } else {
    let tailCount = random.integer(in: 0...2)
    let tail = randomOperations(&random, tailCount, allowLocal: true)
    functions.append(
      AsyncFunction(
        name: "take",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(operations: before, end: .awaitCall(callee: "pause", target: nil)),
          AsyncSegment(operations: after, end: .returns(nil)),
        ]
      )
    )
    functions.append(
      AsyncFunction(
        name: "put",
        isPublic: true,
        returnsValue: false,
        segments: [
          AsyncSegment(operations: tail, end: .returns(nil))
        ]
      )
    )
  }
  return AsyncProgram(id: id, functions: functions, initial: initial)
}

private func emptyFrames(_ program: AsyncProgram) -> [AsyncCall: AsyncFrame] {
  var frames: [AsyncCall: AsyncFrame] = [:]
  for function in program.functions {
    for slot in 0..<maximumTasks {
      frames[AsyncCall(name: function.name, slot: slot)] = AsyncFrame()
    }
  }
  return frames
}

private func evaluate(_ expression: String, _ fields: [String: Int], _ locals: [String: Int]) -> Int
{
  if let number = Int(expression) { return number }
  if expression == "x" || expression == "y" { return fields[expression, default: 0] }
  return locals[expression, default: 0]
}

private func run(
  _ operations: [AsyncOperation], _ program: AsyncProgram, _ state: inout AsyncState,
  _ call: AsyncCall
) -> Bool {
  for operation in operations {
    switch operation {
    case .statement(let text):
      if text.hasPrefix("let ") {
        let parts = String(text.dropFirst(4)).components(separatedBy: " = ")
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        let expression = parts[1].trimmingCharacters(in: .whitespaces)
        var frame = state.frames[call, default: AsyncFrame()]
        frame.locals[name] = evaluate(expression, state.fields, frame.locals)
        state.frames[call] = frame
      } else {
        let parts = text.components(separatedBy: " = ")
        let name = parts[0].trimmingCharacters(in: .whitespaces)
        let rhs = parts[1].trimmingCharacters(in: .whitespaces)
        let value: Int
        if rhs.hasPrefix("1 - ") {
          value =
            1
            - evaluate(
              String(rhs.dropFirst(4)), state.fields,
              state.frames[call, default: AsyncFrame()].locals)
        } else {
          value = evaluate(rhs, state.fields, state.frames[call, default: AsyncFrame()].locals)
        }
        state.fields[name] = value
      }
    case .asyncLet(let name, let callee):
      guard let slot = freeTaskSlot(state, callee) else { return false }
      let childCall = AsyncCall(name: callee, slot: slot)
      var childFrame = state.frames[childCall, default: AsyncFrame()]
      childFrame.state = 1
      childFrame.parent = getToken(program, call)
      childFrame.calleeSlot = 0
      childFrame.next = 0
      childFrame.isWaiting = false
      childFrame.result = 0
      state.frames[childCall] = childFrame
      var parentFrame = state.frames[call, default: AsyncFrame()]
      parentFrame.futures[name] = childCall
      state.frames[call] = parentFrame
    case .task(let callee):
      guard let slot = freeTaskSlot(state, callee) else { return false }
      let childCall = AsyncCall(name: callee, slot: slot)
      var childFrame = state.frames[childCall, default: AsyncFrame()]
      childFrame.state = 1
      childFrame.parent = 0
      childFrame.calleeSlot = 0
      childFrame.next = 0
      childFrame.isWaiting = false
      childFrame.result = 0
      state.frames[childCall] = childFrame
    }
  }
  return true
}

private func runSegment(
  _ program: AsyncProgram, _ state: inout AsyncState, _ call: AsyncCall, _ segmentIndex: Int
) -> Bool {
  guard let function = program.functions.first(where: { $0.name == call.name }) else {
    return false
  }
  if segmentIndex >= function.segments.count { return false }
  let segment = function.segments[segmentIndex]
  if !run(segment.operations, program, &state, call) { return false }
  switch segment.end {
  case .awaitCall(let callee, let target):
    let calleeCall = AsyncCall(name: callee, slot: call.slot)
    var calleeFrame = state.frames[calleeCall, default: AsyncFrame()]
    if calleeFrame.state != 0 { return false }
    calleeFrame.state = 1
    calleeFrame.parent = getToken(program, call)
    calleeFrame.calleeSlot = 0
    calleeFrame.next = 0
    calleeFrame.isWaiting = false
    calleeFrame.result = 0
    state.frames[calleeCall] = calleeFrame
    var frame = state.frames[call, default: AsyncFrame()]
    frame.calleeSlot = call.slot
    frame.next = segmentIndex + 1
    frame.isWaiting = true
    if let target { frame.returnTarget = target }
    state.frames[call] = frame
    // The callee is on the same actor, so it starts at once.
    return runSegment(program, &state, calleeCall, 0)
  case .yields:
    state.frames[call, default: AsyncFrame()].next = segmentIndex + 1
    return true
  case .awaitLet(let name, let target):
    var frame = state.frames[call, default: AsyncFrame()]
    if frame.futures[name] == nil { return false }
    frame.next = segmentIndex + 1
    frame.isWaiting = true
    frame.awaitedFuture = name
    frame.awaitTarget = target
    state.frames[call] = frame
    return true
  case .scopeEnd(let name):
    var frame = state.frames[call, default: AsyncFrame()]
    if frame.futures[name] == nil { return false }
    frame.next = segmentIndex + 1
    frame.isWaiting = true
    frame.awaitedFuture = name
    frame.awaitTarget = nil
    state.frames[call] = frame
    return true
  case .returns(let expression):
    var frame = state.frames[call, default: AsyncFrame()]
    if let expression {
      frame.result = evaluate(expression, state.fields, frame.locals)
    }
    frame.isWaiting = false
    frame.state = frame.parent == 0 ? 0 : 2
    state.frames[call] = frame
    return returnToCaller(program, &state, call)
  }
}

/// Goes on with the function that awaits a finished call, in the same step.
private func returnToCaller(
  _ program: AsyncProgram, _ state: inout AsyncState, _ call: AsyncCall
) -> Bool {
  guard let callee = state.frames[call], callee.state == 2 else { return true }
  for function in program.functions {
    let caller = AsyncCall(name: function.name, slot: call.slot)
    guard var frame = state.frames[caller], frame.isWaiting, frame.awaitedFuture == nil,
      getToken(program, caller) == callee.parent
    else { continue }
    if let target = frame.returnTarget { frame.locals[target] = callee.result }
    frame.returnTarget = nil
    frame.isWaiting = false
    state.frames[caller] = frame
    state.frames[call, default: AsyncFrame()].state = 0
    state.frames[call, default: AsyncFrame()].parent = 0
    return runSegment(program, &state, caller, frame.next)
  }
  return true
}

private func successors(_ program: AsyncProgram, _ state: AsyncState) -> [AsyncState] {
  var result: [AsyncState] = []
  for function in program.functions {
    let name = function.name
    if function.isPublic {
      for slot in 0..<maximumCalls {
        let call = AsyncCall(name: name, slot: slot)
        let frame = state.frames[call, default: AsyncFrame()]
        if frame.state != 0 { continue }
        var next = state
        var nextFrame = next.frames[call, default: AsyncFrame()]
        nextFrame.state = 1
        nextFrame.parent = 0
        nextFrame.calleeSlot = 0
        nextFrame.next = 0
        nextFrame.isWaiting = false
        nextFrame.result = 0
        next.frames[call] = nextFrame
        if runSegment(program, &next, call, 0) {
          result.append(next)
        }
      }
    }
    for slot in 0..<maximumTasks {
      let call = AsyncCall(name: name, slot: slot)
      let frame = state.frames[call, default: AsyncFrame()]
      if frame.state != 1 || frame.isWaiting { continue }
      var next = state
      if runSegment(program, &next, call, frame.next) {
        result.append(next)
      }
    }
  }
  for function in program.functions {
    let name = function.name
    for slot in 0..<maximumTasks {
      let call = AsyncCall(name: name, slot: slot)
      let frame = state.frames[call, default: AsyncFrame()]
      if frame.state != 1 || !frame.isWaiting { continue }
      if let future = frame.awaitedFuture {
        guard let callee = frame.futures[future] else { continue }
        let calleeFrame = state.frames[callee, default: AsyncFrame()]
        if calleeFrame.state != 2 { continue }
        var next = state
        next.frames[call, default: AsyncFrame()].locals[future] = calleeFrame.result
        if let target = frame.awaitTarget {
          next.frames[call, default: AsyncFrame()].locals[target] = calleeFrame.result
        }
        next.frames[callee, default: AsyncFrame()].state = 0
        next.frames[callee, default: AsyncFrame()].parent = 0
        next.frames[call, default: AsyncFrame()].isWaiting = false
        next.frames[call, default: AsyncFrame()].awaitedFuture = nil
        next.frames[call, default: AsyncFrame()].awaitTarget = nil
        if next.frames[call, default: AsyncFrame()].next < function.segments.count {
          let segmentIndex = next.frames[call, default: AsyncFrame()].next
          if !runSegment(program, &next, call, segmentIndex) {
            continue
          }
        } else {
          var updated = next.frames[call, default: AsyncFrame()]
          updated.state = updated.parent == 0 ? 0 : 2
          next.frames[call] = updated
        }
        result.append(next)
        continue
      }
    }
  }
  return result
}

private func getToken(_ program: AsyncProgram, _ call: AsyncCall) -> Int {
  (program.functions.firstIndex { $0.name == call.name } ?? 0) * maximumTasks + call.slot + 1
}

func finalStates(of program: AsyncProgram) -> (finals: Set<[Int]>, explored: Int) {
  let fields = program.initial
  let frames = emptyFrames(program)
  var queue: [AsyncState] = [AsyncState(fields: fields, frames: frames)]
  var seen: Set<AsyncState> = [queue[0]]
  var finals: Set<[Int]> = []
  while let state = queue.popLast() {
    let currentFields = state.fields
    if state.frames.values.allSatisfy({ $0.state == 0 }) {
      finals.insert([currentFields["x", default: 0], currentFields["y", default: 0]])
    }
    for next in successors(program, state) {
      if seen.contains(next) { continue }
      seen.insert(next)
      queue.append(next)
    }
  }
  return (finals: finals, explored: seen.count)
}

extension AsyncProgram {
  var sourceText: String {
    var lines: [String] = ["actor Box {"]
    for name in ["x", "y"] {
      lines.append("  var \(name): Int = \(initial[name, default: 0])")
    }
    for function in functions {
      let prefix = function.isPublic ? "" : "private "
      let result = function.returnsValue ? " -> Int" : ""
      lines.append("  \(prefix)func \(function.name)() async\(result) {")
      for segment in function.segments {
        for operation in segment.operations {
          switch operation {
          case .statement(let text):
            lines.append("    \(text)")
          case .asyncLet(let name, let callee):
            lines.append("    async let \(name) = \(callee)()")
          case .task(let callee):
            lines.append("    Task { await \(callee)() }")
          }
        }
        switch segment.end {
        case .awaitCall(let callee, let target):
          if let target {
            lines.append("    let \(target) = await \(callee)()")
          } else {
            lines.append("    await \(callee)()")
          }
        case .awaitLet(let name, let target):
          if let target {
            lines.append("    let \(target) = await \(name)")
          } else {
            lines.append("    await \(name)")
          }
        case .scopeEnd:
          break
        case .yields: lines.append("    await Task.yield()")
        case .returns(let field):
          if let field {
            lines.append("    return \(field)")
          }
        }
      }
      lines.append("  }")
    }
    lines.append("}")
    lines += ["/// @always", "func isAllowed(_ box: Box) -> Bool { true }"]
    return lines.joined(separator: "\n") + "\n"
  }
}
