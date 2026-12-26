import Foundation
import TLA

private let usage = """
  Usage: tla file.tla|file.swift [-config file.cfg] [-seed n] [-tool] [-deadlock] [-continue]
      [-nowarning] [-dfid depth]
    -config     Use this configuration instead of the module's sibling .cfg file
    -seed       Use this seed for the Randomization and RandomElement operators
    -tool       Emit TLC tool messages
    -deadlock   Disable deadlock checking
    -continue   Continue after a violation
    -nowarning  Suppress warnings
    -dfid       Check depth first with the given maximum depth

  A .swift file is compiled to TLA+ and checked in memory. Swift source errors are
  reported with file, line and column.
  """

private let maximumInteger: Int32 = 2_147_483_647
private let maximumLong = Int64.max
private let fingerprintPolynomialCount = 131

private let tlcMessageCodeRanges: [ClosedRange<Int32>] = [
  -123456...(-123456), -1...0, 1000...1003, 1005...1005, 1101...1102, 2000...2001,
  2100...2149, 2154...2274, 2279...2287, 2300...2301, 2400...2405, 2501...2502,
  2772...2780, 3000...3002, 3100...3114, 4000...4002, 5001...5007, 7000...7010,
  20000...20000,
]

private let sanyErrorCodeRanges: [ClosedRange<Int32>] = [
  4003...4005, 4200...4206, 4220...4224, 4240...4247, 4260...4262, 4270...4275,
  4290...4294, 4310...4315, 4330...4337, 4350...4357,
]

private let sanyWarningCodes: [Int32: String] = [
  4800: "EXTENDED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY",
  4801: "INSTANCED_MODULES_SYMBOL_UNIFICATION_AMBIGUITY",
  4802: "RECORD_CONSTRUCTOR_FIELD_NAME_CLASH",
  4803: "PLUSCAL_ALGORITHM_AND_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION",
  4804: "PLUSCAL_ALGORITHM_CHANGED_SINCE_LAST_TRANSLATION",
  4805: "PLUSCAL_TRANSLATION_CHANGED_SINCE_LAST_TRANSLATION",
]

private let loadedTraceFormats: Set<String> = ["tlc", "json"]
private let dumpedTraceFormats: Set<String> = [
  "json", "tlc", "tla", "tlcplain", "tlcTESpec", "tlcaction", "dot", "cbor",
]

private func javaTrim(_ text: String) -> String {
  var scalars = Array(text.unicodeScalars)
  while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
  while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
  return String(String.UnicodeScalarView(scalars))
}

private func parseJavaInt(_ text: String) -> Int32? {
  let scalars = Array(text.unicodeScalars)
  var index = 0
  let negative: Bool
  if index < scalars.count && (scalars[index] == "-" || scalars[index] == "+") {
    negative = scalars[index] == "-"
    index += 1
  } else {
    negative = false
  }
  guard index < scalars.count else { return nil }
  var value: Int64 = 0
  let limit: Int64 = negative ? 2_147_483_648 : 2_147_483_647
  while index < scalars.count {
    let scalar = scalars[index]
    guard scalar.value >= 48, scalar.value <= 57 else { return nil }
    value = value * 10 + Int64(scalar.value - 48)
    if value > limit { return nil }
    index += 1
  }
  return Int32(negative ? -value : value)
}

private func parseJavaLong(_ text: String) -> Int64? {
  let scalars = Array(text.unicodeScalars)
  var index = 0
  let negative: Bool
  if index < scalars.count && (scalars[index] == "-" || scalars[index] == "+") {
    negative = scalars[index] == "-"
    index += 1
  } else {
    negative = false
  }
  guard index < scalars.count else { return nil }
  var magnitude: UInt64 = 0
  let limit: UInt64 = negative ? 9_223_372_036_854_775_808 : 9_223_372_036_854_775_807
  while index < scalars.count {
    let scalar = scalars[index]
    guard scalar.value >= 48, scalar.value <= 57 else { return nil }
    let digit = UInt64(scalar.value - 48)
    if magnitude > (limit - digit) / 10 { return nil }
    magnitude = magnitude * 10 + digit
    index += 1
  }
  if negative {
    return magnitude == 9_223_372_036_854_775_808 ? Int64.min : -Int64(magnitude)
  }
  return Int64(magnitude)
}

