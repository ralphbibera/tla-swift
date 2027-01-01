import Foundation

let usage = """
  Usage: scripts <command> [options]

  Commands:
    audit-swift            compare compiled Swift audit cases with a tla command
                           [--tla CMD] [--cases DIR] [--filter SUBSTR] [--timeout SEC] [--jobs N]
    check-commits          check RANGE, --message FILE, --staged or --pre-push
    check-docs             run the documentation examples
    check-packages         check open-source packages and compare with the recorded results
                           [--tla CMD] [--checkouts DIR] [--filter SUBSTR]
    compare-async          compare random actor programs with an interpreter
                           [--mode await|async-let|task] [--count N] [--start ID]
    compare-lazy           follow random programs whose globals Swift computes late
                           [--tla CMD] [--count N] [--start ID] [--jobs N]
    compare-swift          compare random programs with the code swiftc makes
                           [--count N] [--start ID]
    compare-text           compare random text outside ASCII with what compiled Swift does
                           [--tla CMD] [--count N] [--seed N] [--jobs N] [--keep DIR]
                           [--only indexes]
    compare-typed          compare the typed engine with the general engine
                           [--tla CMD] [--count N] [--seed N] [--start INDEX] [--jobs N]
    format                 format the Swift files, or only check them with --check
    summarize-conformance  summarize the logs of a sharded replay
  """

do {
  var arguments = Array(CommandLine.arguments.dropFirst())
  guard !arguments.isEmpty else { throw ScriptError(usage) }
  let command = arguments.removeFirst()
  switch command {
  case "audit-swift":
    let options = try ScriptOptions(
      arguments, allowed: ["--tla", "--cases", "--filter", "--timeout", "--jobs"])
    let casesDirectory = options.file("--cases") ?? URL(fileURLWithPath: "scripts/audit-cases")
    let checkerCommand = try resolveCheckerCommand(options["--tla"])
    let timeout = Double(try options.integer("--timeout") ?? 15)
    let jobs = try options.integer("--jobs") ?? 4
    let isClean = try runSwiftAudit(
      casesDirectory: casesDirectory,
      checkerCommand: checkerCommand,
      filter: options["--filter"],
      timeout: timeout,
      jobs: jobs)
    exit(isClean ? 0 : 1)
  case "check-commits": try CommitRepository().check(arguments)
  case "check-docs": exit(try checkDocs() ? 0 : 1)
  case "check-packages":
    let options = try ScriptOptions(arguments, allowed: ["--tla", "--checkouts", "--filter"])
    let isSame = try checkPackages(
      in: URL(fileURLWithPath: "packages/conformance/swift-packages"),
      checkouts: options.file("--checkouts") ?? URL(fileURLWithPath: ".build/swift-packages"),
      checker: try splitCommandLine(options["--tla"] ?? debugChecker.path),
      filter: options["--filter"])
    exit(isSame ? 0 : 1)
  case "compare-async":
    let options = try ScriptOptions(arguments, allowed: ["--mode", "--count", "--start"])
    guard let mode = AsyncMode(rawValue: options["--mode"] ?? AsyncMode.await.rawValue) else {
      throw ScriptError("Unknown mode: \(options["--mode"] ?? "")")
    }
    let isEqual = try compareAsyncPrograms(
      checker: debugChecker, mode: mode, count: try options.integer("--count") ?? 200,
      start: try options.integer("--start") ?? 500_000)
    exit(isEqual ? 0 : 1)
  case "compare-lazy":
    let options = try ScriptOptions(arguments, allowed: ["--tla", "--count", "--start", "--jobs"])
    let isEqual = try compareLazyGlobals(
      checker: try splitCommandLine(options["--tla"] ?? debugChecker.path),
      count: try options.integer("--count") ?? 60, start: try options.integer("--start") ?? 1,
      jobs: try options.integer("--jobs") ?? 4)
    exit(isEqual ? 0 : 1)
  case "compare-swift":
    let options = try ScriptOptions(arguments, allowed: ["--count", "--start"])
    let isEqual = try compareStatePrograms(
      checker: debugChecker, count: try options.integer("--count") ?? 50,
      start: try options.integer("--start") ?? 400_000)
    exit(isEqual ? 0 : 1)
  case "compare-text":
    let options = try ScriptOptions(
      arguments, allowed: ["--tla", "--count", "--seed", "--jobs", "--keep", "--only"])
    let part = options["--only"]
    guard part == nil || part == "indexes" else { throw ScriptError(usage) }
    let isEqual = try compareText(
      checker: try splitCommandLine(options["--tla"] ?? debugChecker.path),
      count: try options.integer("--count") ?? 400,
      seed: try options.integer("--seed") ?? 20_270_101, jobs: try options.integer("--jobs") ?? 3,
      onlyIndexes: part != nil, keptDirectory: options.file("--keep"))
    exit(isEqual ? 0 : 1)
  case "compare-typed":
    let options = try ScriptOptions(
      arguments, allowed: ["--tla", "--count", "--seed", "--start", "--jobs"])
    let isEqual = try compareTypedModels(
      checker: try splitCommandLine(options["--tla"] ?? debugChecker.path),
      count: try options.integer("--count") ?? 2000,
      seed: try options.integer("--seed") ?? 20_261_227,
      start: try options.integer("--start") ?? 0, jobs: try options.integer("--jobs") ?? 4)
    exit(isEqual ? 0 : 1)
  case "format":
    guard arguments.isEmpty || arguments == ["--check"] else { throw ScriptError(usage) }
    let isCheck = !arguments.isEmpty
    let changed = try formatSources(isCheck: isCheck)
    for file in changed { print("\(isCheck ? "not formatted" : "formatted"): \(file)") }
    if isCheck, !changed.isEmpty {
      throw ScriptError("Run: swift run scripts format")
    }
  case "summarize-conformance": exit(try summarizeConformance(arguments) ? 0 : 1)
  default: throw ScriptError("Unknown command: \(command)\n\(usage)")
  }
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(2)
}
