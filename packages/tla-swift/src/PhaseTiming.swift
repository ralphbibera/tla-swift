import Foundation

enum PhaseTiming {
  static let enabled = ProcessInfo.processInfo.environment["TLA_PHASE_TIMING"] != nil
  private static let lock = NSLock()

  static func measure<R>(_ name: String, _ body: () throws -> R) rethrows -> R {
    guard enabled else { return try body() }
    let start = DispatchTime.now().uptimeNanoseconds
    defer {
      let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
      let line = String(format: "TLA_PHASE %@ %.3fms\n", name, elapsed)
      lock.lock()
      FileHandle.standardError.write(Data(line.utf8))
      lock.unlock()
    }
    return try body()
  }
}
