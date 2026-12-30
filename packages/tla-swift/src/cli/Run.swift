/// tla-ts src/cli/run.ts
import Foundation

private func findGitTag(_ manifest: String) -> String? {
  let lines = manifest.utf8.split(omittingEmptySubsequences: false) { $0 == 0x0a || $0 == 0x0d }
  let prefix = Array("X-Git-Tag:".utf8)
  for line in lines {
    let bytes = Array(line)
    guard bytes.count >= prefix.count && bytes[..<prefix.count].elementsEqual(prefix) else {
      continue
    }
    var index = prefix.count
    while index < bytes.count && bytes[index] == 0x20 { index += 1 }
    var end = index
    while end < bytes.count
      && bytes[end] != 0x20
      && bytes[end] != 0x09
      && bytes[end] != 0x0a
      && bytes[end] != 0x0d
      && bytes[end] != 0x0c
      && bytes[end] != 0x0b
    {
      end += 1
    }
    return String(decoding: bytes[index..<end], as: UTF8.self)
  }
  return nil
}

func getTlcVersion(_ jar: String?) throws -> TlcVersion {
  guard let jar, FileManager.default.fileExists(atPath: jar) else { return .master }
  guard let bytes = try readJarEntry(jar, "META-INF/MANIFEST.MF") else { return .master }
  let manifest = String(decoding: bytes, as: UTF8.self)
  return findGitTag(manifest) == "v1.7.4" ? .v174 : .master
}

private final class AsyncResult<Value>: @unchecked Sendable {
  var result: Result<Value, any Error>?
}

/// `await` on the thread that runs the command.
private func waitForAsync<Value>(_ run: @escaping @Sendable () async throws -> Value) throws
  -> Value
{
  let done = DispatchSemaphore(value: 0)
  let box = AsyncResult<Value>()
  Task {
    do { box.result = .success(try await run()) } catch { box.result = .failure(error) }
    done.signal()
  }
  done.wait()
  guard let result = box.result else { throw CancellationError() }
  return try result.get()
}

private let swiftTranslateMark = "\\* Written by tla translate\n"

private func runSwiftTranslate(_ args: [String]) throws -> Int {
  let parsed = translateCommand.parse(args)
  if parsed.positionals.isEmpty || !parsed.unknown.isEmpty {
    throw TlaError("Usage: \(translateCommand.usage)")
  }
  for path in parsed.positionals {
    if isProgramPath(path) {
      throw TlaUnsupportedError(
        "tla-swift can't translate TypeScript or JavaScript sources: \(path); use a .swift file"
      )
    }
    guard isSwiftSourcePath(path) else {
      throw TlaError("\(path) isn't a .swift file that tla translate writes specifications for")
    }
    let contract: Contract
    let output: (module: String, config: String)
    do {
      contract = try SwiftSourceCompiler.compile(file: URL(fileURLWithPath: path))
      output = try contract.translate()
    } catch let error as SwiftSourceError {
      throw TlaError("\(path):\(error.line):\(error.column): \(error.message)")
    } catch let error as ContractError {
      throw TlaError("\(path):1:1: \(describeContractError(error))")
    }
    let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
    let files = [
      (
        directory.appendingPathComponent("\(contract.name).tla").path,
        swiftTranslateMark + output.module
      ),
      (
        directory.appendingPathComponent("\(contract.name).cfg").path,
        swiftTranslateMark + output.config
      ),
    ]
    let fileManager = FileManager.default
    for (file, _) in files {
      guard fileManager.fileExists(atPath: file) else { continue }
      let existing = try String(contentsOfFile: file, encoding: .utf8)
      if !existing.hasPrefix(swiftTranslateMark) {
        throw TlaError(
          "\(file) exists and tla translate didn't write it: move it or delete it first"
        )
      }
    }
    for (file, text) in files {
      try Data(text.utf8).write(to: URL(fileURLWithPath: file))
    }
    logStdout("Wrote \(contract.name).tla")
  }
  return ExitStatus.success
}

private func run(_ args: [String]) throws -> Int {
  if args.first == "tlapm" {
    return try reportErrors { try waitForAsync { try await runTlapm(Array(args.dropFirst())) } }
  }
  if args.first == sameName {
    return try reportErrors { try runSame(Array(args.dropFirst())) }
  }
  if args.first == translateName {
    return try reportErrors { try runSwiftTranslate(Array(args.dropFirst())) }
  }
  if args.first == silCommandName {
    var rest = Array(args.dropFirst())
    var directory: String?
    if let index = rest.firstIndex(of: "-out"), index + 1 < rest.count {
      directory = rest[index + 1]
      rest.removeSubrange(index...index + 1)
    }
    return try checkSpecs(
      rest, JavaProperties(systemProperties: OrderedMap(), libraries: []),
      compiledSwift: SilRequest(directory: directory))
  }
  guard var launch = getJavaLaunch(args) else {
    return try checkSpecs(args, JavaProperties(systemProperties: OrderedMap(), libraries: []))
  }
  if launch.java.tlcVersion == nil {
    launch.java.tlcVersion = try getTlcVersion(getToolsJar(launch.java))
  }
  if launch.mainClass == "tlc2.TLC" {
    var java = launch.java
    java.overriddenModules = try getOverriddenModules(java)
    return try checkSpecs(launch.args, java)
  }
  if launch.mainClass == "tla2sany.xml.XMLExporter" {
    return try reportErrors {
      launch.java.tlcVersion == .v174
        ? try exportXml174(launch.args, launch.java)
        : try exportXml(launch.args, launch.java)
    }
  }
  logStderr(
    "Error: tla-swift runs the Java classes \(javaMainClasses.joined(separator: " and ")), not \(launch.mainClass)."
  )
  return 1
}

func runCli(_ args: [String] = Array(CommandLine.arguments.dropFirst())) throws -> Int {
  try run(args)
}
