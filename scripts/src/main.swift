import Foundation

let usage = """
  Usage: scripts <command> [options]

  Commands:
    check-commits          check RANGE, --message FILE, --staged or --pre-push
    check-docs             run the documentation examples
    summarize-conformance  summarize the logs of a sharded replay
  """

do {
  var arguments = Array(CommandLine.arguments.dropFirst())
  guard !arguments.isEmpty else { throw ScriptError(usage) }
  let command = arguments.removeFirst()
  switch command {
  case "check-commits": try CommitRepository().check(arguments)
  case "check-docs": exit(try checkDocs() ? 0 : 1)
  case "summarize-conformance": exit(try summarizeConformance(arguments) ? 0 : 1)
  default: throw ScriptError("Unknown command: \(command)\n\(usage)")
  }
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(2)
}
