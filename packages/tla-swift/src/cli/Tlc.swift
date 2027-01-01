/// tla-ts src/cli/tlc.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

let tlcExitCodes: [CheckStatus: Int] = [
  .success: ExitStatus.success,
  .assumptionViolation: ExitStatus.assumptionViolation,
  .deadlock: ExitStatus.deadlock,
  .invariantViolation: ExitStatus.safetyViolation,
  .propertyViolation: ExitStatus.safetyViolation,
  .livenessViolation: ExitStatus.livenessViolation,
  .postconditionViolation: ExitStatus.assumptionViolation,
  .periodicViolation: ExitStatus.assumptionViolation,
  .error: ExitStatus.error,
]

func getStateDump(_ dump: DumpArgument, _ isDiffTrace: Bool) -> StateDump {
  guard let format = dump.dotFormat else {
    return StateDump(path: dump.path)
  }
  return StateDump(
    path: dump.path,
    dot: true,
    colorize: format.contains("colorize"),
    actionLabels: format.contains("actionlabels"),
    snapshot: format.contains("snapshot"),
    constrained: format.contains("constrained"),
    stuttering: format.contains("stuttering"),
    strict: format.contains("strict"),
    isDiffTrace: isDiffTrace
  )
}

// Deviation from TLC: Java names the directory by a random unsigned long, and tla-swift by what the directory holds, so that each run of a spec prints the same files.
func getTemporaryName(_ contents: String) throws -> String {
  String(try getTlcFingerprint([.string(.get(contents))]))
}

func tlcIsAbsolute(_ path: String) -> Bool {
  path.hasPrefix("/")
}

func tlcDirname(_ path: String) -> String {
  if path.isEmpty { return "." }
  if !path.contains("/") { return "." }
  var trimmed = path
  while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
  guard let slash = trimmed.lastIndex(of: "/") else { return "." }
  if slash == trimmed.startIndex { return "/" }
  return String(trimmed[..<slash])
}

func tlcBasename(_ path: String, _ suffix: String? = nil) -> String {
  var trimmed = path
  while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
  let base: String
  if let slash = trimmed.lastIndex(of: "/") {
    base =
      slash == trimmed.index(before: trimmed.endIndex)
      ? "/" : String(trimmed[trimmed.index(after: slash)...])
  } else {
    base = trimmed
  }
  if let suffix, base.hasSuffix(suffix), base != suffix {
    return String(base.dropLast(suffix.count))
  }
  return base
}

func tlcDropTlaSuffix(_ path: String) -> String {
  path.hasSuffix(".tla") ? String(path.dropLast(4)) : path
}

func tlcReplaceTlaExtension(_ path: String, _ replacement: String) -> String {
  path.hasSuffix(".tla") ? "\(path.dropLast(4))\(replacement)" : path
}

private func tlcRelativePath(_ from: String, _ to: String) -> String {
  let fromParts = from.split(separator: "/").map(String.init)
  let toParts = to.split(separator: "/").map(String.init)
  var common = 0
  while common < fromParts.count && common < toParts.count && fromParts[common] == toParts[common] {
    common += 1
  }
  let up = Array(repeating: "..", count: fromParts.count - common)
  let down = Array(toParts[common...])
  return (up + down).joined(separator: "/")
}

func tlcRealpath(_ path: String) throws -> String {
  guard let resolved = realpath(path, nil) else {
    let code = errno
    throw TlaFileError(path, tlcErrnoCode(code), String(cString: strerror(code)))
  }
  defer { free(resolved) }
  return String(cString: resolved)
}

private func makePosixFileError(_ path: String, _ number: Int32) -> TlaFileError {
  let code = tlcErrnoCode(number)
  let reason = javaFileErrors[code] ?? String(cString: strerror(number))
  return TlaFileError(path, code, reason)
}

private func checkPathHasNoNullBytes(_ path: String) throws {
  if path.utf8.contains(0) {
    throw TlaFileError(
      path, "ERR_INVALID_ARG_VALUE", "The path must be a string without null bytes")
  }
}

private func writeAllBytes(_ fd: Int32, _ bytes: [UInt8], _ path: String) throws {
  try bytes.withUnsafeBytes { rawBuffer in
    guard let base = rawBuffer.baseAddress else { return }
    var offset = 0
    while offset < rawBuffer.count {
      let written = write(fd, base.advanced(by: offset), rawBuffer.count - offset)
      if written < 0 {
        if errno == EINTR { continue }
        throw makePosixFileError(path, errno)
      }
      offset += written
    }
  }
}

