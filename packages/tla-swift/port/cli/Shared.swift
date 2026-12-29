/// tla-ts src/cli/shared.ts
import Foundation

let javaClassPathDelimiter = ":"

func writeStdout(_ text: String) {
  FileHandle.standardOutput.write(Data(text.utf8))
}

func writeStderr(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}

func logStdout(_ text: String) {
  writeStdout("\(text)\n")
}

func logStderr(_ text: String) {
  writeStderr("\(text)\n")
}

private let programExtensions = [
  ".js", ".ts", ".cjs", ".cts", ".mjs", ".mts", ".jsx", ".tsx",
]

private func hasGlobCharacters(_ text: String) -> Bool {
  for byte in text.utf8 {
    if byte == 0x2a || byte == 0x3f || byte == 0x5b || byte == 0x7b {
      return true
    }
  }
  return false
}

func hasUtf8Suffix(_ text: String, _ suffix: String) -> Bool {
  let bytes = Array(text.utf8)
  let tail = Array(suffix.utf8)
  return bytes.count >= tail.count && bytes[(bytes.count - tail.count)...].elementsEqual(tail)
}

func isProgramPath(_ path: String) -> Bool {
  for ext in programExtensions {
    if hasUtf8Suffix(path, ext) {
      return true
    }
  }
  return false
}

private func isDirectory(_ path: String) -> Bool {
  var isDir: ObjCBool = false
  return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
}

func isService(_ path: String) -> Bool {
  let files = FileManager.default
  return !isProgramPath(path)
    && !hasUtf8Suffix(path, ".tla")
    && files.fileExists(atPath: path)
    && !files.fileExists(atPath: "\(path).tla")
    && isDirectory(path)
}

func isProgram(_ path: String) -> Bool {
  isProgramPath(path) || isService(path)
}

private func isProgramArgument(_ argument: String) -> Bool {
  isProgramPath(argument) || hasGlobCharacters(argument)
}

func isProgramRun(_ args: [String]) -> Bool {
  args.first == sameName || args.contains(where: isProgramArgument)
}

struct InputPath {
  let path: String
  let isGlobbed: Bool
}

private func expandBraces(_ pattern: String) -> [String] {
  let units = Array(pattern.utf16)
  var depth = 0
  var open = -1
  var commas: [Int] = []
  for index in 0..<units.count {
    let unit = units[index]
    if unit == 0x7b {
      if depth == 0 {
        open = index
        commas = []
      }
      depth += 1
    } else if unit == 0x2c && depth == 1 && open >= 0 {
      commas.append(index)
    } else if unit == 0x7d && depth > 0 {
      depth -= 1
      if depth == 0 && open >= 0 && !commas.isEmpty {
        let prefix = String(decoding: units[0..<open], as: UTF16.self)
        let suffix = String(decoding: units[(index + 1)..<units.count], as: UTF16.self)
        var results: [String] = []
        var partStart = open + 1
        for comma in commas + [index] {
          let part = String(decoding: units[partStart..<comma], as: UTF16.self)
          results.append(contentsOf: expandBraces("\(prefix)\(part)\(suffix)"))
          partStart = comma + 1
        }
        return results
      }
    }
  }
  return [pattern]
}

private func matchGlobSegment(_ pattern: [UInt16], _ text: [UInt16]) -> Bool {
  func match(_ pi: Int, _ ti: Int) -> Bool {
    var p = pi
    var t = ti
    while p < pattern.count {
      let unit = pattern[p]
      if unit == 0x2a {
        while p < pattern.count && pattern[p] == 0x2a { p += 1 }
        if p == pattern.count { return true }
        var scan = t
        while scan <= text.count {
          if match(p, scan) { return true }
          scan += 1
        }
        return false
      }
      guard t < text.count else { return false }
      if unit == 0x3f {
        p += 1
        t += 1
      } else if unit == 0x5b {
        guard let close = pattern[(p + 1)...].firstIndex(of: 0x5d) else {
          if text[t] != unit { return false }
          p += 1
          t += 1
          continue
        }
        var negated = false
        var ci = p + 1
        if ci < close && (pattern[ci] == 0x21 || pattern[ci] == 0x5e) {
          negated = true
          ci += 1
        }
        var matched = false
        while ci < close {
          if ci + 2 < close && pattern[ci + 1] == 0x2d {
            if text[t] >= pattern[ci] && text[t] <= pattern[ci + 2] { matched = true }
            ci += 3
          } else {
            if text[t] == pattern[ci] { matched = true }
            ci += 1
          }
        }
        if matched == negated { return false }
        p = close + 1
        t += 1
      } else {
        if text[t] != unit { return false }
        p += 1
        t += 1
      }
    }
    return t == text.count
  }
  return match(0, 0)
}

