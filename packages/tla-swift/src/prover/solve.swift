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
    return SOLVERS[installed.solver]!.commands.enumerated().map { index, command in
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
  guard let args = SOLVERS[installed.solver]!.sessionArguments else { return nil }
  return ProcessCommand(path: installed.paths[0], args: args)
}

private func firstLine(_ text: String) -> String? {
  guard let expression = try? NSRegularExpression(pattern: "\\S.{0,499}") else { return nil }
  guard let match = expression.firstMatch(
    in: text, range: NSRange(text.startIndex..., in: text)),
    let range = Range(match.range, in: text)
  else { return nil }
  return String(text[range])
}

private func isabelleError(_ output: String) -> String? {
  for line in output.components(separatedBy: "\n") where line.hasPrefix("*** ") {
    var detail = String(line.dropFirst(4))
    if let range = detail.range(of: " (line ") {
      detail = String(detail[..<range.lowerBound])
    }
    if detail.hasSuffix(":") { detail.removeLast() }
    return detail
  }
  return nil
}

func describeFailure(_ result: ProcessResult) -> String {
  let detail = firstLine(result.errorOutput) ?? isabelleError(result.output) ?? firstLine(result.output)
  return "\(result.failure ?? "")\(detail == nil ? "" : ": \(detail!)")"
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
    let path = try workspace.writeFile(request.file, request.text)
    if let session = getSession(request) {
      var text = request.text
      if text.hasSuffix("(exit)\n") { text.removeLast(7) }
      return try await pool.ask(session, rlimit: request.rlimit, text, options)
    }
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