private func parseJavaDouble(_ text: String) -> Double? {
  let trimmed = javaTrim(text)
  if trimmed == "NaN" || trimmed == "+NaN" || trimmed == "-NaN" { return .nan }
  if trimmed == "Infinity" || trimmed == "+Infinity" { return .infinity }
  if trimmed == "-Infinity" { return -.infinity }
  let allowed = CharacterSet(charactersIn: "0123456789+-.eEfFdDxXpPabcdefABCDEF")
  guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
    trimmed.range(of: #"^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?[fFdD]?$"#,
      options: .regularExpression) != nil
  else { return nil }
  let stripped = String(trimmed.dropLast(trimmed.last == "f" || trimmed.last == "F"
    || trimmed.last == "d" || trimmed.last == "D" ? 1 : 0))
  return Double(stripped)
}

private func splitLikeJava(_ text: String, _ separator: Character) -> [String] {
  if text.isEmpty { return [text] }
  var parts = text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
  while parts.last == "" { parts.removeLast() }
  return parts
}

private struct ParsedCommandLine {
  var options = CheckOptions()
  var isTool = false
  var showsWarnings = true
  var suppressedCodes: [Int] = []
  var errorCodes: [Int] = []
  var configPath: String?
  var specs: [String] = []
  var dumpPath: String?
  var dumpIsDot = false
  var invariants: [String] = []
  var postConditions: [String] = []
  var userFile: String?
  var metadir: String?
  var recoverDirectory: String?
  var workers: Int?
  var dfidDepth: Int32?
  var coverage: Int32?
  var depth: Int32 = 100
  var aril: Int64 = 0
  var maxSetSize: Int32?
  var fingerprintIndex: Int?
  var mode = "model-check"
  var isContinued: Bool { options.continuesAfterViolation }
}

private enum CLIParseError: Error {
  case usage
  case commandLine(isTool: Bool, message: String)
  case uncaught(String)
}

