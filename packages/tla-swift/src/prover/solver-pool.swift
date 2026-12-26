import Foundation

private final class MarkerWaiter {
  private let markerBytes: [UInt8]
  private let lock = NSLock()
  private var tail: [UInt8] = []
  private var isResolved = false
  private var continuation: CheckedContinuation<Void, Never>?

  init(marker: String) {
    markerBytes = Array(marker.utf8)
  }

  private func containsMarker() -> Bool {
    guard tail.count >= markerBytes.count else { return false }
    let lastStart = tail.count - markerBytes.count
    for start in 0...lastStart {
      if Array(tail[start..<start + markerBytes.count]) == markerBytes { return true }
    }
    return false
  }

  func append(_ data: Data) {
    lock.lock()
    tail.append(contentsOf: data)
    if containsMarker() {
      isResolved = true
      let waiter = continuation
      continuation = nil
      lock.unlock()
      waiter?.resume()
      return
    }
    if tail.count > markerBytes.count {
      tail = Array(tail.suffix(markerBytes.count))
    }
    lock.unlock()
  }

  func resolve() {
    lock.lock()
    guard !isResolved else {
      lock.unlock()
      return
    }
    isResolved = true
    let waiter = continuation
    continuation = nil
    lock.unlock()
    waiter?.resume()
  }

  func wait() async {
    await withCheckedContinuation { continuation in
      lock.lock()
      if isResolved {
        lock.unlock()
        continuation.resume()
      } else {
        self.continuation = continuation
        lock.unlock()
      }
    }
  }
}

private final class SessionStreams {
  var stdout: StreamReader?
  var stderr: StreamReader?
}

private func askSession(
  _ child: RunningProcess, _ script: String, _ options: ProcessOptions
) async throws -> ProcessResult {
  let marker = "tla-ts-\(UUID().uuidString.lowercased())"
  let waiter = MarkerWaiter(marker: marker)
  let streams = SessionStreams()
  let group = ProcessGroup()
  group.add(child)
  let supervision = try await supervise(group, options) { stopOverflow in
    let stdout = readStream(
      child.stdout, onOverflow: stopOverflow, onChunk: { waiter.append($0) })
    let stderr = readStream(child.stderr, onOverflow: stopOverflow)
    child.stdoutReader = stdout
    child.stderrReader = stderr
    streams.stdout = stdout
    streams.stderr = stderr
    Task {
      await child.waitUntilExit()
      waiter.resolve()
    }
    if let stdin = child.stdin {
      let text = "\(script)\n(echo \"\(marker)\")\n(reset)\n"
      try? stdin.write(contentsOf: Data(text.utf8))
    }
    await waiter.wait()
  }
  for stream in [streams.stdout, streams.stderr] {
    stream?.stop()
  }
  let output = streams.stdout?.text ?? ""
  let errorOutput = streams.stderr?.text ?? ""
  let markerRange = output.range(of: marker)
  let answer: String
  if let markerRange {
    var prefix = String(output[..<markerRange.lowerBound])
    if prefix.hasSuffix("\"") { prefix.removeLast() }
    answer = prefix
  } else {
    answer = output
  }
  let reportedError = answer.components(separatedBy: "\n").contains { $0.hasPrefix("(error ") }
  let failure =
    supervision.overflow
    ?? (markerRange == nil ? getExitFailure(child) : nil)
    ?? (reportedError ? "reported an error" : nil)
  let ending: ProcessEnding
  if supervision.isTimedOut {
    ending = .timedOut
  } else if markerRange == nil && child.process.terminationStatus != 0 {
    ending = .cutOff
  } else {
    ending = .complete
  }
  return ProcessResult(
    output: answer, errorOutput: errorOutput, ending: ending, failure: failure,
    timeUsedMs: supervision.timeUsedMs)
}

final class SolverPool {
  private let lock = NSLock()
  private var idle: [String: [RunningProcess]] = [:]
  private var observerToken: Int?

  init(signal: CascadeSignal?) {
    observerToken = nil
    if let signal {
      observerToken = signal.observe { [weak self] in self?.stopIdle() }
      if signal.aborted { stopIdle() }
    }
  }

  private func stopIdle() {
    lock.lock()
    let children = idle.values.flatMap { $0 }
    idle.removeAll()
    lock.unlock()
    for child in children { stopChild(child) }
  }

  private func askChild(
    _ child: RunningProcess, _ key: String, _ script: String, _ options: ProcessOptions
  ) async throws -> ProcessResult {
    let result = try await askSession(child, script, options)
    if result.ending != .complete {
      stopChild(child)
    } else if isRunning(child) {
      lock.lock()
      idle[key, default: []].append(child)
      lock.unlock()
    }
    return result
  }

  func ask(
    _ command: ProcessCommand, rlimit: Int?, _ script: String, _ options: ProcessOptions
  ) async throws -> ProcessResult {
    let key = "\(rlimit.map(String.init) ?? "undefined") \(command.path)"
    lock.lock()
    var waiting = (idle[key] ?? []).filter(isRunning)
    idle[key] = waiting
    let waitingChild = waiting.popLast()
    idle[key] = waiting
    lock.unlock()
    var result: ProcessResult?
    if let waitingChild {
      result = try await askChild(waitingChild, key, script, options)
    }
    if result == nil || result!.ending == .cutOff {
      let child = try startCommand(command, stdin: .pipe)
      return try await askChild(child, key, script, options)
    }
    return result!
  }
}

func openSolverPool(_ signal: CascadeSignal? = nil) -> SolverPool {
  SolverPool(signal: signal)
}
