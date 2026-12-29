/// tla-ts src/cli/tlc.ts
import Foundation

final class SpecCheckSession {
  let specPath: String
  let args: SeededArguments
  let dump: StateDump?
  let java: JavaProperties
  let printer: MessagePrinter
  let version: TlcVersion
  let temporary: String
  let timing: Timing
  let directory: String
  let isAbsoluteSpec: Bool
  let userDirectory: String
  let libraries: [String]
  let directories: [String]
  let loadModule: ModuleLoader
  let fileName: String
  let specName: String
  var config: ModelConfig!
  var traceSpec: TraceSpecOptions?
  var traceSpecDirectory: String?
  var sany: ParsedSanyReport?
  var endlessCounter: EndlessCounter?
  var isSanyPrinted = false

  init(
    _ specPath: String,
    _ args: SeededArguments,
    _ dump: StateDump?,
    _ java: JavaProperties,
    _ printer: MessagePrinter
  ) {
    self.specPath = specPath
    self.args = args
    self.dump = dump
    self.java = java
    self.printer = printer
    version = printer.version
    temporary = java.systemProperties.get("java.io.tmpdir") ?? NSTemporaryDirectory()
    timing = Timing(startTime: tlcOutputNowMs())
    directory = tlcDirname(specPath)
    isAbsoluteSpec = tlcIsAbsolute(specPath)
    // TLC searches the working directory before the directory of a relative spec path.
    userDirectory = isAbsoluteSpec ? directory : FileManager.default.currentDirectoryPath
    // Deviation from TLC: TLC drops -DTLA-Library for a relative spec path with a directory part, and tla-swift searches it after that directory.
    libraries = (isAbsoluteSpec || directory == "." ? [] : [directory]) + java.libraries
    directories = [userDirectory] + libraries
    loadModule = createModuleLoader(directories, java)
    fileName = tlcBasename(specPath, ".tla")
    specName = isAbsoluteSpec ? fileName : tlcDropTlaSuffix(specPath)
  }

