/// tla-ts src/prover/solver-pool.ts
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
      if tail[start..<(start + markerBytes.count)].elementsEqual(markerBytes) { return true }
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

private func hasReportedError(_ text: String) -> Bool {
  let units = Array(text.utf16)
  let errorPrefix = Array("(error ".utf16)
  var start = 0
  while start <= units.count {
    let remaining = units[start...]
    if remaining.count >= errorPrefix.count
      && remaining.prefix(errorPrefix.count).elementsEqual(errorPrefix)
    {
      return true
    }
    var index = start
    while index < units.count {
      let unit = units[index]
      if unit == 0x0a || unit == 0x0d || unit == 0x2028 || unit == 0x2029 {
        break
      }
      index += 1
    }
    if index >= units.count { break }
    start = index + 1
  }
  return false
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
    child.setReaders(stdout: stdout, stderr: stderr)
    streams.stdout = stdout
    streams.stderr = stderr
    Task {
      await child.waitUntilExit()
      waiter.resolve()
    }
    if let stdin = child.stdin {
      writeInput(stdin, "\(script)\n(echo \"\(marker)\")\n(reset)\n")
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
  let reportedError = hasReportedError(answer)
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
    // Z3 keeps an rlimit across (reset), so a session serves one budget.
    let key = "\(rlimit.map(String.init) ?? "undefined") \(command.path)"
    lock.lock()
    var waiting = (idle[key] ?? []).filter(isRunning)
    idle[key] = waiting
    let waitingChild = waiting.popLast()
    idle[key] = waiting
    lock.unlock()
    if let waitingChild {
      let result = try await askChild(waitingChild, key, script, options)
      if result.ending != .cutOff { return result }
    }
    let child = try startCommand(command, stdin: .pipe)
    return try await askChild(child, key, script, options)
  }
}

func openSolverPool(_ signal: CascadeSignal? = nil) -> SolverPool {
  SolverPool(signal: signal)
}
