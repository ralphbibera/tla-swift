/// tla-ts src/cli/xml-exporter.ts
import Foundation

private let xmlExportUsage: String = {
  let options = [
    ["-I", "Include; use given directory path to resolve module dependencies."],
    ["-help", "Print this usage information."],
    ["-o", "Offline mode; skip XML schema validation step."],
    [
      "-r",
      "Restrict mode; include only declarations and definitions of the specified module, excluding extended or instantiated modules.",
    ],
    ["-t", "Terse; format XML output without tabs or newlines."],
    [
      "-u",
      "Uncomment; process boxed comments and single-line comments (\\*) in pre-comments to extract their content.",
    ],
  ]
  let tips = [
    "Only one root TLA+ file can be parsed per run.",
    "Multiple directory search paths can be given by providing multiple -I arguments.",
    "XML schema validation does not require network access.",
  ]
  var lines = [
    "",
    getBold("NAME"),
    "",
    "\ttla2sany.xml.XMLExporter - Emit SANY's parse tree as XML - Version 2.2 created 08 July 2020",
    "",
    "",
    getBold("SYNOPSIS"),
    "",
    "\t\(getBold("tla2sany.xml.XMLExporter")) [\(getBold("-Iortu"))] [\(getBold("-help"))] FILE",
    "",
    getBold("DESCRIPTION"),
    "",
    "\tGiven a TLA+ file, parse that file with SANY then translate the module's semantic parse tree to XML, including all the modules depended on. The XML is printed to stdout and its output format is given by an XML Schema file (.xsd) found at https://proofs.tlapl.us/doc/web/sany.xsd.",
    "",
    getBold("OPTIONS"),
    "",
  ]
  for option in options {
    lines.append("\t\(getBold(option[0]))\n\t\t\(option[1])")
  }
  lines.append("")
  lines.append(getBold("TIPS"))
  lines.append("")
  for tip in tips {
    lines.append("\t\(tip)")
    lines.append("")
  }
  lines.append("")
  return lines.joined(separator: "\n")
}()

private func printXmlExportUsageError(_ message: String) -> Int {
  writeStderr("ERROR: \(message)\n\(xmlExportUsage)")
  return XmlExportExitCode.argsParsingFailure
}

private func writeXml(_ specification: SanySpecification, _ options: XmlExportOptions) throws -> Int
{
  do {
    writeStdout(try exportSanyXml(specification, options))
    return ExitStatus.success
  } catch let error as TlaUnsupportedError {
    let exitCode = getErrorExitCode(error)
    let unwound = (error as? TlaJavaException)?.unwound ?? ""
    logStderr(
      exitCode == XmlExportExitCode.uncaughtException
        ? "\(unwound)Exception in thread \"main\" \(try error.message)"
        : "ERROR: \(try error.message)")
    return exitCode
  }
}

private enum XmlArgumentError {
  case noFile
  case missingInclude
  case severalFiles