  func run() throws -> Int {
    // Deviation from TLC: FilenameToStream.java:185 prints this and returns null, so TLC fails with an NPE at the first standard module, where tla-swift reads its own copy and checks the spec.
    if version != .v174 && !FileManager.default.fileExists(atPath: temporary) {
      writeStderr(
        "java.nio.file.NoSuchFileException: \(getJavaPath("\(temporary)/\(try getLibraryDirectoryName(specPath))"))\n"
      )
    }
    if let recoverDirectory = args.recoverDirectory {
      // Deviation from TLC: it reads vars.chkpt unchecked and reports a missing checkpoint as an unexpected FileNotFoundException.
      throw FileManager.default.fileExists(
        atPath: tlcOutputJoinPath(recoverDirectory, "vars.chkpt"))
        ? TlaFeatureUnsupportedError(
          "tla-swift can't recover a model check from the checkpoint in \(recoverDirectory)."
        )
        : TlaMissingCheckpointError(recoverDirectory)
    }
    if args.isCheckpointRequested {
      throw TlaFeatureUnsupportedError("tla-swift doesn't write checkpoints.")
    }
    let missingTrace: CommunityTraceModule?
    if version == .v174 {
      missingTrace = nil
    } else {
      missingTrace = try args.communityTraceModules.first { try loadModule($0.module) == nil }
    }
    if let missingTrace {
      try printer.print(
        MessageCode.parsingFailedWithDetail,
        .error,
        "Parsing or semantic analysis failed.\n-dumpTrace \(missingTrace.format) requires the CommunityModules (https://github.com/tlaplus/CommunityModules) on the classpath, but TLC cannot find its module \(missingTrace.module)."
      )
      try printFinished()
      return ExitStatus.specParseError
    }
    try printStartupBanner(printer, args)
    let configPath = args.configPath ?? tlcReplaceTlaExtension(specPath, ".cfg")
    if !FileManager.default.fileExists(atPath: configPath) {
      try printer.print(
        MessageCode.configFileError,
        .error,
        "TLC encountered the following error when trying to read the configuration file \(configPath):\nFile not found."
      )
      return ExitStatus.configParseError
    }
    let readResult = try readConfig(configPath)
    switch readResult {
    case .failure(let error):
      if version == .v174 {
        try printer.print(
          MessageCode.general,
          .error,
          "\(getUnexpectedException("tlc2.tool.ConfigFileException"))\(formatNestedMessage(try error.message, printer.isTool))"
        )
        try printFinished()
        return ExitStatus.error
      }
      return try printRunFailure(error)
    case .success(let parsedConfig):
      config = parsedConfig
    }
    let traceSpecLocation = getTraceSpecLocation(
      args, version, tlcDropTlaSuffix(specPath), timing.startTime)
    traceSpecDirectory = traceSpecLocation?.directory
    traceSpec = traceSpecLocation.map {
      TraceSpecOptions(module: $0.module, traceFile: $0.traceFile)
    }
    if printer.isTool {
      try printer.print(MessageCode.startingSany, .none, "Starting SANY...")
    }
    let isSpecFound = FileManager.default.fileExists(atPath: specPath)
    let reportMissingFile =
      version == .v174 ? createMissingFilePrinter174(specPath, java) : nil
    if let reportMissingFile {
      if !isSpecFound && !sany174StandardModuleNames.has(fileName) {
        reportMissingFile("\(fileName).tla")
      }
    } else if !isSpecFound && !sanyStandardModuleNames.has(fileName) {
      printMissingFile(
        userDirectory,
        isAbsoluteSpec ? "\(fileName).tla" : "./\(specName).tla",
        libraries
      )
    }
    let sanyLoader =
      try reportMissingFile.map {
        try reportMissingModules174(loadModule, $0) ?? loadModule
      } ?? loadModule
    var rootExtendees: [String] = []
    rootExtendees.append(contentsOf: getOperatorModules(.postcondition))
    if traceSpec?.traceFile != nil { rootExtendees.append("_TLCTrace") }
    rootExtendees.append(contentsOf: args.invariants.flatMap(\.modules))
    rootExtendees.append(contentsOf: getOperatorModules(.constraint))
    if let firstView = getOperatorModules(.view).first { rootExtendees.append(firstView) }
    sany = try getSanyReport(
      specPath,
      sanyLoader,
      SanyReportOptions(
        fileName: specName,
        describeFile: createFileDescriber(
          specPath, directories, java, temporary, args.metadir, version),
        version: version,
        rootExtendees: rootExtendees,
        suppressedCodes: args.suppressedCodes,
        errorCodes: args.errorCodes,
        onPrint: { text in writeStdout(text) },
        onPrintError: { text in writeStderr(text) }
      )
    )
    return try checkParsedSpec(sany?.isAcceptable == true && args.invariants.isEmpty ? sany : nil)
  }

  private func printFinished() throws {
    let runtime = tlcOutputNowMs() - timing.startTime
    try printer.print(
      MessageCode.finished,
      .none,
      "Finished in \(printer.isTool ? "\(runtime)ms" : formatTlcDuration(runtime)) at (\(formatTlcDate(Date())))"
    )
  }

  private func printParsingFailed() throws {
    try printer.print(
      MessageCode.parsingFailed,
      .error,
      "Parsing or semantic analysis failed."
    )
  }

  private func printRunFailure(_ failure: TlaError) throws -> Int {
    if failure is TlaSyntaxError {
      try printParsingFailed()
    } else {
      try printError(failure, printer)
    }
    let exitCode = getTopLevelExitCode(failure)
    if exitCode != ExitStatus.abort { try printFinished() }
    return exitCode
  }

  private func readConfig(_ configPath: String) throws -> Result<ModelConfig, TlaConfigError> {
    do {
      let rawText = try tlcReadUtf8File(configPath)
      let configText =
        configPath.hasSuffix(".tla")
        ? getEmbeddedConfig(rawText, configPath.replacingOccurrences(of: ".tla", with: ""))
        : rawText
      var read = try parseConfig(configText, version)
      if !args.isDeadlockChecked {
        read.checkDeadlock = false
      }
      return .success(read)
    } catch let error as TlaConfigError {
      return .failure(error)
    }
  }

