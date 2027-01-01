/// A Mutex is the value that it guards and whether something holds it. The compiler writes its
/// methods into their callers, down to the lock of the system.
enum SilMutexCall {
  case lock, unlock, tryLock
  /// Linux names the thread that holds the lock, and asks the kernel when the lock isn't free.
  case thread, lockTaken, tryTaken, unlockOther

  init?(_ symbol: String) {
    switch symbol {
    case "@$sSo015os_unfair_lock_C0yySpySo0a1_b1_C2_sVGFTo": self = .lock
    case "@$sSo21os_unfair_lock_unlockyySpySo0a1_b1_C2_sVGFTo": self = .unlock
    case "@$sSo22os_unfair_lock_trylockySbSpySo0a1_b1_C2_sVGFTo": self = .tryLock
    case "@_swift_stdlib_gettid": self = .thread
    case "@$s15Synchronization12_MutexHandleV9_lockSlowyys6UInt32VF": self = .lockTaken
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
