/// tla-ts src/cli/held-output.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

private let stateIndex = 0
private let checkedExportIndex = 1
private let lengthIndex = 2
private let keptIndex = 3
private let filesIndex = 4

private let holdingState: Int32 = 1
private let releasedState: Int32 = 2
private let takenState: Int32 = 3

private let recordHeaderSize = 5
private let maxHeldBytes = 1 << 28

private let pipeDescriptor: Int32 = 3

private let heldOutputKey = "tla.heldOutput"
private let heldExportsKey = "tla.heldExports"

enum PipedRecord {
  static let release = 3
  static let clear = 4
  static let mark = 5
  static let checked = 6
  static let outOfHeap = 7
  static let keep = 8
}

final class SharedHeldOutput: @unchecked Sendable {
  // All control words and buffered bytes are synchronized by lock.
  fileprivate let lock = NSLock()
  fileprivate var control: [Int32]
  fileprivate var bytes: [UInt8] = []

  fileprivate init() {
    control = [holdingState, -1, 0, 0, 1]
  }
}

final class PipedHeldOutput: @unchecked Sendable {
  // All state fields are synchronized by lock.
  fileprivate let lock = NSLock()
  fileprivate var isHoldingFlag = true
  fileprivate var length = 0
  fileprivate var kept = 0

  fileprivate init() {}
}

enum HeldOutput {
  case shared(SharedHeldOutput)
  case piped(PipedHeldOutput)
}

func createHeldOutput() -> SharedHeldOutput { SharedHeldOutput() }

func createPipedOutput() -> PipedHeldOutput { PipedHeldOutput() }

func setThreadHeldOutput(_ held: HeldOutput?) {
  if let held {
    Thread.current.threadDictionary[heldOutputKey] = held
  } else {
    Thread.current.threadDictionary.removeObject(forKey: heldOutputKey)
  }
}

func setThreadHeldExports(_ indexes: [Int]) {
  Thread.current.threadDictionary[heldExportsKey] = indexes
}

func getHeldOutput() -> HeldOutput? {
  Thread.current.threadDictionary[heldOutputKey] as? HeldOutput
}

func getHeldExports() -> OrderedMap<Int, String> {
  let result = OrderedMap<Int, String>()
  guard let indexes = Thread.current.threadDictionary[heldExportsKey] as? [Int] else {
    return result
  }
  let heapMb = getHeapLimitMb() ?? 0
  let reason =
    heapMb > 0
    ? "its check ran out of the default heap of \(heapMb) MB"
    : "its check ran out of heap"
  for index in indexes {
    result.set(index, reason)
  }
  return result
}

func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) throws {
  if bytes.isEmpty { return }
  var written = 0
  try bytes.withUnsafeBytes { raw in
    guard let base = raw.baseAddress else { return }
    while written < bytes.count {
      let remaining = bytes.count - written
      let count = write(descriptor, base.advanced(by: written), remaining)
      if count > 0 {
        written += count
        continue
      }
      if count == 0 {
        throw TlaFileError("fd:\(descriptor)", "EIO", "short write to descriptor \(descriptor)")
      }
      let code = errno
      if code == EAGAIN || code == EINTR { continue }
      throw TlaFileError("fd:\(descriptor)", "ERR_\(code)", String(cString: strerror(code)))
    }
  }
}

private func writeUInt32LE(_ buffer: inout [UInt8], _ offset: Int, _ value: UInt32) {
  buffer[offset] = UInt8(truncatingIfNeeded: value)
  buffer[offset + 1] = UInt8(truncatingIfNeeded: value >> 8)
  buffer[offset + 2] = UInt8(truncatingIfNeeded: value >> 16)
  buffer[offset + 3] = UInt8(truncatingIfNeeded: value >> 24)
}

private func readUInt32LE(_ buffer: [UInt8], _ offset: Int) -> UInt32 {
  UInt32(buffer[offset])
    | (UInt32(buffer[offset + 1]) << 8)
    | (UInt32(buffer[offset + 2]) << 16)
    | (UInt32(buffer[offset + 3]) << 24)
}

private func writeRecord(_ kind: Int, _ value: Int, _ bytes: [UInt8] = []) throws {
  var record = [UInt8](repeating: 0, count: recordHeaderSize + bytes.count)
  record[0] = UInt8(truncatingIfNeeded: kind)
  writeUInt32LE(&record, 1, UInt32(truncatingIfNeeded: value))
  if !bytes.isEmpty {
    record.replaceSubrange(recordHeaderSize..<record.count, with: bytes)
  }
  try writeAll(pipeDescriptor, record)
}

