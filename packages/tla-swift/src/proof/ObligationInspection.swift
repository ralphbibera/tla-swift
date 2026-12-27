import Foundation

private func obligationLocate(_ name: String, _ directories: [String]) -> String? {
  let file = name.hasSuffix(".tla") ? name : name + ".tla"
  let explicit = file.hasPrefix("/") || file.hasPrefix("./") || file.hasPrefix("../")
  let paths = explicit ? [file] : directories.map { ($0 as NSString).appendingPathComponent(file) }
  return paths.first(where: FileManager.default.fileExists)
}

private func emitWarning(_ warning: ObligationWarning, _ options: ProofArguments) {
  switch warning.channel {
  case .toolbox, .toolboxOnly:
    if options.toolbox {
      toolboxMessage(["type:warning", "msg:\(warning.text)"])
    } else {
      let text = warning.text.hasSuffix("\n") ? warning.text : warning.text + "\n"
      FileHandle.standardError.write(Data(text.utf8))
    }
  case .stderr, .error:
    FileHandle.standardError.write(Data((warning.text + "\n").utf8))
  case .stdout:
    FileHandle.standardOutput.write(Data(warning.text.utf8))
  }
}

func inspectObligations(
  _ options: ProofArguments, virtualSource: (name: String, path: String, source: String)? = nil
) throws -> Int {
  let directories =
    ["."] + options.includes + options.files.map { ($0 as NSString).deletingLastPathComponent }
  var reports: [(name: String, location: Locus?, obligations: [PrintedObligation], summary: ModuleSummary, file: String)] = []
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
    let loadModule: (String) -> ObligationInput? = { name in
      if let modulePath = obligationLocate(name, directories),
        let source = try? String(contentsOfFile: modulePath, encoding: .utf8)
      {
        return ObligationInput(file: modulePath, source: source)
      }
      let moduleName = name.hasSuffix(".tla") ? String(name.dropLast(4)) : name
      guard let source = TLAPM_LIBRARY[moduleName] else { return nil }
      return ObligationInput(file: "\(moduleName).tla", source: source)
    }
    let lines = LineRange(start: options.start, end: options.end == 0 ? Int.max : options.end)
    let obligationOptions = ObligationOptions(
      isRecursionOpaque: nil, lines: lines,
      onWarning: { warning in emitWarning(warning, options) },
      printing: PrinterOptions(),
      isContextPruned: nil)
    let modules = getObligations(
      [ObligationInput(file: path, source: input)], loadModule, obligationOptions)
    for module in modules {
      reports.append(
        (module.name, module.location, module.obligations, module.summary, path))
    }
  }
  var statuses: [Int] = []
  for report in reports {
    _ = try loadTlapmModuleFingerprints(
      options, moduleName: report.name, total: report.summary.total)
    if options.processing { continue }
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
    if !options.has("--strict") { statuses.append(0); continue }
    let missing = report.summary.absent
    let omitted = report.summary.omitted
    if !options.has("--summary") {
      for gap in missing {
        proofError("Missing proof at File \"\(report.file)\", \(getLocusPosition(gap))")
      }
      for gap in omitted {
        proofError("Omitted proof at File \"\(report.file)\", \(getLocusPosition(gap))")
      }
    }
    let incomplete = !missing.isEmpty || !omitted.isEmpty
    if incomplete {
      proofError(
        "\(getLocationText(report.location)):\n[ERROR]: Proof incomplete in module \"\(report.name)\": \(missing.count) missing, \(omitted.count) omitted proof step(s)."
      )
    }
    let empty =
      (options.start > 0 || options.end < .max) && count == 0
    if empty {
      proofError(
        "\(getLocationText(report.location)):\n[ERROR]: No proof obligation found for the selected target."
      )
    }
    if options.processing {
      proofError("Error: proof verification requires TLAPM. Install TLAPS and put tlapm on the PATH.")
      statuses.append(3)
    } else {
      statuses.append(incomplete ? 11 : empty ? 12 : 0)
    }
  }
  if options.processing {
    proofError("Error: proof verification requires TLAPM. Install TLAPS and put tlapm on the PATH.")
    return 3
  }
  return statuses.filter { $0 != 0 }.min() ?? 0
}
