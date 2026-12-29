/// tla-ts src/sany/report.ts
import Foundation

struct ReportSanyReport {
  let text: String
  let isFailed: Bool
  let specification: SanySpecification?
}

enum SanyModuleOrigin: String {
  case file = "file"
  case rootFile = "root file"
  case standard = "standard"
}

struct SanyReportOptions {
  var fileName: String? = nil
  var describeFile: ((_ moduleName: String, _ origin: SanyModuleOrigin) throws -> String)? = nil
  var isXmlExport: Bool = false
  var version: TlcVersion? = nil
  var rootExtendees: [String]? = nil
  var suppressedCodes: [Int]? = nil
  var errorCodes: [Int]? = nil
  var onPrint: ((_ text: String) -> Void)? = nil
  var onPrintError: ((_ text: String) -> Void)? = nil
}

private struct Validation {
  let text: String
  let isError: Bool
}

private func formatReportMessage(_ message: SanyMessage) -> String {
  "\(formatSanyLocation(message.location))\n\n\(message.text)"
}

private func formatErrors(_ messages: [SanyMessage]) -> String {
  let errors = messages.filter { !$0.isWarning }
  let warnings = messages.filter(\.isWarning)
  var parts: [String] = []
  parts.append(errors.isEmpty ? "" : "*** Errors: \(errors.count)\n\n")
  for error in errors { parts.append("\(formatReportMessage(error))\n\n\n") }
  parts.append(warnings.isEmpty ? "" : "*** Warnings: \(warnings.count)\n\n")
  for warning in warnings { parts.append("\(formatReportMessage(warning))\n\n\n") }
  return parts.joined()
}

private let recordFieldClash = 4802

private let unlintedModules: Set<String> = [
  "FiniteSets",
  "Sequences",
  "Bags",
  "Naturals",
  "Integers",
  "Reals",
  "RealTime",
  "Randomization",
  "TLC",
]

private func getExtendees(_ module: Module) -> [String] {
  var innerNames: Set<String> = []
  var extendees: [String] = []
  func visit(_ current: Module) {
    innerNames.insert(current.name)
    extendees.append(contentsOf: current.extends)
    for inner in current.modules { visit(inner) }
  }
  visit(module)
  return extendees.filter { !innerNames.contains($0) }
}

// HACK: parses a module to find the lines SANY's validation of its PlusCal reads.
private func parseValidatedModule(_ text: String) throws -> ParsedSource? {
  do {
    let tokens = try tokenize(text)
    return ParsedSource(
      text: text, module: try parse(text, .sany, sourceTokens: tokens), tokens: tokens)
  } catch is TlaSyntaxError {
    return nil
  }
}

private func getReportBasename(_ path: String, _ ext: String) -> String {
  let units = Array(path.utf16)
  var end = units.count
  while end > 0 && units[end - 1] == 0x2f { end -= 1 }
  var start = end
  while start > 0 && units[start - 1] != 0x2f { start -= 1 }
  let nameUnits = Array(units[start..<end])
  let extUnits = Array(ext.utf16)
  if !extUnits.isEmpty && nameUnits.count >= extUnits.count
    && nameUnits[(nameUnits.count - extUnits.count)...].elementsEqual(extUnits)
  {
    return String(decoding: nameUnits[..<(nameUnits.count - extUnits.count)], as: UTF16.self)
  }
  return String(decoding: nameUnits, as: UTF16.self)
}

private func splitReportLines(_ text: String) -> [String] {
  let units = Array(text.utf16)
  var lines: [String] = []
  var start = 0
  var index = 0
  while index < units.count {
    let unit = units[index]
    if unit == 0x0d {
      lines.append(String(decoding: units[start..<index], as: UTF16.self))
      if index + 1 < units.count && units[index + 1] == 0x0a { index += 1 }
      index += 1
      start = index
    } else if unit == 0x0a {
      lines.append(String(decoding: units[start..<index], as: UTF16.self))
      index += 1
      start = index
    } else {
      index += 1
    }
  }
  lines.append(String(decoding: units[start..<units.count], as: UTF16.self))
  return lines
}

private func stripTrailingTla(_ name: String) -> String {
  let units = Array(name.utf16)
  let suffix = Array(".tla".utf16)
  if units.count >= suffix.count && units[(units.count - suffix.count)...].elementsEqual(suffix) {
    return String(decoding: units[..<(units.count - suffix.count)], as: UTF16.self)
  }
  return name
}