func tlcReadBytes(_ path: String) throws -> [UInt8] {
  try checkPathHasNoNullBytes(path)
  var fd: Int32 = -1
  while true {
    fd = open(path, O_RDONLY | O_CLOEXEC)
    if fd >= 0 { break }
    if errno == EINTR { continue }
    throw makePosixFileError(path, errno)
  }
  defer { close(fd) }
  var info = stat()
  if fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR {
    throw makePosixFileError(path, EISDIR)
  }
  var result: [UInt8] = []
  var buffer = [UInt8](repeating: 0, count: 65536)
  while true {
    let count = buffer.withUnsafeMutableBytes { rawBuffer in
      read(fd, rawBuffer.baseAddress, rawBuffer.count)
    }
    if count > 0 {
      result.append(contentsOf: buffer[0..<count])
    } else if count == 0 {
      return result
    } else if errno != EINTR {
      throw makePosixFileError(path, errno)
    }
  }
}

func tlcReadUtf8File(_ path: String) throws -> String {
  String(decoding: try tlcReadBytes(path), as: UTF8.self)
}

private func tlcErrnoCode(_ code: Int32) -> String {
  switch code {
  case ENOENT: return "ENOENT"
  case ENOTDIR: return "ENOTDIR"
  case EISDIR: return "EISDIR"
  case EACCES: return "EACCES"
  default: return "ERR_\(code)"
  }
}

// TLC creates the metadir before it parses, and prints the real path of each file it extracts there.
private func getRealPath(_ path: String) throws -> String {
  let resolved = tlcOutputResolvePath(path)
  var existing = resolved
  while !FileManager.default.fileExists(atPath: existing) {
    let parent = tlcDirname(existing)
    if parent == existing { break }
    existing = parent
  }
  return tlcOutputJoinPath(try tlcRealpath(existing), tlcRelativePath(existing, resolved))
}

private func getLocatedPath(_ path: String) -> String {
  getJavaPath(tlcIsAbsolute(path) ? path : "\(FileManager.default.currentDirectoryPath)/\(path)")
}

private func isUnreservedFileUriScalar(_ scalar: Unicode.Scalar) -> Bool {
  let value = scalar.value
  if value > 0x7f {
    let properties = scalar.properties
    if properties.generalCategory == .control
      || properties.generalCategory == .format
      || properties.generalCategory == .spaceSeparator
      || properties.generalCategory == .lineSeparator
      || properties.generalCategory == .paragraphSeparator
    {
      return false
    }
    return true
  }
  if (value >= 0x30 && value <= 0x39)
    || (value >= 0x41 && value <= 0x5a)
    || (value >= 0x61 && value <= 0x7a)
  {
    return true
  }
  switch value {
  case 0x5f, 0x2d, 0x2e, 0x21, 0x7e, 0x2a, 0x27, 0x28, 0x29, 0x3a, 0x40, 0x26, 0x3d, 0x2b, 0x24,
    0x2c, 0x3b, 0x2f:
    return true
  default:
    return false
  }
}

private let uriHexDigits = Array("0123456789ABCDEF".utf8)

private func getFileUri(_ path: String) -> String {
  var result = "file:"
  for scalar in path.unicodeScalars {
    if isUnreservedFileUriScalar(scalar) {
      result.unicodeScalars.append(scalar)
    } else {
      for byte in String(scalar).utf8 {
        result.append("%")
        result.append(Character(UnicodeScalar(uriHexDigits[Int(byte >> 4)])))
        result.append(Character(UnicodeScalar(uriHexDigits[Int(byte & 0x0f)])))
      }
    }
  }
  return result
}

func getLibraryDirectoryName(_ specPath: String) throws -> String {
  "tlc-\(try getTemporaryName(tlcOutputResolvePath(specPath)))"
}

func createFileDescriber(
  _ specPath: String,
  _ directories: [String],
  _ java: JavaProperties,
  _ temporary: String,
  _ metadir: String?,
  _ version: TlcVersion
) throws -> (_ name: String, _ origin: SanyModuleOrigin) throws -> String {
  let temporaryDirectory = try getRealPath(temporary)
  let libraryDirectory = tlcOutputJoinPath(
    temporaryDirectory, try getLibraryDirectoryName(specPath))
  let jar = getToolsJar(java)
  let rootName = tlcBasename(specPath, ".tla")
  let rootPath = getLocatedPath(specPath)
  func describeLocatedFile(_ path: String) throws -> String {
    let realPath = try tlcRealpath(path)
    return realPath == path || version == .v174
      ? realPath
      : "\(realPath) (\(getFileUri(path)))"
  }
  return { name, origin in
    let fileName = "\(name).tla"
    func describeCopy(_ url: String) -> String {
      version == .v174
        ? tlcOutputJoinPath(temporaryDirectory, fileName)
        : "\(tlcOutputJoinPath(libraryDirectory, fileName)) (\(url)\(fileName))"
    }
    if origin == .file {
      let found = name == rootName ? nil : try findModule(directories, java, name)
      if case .jarEntry(let foundJar, _)? = found {
        return describeCopy(getJarUrl(foundJar))
      }
      if case .classPathFile? = found, version == .v174 {
        return tlcOutputJoinPath(temporaryDirectory, fileName)
      }
      let located: String
      if name == rootName {
        located = rootPath
      } else if case .file(let path)? = found {
        located = getLocatedPath(path)
      } else if case .classPathFile(let path)? = found {
        located = getLocatedPath(path)
      } else {
        located = getLocatedPath(specPath)
      }
      return try describeLocatedFile(located)
    }
    if version == .v174 { return tlcOutputJoinPath(temporaryDirectory, fileName) }
    if origin == .rootFile {
      let directory = try metadir.map(getRealPath) ?? temporaryDirectory
      let root = try tlcRealpath(specPath)
      return
        "\(tlcOutputJoinPath(tlcOutputJoinPath(directory, try getTemporaryName("\(root) \(name)")), fileName)) (\(rootPath))"
    }
    return jar.map { describeCopy(getStandardModulesUrl($0)) }
      ?? tlcOutputJoinPath(libraryDirectory, fileName)
  }
}