private func parseCommandLine(_ args: [String]) throws -> ParsedCommandLine {
  var state = ParsedCommandLine()
  var suppressedTLC: [Int32] = []
  var suppressedSANY: [Int32] = []
  var errorTLC: [Int32] = []
  var errorSANY: [Int32] = []
  var index = 0
  let reject: (String) -> CLIParseError = { .commandLine(isTool: state.isTool, message: $0) }
  let take = { () -> String? in
    guard index < args.count else { return nil }
    defer { index += 1 }
    return args[index]
  }
  let missing = { () -> CLIParseError in
    .uncaught(
      "java.lang.ArrayIndexOutOfBoundsException: Index \(args.count) out of bounds for length \(args.count)")
  }
  let applyInteger: (String, String, @escaping (Int32) -> CLIParseError?) -> CLIParseError? = {
    text, malformed, apply in
    guard let value = parseJavaInt(text) else {
      return reject("\(malformed) But encountered \(text)")
    }
    return apply(value)
  }
  let intervalFlag: (String, String, String, @escaping (Int32) -> Void) -> (String) -> CLIParseError? = {
    name, missing, malformed, assign in
    return { text in
      applyInteger(text, malformed) { value in
        let milliseconds = Int64(value) * 60_000
        if milliseconds < 0 {
          return reject("Error: expect a nonnegative integer for -\(name) option.")
        }
        assign(value)
        return nil
      }
    }
  }
  let parseMessageCodes: (String, Bool) -> CLIParseError? = { text, isSuppressed in
    for item in splitLikeJava(text, ",") {
      let trimmed = javaTrim(item)
      guard let code = parseJavaInt(trimmed) else {
        return reject("Error: For input string: \"\(trimmed)\"")
      }
      if tlcMessageCodeRanges.contains(where: { $0.contains(code) }) {
        if isSuppressed { suppressedTLC.append(code) } else { errorTLC.append(code) }
        continue
      }
      if sanyWarningCodes[code] == nil && !sanyErrorCodeRanges.contains(where: { $0.contains(code) }) {
        return reject("Error: unknown message code: \(code)")
      }
      if isSuppressed && sanyWarningCodes[code] == nil {
        return reject("Error: code \(code) is an error and cannot be suppressed.")
      }
      if isSuppressed { suppressedSANY.append(code) } else { errorSANY.append(code) }
    }
    return nil
  }

  while index < args.count {
    let flag = args[index]
    index += 1
    switch flag {
    case "-modelcheck", "-cleanup", "-gzip", "-debug", "-strictThrows", "-checkTypes",
      "-github", "-shared", "-checkDeadlock":
      break
    case "-difftrace", "-frame", "-terse", "-view":
      break
    case "-deadlock":
      state.options.checksDeadlock = false
    case "-continue":
      state.options.continuesAfterViolation = true
    case "-nowarning":
      state.showsWarnings = false
    case "-tool":
      state.isTool = true
    case "-help", "-h":
      throw CLIParseError.usage
    case "-config":
      guard let path = take() else { throw reject("Error: expect a file name for -config option.") }
      let name = path.hasSuffix(".cfg") ? String(path.dropLast(4)) : path
      state.configPath = name.hasSuffix(".tla") ? name : name + ".cfg"
    case "-seed":
      guard let text = take() else { throw reject("Error: seed required.") }
      guard let seed = parseJavaLong(text) else {
        throw reject("Error: An integer for seed required. But encountered \(text)")
      }
      state.options.seed = seed
    case "-aril":
      guard let text = take() else { throw reject("Error: aril required.") }
      guard let value = parseJavaLong(text) else {
        throw reject("Error: An integer for aril required. But encountered \(text)")
      }
      state.aril = value
    case "-depth":
      guard let text = take() else { throw reject("Error: trace length required.") }
      if let error = applyInteger(text, "Error: An integer for trace length required.", { value in
        state.depth = value
        return nil
      }) { throw error }
    case "-maxSetSize":
      guard let text = take() else { throw reject("Error: maxSetSize required.") }
      if let error = applyInteger(text, "Error: An integer for maxSetSize required.") { value in
        if value < 1 {
          return reject("Error: Value in interval [0, \(maximumInteger)] for maxSetSize required. But encountered \(text)")
        }
        state.maxSetSize = value
        return nil
      } { throw error }
    case "-calls":
      guard let text = take() else { throw reject("Error: expect a positive integer for -calls option.") }
      if let error = applyInteger(text, "Error: expect a positive integer for -calls option.") { value in
        if value < 1 {
          return reject("Error: expect a positive integer for -calls option. But encountered \(text)")
        }
        return nil
      } { throw error }
    case "-recover":
      guard let text = take() else { throw reject("Error: need to specify the metadata directory for recovery.") }
      state.recoverDirectory = text
    case "-metadir":
      guard let text = take() else { throw reject("Error: need to specify the metadata directory.") }
      state.metadir = text
    case "-teSpecOutDir":
      guard let text = take() else { throw reject("Error: expected a path for -teSpecOutDir option.") }
      _ = text
    case "-lncheck":
      guard let text = take() else { throw reject("Error: expect a strategy such as final for -lncheck option.") }
      _ = text
    case "-userFile":
      guard let text = take() else { throw reject("Error: need to specify the full qualified file.") }
      guard FileManager.default.createFile(atPath: text, contents: nil) else {
        throw reject("Error: Failed to create user output log file.")
      }
      state.userFile = text
    case "-workers":
      guard let text = take() else { throw reject("Error: expect an integer or 'auto' for -workers option.") }
      let count: Int32?
      if javaTrim(text).lowercased() == "auto" {
        count = Int32(ProcessInfo.processInfo.activeProcessorCount)
      } else {
        count = parseJavaInt(text)
      }
      guard let count else {
        throw reject("Error: worker number or 'auto' required. But encountered \(text)")
      }
      if count < 1 { throw reject("Error: at least one worker required.") }
      state.workers = Int(count)
    case "-dfid":
      guard let text = take() else { throw reject("Error: expect a nonnegative integer for -dfid option.") }
      if let error = applyInteger(text, "Error: expect a nonnegative integer for -dfid option.") { value in
        if value < 0 { return reject("Error: expect a nonnegative integer for -dfid option.") }
        state.dfidDepth = value
        state.options.depthFirstDepth = Int(value)
        return nil
      } { throw error }
    case "-coverage":
      guard let text = take() else { throw reject("Error: coverage report interval required.") }
      if let error = intervalFlag("coverage", "", "Error: An integer for coverage report interval required.", {
        state.coverage = $0
      })(text) { throw error }
    case "-checkpoint":
      guard let text = take() else { throw reject("Error: checkpoint interval required.") }
      if let error = intervalFlag("checkpoint", "", "Error: An integer for checkpoint interval is required.", {
        _ = $0
      })(text) { throw error }
    case "-fp":
      guard let text = take() else { throw reject("Error: expect an integer for -fp option.") }
      if let error = applyInteger(text, "Error: A number for -fp is required.") { value in
        if value < 0 || value >= Int32(fingerprintPolynomialCount) {
          return reject("Error: The number for -fp must be between 0 and \(fingerprintPolynomialCount - 1) (inclusive).")
        }
        state.fingerprintIndex = Int(value)
        return nil
      } { throw error }
    case "-fpmem":
      guard let text = take() else { throw reject("Error: fpset memory size required.") }
      guard let size = parseJavaDouble(text), !size.isNaN, size >= 0 else {
        throw reject("Error: An positive integer or a fraction for fpset memory size/percentage required. But encountered \(text)")
      }
      if size > 1 {
        print("Using -fpmem with an abolute memory value has been deprecated. Please allocate memory for the TLC process via the JVM mechanisms and use -fpmem to set the fraction to be used for fingerprint storage.\n")
      }
    case "-fpbits":
      guard let text = take() else { throw reject("Error: fpbits required.") }
      if let error = applyInteger(text, "Error: An integer for fpbits required.") { value in
        if value < 0 || value > 30 {
          return reject("Error: Value in interval [0, 30] for fpbits required. But encountered \(text)")
        }
        return nil
      } { throw error }
    case "-suppressMessages", "-messagesAsErrors":
      guard let text = take() else {
        throw reject("Error: \(flag) requires a comma-separated list of message codes.")
      }
      if let error = parseMessageCodes(text, flag == "-suppressMessages") { throw error }
    case "-inv":
      guard let expression = take() else { throw missing() }
      state.invariants.append(expression)
    case "-invlevel":
      guard let text = take() else { throw missing() }
      guard parseJavaInt(text) != nil else {
        throw reject("Error: An integer for -invlevel required. But encountered \(text)")
      }
    case "-debugger":
      if let next = args.indices.contains(index) ? args[index] : nil,
        ["port=", "nosuspend", "nohalt", "suspend", "halt"].contains(where: { next.contains($0) })
      {
        index += 1
      }
    case "-generateSpecTE":
      if args.indices.contains(index) && args[index] == "nomonolith" { index += 1 }
    case "-noGenerateSpecTE", "-noTE", "-noGenerateSpecTEBin", "-noTEBin":
      break
    case "-simulate", "-generate":
      state.mode = flag == "-generate" ? "generate" : "simulate"
      if index < args.count && ["stats=", "file=", "num=", "sched"].contains(where: {
        args[index].contains($0)
      }) {
        let options = args[index].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        index += 1
        var traceCount: Int64?
        if let file = options.last(where: { $0.hasPrefix("file=") }) {
          _ = file.replacingOccurrences(of: "file=", with: "")
        }
        for option in options where option.hasPrefix("num=") {
          let count = option.replacingOccurrences(of: "num=", with: "")
          traceCount = parseJavaLong(count)
          if traceCount == nil {
            throw CLIParseError.uncaught("java.lang.NumberFormatException: For input string: \"\(count)\"")
          }
        }
        if traceCount == nil && options.contains(where: { $0.hasPrefix("file=") }) {
          throw reject("Error: You need to specify a 'num' argument when using the 'file' argument, for example: '\"num=5,file=test.txt\"'.")
        }
      }
    case "-dump":
      guard index < args.count else { throw reject("Error: A file name for dumping states required.") }
      let format = args[index]
      if format.hasPrefix("class,") {
        throw reject("Trying to instantiate a custom IStateWriter implementation \(format.replacingOccurrences(of: "class,", with: "")).")
      }
      let isDot = format.hasPrefix("dot") && index + 1 < args.count
      let file = args[isDot ? index + 1 : index]
      index += isDot ? 2 : 1
      state.dumpPath = file.hasSuffix(isDot ? ".dot" : ".dump") ? file : file + (isDot ? ".dot" : ".dump")
      state.dumpIsDot = isDot
    case let traceFlag where traceFlag.lowercased() == "-loadtrace" || traceFlag.lowercased() == "-dumptrace":
      let name = traceFlag.lowercased() == "-loadtrace" ? "-loadTrace" : "-dumpTrace"
      guard index + 1 < args.count else {
        throw reject(traceFlag.lowercased() == "-loadtrace"
          ? "Error: A format and a file name for loading traces required."
          : "Error: A format and a file name for dumping traces required.")
      }
      let format = args[index]
      index += 2
      let formats = traceFlag.lowercased() == "-loadtrace" ? loadedTraceFormats : dumpedTraceFormats
      guard formats.contains(where: { $0.lowercased() == format.lowercased() }) else {
        throw reject("Error: Unknown format \(format) given to \(name).")
      }
    case let postFlag where postFlag.lowercased() == "-postcondition":
      guard let target = take() else {
        throw reject("Error: Module!Operator for postCondition required.")
      }
      guard target.contains("!") else {
        throw reject("Module!Operator for postCondition required. Encountered: \(target)")
      }
      let parts = splitLikeJava(target, "!")
      guard parts.count == 2 else {
        throw reject("Module!Operator for postCondition must be of the form module!operator. Encountered: \(target)")
      }
      guard !parts[0].isEmpty else {
        throw reject("Module name for postCondition required. Encountered: \(target)")
      }
      guard !parts[0].contains(".") else {
        throw reject("Module name for postCondition must not contain a dot. Encountered: \(parts[0])")
      }
      guard !parts[1].contains(".") else {
        throw reject("Operator name for postCondition must not contain a dot. Encountered: \(parts[1])")
      }
      state.postConditions.append(target)
    default:
      if flag.hasPrefix("-") {
        throw reject("Error: unrecognized option: \(flag)")
      }
      state.specs.append(flag)
    }
  }

  if !state.showsWarnings && suppressedTLC.count + suppressedSANY.count > 0 {
    throw reject(
      "Error: -nowarning already suppresses all warnings, making -suppressMessages redundant. Remove -nowarning to suppress only the specified messages, or remove -suppressMessages to suppress all warnings.")
  }
  let tlcOverlap = Array(Set(suppressedTLC.filter { errorTLC.contains($0) })).sorted()
  let sanyOverlap = Array(Set(suppressedSANY.filter { errorSANY.contains($0) })).sorted()
  let overlap = !tlcOverlap.isEmpty
    ? tlcOverlap.map { String($0) }
    : sanyOverlap.map { sanyWarningCodes[$0] ?? String($0) }
  if !overlap.isEmpty {
    throw reject(
      "Error: The following codes were set to both -suppressMessages and -messagesAsErrors: [\(overlap.joined(separator: ", "))]")
  }
  state.suppressedCodes = suppressedTLC.map { Int($0) } + suppressedSANY.map { Int($0) }
  state.errorCodes = errorTLC.map { Int($0) } + errorSANY.map { Int($0) }
  return state
}

