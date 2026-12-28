import Foundation

public struct XmlCommandOutput {
  public let stdout: String
  public let stderr: String
  public let status: Int32
}

private let xmlExportArgsParsingFailure: Int32 = 1
private let xmlExportSpecParsingFailure: Int32 = 2

private let xmlExportUsageOptions: [(String, String)] = [
  ("-I", "Include; use given directory path to resolve module dependencies."),
  ("-help", "Print this usage information."),
  ("-o", "Offline mode; skip XML schema validation step."),
  (
    "-r",
    "Restrict mode; include only declarations and definitions of the specified module, excluding extended or instantiated modules."
  ),
  ("-t", "Terse; format XML output without tabs or newlines."),
  (
    "-u",
    "Uncomment; process boxed comments and single-line comments (\\*) in pre-comments to extract their content."
  ),
]

private let xmlExportUsageTips = [
  "Only one root TLA+ file can be parsed per run.",
  "Multiple directory search paths can be given by providing multiple -I arguments.",
  "XML schema validation does not require network access.",
]

private func xmlBold(_ word: String) -> String {
  "\u{1B}[1m\(word)\u{1B}[0m"
}

private let xmlExportUsage: String = {
  var lines: [String] = [
    "",
    xmlBold("NAME"),
    "",
    "\ttla2sany.xml.XMLExporter - Emit SANY's parse tree as XML - Version 2.2 created 08 July 2020",
    "",
    "",
    xmlBold("SYNOPSIS"),
    "",
    "\t\(xmlBold("tla2sany.xml.XMLExporter")) [\(xmlBold("-Iortu"))] [\(xmlBold("-help"))] FILE",
    "",
    xmlBold("DESCRIPTION"),
    "",
    "\tGiven a TLA+ file, parse that file with SANY then translate the module's semantic parse tree to XML, including all the modules depended on. The XML is printed to stdout and its output format is given by an XML Schema file (.xsd) found at https://proofs.tlapl.us/doc/web/sany.xsd.",
    "",
    xmlBold("OPTIONS"),
    "",
  ]
  for (name, description) in xmlExportUsageOptions {
    lines.append("\t\(xmlBold(name))")
    lines.append("\t\t\(description)")
  }
  lines.append("")
  lines.append(xmlBold("TIPS"))
  lines.append("")
  for tip in xmlExportUsageTips {
    lines.append("\t\(tip)")
    lines.append("")
  }
  lines.append("")
  return lines.joined(separator: "\n")
}()

private enum XmlExportArgumentError: String {
  case noFile = "no-file"
  case missingInclude = "missing-include"
  case severalFiles = "several-files"

  var message: String {
    switch self {
    case .noFile: return "at least one .tla file must be given"
    case .missingInclude:
      return "the -I flag must be followed by a directory and at least one .tla file"
    case .severalFiles: return "Only one TLA file to check allowed!"
    }
  }

  var line174: Int {
    switch self {
    case .noFile: return 59
    case .missingInclude: return 71
    case .severalFiles: return 83
    }
  }
}

private struct XmlExportArgs {
  var flags = Set<String>()
  var includes: [String] = []
  var error: XmlExportArgumentError? = nil
}

private func parseXmlExportArgs(_ args: [String], flagNames: Set<String>) -> XmlExportArgs {
  var parsed = XmlExportArgs()
  if args.isEmpty {
    parsed.error = .noFile
    return parsed
  }
  var lastFlagIndex = -1
  var index = 0
  while index < args.count - 1 {
    if flagNames.contains(args[index]) {
      parsed.flags.insert(args[index])
      lastFlagIndex = index
      index += 1
      continue
    }
    if args[index] != "-I" {
      index += 1
      continue
    }
    index += 1
    if index > args.count - 2 {
      parsed.error = .missingInclude
      return parsed
    }
    parsed.includes.append(args[index])
    lastFlagIndex = index
    index += 1
  }
  if lastFlagIndex != args.count - 2 { parsed.error = .severalFiles }
  return parsed
}

private func xmlPath(_ directory: String, _ file: String) -> String {
  if directory.isEmpty { return file }
  return directory.hasSuffix("/") ? directory + file : directory + "/" + file
}