private func isEmbeddedConfigStart(_ line: String, _ name: String) -> Bool {
  let bytes = Array(line.utf8)
  var index = 0
  while index < bytes.count && bytes[index] == UInt8(ascii: "-") { index += 1 }
  if index < 4 { return false }
  func isSpace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0b || byte == 0x0c
  }
  while index < bytes.count && isSpace(bytes[index]) { index += 1 }
  let keyword = Array("CONFIG".utf8)
  guard index + keyword.count <= bytes.count,
    bytes[index..<(index + keyword.count)].elementsEqual(keyword)
  else { return false }
  index += keyword.count
  let spaceStart = index
  while index < bytes.count && isSpace(bytes[index]) { index += 1 }
  if index == spaceStart { return false }
  let nameBytes = Array(name.utf8)
  guard index + nameBytes.count <= bytes.count,
    bytes[index..<(index + nameBytes.count)].elementsEqual(nameBytes)
  else { return false }
  index += nameBytes.count
  while index < bytes.count && isSpace(bytes[index]) { index += 1 }
  let dashStart = index
  while index < bytes.count && bytes[index] == UInt8(ascii: "-") { index += 1 }
  return index - dashStart >= 4 && index == bytes.count
}

func getEmbeddedConfig(_ contents: String, _ name: String) -> String {
  let section = getMonolithSection(contents) { line in
    isEmbeddedConfigStart(line, name)
  }
  guard let section else { return "\n" }
  let end = section.isEnded ? max(1, section.lines.count - 1) : section.lines.count
  let slice = section.lines.count > 1 ? Array(section.lines[1..<end]) : []
  let trimmed = String(
    decoding: trimJava(Array(slice.joined(separator: "\n").utf16)), as: UTF16.self)
  return "\(trimmed)\n"
}

func resolveJavaPath(_ directory: String, _ name: String) -> String {
  directory.hasSuffix("/") ? "\(directory)\(name)" : "\(directory)/\(name)"
}

func getTraceSpecLocation(
  _ args: TlcArguments,
  _ version: TlcVersion,
  _ mainFile: String,
  _ startTime: Int
) -> (directory: String, module: String, traceFile: String?)? {
  getTraceSpecLocation(
    isTraceSpecForced: args.isTraceSpecForced,
    isTraceSpecDisabled: args.isTraceSpecDisabled,
    isTool: args.isTool,
    isContinued: args.isContinued,
    traceSpecPath: args.traceSpecPath,
    isTraceBinaryDisabled: args.isTraceBinaryDisabled,
    version: version,
    mainFile: mainFile,
    startTime: startTime
  )
}

func getTraceSpecLocation(
  _ args: SeededArguments,
  _ version: TlcVersion,
  _ mainFile: String,
  _ startTime: Int
) -> (directory: String, module: String, traceFile: String?)? {
  getTraceSpecLocation(
    isTraceSpecForced: args.isTraceSpecForced,
    isTraceSpecDisabled: args.isTraceSpecDisabled,
    isTool: args.isTool,
    isContinued: args.isContinued,
    traceSpecPath: args.traceSpecPath,
    isTraceBinaryDisabled: args.isTraceBinaryDisabled,
    version: version,
    mainFile: mainFile,
    startTime: startTime
  )
}

private func getTraceSpecLocation(
  isTraceSpecForced: Bool,
  isTraceSpecDisabled: Bool,
  isTool: Bool,
  isContinued: Bool,
  traceSpecPath: String?,
  isTraceBinaryDisabled: Bool,
  version: TlcVersion,
  mainFile: String,
  startTime: Int
) -> (directory: String, module: String, traceFile: String?)? {
  let isGenerated =
    version != .v174
    && (isTraceSpecForced
      || (!isTraceSpecDisabled
        && !isTool
        && !isContinued
        && !tlcBasename(mainFile).contains("_TTrace")))
  if !isGenerated { return nil }
  let module = "\(tlcBasename(mainFile))_TTrace_\(startTime / 1000)"
  let location: (directory: String, module: String)
  if let output = traceSpecPath {
    if output.lowercased().hasSuffix(".tla") {
      let base = tlcBasename(output)
      location = (
        directory: tlcDirname(getJavaPath(output)),
        module: tlcDropTlaSuffix(base)
      )
    } else {
      location = (directory: getJavaPath(output), module: module)
    }
  } else {
    location = (directory: tlcDirname(getJavaPath(mainFile)), module: module)
  }
  return (
    directory: location.directory,
    module: location.module,
    traceFile: isTraceBinaryDisabled
      ? nil
      : resolveJavaPath(location.directory, "\(location.module).bin")
  )
}