private func fail(_ message: String, status: Int32 = 255) -> Never {
  FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
  exit(status)
}

private func commandLineFail(_ message: String, status: Int32 = 1, isTool: Bool = false) -> Never {
  let reporter = Reporter { print($0, terminator: "") }
  reporter.isToolMode = isTool
  reporter.commandLineError(message)
  exit(status)
}

private func describe(_ error: ContractError) -> String {
  switch error {
  case .missingVariables: return "the Swift source declares no state variables"
  case .missingActions: return "the Swift source declares no action functions"
  case .invalidName(let name): return "invalid TLA+ name '\(name)'"
  case .duplicateName(let name): return "duplicate TLA+ name '\(name)'"
  case .unknownVariable(let name): return "unknown variable '\(name)'"
  case .unknownAction(let name): return "unknown action '\(name)'"
  case .nonconstantInitialValue(let name): return "initial value of '\(name)' is not constant"
  }
}

private func checkSwift(_ path: String, options: CheckOptions, reporter: Reporter) -> Int32 {
  do {
    let contract = try SwiftSourceCompiler.compile(file: URL(fileURLWithPath: path))
    return try contract.check(reporter: reporter, options: options)
  } catch let error as SwiftSourceError {
    fail("\(path):\(error.line):\(error.column): \(error.message)")
  } catch let error as ContractError {
    fail("\(path):1:1: \(describe(error))")
  } catch {
    fail("\(path):1:1: \(error)")
  }
}


