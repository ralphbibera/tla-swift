/// tla-ts src/prover/solve.ts
import Foundation

enum SolverLaunch {
  case installed(InstalledSolver)
  case shell(command: String)
}

struct SolveRequest {
  let backend: Backend
  let launch: SolverLaunch
  let file: String
  let text: String
  let timeLimitMs: Int
  let rlimit: Int?
  let signal: CascadeSignal
}

struct SolvingOptions {
  var workers: Int?
  var signal: CascadeSignal?

  init(workers: Int? = nil, signal: CascadeSignal? = nil) {
    self.workers = workers
    self.signal = signal
  }
}

func getCommands(_ launch: SolverLaunch, path: String) -> [ProcessCommand] {
  switch launch {
  case .shell(let command):
    return [
      ProcessCommand(
        path: "env", args: ["sh", "-c", "file=\(quoteShellArgument(path)); \(command)"])
    ]
  case .installed(let installed):
    guard let spec = solvers[installed.solver] else { return [] }
    return spec.commands.enumerated().map { index, command in
      let executablePath = installed.paths[index]
      return ProcessCommand(
        path: executablePath,
        args: command.getArguments(path, executablePath),
        environment: command.getEnvironment?(executablePath))
    }
  }
}

private func getSession(_ request: SolveRequest) -> ProcessCommand? {
  guard case .installed(let installed) = request.launch else { return nil }
  guard let args = solvers[installed.solver]?.sessionArguments else { return nil }
  return ProcessCommand(path: installed.paths[0], args: args)
}

private func isJsLineTerminatorUnit(_ unit: UInt16) -> Bool {
  unit == 0x0a || unit == 0x0d || unit == 0x2028 || unit == 0x2029
}

private func isJsWhitespaceUnit(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func getFirstLine(_ text: String) -> String? {
  let units = Array(text.utf16)
  guard let start = units.firstIndex(where: { !isJsWhitespaceUnit($0) }) else { return nil }
  var end = start + 1
  let limit = min(units.count, start + 500)
  while end < limit && !isJsLineTerminatorUnit(units[end]) {
    end += 1
  }
  return String(decoding: units[start..<end], as: UTF16.self)
}

// Isabelle prints its errors after "***", below a banner and the theories it loads.
private func getIsabelleError(_ output: String) -> String? {
  let units = Array(output.utf16)
  let prefix = Array("*** ".utf16)
  let lineMarker = Array(" (line ".utf16)
  var start = 0
  while start <= units.count {
    var lineEnd = start
    while lineEnd < units.count && !isJsLineTerminatorUnit(units[lineEnd]) {
      lineEnd += 1
    }
    let line = units[start..<lineEnd]
    if line.count >= prefix.count && line.prefix(prefix.count).elementsEqual(prefix) {
      var detail = Array(line.dropFirst(prefix.count))
      var hadLineMarker = false
      if detail.count >= lineMarker.count {
        let searchLimit = detail.count - lineMarker.count
        for index in 0...searchLimit {
          if detail[index..<(index + lineMarker.count)].elementsEqual(lineMarker) {
            detail = Array(detail[..<index])
            hadLineMarker = true
            break
          }
        }
      }
      if !hadLineMarker && detail.last == 0x3a { detail.removeLast() }
      return String(decoding: detail, as: UTF16.self)
    }
    if lineEnd >= units.count { break }
    start = lineEnd + 1
  }
  return nil
}

func describeFailure(_ result: ProcessResult) -> String {
  let detail =
    getFirstLine(result.errorOutput) ?? getIsabelleError(result.output)
    ?? getFirstLine(result.output)
  let detailSuffix = detail.map { ": \($0)" } ?? ""
  return "\(result.failure ?? "")\(detailSuffix)"
}

private func formatSeconds(_ milliseconds: Int) -> String {
  let seconds = Double(milliseconds) / 1000
  if seconds == seconds.rounded(.towardZero) { return String(Int(seconds)) }
  return String(seconds)
}

final class SolvingSession {
  let solvers: SolverLookups
  let workers: Int
  private let workspace: ProverWorkspace
  private let pool: SolverPool

  init(
    workspace: ProverWorkspace, pool: SolverPool, solvers: SolverLookups, workers: Int
  ) {
    self.workspace = workspace
    self.pool = pool
    self.solvers = solvers
    self.workers = workers
  }

  private func run(_ request: SolveRequest) async throws -> ProcessResult {
    let combined = CascadeSignal()
    let workspaceObserver = workspace.signal.observe { combined.abort() }
    let requestObserver = request.signal.observe { combined.abort() }
    if workspace.signal.aborted || request.signal.aborted { combined.abort() }
    defer {
      workspace.signal.removeObserver(workspaceObserver)
      request.signal.removeObserver(requestObserver)
    }
    let options = ProcessOptions(timeLimitMs: request.timeLimitMs, signal: combined)
    if let session = getSession(request) {
      var text = request.text
      if text.hasSuffix("(exit)\n") { text.removeLast(7) }
      return try await pool.ask(session, rlimit: request.rlimit, text, options)
    }
    let path = try workspace.writeFile(request.file, request.text)
    return try await runPipeline(getCommands(request.launch, path: path), options)
  }

  func solve(_ request: SolveRequest) async throws -> Decision {
    let result = try await run(request)
    let verdict: Verdict =
      result.ending == .complete ? getVerdict(request.backend, result.output) : .unknown
    let failure: String?
    if result.ending == .timedOut {
      failure = "timed out after \(formatSeconds(request.timeLimitMs)) s"
    } else if verdict == .unknown, result.failure != nil {
      failure = describeFailure(result)
    } else {
      failure = nil
    }
    return Decision(
      verdict: verdict, output: result.output, errorOutput: result.errorOutput, failure: failure,
      ending: result.ending, timeUsedMs: result.timeUsedMs)
  }

  func close() {
    workspace.close()
  }
}

func startSolving(_ options: SolvingOptions = SolvingOptions()) throws -> SolvingSession {
  let workspace = try openWorkspace(options.signal)
  let pool = openSolverPool(workspace.signal)
  return SolvingSession(
    workspace: workspace, pool: pool,
    solvers: findSolvers(ProcessInfo.processInfo.environment),
    workers: options.workers ?? ProcessInfo.processInfo.activeProcessorCount)
}