private func readDirectoryEntries(_ path: String) -> [String]? {
  do {
    return try FileManager.default.contentsOfDirectory(atPath: path)
  } catch {
    return nil
  }
}

private func globPattern(_ pattern: String) throws -> [String] {
  let files = FileManager.default
  var matched: OrderedSet<String> = OrderedSet()
  for expanded in expandBraces(pattern) {
    let isAbsolute = expanded.utf8.starts(with: "/".utf8)
    let rawSegments = expanded.split(separator: "/", omittingEmptySubsequences: false).map(
      String.init)
    var segments: [String] = []
    for segment in rawSegments {
      if segment.isEmpty { continue }
      if segment == "**" && segments.last == "**" { continue }
      segments.append(segment)
    }
    let root = isAbsolute ? "/" : "."
    func walk(_ dir: String, _ prefix: String, _ segIndex: Int) {
      if segIndex == segments.count {
        if files.fileExists(atPath: dir) {
          matched.add(prefix.isEmpty ? root : prefix)
        }
        return
      }
      let segment = segments[segIndex]
      if segment == "**" {
        walk(dir, prefix, segIndex + 1)
        guard let entries = readDirectoryEntries(dir) else { return }
        for entry in entries {
          if entry.utf8.starts(with: ".".utf8) { continue }
          let childPath = dir == "/" ? "/\(entry)" : dir == "." ? entry : "\(dir)/\(entry)"
          let childPrefix =
            isAbsolute
            ? (prefix.isEmpty ? "/\(entry)" : "\(prefix)/\(entry)")
            : (prefix.isEmpty ? entry : "\(prefix)/\(entry)")
          if isDirectory(childPath) {
            walk(childPath, childPrefix, segIndex)
          } else if segIndex + 1 == segments.count {
            matched.add(childPrefix)
          }
        }
        return
      }
      if !hasGlobCharacters(segment) {
        let childPath = dir == "/" ? "/\(segment)" : dir == "." ? segment : "\(dir)/\(segment)"
        let childPrefix =
          isAbsolute
          ? (prefix.isEmpty ? "/\(segment)" : "\(prefix)/\(segment)")
          : (prefix.isEmpty ? segment : "\(prefix)/\(segment)")
        if files.fileExists(atPath: childPath) {
          if segIndex + 1 == segments.count {
            matched.add(childPrefix)
          } else if isDirectory(childPath) {
            walk(childPath, childPrefix, segIndex + 1)
          }
        }
        return
      }
      guard let entries = readDirectoryEntries(dir) else { return }
      let patternUnits = Array(segment.utf16)
      let matchHidden = segment.utf8.starts(with: ".".utf8)
      for entry in entries {
        if !matchHidden && entry.utf8.starts(with: ".".utf8) { continue }
        if !matchGlobSegment(patternUnits, Array(entry.utf16)) { continue }
        let childPath = dir == "/" ? "/\(entry)" : dir == "." ? entry : "\(dir)/\(entry)"
        let childPrefix =
          isAbsolute
          ? (prefix.isEmpty ? "/\(entry)" : "\(prefix)/\(entry)")
          : (prefix.isEmpty ? entry : "\(prefix)/\(entry)")
        if segIndex + 1 == segments.count {
          matched.add(childPrefix)
        } else if isDirectory(childPath) {
          walk(childPath, childPrefix, segIndex + 1)
        }
      }
    }
    walk(root, "", 0)
  }
  return try ArraySort.sort(matched.items) { left, right in
    left.utf16.lexicographicallyPrecedes(right.utf16)
      ? -1 : right.utf16.lexicographicallyPrecedes(left.utf16) ? 1 : 0
  }
}