func reportFileChecked(_ exitCode: Int) throws {
  try writeRecord(PipedRecord.checked, exitCode)
}

func reportOutOfHeap() throws {
  try writeRecord(PipedRecord.outOfHeap, 0)
}

func createRecordReader(
  _ onRecord: @escaping (Int, Int, [UInt8]) throws -> Void
) throws -> ([UInt8]) throws -> Void {
  var pending: [UInt8] = []
  return { chunk in
    var joined = pending
    joined.append(contentsOf: chunk)
    var offset = 0
    while joined.count - offset >= recordHeaderSize {
      let kind = Int(joined[offset])
      let value = Int(readUInt32LE(joined, offset + 1))
      let payloadLength = kind <= 2 ? value : 0
      let remaining = joined.count - offset - recordHeaderSize
      if payloadLength > remaining { break }
      let payloadStart = offset + recordHeaderSize
      let payloadEnd = payloadStart + payloadLength
      let payload = Array(joined[payloadStart..<payloadEnd])
      try onRecord(kind, value, payload)
      offset = payloadEnd
    }
    pending = offset < joined.count ? Array(joined[offset...]) : []
  }
}

private func takeHeldOutput(_ held: SharedHeldOutput, _ next: Int32) -> (taken: Bool, data: [UInt8])
{
  held.lock.lock()
  defer { held.lock.unlock() }
  guard held.control[stateIndex] == holdingState else {
    return (false, [])
  }
  held.control[stateIndex] = next
  let length = Int(held.control[lengthIndex])
  let safeLength = min(max(length, 0), held.bytes.count)
  let data = safeLength > 0 ? Array(held.bytes[0..<safeLength]) : []
  return (true, data)
}

private func writeHeldBytes(_ buffer: [UInt8]) throws {
  var offset = 0
  while buffer.count - offset >= recordHeaderSize {
    let descriptor = Int32(buffer[offset])
    let payloadLength = Int(readUInt32LE(buffer, offset + 1))
    let remaining = buffer.count - offset - recordHeaderSize
    if payloadLength > remaining { break }
    let start = offset + recordHeaderSize
    let end = start + payloadLength
    try writeAll(descriptor, Array(buffer[start..<end]))
    offset = end
  }
}

func releaseHeldOutput(_ held: HeldOutput) throws {
  switch held {
  case .shared(let shared):
    let result = takeHeldOutput(shared, releasedState)
    if result.taken { try writeHeldBytes(result.data) }
  case .piped(let piped):
    piped.lock.lock()
    let shouldRelease = piped.isHoldingFlag
    if shouldRelease { piped.isHoldingFlag = false }
    piped.lock.unlock()
    if shouldRelease { try writeRecord(PipedRecord.release, 0) }
  }
}

func streamWorkerOutput() throws {
  if let held = getHeldOutput() { try releaseHeldOutput(held) }
}

func flushHeldOutput(_ held: SharedHeldOutput) throws {
  let result = takeHeldOutput(held, takenState)
  if result.taken { try writeHeldBytes(result.data) }
}

private func dropHeldOutput(_ held: SharedHeldOutput) {
  held.lock.lock()
  if held.control[stateIndex] == holdingState {
    held.control[stateIndex] = takenState
  }
  held.lock.unlock()
}

func isHolding(_ held: HeldOutput) -> Bool {
  switch held {
  case .piped(let piped):
    piped.lock.lock()
    let value = piped.isHoldingFlag
    piped.lock.unlock()
    return value
  case .shared(let shared):
    shared.lock.lock()
    let value = shared.control[stateIndex] == holdingState
    shared.lock.unlock()
    return value
  }
}

