/// tla-ts src/cli/tlc-arguments.ts, lines 1-901
import Foundation

struct DumpArgument {
  var path: String
  var dotFormat: String?
}

private func getDumpPath(_ path: String, _ extension: String) -> String {
  path.utf8.suffix(`extension`.utf8.count).elementsEqual(`extension`.utf8)
    ? path : "\(path)\(`extension`)"
}

final class TlcArguments {
  var specs: [String]
  var configPath: String?
  var seed: Int?
  var aril: Int
  // The workers -workers asks for, or undefined, for TLC's one, or several for a large program.
  var workers: Int?
  var coverage: Double?
  var livenessCheck: LivenessCheck
  var dump: DumpArgument?
  var fingerprintIndex: Int?
  var maxSetSize: Int?
  var isLazyValueExpanded: Bool
  var isViewPrinted: Bool
  var isFramePrinted: Bool
  var isStrictThrows: Bool
  /** Fail where a TypeScript program's value is outside a type that its code writes. */
  var isTypeChecked: Bool
  /** The most calls of each function that a service runs at once, or undefined for the default. */
  var calls: Int?
  /** Print a GitHub Actions annotation for each export whose check fails. */
  var isGithub: Bool
  var isShared: Bool
  var metadir: String?
  var recoverDirectory: String?
  var isCheckpointRequested: Bool
  var mode: TlcMode
  var dfidDepth: Int?
  var traceDepth: Int
  var traceCount: Int?
  var scheduler: TlcScheduler
  var actionStatistics: ActionStatistics?
  var behaviorFile: String?
  var isTool: Bool
  var isContinued: Bool
  var isDeadlockChecked: Bool
  var isModuleDeadlockChecked: Bool
  var isWarningEnabled: Bool
  var isTraceSpecForced: Bool
  var isTraceSpecDisabled: Bool
  var isTraceBinaryDisabled: Bool
  var traceSpecPath: String?
  var isDiffTrace: Bool
  var suppressedCodes: [Int]
  var errorCodes: [Int]
  var userFile: String?
  var invariants: [RuntimeInvariantTemplate]
  var moduleOperators: [ModuleOperator]
  var communityTraceModules: [CommunityTraceModule]

  init(
    specs: [String], configPath: String?, seed: Int?, aril: Int, workers: Int?, coverage: Double?,
    livenessCheck: LivenessCheck, dump: DumpArgument?, fingerprintIndex: Int?, maxSetSize: Int?,
    isLazyValueExpanded: Bool, isViewPrinted: Bool, isFramePrinted: Bool, isStrictThrows: Bool,
    isTypeChecked: Bool, calls: Int?, isGithub: Bool, isShared: Bool, metadir: String?,
    recoverDirectory: String?, isCheckpointRequested: Bool, mode: TlcMode, dfidDepth: Int?,
    traceDepth: Int, traceCount: Int?, scheduler: TlcScheduler, actionStatistics: ActionStatistics?,
    behaviorFile: String?, isTool: Bool, isContinued: Bool, isDeadlockChecked: Bool,
    isModuleDeadlockChecked: Bool, isWarningEnabled: Bool, isTraceSpecForced: Bool,
    isTraceSpecDisabled: Bool, isTraceBinaryDisabled: Bool, traceSpecPath: String?,
    isDiffTrace: Bool,
    suppressedCodes: [Int], errorCodes: [Int], userFile: String?,
    invariants: [RuntimeInvariantTemplate], moduleOperators: [ModuleOperator],
    communityTraceModules: [CommunityTraceModule]
  ) {
    self.specs = specs
    self.configPath = configPath
    self.seed = seed
    self.aril = aril
    self.workers = workers
    self.coverage = coverage
    self.livenessCheck = livenessCheck
    self.dump = dump
    self.fingerprintIndex = fingerprintIndex
    self.maxSetSize = maxSetSize
    self.isLazyValueExpanded = isLazyValueExpanded
    self.isViewPrinted = isViewPrinted
    self.isFramePrinted = isFramePrinted
    self.isStrictThrows = isStrictThrows
    self.isTypeChecked = isTypeChecked
    self.calls = calls
    self.isGithub = isGithub
    self.isShared = isShared
    self.metadir = metadir
    self.recoverDirectory = recoverDirectory
    self.isCheckpointRequested = isCheckpointRequested
    self.mode = mode
    self.dfidDepth = dfidDepth
    self.traceDepth = traceDepth
    self.traceCount = traceCount
    self.scheduler = scheduler
    self.actionStatistics = actionStatistics
    self.behaviorFile = behaviorFile
    self.isTool = isTool
    self.isContinued = isContinued
    self.isDeadlockChecked = isDeadlockChecked
    self.isModuleDeadlockChecked = isModuleDeadlockChecked
    self.isWarningEnabled = isWarningEnabled
    self.isTraceSpecForced = isTraceSpecForced
    self.isTraceSpecDisabled = isTraceSpecDisabled
    self.isTraceBinaryDisabled = isTraceBinaryDisabled
    self.traceSpecPath = traceSpecPath
    self.isDiffTrace = isDiffTrace
    self.suppressedCodes = suppressedCodes
    self.errorCodes = errorCodes
    self.userFile = userFile
    self.invariants = invariants
    self.moduleOperators = moduleOperators
    self.communityTraceModules = communityTraceModules
  }
}

