/// A Mutex is the value that it guards and whether something holds it. The compiler writes its
/// methods into their callers, down to the lock of the system.
enum SilMutexCall {
  case lock, unlock, tryLock
  /// On Linux the lock is a number, and other functions follow when it isn't free. Up to Swift 6.3
  /// the number names the thread that holds the lock.
  case number(Int)
  case lockTaken, tryTaken, unlockOther

  init?(_ symbol: String) {
    switch symbol {
    case "@$sSo015os_unfair_lock_C0yySpySo0a1_b1_C2_sVGFTo": self = .lock
    case "@$sSo21os_unfair_lock_unlockyySpySo0a1_b1_C2_sVGFTo": self = .unlock
    case "@$sSo22os_unfair_lock_trylockySbSpySo0a1_b1_C2_sVGFTo": self = .tryLock
    case "@_swift_stdlib_gettid", "@$sSo20_swift_stdlib_gettids6UInt32VyFTo": self = .number(1)
    case "@$s15Synchronization12_MutexHandleV8unlockeds6UInt32VvgZ": self = .number(0)
    case "@$s15Synchronization12_MutexHandleV6lockeds6UInt32VvgZ": self = .number(1)
    case "@$s15Synchronization12_MutexHandleV9contendeds6UInt32VvgZ": self = .number(2)
    case "@$s15Synchronization12_MutexHandleV9_lockSlowyys6UInt32VF",
      "@$s15Synchronization12_MutexHandleV9_lockSlowyyF":
      self = .lockTaken
    case "@$s15Synchronization12_MutexHandleV12_tryLockSlowSbyF": self = .tryTaken
    case "@$s15Synchronization12_MutexHandleV11_unlockSlowyyF": self = .unlockOther
    default: return nil
    }
  }
}

func isSilMutex(_ type: String) -> Bool { type.hasPrefix("Mutex<") }

extension SilFunction {
  /// Whether the function takes the lock of a Mutex, and not one that it keeps itself.
  var usesMutex: Bool {
    lines.contains { $0.contains("\"addressOfRawLayout\"") || $0.contains("#_MutexHandle.") }
  }
}
