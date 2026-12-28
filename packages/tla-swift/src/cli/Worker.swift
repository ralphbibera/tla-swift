import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

func serveWorker(descriptor: Int32, run: ([String]) -> Int32) throws {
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
    guard fflush(stdout) == 0, chdir(original) == 0,
      write(descriptor, &status, 1) == 1
    else { throw CocoaError(.fileWriteUnknown) }
  }
}
