import Foundation

let usage = """
  Usage: scripts <command> [options]

  Commands:
    check-docs             run the documentation examples
    summarize-conformance  summarize the logs of a sharded replay
    find-lost-commits      find the commits that broke conformance cases
  """

do {
  var arguments = Array(CommandLine.arguments.dropFirst())
  guard !arguments.isEmpty else { throw ScriptError(usage) }
  let command = arguments.removeFirst()
  switch command {
  case "check-docs": exit(try checkDocs() ? 0 : 1)
  case "summarize-conformance": exit(try summarizeConformance(arguments) ? 0 : 1)
  case "find-lost-commits": try findLostCommits(arguments)
  default: throw ScriptError("Unknown command: \(command)\n\(usage)")
  }
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(2)
}
