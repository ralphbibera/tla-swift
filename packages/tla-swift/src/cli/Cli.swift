/// tla-ts src/cli.ts
import Foundation

private let checkStackSize = 512 * 1024 * 1024
// Freeing a deep chain of scopes recurses too, so half of the stack stays free for it.
private let stackGuardMargin: UInt = 256 * 1024 * 1024

public func runMain() -> Never {
  let thread = Thread {
    var top: UInt8 = 0
    let topAddress = withUnsafeMutablePointer(to: &top) { UInt(bitPattern: $0) }
    let usable = UInt(checkStackSize) - stackGuardMargin
    engineStackLimit = topAddress > usable ? topAddress - usable : 0
    do {
      exit(Int32(try runCli()))
    } catch {
      let message = String(describing: error)
      logStderr(message)
      logStderr(
        "\ntla-swift crashed. This is a bug in tla-swift. Please report it with the command you ran and the output above:\nhttps://github.com/ralphbibera/tla-swift/issues/new"
      )
      exit(1)
    }
  }
  thread.stackSize = checkStackSize
  thread.start()
  dispatchMain()
}