enum TlcMode: String {
  case modelCheck = "model-check"
  case simulate
  case generate
}

enum TlcScheduler: String {
  case random
  case rl
  case rlaction
}

struct SeededArguments {
  var specs: [String]
  var configPath: String?
  var seed: Int
  var aril: Int
  var workers: Int
  var coverage: Double?
  var livenessCheck: LivenessCheck
  var dump: DumpArgument?
  var fingerprintIndex: Int
  var maxSetSize: Int?
  var isLazyValueExpanded: Bool
  var isViewPrinted: Bool
  var isFramePrinted: Bool
  var isStrictThrows: Bool
  var isTypeChecked: Bool
  var calls: Int?
  var isGithub: Bool
  var isShared: Bool
  var metadir: String?
  var recoverDirectory: String?
  var isCheckpointRequested: Bool
  var mode: TlcMode
  var dfidDepth: Int?
  var traceDepth: Int
  var traceCount: Int?
  var scheduler: TlcScheduler
  var actionStatistics: ActionStatistics?
  var behaviorFile: String?
  var isTool: Bool
  var isContinued: Bool
  var isDeadlockChecked: Bool
  var isModuleDeadlockChecked: Bool
  var isWarningEnabled: Bool
  var isTraceSpecForced: Bool
  var isTraceSpecDisabled: Bool
  var isTraceBinaryDisabled: Bool
  var traceSpecPath: String?
  var isDiffTrace: Bool
  var suppressedCodes: [Int]
  var errorCodes: [Int]
  var userFile: String?
  var invariants: [RuntimeInvariantTemplate]
  var moduleOperators: [ModuleOperator]
  var communityTraceModules: [CommunityTraceModule]
  var hasWorkersOption: Bool
}

struct RuntimeInvariantTemplate {
  var modules: [String]
  var expression: String
}

struct TlcArgumentsError {
  let kind: TlcArgumentsErrorKind
  let error: String
  let isTool: Bool
}

enum TlcArgumentsErrorKind: String {
  case commandLine = "command-line"
  case uncaught
}

enum TlcArgumentsResult {
  case arguments(TlcArguments)
  case error(TlcArgumentsError)
  case usage
}

private final class MessageCodes {
  var tlc: [Int]
  var sany: [Int]

  init(_ tlc: [Int], _ sany: [Int]) {
    self.tlc = tlc
    self.sany = sany
  }
}

private let tlcArgumentsMaximumLong = Int.max

private let tlcMessageCodes = [
  [-123456, -123456],
  [-1, 0],
  [1000, 1003],
  [1005, 1005],
  [1101, 1102],
  [2000, 2001],
  [2100, 2149],
  [2154, 2274],
  [2279, 2287],
  [2300, 2301],
  [2400, 2405],
  [2501, 2502],
  [2772, 2780],
  [3000, 3002],
  [3100, 3114],
  [4000, 4002],
  [5001, 5007],
  [7000, 7010],
  [20000, 20000],
]

private let sanyErrorCodes = [
  [4003, 4005],
  [4200, 4206],
  [4220, 4224],
  [4240, 4247],
  [4260, 4262],
  [4270, 4275],
  [4290, 4294],
  [4310, 4315],
  [4330, 4337],
  [4350, 4357],
]

nonisolated(unsafe) private let sanyWarningCodes = OrderedMap<Int, String>([
  (key: 4800, value: "EXTENDED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY"),
  (key: 4801, value: "INSTANCED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY"),
  (key: 4802, value: "RECORD_CONSTRUCTOR_FIELD_NAME_CLASH"),
  (key: 4803, value: "PLUSCAL_ALGORITHM_AND_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION"),
  (key: 4804, value: "PLUSCAL_ALGORITHM_CHANGED_SINCE_LAST_TRANSLATION"),
  (key: 4805, value: "PLUSCAL_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION"),
])

private struct TraceFormat {
  let module: String
  let constant: String
  let operators: [(kind: ModuleOperatorKind, operator: String)]
  let communityModule: String?
}

struct CommunityTraceModule {
  var format: String
  var module: String
}

private func getDumpedTrace(
  _ module: String, _ operator: String, _ constant: String, _ communityModule: String?
) -> TraceFormat {
  TraceFormat(
    module: module,
    constant: constant,
    operators: [(kind: .postcondition, operator: `operator`)],
    communityModule: communityModule
  )
}