private func xmlResolvePath(_ directory: String, _ file: String) -> String {
  if file.hasPrefix("/") { return URL(fileURLWithPath: file).standardizedFileURL.path }
  if directory.hasPrefix("/") { return URL(fileURLWithPath: xmlPath(directory, file)).standardizedFileURL.path }
  let cwd = FileManager.default.currentDirectoryPath
  return URL(fileURLWithPath: xmlPath(xmlPath(cwd, directory), file)).standardizedFileURL.path
}

private func xmlReadFile(_ path: String) -> String? {
  try? String(contentsOfFile: path, encoding: .utf8)
}

private func findXmlModuleFile(_ name: String, _ directories: [String]) -> String? {
  let file = "\(name).tla"
  for directory in directories {
    let path = xmlResolvePath(directory, file)
    if FileManager.default.fileExists(atPath: path) { return path }
  }
  return nil
}

private func getXmlExporterToolJar(_ classPath: String?) -> String? {
  guard let classPath else { return nil }
  return classPath.split(separator: ":").map(String.init).first { $0.hasSuffix(".jar") }
}

private func getXmlJarVersion(_ jar: String?) -> TlcVersion {
  guard let jar, FileManager.default.fileExists(atPath: jar) else { return .master }
  let resolved = URL(fileURLWithPath: jar).resolvingSymlinksInPath().path
  if let data = FileManager.default.contents(atPath: resolved),
    let text = String(data: data, encoding: .isoLatin1),
    text.contains("X-Git-Tag: v1.7.4")
  {
    return .v174
  }
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
  process.arguments = ["-p", resolved, "META-INF/MANIFEST.MF"]
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = FileHandle.nullDevice
  do {
    try process.run()
    process.waitUntilExit()
  } catch {
    return .master
  }
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  guard let manifest = String(data: data, encoding: .utf8),
    let range = manifest.range(of: #"(?m)^X-Git-Tag: *(\S*)"#, options: .regularExpression)
  else { return .master }
  return manifest[range].hasSuffix("v1.7.4") ? .v174 : .master
}

private struct XmlLaunch {
  var args: [String]
  var version: TlcVersion
}

private func getXmlExporterLaunch(_ args: [String]) -> XmlLaunch? {
  var classPath: String?
  var explicitVersion: TlcVersion?
  var index = 0
  while index < args.count {
    let argument = args[index]
    if argument.hasPrefix("-D") {
      if argument.hasPrefix("-Dtla-ts.tlc=") {
        explicitVersion = argument == "-Dtla-ts.tlc=1.7.4" ? .v174 : .master
      }
      index += 1
      continue
    }
    if argument == "-cp" || argument == "-classpath" || argument == "--class-path" {
      index += 1
      if index < args.count { classPath = args[index] }
      index += 1
      continue
    }
    if argument == "-jar" {
      return nil
    }
    if argument.hasPrefix("-X") {
      index += 1
      continue
    }
    if index > 0 || argument == "tlc2.TLC" || argument == "tla2sany.xml.XMLExporter" {
      guard argument == "tla2sany.xml.XMLExporter" else { return nil }
      let version = explicitVersion ?? getXmlJarVersion(getXmlExporterToolJar(classPath))
      return XmlLaunch(args: Array(args.dropFirst(index + 1)), version: version)
    }
    index += 1
  }
  return nil
}

private final class XmlReport {
  var text = ""
  func write(_ text: String) { self.text += text }
  func log(_ text: String) { self.text += text + "\n" }
}

private func reportXmlFailure(
  _ report: XmlReport, name: String, location: SanyMessageLocation, message: String,
  parseError: String? = nil, isTlc174: Bool, isToolOutputDiscarded: Bool
) {
  if let parseError, !isTlc174 && !isToolOutputDiscarded {
    report.log(parseError)
  }
  report.log("\nFatal errors while parsing TLA+ spec in file \(name)\n")
  if isTlc174 {
    report.log("tla2sany.semantic.AbortException")
    report.write(
      "*** Abort messages: 1\n\n\(formatSanyLocation(location))\n\n\(message)\n\n\n")
    return
  }
  report.log("\(formatSanyLocation(location))\n\n\(message)")
  let fatal = SanyMessage(location: location, text: message, isWarning: false)
  report.log(formatSanyErrors([fatal]))
}

private struct XmlSanyAnalysis {
  var report: XmlReport
  var specification: SanySpecification?
  var isFailed: Bool
}

private func analyzeXmlSany(
  rootName: String, fileName: String, source: String?, directories: [String],
  version: TlcVersion, isXmlExport: Bool
) -> XmlSanyAnalysis {
  let report = XmlReport()
  let isTlc174 = version == .v174
  let standardVersion = isTlc174 ? "1.7.4" : "master"
  let nameForMessages = fileName
  var isFailed = false
  func loadSource(_ moduleName: String) -> String? {
    if let path = findXmlModuleFile(moduleName, ["."] + directories) {
      return xmlReadFile(path)
    }
    return getSanyStandardModuleText(moduleName, version: standardVersion)
  }
  guard let source else {
    reportXmlFailure(
      report, name: nameForMessages, location: .unknown,
      message: "Cannot find source file for module \(rootName)", isTlc174: isTlc174,
      isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  let parseFailure: (String) -> XmlSanyAnalysis = { parseError in
    reportXmlFailure(
      report, name: nameForMessages, location: .module(rootName),
      message: "Could not parse module \(rootName) from file \(fileName.replacingOccurrences(of: "\\.tla$", with: "", options: .regularExpression)).tla",
      parseError: parseError, isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  if isTlc174, let parseError = getSany174LexicalError(source) {
    return parseFailure(parseError)
  }
  let rootAst: SyntaxModule
  do {
    rootAst = try parse(source, .sany)
  } catch let error as SyntaxParseError {
    return parseFailure(getSanyParseError(source) ?? "***Parse Error***\n\(error.message)")
  } catch let error as SyntaxLexerError {
    return parseFailure(getSanyParseError(source) ?? "***Parse Error***\n\(error.message)")
  } catch {
    return parseFailure("\(error)")
  }
  let rootModuleName = rootAst.name
  if rootModuleName != rootName {
    reportXmlFailure(
      report, name: nameForMessages, location: .unknown,
      message:
        "File name '\(rootName)' does not match the name '\(rootModuleName)' of the top level module it contains.",
      isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  let localModules = Set(collectSanyModuleNames(rootAst))
  for dependency in collectSanyModuleDependencies(rootAst)
  where !localModules.contains(dependency.name) {
    if loadSource(dependency.name) != nil { continue }
    reportXmlFailure(
      report, name: nameForMessages, location: .module(dependency.importer),
      message:
        "Cannot find source file for module \(dependency.name) imported in module \(dependency.importer).",
      isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  let parsed: [SanyParsedSource]
  do {
    parsed = try parseSanySpecification(source, loadModule: loadSource)
  } catch let error as SyntaxError {
    reportXmlFailure(
      report, name: nameForMessages, location: .module(rootName),
      message:
        "Could not parse module \(rootName) from file \(fileName.replacingOccurrences(of: "\\.tla$", with: "", options: .regularExpression)).tla",
      parseError: getSanyParseError(source) ?? "***Parse Error***\n\(error.message)",
      isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  } catch {
    reportXmlFailure(
      report, name: nameForMessages, location: .unknown, message: "\(error)",
      isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  var messagesForReport: [SanyMessage] = []
  let specification: SanySpecification
  do {
    specification = generateSanySpecification(
      parsed,
      options: SanyGenerationOptions(
        onAnalyze: { moduleName in
          if isTlc174 && isXmlExport {
            report.log("Semantic processing of module \(moduleName)")
          }
        },
        onModule: { module, messages in
          var current = messages
          if current.allSatisfy({ $0.isWarning }) {
            var check = LevelCheck(messages: current, isTlc174: isTlc174)
            _ = checkModuleLevels(module, check)
            current = check.messages
          }
          let newMessages = current.count > messagesForReport.count
            ? Array(current.dropFirst(messagesForReport.count)) : current
          messagesForReport = current
          if newMessages.isEmpty { return }
          if newMessages.contains(where: { !$0.isWarning }) { isFailed = true }
          if isTlc174 {
            report.log("Semantic errors:\n\n\(formatSanyErrors(current))")
            return
          }
          let errors = newMessages.filter { !$0.isWarning }
          if errors.isEmpty { return }
          report.log("Semantic errors:\n\n*** Errors: \(errors.count)\n")
          for error in errors {
            report.log("\(formatSanyLocation(error.location))\n\n\(error.text)\n\n")
          }
        },
        version: isTlc174 ? "1.7.4" : nil))
  } catch {
    reportXmlFailure(
      report, name: nameForMessages, location: .unknown, message: "\(error)",
      isTlc174: isTlc174, isToolOutputDiscarded: isTlc174 && isXmlExport)
    return XmlSanyAnalysis(report: report, specification: nil, isFailed: true)
  }
  return XmlSanyAnalysis(report: report, specification: specification, isFailed: isFailed)
}

private func writeXmlOutput(
  _ specification: SanySpecification, options: XmlExportOptions
) -> XmlCommandOutput {
  do {
    return XmlCommandOutput(stdout: try exportSanyXml(specification, options: options), stderr: "", status: 0)
  } catch let error as XmlExportError {
    let text =
      error.exitCode == 1
      ? "\(error.unwound)Exception in thread \"main\" \(error.message)"
      : "ERROR: \(error.message)"
    return XmlCommandOutput(stdout: "", stderr: text + "\n", status: error.exitCode)
  } catch {
    return XmlCommandOutput(stdout: "", stderr: "ERROR: \(error)\n", status: 1)
  }
}

private func printXmlUsageError(_ message: String) -> XmlCommandOutput {
  XmlCommandOutput(
    stdout: "", stderr: "ERROR: \(message)\n\(xmlExportUsage)", status: xmlExportArgsParsingFailure)
}

private func xmlMissingFileOutput(
  _ includes: [String], _ fileName: String
) -> String {
  let cwd = FileManager.default.currentDirectoryPath
  var directories = [cwd]
  directories.append(contentsOf: includes)
  return
    "File does not exist: \(cwd)/./\(fileName) while looking in these directories: \(directories.joined(separator: ", ")), classpath:/tla2sany/StandardModules, classpath:/\n"
}

private func exportXml(_ arguments: [String], classPath: String?) -> XmlCommandOutput {
  let parsed = parseXmlExportArgs(arguments, flagNames: ["-o", "-t", "-r", "-u"])
  if let error = parsed.error {
    return printXmlUsageError(error.message)
  }
  let name = arguments[arguments.count - 1]
  if name == "-help" {
    return XmlCommandOutput(stdout: xmlExportUsage, stderr: "", status: 0)
  }
  let fileName = name.hasSuffix(".tla") ? name : "\(name).tla"
  let directories = ["."] + parsed.includes
  let path = directories.map { xmlResolvePath($0, fileName) }
    .first { FileManager.default.fileExists(atPath: $0) }
  let rootName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
  var stderr = ""
  if path == nil && !hasSanyStandardModule(rootName, version: "master") {
    stderr += xmlMissingFileOutput(parsed.includes, fileName)
  }
  let source = path.flatMap(xmlReadFile) ?? getSanyStandardModuleText(rootName)
  let analysis = analyzeXmlSany(
    rootName: rootName, fileName: name, source: source, directories: parsed.includes,
    version: .master, isXmlExport: true)
  stderr += analysis.report.text
  if analysis.isFailed || analysis.specification == nil {
    stderr += "ERROR: Failed to parse module.\n"
    return XmlCommandOutput(stdout: "", stderr: stderr, status: xmlExportSpecParsingFailure)
  }
  var output = writeXmlOutput(
    analysis.specification!,
    options: XmlExportOptions(
      version: .master, isRestricted: parsed.flags.contains("-r"),
      isUncommented: parsed.flags.contains("-u"), isTerse: parsed.flags.contains("-t")))
  if !stderr.isEmpty { output = XmlCommandOutput(stdout: output.stdout, stderr: stderr + output.stderr, status: output.status) }
  return output
}

private func printXmlExporterException(_ exception: String, line: Int) -> XmlCommandOutput {
  XmlCommandOutput(
    stdout: "",
    stderr:
      "Exception in thread \"main\" \(exception)\n\tat tla2sany.xml.XMLExporter.main(XMLExporter.java:\(line))\n",
    status: 1)
}

private func exportXml174(_ arguments: [String], classPath: String?) -> XmlCommandOutput {
  let parsed = parseXmlExportArgs(arguments, flagNames: ["-o"])
  if let error = parsed.error {
    return printXmlExporterException(
      "java.lang.IllegalArgumentException: \(error.message)", line: error.line174)
  }
  let name = arguments[arguments.count - 1]
  let fileName = name.replacingOccurrences(of: "\\.tla$", with: "", options: [.regularExpression, .caseInsensitive]) + ".tla"
  let libraries = (parsed.includes.isEmpty ? ["/"] : parsed.includes).map {
    $0.hasSuffix("/") ? $0 : $0 + "/"
  }
  let directories = ["."] + parsed.includes
  let path = directories.map { xmlResolvePath($0, fileName) }
    .first { FileManager.default.fileExists(atPath: $0) }
  let rootName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
  if path == nil && !hasSanyStandardModule(rootName, version: "1.7.4") {
    var stderr = "File does not exist: "
    let last = libraries.last ?? "/"
    let shown = last.hasPrefix("/") ? xmlPath(last, fileName) : FileManager.default.currentDirectoryPath + "/" + xmlPath(last, fileName)
    stderr += shown
    var search = libraries
    if let jar = getXmlExporterToolJar(classPath) {
      let jarPath = FileManager.default.fileExists(atPath: jar)
        ? URL(fileURLWithPath: jar).resolvingSymlinksInPath().path
        : URL(fileURLWithPath: jar).standardizedFileURL.path
      search.append("jar:file:\(jarPath)!/tla2sany/StandardModules/")
    }
    stderr += " while looking in these directories: \(search.joined(separator: ", "))\n"
    return XmlCommandOutput(stdout: "", stderr: stderr, status: 0)
  }
  let source = path.flatMap(xmlReadFile) ?? getSanyStandardModuleText(rootName, version: "1.7.4")
  let analysis = analyzeXmlSany(
    rootName: rootName, fileName: name, source: source, directories: parsed.includes,
    version: .v174, isXmlExport: true)
  var stderr = analysis.report.text
  guard let specification = analysis.specification else {
    let moduleName = path.flatMap(xmlReadFile).flatMap { text in
      getSany174LexicalError(text) == nil ? (try? parse(text, .sany))?.name : nil
    }
    stderr +=
      "Exception in thread \"main\" tla2sany.xml.XMLExportingException: spec \(moduleName ?? "null") is malformed - does not have a root module\n\tat tla2sany.xml.XMLExporter.main(XMLExporter.java:110)\n"
    return XmlCommandOutput(stdout: "", stderr: stderr, status: 1)
  }
  var output = writeXmlOutput(
    specification,
    options: XmlExportOptions(
      version: .v174, isRestricted: false, isUncommented: false, isTerse: true))
  if !stderr.isEmpty {
    output = XmlCommandOutput(stdout: output.stdout, stderr: stderr + output.stderr, status: output.status)
  }
  return output
}

public enum XmlExportCommand {
  public static func launch(arguments: [String]) -> XmlCommandOutput? {
    guard let launch = getXmlExporterLaunch(arguments) else { return nil }
    let classPath: String? = {
      var index = 0
      while index < arguments.count {
        if arguments[index] == "-cp" || arguments[index] == "-classpath"
          || arguments[index] == "--class-path"
        {
          return index + 1 < arguments.count ? arguments[index + 1] : nil
        }
        index += 1
      }
      return nil
    }()
    return launch.version == .v174
      ? exportXml174(launch.args, classPath: classPath)
      : exportXml(launch.args, classPath: classPath)
  }
}
