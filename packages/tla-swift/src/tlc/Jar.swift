import Foundation

public enum Jar {
  private static let endSignature: UInt32 = 0x0605_4b50
  private static let endSize = 22
  private static let maxComment = 0xffff
  private static let directoryEntrySize = 46
  private static let localHeaderSize = 30
  private static let deflated = 8

  private static func u16(_ bytes: [UInt8], _ offset: Int) -> Int {
    Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
  }

  private static func u32(_ bytes: [UInt8], _ offset: Int) -> Int {
    Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8) | (Int(bytes[offset + 2]) << 16)
      | (Int(bytes[offset + 3]) << 24)
  }

  private static func directory(_ bytes: [UInt8]) -> [UInt8] {
    let tailStart = max(0, bytes.count - endSize - maxComment)
    var end = bytes.count - endSize
    while end >= tailStart, u32(bytes, end) != endSignature { end -= 1 }
    let offset = u32(bytes, end + 16)
    let size = u32(bytes, end + 12)
    return Array(bytes[offset..<(offset + size)])
  }

  private static func nameLength(_ directory: [UInt8], _ entry: Int) -> Int {
    u16(directory, entry + 28)
  }

  private static func entries(_ directory: [UInt8], _ prefix: String) -> [Int] {
    var result: [Int] = []
    var entry = 0
    while entry < directory.count {
      let start = entry + directoryEntrySize
      let length = nameLength(directory, entry)
      let name = String(decoding: directory[start..<(start + length)], as: UTF8.self)
      if length >= prefix.utf8.count, name.hasPrefix(prefix) { result.append(entry) }
      entry = start + length + u16(directory, entry + 30) + u16(directory, entry + 32)
    }
    return result
  }

  public static func getJarEntryNames(_ jar: String, prefix: String) throws -> [String] {
    let data = try Data(contentsOf: URL(fileURLWithPath: jar))
    let directory = self.directory(Array(data))
    return entries(directory, prefix).map { entry in
      let start = entry + directoryEntrySize
      return String(
        decoding: directory[start..<(start + nameLength(directory, entry))], as: UTF8.self)
    }
  }

  public static func readJarEntry(_ jar: String, name: String) throws -> [UInt8]? {
    let data = try Data(contentsOf: URL(fileURLWithPath: jar))
    let bytes = Array(data)
    let directory = self.directory(bytes)
    guard
      let entry = entries(directory, name).last(where: {
        nameLength(directory, $0) == name.utf8.count
      })
    else { return nil }
    let localHeader = u32(directory, entry + 42)
    let local = localHeader
    let nameSlot = u16(bytes, local + 26)
    let extra = u16(bytes, local + 28)
    let start = local + localHeaderSize + nameSlot + extra
    let length = u32(directory, entry + 20)
    let payload = Array(bytes[start..<(start + length)])
    if u16(directory, entry + 10) == deflated { return try Gzip.inflateRaw(payload) }
    return payload
  }
}