  var message: String {
    switch self {
    case .noFile:
      return "at least one .tla file must be given"
    case .missingInclude:
      return "the -I flag must be followed by a directory and at least one .tla file"
    case .severalFiles:
      return "Only one TLA file to check allowed!"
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
  var flags: Set<String> = []
  var includes: [String] = []
  var error: XmlArgumentError? = nil
}

private func parseXmlExportArgs(_ args: [String], _ flagNames: Set<String>) -> XmlExportArgs {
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
  if lastFlagIndex != args.count - 2 {
    parsed.error = .severalFiles
  }
  return parsed
}

private func resolveXmlPath(_ directory: String, _ fileName: String) -> String {
  if fileName.utf8.starts(with: "/".utf8) {
    return URL(fileURLWithPath: fileName).standardized.path
  }
  let base =
    directory.utf8.starts(with: "/".utf8)
    ? URL(fileURLWithPath: directory)
    : URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
      directory)
  return base.appendingPathComponent(fileName).standardized.path
}

private func stripTrailingTlaCaseInsensitive(_ name: String) -> String {
  let bytes = Array(name.utf8)
  guard bytes.count >= 4 else { return name }
  let tail = bytes[(bytes.count - 4)...]
  let isMatch =
    tail[tail.startIndex] == 0x2e
    && (tail[tail.startIndex + 1] == 0x74 || tail[tail.startIndex + 1] == 0x54)
    && (tail[tail.startIndex + 2] == 0x6c || tail[tail.startIndex + 2] == 0x4c)
    && (tail[tail.startIndex + 3] == 0x61 || tail[tail.startIndex + 3] == 0x41)
  return isMatch ? String(decoding: bytes[..<(bytes.count - 4)], as: UTF8.self) : name
}

private func getXmlBasename(_ path: String, _ ext: String) -> String {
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

func exportXml(_ args: [String], _ java: JavaProperties) throws -> Int {
  let parsed = parseXmlExportArgs(args, ["-o", "-t", "-r", "-u"])
  if let error = parsed.error {
    return printXmlExportUsageError(error.message)
  }
  let name = args[args.count - 1]
  if name == "-help" {
    writeStdout(xmlExportUsage)
    return ExitStatus.success
  }
  let fileName = hasUtf8Suffix(name, ".tla") ? name : "\(name).tla"
  let directories = ["."] + parsed.includes
  let files = FileManager.default
  let path = directories.lazy.map { resolveXmlPath($0, fileName) }.first {
    files.fileExists(atPath: $0)
  }
  let baseName = String(fileName.dropLast(4))
  if path == nil && !sanyStandardModuleNames.contains(baseName) {
    printMissingFile(files.currentDirectoryPath, "./\(fileName)", parsed.includes)
  }
  let sany = try getSanyReport(
    path ?? fileName,
    createModuleLoader(directories, java),
    SanyReportOptions(fileName: name, isXmlExport: true)
  ).analyze()
  writeStderr(sany.text)
  if sany.isFailed {
    logStderr("ERROR: Failed to parse module.")
    return XmlExportExitCode.specParsingFailure
  }
  guard let specification = sany.specification else {
    logStderr("ERROR: Failed to parse module.")
    return XmlExportExitCode.specParsingFailure
  }
  return try writeXml(
    specification,
    XmlExportOptions(
      version: .master,
      isRestricted: parsed.flags.contains("-r"),
      isUncommented: parsed.flags.contains("-u"),
      isTerse: parsed.flags.contains("-t")))
}

private func printXmlExporterException(_ exception: String, _ line: Int) -> Int {
  logStderr(
    "Exception in thread \"main\" \(exception)\n\tat tla2sany.xml.XMLExporter.main(XMLExporter.java:\(line))"
  )
  return XmlExportExitCode.uncaughtException
}

func exportXml174(_ args: [String], _ java: JavaProperties) throws -> Int {
  let parsed = parseXmlExportArgs(args, ["-o"])
  if let error = parsed.error {
    return printXmlExporterException(
      "java.lang.IllegalArgumentException: \(error.message)", error.line174)
  }
  let name = args[args.count - 1]
  let fileName = "\(stripTrailingTlaCaseInsensitive(name)).tla"
  let libraries = (parsed.includes.isEmpty ? ["/"] : parsed.includes).map(toLibraryPath)
  let directories = ["."] + libraries
  let innerPrintMissingFile: (String) -> Void = { moduleFileName in
    printMissingFile174(
      "\(libraries[libraries.count - 1])\(moduleFileName)", libraries, getToolsJar(java))
  }
  let files = FileManager.default
  let path = directories.lazy.map { resolveXmlPath($0, fileName) }.first {
    files.fileExists(atPath: $0)
  }
  if path == nil && !sany174StandardModuleNames.contains(getXmlBasename(fileName, ".tla")) {
    innerPrintMissingFile(fileName)
    return ExitStatus.success
  }
  let sany = try getSanyReport(
    path ?? fileName,
    reportMissingModules174(createModuleLoader(directories, java), innerPrintMissingFile),
    SanyReportOptions(fileName: name, isXmlExport: true, version: .v174)
  ).analyze()
  writeStderr(sany.text)
  guard let specification = sany.specification else {
    let moduleName = try path.flatMap {
      try getSanyModuleName(try String(contentsOfFile: $0, encoding: .utf8))
    }
    return printXmlExporterException(
      "tla2sany.xml.XMLExportingException: spec \(moduleName ?? "null") is malformed - does not have a root module",
      110)
  }
  return try writeXml(
    specification,
    XmlExportOptions(version: .v174, isRestricted: false, isUncommented: false, isTerse: true))
}
