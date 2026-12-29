/// tla-ts src/tlc/tlc-operators.ts, lines 1-320
import Foundation

protocol TlcRegisterKey: Hashable {
  var tlcRegisterValue: Value { get }
}

extension Int: TlcRegisterKey {
  var tlcRegisterValue: Value { .number(self) }
}

extension String: TlcRegisterKey {
  var tlcRegisterValue: Value { .string(TlaString.get(self)) }
}

extension ValueIdentity: TlcRegisterKey {
  var tlcRegisterValue: Value { value }
}

private func formatCalendarVersion(_ date: Date) -> String {
  var calendar = Calendar(identifier: .iso8601)
  calendar.timeZone = .gmt
  let year = calendar.component(.year, from: date)
  return
    "\(calendar.component(.era, from: date) == 0 ? 1 - year : year).\(zeroPad(calendar.component(.month, from: date))).\(zeroPad(calendar.component(.day, from: date))).\(zeroPad(calendar.component(.hour, from: date)))\(zeroPad(calendar.component(.minute, from: date)))\(zeroPad(calendar.component(.second, from: date)))"
}

// Deviation from TLC: IdThread#getLocalValues sizes its copy by idx + 1, which overflows for register 2147483647, so TLCGet("all") drops that register.
func getRegisterFunction<Key: TlcRegisterKey>(_ workerRegisters: [OrderedMap<Key, Value>]) throws
  -> FunctionValue
{
  guard let first = getItem(workerRegisters, 0) else {
    throw TlaError("Cannot read properties of undefined (reading 'keys')")
  }
  return try createFunction(
    first.entries.map { entry in
      let key = entry.key
      return (
        key.tlcRegisterValue,
        .object(
          createTuple(
            ValueArray(
              try workerRegisters.map { registers in
                let value = registers.get(key)
                // Deviation from TLC: AbstractChecker#getAllValues and Simulator#getAllValues put null in the tuple of a worker that never set the first worker's register, which TLC's operators then crash on or compare unequal.
                guard let value else {
                  let text =
                    switch key.tlcRegisterValue {
                    case .boolean(let key): String(key)
                    case .number(let key): String(key)
                    case .string(let key): key.text
                    case .object: "[object Object]"
                    }
                  throw TlaModuleError("TLCGet(\(text)) was undefined.")
                }
                return value
              })))
      )
    }
  )
}

private func getWorkers(_ runtime: CheckerRuntime) -> [any WorkerRegisters] {
  (0..<max(0, runtime.workers)).map { index in
    index == 0 ? runtime : (runtime.idleWorker ?? runtime)
  }
}

nonisolated(unsafe) private let checkerKeys = OrderedSet([
  "diameter",
  "generated",
  "distinct",
  "queue",
  "stats",
  "config",
  "all",
  "all:named",
])
nonisolated(unsafe) private let tlc174Keys = OrderedSet([
  "diameter", "distinct", "queue", "duration", "level",
])
nonisolated(unsafe) private let checkerKeys174 = OrderedSet([
  "diameter", "distinct", "queue", "level",
])

func getCheckerConfigStrings(_ seed: Int64) -> [String] {
  [
    "bfs",
    String(seed),
    String(Int64(bitPattern: getFingerprintPolynomial())),
  ]
}

