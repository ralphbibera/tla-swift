import Foundation

/// The decoded text of a TLC value file, as the reference runner renders it.
func decodeValueFile(_ bytes: Data) -> String {
  guard let data = gunzip(bytes) else { return "undecodable: invalid gzip data" }
  return decodeValues(data)
}

private func gunzip(_ bytes: Data) -> Data? {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["gzip", "-dc"]
  let input = Pipe()
  let output = Pipe()
  process.standardInput = input
  process.standardOutput = output
  process.standardError = Pipe()
  do { try process.run() } catch { return nil }
  input.fileHandleForWriting.write(bytes)
  try? input.fileHandleForWriting.close()
  let data = output.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else { return nil }
  return data
}

private func decodeValues(_ data: Data) -> String {
  let bytes = [UInt8](data)
  var position = 0
  var handles: [String?] = []
  var strings: [String] = []
  var seenStrings: Set<String> = []
  var values: [String] = []
  struct Frame {
    var kind: String
    var index: Int
    var count: Int
    var parts: [String]
    var low: Int32
  }
  var frames: [Frame] = []
  func readByte() -> Int {
    defer { position += 1 }
    return Int(Int8(bitPattern: bytes[position]))
  }
  func readShort() -> Int16 {
    let value = Int16(bitPattern: UInt16(bytes[position]) << 8 | UInt16(bytes[position + 1]))
    position += 2
    return value
  }
  func readInt() -> Int32 {
    let value =
      UInt32(bytes[position]) << 24 | UInt32(bytes[position + 1]) << 16
      | UInt32(bytes[position + 2]) << 8 | UInt32(bytes[position + 3])
    position += 4
    return Int32(bitPattern: value)
  }
  func readNat() -> Int {
    let first = Int(readShort())
    if first >= 0 { return first }
    let second = UInt16(bitPattern: readShort())
    return -(first << 16 | Int(second))
  }
  func readString() -> String {
    _ = readInt()
    let loc: Int32 = readInt()
    let length: Int = Int(readInt())
    guard length >= 0, position + length <= data.count else { return "" }
    var text = ""
    for offset in 0..<length { text += String(UnicodeScalar(bytes[position + offset])) }
    position += length
    let entry = "\"\(text)\" loc \(loc)"
    if seenStrings.insert(entry).inserted { strings.append(entry) }
    return text
  }
  func readHandle() -> String? {
    let index = readNat()
    return index < handles.count ? handles[index] : nil
  }
  func formatFrame(_ frame: Frame) -> String {
    if frame.kind == "interval" {
      return "("
        + frame.parts.enumerated().map { (offset: Int, part: String) -> String in
          "\(frame.low + Int32(offset)) :> \(part)"
        }.joined(separator: " @@ ") + ")"
    }
    if frame.kind == "set" { return "{" + frame.parts.joined(separator: ", ") + "}" }
    if frame.kind == "tuple" { return "<<" + frame.parts.joined(separator: ", ") + ">>" }
    if frame.kind == "record" {
      return "[" + pairs(frame.parts, " |-> ").joined(separator: ", ") + "]"
    }
    return "(" + pairs(frame.parts, " :> ").joined(separator: " @@ ") + ")"
  }
  func pairs(_ parts: [String], _ separator: String) -> [String] {
    var result: [String] = []
    var index = 0
    while index + 1 < parts.count {
      result.append(parts[index] + separator + parts[index + 1])
      index += 2
    }
    return result
  }
  func readValue() -> String?? {
    let kind = readByte()
    if kind == 0 { return .some(readByte() == 0 ? "FALSE" : "TRUE") }
    if kind == 1 { return .some(String(readInt())) }
    if kind == 21 { return .some("<model value \(readShort())>") }
    if kind == 23 {
      let low = readInt()
      let high = readInt()
      return .some("\(low)..\(high)")
    }
    if kind == 26 { return .some(readHandle() ?? "") }
    if kind == 3 {
      let text = readString()
      let quoted =
        "\""
        + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
          of: "\"", with: "\\\"") + "\""
      handles.append(quoted)
      return .some(quoted)
    }
    let index = handles.count
    handles.append(nil)
    if kind == 4 {
      frames.append(
        Frame(kind: "record", index: index, count: 2 * abs(Int(readInt())), parts: [], low: 0))
      return nil
    }
    if kind == 5 {
      frames.append(Frame(kind: "set", index: index, count: abs(Int(readInt())), parts: [], low: 0))
      return nil
    }
    if kind == 7 {
      frames.append(Frame(kind: "tuple", index: index, count: readNat(), parts: [], low: 0))
      return nil
    }
    if kind == 9 {
      let count = readNat()
      if readByte() != 0 {
        frames.append(Frame(kind: "function", index: index, count: 2 * count, parts: [], low: 0))
        return nil
      }
      let low = readInt()
      _ = readInt()
      frames.append(Frame(kind: "interval", index: index, count: count, parts: [], low: low))
      return nil
    }
    return .some("")
  }
  func readTopValue() -> String {
    if let first = readValue() { return first ?? "" }
    while true {
      guard let frame = frames.last else { return "" }
      if frame.parts.count < frame.count {
        if frame.kind == "record" && frame.parts.count % 2 == 0 {
          let byte = readByte()
          var part: String?
          if byte == 26 {
            part = readHandle()
          } else {
            part = readString()
            handles.append(part)
          }
          if let part { frames[frames.count - 1].parts.append(part) }
        } else {
          let value = readValue()
          if let part = value ?? nil {
            frames[frames.count - 1].parts.append(part)
          }
        }
        continue
      }
      let completed = frames.removeLast()
      let text = formatFrame(completed)
      handles[completed.index] = text
      if frames.isEmpty { return text }
      frames[frames.count - 1].parts.append(text)
    }
  }
  while position < data.count { values.append(readTopValue()) }
  return (["values: \(values.count)"] + values + ["strings:"] + strings).joined(separator: "\n")
}