  private func getOperatorModules(_ kind: ModuleOperatorKind) -> [String] {
    args.moduleOperators.filter { $0.kind == kind }.map(\.module)
  }

  private func writeTraceExplorationSpec(_ text: String?) throws {
    guard let traceSpec, let traceSpecDirectory, let text else { return }
    let path = resolveJavaPath(traceSpecDirectory, "\(traceSpec.module).tla")
    try makeJavaDirectory(traceSpecDirectory)
    var failure: TlaEvaluationError?
    do {
      try writeJavaFile(path, Array(text.utf8))
    } catch let error as TlaEvaluationError {
      failure = error
    }
    if let failure {
      try printer.print(
        MessageCode.traceSpecFailed,
        .none,
        "Failed to generate trace exploration spec; error message: \(try failure.message)"
      )
    } else {
      try printer.print(
        MessageCode.traceSpecWritten,
        .none,
        "Trace exploration spec path: \(path)"
      )
    }
  }

  private func checkParsedSpec(_ deferredSany: ParsedSanyReport?) throws -> Int {
    let report = deferredSany == nil ? try sany?.analyze() : nil
    let specification = report?.specification
    if let report, report.isFailed || specification == nil {
      try printCheckProgress(printer, .parsed, timing, directory)
      try printParsingFailed()
      try printFinished()
      return ExitStatus.specParseError
    }
    isSanyPrinted = deferredSany == nil
    endlessCounter = nil
    do {
      let source = try tlcReadUtf8File(specPath)
      let runtimeInvariants:
        [(name: String, module: String?, source: String?, failure: TlaEvaluationError?)]
      if args.invariants.isEmpty {
        runtimeInvariants = []
      } else {
        runtimeInvariants = try getRuntimeInvariants(
          source,
          fileName,
          specification?.root,
          args.invariants,
          { name in
            if let loaded = try loadModule(name) { return loaded }
            if let standard = getSanyStandardModuleText(name, version) { return standard }
            return extractModule(source, name)
          },
          version
        )
      }
      let loadSpecModule: ModuleLoader = { name in
        if let found = runtimeInvariants.first(where: { $0.module == name })?.source {
          return found
        }
        return try self.loadModule(name)
      }
      var options = CheckOptions(source: .text(source), config: .model(config))
      options.loadModule = loadSpecModule
      options.loadClass = { name in
        let classPath = getClassPath(self.directory, name)
        return FileManager.default.fileExists(atPath: classPath)
          ? try tlcReadBytes(classPath)
          : nil
      }
      options.onPrint = printer.printOutput
      options.onPause = {
        var byte: UInt8 = 0
        _ = read(0, &byte, 1)
      }
      options.files.readFile = readJavaFile
      options.files.writeFile = writeJavaFile
      options.files.appendFile = appendJavaFile
      options.files.makeDirectory = makeJavaDirectory
      options.seed = Int64(args.seed)
      options.workers = args.workers
      // TLC 1.7.4 has no strategy named off, so it checks liveness as by default.
      let liveness =
        version == .v174 && args.livenessCheck == .off ? LivenessCheck.default : args.livenessCheck
      options.livenessCheck = CheckOptions.LivenessCheck(rawValue: liveness.rawValue)
      options.fingerprintPolynomial = args.fingerprintIndex
      options.maxSetSize = args.maxSetSize
      options.isLazyValueExpanded = args.isLazyValueExpanded
      options.isViewPrinted = args.isViewPrinted
      options.isDiffTrace = args.isDiffTrace
      options.dump = dump
      options.isTool = printer.isTool
      options.isContinued = args.isContinued
      options.moduleOperators = args.moduleOperators
      options.traceSpec = traceSpec
      options.coverage = args.coverage
      options.isSanyReported = true
      options.settings.isSanyAccepted = report != nil
      options.settings.overriddenModules = java.overriddenModules
      if let deferredSany {
        options.settings.onFrontEnd = { [self] hasWarnings in
          if hasWarnings { throw TlaSyntaxError("SANY's checks report the spec's warnings.") }
          if isSanyPrinted { return }
          isSanyPrinted = true
          deferredSany.accept()
        }
      }
      options.isWarningEnabled = args.isWarningEnabled
      options.version = version
      options.onProgress = { progress in
        if case .endlessCounter(let counter) = progress {
          self.endlessCounter = counter
          return
        }
        try printCheckProgress(self.printer, progress, self.timing, self.directory)
      }
      options.settings.readLine = readStandardInputLine
      options.settings.printPrompt = { text, code in
        if let code {
          try? self.printer.print(code, .none, text)
        } else {
          writeStdout("\(text)\n")
        }
      }
      options.settings.hasUserFile = args.userFile != nil
      options.settings.systemProperties = java.systemProperties
      options.settings.environmentVariables = OrderedMap(
        ProcessInfo.processInfo.environment.sorted { $0.key < $1.key }.map {
          (key: $0.key, value: $0.value)
        }
      )
      options.settings.runtimeInvariants = runtimeInvariants.map {
        RuntimeInvariant(name: $0.name, module: $0.module, failure: $0.failure)
      }
      options.settings.errorCodes = args.errorCodes
      // Deviation from TLC: its recorder appends every trace it prints to one trace spec, as under -continue or after a simulation error, which is no behavior of the spec, so tla-swift writes the last trace's.
      var recordedTraceSpec: String?
      if args.mode != .modelCheck {
        let status = try simulate(
          SimulationOptions(
            check: options,
            traceDepth: args.traceDepth,
            traceCount: args.traceCount.map(BigInteger.init),
            aril: BigInteger(args.aril),
            isGenerating: args.mode == .generate,
            scheduler: args.scheduler,
            isDiffTrace: args.isDiffTrace,
            actionStatistics: args.actionStatistics,
            behaviorFile: args.behaviorFile,
            onSimulation: { output in
              if case .traceSpec(let text) = output {
                recordedTraceSpec = text
              } else {
                try printSimulation(self.printer, output, self.timing.startTime)
              }
            }
          )
        )
        try printFinished()
        try writeTraceExplorationSpec(recordedTraceSpec)
        return status
      }
      if let dfidDepth = args.dfidDepth {
        let status = try checkDepthFirst(
          DepthFirstOptions(
            check: options,
            maxDepth: dfidDepth,
            isDiffTrace: args.isDiffTrace,
            onOutput: { output in
              if case .traceSpec(let text) = output {
                recordedTraceSpec = text
              } else {
                try printDepthFirst(self.printer, output, self.timing.startTime)
              }
            }
          )
        )
        try printFinished()
        try writeTraceExplorationSpec(recordedTraceSpec)
        return status
      }
      let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
      let result =
        (options.workers ?? 1) > 1
        ? try parallelCheckWithClock(options, clock)
        : try checkSequentially(options, Double(timing.startTime), clock)
      try printResult(result, printer, timing, endlessCounter)
      try printFinished()
      try writeTraceExplorationSpec(result.traceSpec)
      return result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error
    } catch {
      if !isSanyPrinted { return try checkParsedSpec(nil) }
      let normalized: any Error
      if isStackOverflow(error) {
        normalized = createStackOverflowError()
      } else if error is TlaOutOfMemoryError {
        normalized = setExitCode(TlaEvaluationError(outOfMemoryMessage), ExitStatus.error)
      } else {
        normalized = error
      }
      guard let tlaError = normalized as? TlaError else { throw normalized }
      if let syntaxError = tlaError as? TlaSyntaxError {
        writeStdout("\(try formatSanyErrors(syntaxError, fileName))\n")
      }
      if !timing.isParsed {
        try printCheckProgress(printer, .parsed, timing, directory)
      }
      return try printRunFailure(tlaError)
    }
  }
}

func checkSpec(
  _ specPath: String,
  _ args: SeededArguments,
  _ dump: StateDump?,
  _ java: JavaProperties,
  _ printer: MessagePrinter
) throws -> Int {
  try SpecCheckSession(specPath, args, dump, java, printer).run()
}
