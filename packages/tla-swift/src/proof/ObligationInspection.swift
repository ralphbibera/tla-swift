import Foundation

private func obligationLocate(_ name: String, _ directories: [String]) -> String? {
  let file = name.hasSuffix(".tla") ? name : name + ".tla"
  let explicit = file.hasPrefix("/") || file.hasPrefix("./") || file.hasPrefix("../")
  let paths = explicit ? [file] : directories.map { ($0 as NSString).appendingPathComponent(file) }
  return paths.first(where: FileManager.default.fileExists)
}

private func emitWarning(_ warning: ObligationWarning, _ options: ProofArguments) {
  switch warning.channel {
  case .stdout:
    FileHandle.standardOutput.write(Data((warning.text + "\n").utf8))
  case .toolbox, .toolboxOnly:
    if options.toolbox {
      toolboxMessage(["type:warning", "msg:\(warning.text)"])
    } else if warning.channel != .toolboxOnly {
      FileHandle.standardError.write(Data((warning.text + "\n").utf8))
    }
  case .stderr:
    FileHandle.standardError.write(Data((warning.text + "\n").utf8))
  case .error:
    break
  }
}

private func getCharacterPosition(_ source: String, _ index: String.Index) -> (line: Int, column: Int) {
  let prefix = source[..<index]
  let line = prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
  let lineStart = prefix.lastIndex(of: "\n").map { source.index(after: $0) } ?? source.startIndex
  return (line, source.distance(from: lineStart, to: index) + 1)
}

private func reportTabCharacter(_ source: String, _ path: String, _ options: ProofArguments) -> Int? {
  guard let tabIndex = source.firstIndex(of: "\t") else { return nil }
  let tabPosition = getCharacterPosition(source, tabIndex)
  let tabReason = "Unexpected TAB character. TLAPS does not handle TAB characters in source files."
  let eofReason = "Unexpected EOF"
  var eofLine = tabPosition.line
  var eofColumn = tabPosition.column
  if let tokens = try? tokenizeSyntax(source, isTlapm: true), tokens.count >= 2 {
    let last = tokens[tokens.count - 2]
    eofLine = last.line
    eofColumn = last.endColumn + 1
  }
  let tabLocus = Locus(
    file: path, startLine: tabPosition.line, startColumn: tabPosition.column,
    endLine: tabPosition.line, endColumn: tabPosition.column + 1)
  let eofLocus = Locus(
    file: path, startLine: eofLine, startColumn: eofColumn,
    endLine: eofLine, endColumn: eofColumn + 1)
  let failures = [(tabLocus, tabReason), (eofLocus, eofReason)]
  for (locus, reason) in failures {
    let text = "\(getLocusText(locus))\n\(reason)"
    proofError(text)
    if options.toolbox {
      toolboxMessage(["type:warning", "msg:\(text)\n"])
    }
  }
  let parseMessage = "Could not parse \(jsonString(path)) successfully."
  proofError("File \"<unknown>\":\nError: \(parseMessage)")
  proofError(" tlapm ending abnormally with Failure(\"Module.Parser.parse_file\")\n")
  if options.toolbox {
    let message =
      "\(eofReason)\n\n\n\(tabReason)\n\n"
    toolboxMessage([
      "type:warning",
      "msg:\(getLocusText(eofLocus))\n\n\(message)",
    ])
  }
  return 3
}

