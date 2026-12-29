/// tla-ts src/cli/shared-groups.ts
import Foundation

private let groupArgumentPrefix = "--tla-ts-shared-group="
private let recordReleaseKind: UInt8 = 3
private let recordClearKind: UInt8 = 4
private let recordKeepKind: UInt8 = 5
private let recordMarkKind: UInt8 = 6
private let recordOutOfHeapKind: UInt8 = 7
private let recordCheckedKind: UInt8 = 8

struct SharedGroup: Codable {
  let first: Int
  let count: Int
}

struct ChildGroup: Codable {
  let first: Int
  let count: Int
  let heldExports: [Int]
}

private struct GroupHeldWrite {
  let fd: Int32
  let bytes: [UInt8]
}

private final class GroupHeldOutput {
  var writes: [GroupHeldWrite] = []
  var isHeld = true
  var checkedExports: [Int] = []
}

private final class GroupRecordReader {
  private var buffer: [UInt8] = []
  private let onRecord: (_ kind: UInt8, _ value: Int, _ bytes: [UInt8]) -> Void

  init(_ onRecord: @escaping (_ kind: UInt8, _ value: Int, _ bytes: [UInt8]) -> Void) {
    self.onRecord = onRecord
  }

  func push(_ chunk: [UInt8]) {
    buffer.append(contentsOf: chunk)
    var offset = 0
    while buffer.count - offset >= 9 {
      let kind = buffer[offset]
      let value =
        Int(buffer[offset + 1])
        | (Int(buffer[offset + 2]) << 8)
        | (Int(buffer[offset + 3]) << 16)
        | (Int(buffer[offset + 4]) << 24)
      let length =
        Int(buffer[offset + 5])
        | (Int(buffer[offset + 6]) << 8)
        | (Int(buffer[offset + 7]) << 16)
        | (Int(buffer[offset + 8]) << 24)
      guard length >= 0, buffer.count - offset >= 9 + length else { break }
      let start = offset + 9
      let payload = Array(buffer[start..<(start + length)])
      offset = start + length
      onRecord(kind, value, payload)
    }
    if offset > 0 {
      buffer.removeFirst(offset)
    }
  }
}

private func writeBytes(_ fd: Int32, _ bytes: [UInt8]) {
  guard !bytes.isEmpty else { return }
  let handle = fd == 1 ? FileHandle.standardOutput : FileHandle.standardError
  do {
    try handle.write(contentsOf: Data(bytes))
  } catch {
  }
}

private func flushGroupHeldOutput(_ held: GroupHeldOutput) {
  for entry in held.writes {
    writeBytes(entry.fd, entry.bytes)
  }
  held.writes.removeAll()
}

private func releaseGroupOutOfHeap(_ held: GroupHeldOutput, _ heldExports: [Int]) -> [Int]? {
  guard !held.checkedExports.isEmpty else { return nil }
  let next = Array(Set(heldExports + held.checkedExports)).sorted()
  return next.count == heldExports.count ? nil : next
}

func getSharedGroup() -> SharedGroup? {
  nil
}

func getChildGroup() -> ChildGroup? {
  let args = CommandLine.arguments
  guard args.count > 2 else { return nil }
  let argument = args[2]
  guard argument.hasPrefix(groupArgumentPrefix) else { return nil }
  let payload = String(argument.dropFirst(groupArgumentPrefix.count))
  guard let data = payload.data(using: .utf8) else { return nil }
  return try? JSONDecoder().decode(ChildGroup.self, from: data)
}

