import Foundation

/// JavaScript throws a RangeError when the stack runs out; Swift would crash, so the evaluator asks before it goes deeper.
/// The address below which the running thread has too little stack left. 0 means no limit is known.
nonisolated(unsafe) var engineStackLimit: UInt = 0

@inline(__always)
func checkEngineStack() throws {
  var marker: UInt8 = 0
  let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
  if address < engineStackLimit { throw EngineStackOverflow() }
}
