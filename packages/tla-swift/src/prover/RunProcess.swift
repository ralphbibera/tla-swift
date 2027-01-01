/// tla-ts src/prover/run-process.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

struct ProcessCommand {
  let path: String
  let args: [String]
  var environment: [String: String]?

  init(path: String, args: [String], environment: [String: String]? = nil) {
    self.path = path
    self.args = args
    self.environment = environment
  }
}

struct ProcessOptions {
  var timeLimitMs: Int?
  var signal: CascadeSignal?

  init(timeLimitMs: Int? = nil, signal: CascadeSignal? = nil) {
    self.timeLimitMs = timeLimitMs
    self.signal = signal
  }
}

enum ProcessEnding: String, Sendable {
  case complete
  case timedOut = "timed out"
  case cutOff = "cut off"

  var description: String { rawValue }
}

struct ProcessResult {
  let output: String
  let errorOutput: String
  let ending: ProcessEnding
  let failure: String?
  let timeUsedMs: Double
}

private let maximumTimerMs = Int(Int32.max)
private let maximumOutputBytes = 1 << 28

private func isSafeShellByte(_ byte: UInt8) -> Bool {
  (43...58).contains(byte) || byte == 61 || byte == 64
    || (65...90).contains(byte) || byte == 95 || (97...122).contains(byte)
}