func getInputPaths(_ paths: [String]) throws -> [InputPath] {
  var result: [InputPath] = []
  let files = FileManager.default
  for argument in paths {
    if hasGlobCharacters(argument) && !files.fileExists(atPath: argument) {
      for path in try globPattern(argument) {
        result.append(InputPath(path: path, isGlobbed: true))
      }
    } else {
      result.append(InputPath(path: argument, isGlobbed: false))
    }
  }
  return result
}

func getJavaPath(_ path: String) -> String {
  let bytes = Array(path.utf8)
  var collapsed: [UInt8] = []
  collapsed.reserveCapacity(bytes.count)
  var wasSlash = false
  for byte in bytes {
    if byte == 0x2f {
      if !wasSlash { collapsed.append(byte) }
      wasSlash = true
    } else {
      collapsed.append(byte)
      wasSlash = false
    }
  }
  if collapsed.count > 1 && collapsed[collapsed.count - 1] == 0x2f {
    collapsed.removeLast()
  }
  return String(decoding: collapsed, as: UTF8.self)
}

func resolveModulePath(_ directory: String, _ fileName: String) -> String {
  getJavaPath(directory.isEmpty ? fileName : "\(directory)/\(fileName)")
}

enum FoundModule {
  case file(path: String)
  case classPathFile(path: String)
  case jarEntry(jar: String, text: String)
}

private func findModulePath(_ directories: [String], _ name: String) -> String? {
  let files = FileManager.default
  for directory in directories {
    let path = resolveModulePath(directory, "\(name).tla")
    if files.fileExists(atPath: path) { return path }
  }
  return nil
}

private func realPath(_ path: String) -> String {
  URL(fileURLWithPath: path).resolvingSymlinksInPath().path
}

private func findClassPathModule(
  _ java: JavaProperties, _ name: String
) throws -> FoundModule? {
  guard let classPath = java.classPath else { return nil }
  let files = FileManager.default
  for entry in classPath.split(separator: ":", omittingEmptySubsequences: false).map(String.init) {
    if !files.fileExists(atPath: entry) { continue }
    let realEntry = realPath(entry)
    if hasUtf8Suffix(entry, ".jar") {
      if let bytes = try readJarEntry(realEntry, "\(name).tla") {
        let text = String(decoding: bytes, as: UTF8.self)
        return .jarEntry(jar: realEntry, text: text)
      }
    } else if let path = findModulePath([realEntry], name) {
      return .classPathFile(path: path)
    }
  }
  return nil
}

func findModule(
  _ directories: [String], _ java: JavaProperties, _ name: String
) throws -> FoundModule? {
  if let path = findModulePath(directories, name) {
    return .file(path: path)
  }
  return hasSanyStandardModule(name, java.tlcVersion ?? .master)
    ? nil
    : try findClassPathModule(java, name)
}

func createModuleLoader(
  _ directories: [String], _ java: JavaProperties
) -> (String) throws -> String? {
  { name in
    guard let found = try findModule(directories, java, name) else { return nil }
    switch found {
    case .jarEntry(_, let text):
      return text
    case .file(let path), .classPathFile(let path):
      return try String(contentsOfFile: path, encoding: .utf8)
    }
  }
}

func printMissingFile(_ userDirectory: String, _ fileName: String, _ directories: [String]) {
  logStderr(
    "File does not exist: \(userDirectory)/\(fileName) while looking in these directories: \(userDirectory), \(directories.joined(separator: ", ")), classpath:/tla2sany/StandardModules, classpath:/"
  )
}

func getJarUrl(_ jar: String) -> String {
  let target =
    FileManager.default.fileExists(atPath: jar)
    ? realPath(jar)
    : URL(fileURLWithPath: jar).standardized.path
  let url = URL(fileURLWithPath: target).absoluteString
  let pathname = url.utf8.starts(with: "file://".utf8) ? String(url.dropFirst(7)) : target
  return "jar:file:\(pathname)!/"
}

func getStandardModulesUrl(_ jar: String) -> String {
  "\(getJarUrl(jar))tla2sany/StandardModules/"
}

func getTopLevelExitCode(_ error: TlaError) -> Int {
  if let warning = error as? TlaWarningAsError {
    return getMessageExitStatus(warning.code)
  }
  return getErrorExitCode(error)
}

