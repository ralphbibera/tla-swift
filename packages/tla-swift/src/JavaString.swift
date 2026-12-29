/// tla-ts src/java-string.ts
import Foundation

private let replacementCharacter: UInt16 = 0xfffd

private func isDecimalDigit(_ unit: UInt16) -> Bool {
  Unicode.Scalar(unit)?.properties.generalCategory == .decimalNumber
}

private func getDigitValue(_ code: UInt16) -> Int {
  var zero = code
  while isDecimalDigit(zero - 1) { zero -= 1 }
  return Int(code - zero) % 10
}

func parseJavaInt(_ text: [UInt16]) -> Int? {
  let isNegative = text.first == 0x2d
  let start = isNegative || text.first == 0x2b ? 1 : 0
  if text.count == start { return nil }
  let limit = isNegative ? 2_147_483_648 : 2_147_483_647
  var result = 0
  for index in start..<text.count {
    if !isDecimalDigit(text[index]) { return nil }
    let digit = getDigitValue(text[index])
    if result > (limit - digit) / 10 { return nil }
    result = result * 10 + digit
  }
  return isNegative && result > 0 ? -result : result
}

func parseJavaLong(_ text: [UInt16]) -> Int? {
  let isNegative = text.first == 0x2d
  let start = isNegative || text.first == 0x2b ? 1 : 0
  if text.count == start { return nil }
  var result = 0
  // TLC reads one UTF-16 unit per digit, so supplementary digits are invalid.
  for unit in text[start...] {
    if !isDecimalDigit(unit) { return nil }
    let (product, isProductTooLarge) = result.multipliedReportingOverflow(by: 10)
    let digit = isNegative ? -getDigitValue(unit) : getDigitValue(unit)
    let (sum, isSumTooLarge) = product.addingReportingOverflow(digit)
    if isProductTooLarge || isSumTooLarge { return nil }
    result = sum
  }
  return result
}

func trimJava(_ text: [UInt16]) -> [UInt16] {
  var start = 0
  var end = text.count
  while start < end && text[start] <= 0x20 { start += 1 }
  while start < end && text[end - 1] <= 0x20 { end -= 1 }
  return Array(text[start..<end])
}

nonisolated(unsafe) private let javaDecimal =
  #/[+-]?(?:NaN|Infinity|(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?[fFdD]?)/#
nonisolated(unsafe) private let javaHexadecimal =
  #/([+-]?)0[xX]([0-9a-fA-F]*)(?:\.([0-9a-fA-F]*))?[pP]([+-]?[0-9]+)[fFdD]?/#

func parseJavaDouble(_ text: [UInt16]) -> Double? {
  let trimmed = String(decoding: trimJava(text), as: UTF16.self)
  if trimmed.wholeMatch(of: javaDecimal) != nil {
    if trimmed.hasSuffix("NaN") { return .nan }
    if trimmed.hasSuffix("Infinity") { return trimmed.hasPrefix("-") ? -.infinity : .infinity }
    let hasSuffix = trimmed.last.map { "fFdD".contains($0) } ?? false
    return strtod(hasSuffix ? String(trimmed.dropLast()) : trimmed, nil)
  }
  guard let hexadecimal = trimmed.wholeMatch(of: javaHexadecimal) else { return nil }
  let fraction = hexadecimal.3.map(String.init) ?? ""
  let digits = "\(hexadecimal.2)\(fraction)"
  if digits == "" { return nil }
  let exponent = strtod(String(hexadecimal.4), nil) - Double(4 * fraction.count)
  let magnitude = strtod("0x\(digits)", nil) * pow(2, exponent)
  return hexadecimal.1 == "-" ? -magnitude : magnitude
}

private func isNotContinuation(_ b: Int) -> Bool {
  (b & 0xc0) != 0x80
}

private func isMalformed3(_ b1: Int, _ b2: Int, _ b3: Int) -> Bool {
  (b1 == 0xe0 && (b2 & 0xe0) == 0x80) || (b2 & 0xc0) != 0x80 || (b3 & 0xc0) != 0x80
}

private func isMalformed3_2(_ b1: Int, _ b2: Int) -> Bool {
  (b1 == 0xe0 && (b2 & 0xe0) == 0x80) || (b2 & 0xc0) != 0x80
}

