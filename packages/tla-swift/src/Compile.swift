/// tla-ts src/compile.ts
func quoteJsonString(_ text: String) -> String {
  var result = "\""
  for unit in text.utf16 {
    switch unit {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x08: result += "\\b"
    case 0x09: result += "\\t"
    case 0x0a: result += "\\n"
    case 0x0c: result += "\\f"
    case 0x0d: result += "\\r"
    case 0..<0x20:
      let hex = String(unit, radix: 16)
      result += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    default:
      result += String(decoding: [unit], as: UTF16.self)
    }
  }
  return result + "\""
}