private let javaFileErrors: [String: String] = [
  "ENOENT": "No such file or directory",
  "ENOTDIR": "Not a directory",
  "EISDIR": "Is a directory",
  "EACCES": "Permission denied",
]

func readJavaFile(_ path: String) throws -> [UInt8]? {
  do {
    return try tlcReadBytes(path)
  } catch let error as TlaFileError where error.code == "ENOENT" {
    return nil
  }
}

func writeJavaFile(_ path: String, _ content: [UInt8]) throws {
  try checkPathHasNoNullBytes(path)
  var fd: Int32 = -1
  while true {
    fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o666)
    if fd >= 0 { break }
    if errno == EINTR { continue }
    throw makePosixFileError(path, errno)
  }
  defer { close(fd) }
  try writeAllBytes(fd, content, path)
}

func appendJavaFile(_ path: String, _ content: String) throws {
  try checkPathHasNoNullBytes(path)
  var fd: Int32 = -1
  while true {
    fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o666)
    if fd >= 0 { break }
    if errno == EINTR { continue }
    throw makePosixFileError(path, errno)
  }
  defer { close(fd) }
  try writeAllBytes(fd, Array(content.utf8), path)
}

// Java's File#mkdirs reports a failure only through its result, which TLC ignores.
func makeJavaDirectory(_ path: String) throws {
  do {
    try FileManager.default.createDirectory(
      atPath: path, withIntermediateDirectories: true, attributes: nil)
  } catch {
  }
}

// Deviation from TLC: FileUtil#makeMetaDir creates the metadir on every run and dies with an uncaught TLCRuntimeException when it can't, where tla-swift writes no states and creates it only for a ${metadir} dump.
func createMetadir(_ args: TlcArguments) throws -> String {
  let now = Date()
  let calendar = Calendar(identifier: .gregorian)
  let parts = calendar.dateComponents(
    [.year, .month, .day, .hour, .minute, .second, .nanosecond], from: now)
  let milliseconds = (parts.nanosecond ?? 0) / 1_000_000
  let name =
    "\(zeroPad((parts.year ?? 0) % 100))-\(zeroPad(parts.month ?? 0))-\(zeroPad(parts.day ?? 0))-\(zeroPad(parts.hour ?? 0))-\(zeroPad(parts.minute ?? 0))-\(zeroPad(parts.second ?? 0)).\(zeroPad(milliseconds, 3))"
  let directory = tlcOutputJoinPath(args.metadir ?? "states", name)
  try FileManager.default.createDirectory(
    atPath: directory, withIntermediateDirectories: true, attributes: nil)
  return directory
}

func readStandardInputLine() -> String? {
  var bytes: [UInt8] = []
  var byte: UInt8 = 0
  var isRead = false
  while read(0, &byte, 1) == 1 {
    isRead = true
    if byte == 0x0a { break }
    bytes.append(byte)
  }
  guard isRead else { return nil }
  if bytes.last == 0x0d { bytes.removeLast() }
  return String(decoding: bytes, as: UTF8.self)
}

func formatSanyErrors(_ error: TlaSyntaxError, _ specName: String) throws -> String {
  let isFatal = error is TlaSanyFatalError
  let message = try error.message
  if !isFatal && error.failure == nil {
    return "Semantic errors:\n\n*** Errors: 1\n\n\(message)\n\n"
  }
  let report: String
  if !isFatal {
    report = "In module \(specName)\n\nCould not parse module \(specName) from file \(specName).tla"
  } else if let fatal = error as? TlaSanyFatalError, let location = fatal.location {
    report = "In module \(location)\n\n\(message)"
  } else {
    report = "Unknown location\n\n\(message)"
  }
  let parseError = error.failure != nil ? "***Parse Error***\n\(message)\n\n" : ""
  return
    "\(parseError)\nFatal errors while parsing TLA+ spec in file \(specName)\n\n\(report)\n*** Errors: 1\n\n\(report)\n\n\n"
}

func createMissingFilePrinter174(_ specPath: String, _ java: JavaProperties) -> (String) -> Void {
  let jar = getToolsJar(java)
  let specDirectory: String
  if let lastSlash = specPath.lastIndex(of: "/") {
    specDirectory = String(specPath[...lastSlash])
  } else {
    specDirectory = ""
  }
  let isRelativeToDirectory = !tlcIsAbsolute(specPath) && !specDirectory.isEmpty
  let libraries = (isRelativeToDirectory ? [specDirectory] : java.libraries).map(toLibraryPath)
  let lastDirectory =
    !libraries.isEmpty
    ? libraries[libraries.count - 1]
    : tlcIsAbsolute(specPath) ? specDirectory : ""
  return { fileName in
    printMissingFile174("\(lastDirectory)\(fileName)", libraries, jar)
  }
}