private func run() -> Int32 {
  let arguments = Array(CommandLine.arguments.dropFirst())
  if arguments.first == "tlapm" {
    return Int32(runTlapm(Array(arguments.dropFirst())))
  }
  do {
    let parsed = try parseCommandLine(arguments)
    if parsed.configPath != nil && parsed.specs.count > 1 {
      commandLineFail(
        "Error: more than one input files: \(parsed.specs[0].hasSuffix(".tla") ? String(parsed.specs[0].dropLast(4)) : parsed.specs[0]) and \(parsed.specs[1])",
        status: 1, isTool: parsed.isTool)
    }
    let specs = parsed.specs.filter {
      $0.hasSuffix(".tla") || $0.hasSuffix(".swift") || !$0.contains(".")
    }
    guard let spec = specs.first else {
      commandLineFail("Error: Missing input TLA+ module.", status: 1, isTool: parsed.isTool)
    }
    let module = URL(fileURLWithPath: spec)
    let base = module.deletingPathExtension()

    if let dumpPath = parsed.dumpPath {
      guard FileManager.default.createFile(atPath: dumpPath, contents: nil) else {
        print("Error: Unable to write to file \(dumpPath)")
        commandLineFail(
          "Error: Given file name \(dumpPath) for dumping states invalid.", status: 1,
          isTool: parsed.isTool)
      }
    }
    let reporter = Reporter { print($0, terminator: "") }
    reporter.isToolMode = parsed.isTool
    reporter.showsWarnings = parsed.showsWarnings
    reporter.suppressedCodes = Set(parsed.suppressedCodes)
    if spec.hasSuffix(".swift") {
      guard parsed.configPath == nil else {
        fail("A Swift source file is checked with its generated configuration; -config is not supported.")
      }
      return checkSwift(spec, options: parsed.options, reporter: reporter)
    }
    guard let source = try? String(contentsOf: module, encoding: .utf8) else {
      fail("Cannot read module \(module.path)", status: 150)
    }
    let configuration: String
    if let configPath = parsed.configPath {
      if configPath.hasSuffix(".tla") {
        guard let embedded = try? String(contentsOfFile: configPath, encoding: .utf8) else {
          return ModelChecker.reportConfigReadError(configPath, reporter)
        }
        configuration = EmbeddedConfig.extract(source: embedded, name: base.lastPathComponent)
      } else {
        let name = configPath.hasSuffix(".cfg") ? configPath : configPath + ".cfg"
        guard let text = try? String(contentsOfFile: name, encoding: .utf8) else {
          return ModelChecker.reportConfigReadError(name, reporter)
        }
        configuration = text
      }
    } else {
      let name = base.lastPathComponent + ".cfg"
      guard let text = try? String(contentsOfFile: name, encoding: .utf8) else {
        return ModelChecker.reportConfigReadError(name, reporter)
      }
      configuration = text
    }
    let directory = module.deletingLastPathComponent()
    return ModelChecker.run(
      module: base.lastPathComponent, config: configuration, options: parsed.options,
      reporter: reporter
    ) { name in
      if name == base.lastPathComponent { return source }
      return try? String(contentsOf: directory.appendingPathComponent(name + ".tla"), encoding: .utf8)
    }
  } catch CLIParseError.usage {
    print(usage)
    return 1
  } catch CLIParseError.commandLine(let isTool, let message) {
    let reporter = Reporter { print($0, terminator: "") }
    reporter.isToolMode = isTool
    reporter.commandLineError(message)
    return 1
  } catch CLIParseError.uncaught(let message) {
    FileHandle.standardError.write(Data("Exception in thread \"main\" \(message)\n".utf8))
    return 1
  } catch {
    FileHandle.standardError.write(Data("Error: \(error)\n".utf8))
    return 255
  }
}

exit(run())