func quoteShellArgument(_ argument: String) -> String {
  let bytes = Array(argument.utf8)
  if !bytes.isEmpty && bytes.allSatisfy(isSafeShellByte) {
    return argument
  }
  return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

// Mutable state is guarded by lock; handle and callbacks are set once in init.
final class StreamReader: @unchecked Sendable {
  private let handle: FileHandle
  private let onOverflow: () -> Void
  private let onChunk: ((Data) -> Void)?
  private let lock = NSLock()
  private var chunks: [Data] = []
  private var byteCount = 0
  private var isFinished = false
  private var isStopped = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var thread: Thread?

  init(
    _ handle: FileHandle, onOverflow: @escaping () -> Void,
    onChunk: ((Data) -> Void)? = nil
  ) {
    self.handle = handle
    self.onOverflow = onOverflow
    self.onChunk = onChunk
    let fd = handle.fileDescriptor
    let flags = fcntl(fd, F_GETFL, 0)
    if flags >= 0 {
      _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    }
    let thread = Thread { [weak self] in self?.run() }
    self.thread = thread
    thread.start()
  }

  private func run() {
    while true {
      var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
      let ready = poll(&descriptor, 1, 20)
      if ready < 0 {
        if errno == EINTR { continue }
        finish()
        return
      }
      if ready == 0 {
        lock.lock()
        let isActive = !isFinished && !isStopped
        lock.unlock()
        if !isActive { return }
        continue
      }
      lock.lock()
      if isFinished || isStopped {
        lock.unlock()
        return
      }
      var buffer = [UInt8](repeating: 0, count: 65536)
      let count = read(handle.fileDescriptor, &buffer, buffer.count)
      let readError = errno
      lock.unlock()
      if count > 0 {
        receive(Data(buffer[0..<count]))
        continue
      }
      if count == 0 {
        finish()
        return
      }
      if readError == EINTR || readError == EAGAIN || readError == EWOULDBLOCK { continue }
      finish()
      return
    }
  }

  private func receive(_ data: Data) {
    if data.isEmpty {
      finish()
      return
    }
    lock.lock()
    if isFinished || isStopped {
      lock.unlock()
      return
    }
    byteCount += data.count
    if byteCount > maximumOutputBytes {
      lock.unlock()
      onOverflow()
      stop()
      return
    }
    chunks.append(data)
    lock.unlock()
    onChunk?(data)
  }

  func stop() {
    lock.lock()
    if isStopped || isFinished {
      lock.unlock()
      return
    }
    isStopped = true
    isFinished = true
    let pending = waiters
    waiters = []
    lock.unlock()
    for waiter in pending { waiter.resume() }
  }

  private func finish() {
    lock.lock()
    if isFinished {
      lock.unlock()
      return
    }
    isFinished = true
    let pending = waiters
    waiters = []
    lock.unlock()
    for waiter in pending { waiter.resume() }
  }

  func waitDone() async {
    await withCheckedContinuation { continuation in
      lock.lock()
      if isFinished {
        lock.unlock()
        continuation.resume()
      } else {
        waiters.append(continuation)
        lock.unlock()
      }
    }
  }

  var data: Data {
    lock.lock()
    defer { lock.unlock() }
    var result = Data()
    for chunk in chunks { result.append(chunk) }
    return result
  }

  var text: String { String(decoding: data, as: UTF8.self) }
}

func readStream(
  _ handle: FileHandle, onOverflow: @escaping () -> Void,
  onChunk: ((Data) -> Void)? = nil
) -> StreamReader {
  StreamReader(handle, onOverflow: onOverflow, onChunk: onChunk)
}

enum ProcessStdin {
  case ignore
  case pipe
  case handle(FileHandle)
}

// Mutable state is guarded by lock; process and pipes are immutable after init.
final class RunningProcess: @unchecked Sendable {
  let process: Process
  let stdin: FileHandle?
  let stdout: FileHandle
  let stderr: FileHandle
  let stdoutPipe: Pipe
  let stderrPipe: Pipe
  let stdinPipe: Pipe?
  private var stdoutReader: StreamReader?
  private var stderrReader: StreamReader?
  private var pid: Int32 = 0
  private let lock = NSLock()
  private var isExited = false
  private var exitWaiters: [CheckedContinuation<Void, Never>] = []

  init(
    process: Process, stdin: FileHandle?, stdinPipe: Pipe?, stdoutPipe: Pipe, stderrPipe: Pipe
  ) {
    self.process = process
    self.stdin = stdin
    self.stdinPipe = stdinPipe
    self.stdoutPipe = stdoutPipe
    self.stderrPipe = stderrPipe
    stdout = stdoutPipe.fileHandleForReading
    stderr = stderrPipe.fileHandleForReading
  }

  func setPid(_ value: Int32) {
    lock.lock()
    pid = value
    lock.unlock()
  }

  func setReaders(stdout: StreamReader? = nil, stderr: StreamReader? = nil) {
    lock.lock()
    if let stdout { stdoutReader = stdout }
    if let stderr { stderrReader = stderr }
    lock.unlock()
  }

  func stopReaders() {
    lock.lock()
    let stdout = stdoutReader
    let stderr = stderrReader
    lock.unlock()
    stdout?.stop()
    stderr?.stop()
  }

  func killGroup() {
    lock.lock()
    let pid = self.pid
    lock.unlock()
    guard pid > 0 else { return }
    let descendants = descendantProcesses(of: pid)
    kill(pid, SIGKILL)
    for descendant in descendants { kill(descendant, SIGKILL) }
  }

  func markExited() {
    lock.lock()
    if isExited {
      lock.unlock()
      return
    }
    isExited = true
    let pending = exitWaiters
    exitWaiters = []
    lock.unlock()
    for waiter in pending { waiter.resume() }
  }

  func waitUntilExit() async {
    await withCheckedContinuation { continuation in
      lock.lock()
      if isExited {
        lock.unlock()
        continuation.resume()
      } else {
        exitWaiters.append(continuation)
        lock.unlock()
      }
    }
  }
}

private func childProcesses(of pid: Int32) -> [Int32] {
  guard let text = try? String(contentsOfFile: "/proc/\(pid)/task/\(pid)/children", encoding: .utf8)
  else { return [] }
  return text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
    .compactMap { Int32($0) }
}

private func descendantProcesses(of pid: Int32) -> [Int32] {
  var result: [Int32] = []
  for child in childProcesses(of: pid) {
    result.append(contentsOf: descendantProcesses(of: child))
    result.append(child)
  }
  return result
}

func isRunning(_ child: RunningProcess) -> Bool {
  child.process.isRunning
}

func stopChild(_ child: RunningProcess) {
  if isRunning(child) { child.killGroup() }
  child.stopReaders()
}

private func resolveExecutable(_ path: String, _ environment: [String: String]) -> String {
  if path.contains("/") { return path }
  let directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
  for directory in directories {
    let candidate = (directory as NSString).appendingPathComponent(path)
    if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
  }
  return path
}

func startCommand(_ command: ProcessCommand, stdin mode: ProcessStdin) throws -> RunningProcess {
  let process = Process()
  var stdinPipe: Pipe?
  let stdinHandle: FileHandle?
  switch mode {
  case .ignore:
    process.standardInput = FileHandle.nullDevice
    stdinHandle = nil
    stdinPipe = nil
  case .pipe:
    let pipe = Pipe()
    process.standardInput = pipe
    stdinPipe = pipe
    stdinHandle = pipe.fileHandleForWriting
  case .handle(let handle):
    process.standardInput = handle
    stdinHandle = nil
    stdinPipe = nil
  }
  let stdoutPipe = Pipe()
  let stderrPipe = Pipe()
  process.standardOutput = stdoutPipe
  process.standardError = stderrPipe
  var environment = ProcessInfo.processInfo.environment
  if let extra = command.environment {
    for (key, value) in extra { environment[key] = value }
  }
  process.environment = environment
  let executable = resolveExecutable(command.path, environment)
  process.executableURL = URL(fileURLWithPath: executable)
  process.arguments = command.args
  let child = RunningProcess(
    process: process, stdin: stdinHandle, stdinPipe: stdinPipe, stdoutPipe: stdoutPipe,
    stderrPipe: stderrPipe)
  process.terminationHandler = { [weak child] _ in
    guard let child else { return }
    child.killGroup()
    StopSignals.shared.forget(child)
    child.markExited()
  }
  do {
    try StopSignals.shared.start(child)
  } catch {
    throw TlaProverError("Failed to launch \(command.path): \(error)")
  }
  stdoutPipe.fileHandleForWriting.closeFile()
  stderrPipe.fileHandleForWriting.closeFile()
  return child
}

/// Writes text to a command's input and drops the error of a command that stopped before it read all its input,
/// as the empty `error` listener in tla-ts's `startCommand` does. Node also keeps SIGPIPE from ending the process.
func writeInput(_ stdin: FileHandle, _ text: String) {
  #if canImport(Darwin)
    _ = fcntl(stdin.fileDescriptor, F_SETNOSIGPIPE, 1)
    try? stdin.write(contentsOf: Data(text.utf8))
  #else
    // The signal goes to the thread that writes, so other threads and later children keep their own setting.
    var pipeSignal = sigset_t()
    var previousMask = sigset_t()
    sigemptyset(&pipeSignal)
    sigaddset(&pipeSignal, SIGPIPE)
    pthread_sigmask(SIG_BLOCK, &pipeSignal, &previousMask)
    try? stdin.write(contentsOf: Data(text.utf8))
    var pending = sigset_t()
    sigemptyset(&pending)
    sigpending(&pending)
    if sigismember(&pending, SIGPIPE) == 1 {
      var received: Int32 = 0
      sigwait(&pipeSignal, &received)
    }
    pthread_sigmask(SIG_SETMASK, &previousMask, nil)
  #endif
}

private func signalName(_ code: Int32) -> String {
  switch code {
  case 1: return "SIGHUP"
  case 2: return "SIGINT"
  case 3: return "SIGQUIT"
  case 6: return "SIGABRT"
  case 9: return "SIGKILL"
  case 11: return "SIGSEGV"
  case 13: return "SIGPIPE"
  case 14: return "SIGALRM"
  case 15: return "SIGTERM"
  default: return "signal \(code)"
  }
}

func getExitFailure(_ child: RunningProcess) -> String? {
  if child.process.terminationReason == .uncaughtSignal {
    return "was killed by \(signalName(child.process.terminationStatus))"
  }
  return child.process.terminationStatus == 0
    ? nil : "exited with code \(child.process.terminationStatus)"
}

// Mutable children array is guarded by lock.
final class ProcessGroup: @unchecked Sendable {
  private let lock = NSLock()
  private var children: [RunningProcess] = []

  func add(_ child: RunningProcess) {
    lock.lock()
    children.append(child)
    lock.unlock()
  }

  func snapshot() -> [RunningProcess] {
    lock.lock()
    defer { lock.unlock() }
    return children
  }
}

struct Supervision {
  let isTimedOut: Bool
  let overflow: String?
  let timeUsedMs: Double
}

// Mutable flags are guarded by lock.
private final class SupervisionState: @unchecked Sendable {
  let lock = NSLock()
  var isTimedOut = false
  var isOverflowing = false
  var isDone = false

  func withStateLock<Result>(_ body: () -> Result) -> Result {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }
}

func supervise(
  _ group: ProcessGroup, _ options: ProcessOptions,
  _ work: @escaping (@escaping @Sendable () -> Void) async throws -> Void
) async throws -> Supervision {
  let start = DispatchTime.now().uptimeNanoseconds
  let state = SupervisionState()
  @Sendable func stop() {
    for child in group.snapshot() { stopChild(child) }
  }
  @Sendable func stopLate() {
    let shouldStop = state.withStateLock { () -> Bool in
      if state.isDone || !group.snapshot().contains(where: isRunning) { return false }
      state.isTimedOut = true
      return true
    }
    if shouldStop { stop() }
  }
  let stopOverflow: @Sendable () -> Void = {
    state.withStateLock { state.isOverflowing = true }
    stop()
  }
  if let timeLimitMs = options.timeLimitMs, timeLimitMs <= maximumTimerMs {
    let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeLimitMs) * 1_000_000
    let thread = Thread {
      while true {
        if state.withStateLock({ state.isDone }) { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if now >= deadline {
          stopLate()
          return
        }
        let remaining = min(UInt64(20_000), (deadline - now) / 1000)
        usleep(UInt32(max(1000, remaining)))
      }
    }
    thread.start()
  }
  let observer = options.signal?.observe { stop() }
  do {
    try options.signal?.throwIfAborted()
    try await work(stopOverflow)
    try options.signal?.throwIfAborted()
  } catch {
    stop()
    if let observer { options.signal?.removeObserver(observer) }
    state.withStateLock { state.isDone = true }
    throw error
  }
  let (isTimedOut, isOverflowing) = state.withStateLock {
    state.isDone = true
    return (state.isTimedOut, state.isOverflowing)
  }
  if let observer { options.signal?.removeObserver(observer) }
  let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
  return Supervision(
    isTimedOut: isTimedOut,
    overflow: isOverflowing ? "wrote more than \(maximumOutputBytes) bytes" : nil,
    timeUsedMs: elapsed)
}

// Accessed only from the owning pipeline task sequentially; guarded by lock for Sendable safety.
private final class PipelineCollectors: @unchecked Sendable {
  private let lock = NSLock()
  private var _stderrReaders: [StreamReader] = []
  private var _stdoutReader: StreamReader?

  var stderrReaders: [StreamReader] {
    lock.lock()
    defer { lock.unlock() }
    return _stderrReaders
  }

  var stdoutReader: StreamReader? {
    lock.lock()
    defer { lock.unlock() }
    return _stdoutReader
  }

  func appendStderr(_ reader: StreamReader) {
    lock.lock()
    _stderrReaders.append(reader)
    lock.unlock()
  }

  func setStdout(_ reader: StreamReader) {
    lock.lock()
    _stdoutReader = reader
    lock.unlock()
  }
}

func runPipeline(
  _ commands: [ProcessCommand], _ options: ProcessOptions
) async throws -> ProcessResult {
  let group = ProcessGroup()
  let collectors = PipelineCollectors()
  let supervision = try await supervise(group, options) { stopOverflow in
    if commands.isEmpty { return }
    var previousStdout: FileHandle?
    for (index, command) in commands.enumerated() {
      let stdinMode: ProcessStdin
      if index == 0 {
        stdinMode = .ignore
      } else if let source = previousStdout {
        stdinMode = .handle(source)
      } else {
        stdinMode = .ignore
      }
      let child = try startCommand(command, stdin: stdinMode)
      group.add(child)
      let errorReader = readStream(child.stderr, onOverflow: stopOverflow)
      collectors.appendStderr(errorReader)
      if index < commands.count - 1 {
        child.setReaders(stderr: errorReader)
        previousStdout = child.stdout
      } else {
        let outputReader = readStream(child.stdout, onOverflow: stopOverflow)
        child.setReaders(stdout: outputReader, stderr: errorReader)
        collectors.setStdout(outputReader)
      }
    }
    let children = group.snapshot()
    await withTaskGroup(of: Void.self) { taskGroup in
      for child in children {
        taskGroup.addTask { await child.waitUntilExit() }
      }
      for reader in collectors.stderrReaders {
        taskGroup.addTask { await reader.waitDone() }
      }
      if let reader = collectors.stdoutReader {
        taskGroup.addTask { await reader.waitDone() }
      }
    }
  }
  let children = group.snapshot()
  let failures = children.map(getExitFailure)
  let hasSignalExit = children.contains {
    $0.process.terminationReason == .uncaughtSignal
  }
  let isCutOff =
    supervision.overflow != nil || hasSignalExit
    || failures.dropLast().contains(where: { $0 != nil })
  let ending: ProcessEnding =
    supervision.isTimedOut ? .timedOut : isCutOff ? .cutOff : .complete
  return ProcessResult(
    output: collectors.stdoutReader?.text ?? "",
    errorOutput: collectors.stderrReaders.map(\.text).joined(),
    ending: ending,
    failure: supervision.overflow ?? failures.first(where: { $0 != nil }) ?? nil,
    timeUsedMs: supervision.timeUsedMs)
}

/// Stops the solvers and closes the open workspaces when a signal stops the program.
// Mutable state is guarded by lock, except running, which is guarded by startLock; the pipe is made once.
private final class StopSignals: @unchecked Sendable {
  static let shared = StopSignals()
  private let lock = NSLock()
  /// Held while a command starts and while a signal stops them all, so that none is missed.
  private let startLock = NSLock()
  private var running: [ObjectIdentifier: RunningProcess] = [:]
  private let pipe = Pipe()
  private let writeEnd: Int32
  private var isReading = false
  private var closers: [ObjectIdentifier: () -> Void] = [:]
  private var previous: [Int32: sigaction] = [:]

  private init() { writeEnd = pipe.fileHandleForWriting.fileDescriptor }

  func start(_ child: RunningProcess) throws {
    startLock.lock()
    defer { startLock.unlock() }
    try child.process.run()
    child.setPid(child.process.processIdentifier)
    running[ObjectIdentifier(child)] = child
  }

  func forget(_ child: RunningProcess) {
    startLock.lock()
    defer { startLock.unlock() }
    running[ObjectIdentifier(child)] = nil
  }

  func add(_ workspace: ProverWorkspace) {
    lock.lock()
    defer { lock.unlock() }
    closers[ObjectIdentifier(workspace)] = { [weak workspace] in workspace?.close() }
    if closers.count == 1 { listen() }
  }

  func remove(_ workspace: ProverWorkspace) {
    lock.lock()
    defer { lock.unlock() }
    guard closers.removeValue(forKey: ObjectIdentifier(workspace)) != nil, closers.isEmpty
    else { return }
    for (number, action) in previous {
      var action = action
      sigaction(number, &action, nil)
    }
    previous = [:]
  }

  private func listen() {
    if !isReading {
      isReading = true
      let thread = Thread { [self] in readSignals() }
      thread.start()
    }
    // A command under nohup ignores SIGHUP, and a handler would undo that.
    for number in [SIGHUP, SIGINT, SIGTERM] where number != SIGHUP || isatty(2) == 1 {
      var action = sigaction()
      // SIG_IGN would pass to the solvers, so this is a handler.
      let handler: @convention(c) (Int32) -> Void = { number in
        let error = errno
        var byte = UInt8(truncatingIfNeeded: number)
        _ = write(StopSignals.shared.writeEnd, &byte, 1)
        errno = error
      }
      #if canImport(Darwin)
        action.__sigaction_u.__sa_handler = handler
      #else
        action.__sigaction_handler.sa_handler = handler
      #endif
      action.sa_flags = Int32(SA_RESTART)
      var old = sigaction()
      sigaction(number, &action, &old)
      previous[number] = old
    }
  }

  private func readSignals() {
    while let byte = pipe.fileHandleForReading.readData(ofLength: 1).first {
      lock.lock()
      let closing = Array(closers.values)
      lock.unlock()
      startLock.lock()
      for child in running.values { child.killGroup() }
      for close in closing { close() }
      kill(getpid(), Int32(byte))
      startLock.unlock()
    }
  }
}

// Mutable isClosed flag is guarded by lock.
final class ProverWorkspace: @unchecked Sendable {
  let directory: String
  let signal: CascadeSignal
  private let lock = NSLock()
  private var isClosed = false

  init(signal external: CascadeSignal? = nil) throws {
    directory = (NSTemporaryDirectory() as NSString)
      .appendingPathComponent("tla-ts-\(UUID().uuidString.lowercased())")
    try FileManager.default.createDirectory(
      atPath: directory, withIntermediateDirectories: true)
    signal = CascadeSignal()
    if let external {
      external.observe { [weak self] in self?.signal.abort() }
      if external.aborted { signal.abort() }
    }
    StopSignals.shared.add(self)
  }

  func writeFile(_ name: String, _ text: String) throws -> String {
    try signal.throwIfAborted()
    let path = (directory as NSString).appendingPathComponent(name)
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return path
  }

  func close() {
    lock.lock()
    if isClosed {
      lock.unlock()
      return
    }
    isClosed = true
    lock.unlock()
    signal.abort()
    try? FileManager.default.removeItem(atPath: directory)
    StopSignals.shared.remove(self)
  }

  deinit { close() }
}

func openWorkspace(_ signal: CascadeSignal? = nil) throws -> ProverWorkspace {
  try ProverWorkspace(signal: signal)
}