private func githubEscapeData(_ text: String) -> String {
  text.replacingOccurrences(of: "%", with: "%25")
    .replacingOccurrences(of: "\r", with: "%0D")
    .replacingOccurrences(of: "\n", with: "%0A")
}

private func githubEscapeProperty(_ text: String) -> String {
  githubEscapeData(text)
    .replacingOccurrences(of: ":", with: "%3A")
    .replacingOccurrences(of: ",", with: "%2C")
}

private func githubRelativePath(_ path: String) -> String {
  let current = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL
  let target = URL(fileURLWithPath: path).standardizedFileURL
  let prefix = current.path.hasSuffix("/") ? current.path : current.path + "/"
  if target.path.hasPrefix(prefix) {
    return String(target.path.dropFirst(prefix.count))
  }
  return target.path
}

private func githubFailureAnnotation(_ path: String, _ status: Int) -> String {
  let file = githubEscapeProperty(githubRelativePath(path))
  return
    "::error file=\(file),title=tla-swift::\(githubEscapeData("tla-swift stops with exit status \(status). The job log has its output."))"
}

/// Checks Swift files as the Swift compiler reads them.
private func checkSwift(
  _ paths: [String], directory: String?, _ args: SeededArguments, _ dump: StateDump?,
  _ printer: MessagePrinter
) throws -> Int {
  if args.configPath != nil {
    throw TlaError(
      "A Swift source file is checked with its generated configuration; -config is not supported.")
  }
  var models: [SilModel]
  do {
    models = try compileSilGroups(
      paths, calls: args.calls, isDeadlockChecked: args.isModuleDeadlockChecked,
      trace: args.observedTracePath.map(readTraceFile),
      isStrictAboutThrows: args.isStrictAboutThrows)
  } catch let error as SilError {
    throw TlaError("tla-swift can't check this: \(error.description)")
  } catch let error as TlaTraceError {
    writeStderr("TlaTraceError: \(error.message)\n")
    return ExitStatus.error
  }
  let isDumped = dump != nil || !args.moduleOperators.isEmpty
  let followed = models.filter { !$0.isStateless }
  if args.observedTracePath != nil || isDumped, followed.count > 1 {
    let titles = followed.compactMap(\.title).joined(separator: " and ")
    throw TlaError("--trace, -dump and -dumpTrace follow one state, but the file has \(titles)")
  }
  if args.observedTracePath != nil {
    models = [try selectTraced(models)]
  } else if isDumped, let title = followed.first?.title {
    for index in models.indices where models[index].isStateless {
      models[index].fileNotes.append(
        "-dump and -dumpTrace write nothing about this check: they follow \(title)")
    }
  }
  var statuses: [Int] = []
  for (index, model) in models.enumerated() {
    var folder = directory
    if models.count > 1, let title = model.title {
      let rules = model.group.map { ": \($0.names)" } ?? ""
      writeStdout("\(index > 0 ? "\n" : "")Checking \(title)\(rules)\n")
      folder = directory.map { "\($0)/\(model.folder)" }
    }
    let isLeftOut = models.count > 1 && model.isStateless
    var ownArgs = args
    if isLeftOut { ownArgs.moduleOperators = [] }
    let check = {
      try checkModel(
        model, tlcDirname(paths[0]), directory: folder, ownArgs, isLeftOut ? nil : dump, printer)
    }
    // An error in one check doesn't stop the others.
    statuses.append(models.count > 1 ? try reportErrors(check, printer) : try check())
  }
  return statuses.first { $0 != ExitStatus.success } ?? ExitStatus.success
}

/// The check that a trace can follow, which names the rules of the others.
private func selectTraced(_ models: [SilModel]) throws -> SilModel {
  guard var traced = models.first(where: { !$0.isStateless }) else {
    throw TlaError("--trace follows a state, but the file has no state to check")
  }
  traced.fileNotes = models.flatMap(\.fileNotes)
  for model in models where model.isStateless {
    let title = model.title ?? ""
    let rules = model.group.map { ": \($0.names)" } ?? ""
    traced.fileNotes.append(
      "NOT COVERED by this result: \(title)\(rules). They have no state to follow, so check them without --trace"
    )
    let unwatched = model.watched.subtracting(traced.watched).sorted()
    if !unwatched.isEmpty {
      traced.fileNotes.append(
        "NOT COVERED by this result: an error that these throw: \(unwatched.joined(separator: ", "))"
      )
    }
  }
  return traced
}