nonisolated(unsafe) private let dumpedTraces = OrderedMap<String, TraceFormat>([
  (key: "json", value: getDumpedTrace("_JsonTrace", "_JsonTrace", "_JsonTraceFile", nil)),
  (
    key: "tla",
    value: getDumpedTrace(
      "_TLAPlusCounterExample",
      "_TLAPlusCounterExample",
      "_TLAPlusCounterExampleFile",
      "IOUtils"
    )
  ),
  (key: "tlc", value: getDumpedTrace("_TLCTrace", "_TLCTrace", "_TLCTraceFile", nil)),
  (
    key: "tlcplain",
    value: getDumpedTrace("_TLCTracePlain", "_TLCTrace", "_TLCTraceFile", "IOUtils")
  ),
  (key: "tlcTESpec", value: getDumpedTrace("_TLCTESpec", "_TLCTrace", "_TLCTraceFile", "IOUtils")),
  (
    key: "tlcaction",
    value: getDumpedTrace("_TLCActionTrace", "_TLCTrace", "_TLCTraceFile", "IOUtils")
  ),
  (key: "dot", value: getDumpedTrace("_DotTrace", "_DotTrace", "_DotTraceFile", "GraphViz")),
  (key: "cbor", value: getDumpedTrace("_CBORTrace", "_CBORTrace", "_CBORTraceFile", "CBOR")),
])

private func getLoadedTrace(_ module: String, _ prefix: String) -> TraceFormat {
  TraceFormat(
    module: module,
    constant: "\(prefix)InputFile",
    operators: [
      (kind: .constraint, operator: "\(prefix)Constraint"),
      (kind: .view, operator: "\(prefix)View"),
    ],
    communityModule: nil
  )
}

nonisolated(unsafe) private let loadedTraces = OrderedMap<String, TraceFormat>([
  (key: "tlc", value: getLoadedTrace("_TLCTrace", "_TLCTrace")),
  (key: "json", value: getLoadedTrace("_JsonTrace", "_JsonTrace")),
])

private func isInRanges(_ ranges: [[Int]], _ code: Int) -> Bool {
  ranges.contains(where: { range in
    guard let lower = getItem(range, 0), code >= lower, let upper = getItem(range, 1) else {
      return false
    }
    return code <= upper
  })
}

private func splitLikeJava(_ text: String, _ separator: String) -> [String] {
  if text.isEmpty { return [text] }
  var parts = text.unicodeScalars.split(
    separator: separator.unicodeScalars, omittingEmptySubsequences: false
  ).map(String.init)
  while parts.last == "" { _ = parts.popLast() }
  return parts
}

private func getOverlap(_ suppressed: [Int], _ errors: [Int]) throws -> [Int] {
  try ArraySort.sort(OrderedSet(suppressed.filter { code in errors.contains(code) }).items) {
    left, right in
    left - right
  }
}

private func createDefaults() -> TlcArguments {
  TlcArguments(
    specs: [],
    configPath: nil,
    seed: nil,
    aril: 0,
    workers: nil,
    coverage: nil,
    livenessCheck: .default,
    dump: nil,
    fingerprintIndex: nil,
    maxSetSize: nil,
    isLazyValueExpanded: true,
    isViewPrinted: false,
    isFramePrinted: false,
    isStrictThrows: false,
    isTypeChecked: false,
    calls: nil,
    isGithub: false,
    isShared: false,
    metadir: nil,
    recoverDirectory: nil,
    isCheckpointRequested: false,
    mode: .modelCheck,
    dfidDepth: nil,
    traceDepth: 100,
    traceCount: nil,
    scheduler: .random,
    actionStatistics: nil,
    behaviorFile: nil,
    isTool: false,
    isContinued: false,
    isDeadlockChecked: true,
    isModuleDeadlockChecked: false,
    isWarningEnabled: true,
    isTraceSpecForced: false,
    isTraceSpecDisabled: false,
    isTraceBinaryDisabled: false,
    traceSpecPath: nil,
    isDiffTrace: false,
    suppressedCodes: [],
    errorCodes: [],
    userFile: nil,
    invariants: [],
    moduleOperators: [],
    communityTraceModules: []
  )
}

