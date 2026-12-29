import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

struct ThreadLocalUInt: @unchecked Sendable {
  // Stores an inline UInt in pthread TLS; pthread_key_t is immutable after init.
  private let key: pthread_key_t
  private let isReady: Bool

  init() {
    var createdKey = pthread_key_t()
    let status = pthread_key_create(&createdKey, nil)
    self.key = createdKey
    self.isReady = status == 0
  }

  @inline(__always)
  func get() -> UInt {
    guard isReady, let pointer = pthread_getspecific(key) else { return 0 }
    return UInt(bitPattern: pointer)
  }

  @inline(__always)
  func set(_ value: UInt) {
    guard isReady else { return }
    pthread_setspecific(key, UnsafeRawPointer(bitPattern: value))
  }
}

#if canImport(Darwin)
  private func releaseThreadLocalObject(_ pointer: UnsafeMutableRawPointer) {
    Unmanaged<AnyObject>.fromOpaque(pointer).release()
  }
#else
  private func releaseThreadLocalObject(_ pointer: UnsafeMutableRawPointer?) {
    guard let pointer else { return }
    Unmanaged<AnyObject>.fromOpaque(pointer).release()
  }
#endif

final class ThreadLocalObject<Box: AnyObject>: @unchecked Sendable {
  // Each thread owns an independent Box instance released on thread exit; key and make are immutable.
  private let key: pthread_key_t
  private let isReady: Bool
  private let make: () -> Box
  private let fallbackLock = NSLock()
  private var fallback: Box?

  init(_ make: @escaping () -> Box) {
    self.make = make
    var createdKey = pthread_key_t()
    let status = pthread_key_create(&createdKey, releaseThreadLocalObject)
    self.key = createdKey
    self.isReady = status == 0
  }

  func get() -> Box {
    guard isReady else {
      fallbackLock.lock()
      defer { fallbackLock.unlock() }
      if let fallback { return fallback }
      let box = make()
      fallback = box
      return box
    }
    if let pointer = pthread_getspecific(key) {
      return Unmanaged<Box>.fromOpaque(pointer).takeUnretainedValue()
    }
    let box = make()
    pthread_setspecific(key, Unmanaged.passRetained(box).toOpaque())
    return box
  }
}

private let engineStackLimitKey = ThreadLocalUInt()

/// JavaScript throws a RangeError when the stack runs out; Swift would crash, so the evaluator asks before it goes deeper.
/// The address below which the running thread has too little stack left. 0 means no limit is known.
var engineStackLimit: UInt {
  get { engineStackLimitKey.get() }
  set { engineStackLimitKey.set(newValue) }
}

func configureEngineStackLimit(stackSize: Int, guardMargin: UInt) {
  guard stackSize > 0, UInt(stackSize) > guardMargin else {
    engineStackLimit = 0
    return
  }
  var top: UInt8 = 0
  let topAddress = withUnsafeMutablePointer(to: &top) { UInt(bitPattern: $0) }
  let usable = UInt(stackSize) - guardMargin
  engineStackLimit = topAddress > usable ? topAddress - usable : 0
}

func resetEngineStackLimit() {
  engineStackLimit = 0
}

@inline(__always)
func checkEngineStack() throws {
  var marker: UInt8 = 0
  let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
  if address < engineStackLimit { throw EngineStackOverflow() }
}