private func checkModel(
  _ model: SilModel, _ sourceDirectory: String, directory: String?, _ args: SeededArguments,
  _ dump: StateDump?, _ printer: MessagePrinter
) throws -> Int {
  if let directory { try write(model, to: directory) }
  // A random run ends at its depth, and TLC has no count of distinct states there.
  var config = model.config
  if args.mode != .modelCheck {
    config = config.replacingOccurrences(of: "CONSTRAINT SilWithinStates\n", with: "")
  }
  if args.mode != .modelCheck || args.dfidDepth != nil {
    config = config.replacingOccurrences(of: "CONSTRAINT SilWithinSamples\n", with: "")
  }
  try printWelcome(printer)
  try printStartupBanner(printer, args)
  return try runSwiftModule(
    "Program", (model.module, config),
    notes: model.fileNotes
      + (args.mode == .modelCheck
        ? model.notes
        : model.notes.map {
          $0.hasPrefix("search:") ? "search: random runs, which can miss reachable states" : $0
        }),
    modules: model.modules, view: model.view, frame: model.frame,
    sourceDirectory, args, dump, printer
  ) { options, clock in
    var current = model
    return try checkSilSearch(
      options, model: model,
      check: { try parallelCheckWithClock($0, clock) },
      isRestarting: { next, reason in
        writeStdout("tla-swift starts again \(reason)\n")
        for note in next.notes where !current.notes.contains(note) { writeStdout("\(note)\n") }
        current = next
        if let directory { try write(next, to: directory) }
      }
    ) { config in
      writeStdout(
        "search: \(silSearchLimit), checking up to \(args.calls ?? silDefaultCalls) calls\n")
      if let directory {
        try write(
          SilModel(
            module: current.module, config: config, notes: current.notes, modules: current.modules),
          to: directory)
      }
    }
  }
}

private func runSwiftModule(
  _ moduleName: String,
  _ output: (module: String, config: String),
  notes: [String],
  modules: [String: String],
  view: SilView?,
  frame: SilFrame?,
  _ directory: String,
  _ args: SeededArguments,
  _ dump: StateDump?,
  _ printer: MessagePrinter,
  check: (CheckOptions, Clock) throws -> CheckResult
) throws -> Int {
  let dumpedTraces = try args.moduleOperators.map { dumped in
    guard dumped.module == "_JsonTrace", let path = dumped.constants?.get("_JsonTraceFile") else {
      throw TlaError(
        "For a Swift file, tla-swift can write a trace only with -dumpTrace json <file>, and it can't load one with -loadTrace or run -postcondition."
      )
    }
    return path
  }
  if args.isFramePrinted {
    writeStdout(try frame.map { try $0.text(view) } ?? "")
  }
  for note in notes {
    // A trace holds its own values, whatever a search would try.
    let isAboutSearch = ["search:", "tried:", "NOT COVERED by this result: other values of"]
      .contains(where: note.hasPrefix)
    if args.observedTracePath != nil && isAboutSearch { continue }
    writeStdout("\(note)\n")
  }
  let timing = Timing(startTime: tlcOutputNowMs())
  let version = printer.version
  let liveness =
    version == .v174 && args.livenessCheck == .off ? LivenessCheck.default : args.livenessCheck
  let runtimeInvariants:
    [(name: String, module: String?, source: String?, failure: TlaEvaluationError?)]
  if args.invariants.isEmpty {
    runtimeInvariants = []
  } else {
    runtimeInvariants = try getRuntimeInvariants(
      output.module,
      moduleName,
      nil,
      args.invariants,
      { name in name == moduleName ? output.module : modules[name] },
      version
    )
  }
  var options = CheckOptions(source: .text(output.module), config: .text(output.config))
  options.loadModule = { name in
    if let found = runtimeInvariants.first(where: { $0.module == name })?.source {
      return found
    }
    return name == moduleName ? output.module : modules[name]
  }
  options.settings.runtimeInvariants = runtimeInvariants.map {
    RuntimeInvariant(name: $0.name, module: $0.module, failure: $0.failure)
  }
  options.onPrint = printer.printOutput
  options.files.readFile = readJavaFile
  options.files.writeFile = writeJavaFile
  options.files.appendFile = appendJavaFile
  options.files.makeDirectory = makeJavaDirectory
  options.seed = Int64(args.seed)
  options.workers = args.workers
  options.livenessCheck = CheckOptions.LivenessCheck(rawValue: liveness.rawValue)
  options.fingerprintPolynomial = args.fingerprintIndex
  options.maxSetSize = args.maxSetSize
  options.isLazyValueExpanded = args.isLazyValueExpanded
  options.isViewPrinted = args.isViewPrinted
  options.isDiffTrace = args.isDiffTrace
  options.dump = dump
  options.isTool = printer.isTool
  options.isContinued = args.isContinued
  options.coverage = args.coverage
  options.isWarningEnabled = args.isWarningEnabled
  options.version = version
  options.allowsWideIntegers = true
  options.programView = view
  options.onProgress = { progress in
    try printCheckProgress(printer, progress, timing, directory)
  }
  func printFinished() throws {
    let runtime = tlcOutputNowMs() - timing.startTime
    try printer.print(
      MessageCode.finished,
      .none,
      "Finished in \(printer.isTool ? "\(runtime)ms" : formatTlcDuration(runtime)) at (\(formatTlcDate(Date())))"
    )
  }
  if let path = args.observedTracePath {
    let status = try checkTraceFile(path, options, printer)
    try printFinished()
    return status
  }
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
        onSimulation: { event in
          if case .traceSpec = event { return }
          try printSimulation(printer, event, timing.startTime)
        }
      )
    )
    try printFinished()
    return status
  }
  if let dfidDepth = args.dfidDepth {
    let status = try checkDepthFirst(
      DepthFirstOptions(
        check: options,
        maxDepth: dfidDepth,
        isDiffTrace: args.isDiffTrace,
        onOutput: { event in
          if case .traceSpec = event { return }
          try printDepthFirst(printer, event, timing.startTime)
        }
      )
    )
    try printFinished()
    return status
  }
  let clock = Clock { floor(Date().timeIntervalSince1970 * 1000) }
  let result = try check(options, clock)
  try printResult(result, printer, timing)
  for path in dumpedTraces { try writeProgramTrace(result, path, options, printer) }
  try printFinished()
  return result.failure?.exitCode ?? tlcExitCodes[result.status] ?? ExitStatus.error
}