func holdWrite(_ held: HeldOutput, _ descriptor: Int32, _ bytes: [UInt8]) throws -> Bool {
  switch held {
  case .piped(let piped):
    var shouldRelease = false
    piped.lock.lock()
    if piped.isHoldingFlag {
      piped.length += recordHeaderSize + bytes.count
      if piped.length > maxHeldBytes {
        piped.isHoldingFlag = false
        shouldRelease = true
      }
    }
    piped.lock.unlock()
    if shouldRelease { try writeRecord(PipedRecord.release, 0) }
    try writeRecord(Int(descriptor), bytes.count, bytes)
    return true
  case .shared(let shared):
    var overflowData: [UInt8]?
    shared.lock.lock()
    guard shared.control[stateIndex] == holdingState else {
      shared.lock.unlock()
      return false
    }
    let length = Int(shared.control[lengthIndex])
    let addition = recordHeaderSize + bytes.count
    if addition > maxHeldBytes - length {
      shared.control[stateIndex] = releasedState
      let safeLength = min(max(length, 0), shared.bytes.count)
      overflowData = safeLength > 0 ? Array(shared.bytes[0..<safeLength]) : []
      shared.lock.unlock()
      if let overflowData { try writeHeldBytes(overflowData) }
      return false
    }
    let end = length + addition
    if end > shared.bytes.count {
      let doubled = shared.bytes.count == 0 ? end : shared.bytes.count * 2
      let target = min(maxHeldBytes, max(end, doubled))
      shared.bytes.reserveCapacity(target)
      shared.bytes.append(contentsOf: repeatElement(0, count: end - shared.bytes.count))
    }
    shared.bytes[length] = UInt8(truncatingIfNeeded: descriptor)
    writeUInt32LE(&shared.bytes, length + 1, UInt32(truncatingIfNeeded: bytes.count))
    if !bytes.isEmpty {
      shared.bytes.replaceSubrange((length + recordHeaderSize)..<end, with: bytes)
    }
    shared.control[lengthIndex] = Int32(end)
    shared.lock.unlock()
    return true
  }
}

func clearHeldOutput(_ held: HeldOutput) throws -> Bool {
  switch held {
  case .piped(let piped):
    piped.lock.lock()
    guard piped.isHoldingFlag else {
      piped.lock.unlock()
      return false
    }
    piped.length = piped.kept
    piped.lock.unlock()
    try writeRecord(PipedRecord.clear, 0)
    return true
  case .shared(let shared):
    shared.lock.lock()
    guard shared.control[stateIndex] == holdingState else {
      shared.lock.unlock()
      return false
    }
    shared.control[lengthIndex] = shared.control[keptIndex]
    shared.lock.unlock()
    return true
  }
}

func keepHeldOutput(_ held: HeldOutput) throws {
  switch held {
  case .piped(let piped):
    piped.lock.lock()
    piped.kept = piped.length
    piped.lock.unlock()
    try writeRecord(PipedRecord.keep, 0)
  case .shared(let shared):
    shared.lock.lock()
    shared.control[keptIndex] = shared.control[lengthIndex]
    shared.lock.unlock()
  }
}

func setHeldFiles(_ held: HeldOutput, _ count: Int) {
  if case .shared(let shared) = held {
    shared.lock.lock()
    shared.control[filesIndex] = Int32(clamping: count)
    shared.lock.unlock()
  }
}

func holdNextFile(_ held: HeldOutput) throws {
  switch held {
  case .piped(let piped):
    piped.lock.lock()
    piped.isHoldingFlag = true
    piped.length = 0
    piped.kept = 0
    piped.lock.unlock()
  case .shared(let shared):
    try releaseHeldOutput(.shared(shared))
    shared.lock.lock()
    shared.control[lengthIndex] = 0
    shared.control[keptIndex] = 0
    if shared.control[stateIndex] == releasedState {
      shared.control[stateIndex] = holdingState
    }
    shared.lock.unlock()
  }
}

func markCheckedExport(_ held: HeldOutput, _ index: Int) throws {
  switch held {
  case .piped(let piped):
    piped.lock.lock()
    let holding = piped.isHoldingFlag
    piped.lock.unlock()
    if holding { try writeRecord(PipedRecord.mark, index) }
  case .shared(let shared):
    shared.lock.lock()
    shared.control[checkedExportIndex] = Int32(clamping: index)
    shared.lock.unlock()
  }
}

private func getCheckedExport(_ held: SharedHeldOutput) -> Int {
  held.lock.lock()
  let result: Int
  if held.control[stateIndex] == holdingState && held.control[filesIndex] == 1 {
    result = Int(held.control[checkedExportIndex])
  } else {
    result = -1
  }
  held.lock.unlock()
  return result
}

func releaseOutOfHeap(_ held: SharedHeldOutput, _ heldExports: [Int]) throws -> [Int]? {
  let checked = getCheckedExport(held)
  if checked < 0 {
    try flushHeldOutput(held)
    return nil
  }
  dropHeldOutput(held)
  return heldExports + [checked]
}