private func getRuntimeValue(_ runtime: CheckerRuntime, _ key: String, _ state: State?) throws
  -> Value
{
  let isUndefined =
    runtime.version == .v174
    ? !tlc174Keys.has(key) || (!runtime.isStarted && checkerKeys174.has(key))
    : (!runtime.isStarted || isBeforeChecker(state)) && checkerKeys.has(key)
  if isUndefined { throw TlaModuleError("TLCGet(\(key)) was undefined.") }
  let simulated = try runtime.getSimulationValue?(key, state)
  if let simulated { return simulated }
  let duration = Int(
    floor((floor(Date().timeIntervalSince1970 * 1000) - Double(runtime.startedAt)) / 1000))
  switch key {
  case "level":
    guard let state else { return .number(0) }
    return .number(
      state === unrollState
        ? 0 : state === emptyState || state === periodicState ? 1 : try runtime.getLevel(state))
  case "diameter":
    return .number(runtime.diameter)
  case "generated":
    return .number(runtime.generatedStates)
  case "distinct":
    return .number(runtime.distinctStates)
  case "queue":
    return .number(runtime.queueSize)
  case "duration":
    return .number(duration)
  case "stats":
    return .object(
      try createTlcRecord([
        (TlaString.get("queue"), .number(runtime.queueSize)),
        (TlaString.get("distinct"), .number(runtime.distinctStates)),
        (TlaString.get("initial"), .number(runtime.initialStates)),
        (TlaString.get("generated"), .number(runtime.generatedStates)),
        (TlaString.get("diameter"), .number(runtime.diameter)),
        (TlaString.get("duration"), .number(duration)),
        (TlaString.get("worker"), .number(0)),
      ]))
  case "config":
    return .object(
      try createTlcRecord([
        (TlaString.get("mode"), .string(TlaString.get("bfs"))),
        (TlaString.get("deadlock"), .boolean(runtime.checkDeadlock)),
        (TlaString.get("worker"), .number(runtime.workers)),
        (TlaString.get("seed"), .string(TlaString.get(String(runtime.seed)))),
        (
          TlaString.get("fingerprint"),
          .string(TlaString.get(String(Int64(bitPattern: getFingerprintPolynomial()))))
        ),
        (TlaString.get("install"), .string(TlaString.get("unknown"))),
      ]))
  case "revision":
    let now = Date()
    return .object(
      try createTlcRecord([
        (TlaString.get("count"), .number(0)),
        (TlaString.get("timestamp"), .number(Int(floor(now.timeIntervalSince1970)))),
        (
          TlaString.get("date"),
          .string(
            rankString(
              TlaString.get(
                "\(now.ISO8601Format().prefix(19)).\(Int(floor(now.timeIntervalSince1970 * 1000) - floor(now.timeIntervalSince1970) * 1000))Z"
              )))
        ),
        (TlaString.get("tag"), .string(TlaString.get("development"))),
        (
          TlaString.get("calver"),
          .string(
            rankString(
              TlaString.get(
                formatCalendarVersion(Date(timeIntervalSince1970: Double(runtime.startedAt) / 1000))
              )))
        ),
      ]))
  case "spec":
    return try runtime.getSpecification()
  case "action":
    return .object(try createActionRecord(nil))
  case "all":
    return .object(try getRegisterFunction(getWorkers(runtime).map { $0.registers }))
  case "all:named":
    return .object(try getRegisterFunction(getWorkers(runtime).map { try getNamedRegisters($0) }))
  default:
    break
  }
  if key.utf16.starts(with: namedRegisterPrefix.utf16) {
    let value = isBeforeChecker(state) ? nil : try getNamedRegisters(runtime).get(key)
    guard let value else { throw TlaModuleError("TLCGet(\(key)) was undefined.") }
    return value
  }
  if key.utf16.starts(with: "-D".utf16) {
    return .string(
      rankString(
        TlaString.get(
          runtime.properties.get(String(decoding: key.utf16.dropFirst(2), as: UTF16.self)) ?? key)))
  }
  throw TlaModuleError("TLCGet(\(key)) was undefined.")
}

private func getTlcValue(_ runtime: CheckerRuntime, _ key: Value, _ context: Context?) throws
  -> Value
{
  // Deviation from TLC: under -dfid, a register read or set before the search, as in ASSUME or Init, reaches a DFIDWorker that DFIDModelChecker hasn't created and throws a NullPointerException.
  if case .number(let key) = key, key >= 0 {
    let value = isBeforeChecker(context?.state) ? nil : runtime.registers.get(key)
    guard let value else { throw TlaModuleError("TLCGet(\(key)) was undefined.") }
    return value
  }
  guard case .string(let key) = key else {
    throw try TlaModuleError(
      "The argument of TLCGet should be a nonnegative integer, but instead it is:\n\(prettyPrint(try formatValue(key)))"
    )
  }
  return try getRuntimeValue(runtime, key.text, context?.state)
}

private func convertLikeTlcEval(_ value: Value) throws -> Value {
  guard case .object(let object) = value else { return value }
  switch object.kind {
  case .function:
    if object.asFunction.functionClass == nil { return value }
    let record = try toFunctionRecord(object)
    return .object(
      setCostModel(createSortedFunction(record.domain, record.range), object.asFunction.costModel))
  case .modelValue, .mixedSet, .infiniteSet, .sequenceSet:
    return value
  case .lazyFunction:
    return .object(try toFiniteFunction(value))
  default:
    return .object(try toChargedFiniteSet(value))
  }
}