private func isMalformed4(_ b2: Int, _ b3: Int, _ b4: Int) -> Bool {
  (b2 & 0xc0) != 0x80 || (b3 & 0xc0) != 0x80 || (b4 & 0xc0) != 0x80
}

private func isMalformed4_2(_ b1: Int, _ b2: Int) -> Bool {
  (b1 == 0xf0 && (b2 < 0x90 || b2 > 0xbf)) || (b1 == 0xf4 && (b2 & 0xf0) != 0x80)
    || (b2 & 0xc0) != 0x80
}

private func isMalformed4_3(_ b3: Int) -> Bool {
  (b3 & 0xc0) != 0x80
}

private func getMalformedLength(_ bytes: [UInt8], _ sp: Int, _ nb: Int) -> Int {
  let b1 = Int(bytes[sp])
  let b2 = Int(bytes[sp + 1])
  if nb == 3 {
    return (b1 == 0xe0 && (b2 & 0xe0) == 0x80) || isNotContinuation(b2) ? 1 : 2
  }
  if b1 > 0xf4
    || (b1 == 0xf0 && (b2 < 0x90 || b2 > 0xbf))
    || (b1 == 0xf4 && (b2 & 0xf0) != 0x80)
    || isNotContinuation(b2)
  {
    return 1
  }
  return isNotContinuation(Int(bytes[sp + 2])) ? 2 : 3
}

func decodeJavaUtf8(_ bytes: [UInt8], _ createMalformedError: ((Int) -> any Error)? = nil) throws
  -> [UInt16]
{
  var units: [UInt16] = []
  units.reserveCapacity(bytes.count)
  let sl = bytes.count
  var sp = 0
  func replace(_ length: Int, _ malformedLength: Int = 1) throws {
    if let createMalformedError = createMalformedError {
      throw createMalformedError(malformedLength)
    }
    units.append(replacementCharacter)
    sp += length
  }
  while sp < sl {
    let b1 = Int(bytes[sp])
    let remaining = sl - sp
    if b1 < 0x80 {
      units.append(UInt16(b1))
      sp += 1
    } else if b1 >> 5 == 0x6 && (b1 & 0x1e) != 0 {
      if remaining < 2 {
        try replace(remaining)
      } else if isNotContinuation(Int(bytes[sp + 1])) {
        try replace(1)
      } else {
        units.append(UInt16(((b1 & 0x1f) << 6) | (Int(bytes[sp + 1]) & 0x3f)))
        sp += 2
      }
    } else if b1 >> 4 == 0xe {
      if remaining < 3 {
        try replace(remaining > 1 && isMalformed3_2(b1, Int(bytes[sp + 1])) ? 1 : remaining)
      } else {
        let b2 = Int(bytes[sp + 1])
        let b3 = Int(bytes[sp + 2])
        let c = ((b1 & 0xf) << 12) | ((b2 & 0x3f) << 6) | (b3 & 0x3f)
        if isMalformed3(b1, b2, b3) {
          try replace(getMalformedLength(bytes, sp, 3), 3)
        } else if c >= 0xd800 && c <= 0xdfff {
          try replace(3, 3)
        } else {
          units.append(UInt16(c))
          sp += 3
        }
      }
    } else if b1 >> 3 == 0x1e {
      if remaining < 4 {
        try replace(
          b1 > 0xf4 || (remaining > 1 && isMalformed4_2(b1, Int(bytes[sp + 1])))
            ? 1
            : remaining > 2 && isMalformed4_3(Int(bytes[sp + 2]))
              ? 2
              : remaining)
      } else {
        let b2 = Int(bytes[sp + 1])
        let b3 = Int(bytes[sp + 2])
        let b4 = Int(bytes[sp + 3])
        let uc = ((b1 & 0x7) << 18) | ((b2 & 0x3f) << 12) | ((b3 & 0x3f) << 6) | (b4 & 0x3f)
        if isMalformed4(b2, b3, b4) || uc < 0x10000 || uc > 0x10ffff {
          try replace(getMalformedLength(bytes, sp, 4), 4)
        } else {
          units.append(UInt16(0xd7c0 + (uc >> 10)))
          units.append(UInt16(0xdc00 + (uc & 0x3ff)))
          sp += 4
        }
      }
    } else {
      try replace(1)
    }
  }
  return units
}