func inspectObligations(
  _ options: ProofArguments, virtualSource: (name: String, path: String, source: String)? = nil,
  onUnproved: (([PrintedObligation]) -> Void)? = nil
) throws -> Int {
  let directories =
    ["."] + options.includes + options.files.map { ($0 as NSString).deletingLastPathComponent }
  var reports: [ProofModuleInput] = []
  for file in options.files.reversed() {
    let path: String
    let input: String
    if let virtualSource, file == virtualSource.name {
      path = virtualSource.path
      input = virtualSource.source
    } else {
      guard let located = obligationLocate(file, directories) else {
        proofError(
          "File \"<unknown>\":\nError: File \"\(file)\" not found\n tlapm ending abnormally with Failure(\"Module.Parser.parse_file\")\n"
        )
        if options.toolbox {
          toolboxMessage(["type:warning", "msg:File \"<unknown>\"\n\nFile \(file) not found\n\n"])
        }
        return 3
      }
      guard let text = try? String(contentsOfFile: located, encoding: .utf8) else {
        return 3
      }
      path = located
      input = text
    }
    if let status = reportTabCharacter(input, path, options) { return status }
    var loadedSources = Set<String>()
    let loadModule: (String) -> ObligationInput? = { name in
      if let modulePath = obligationLocate(name, directories),
        let source = try? String(contentsOfFile: modulePath, encoding: .utf8)
      {
        loadedSources.insert(modulePath)
        return ObligationInput(file: modulePath, source: source)
      }
      let moduleName = name.hasSuffix(".tla") ? String(name.dropLast(4)) : name
      guard let source = TLAPM_LIBRARY[moduleName] else { return nil }
      return ObligationInput(file: "\(moduleName).tla", source: source)
    }
    let lines = LineRange(start: options.start, end: options.end == 0 ? Int.max : options.end)
    var errorSettings: [ObligationWarning] = []
    let obligationOptions = ObligationOptions(
      isRecursionOpaque: nil, lines: lines,
      onWarning: { warning in
        if warning.channel == .error { errorSettings.append(warning) }
        else { emitWarning(warning, options) }
      },
      printing: tlapmPrinterOptions(options),
      isContextPruned: nil)
    do {
      let modules = try getObligations(
        [ObligationInput(file: path, source: input)], loadModule, obligationOptions)
      for module in modules {
        var sources = loadedSources
        sources.insert(path)
        reports.append(
          InspectedProofModule(
            name: module.name, location: module.location, obligations: module.obligations,
            summary: module.summary, file: path, sources: sources))
      }
    } catch let error as TlaProofError {
      proofError(" tlapm ending abnormally with \(error.exception)\n")
      if options.toolbox {
        let lastLocus = errorSettings.last?.locus
        let locationText = lastLocus.map(getLocusText)
        let message = errorSettings.reversed().map { "\($0.text)\n\n" }.joined()
        let msg = "\(locationText.map { $0 + "\n\n" } ?? "")\(message)t tlapm"
        _ = msg
        if message.isEmpty {
          toolboxMessage([
            "type:error", "url:http://tla.msr-inria.inria.fr/bugs",
            "msg:Oops, this seems to be a bug in TLAPM.\nPlease give feedback to developers.\n\n\n \(error.exception)\n",
          ])
        } else {
          toolboxMessage([
            "type:warning",
            "msg:\(locationText.map { $0 + "\n\n" } ?? "")\(message)",
          ])
        }
      }
      return 3
    }
  }
  var statuses: [Int] = []
  let fingerprintStore = FingerprintStore()
  for report in reports {
    let directory = tlapmFingerprintDirectory(options, moduleName: report.name)
    let fingerprintsPath = (directory as NSString).appendingPathComponent("fingerprints")
    let fingerprints = try loadTlapmModuleFingerprints(
      options, moduleName: report.name, total: report.summary.total)
    for (key, value) in fingerprints { fingerprintStore.table[key] = value }
    if options.has("--summary") {
      print(
        formatSummary(
          ModuleObligations(
            name: report.name, location: report.location,
            obligations: report.obligations, summary: report.summary)))
    }
    let count = report.obligations.count
    if options.toolbox {
      for obligation in report.obligations {
        let locus = obligation.locus.map(formatLocus) ?? ""
        var fields = [
          "type:obligation", "id:\(obligation.id)", "loc:\(locus)", "status:to be proved",
        ]
        if options.has("--printallobs") { fields.append("obl:\(obligation.text)") }
        toolboxMessage(fields)
      }
      toolboxMessage(["type:obligationsnumber", "count:\(count)"])
    }
    if options.has("--strict") {
      let missing = report.summary.absent
      let omitted = report.summary.omitted
      if !options.has("--summary") {
        for gap in missing {
          proofError("Missing proof at \(getLocusText(gap))")
        }
        for gap in omitted {
          proofError("Omitted proof at \(getLocusText(gap))")
        }
      }
      let incomplete = !missing.isEmpty || !omitted.isEmpty
      if incomplete {
        proofError(
          "\(getAtPrefix(report.location))[ERROR]: Proof incomplete in module \(jsonString(report.name)): \(missing.count) missing, \(omitted.count) omitted proof step(s).")
      }
      let empty = (options.start > 0 || options.end < .max) && count == 0
      if empty {
        proofError(
          "\(getAtPrefix(report.location))[ERROR]: No proof obligation found for the selected target.")
      }
      if incomplete { statuses.append(11) }
      if empty { statuses.append(12) }
    }
    if !options.processing { continue }
    try saveHistory(fingerprintsPath, report.sources)
    let failed = try runProveModule(
      report, directory, fingerprintsPath, options, fingerprintStore, onUnproved: onUnproved)
    if failed && options.has("--strict") {
      statuses.append(10)
    }
    if failed && !options.has("--strict") && !options.toolbox {
      printUnprovedEnding()
      return 3
    }
  }
  return statuses.filter { $0 != 0 }.min() ?? 0
}