private func containsSubstring(_ text: String, _ needle: String) -> Bool {
  let haystack = Array(text.utf8)
  let target = Array(needle.utf8)
  guard !target.isEmpty else { return true }
  guard haystack.count >= target.count else { return false }
  let limit = haystack.count - target.count
  for start in 0...limit {
    var matched = true
    for offset in 0..<target.count {
      if haystack[start + offset] != target[offset] {
        matched = false
        break
      }
    }
    if matched { return true }
  }
  return false
}

func getSanyModuleName(_ text: String) throws -> String? {
  getSany174LexicalError(text) == nil ? try parseValidatedModule(text)?.module.name : nil
}

final class ParsedSanyReport {
  private(set) var isAcceptable = false
  private let rootName: String
  private let standardModules: OrderedMap<String, String>
  private let name: String
  private let source: String?
  private let options: SanyReportOptions
  private var lines: [String] = []
  private let isTlc174: Bool
  private let isToolOutputDiscarded: Bool
  private let describeFile: ((_ moduleName: String, _ origin: SanyModuleOrigin) throws -> String)?
  private let origins = OrderedMap<String, SanyModuleOrigin>()
  private var isFailed = false
  private var parseMessages: [SanyMessage] = []
  private var isParseReported = false
  private var isParseAborted = false
  private var session: PcalSession?
  private let loadedModules = OrderedMap<String, ParsedSource>()
  private var validations: [Validation] = []
  private var parsed: [ParsedSanySource]?
  private var isShared = false

  init(
    _ rootPath: String,
    _ loadModule: (String) throws -> String?,
    _ options: SanyReportOptions = SanyReportOptions()
  ) throws {
    self.options = options
    rootName = getReportBasename(rootPath, ".tla")
    standardModules = getSanyStandardModules(options.version ?? .master)
    name = options.fileName ?? rootName
    let isRootFile = FileManager.default.fileExists(atPath: rootPath)
    source =
      isRootFile
      ? String(decoding: try Data(contentsOf: URL(fileURLWithPath: rootPath)), as: UTF8.self)
      : standardModules.get(rootName)
    isTlc174 = options.version == .v174
    isToolOutputDiscarded = isTlc174 && options.isXmlExport
    describeFile = options.describeFile
    origins.set(rootName, isRootFile ? .file : .standard)
    session = createPcalSession { [weak self] text in self?.log(text) }

    do {
      guard let source else {
        throw TlaSanyFatalError("Cannot find source file for module \(name)", nil)
      }
      try loadValidatedModule(rootName, source)
      let parseOptions = SanyParseOptions(
        rootFileName: rootName,
        rootFilePath: options.isXmlExport ? "\(stripTrailingTla(name)).tla" : nil,
        onParse: { [self] moduleName in
          if let describeFile = self.describeFile {
            self.log(
              "Parsing file \(try describeFile(moduleName, self.origins.get(moduleName) ?? .file))")
          }
          if moduleName == self.rootName {
            try self.validate(self.rootName)
          }
          self.printValidations()
        },
        version: options.version,
        rootExtendees: options.rootExtendees,
        parsedSources: loadedModules)
      let result = try parseSanySpecification(
        source,
        { moduleName in try self.loadSource(moduleName, loadModule) },
        parseOptions)
      parsed = result
    } catch {
      try reportFailure(error)
      parsed = nil
    }

    let lintedNames = getLintedNames()
    isAcceptable =
      parsed != nil
      && !isFailed
      && !options.isXmlExport
      && !isTlc174
      && parseMessages.allSatisfy(\.isWarning)
      && isLintClean(parsed ?? [], Set(lintedNames))
  }

  private func write(_ text: String) {
    lines.append(text)
    options.onPrint?(text)
  }

  private func log(_ text: String) {
    write("\(text)\n")
  }

  private func warn(_ text: String) {
    if !options.isXmlExport { log(text) }
  }

  private func printValidations() {
    let pending = validations
    validations.removeAll()
    for validation in pending {
      if validation.isError {
        options.onPrintError?("\(validation.text)\n")
      } else {
        log(validation.text)
      }
    }
  }

