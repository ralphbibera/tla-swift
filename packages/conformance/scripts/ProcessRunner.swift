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

func runProcess(
  executable: URL, arguments: [String], directory: URL, timeout: Int
) throws -> ProcessResult {
  var outFD: [Int32] = [0, 0]
  var errFD: [Int32] = [0, 0]
  guard pipe(&outFD) == 0, pipe(&errFD) == 0 else {
    throw ReplayError("Unable to create process pipes")
  }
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
  let environmentStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
  var environment = environmentStrings.map { strdup($0) }
  environment.append(nil)
  defer {
    for pointer in environment where pointer != nil { free(pointer) }
  }
  let spawned = posix_spawn(
    &pid, executable.path, &actions, &attributes, &argv, &environment)
  if spawned != 0 {
    close(outFD[0]); close(outFD[1]); close(errFD[0]); close(errFD[1])
    throw ReplayError("Unable to launch checker: \(String(cString: strerror(spawned)))")
  }
  close(outFD[1])
  close(errFD[1])
  setNonBlocking(outFD[0])
  setNonBlocking(errFD[0])

  var stdoutData: Data? = Data()
  var stderrSink: Data? = nil
  var outOpen = true
  var errOpen = true
  var status: Int32 = 0
  var exited = false
  var timedOut = false
  var killedAt: Date?
  let deadline = Date().addingTimeInterval(TimeInterval(timeout))

  while true {
    if outOpen { outOpen = !drain(outFD[0], into: &stdoutData) }
    if errOpen { errOpen = !drain(errFD[0], into: &stderrSink) }
    if !exited {
      let waited = waitpid(pid, &status, WNOHANG)
      if waited == pid {
        exited = true
        continue
      }
      if waited == -1 && errno != EINTR {
        exited = true
        continue
      }
    }
    if exited { break }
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
      pollfd(fd: outOpen ? outFD[0] : -1, events: Int16(POLLIN), revents: 0),
      pollfd(fd: errOpen ? errFD[0] : -1, events: Int16(POLLIN), revents: 0),
    ]
    if outOpen || errOpen {
      _ = poll(&descriptors, 2, 20)
    } else {
      usleep(10_000)
    }
  }

  if !exited {
    kill(-pid, SIGKILL)
    kill(pid, SIGKILL)
    let grace = Date().addingTimeInterval(1.0)
    while Date() < grace {
      let waited = waitpid(pid, &status, WNOHANG)
      if waited == pid {
        exited = true
        break
      }
      if waited == -1 && errno != EINTR {
        exited = true
        break
      }
      usleep(1_000)
    }
  }
  if outOpen { _ = drain(outFD[0], into: &stdoutData) }
  if errOpen { _ = drain(errFD[0], into: &stderrSink) }
  close(outFD[0])
  close(errFD[0])

  let exitCode = Int32((status >> 8) & 0xff)
  let signalCode: Int32?
  let terminationSignal = status & 0x7f
  if terminationSignal != 0 && terminationSignal != 0x7f {
    signalCode = terminationSignal
  } else {
    signalCode = nil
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