nonisolated(unsafe) private let switches = OrderedMap<String, (TlcArguments) -> Void>([
  (key: "-modelcheck", value: { _ in }),
  (
    key: "-difftrace",
    value: { parsed in
      parsed.isDiffTrace = true
    }
  ),
  (
    key: "-deadlock",
    value: { parsed in
      parsed.isDeadlockChecked = false
    }
  ),
  (
    key: "-checkDeadlock",
    value: { parsed in
      parsed.isModuleDeadlockChecked = true
    }
  ),
  (key: "-cleanup", value: { _ in }),
  (
    key: "-frame",
    value: { parsed in
      parsed.isFramePrinted = true
    }
  ),
  (
    key: "-strictThrows",
    value: { parsed in
      parsed.isStrictThrows = true
    }
  ),
  (
    key: "-checkTypes",
    value: { parsed in
      parsed.isTypeChecked = true
    }
  ),
  (
    key: "-github",
    value: { parsed in
      parsed.isGithub = true
    }
  ),
  (
    key: "-shared",
    value: { parsed in
      parsed.isShared = true
    }
  ),
  (
    key: "-nowarning",
    value: { parsed in
      parsed.isWarningEnabled = false
    }
  ),
  (key: "-gzip", value: { _ in }),
  (
    key: "-terse",
    value: { parsed in
      parsed.isLazyValueExpanded = false
    }
  ),
  (
    key: "-continue",
    value: { parsed in
      parsed.isContinued = true
    }
  ),
  (
    key: "-view",
    value: { parsed in
      parsed.isViewPrinted = true
    }
  ),
  (key: "-debug", value: { _ in }),
  (
    key: "-tool",
    value: { parsed in
      parsed.isTool = true
    }
  ),
])

private struct ArgumentEffects {
  let createFile: (String) throws -> Void
  let print: (String) throws -> Void
}

private struct ValueFlag {
  let missing: String
  let apply: (TlcArguments, String, ArgumentEffects) throws -> String?
}

private func applyInteger<Integer>(
  _ parse: @escaping (String) -> Integer?,
  _ malformed: String,
  _ apply: @escaping (TlcArguments, Integer, String) -> String?
) -> (TlcArguments, String) -> String? {
  { parsed, text in
    let value = parse(text)
    return if let value { apply(parsed, value, text) } else {
      "\(malformed) But encountered \(text)"
    }
  }
}

private func getIntervalFlag(
  _ name: String, _ missing: String, _ malformed: String,
  _ assign: @escaping (TlcArguments, Double) -> Void
) -> ValueFlag {
  let apply = applyInteger(
    { parseJavaInt(Array($0.utf16)) }, malformed,
    { parsed, minutes, _ in
      // TLC multiplies the minutes into an int of milliseconds.
      let milliseconds = Int32(truncatingIfNeeded: minutes) &* 60_000
      if milliseconds < 0 {
        return "Error: expect a nonnegative integer for -\(name) option."
      }
      assign(parsed, Double(milliseconds) / 60_000)
      return nil
    })
  return ValueFlag(missing: missing, apply: { parsed, text, _ in apply(parsed, text) })
}