  private func validate(_ moduleName: String) throws {
    guard let session,
      let loaded = loadedModules.get(moduleName),
      let range = loaded.module.location.range
    else { return }
    let fileLines = splitReportLines(loaded.text)
    let start = max(0, min(range.start.line - 1, fileLines.count))
    let end = max(start, min(range.end.line, fileLines.count))
    let results = try validatePcalModule(
      session, Array(fileLines[start..<end]), options.version)
    let isTlaChanged = results.has(.tlaDivergenceExists)
    let isPcalChanged = results.has(.pcalDivergenceExists)
    let oneChange: String? =
      isTlaChanged == isPcalChanged
      ? nil
      : "The \(isTlaChanged ? "TLA+ translation" : "PlusCal algorithm") in module \(moduleName) has changed since its last translation."
    if isTlc174 {
      let warning =
        isTlaChanged && isPcalChanged
        ? "The PlusCal algorithm and its TLA+ translation in module \(moduleName) filename since the last translation."
        : oneChange
      if let warning {
        validations.append(Validation(text: "!! WARNING: \(warning)", isError: false))
      } else if results.has(.errorEncountered) {
        validations.append(
          Validation(
            text:
              "A unexpected problem was encountered attempting to validate the specification for \(moduleName)",
            isError: true))
      }
      return
    }
    let text: String? =
      isTlaChanged && isPcalChanged
      ? "Both the PlusCal algorithm and its TLA+ translation in module \(moduleName) have changed since the last translation."
      : (oneChange
        ?? (results.has(.errorEncountered)
          ? "An unexpected problem was encountered attempting to validate the specification for \(moduleName)"
          : nil))
    guard let text else { return }
    let isWarning = !results.has(.errorEncountered) || isTlaChanged || isPcalChanged
    if parseMessages.contains(where: { $0.text == text }) { return }
    parseMessages.append(
      SanyMessage(location: .module(moduleName), text: text, isWarning: isWarning, code: nil))
  }

  private func loadValidatedModule(_ moduleName: String, _ text: String) throws {
    if options.isXmlExport || loadedModules.has(moduleName) { return }
    guard let parsed = try parseValidatedModule(text), parsed.module.name == moduleName else {
      return
    }
    let extenders = loadedModules.entries.filter {
      getExtendees($0.value.module).contains(moduleName)
    }
    loadedModules.set(moduleName, parsed)
    for _ in extenders { try validate(moduleName) }
    for item in getExtendees(parsed.module).filter({ $0 != moduleName && loadedModules.has($0) }) {
      try validate(item)
    }
  }

  private func reportParseMessages() {
    printValidations()
    if isParseReported { return }
    isParseReported = true
    let warnings = parseMessages.filter(\.isWarning)
    if !warnings.isEmpty {
      warn("Warnings (\(warnings.count)) during syntax parsing of \(name):\n\n")
      for warning in warnings { warn("\(formatReportMessage(warning))\n\n\n") }
    }
    if warnings.count == parseMessages.count { return }
    log(formatErrors(parseMessages))
    isFailed = true
    isParseAborted = true
  }

  private func loadSource(
    _ moduleName: String, _ loadModule: (String) throws -> String?
  ) throws -> String? {
    let standard = standardModules.get(moduleName)
    let file = try loadModule(moduleName)
    let extracted: String?
    if file == nil && standard == nil && !isTlc174, let source {
      extracted = extractModule(source, moduleName)
    } else {
      extracted = nil
    }
    let text = file ?? extracted
    origins.set(moduleName, file != nil ? .file : extracted != nil ? .rootFile : .standard)
    if let text { try loadValidatedModule(moduleName, text) }
    return text ?? standard
  }

  private func reportFailure(_ error: any Error) throws {
    if error is PcalRuntimeError {
      isFailed = true
      log("\nFatal errors while parsing TLA+ spec in file \(name)\n")
      log(try (error as? TlaError)?.message ?? String(describing: error))
      log(formatErrors(parseMessages))
      return
    }
    guard let error = error as? TlaSanyFatalError else { throw error }
    isFailed = true
    let fatal = SanyMessage(
      location: error.location.map { .module($0) },
      text: try error.message,
      isWarning: false,
      code: nil)
    let isImageless =
      isTlc174 && (error.parseError.map { containsSubstring($0, " and token \"\" ") } ?? false)
    if let parseError = error.parseError, !isImageless && !isToolOutputDiscarded {
      log(parseError)
    }
    log("\nFatal errors while parsing TLA+ spec in file \(name)\n")
    if isImageless {
      log(
        "java.lang.NullPointerException: Cannot invoke \"String.length()\" because \"str\" is null")
      return
    }
    if isTlc174 {
      log("tla2sany.semantic.AbortException")
      write("*** Abort messages: 1\n\n\(formatReportMessage(fatal))\n\n\n")
      return
    }
    log(formatReportMessage(fatal))
    log(formatErrors(isParseReported ? [fatal] : parseMessages + [fatal]))
  }