private func checkGroup(
  _ argv: [String],
  _ group: SharedGroup,
  _ exitCodes: inout [Int],
  _ heldExports: [Int] = []
) throws -> Int {
  var checked = 0
  var isOutOfHeap = false
  var held = GroupHeldOutput()
  let encoder = JSONEncoder()
  let encodedGroup = try encoder.encode(
    ChildGroup(first: group.first, count: group.count, heldExports: heldExports)
  )
  let groupJson = String(decoding: encodedGroup, as: UTF8.self)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
  process.arguments = ["\(groupArgumentPrefix)\(groupJson)"] + argv
  let stderrPipe = Pipe()
  let recordPipe = Pipe()
  process.standardInput = FileHandle.standardInput
  process.standardOutput = FileHandle.standardOutput
  process.standardError = stderrPipe
  var stderrBytes: [UInt8] = []
  var groupExitCodes: [Int] = []
  let reader = GroupRecordReader { kind, value, bytes in
    if kind == recordReleaseKind && group.count == 1 { held.isHeld = false }
    if kind == recordClearKind { held.writes.removeAll() }
    if kind == recordKeepKind { held.isHeld = true }
    if kind == recordMarkKind { held.checkedExports.append(value) }
    if kind == recordOutOfHeapKind { isOutOfHeap = true }
    if kind == recordCheckedKind {
      flushGroupHeldOutput(held)
      held = GroupHeldOutput()
      groupExitCodes.append(value)
      checked += 1
    }
    if kind <= 2 {
      if held.isHeld {
        held.writes.append(GroupHeldWrite(fd: Int32(kind), bytes: bytes))
      } else {
        writeBytes(Int32(kind), bytes)
      }
    }
  }
  let drainLock = NSLock()
  stderrPipe.fileHandleForReading.readabilityHandler = { handle in
    let data = handle.availableData
    guard !data.isEmpty else { return }
    drainLock.lock()
    stderrBytes.append(contentsOf: data)
    drainLock.unlock()
  }
  recordPipe.fileHandleForReading.readabilityHandler = { handle in
    let data = handle.availableData
    guard !data.isEmpty else { return }
    drainLock.lock()
    reader.push(Array(data))
    drainLock.unlock()
  }
  process.environment = ProcessInfo.processInfo.environment
  try process.run()
  try? recordPipe.fileHandleForWriting.close()
  process.waitUntilExit()
  stderrPipe.fileHandleForReading.readabilityHandler = nil
  recordPipe.fileHandleForReading.readabilityHandler = nil
  let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
  let remainingRecords = recordPipe.fileHandleForReading.readDataToEndOfFile()
  drainLock.lock()
  stderrBytes.append(contentsOf: remainingErr)
  if !remainingRecords.isEmpty { reader.push(Array(remainingRecords)) }
  drainLock.unlock()
  exitCodes.append(contentsOf: groupExitCodes)
  let stderrText = String(decoding: stderrBytes, as: UTF8.self)
  if isOutOfHeap
    || (process.terminationReason == .uncaughtSignal
      && stderrText.contains("heap out of memory"))
  {
    if group.count == 1, let retried = releaseGroupOutOfHeap(held, heldExports) {
      return try checkGroup(argv, group, &exitCodes, retried)
    }
    return checked
  }
  flushGroupHeldOutput(held)
  writeBytes(2, stderrBytes)
  if checked < group.count {
    exitCodes.append(
      process.terminationReason == .exit ? Int(process.terminationStatus) : ExitStatus.abort
    )
  }
  return group.count
}

func checkSharedGroups(_ argv: [String], _ paths: [String]) throws -> Int {
  var exitCodes: [Int] = []
  var first = 0
  var count = paths.count
  while first < paths.count {
    let size = min(count, paths.count - first)
    let checked = try checkGroup(argv, SharedGroup(first: first, count: size), &exitCodes)
    if checked == 0 && size == 1 {
      let stop = TlaError("Heap limit reached while checking \(paths[first])")
      logStderr("TlaHeapLimitError: \(try stop.message)")
      exitCodes.append(getErrorExitCode(stop))
      first += 1
      count = paths.count
      continue
    }
    if checked < size {
      let target = URL(fileURLWithPath: paths[first + checked]).lastPathComponent
      logStdout(
        "tla-swift checks \(target) alone [heap-split]: its group ran out of heap"
      )
      first += checked
      count = 1
      continue
    }
    first += size
    count = paths.count
  }
  return exitCodes.first { $0 != ExitStatus.success } ?? ExitStatus.success
}