nonisolated(unsafe) private let valueFlags = OrderedMap<String, ValueFlag>([
  (
    key: "-teSpecOutDir",
    value: ValueFlag(
      missing: "Error: expected a path for -teSpecOutDir option.",
      apply: { parsed, path, _ in
        parsed.traceSpecPath = path
        return nil
      }
    )
  ),
  (
    key: "-userFile",
    value: ValueFlag(
      missing: "Error: need to specify the full qualified file.",
      apply: { parsed, path, effects in
        do {
          try effects.createFile(path)
        } catch {
          if !(error is TlaFileError) { throw error }
          return "Error: Failed to create user output log file."
        }
        parsed.userFile = path
        return nil
      }
    )
  ),
  (
    key: "-lncheck",
    value: ValueFlag(
      missing: "Error: expect a strategy such as final for -lncheck option.",
      apply: { parsed, strategy, _ in
        let lowered = strategy.lowercased()
        parsed.livenessCheck =
          lowered == "off" ? .off : ["final", "seqfinal"].contains(lowered) ? .final : .default
        return nil
      }
    )
  ),
  (
    key: "-config",
    value: ValueFlag(
      missing: "Error: expect a file name for -config option.",
      apply: { parsed, path, _ in
        let name =
          path.utf8.suffix(4).elementsEqual(".cfg".utf8)
          ? String(path.unicodeScalars.dropLast(4)) : path
        parsed.configPath = name.utf8.suffix(4).elementsEqual(".tla".utf8) ? name : "\(name).cfg"
        return nil
      }
    )
  ),
  (
    key: "-coverage",
    value: getIntervalFlag(
      "coverage",
      "Error: coverage report interval required.",
      "Error: An integer for coverage report interval required.",
      { parsed, minutes in
        parsed.coverage = minutes
      }
    )
  ),
  (
    key: "-checkpoint",
    value: getIntervalFlag(
      "checkpoint",
      "Error: checkpoint interval required.",
      "Error: An integer for checkpoint interval is required.",
      { parsed, minutes in
        parsed.isCheckpointRequested = minutes > 0
      }
    )
  ),
  (
    key: "-depth",
    value: ValueFlag(
      missing: "Error: trace length required.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: An integer for trace length required.",
          { parsed, depth, _ in
            parsed.traceDepth = depth
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-seed",
    value: ValueFlag(
      missing: "Error: seed required.",
      apply: {
        let apply = applyInteger(
          { parseJavaLong(Array($0.utf16)) },
          "Error: An integer for seed required.",
          { parsed, seed, _ in
            parsed.seed = seed
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-aril",
    value: ValueFlag(
      missing: "Error: aril required.",
      apply: {
        let apply = applyInteger(
          { parseJavaLong(Array($0.utf16)) },
          "Error: An integer for aril required.",
          { parsed, aril, _ in
            parsed.aril = aril
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-maxSetSize",
    value: ValueFlag(
      missing: "Error: maxSetSize required.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: An integer for maxSetSize required.",
          { parsed, bound, text in
            if bound < 1 {
              return
                "Error: Value in interval [0, \(maximumInteger)] for maxSetSize required. But encountered \(text)"
            }
            parsed.maxSetSize = bound
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-calls",
    value: ValueFlag(
      missing: "Error: expect a positive integer for -calls option.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: expect a positive integer for -calls option.",
          { parsed, calls, text in
            if calls < 1 {
              return "Error: expect a positive integer for -calls option. But encountered \(text)"
            }
            parsed.calls = calls
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-recover",
    value: ValueFlag(
      missing: "Error: need to specify the metadata directory for recovery.",
      apply: { parsed, directory, _ in
        parsed.recoverDirectory = directory
        return nil
      }
    )
  ),
  (
    key: "-metadir",
    value: ValueFlag(
      missing: "Error: need to specify the metadata directory.",
      apply: { parsed, directory, _ in
        parsed.metadir = directory
        return nil
      }
    )
  ),
  (
    key: "-workers",
    value: ValueFlag(
      missing: "Error: expect an integer or 'auto' for -workers option.",
      apply: { parsed, text, _ in
        let count =
          String(decoding: trimJava(Array(text.utf16)), as: UTF16.self).lowercased() == "auto"
          ? ProcessInfo.processInfo.activeProcessorCount : parseJavaInt(Array(text.utf16))
        guard let count else {
          return "Error: worker number or 'auto' required. But encountered \(text)"
        }
        if count < 1 { return "Error: at least one worker required." }
        parsed.workers = count
        return nil
      }
    )
  ),
  (
    key: "-dfid",
    value: ValueFlag(
      missing: "Error: expect a nonnegative integer for -dfid option.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: expect a nonnegative integer for -dfid option.",
          { parsed, depth, _ in
            if depth < 0 { return "Error: expect a nonnegative integer for -dfid option." }
            parsed.dfidDepth = depth
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-fp",
    value: ValueFlag(
      missing: "Error: expect an integer for -fp option.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: A number for -fp is required.",
          { parsed, index, _ in
            if index < 0 || index >= fingerprintPolynomialCount {
              return
                "Error: The number for -fp must be between 0 and \(fingerprintPolynomialCount - 1) (inclusive)."
            }
            parsed.fingerprintIndex = index
            return nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
  (
    key: "-fpmem",
    value: ValueFlag(
      missing: "Error: fpset memory size required.",
      apply: { _, text, effects in
        let size = parseJavaDouble(Array(text.utf16))
        guard let size, !(size < 0 || size.isNaN) else {
          return
            "Error: An positive integer or a fraction for fpset memory size/percentage required. But encountered \(text)"
        }
        if size > 1 {
          try effects.print(
            "Using -fpmem with an abolute memory value has been deprecated. Please allocate memory for the TLC process via the JVM mechanisms and use -fpmem to set the fraction to be used for fingerprint storage.\n"
          )
        }
        return nil
      }
    )
  ),
  (
    key: "-fpbits",
    value: ValueFlag(
      missing: "Error: fpbits required.",
      apply: {
        let apply = applyInteger(
          { parseJavaInt(Array($0.utf16)) },
          "Error: An integer for fpbits required.",
          { _, bits, text in
            bits < 0 || bits > 30
              ? "Error: Value in interval [0, 30] for fpbits required. But encountered \(text)"
              : nil
          }
        )
        return { parsed, text, _ in apply(parsed, text) }
      }()
    )
  ),
])

private struct TraceFlag {
  let name: String
  let missing: String
  let formats: OrderedMap<String, TraceFormat>
}

nonisolated(unsafe) private let traceFlags = OrderedMap<String, TraceFlag>([
  (
    key: "-loadtrace",
    value: TraceFlag(
      name: "-loadTrace",
      missing: "Error: A format and a file name for loading traces required.",
      formats: loadedTraces
    )
  ),
  (
    key: "-dumptrace",
    value: TraceFlag(
      name: "-dumpTrace",
      missing: "Error: A format and a file name for dumping traces required.",
      formats: dumpedTraces
    )
  ),
])

private func parseArguments(_ args: [String], _ effects: ArgumentEffects) throws
  -> TlcArgumentsResult
{
  let parsed = createDefaults()
  var argumentIndex = 0
  let reject: (String) -> TlcArgumentsError = { error in
    TlcArgumentsError(kind: .commandLine, error: error, isTool: parsed.isTool)
  }
  let getMissing: () -> TlcArgumentsError = {
    TlcArgumentsError(
      kind: .uncaught,
      error:
        "java.lang.ArrayIndexOutOfBoundsException: Index \(args.count) out of bounds for length \(args.count)",
      isTool: parsed.isTool
    )
  }
  let suppressedCodes = MessageCodes([], [])
  let errorCodes = MessageCodes([], [])
  let peek = { getItem(args, argumentIndex) }
  let take = {
    defer { argumentIndex += 1 }
    return getItem(args, argumentIndex)
  }
  while argumentIndex < args.count {
    let flag = take()!
    let applySwitch = switches.get(flag)
    if let applySwitch {
      applySwitch(parsed)
      continue
    }
    let valueFlag = valueFlags.get(flag)
    if let valueFlag {
      guard let text = take() else { return .error(reject(valueFlag.missing)) }
      let error = try valueFlag.apply(parsed, text, effects)
      if let error { return .error(reject(error)) }
      continue
    }
    if flag == "-simulate" || flag == "-generate" {
      parsed.mode = flag == "-generate" ? .generate : .simulate
      let options = peek()
      guard let options,
        ["stats=", "file=", "num=", "sched"].contains(where: { option in
          options.range(of: option, options: .literal) != nil
        })
      else {
        continue
      }
      argumentIndex += 1
      let simulateOptions = options.unicodeScalars.split(
        separator: ",", omittingEmptySubsequences: false
      ).map(String.init)
      let file = simulateOptions.last(where: { option in option.utf8.starts(with: "file=".utf8) })
      if let file {
        parsed.behaviorFile = file.replacingOccurrences(of: "file=", with: "", options: .literal)
      }
      // TLC sets a system property for each sched= and never clears it, and its Simulator takes rl over rlaction.
      if simulateOptions.contains("sched=rl") {
        parsed.scheduler = .rl
      } else if simulateOptions.contains("sched=rlaction") && parsed.scheduler != .rl {
        parsed.scheduler = .rlaction
      }
      let statistics = simulateOptions.last(where: { option in
        option == "stats=basic" || option == "stats=full"
      })
      if let statistics {
        parsed.actionStatistics = statistics == "stats=basic" ? .basic : .full
      }
      for option in simulateOptions.filter({ item in item.utf8.starts(with: "num=".utf8) }) {
        let count = option.replacingOccurrences(of: "num=", with: "", options: .literal)
        parsed.traceCount = parseJavaLong(Array(count.utf16))
        if parsed.traceCount == nil {
          return .error(
            TlcArgumentsError(
              kind: .uncaught,
              error: "java.lang.NumberFormatException: For input string: \"\(count)\"",
              isTool: parsed.isTool
            ))
        }
      }
      // TLC's default trace count is Long.MAX_VALUE, so it takes that num for a missing one.
      if (parsed.traceCount ?? tlcArgumentsMaximumLong) == tlcArgumentsMaximumLong
        && parsed.behaviorFile != nil
      {
        return .error(
          reject(
            "Error: You need to specify a 'num' argument when using the 'file' argument, for example: '\"num=5,file=test.txt\"'."
          ))
      }
      continue
    }
    if flag == "-suppressMessages" || flag == "-messagesAsErrors" {
      guard let text = take() else {
        return .error(reject("Error: \(flag) requires a comma-separated list of message codes."))
      }
      let codes = flag == "-suppressMessages" ? suppressedCodes : errorCodes
      for item in splitLikeJava(text, ",") {
        let trimmed = trimJava(Array(item.utf16))
        guard let code = parseJavaInt(trimmed) else {
          return .error(
            reject("Error: For input string: \"\(String(decoding: trimmed, as: UTF16.self))\""))
        }
        if isInRanges(tlcMessageCodes, code) {
          codes.tlc.append(code)
          continue
        }
        if !sanyWarningCodes.has(code) && !isInRanges(sanyErrorCodes, code) {
          return .error(reject("Error: unknown message code: \(code)"))
        }
        if codes === suppressedCodes && !sanyWarningCodes.has(code) {
          return .error(reject("Error: code \(code) is an error and cannot be suppressed."))
        }
        codes.sany.append(code)
      }
      continue
    }
    if flag == "-inv" {
      guard let expression = take() else { return .error(getMissing()) }
      parsed.invariants.append(
        RuntimeInvariantTemplate(
          modules: OrderedSet(
            expression.matches(
              of:
                #/INSTANCE[\u{0009}-\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}]+([A-Za-z0-9_]+)/#
                .matchingSemantics(.unicodeScalar)
            ).map { match in String(match.1) }
          ).items,
          expression: expression
        ))
      continue
    }
    if flag == "-invlevel" {
      guard let text = take() else { return .error(getMissing()) }
      if parseJavaInt(Array(text.utf16)) == nil {
        return .error(reject("Error: An integer for -invlevel required. But encountered \(text)"))
      }
      parsed.invariants.append(
        RuntimeInvariantTemplate(
          modules: ["TLC", "Naturals"],
          expression:
            "LET _T == INSTANCE TLC _N == INSTANCE Naturals IN _N!<(_T!TLCGet(\"level\"), \(text))"
        ))
      continue
    }
    if flag == "-debugger" {
      let options = peek()
      if let options,
        ["port=", "nosuspend", "nohalt", "suspend", "halt"].contains(where: { option in
          options.range(of: option, options: .literal) != nil
        })
      {
        argumentIndex += 1
      }
      continue
    }
    if flag == "-generateSpecTE" {
      parsed.isTraceSpecForced = true
      if peek() == "nomonolith" { argumentIndex += 1 }
      continue
    }
    if flag == "-noGenerateSpecTE" || flag.lowercased() == "-note" {
      parsed.isTraceSpecDisabled = true
      continue
    }
    if flag == "-noGenerateSpecTEBin" || flag.lowercased() == "-notebin" {
      parsed.isTraceBinaryDisabled = true
      continue
    }
    if flag == "-help" || flag == "-h" { return .usage }
    if flag == "-dump" {
      let format = peek()
      if let format, format.utf8.starts(with: "class,".utf8) {
        return .error(
          reject(
            "Trying to instantiate a custom IStateWriter implementation \(format.replacingOccurrences(of: "class,", with: "", options: .literal))."
          ))
      }
      guard let format else {
        return .error(reject("Error: A file name for dumping states required."))
      }
      let isDot = format.utf8.starts(with: "dot".utf8) && argumentIndex + 1 < args.count
      let file = args[isDot ? argumentIndex + 1 : argumentIndex]
      argumentIndex += isDot ? 2 : 1
      // TLC's -dump without dot sets only the file, so it keeps the options of an earlier -dump dot.
      parsed.dump = DumpArgument(
        path: getDumpPath(file, isDot ? ".dot" : ".dump"),
        dotFormat: isDot ? format.lowercased() : parsed.dump?.dotFormat
      )
      continue
    }
    let traceFlag = traceFlags.get(flag.lowercased())
    if let traceFlag {
      if argumentIndex + 1 >= args.count { return .error(reject(traceFlag.missing)) }
      let format = take()!
      let path = take()!
      let entry = traceFlag.formats.entries.first(where: { item in
        item.key.lowercased() == format.lowercased()
      })
      guard let entry else {
        return .error(reject("Error: Unknown format \(format) given to \(traceFlag.name)."))
      }
      let trace = entry.value
      if let communityModule = trace.communityModule {
        parsed.communityTraceModules.append(
          CommunityTraceModule(format: entry.key, module: communityModule))
      }
      parsed.moduleOperators.append(
        contentsOf: trace.operators.map { `operator` in
          ModuleOperator(
            kind: `operator`.kind,
            module: trace.module,
            operator: `operator`.operator,
            constants: OrderedMap([(key: trace.constant, value: path)])
          )
        })
      continue
    }
    if flag.lowercased() == "-postcondition" {
      guard let target = take() else {
        return .error(reject("Error: Module!Operator for postCondition required."))
      }
      if !target.unicodeScalars.contains("!") {
        return .error(reject("Module!Operator for postCondition required. Encountered: \(target)"))
      }
      let parts = splitLikeJava(target, "!")
      if parts.count != 2 {
        return .error(
          reject(
            "Module!Operator for postCondition must be of the form module!operator. Encountered: \(target)"
          ))
      }
      if parts[0] == "" {
        return .error(reject("Module name for postCondition required. Encountered: \(target)"))
      }
      if parts[0].unicodeScalars.contains(".") {
        return .error(
          reject(
            "Module name for postCondition must not contain a dot. Encountered: \(parts[0])"
          ))
      }
      if parts[1].unicodeScalars.contains(".") {
        return .error(
          reject(
            "Operator name for postCondition must not contain a dot. Encountered: \(parts[1])"
          ))
      }
      parsed.moduleOperators.append(
        ModuleOperator(
          kind: .postcondition, module: parts[0], operator: parts[1], constants: nil
        ))
      continue
    }
    if flag.utf8.starts(with: "-".utf8) {
      return .error(reject("Error: unrecognized option: \(flag)"))
    }
    parsed.specs.append(flag)
  }
  if !parsed.isWarningEnabled && suppressedCodes.tlc.count + suppressedCodes.sany.count > 0 {
    return .error(
      reject(
        "Error: -nowarning already suppresses all warnings, making -suppressMessages redundant. Remove -nowarning to suppress only the specified messages, or remove -suppressMessages to suppress all warnings."
      ))
  }
  let tlcOverlap = try getOverlap(suppressedCodes.tlc, errorCodes.tlc)
  let overlap =
    tlcOverlap.count > 0
    ? tlcOverlap.map(String.init)
    : try getOverlap(suppressedCodes.sany, errorCodes.sany).map { code in
      sanyWarningCodes.get(code) ?? String(code)
    }
  if overlap.count > 0 {
    return .error(
      reject(
        "Error: The following codes were set to both -suppressMessages and -messagesAsErrors: [\(overlap.joined(separator: ", "))]"
      ))
  }
  parsed.suppressedCodes = suppressedCodes.tlc + suppressedCodes.sany
  parsed.errorCodes = errorCodes.tlc + errorCodes.sany
  return .arguments(parsed)
}

private func drawUint32() -> Int64 {
  Int64((Double.random(in: 0..<1) * 4_294_967_296).rounded(.down))
}

func drawSeeds(_ args: TlcArguments, _ workers: Int) -> SeededArguments {
  let workers = args.workers ?? workers
  let hasWorkersOption = args.workers != nil
  let fingerprintIndex =
    args.fingerprintIndex
    ?? Int((Double.random(in: 0..<1) * Double(fingerprintPolynomialCount)).rounded(.down))
  let seed = args.seed ?? Int((drawUint32() << 32) | drawUint32())
  // TLC seeds the simulator it draws a seed for without -aril.
  let aril = args.seed == nil ? 0 : args.aril
  return SeededArguments(
    specs: args.specs,
    configPath: args.configPath,
    seed: seed,
    aril: aril,
    workers: workers,
    coverage: args.coverage,
    livenessCheck: args.livenessCheck,
    dump: args.dump,
    fingerprintIndex: fingerprintIndex,
    maxSetSize: args.maxSetSize,
    isLazyValueExpanded: args.isLazyValueExpanded,
    isViewPrinted: args.isViewPrinted,
    isFramePrinted: args.isFramePrinted,
    isStrictThrows: args.isStrictThrows,
    isTypeChecked: args.isTypeChecked,
    calls: args.calls,
    isGithub: args.isGithub,
    isShared: args.isShared,
    metadir: args.metadir,
    recoverDirectory: args.recoverDirectory,
    isCheckpointRequested: args.isCheckpointRequested,
    mode: args.mode,
    dfidDepth: args.dfidDepth,
    traceDepth: args.traceDepth,
    traceCount: args.traceCount,
    scheduler: args.scheduler,
    actionStatistics: args.actionStatistics,
    behaviorFile: args.behaviorFile,
    isTool: args.isTool,
    isContinued: args.isContinued,
    isDeadlockChecked: args.isDeadlockChecked,
    isModuleDeadlockChecked: args.isModuleDeadlockChecked,
    isWarningEnabled: args.isWarningEnabled,
    isTraceSpecForced: args.isTraceSpecForced,
    isTraceSpecDisabled: args.isTraceSpecDisabled,
    isTraceBinaryDisabled: args.isTraceBinaryDisabled,
    traceSpecPath: args.traceSpecPath,
    isDiffTrace: args.isDiffTrace,
    suppressedCodes: args.suppressedCodes,
    errorCodes: args.errorCodes,
    userFile: args.userFile,
    invariants: args.invariants,
    moduleOperators: args.moduleOperators,
    communityTraceModules: args.communityTraceModules,
    hasWorkersOption: hasWorkersOption
  )
}

func parseTlcArguments(_ args: [String]) throws -> TlcArgumentsResult {
  try parseArguments(
    args,
    ArgumentEffects(
      createFile: { path in
        if path.utf8.contains(0) {
          throw TlaFileError(
            path, "ERR_INVALID_ARG_VALUE", "The path must be a string without null bytes")
        }
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o666)
        if descriptor < 0 || close(descriptor) != 0 {
          let code = errno
          throw TlaFileError(path, String(code), String(cString: strerror(code)))
        }
      },
      print: { text in try FileHandle.standardOutput.write(contentsOf: Data(text.utf8)) }
    ))
}

func getSpecArguments(_ args: [String]) throws -> [String] {
  let parsed = try parseArguments(args, ArgumentEffects(createFile: { _ in }, print: { _ in }))
  switch parsed {
  case .usage, .error: return []
  case .arguments(let arguments): return arguments.specs
  }
}

struct ModuleOperator {
  var kind: ModuleOperatorKind
  var module: String
  var `operator`: String
  var constants: OrderedMap<String, String>?
}

enum ModuleOperatorKind: String {
  case postcondition
  case constraint
  case view
}

enum ActionStatistics: String {
  case basic
  case full
}

enum LivenessCheck: String {
  case `default`
  case final
  case off
}