func printError(_ error: TlaError, _ printer: MessagePrinter) throws {
  if error is TlaConfigError || error is TlaEvaluationError {
    let text = try error.message
    let coded = getCodedMessage(text)
    let code: Int
    if let warning = error as? TlaWarningAsError {
      code = warning.code
    } else if let coded, !coded.isEvalException {
      code = coded.code
    } else {
      code = MessageCode.general
    }
    try printer.print(code, .error, formatInnerMessage(code, text, printer.isTool))
    return
  }
  logStderr("\(String(describing: type(of: error))): \(try error.message)")
}

func reportErrors(
  _ run: () throws -> Int,
  _ printer: MessagePrinter = createMessagePrinter(MessagePrinterOptions(isTool: false))
) throws -> Int {
  do {
    return try run()
  } catch let error as TlaError {
    try printError(error, printer)
    return getTopLevelExitCode(error)
  }
}

func printMissingFile174(_ path: String, _ libraries: [String], _ jar: String?) {
  let resolvedPath =
    path.utf8.starts(with: "/".utf8) ? path : "\(FileManager.default.currentDirectoryPath)/\(path)"
  var searched = libraries
  if let jar { searched.append(getStandardModulesUrl(jar)) }
  logStderr(
    "File does not exist: \(resolvedPath) while looking in these directories: \(searched.joined(separator: ", "))"
  )
}

func toLibraryPath(_ directory: String) -> String {
  hasUtf8Suffix(directory, "/") ? directory : "\(directory)/"
}

func reportMissingModules174(
  _ loadModule: @escaping (String) throws -> String?,
  _ onMissing: @escaping (String) -> Void
) -> (String) throws -> String? {
  { name in
    let text = try loadModule(name)
    if text == nil && !sany174StandardModuleNames.has(name) {
      onMissing("\(name).tla")
    }
    return text
  }
}

struct JavaProperties {
  var systemProperties: OrderedMap<String, String>
  var libraries: [String]
  var classPath: String? = nil
  var tlcVersion: TlcVersion? = nil
  // The modules TLC overrides in Java, which the classes beside the class path's TLCOverrides name.
  var overriddenModules: OrderedSet<String>? = nil
}

func getToolsJar(_ java: JavaProperties) -> String? {
  java.classPath?.split(separator: ":", omittingEmptySubsequences: false)
    .map(String.init)
    .first { hasUtf8Suffix($0, ".jar") }
}

private let tlcOverridesDirectory = "tlc2/overrides/"
private let tlcOverridesClass = "\(tlcOverridesDirectory)TLCOverrides.class"

private func matchOverrideModuleName(_ name: String) -> String? {
  let prefix = Array(tlcOverridesDirectory.utf8)
  let suffix = Array(".class".utf8)
  let bytes = Array(name.utf8)
  guard bytes.count > prefix.count + suffix.count else { return nil }
  guard bytes[..<prefix.count].elementsEqual(prefix),
    bytes[(bytes.count - suffix.count)...].elementsEqual(suffix)
  else { return nil }
  let inner = bytes[prefix.count..<(bytes.count - suffix.count)]
  for byte in inner {
    let isWord =
      (byte >= 0x41 && byte <= 0x5a)
      || (byte >= 0x61 && byte <= 0x7a)
      || (byte >= 0x30 && byte <= 0x39)
      || byte == 0x5f
    if !isWord { return nil }
  }
  return String(decoding: inner, as: UTF8.self)
}

func getOverriddenModules(_ java: JavaProperties) throws -> OrderedSet<String>? {
  guard let classPath = java.classPath else { return nil }
  let files = FileManager.default
  var foundEntries: [String]?
  for entry in classPath.split(separator: ":", omittingEmptySubsequences: false).map(String.init) {
    if hasUtf8Suffix(entry, ".jar") && files.fileExists(atPath: entry) {
      let entries = try getJarEntryNames(entry, tlcOverridesDirectory)
      if entries.contains(tlcOverridesClass) {
        foundEntries = entries
        break
      }
    }
  }
  guard let foundEntries else { return nil }
  let result = OrderedSet<String>()
  for name in foundEntries {
    if let moduleName = matchOverrideModuleName(name) {
      result.add(moduleName)
    }
  }
  return result
}
