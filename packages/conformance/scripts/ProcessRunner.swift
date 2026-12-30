import Foundation

#if canImport(Glibc)
  import Glibc
#elseif canImport(Darwin)
  import Darwin
#endif

struct ProcessResult {
  let stdout: Data
  let exitCode: Int32
  let signal: Int32?
  let timedOut: Bool
}

private func setNonBlocking(_ fd: Int32) {
  let flags = fcntl(fd, F_GETFL, 0)
  if flags >= 0 {
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
  }
}

private func drain(_ fd: Int32, into buffer: inout Data?) -> Bool {
  var local = [UInt8](repeating: 0, count: 65536)
  while true {
    let count = local.withUnsafeMutableBytes { bytes in
      read(fd, bytes.baseAddress, bytes.count)
    }
    if count > 0 {
      if buffer != nil {
        buffer!.append(contentsOf: local[0..<count])
      }
    } else if count == 0 {
      return true
    } else if errno == EAGAIN || errno == EWOULDBLOCK {
      return false
    } else if errno == EINTR {
      continue
    } else {
      return true
    }
  }
}

private func makeControlSocket() throws -> [Int32] {
  var descriptors: [Int32] = [0, 0]
  #if canImport(Glibc)
    let kind = Int32(SOCK_STREAM.rawValue)
  #else
    let kind = SOCK_STREAM
  #endif
  guard socketpair(AF_UNIX, kind, 0, &descriptors) == 0 else {
    throw ReplayError("Unable to open checker control socket")
  }
  #if canImport(Darwin)
    var enabled: Int32 = 1
    guard
      setsockopt(
        descriptors[0], SOL_SOCKET, SO_NOSIGPIPE, &enabled,
        socklen_t(MemoryLayout<Int32>.size)) == 0
    else {
      for fd in descriptors { close(fd) }
      throw ReplayError("Unable to configure checker control socket")
    }
  #endif
  for fd in descriptors { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
  setNonBlocking(descriptors[0])
  return descriptors
}

private func sendRequest(_ request: Data, from offset: Int, to fd: Int32) -> Int {
  #if canImport(Glibc)
    let flags = Int32(MSG_NOSIGNAL)
  #else
    let flags: Int32 = 0
  #endif
  return request.withUnsafeBytes { bytes in
    send(fd, bytes.baseAddress?.advanced(by: offset), bytes.count - offset, flags)
  }
}

private final class CheckerProcess {
  let pid: pid_t
  let output: Int32
  let errors: Int32
  let control: Int32
  var exited = false
  var completed = 0

  init(pid: pid_t, output: Int32, errors: Int32, control: Int32) {
    self.pid = pid
    self.output = output
    self.errors = errors
    self.control = control
  }

  deinit {
    close(output)
    close(errors)
    if control >= 0 { close(control) }
    if !exited {
      kill(-pid, SIGKILL)
      kill(pid, SIGKILL)
      while waitpid(pid, nil, 0) == -1 && errno == EINTR {}
    }
  }
}

final class CheckerWorker {
  fileprivate var child: CheckerProcess?

  var processID: pid_t? { child?.pid }
}

private let launchLock = NSLock()

private func launchChecker(
  executable: URL, arguments: [String], directory: URL, reusable: Bool
) throws -> CheckerProcess {
  // Another concurrent spawn must not inherit the pipe ends before close-on-exec is set.
  launchLock.lock()
  defer { launchLock.unlock() }
  var outFD: [Int32] = [0, 0]
  var errFD: [Int32] = [0, 0]
  guard pipe(&outFD) == 0 else { throw ReplayError("Unable to create stdout pipe") }
  defer { close(outFD[1]) }
  var launched = false
  defer { if !launched { close(outFD[0]) } }
  guard pipe(&errFD) == 0 else { throw ReplayError("Unable to create stderr pipe") }
  defer {
    close(errFD[1])
    if !launched { close(errFD[0]) }
  }
  let control = reusable ? try makeControlSocket() : nil
  defer {
    if let control {
      close(control[1])
      if !launched { close(control[0]) }
    }
  }
  for fd in [outFD[0], errFD[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
  #if canImport(Darwin)
    var actions: posix_spawn_file_actions_t? = nil
  #else
    var actions = posix_spawn_file_actions_t()
  #endif
  posix_spawn_file_actions_init(&actions)
  defer { posix_spawn_file_actions_destroy(&actions) }
  posix_spawn_file_actions_addchdir_np(&actions, directory.path)
  posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
  posix_spawn_file_actions_adddup2(&actions, outFD[1], STDOUT_FILENO)
  posix_spawn_file_actions_adddup2(&actions, errFD[1], STDERR_FILENO)
  posix_spawn_file_actions_addclose(&actions, outFD[0])
  posix_spawn_file_actions_addclose(&actions, errFD[0])
  posix_spawn_file_actions_addclose(&actions, outFD[1])
  posix_spawn_file_actions_addclose(&actions, errFD[1])

  #if canImport(Darwin)
    var attributes: posix_spawnattr_t? = nil
  #else
    var attributes = posix_spawnattr_t()
  #endif
  posix_spawnattr_init(&attributes)
  defer { posix_spawnattr_destroy(&attributes) }
  posix_spawnattr_setflags(
    &attributes,
    Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
  posix_spawnattr_setpgroup(&attributes, 0)
  var emptySignals = sigset_t()
  sigemptyset(&emptySignals)
  posix_spawnattr_setsigmask(&attributes, &emptySignals)
  var defaultSignals = sigset_t()
  sigfillset(&defaultSignals)
  posix_spawnattr_setsigdefault(&attributes, &defaultSignals)

  let argvStrings = [executable.path] + arguments
  var argv = argvStrings.map { strdup($0) }
  argv.append(nil)
  defer {
    for pointer in argv where pointer != nil { free(pointer) }
  }
  var pid: pid_t = 0
  var variables = ProcessInfo.processInfo.environment
  if let control {
    // The child no longer needs the read end of stdout. Give its number to the control socket.
    posix_spawn_file_actions_adddup2(&actions, control[1], outFD[0])
    variables["TLA_CONFORMANCE_FD"] = String(outFD[0])
  }
  let environmentStrings = variables.map { "\($0.key)=\($0.value)" }
  var environment = environmentStrings.map { strdup($0) }
  environment.append(nil)
  defer {
    for pointer in environment where pointer != nil { free(pointer) }
  }
  let spawned = posix_spawn(
    &pid, executable.path, &actions, &attributes, &argv, &environment)
  if spawned != 0 {
    throw ReplayError("Unable to launch checker: \(String(cString: strerror(spawned)))")
  }
  launched = true
  setNonBlocking(outFD[0])
  setNonBlocking(errFD[0])

  return CheckerProcess(pid: pid, output: outFD[0], errors: errFD[0], control: control?[0] ?? -1)
}

func runProcess(
  executable: URL, arguments: [String], directory: URL, timeout: Int, worker: CheckerWorker? = nil
) throws -> ProcessResult {
  let request =
    worker == nil ? Data() : try JSONEncoder().encode([directory.path] + arguments) + [10]
  let child =
    try worker?.child
    ?? launchChecker(
      executable: executable, arguments: worker == nil ? arguments : [],
      directory: worker == nil ? directory : executable.deletingLastPathComponent(),
      reusable: worker != nil)
  worker?.child = nil
  let pid = child.pid
  var sent = 0
  var stdoutData: Data? = Data()
  var stderrSink: Data? = nil
  var outOpen = true
  var errOpen = true
  var status: Int32 = 0
  var timedOut = false
  var killedAt: Date?
  let deadline = Date().addingTimeInterval(TimeInterval(timeout))

  while true {
    if outOpen { outOpen = !drain(child.output, into: &stdoutData) }
    if errOpen { errOpen = !drain(child.errors, into: &stderrSink) }
    if let worker, !timedOut {
      if sent < request.count {
        let count = sendRequest(request, from: sent, to: child.control)
        if count > 0 { sent += count }
      } else {
        var code: UInt8 = 0
        if read(child.control, &code, 1) == 1 {
          // The reply follows fflush, so the last bytes may have arrived after the first drain.
          _ = drain(child.output, into: &stdoutData)
          child.completed += 1
          // Bound retention of cyclic graphs from completed checks.
          if child.completed < 128 { worker.child = child }
          return ProcessResult(
            stdout: stdoutData ?? Data(), exitCode: Int32(code), signal: nil, timedOut: false)
        }
      }
    }
    if !child.exited {
      let waited = waitpid(pid, &status, WNOHANG)
      if waited == pid {
        child.exited = true
        continue
      }
      if waited == -1 && errno != EINTR {
        child.exited = true
        continue
      }
    }
    if child.exited { break }
    let now = Date()
    if !timedOut && now >= deadline {
      timedOut = true
      killedAt = now
      kill(-pid, SIGKILL)
      kill(pid, SIGKILL)
      continue
    }
    if let killedAt, now.timeIntervalSince(killedAt) > 2.0 {
      break
    }
    var descriptors = [
      pollfd(fd: outOpen ? child.output : -1, events: Int16(POLLIN), revents: 0),
      pollfd(fd: errOpen ? child.errors : -1, events: Int16(POLLIN), revents: 0),
      pollfd(fd: child.control, events: Int16(sent < request.count ? POLLOUT : POLLIN), revents: 0),
    ]
    if outOpen || errOpen {
      _ = poll(&descriptors, 3, 20)
    } else {
      usleep(10_000)
    }
  }

  if !child.exited {
    kill(-pid, SIGKILL)
    kill(pid, SIGKILL)
    let grace = Date().addingTimeInterval(1.0)
    while Date() < grace {
      let waited = waitpid(pid, &status, WNOHANG)
      if waited == pid {
        child.exited = true
        break
      }
      if waited == -1 && errno != EINTR {
        child.exited = true
        break
      }
      usleep(1_000)
    }
  }
  if outOpen { _ = drain(child.output, into: &stdoutData) }
  if errOpen { _ = drain(child.errors, into: &stderrSink) }

  let exitCode = Int32((status >> 8) & 0xff)
  let signalCode: Int32?
  let terminationSignal = status & 0x7f
  if terminationSignal != 0 && terminationSignal != 0x7f {
    signalCode = terminationSignal
  } else {
    signalCode = nil
  }
  if worker != nil && signalCode == nil && !timedOut && exitCode == 0 {
    throw ReplayError("Checker exited without a worker reply")
  }
  return ProcessResult(
    stdout: stdoutData ?? Data(), exitCode: exitCode, signal: signalCode, timedOut: timedOut)
}

final class ProcessTimeout: @unchecked Sendable {
  private let lock = NSLock()
  private var pid: pid_t?
  private var isFinished = false

  init(pid: pid_t) {
    self.pid = pid
  }

  func fire() {
    lock.lock()
    defer { lock.unlock() }
    if let pid, !isFinished {
      kill(pid, SIGKILL)
    }
  }

  func finished() {
    lock.lock()
    isFinished = true
    pid = nil
    lock.unlock()
  }
}