  private func analyzeModule(_ moduleName: String) {
    reportParseMessages()
    if (describeFile != nil || isToolOutputDiscarded) && !isParseAborted {
      log("Semantic processing of module \(moduleName)")
    }
  }

  private func getLintedNames() -> [String] {
    guard let parsed else { return [] }
    return parsed.compactMap { parsedSource in
      unlintedModules.contains(parsedSource.module.name) ? nil : parsedSource.module.name
    }
  }

  func analyze() throws -> ReportSanyReport {
    if isShared, var currentParsed = parsed {
      for index in currentParsed.indices {
        let entry = currentParsed[index]
        currentParsed[index].module = try parse(entry.text, .sany, sourceTokens: entry.tokens)
      }
      parsed = currentParsed
    }
    let specification: SanySpecification?
    do {
      if let parsed {
        let parsedSources = parsed.map {
          ParsedSource(text: $0.text, module: $0.module, tokens: $0.tokens)
        }
        specification = try generateSanySpecification(
          parsedSources,
          SanyGenerationOptions(
            onAnalyze: { [self] moduleName in self.analyzeModule(moduleName) },
            onModule: { [self] module, messages in
              if self.isParseAborted { return }
              if messages.items.allSatisfy(\.isWarning) {
                checkSanyModuleLevels(
                  module, SanyLevelCheck(messages: messages, isTlc174: self.isTlc174))
              }
              if messages.items.isEmpty { return }
              if messages.items.contains(where: { !$0.isWarning }) { self.isFailed = true }
              if self.isTlc174 {
                self.log("Semantic errors:\n\n\(formatErrors(messages.items))")
                return
              }
              let warnings = messages.items.filter(\.isWarning)
              if !warnings.isEmpty {
                self.warn("*** Warnings: \(warnings.count)\n")
                for warning in warnings {
                  self.warn("\(formatReportMessage(warning))\n\n\n")
                }
              }
              let errors = messages.items.filter { !$0.isWarning }
              if errors.isEmpty { return }
              self.log("Semantic errors:\n\n*** Errors: \(errors.count)\n")
              for error in errors {
                self.log("\(formatReportMessage(error))\n\n")
              }
            },
            version: options.version))
      } else {
        specification = nil
      }
    } catch {
      try reportFailure(error)
      specification = nil
    }
    if specification != nil { reportParseMessages() }
    if let specification, !isFailed && !options.isXmlExport && !isTlc174 {
      let linted = specification.modules.filter { !unlintedModules.contains($0.name) }
      if describeFile != nil {
        for module in linted { log("Linting of module \(module.name)") }
      }
      let warnings =
        options.suppressedCodes?.contains(recordFieldClash) == true
        ? []
        : linted.flatMap(lintSanyModule)
      let prefix =
        options.errorCodes?.contains(recordFieldClash) == true
        ? "Warning treated as error: "
        : ""
      for warning in warnings { log("\(prefix)\(formatReportMessage(warning))\n\n\n") }
      if !prefix.isEmpty && !warnings.isEmpty { isFailed = true }
    }
    return ReportSanyReport(
      text: lines.joined(),
      isFailed: isFailed,
      specification: isParseAborted ? nil : specification)
  }

  func accept() {
    for parsedSource in parsed ?? [] {
      analyzeModule(parsedSource.module.name)
    }
    reportParseMessages()
    if describeFile != nil {
      for moduleName in getLintedNames() {
        log("Linting of module \(moduleName)")
      }
    }
  }

  // A check renames the names of the modules it reads, so SANY parses them again from their tokens.
  func shareModules() -> OrderedMap<String, ParsedSource> {
    isShared = true
    return OrderedMap(
      (parsed ?? []).map { parsedSource in
        (
          key: parsedSource.text,
          value: ParsedSource(
            text: parsedSource.text, module: parsedSource.module, tokens: parsedSource.tokens)
        )
      })
  }
}

func getSanyReport(
  _ rootPath: String,
  _ loadModule: (String) throws -> String?,
  _ options: SanyReportOptions = SanyReportOptions()
) throws -> ParsedSanyReport {
  try ParsedSanyReport(rootPath, loadModule, options)
}