func createTlcOperators(_ print: @escaping (String) throws -> Void, _ runtime: CheckerRuntime)
  -> [Builtin]
{
  [
    defineOperator("Print", 2) { args in
      _ = try print(
        formatNormalizedCopies([getValue(args, 0, "Print"), getValue(args, 1, "Print")])
          .map(prettyPrint)
          .joined(separator: "  "))
      return try getValue(args, 1, "Print")
    },
    defineOperator("PrintT", 1) { args in
      _ = try print(
        prettyPrintT(formatNormalizedCopies([getValue(args, 0, "PrintT")])[0], runtime.hasUserFile))
      return .boolean(true)
    },
    defineOperator("Assert", 2) { args in
      if try getValue(args, 0, "Assert") !== .boolean(true) {
        let message = try getValue(args, 1, "Assert")
        throw try TlaAssertionError(
          "The first argument of Assert evaluated to FALSE; the second argument was:\n\(prettyPrint(try formatValue(message)))",
          message.isString)
      }
      return .boolean(true)
    },
    defineOperator("JavaTime", 0) { _ in
      .number(Int(floor(Date().timeIntervalSince1970)) & 0x7fff_ffff)
    },
    defineOperator(":>", 2) { args in
      .object(try createFunction([(getValue(args, 0, ":>"), getValue(args, 1, ":>"))]))
    },
    defineOperator("@@", 2) { args in
      let leftValue = try getValue(args, 0, "@@")
      let rightValue = try getValue(args, 1, "@@")
      let left =
        isFunctionValue(leftValue) ? try leftValue.object.map { try toFunctionRecord($0) } : nil
      let right =
        isFunctionValue(rightValue) ? try rightValue.object.map { try toFunctionRecord($0) } : nil
      guard let left else {
        throw try createModuleArgumentError("first", "@@", "function", leftValue)
      }
      guard let right else {
        throw try createModuleArgumentError("second", "@@", "function", rightValue)
      }
      return .object(try combineFunctions(left, right))
    },
    defineOperator("ToString", 1) { args in
      .string(rankString(TlaString.get(try formatSortingSets(getValue(args, 0, "ToString")))))
    },
    {
      let builtin = defineLazyOperator("TLCEval", 1) { args, context in
        let value = try convertLikeTlcEval(getThunk(args, 0, "TLCEval")())
        if context == nil { try normalizeDeeply(value) }
        return value
      }.copy()
      builtin.isStateLevel = false
      return builtin
    }(),
    defineOperator("Permutations", 1) { args in
      try createPermutationSet(
        getSetArgumentElements(getValue(args, 0, "Permutations"), "Permutations", "a finite set"),
        { domain, range in .object(createSortedFunction(domain, range)) })
    },
    defineHigherOrderOperator("SortSeq", 2) { args, _ in
      let sequence = try getValue(args, 0, "SortSeq")
      let elements = try getSequenceElements(sequence)
      guard let elements else {
        throw try createModuleArgumentError("first", "SortSeq", "natural number", sequence)
      }
      let `operator` = try getOperator(args, 1, "SortSeq")
      // TLC's SortSeq returns an empty TupleValue itself, which keeps the source the call stack replay gave it.
      if elements.length == 0 && getFunctionClass(sequence) == .tuple { return sequence }
      let precedes = { (left: Value, right: Value) throws -> Bool in
        let result = try `operator`.call([left, right])
        if case .boolean(let boolean) = result { return boolean }
        throw try createModuleArgumentError("second", "SortSeq", "boolean function", result)
      }
      let sorted = ValueArray(Array(elements.items.prefix(1)))
      for element in Array(elements.items.dropFirst(1)) {
        var position = sorted.length
        while try position > 0 && precedes(element, sorted[position - 1]) { position -= 1 }
        sorted.insert(element, at: position)
      }
      return .object(createTuple(sorted))
    },
    runtime.version == .v174
      ? overrideWithJava(
        {
          let builtin = defineStateOperator("TLCGet", 1) { args, context in
            try getTlcValue(runtime, getValue(args, 0, "TLCGet"), context)
          }.copy()
          builtin.isLevelConstant = true
          return builtin
        }(),
        "public static tlc2.value.impl.Value tlc2.module.TLC.TLCGet(tlc2.value.impl.Value)"
      )
      : overrideWithJava(
        defineLazyOperator("TLCGet", 1) { args, context in
          try getTlcValue(runtime, getThunk(args, 0, "TLCGet")(), context)
        },
        "public static tlc2.value.impl.Value tlc2.module.TLCGetSet.TLCGetEval(tlc2.tool.impl.Tool,tla2sany.semantic.ExprOrOpArgNode[],tlc2.util.Context,tlc2.tool.TLCState,tlc2.tool.TLCState,int,tlc2.tool.coverage.CostModel)"
      ),
    overrideWithJava(
      {
        let builtin = defineStateOperator("TLCSet", 2) { args, context in
          _ = try setTlcValue(
            runtime,
            getValue(args, 0, "TLCSet"),
            getValue(args, 1, "TLCSet"),
            context?.state)
          return .boolean(true)
        }.copy()
        builtin.isStateLevel = false
        return builtin
      }(),
      "public static tlc2.value.impl.Value tlc2.module.\(runtime.version == .v174 ? "TLC" : "TLCGetSet").TLCSet(tlc2.value.impl.Value,tlc2.value.impl.Value)"
    ),
    defineConstant("Any", .object(anySet)),
    defineOperator("RandomElement", 1) { args in
      try getRandomElement(getValue(args, 0, "RandomElement"), runtime.getRandom())
    },
  ]
}
