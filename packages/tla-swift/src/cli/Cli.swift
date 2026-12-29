/// tla-ts src/cli.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

private let checkStackSize = 512 * 1024 * 1024
// Freeing a deep chain of scopes recurses too, so half of the stack stays free for it.
private let stackGuardMargin: UInt = 256 * 1024 * 1024

private func serveWorker(descriptor: Int32, run: ([String]) -> Int32) throws {
  let original = FileManager.default.currentDirectoryPath
  guard let input = fdopen(descriptor, "r") else { throw CocoaError(.fileReadUnknown) }
  defer { fclose(input) }
  _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
  let decoder = JSONDecoder()
  var buffer: UnsafeMutablePointer<CChar>?
  var capacity = 0
  defer { free(buffer) }
  while true {
    let count = getline(&buffer, &capacity, input)
    guard count > 0, let buffer else { return }
    let request = try decoder.decode([String].self, from: Data(bytes: buffer, count: count))
    guard let directory = request.first, chdir(directory) == 0 else {
      throw CocoaError(.fileReadNoSuchFile)
    }
    var status = UInt8(truncatingIfNeeded: run(Array(request.dropFirst())))
    guard fflush(stdout) == 0, fflush(stderr) == 0, chdir(original) == 0,
      write(descriptor, &status, 1) == 1
    else { throw CocoaError(.fileWriteUnknown) }
  }
}

private func runCliRequest(_ args: [String]) -> Int32 {
  do {
    _ = resetStringOrder()
    return Int32(try runCli(args))
  } catch {
    let message = String(describing: error)
    logStderr(message)
    logStderr(
      "\ntla-swift crashed. This is a bug in tla-swift. Please report it with the command you ran and the output above:\nhttps://github.com/ralphbibera/tla-swift/issues/new"
    )
    return 1
  }
}

public func runMain() -> Never {
  let thread = Thread {
    var top: UInt8 = 0
    let topAddress = withUnsafeMutablePointer(to: &top) { UInt(bitPattern: $0) }
    let usable = UInt(checkStackSize) - stackGuardMargin
    engineStackLimit = topAddress > usable ? topAddress - usable : 0
    if let value = ProcessInfo.processInfo.environment["TLA_CONFORMANCE_FD"],
      let descriptor = Int32(value), CommandLine.arguments.count == 1
    {
      unsetenv("TLA_CONFORMANCE_FD")
      do {
        try serveWorker(descriptor: descriptor) { runCliRequest($0) }
        exit(0)
      } catch {
        logStderr(String(describing: error))
        exit(1)
      }
    }
    exit(runCliRequest(Array(CommandLine.arguments.dropFirst())))
  }
  thread.stackSize = checkStackSize
  thread.start()
  dispatchMain()
}
