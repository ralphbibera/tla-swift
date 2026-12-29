/// tla-ts src/tlc/jar.ts
import Foundation

private let endOfDirectorySignature: UInt32 = 0x0605_4b50
private let endOfDirectorySize = 22
private let maxZipCommentSize = 0xffff
private let directoryEntrySize = 46
private let localHeaderSize = 30
private let deflated = 8

private func readUInt16LE(_ bytes: [UInt8], _ offset: Int) -> Int {
  guard offset >= 0, offset + 1 < bytes.count else { return 0 }
  return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
}

private func readUInt32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
  guard offset >= 0, offset + 3 < bytes.count else { return 0 }
  return UInt32(bytes[offset])
    | (UInt32(bytes[offset + 1]) << 8)
    | (UInt32(bytes[offset + 2]) << 16)
    | (UInt32(bytes[offset + 3]) << 24)
}

private func readJarBytes(_ handle: FileHandle, _ start: Int, _ length: Int) throws -> [UInt8] {
  guard length > 0 else { return [] }
  try handle.seek(toOffset: UInt64(max(0, start)))
  let data = try handle.read(upToCount: length) ?? Data()
  var bytes = [UInt8](repeating: 0, count: length)
  let count = min(length, data.count)
  if count > 0 {
    data.copyBytes(to: &bytes, count: count)
  }
  return bytes
}

private func readDirectory(_ handle: FileHandle) throws -> [UInt8] {
  let size = Int(try handle.seekToEnd())
  let tailStart = max(0, size - endOfDirectorySize - maxZipCommentSize)
  let tail = try readJarBytes(handle, tailStart, size - tailStart)
  var end = tail.count - endOfDirectorySize
  while end >= 0 && readUInt32LE(tail, end) != endOfDirectorySignature {
    end -= 1
  }
  guard end >= 0 else {
    throw TlaError("End of central directory signature not found")
  }
  return try readJarBytes(
    handle,
    Int(readUInt32LE(tail, end + 16)),
    Int(readUInt32LE(tail, end + 12)))
}

private func getNameLength(_ directory: [UInt8], _ entry: Int) -> Int {
  readUInt16LE(directory, entry + 28)
}

private func toLatin1Units(_ bytes: [UInt8]) -> [UInt16] {
  bytes.map { UInt16($0) }
}

private func matchesPrefix(_ units: [UInt16], _ prefix: [UInt16], _ start: Int) -> Bool {
  guard start >= 0, start + prefix.count <= units.count else { return false }
  for index in 0..<prefix.count {
    if units[start + index] != prefix[index] { return false }
  }
  return true
}

private func findEntries(_ directory: [UInt8], _ text: [UInt16], _ prefix: [UInt16]) -> [Int] {
  var entries: [Int] = []
  var entry = 0
  while entry < directory.count {
    let nameStart = entry + directoryEntrySize
    let nameLength = getNameLength(directory, entry)
    if nameLength >= prefix.count && matchesPrefix(text, prefix, nameStart) {
      entries.append(entry)
    }
    entry =
      nameStart + nameLength + readUInt16LE(directory, entry + 30)
      + readUInt16LE(directory, entry + 32)
  }
  return entries
}

private func readEntry(_ handle: FileHandle, _ directory: [UInt8], _ entry: Int) throws -> [UInt8] {
  let localHeader = Int(readUInt32LE(directory, entry + 42))
  let header = try readJarBytes(handle, localHeader, localHeaderSize)
  let data = try readJarBytes(
    handle,
    localHeader + localHeaderSize + readUInt16LE(header, 26) + readUInt16LE(header, 28),
    Int(readUInt32LE(directory, entry + 20)))
  if readUInt16LE(directory, entry + 10) == deflated {
    return try nodeZlib.inflateRaw(data).output
  }
  return data
}

func getJarEntryNames(_ jar: String, _ prefix: String) throws -> [String] {
  let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: jar))
  let directory: [UInt8]
  do {
    directory = try readDirectory(handle)
  } catch {
    do { try handle.close() } catch {}
    throw error
  }
  try handle.close()
  let text = toLatin1Units(directory)
  let prefixUnits = Array(prefix.utf16)
  return findEntries(directory, text, prefixUnits).map { entry in
    let start = entry + directoryEntrySize
    let end = min(text.count, start + getNameLength(directory, entry))
    return String(decoding: text[start..<max(start, end)], as: UTF16.self)
  }
}

func readJarEntry(_ jar: String, _ name: String) throws -> [UInt8]? {
  let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: jar))
  let data: [UInt8]?
  do {
    let directory = try readDirectory(handle)
    let text = toLatin1Units(directory)
    let nameUnits = Array(name.utf16)
    let entry = findEntries(directory, text, nameUnits).last { offset in
      getNameLength(directory, offset) == nameUnits.count
    }
    data = try entry.map { try readEntry(handle, directory, $0) }
  } catch {
    do { try handle.close() } catch {}
    throw error
  }
  try handle.close()
  return data
}
