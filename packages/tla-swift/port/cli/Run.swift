/// tla-ts src/cli/run.ts
import Foundation

private func findGitTag(_ manifest: String) -> String? {
  let lines = manifest.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r" }
  let prefix = Array("X-Git-Tag:".utf8)
  for line in lines {
    let bytes = Array(String(line).utf8)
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

private func run(_ args: [String]) throws -> Int {
  if args.first == "tlapm" {
    return try reportErrors { try waitForAsync { try await runTlapm(Array(args.dropFirst())) } }
  }
  if args.first == sameName || args.first == translateName {
    return try reportErrors { throw TlaUnsupportedError("Swift program input") }
  }
  guard var launch = getJavaLaunch(args) else {
    let isChecked = args.contains(where: isService) ? try isServiceChecked(args) : false
    if isProgramRun(args) || isChecked {
      return try reportErrors { throw TlaUnsupportedError("Swift program input") }
    }
    return try checkSpecs(args, JavaProperties(systemProperties: OrderedMap(), libraries: []))
  }
  if launch.java.tlcVersion == nil {
    launch.java.tlcVersion = try getTlcVersion(getToolsJar(launch.java))
  }
  if launch.mainClass == "tlc2.TLC" {
    let isChecked = launch.args.contains(where: isService) ? try isServiceChecked(args) : false
    if isProgramRun(launch.args) || isChecked {
      return try reportErrors { throw TlaUnsupportedError("Swift program input") }
    }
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