private func collectSwiftFiles(in directory: String) -> [String] {
  let root = URL(fileURLWithPath: directory).standardizedFileURL
  let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
  guard
    let enumerator = FileManager.default.enumerator(
      at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [])
  else {
    return []
  }
  var relativePaths: [String] = []
  for case let item as URL in enumerator {
    let standardized = item.standardizedFileURL.path
    guard standardized.hasPrefix(rootPrefix) else { continue }
    let relative = String(standardized.dropFirst(rootPrefix.count))
    let components = relative.split(separator: "/")
    var isDir: ObjCBool = false
    FileManager.default.fileExists(atPath: standardized, isDirectory: &isDir)
    let isDirectory = isDir.boolValue
    if components.contains(where: { $0.hasPrefix(".") }) {
      if isDirectory { enumerator.skipDescendants() }
      continue
    }
    if !isDirectory && isSwiftSourcePath(relative) {
      relativePaths.append(relative)
    }
  }
  return
    relativePaths
    .sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
    .map { resolveModulePath(directory, $0) }
}

func checkSpecs(
  _ args: [String], _ java: JavaProperties, compiledSwift: SilRequest? = nil
) throws -> Int {
  defer { _ = resetStringOrder() }
  let version = java.tlcVersion ?? .master
  let parsedResult = try parseTlcArguments(args)
  let parsed: TlcArguments
  switch parsedResult {
  case .usage:
    writeStdout("\(try getTlcUsage())\n")
    return 1
  case .error(let error):
    if error.kind == .uncaught {
      writeStderr("Exception in thread \"main\" \(error.error)\n")
      return 1
    }
    return try printCommandLineError(error.isTool, version, error.error)
  case .arguments(let arguments):
    parsed = arguments
  }
  if parsed.observedTracePath != nil
    && (parsed.mode != .modelCheck || parsed.dfidDepth != nil || parsed.dump != nil)
  {
    return try printCommandLineError(
      parsed.isTool, version,
      "Error: --trace follows one behavior, so it doesn't work with -simulate, -generate, -dfid or -dump."
    )
  }
  var dump = parsed.dump.map { getStateDump($0, parsed.isDiffTrace) }
  if let dumpPath = dump?.path, dumpPath.hasPrefix("${metadir}") {
    dump?.path = dumpPath.replacingOccurrences(
      of: "${metadir}", with: try createMetadir(parsed))
  }
  if let dumpPath = dump?.path {
    do {
      let header = dump.map { $0.dot == true ? getDotHeader($0, version) : "" } ?? ""
      try writeJavaFile(dumpPath, Array(header.utf8))
    } catch {
      if !(error is TlaFileError) { throw error }
      writeStdout("Error: Unable to write to file \(dumpPath)\n")
      return try printCommandLineError(
        parsed.isTool,
        version,
        "Error: Given file name \(dumpPath) for dumping states invalid."
      )
    }
  }
  let isConfigured = parsed.configPath != nil
  if isConfigured && parsed.specs.count > 1 {
    return try printCommandLineError(
      parsed.isTool,
      version,
      "Error: more than one input files: \(tlcDropTlaSuffix(parsed.specs[0])) and \(parsed.specs[1])"
    )
  }
  let inputs = try getInputPaths(parsed.specs)
  var specPaths: [String] = []
  // The Swift files that are named plainly are one program. Each match of a pattern is another,
  // checked together with them.
  var named: [String] = []
  var matched: [[String]] = []
  func addSwift(_ files: [String], _ input: InputPath) {
    specPaths.append(contentsOf: files)
    if input.isGlobbed { matched.append(files) } else { named += files }
  }
  for input in inputs {
    let hasTlaOrCfg = input.path.hasSuffix(".tla") || input.path.hasSuffix(".cfg")
    let isSwift = isSwiftSourcePath(input.path)
    var isDirectory: ObjCBool = false
    if !hasTlaOrCfg && !isSwift
      && FileManager.default.fileExists(atPath: input.path, isDirectory: &isDirectory)
      && isDirectory.boolValue
    {
      let swiftFiles = collectSwiftFiles(in: input.path)
      guard !swiftFiles.isEmpty else {
        logStderr("Error: no .swift files found in directory \(input.path)")
        return ExitStatus.error
      }
      addSwift(swiftFiles, input)
      continue
    }
    let path: String
    if input.isGlobbed || hasTlaOrCfg || isSwift {
      path =
        input.path.hasSuffix(".cfg")
        ? "\(input.path.dropLast(4)).tla" : input.path
    } else {
      path = "\(input.path).tla"
    }
    if isSwiftSourcePath(path) {
      addSwift([path], input)
      continue
    }
    guard path.hasSuffix(".tla") else { continue }
    if input.isGlobbed && !isConfigured {
      let cfgPath = tlcReplaceTlaExtension(path, ".cfg")
      if !FileManager.default.fileExists(atPath: cfgPath) { continue }
    }
    specPaths.append(path)
  }
  if specPaths.isEmpty {
    return try printCommandLineError(
      parsed.isTool, version, "Error: Missing input TLA+ module.")
  }
  if isConfigured && specPaths.count > 1 {
    writeStderr("Error: -config applies to one specification, but several were given.\n")
    return 1
  }
  func findSpec(_ path: String) -> String {
    if FileManager.default.fileExists(atPath: path) || tlcIsAbsolute(path) {
      return path
    }
    return java.libraries
      .map { directory in resolveModulePath(directory, path) }
      .first { FileManager.default.fileExists(atPath: $0) } ?? path
  }
  let shared = OrderedSet(named.map(findSpec)).items
  var programs: [[String]] = []
  for path in OrderedSet(specPaths.map(findSpec)).items {
    if !isSwiftSourcePath(path) {
      programs.append([path])
    } else if !shared.contains(path) {
      guard let files = matched.first(where: { $0.map(findSpec).contains(path) }) else { continue }
      let program = files.map(findSpec) + shared
      if !programs.contains(program) { programs.append(program) }
    } else if matched.isEmpty, !programs.contains(shared) {
      programs.append(shared)
    }
  }
  let userFile = parsed.userFile
  func makePrinter() -> MessagePrinter {
    createMessagePrinter(
      MessagePrinterOptions(
        isTool: parsed.isTool,
        isWarningEnabled: parsed.isWarningEnabled,
        isDiffTrace: parsed.isDiffTrace,
        version: version,
        suppressedCodes: parsed.suppressedCodes,
        errorCodes: parsed.errorCodes,
        onOutput: { text in
          if let userFile {
            try? appendJavaFile(userFile, "\(text)\n")
          } else {
            writeStdout("\(text)\n")
          }
        }
      )
    )
  }
  if programs.count == 1, let paths = programs.first, paths.allSatisfy(isSwiftSourcePath) {
    let printer = makePrinter()
    let exitCode = try reportErrors(
      {
        try checkSwift(
          paths, directory: compiledSwift?.directory, drawSeeds(parsed, 1), dump, printer)
      }, printer)
    if parsed.isGithub && exitCode != ExitStatus.success {
      writeStdout("\(githubFailureAnnotation(paths[0], exitCode))\n")
    }
    return exitCode
  }
  if parsed.observedTracePath != nil && programs.count > 1 {
    writeStderr("Error: --trace applies to one specification, but several were given.\n")
    return 1
  }
  if compiledSwift?.directory != nil {
    writeStderr("Error: -out applies to one program, but several were given.\n")
    return 1
  }
  var exitCodes: [Int] = []
  for (index, files) in programs.enumerated() {
    let path = files[0]
    if index > 0 { writeStdout("\n") }
    let printer = makePrinter()
    let isSwift = isSwiftSourcePath(path)
    let exitCode = try reportErrors(
      {
        if programs.count > 1 {
          writeStdout(
            isSwift
              ? "Checking \(tlcBasename(path))\n"
              : "Checking \(tlcBasename(path)) with \(tlcBasename(path, ".tla")).cfg\n"
          )
        }
        if isSwift {
          return try checkSwift(files, directory: nil, drawSeeds(parsed, 1), dump, printer)
        }
        try printWelcome(printer)
        do {
          return try checkSpec(path, drawSeeds(parsed, 1), dump, java, printer)
        } catch {
          if !isStackOverflow(error) { throw error }
          throw createStackOverflowError()
        }
      },
      printer
    )
    if isSwift && parsed.isGithub && exitCode != ExitStatus.success {
      writeStdout("\(githubFailureAnnotation(path, exitCode))\n")
    }
    exitCodes.append(exitCode)
  }
  return exitCodes.first { $0 != ExitStatus.success } ?? ExitStatus.success
}
