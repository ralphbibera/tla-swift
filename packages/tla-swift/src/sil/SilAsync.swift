import Foundation

func isAsyncType(_ type: String) -> Bool {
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

/// Functions that read or set whether a task is cancelled.
enum SilCancellation {
  static let cancel = "@$sScT6cancelyyF"
  static let isCurrentCancelled = "@$sScTss5NeverORszABRs_rlE11isCancelledSbvgZ"
  static let check = "@$sScTss5NeverORszABRs_rlE17checkCancellationyyKFZ"
  static let all = [cancel, isCurrentCancelled, check]
}

/// Functions of task groups.
enum SilGroupCall {
  case with, add, addUnlessCancelled, next, wait, cancelAll, isCancelled, isEmpty, iterate

  init?(_ symbol: String) {
    guard !symbol.contains("FfA") else { return nil }
    if ["@$ss13withTaskGroup2of", "@$ss21withThrowingTaskGroup2of"].contains(
      where: symbol.hasPrefix)
    {
      self = .with
      return
    }
    guard symbol.hasPrefix("@$sScG") || symbol.hasPrefix("@$sScg") else { return nil }
    let name = symbol.dropFirst(6)
    let known: [(String, SilGroupCall)] = [
      ("7addTask", .add), ("22addTaskUnlessCancelled", .addUnlessCancelled), ("4next", .next),
      ("8IteratorV4next", .next), ("10waitForAll", .wait), ("9cancelAll", .cancelAll),
      ("11isCancelled", .isCancelled), ("7isEmpty", .isEmpty), ("17makeAsyncIterator", .iterate),
    ]
    guard let call = known.first(where: { name.hasPrefix($0.0) }) else { return nil }
    self = call.1
  }
}

/// Functions of checked and unsafe continuations.
enum SilContinuationCall {
  case with, resumeReturning, resumeThrowing, resumeWith, resume

  init?(_ symbol: String) {
    if symbol.hasPrefix("@$ss"), !symbol.contains("XEfU_"),
      ["withChecked", "withUnsafe"].contains(where: symbol.contains),
      symbol.contains("Continuation"), !symbol.contains("FfA")
    {
      self = .with
      return
    }
    guard symbol.hasPrefix("@$sScC") || symbol.hasPrefix("@$sScc") else { return nil }
    let name = symbol.dropFirst(6)
    let known: [(String, SilContinuationCall)] = [
      ("6resume9returning", .resumeReturning), ("6resume8throwing", .resumeThrowing),
      ("6resume4with", .resumeWith), ("6resumeyy", .resume),
    ]
    guard let call = known.first(where: { name.hasPrefix($0.0) }) else { return nil }
    self = call.1
  }
}

/// Functions of AsyncStream and AsyncThrowingStream.
enum SilStreamCall {
  case make, makePair, unbounded, iterate, next, yield, finish, fail

  init?(_ symbol: String) {
    guard symbol.hasPrefix("@$sScS") || symbol.hasPrefix("@$sScs") else { return nil }
    let name = symbol.dropFirst(6)
    if name.contains("fA0_") || name.contains("fA1_") {
      self = .unbounded
      return
    }
    guard !name.contains("fA_") else { return nil }
    let known: [(String, SilStreamCall)] = [
      ("_15bufferingPolicy", .make), ("10makeStream", .makePair),
      ("17makeAsyncIterator", .iterate), ("8IteratorV4next", .next),
      ("12ContinuationV5yieldyAB", .yield), ("12ContinuationV6finishyyF", .finish),
      ("12ContinuationV6finish8throwing", .fail),
    ]
    guard let call = known.first(where: { name.hasPrefix($0.0) }) else { return nil }
    self = call.1
  }
}

/// Whether a call of a library function reads or changes the child tasks.
func isSilTaskCall(_ symbol: String) -> Bool {
  if SilStreamCall(symbol) != nil { return true }
  return SilContinuationCall(symbol) != nil || SilCancellation.all.contains(symbol)
    || SilGroupCall(symbol) != nil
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
    || isSilTaskCall(symbol) || isMainActorRun(symbol[...])
    || symbol == silMainActorSymbol
}

func checkSilConcurrency(_ functions: [SilFunction]) throws {
  // Without await, a call runs from start to end, and then a lock changes nothing.
  let isConcurrent = functions.contains { $0.isAsync || $0.startsChildren }
  let tasks = [
    "DiscardingTaskGroup"
  ]
  let locks = [
    "NSRecursiveLock", "NSCondition", "os_unfair_lock", "OSAllocatedUnfairLock",
    "pthread_mutex",
  ]
  let unsupported = tasks + (isConcurrent ? locks : [])
  for function in functions where !function.isLibrary {
    for instruction in function.blocks.flatMap(\.instructions)
    where ["function_ref", "class_method", "objc_method", "builtin", "witness_method"].contains(
      instruction.name)
    {
      let text = instruction.text
      let isMutex = SilMutexCall(String(text.prefix { $0 != " " })) != nil && function.usesMutex
      if isMutex { continue }
      if let feature = unsupported.first(where: text.contains),
        feature != "os_unfair_lock" || !function.usesMutex
      {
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
      $0.isAsync || $0.usesTasks || $0.usesDispatchQueue
    }
  }

  /// The functions that can ask twice whether they are cancelled before other code can run.
  func repeatedCancellationChecks(_ functions: [SilFunction]) -> [String] {
    repeats(functions) {
      [SilCancellation.isCurrentCancelled, SilCancellation.check].contains($0)
    }
  }

  /// The functions that can send two values to a stream before other code can run.
  func repeatedYields(_ functions: [SilFunction]) -> [String] {
    repeats(functions) { SilStreamCall($0) == .yield }
  }

  private func repeats(_ functions: [SilFunction], _ isCall: (String) -> Bool) -> [String] {
    var known: [String: Bool] = [:]
    func reads(_ symbol: String) -> Bool {
      if isCall(symbol) { return true }
      if let answer = known[symbol] { return answer }
      known[symbol] = false
      guard let function = self.functions[symbol], !function.isAsync, !function.isLibrary else {
        return false
      }
      let answer = references(function).contains(where: reads)
      known[symbol] = answer
      return answer
    }
    return functions.filter { function in
      guard !function.isLibrary else { return false }
      var called: [Int: String] = [:]
      for instruction in function.blocks.flatMap(\.instructions)
      where instruction.name == "function_ref" {
        for id in instruction.results { called[id] = String(instruction.text.prefix { $0 != " " }) }
      }
      /// Looks for a check from an instruction on, and stops where the function can wait.
      func canReach(_ block: SilBlock, _ start: Int, _ seen: inout Set<String>) -> Bool {
        for instruction in block.instructions.dropFirst(start) {
          if instruction.name == "hop_to_executor" || function.isAsyncCall(instruction) {
            return false
          }
          if instruction.operands.first.flatMap({ called[$0] }).map(reads) == true { return true }
        }
        for label in function.targets(block, in: function.blocks) where seen.insert(label).inserted
        {
          guard let next = function.blocks.first(where: { $0.label == label }) else { continue }
          if canReach(next, 0, &seen) { return true }
        }
        return false
      }
      return function.blocks.contains { block in
        block.instructions.indices.contains { index in
          guard ["apply", "try_apply"].contains(block.instructions[index].name),
            block.instructions[index].operands.first.flatMap({ called[$0] }).map(reads) == true
          else { return false }
          var seen: Set<String> = []
          return canReach(block, index + 1, &seen)
        }
      }
    }.map(\.name).sorted()
  }

  /// The functions that share variables with code that can run at the same time.
  func parallelFunctions(_ functions: [SilFunction], actions: [SilFunction], stateType: String?)
    -> [String]
  {
    let names = freeFunctions(functions) + sharingFunctions(actions, stateType: stateType)
    // The copy of a generic function for some types has the name of the function.
    return Set(names.map { $0.replacingOccurrences(of: "specialized ", with: "") }).sorted()
  }

  /// The async functions that use variables from any thread, by themselves or through a call.
  private func freeFunctions(_ functions: [SilFunction]) -> [String] {
    functions.filter { root in
      guard root.isAsync, root.isolation == .none, !root.isLibrary || isSilCopy(root.symbol)
      else { return false }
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
  }

  /// The functions on an actor that use a variable of an object, or a global variable, that code on
  /// another actor can use too.
  private func sharingFunctions(_ actions: [SilFunction], stateType: String?) -> [String] {
    let reachable = findReachable(actions.map(\.symbol), in: self).filter {
      !$0.isLibrary || isSilCopy($0.symbol)
    }
    let entries = Set(actions.map(\.symbol))
    let made = Set(reachable.flatMap(\.blocks).flatMap(\.instructions).compactMap(madeClass))
    var changed: Set<String> = []
    var users: [String: [(domain: String, name: String)]] = [:]
    for root in reachable {
      let domain: String
      if let owner = actorName(root) {
        domain = owner
      } else if root.isolation == .none, root.isAsync || entries.contains(root.symbol) {
        domain = ""
      } else {
        continue
      }
      let used = variablesUsed(root)
      changed.formUnion(used.changed)
      for variable in used.all { users[variable, default: []].append((domain, root.name)) }
    }
    var names: [String] = []
    for (variable, uses) in users where changed.contains(variable) {
      let domains = Set(uses.map(\.domain))
      if domains.count == 1 {
        // One actor alone shares nothing, unless another one of its kind can get the same object.
        guard let domain = domains.first, nominals[domain]?.isActor == true else { continue }
        let owner = String(variable.prefix { $0 != "." })
        let isAlone = stateType == domain && !made.contains(domain)
        let type = variable.split(separator: ".").dropLast().joined(separator: ".")
        if type == domain || isAlone && owner != "@global" && !isSendable(type) { continue }
      }
      names += uses.filter { !$0.domain.isEmpty }.map(\.name)
    }
    return names
  }

  /// The type of the actor that a function runs on, or the name of its global actor.
  private func actorName(_ function: SilFunction) -> String? {
    if case .global(let name) = function.isolation { return name }
    guard function.isolation == .parameter, let parameter = function.isolatedParameter,
      let type = function.blocks.first?.parameters[parameter.index].type,
      !type.contains("any Actor")
    else { return nil }
    return classNamed(type)
  }

  private func classNamed(_ type: String) -> String {
    silWithoutArguments(String(type.drop { $0 == "$" }))
  }

  private func madeClass(_ instruction: SilInstruction) -> String? {
    guard instruction.name == "alloc_ref" else { return nil }
    return instruction.text.components(separatedBy: "$").last.map(classNamed)
  }

  /// The variables of objects and the global variables that a function uses before it leaves its
  /// actor, by itself or through a call.
  private func variablesUsed(_ root: SilFunction) -> (all: Set<String>, changed: Set<String>) {
    let globals = Dictionary(
      self.globals.map { ($0.symbol, $0.isConstant) }, uniquingKeysWith: { first, _ in first })
    var all: Set<String> = []
    var changed: Set<String> = []
    var seen: Set<String> = []
    var pending = [root]
    while let function = pending.popLast() {
      guard seen.insert(function.symbol).inserted else { continue }
      // Nothing else can use an object before its init has returned.
      let fresh = function.name.components(separatedBy: ".init(").first ?? ""
      var fields: [Int: String] = [:]
      for instruction in function.blocks.flatMap(\.instructions) {
        switch instruction.name {
        case "ref_element_addr" where !instruction.text.contains("[immutable]"):
          guard let id = instruction.results.first,
            let field = instruction.text.components(separatedBy: "#").last?
              .prefix(while: { $0 != " " && $0 != "," }),
            case let owner = field.split(separator: ".").dropLast().joined(separator: "."),
            owner != fresh, nominals[owner]?.isForeign == false
          else { continue }
          fields[id] = String(field)
          all.insert(String(field))
        case "begin_access" where instruction.text.contains("[modify]"):
          if let field = instruction.operands.first.flatMap({ fields[$0] }) {
            changed.insert(field)
          }
        case "global_addr":
          let symbol = String(instruction.text.prefix { $0 != " " })
          // The empty collections that all programs share never change.
          guard globals[symbol] == false, !symbol.hasPrefix(silEmptyStorage) else { continue }
          all.insert("@global." + symbol)
          changed.insert("@global." + symbol)
        default: break
        }
      }
      pending += references(function).compactMap { self.functions[$0] }.filter {
        $0.isolation == .none && !$0.isAsync || runsOnAnyActor($0)
      }
    }
    return (all, changed)
  }

  /// Whether a function runs on whatever actor its caller names.
  private func runsOnAnyActor(_ function: SilFunction) -> Bool {
    function.isolation == .parameter && actorName(function) == nil
  }

  private func isSendable(_ type: String) -> Bool {
    var seen: Set<String> = []
    var pending = [type]
    while let next = pending.popLast() {
      if next == "Sendable" { return true }
      if seen.insert(next).inserted { pending += parents[next] ?? [] }
    }
    return false
  }

  mutating func recordParents(_ line: String, in scope: [String]) {
    for word in ["class ", "protocol ", "extension "] {
      guard let range = line.range(of: word),
        range.lowerBound == line.startIndex
          || line[line.index(before: range.lowerBound)] == " ",
        let colon = line.range(of: ": ", range: range.upperBound..<line.endIndex)
      else { continue }
      let name = line[range.upperBound...].prefix { !" <:".contains($0) }
      let full = (scope.filter { !$0.isEmpty } + [String(name)]).joined(separator: ".")
      let clause = line[colon.upperBound...].components(separatedBy: " where ")[0]
      for parent in silSplit(clause.replacingOccurrences(of: " {", with: "")) {
        let words = parent.split(separator: " ").last ?? ""
        parents[full, default: []].insert(String(words.prefix { $0 != "<" }))
      }
      return
    }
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

  /// Whether it starts a task, waits for one, or reads or sets whether one is cancelled.
  var usesTasks: Bool {
    startsChildren
      || blocks.flatMap(\.instructions).contains { instruction in
        guard instruction.name == "function_ref" else { return false }
        let symbol = instruction.text.prefix { $0 != " " }
        return isTaskValue(symbol) || isSilTaskCall(String(symbol))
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
  func splitSuspensions() throws -> [SilBlock] {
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
    var answerBlocks: [SilBlock] = []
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
          guard ids.count == 2 || isTaskRead && ids.count == 1,
            let first = ids.first, let last = ids.last
          else {
            throw SilError(
              description: "\(name): waiting on a task from another function is not translated yet")
          }
          let handle = isTaskRead ? last : first
          if isFinish {
            part.instructions.append(
              SilInstruction(
                results: [], name: "cancel_child", text: "%\(handle)", isTupleResult: false))
          }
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
        if callee.map(mainRuns.contains) == true {
          let ids = instruction.operands
          // A copy for one type returns the value itself, without taking a place for it.
          guard ids.count == 2 || ids.count == 3, instruction.name == "try_apply",
            let outcomes = instruction.text.range(of: ", normal ", options: .backwards)
          else {
            throw SilError(description: "\(name): this use of MainActor.run is not translated yet")
          }
          // It is no part of the main actor itself, so it leaves the actor before the closure and
          // after it, also when the caller is on the main actor.
          end("pause", "", on: start)
          end("hop", SilExecutor.main.operand, on: .main)
          var text = String(instruction.text[outcomes.lowerBound...])
          for (kind, label) in [
            ("normal", silBetween(text + ",", ", normal ", ",")),
            ("error", silBetween(text + ",", ", error ", ",")),
          ] {
            guard let label else { continue }
            resumptions += 2
            let (first, second) = ("answer\(resumptions - 1)", "answer\(resumptions)")
            text = text.replacingOccurrences(of: ", \(kind) \(label)", with: ", \(kind) \(first)")
            let given = 9_000_000 + resumptions
            let isTaken = blocks.first { $0.label == label }?.parameters.isEmpty == false
            var before = SilBlock(label: first, parameters: [(given, "")])
            before.instructions = [
              SilInstruction(
                results: [], name: "pause", text: ", resume \(second)", isTupleResult: false)
            ]
            var after = SilBlock(label: second, parameters: [])
            after.instructions = [
              SilInstruction(
                results: [], name: "br", text: isTaken ? "\(label)(%\(given))" : label,
                isTupleResult: false)
            ]
            answerBlocks += [before, after]
          }
          part.instructions.append(
            SilInstruction(
              results: [], name: "main_run",
              text: ids.dropFirst().reversed().map { "%\($0)" }.joined(separator: ", ") + text,
              isTupleResult: false))
          continue
        }
        if instruction.name == "hop_to_executor" {
          guard let id = instruction.operands.first else { continue }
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
        let out = returnsByAddress(instruction) ? instruction.operands.dropFirst().first : nil
        // What the function returned goes to the place that its caller chose, once it is back.
        func deliver(_ out: Int, _ results: [Int]) -> [SilInstruction] {
          [
            SilInstruction(
              results: [], name: "store", text: "%\(9_000_000 + resumptions) to %\(out)",
              isTupleResult: false),
            SilInstruction(results: results, name: "tuple", text: "()", isTupleResult: false),
          ]
        }
        if instruction.name == "try_apply" {
          var text = instruction.text
          if let out, let normal = silBetween(text + ",", ", normal ", ",") {
            resumptions += 1
            let label = "answer\(resumptions)"
            text = text.replacingOccurrences(of: ", normal \(normal)", with: ", normal \(label)")
            let isTaken = blocks.first { $0.label == normal }?.parameters.isEmpty == false
            let unit = 8_000_000 + resumptions
            var answer = SilBlock(label: label, parameters: [(9_000_000 + resumptions, "")])
            answer.instructions = deliver(out, [unit])
            answer.instructions.append(
              SilInstruction(
                results: [], name: "br", text: isTaken ? "\(normal)(%\(unit))" : normal,
                isTupleResult: false))
            answerBlocks.append(answer)
          }
          let hasErrorPlace =
            text.components(separatedBy: " : $").last?.components(separatedBy: " -> ").last?
            .contains("@error_indirect ") == true
          if hasErrorPlace, let failure = silBetween(text + ",", ", error ", ",") {
            let place = instruction.operands[out == nil ? 1 : 2]
            resumptions += 1
            let label = "answer\(resumptions)"
            text = text.replacingOccurrences(of: ", error \(failure)", with: ", error \(label)")
            var answer = SilBlock(label: label, parameters: [(9_000_000 + resumptions, "")])
            answer.instructions = [
              deliver(place, [])[0],
              SilInstruction(results: [], name: "br", text: failure, isTupleResult: false),
            ]
            answerBlocks.append(answer)
          }
          part.instructions.append(
            SilInstruction(results: [], name: "try_await", text: text, isTupleResult: false))
          continue
        }
        if let out {
          end("await", instruction.text, on: executor, reply: [9_000_001 + resumptions])
          part.instructions += deliver(out, instruction.results)
          continue
        }
        end("await", instruction.text, on: executor, reply: instruction.results)
      }
      parts.append(part)
    }
    return parts + answerBlocks
  }

  /// Whether the caller of an async function gives it the place for its result.
  private func returnsByAddress(_ instruction: SilInstruction) -> Bool {
    let result =
      instruction.text.components(separatedBy: " : $").last?
      .components(separatedBy: " -> ").last ?? ""
    return result.hasPrefix("@out ") || result.hasPrefix("(@out ")
  }

  func isAsyncCall(_ instruction: SilInstruction) -> Bool {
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

/// The child tasks. `held` has those that a function can still wait for or cancel, by number.
/// `loose` has the others, with how many of each there are, because nothing can tell two equal ones
/// apart. The names of the places where a loose task goes on come first in it, so that two tasks
/// with values of different types are never compared. `parent` is the task that cancels this one when
/// it is cancelled itself. While a task runs, `me` is its number, or 0 when it has none, `now` says
/// whether it is cancelled, `on` is the actor it runs on, and `born` has the tasks that it started.
///
/// A task can start on another thread before the code that started it cancels it. Its cancellation is
/// then late: until it arrives, the task runs as before, but not on the actor in `avoid`, where the
/// code that cancels it still runs.
let silTaskModule = #"""
  SilNoChildren == [held |-> <<>>, loose |-> <<>>, groups |-> <<>>, waits |-> <<>>, streams |-> <<>>]
  SilActive(silKids, silMe, silNow, silOn, silAvoid) ==
    [held |-> silKids.held, loose |-> silKids.loose, groups |-> silKids.groups, waits |-> silKids.waits, streams |-> silKids.streams, me |-> silMe, now |-> silNow, on |-> silOn, avoid |-> silAvoid, born |-> {}]
  SilRest(silKids) == [held |-> silKids.held, loose |-> silKids.loose, groups |-> silKids.groups, waits |-> silKids.waits, streams |-> silKids.streams]
  SilFirstFree(silUsed) == CHOOSE silId \in 1..(Cardinality(silUsed) + 1) :
    silId \notin silUsed /\ \A silOther \in 1..(silId - 1) : silOther \in silUsed
  SilFreeId(silKids) == SilFirstFree(DOMAIN silKids.held)
  SilSpawn(silKids, silFrame, silIsStructured, silGroup) ==
    LET new == SilFreeId(silKids)
        cancel == IF ~silIsStructured THEN "no" ELSE IF silKids.now \/ (silGroup # 0 /\ silKids.groups[silGroup]) THEN "yes" ELSE IF silKids.avoid # 0 THEN "late" ELSE "no"
    IN
    [silKids EXCEPT !.born = @ \cup {new}, !.held = TLCEval([silId \in DOMAIN silKids.held \cup {new} |->
      IF silId = new
      THEN [stack |-> <<silFrame>>, reply |-> 0, didReturn |-> TRUE, cancel |-> cancel,
            avoid |-> IF cancel = "late" THEN silKids.avoid ELSE 0,
            parent |-> IF silIsStructured THEN silKids.me ELSE 0, group |-> silGroup]
      ELSE silKids.held[silId]])]
  SilLoose(silStack, silReply, silIsCancelled) ==
    <<TLCEval([silI \in 1..Len(silStack) |-> silStack[silI].pc]), silStack, silReply, silIsCancelled>>
  SilLooseAdd(silBag, silTask) ==
    TLCEval([silItem \in DOMAIN silBag \cup {silTask} |->
      (IF silItem \in DOMAIN silBag THEN silBag[silItem] ELSE 0) + (IF silItem = silTask THEN 1 ELSE 0)])
  SilLooseTake(silBag, silTask) ==
    IF silBag[silTask] > 1 THEN [silBag EXCEPT ![silTask] = @ - 1]
    ELSE TLCEval([silItem \in DOMAIN silBag \ {silTask} |-> silBag[silItem]])
  SilRelease(silKids, silId) ==
    LET task == silKids.held[silId] IN
    IF task.stack # <<>> /\ task.cancel = "late" THEN silKids ELSE
    [silKids EXCEPT
      !.held = TLCEval([silOther \in DOMAIN @ \ {silId} |->
        [@[silOther] EXCEPT !.parent = IF @ = silId THEN 0 ELSE @]]),
      !.loose = IF task.stack = <<>> THEN @
                ELSE SilLooseAdd(@, SilLoose(task.stack, task.reply, task.cancel = "yes"))]
  RECURSIVE SilFamily(_, _)
  SilFamily(silHeld, silIds) ==
    LET more == {silId \in DOMAIN silHeld \ silIds : silHeld[silId].parent \in silIds} IN
    IF more = {} THEN silIds ELSE SilFamily(silHeld, silIds \cup more)
  SilCancelled(silHeld, silIds) ==
    TLCEval([silOther \in DOMAIN silHeld |->
      IF silOther \in silIds /\ silHeld[silOther].stack # <<>> THEN [silHeld[silOther] EXCEPT !.cancel = "yes", !.avoid = 0] ELSE silHeld[silOther]])
  SilIsActor(silOn) == silOn > 0 \/ silOn = -1
  SilStopReading(silKids, silIds) ==
    LET read == {silS \in 1..Len(silKids.streams) : \E silId \in silIds :
          LET stack == silKids.held[silId].stack IN
          stack # <<>> /\ (IF "stream" \in DOMAIN Head(stack) THEN Head(stack).stream = silS ELSE FALSE)}
    IN IF read = {} THEN silKids
       ELSE [silKids EXCEPT !.streams = [silS \in 1..Len(@) |-> IF silS \in read THEN [@[silS] EXCEPT !.isOpen = FALSE] ELSE @[silS]]]
  SilCancel(silKids, silId) ==
    IF silKids.held[silId].stack = <<>> THEN silKids
    ELSE IF silId \in silKids.born /\ silKids.held[silId].cancel = "no"
    THEN [silKids EXCEPT !.held[silId].cancel = "late", !.held[silId].avoid = IF silKids.on \in {-3, -2} THEN 0 ELSE silKids.on]
    ELSE LET ids == SilFamily(silKids.held, {silId}) IN
      [SilStopReading(silKids, ids) EXCEPT !.held = SilCancelled(@, ids), !.now = @ \/ silKids.me \in ids]
  SilArrive(silKids, silId) ==
    LET ids == SilFamily(silKids.held, {silId}) IN
    [SilStopReading(silKids, ids) EXCEPT !.held = SilCancelled(@, ids)]
  SilLate(silKids) == {silId \in DOMAIN silKids.held : silKids.held[silId].stack # <<>> /\ silKids.held[silId].cancel = "late"}
  SilMembers(silKids, silGroup) == {silId \in DOMAIN silKids.held : silKids.held[silId].group = silGroup}
  SilHasEnded(silKids, silGroup) == \A silId \in SilMembers(silKids, silGroup) : silKids.held[silId].stack = <<>>
  SilOpenGroup(silKids) == [silKids EXCEPT !.groups = TLCEval(
    [silId \in DOMAIN @ \cup {SilFirstFree(DOMAIN @)} |-> IF silId \in DOMAIN @ THEN @[silId] ELSE FALSE])]
  SilDrop(silKids, silIds) == [silKids EXCEPT !.held = TLCEval([silId \in DOMAIN @ \ silIds |-> @[silId]])]
  SilCloseGroup(silKids, silGroup) ==
    [SilDrop(silKids, SilMembers(silKids, silGroup)) EXCEPT !.groups = TLCEval([silId \in DOMAIN @ \ {silGroup} |-> @[silId]])]
  RECURSIVE SilCancelAll(_, _)
  SilCancelAll(silKids, silIds) ==
    IF silIds = {} THEN silKids
    ELSE LET one == CHOOSE silId \in silIds : \A silOther \in silIds : silId <= silOther
         IN SilCancelAll(SilCancel(silKids, one), silIds \ {one})
  SilCancelGroup(silKids, silGroup) ==
    [SilCancelAll(silKids, SilMembers(silKids, silGroup)) EXCEPT !.groups[silGroup] = TRUE]
  SilGroupFrames(silGroup) == <<[pc |-> "SilGroupEnd", live |-> <<silGroup>>, on |-> -2, err |-> [pc |-> "SilGroupFail", live |-> <<silGroup>>]]>>
  SilLeaveGroup(silKind, silGroup, silReply, silKids) ==
    [k |-> "await", kids |-> silKids,
     r |-> <<[pc |-> "SilGroupEnded", live |-> <<silKind, silGroup, silReply>>, on |-> -2, all |-> silGroup]>>]
  SilResumeGroup(silFrame, silReply, silKids) ==
    IF silFrame.pc = "SilGroupEnd" THEN SilLeaveGroup("ret", silFrame.live[1], silReply, silKids)
    ELSE IF silFrame.pc = "SilGroupFail"
    THEN SilLeaveGroup("throw", silFrame.live[1], silReply, SilCancelGroup(silKids, silFrame.live[1]))
    ELSE [k |-> silFrame.live[1], r |-> silFrame.live[3], kids |-> SilCloseGroup(silKids, silFrame.live[2])]
  SilOpenStream(silKids) == [silKids EXCEPT !.streams = Append(@, [items |-> <<>>, isOpen |-> TRUE, error |-> <<>>])]
  SilYield(silKids, silStream, silValue) ==
    IF ~silKids.streams[silStream].isOpen THEN silKids
    ELSE IF Len(silKids.streams[silStream].items) >= 10
    THEN Assert(FALSE, "tla-swift can't model more than 10 values that wait in an AsyncStream")
    ELSE [silKids EXCEPT !.streams[silStream].items = Append(@, silValue)]
  SilFinish(silKids, silStream, silError) ==
    IF silKids.streams[silStream].isOpen
    THEN [silKids EXCEPT !.streams[silStream].isOpen = FALSE, !.streams[silStream].error = silError] ELSE silKids
  SilCanRead(silStream) == silStream.items # <<>> \/ ~silStream.isOpen
  SilHasError(silStream) == silStream.items = <<>> /\ silStream.error # <<>>
  SilRead(silStream) == IF silStream.items = <<>> THEN [t |-> "none"] ELSE [t |-> "some", v |-> Head(silStream.items)]
  SilAdvance(silKids, silStream) ==
    [silKids EXCEPT !.streams[silStream] =
      IF @.items # <<>> THEN [@ EXCEPT !.items = Tail(@)] ELSE [@ EXCEPT !.error = <<>>]]
  SilOpenWait(silKids) == [silKids EXCEPT !.waits = Append(@, [isOpen |-> TRUE, didReturn |-> TRUE, reply |-> 0])]
  SilEndWait(silKids, silWait, silDidReturn, silReply) ==
    [silKids EXCEPT !.waits[silWait] = [isOpen |-> FALSE, didReturn |-> silDidReturn, reply |-> silReply]]
  SilCancellationError == [t |-> "CancellationError", v |-> 0]
  """#

struct SilAsync {
  private var continuations: [(pc: String, call: String)] = []
  private var callees: [String: Set<String>] = [:]
  var childResults: [String: String] = [:]
  /// Whether some function starts, awaits or cancels a task, or asks whether one is cancelled.
  var hasChildren = false
  var hasGroups = false
  var hasContinuations = false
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
    let asleep =
      hasChildren
      ? """
      SilAsleep(silFrames, silIsCancelled) ==
        [silI \\in 1..Len(silFrames) |->
          IF silI = 1 /\\ "sleep" \\in DOMAIN silFrames[1] /\\ silIsCancelled
          THEN [silFrames[1] EXCEPT !.sleep = "cancelled"] ELSE silFrames[silI]]


      """ : ""
    let groups =
      hasGroups
      ? "IF silFrame.pc \\in {\"SilGroupEnd\", \"SilGroupFail\", \"SilGroupEnded\"} THEN SilResumeGroup(silFrame, silReply, silKids) ELSE\n  "
      : ""
    let here = hasChildren ? "[silKids EXCEPT !.on = silOn]" : "silKids"
    // Code can't enter the actor on which the code that cancels it still runs.
    let isAvoided = hasChildren ? "~(on = kids.avoid /\\ on # 0) /\\ " : ""
    return asleep + """
      SilResume(silFrame, silReply, silKids, silG, silH) ==
        \(groups)\(dispatch)
        Assert(FALSE, "tla-swift can't model an unknown suspension point")

      SilIsFree(silStack) ==
        silStack # <<>> /\\ Head(silStack).on = \(SilPlace.apart)
          /\\ DOMAIN Head(silStack) \\cap {"wait", "sleep", "group", "all", "continuation", "stream"} = {}

      SilIdle == [stack |-> <<>>, reply |-> 0]

      RECURSIVE SilThen(_, _, _, _, _, _)
      SilRun(silStack, silReply, silOn, silKids, silG, silH) ==
        SilThen(SilResume(Head(silStack), silReply, \(here), silG, silH), Tail(silStack), silOn, \(here), silG, silH)

      SilThen(silDone, silRest, silOn, silKids, silG, silH) ==
        LET kids == IF "kids" \\in DOMAIN silDone THEN silDone.kids ELSE silKids
            g == IF "g" \\in DOMAIN silDone THEN silDone.g ELSE silG
            h == IF "h" \\in DOMAIN silDone THEN silDone.h ELSE silH
            stop(k, stack, reply) == [k |-> k, stack |-> stack, reply |-> reply, kids |-> kids, g |-> g, h |-> h\(hasChildren ? ", hasStarted |-> kids.born # {}" : "")]
            enter(stack, reply) ==
              LET on == Head(stack).on
                  isApart == on = \(SilPlace.apart) \\/ "apart" \\in DOMAIN Head(stack)
                  next == IF on \\in {\(SilPlace.same), silOn} \\/ (isApart /\\ silOn = \(SilPlace.apart)) THEN silOn
                          ELSE IF isApart THEN \(SilPlace.anywhere) ELSE on
              IN
              IF on = \(SilPlace.same) \\/ isApart \\/ (\(isAvoided)(silOn = \(SilPlace.apart) \\/ (on = silOn /\\ on # \(SilPlace.anywhere))))
              THEN SilRun(stack, reply, next, kids, g, h)
              ELSE stop("await", stack, reply)
            wait(stack) ==
              IF SilIsFree(stack) THEN SilRun(stack, 0, \(SilPlace.anywhere), kids, g, h) ELSE stop("await", stack, 0)
        IN
        IF silDone.k = "go" THEN enter(silDone.r \\o silRest, 0)
        ELSE IF silDone.k = "await" THEN
          wait([\(hasChildren ? "SilAsleep(silDone.r, kids.now)" : "silDone.r") EXCEPT ![1].on = IF @ = \(SilPlace.same) THEN silOn ELSE @] \\o silRest)
        ELSE IF silDone.k \\notin {"ret", "throw"} THEN stop(SilTrap(silDone.r).k, <<>>, 0)
        ELSE IF silRest = <<>> THEN stop(silDone.k, <<>>, silDone.r)
        ELSE IF silDone.k = "ret" THEN enter(silRest, silDone.r)
        ELSE LET top == Head(silRest) IN
          enter(<<[pc |-> top.err.pc, live |-> top.err.live, on |-> top.on]>> \\o Tail(silRest), silDone.r)

      SilTask(silNext) == [stack |-> silNext.stack, reply |-> IF silNext.stack = <<>> THEN 0 ELSE silNext.reply]
      """
      + (hasChildren
        ? """


        SilWays(silStack, silIsCancelled, silAvoid, silKids) ==
          LET first == Head(silStack) IN
          IF silAvoid # 0 /\\ first.on = silAvoid THEN {}
          ELSE IF "wait" \\in DOMAIN first THEN IF silKids.held[first.wait].stack = <<>> THEN {0} ELSE {}
          ELSE IF "sleep" \\in DOMAIN first
            THEN IF first.sleep = "cancelled" THEN {1} ELSE IF silIsCancelled THEN {0, 1} ELSE {0}
            ELSE IF "stream" \\in DOMAIN first THEN IF SilCanRead(silKids.streams[first.stream]) THEN {0} ELSE {}
            ELSE IF "continuation" \\in DOMAIN first THEN IF silKids.waits[first.continuation].isOpen THEN {} ELSE {0}
            ELSE IF "group" \\in DOMAIN first
            THEN IF SilMembers(silKids, first.group) = {} THEN {0} ELSE {silId \\in SilMembers(silKids, first.group) : silKids.held[silId].stack = <<>>}
            ELSE IF "all" \\in DOMAIN first
            THEN IF ~SilHasEnded(silKids, first.all) THEN {}
                 ELSE LET failed == {silId \\in SilMembers(silKids, first.all) : ~silKids.held[silId].didReturn}
                      IN IF "err" \\notin DOMAIN first \\/ failed = {} THEN {0} ELSE failed
            ELSE {0}

        SilGoOn(silWay, silStack, silReply, silKids, silG, silH) ==
            LET first == Head(silStack)
                failed == <<[pc |-> first.err.pc, live |-> first.err.live, on |-> first.on]>> \\o Tail(silStack)
                child == silKids.held[silWay]
            IN
            IF silWay = -1 THEN SilRun(silStack, silReply, \(SilPlace.anywhere), silKids, silG, silH)
            ELSE IF "stream" \\in DOMAIN first
            THEN LET stream == silKids.streams[first.stream]
                     kids == SilAdvance(silKids, first.stream)
                 IN IF SilHasError(stream) THEN SilRun(failed, stream.error[1], first.on, kids, silG, silH)
                    ELSE SilRun(silStack, SilRead(stream), first.on, kids, silG, silH)
            ELSE IF "continuation" \\in DOMAIN first
            THEN LET wait == silKids.waits[first.continuation]
                     kids == [silKids EXCEPT !.waits[first.continuation].reply = 0]
                 IN SilRun(IF wait.didReturn THEN silStack ELSE failed, wait.reply, first.on, kids, silG, silH)
            ELSE IF "group" \\in DOMAIN first
            THEN IF silWay = 0 THEN SilRun(silStack, [t |-> "none"], first.on, silKids, silG, silH)
            ELSE IF child.didReturn
                 THEN SilRun(silStack, [t |-> "some", v |-> child.reply], first.on, SilDrop(silKids, {silWay}), silG, silH)
                 ELSE SilRun(failed, child.reply, first.on, SilDrop(silKids, {silWay}), silG, silH)
            ELSE IF "all" \\in DOMAIN first /\\ first.pc # "SilGroupEnded"
            THEN LET kids == SilDrop(silKids, SilMembers(silKids, first.all)) IN
                 IF silWay = 0 THEN SilRun(silStack, 0, first.on, kids, silG, silH)
                 ELSE SilRun(failed, child.reply, first.on, kids, silG, silH)
            ELSE IF silWay = 0 THEN SilRun(silStack, silReply, first.on, silKids, silG, silH)
            ELSE SilRun(failed, SilCancellationError, first.on, silKids, silG, silH)

        SilRunHeld(silWay, silId, silKids, silG, silH) ==
          LET task == silKids.held[silId]
              next == SilGoOn(silWay, task.stack, task.reply, SilActive(silKids, silId, task.cancel = "yes", 0, task.avoid), silG, silH)
          IN [next EXCEPT !.kids = SilRest([@ EXCEPT !.held[silId] =
               [stack |-> next.stack, reply |-> next.reply, didReturn |-> next.k # "throw",
                cancel |-> IF next.stack = <<>> THEN "no" ELSE @.cancel,
                avoid |-> IF next.stack = <<>> THEN 0 ELSE @.avoid, parent |-> IF next.stack = <<>> THEN 0 ELSE @.parent, group |-> @.group]])]

        SilRunLoose(silWay, silTask, silKids, silG, silH) ==
          LET others == SilActive([silKids EXCEPT !.loose = SilLooseTake(@, silTask)], 0, silTask[4], 0, 0)
              next == SilGoOn(silWay, silTask[2], silTask[3], others, silG, silH)
          IN [next EXCEPT !.kids = SilRest([@ EXCEPT
               !.loose = IF next.stack = <<>> THEN @ ELSE SilLooseAdd(@, SilLoose(next.stack, next.reply, silTask[4]))])]

        RECURSIVE SilForward(_)
        SilForward(silRun) ==
          LET held == {silI \\in DOMAIN silRun.kids.held : SilIsFree(silRun.kids.held[silI].stack)}
              loose == {silTask \\in DOMAIN silRun.kids.loose : SilIsFree(silTask[2])}
              with(next) == SilForward([silRun EXCEPT !.k = IF next.k = "skip" THEN "skip" ELSE @, !.kids = next.kids])
          IN
          IF silRun.k = "skip" \\/ ~silRun.hasStarted \\/ (held = {} /\\ loose = {}) THEN silRun
          ELSE IF held # {} THEN with(SilRunHeld(-1, CHOOSE silI \\in held : \\A silJ \\in held : silI <= silJ, silRun.kids, silRun.g, silRun.h))
          ELSE with(SilRunLoose(-1, CHOOSE silTask \\in loose : TRUE, silRun.kids, silRun.g, silRun.h))
        """
        : "")
  }
}

struct SilSchedule {
  let hasChildren: Bool
  /// The most calls of each async function at the same time.
  let slots: Int
  /// The most calls in all, or nil when a rule about the future needs every one.
  let starts: Int?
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

  private var canStart: String { starts.map { "SilStarted < \($0)" } ?? "TRUE" }
  private var started: String {
    "SilStarted' = SilStarted" + (starts == nil ? "" : " + 1")
  }
  /// The steps in which code of the program runs.
  private(set) var calls: [SilSearchedCall] = []
  /// The steps that Swift takes on its own once a call has started.
  private(set) var continuing: [String] = []

  private func join(_ updates: [String]) -> String { updates.joined(separator: "\n     /\\ ") }

  /// Adds the step in which any child task goes on.
  mutating func addChildren(updates: [String], unchanged: [String]) {
    let kept = ["SilStarted' = SilStarted", "SilTasks' = SilTasks"]
    let updates = updates + kept + ["SilChildren' = next.kids"] + observe()
    definitions.append(
      """
      SilHeldChild(i) ==
        /\\ SilChildren.held[i].stack # <<>>
        /\\ \\E way \\in SilWays(SilChildren.held[i].stack, SilChildren.held[i].cancel = "yes", SilChildren.held[i].avoid, SilChildren) :
           LET next == SilForward(SilRunHeld(way, i, SilChildren, \(memory))) IN
           /\\ next.k # "skip"
           /\\ \(join(updates))
      """)
    definitions.append(
      """
      SilLooseChild(task) ==
        /\\ \\E way \\in SilWays(task[2], task[4], 0, SilChildren) :
           LET next == SilForward(SilRunLoose(way, task, SilChildren, \(memory))) IN
           /\\ next.k # "skip"
           /\\ \(join(updates))
      """)
    definitions.append(
      """
      SilRunChild ==
        \\/ \\E i \\in DOMAIN SilChildren.held : SilHeldChild(i)
        \\/ \\E task \\in DOMAIN SilChildren.loose : SilLooseChild(task)
      """)
    let same =
      unchanged.map { "\($0)' = \($0)" } + kept + ["SilChildren' = SilArrive(SilChildren, i)"]
      + observe()
    definitions.append(
      """
      SilCancelChild ==
        \\E i \\in SilLate(SilChildren) :
           /\\ \(join(same))
      """)
    labels["SilCancelChild"] = "cancellation reaches a child task"
    steps += ["SilRunChild", "SilCancelChild"]
    for head in ["SilHeldChild(i)", "SilLooseChild(task)"] {
      calls.append(
        SilSearchedCall(SilCallText(text: "a task that the program started"), head: head))
    }
    continuing += ["SilRunChild", "SilCancelChild"]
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
      "IF silCall[1] = \"\(name)\" THEN LET done == \(call) IN IF done.k = \"skip\" THEN {} ELSE SilEnds(SilThen(done, <<>>, \(executor), \(hasChildren ? "SilActive(SilNoChildren, 0, FALSE, \(executor), 0)" : "0"), silG, silH)) ELSE"
    )
  }
  private func children(on place: String) -> String {
    hasChildren ? "SilActive(SilChildren, 0, FALSE, \(place), 0)" : "0"
  }

  /// Adds a function that runs from start to end, whatever else is waiting.
  mutating func addCall(
    _ name: String, _ action: SilAction, names: [String], arguments: String, quantify: String,
    condition: String?, call: String, alone: String, updates: [String]
  ) {
    let invocation = call
    addAlone(name, alone, SilPlace.anywhere)
    var updates = updates + [started, "SilTasks' = SilTasks"]
    if hasChildren {
      updates.append(
        "SilChildren' = IF \"kids\" \\in DOMAIN done THEN SilForward([k |-> done.k, hasStarted |-> TRUE, kids |-> SilRest(done.kids), g |-> 0, h |-> 0]).kids ELSE SilChildren"
      )
    }
    let call = identity(name, 0, arguments)
    updates += observe(started: "{\(call)}", returned: "{<<\(call), <<done.k, done.r>>>>}")
    definitions.append(
      """
      \(name)\(arguments) ==
        /\\ \(join([canStart] + (condition.map { [$0] } ?? [])))
        /\\ LET done == \(invocation) IN
           /\\ \(join(updates))
      """)
    steps.append(quantify + name + arguments)
    calls.append(
      SilSearchedCall(
        describeCall(action), head: name + arguments, names: names,
        step: quantify + name + arguments))
  }

  /// How a reader names the steps of a call.
  func labels(_ name: String, _ slot: Int) -> [(key: String, label: String)] {
    ["starts", "resumes"].map {
      ("\(name)_call\(slot)_\($0)", "\(name) (call \(slot)) \($0)")
    }
  }

  /// The step that starts an async function in any slot.
  func starts(_ name: String, _ arguments: String) -> String {
    (1...slots).map { "\(name)_call\($0)_starts\(arguments)" }.joined(separator: " \\/ ")
  }

  /// Adds an async function. `executor` is what its first piece of code runs on.
  mutating func addTask(
    _ name: String, _ action: SilAction, names variables: [String], arguments: String,
    quantify: String, condition: String?, call: String, executor: String, alone: String,
    updates: [String]
  ) {
    names.append(name)
    addAlone(name, alone, executor)
    let updates = updates + (hasChildren ? ["SilChildren' = SilRest(next.kids)"] : [])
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
          /\\ \(canStart) /\\ \(condition.map { "\($0) /\\ " } ?? "")\(earlier)\(task).stack = <<>>
          /\\ LET done == \(call)
                 next == \(hasChildren ? "SilForward" : "")(SilThen(done, <<>>, \(executor), \(children(on: executor)), \(memory)))
             IN
             /\\ done.k # "skip"
             /\\ next.k # "skip"
             /\\ \(join(updates + [started, change] + begun))
        """)
      steps.append(quantify + start + arguments)
      calls.append(
        SilSearchedCall(
          describeCall(action), head: start + arguments, names: variables,
          step: quantify + start + arguments))
      let resume = "\(name)_call\(slot)_resumes"
      let run =
        hasChildren
        ? "\\E way \\in SilWays(\(task).stack, FALSE, 0, SilChildren) :\n     LET next == SilForward(SilGoOn(way, \(task).stack, \(task).reply, \(children(on: "0")), \(memory))) IN"
        : "LET next == SilRun(\(task).stack, \(task).reply, Head(\(task).stack).on, 0, \(memory)) IN"
      definitions.append(
        """
        \(resume) ==
          /\\ \(task).stack # <<>>
          /\\ \(run)
             /\\ next.k # "skip"
             /\\ \(join(updates + ["SilStarted' = SilStarted", change] + resumed))
        """)
      steps.append(resume)
      calls.append(
        SilSearchedCall(SilCallText(text: "\(action.label) after an await"), head: resume))
      continuing.append(resume)
    }
  }
}
