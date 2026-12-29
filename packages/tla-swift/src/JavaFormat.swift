/// tla-ts src/java-format.ts
private enum SpecifierIndex: Equatable {
  case previous
  case number(Int)
}

private struct FormatSpecifier {
  let text: String
  let index: SpecifierIndex?
  let flags: String
  let width: Int?
  let precision: Int?
  let conversion: String
  let isDate: Bool
  let isUpperCase: Bool
}

private enum TemplatePart {
  case text(ArraySlice<UInt16>)
  case specifier(FormatSpecifier)
}

private let conversions = "bBhHsScCdoxXeEfgGaA%n"
private let dateConversions = "HIklMNLQpsSTzZaAbBCdehjmyYrRcDF"
private let allFlags = "-#+ 0,(<"
private let rejectedNumberFlags = ["d": "#", "o": ",", "x": ",", "e": ",", "g": "#", "a": ",("]

/// The groups of the SPECIFIER pattern in tla-ts.
private struct SpecifierMatch {
  var index: [UInt16]?
  var flags = ""
  var width: [UInt16]?
  var precision: [UInt16]?
  var time: String?
  var conversion = ""
  var end = 0
}

/// `SPECIFIER.exec` at `start`, where the template has a percent sign.
private func matchSpecifier(_ template: [UInt16], _ start: Int) -> SpecifierMatch? {
  func isDigit(_ position: Int) -> Bool {
    position < template.count && template[position] >= 0x30 && template[position] <= 0x39
  }
  func readDigits(_ position: inout Int) -> [UInt16]? {
    let first = position
    while isDigit(position) { position += 1 }
    return position == first ? nil : Array(template[first..<position])
  }
  func isLetter(_ position: Int) -> Bool {
    position < template.count
      && ((template[position] >= 0x41 && template[position] <= 0x5a)
        || (template[position] >= 0x61 && template[position] <= 0x7a))
  }
  func character(_ position: Int) -> String {
    String(decoding: [template[position]], as: UTF16.self)
  }
  var match = SpecifierMatch()
  var position = start + 1
  var afterIndex = position
  if let digits = readDigits(&afterIndex), afterIndex < template.count, template[afterIndex] == 0x24
  {
    match.index = digits
    position = afterIndex + 1
  }
  while position < template.count, template[position] < 0x80, allFlags.contains(character(position))
  {
    match.flags += character(position)
    position += 1
  }
  match.width = readDigits(&position)
  if position < template.count, template[position] == 0x2e {
    var afterPoint = position + 1
    guard let digits = readDigits(&afterPoint) else { return nil }
    match.precision = digits
    position = afterPoint
  }
  if position < template.count, template[position] == 0x74 || template[position] == 0x54,
    isLetter(position + 1) || (position + 1 < template.count && template[position + 1] == 0x25)
  {
    match.time = character(position)
    position += 1
  }
  guard isLetter(position) || (position < template.count && template[position] == 0x25) else {
    return nil
  }
  match.conversion = character(position)
  match.end = position + 1
  return match
}

private func parseFormatNumber(_ digits: [UInt16]?) throws -> Int? {
  guard let digits else { return nil }
  let value = parseJavaInt(digits)
  if value == nil { throw TlaEvaluationError("-2147483648") }
  return value
}

private func parseIndex(_ digits: [UInt16]?, _ flags: String) throws -> SpecifierIndex? {
  let index = digits == nil ? nil : parseJavaInt(digits!)
  if digits != nil && index == nil {
    throw TlaEvaluationError("Format argument index: (not representable as int)")
  }
  if index == 0 { throw TlaEvaluationError("Illegal format argument index = 0") }
  return flags.contains("<") ? .previous : index.map { .number($0) }
}

private func checkFlags(_ specifier: FormatSpecifier, _ rejected: String) throws {
  let found = specifier.flags.filter { rejected.contains($0) }
  if found != "" {
    throw TlaEvaluationError("Conversion = \(specifier.conversion), Flags = \(found)")
  }
}

private func checkWidth(_ specifier: FormatSpecifier, _ paddingFlags: String) throws {
  let isPadded = paddingFlags.contains { specifier.flags.contains($0) }
  if isPadded && specifier.width == nil { throw TlaEvaluationError(specifier.text) }
}

private func checkPrecision(_ specifier: FormatSpecifier) throws {
  if specifier.precision != nil {
    throw TlaEvaluationError(String(specifier.precision!))
  }
}

private func createFlagsError(_ specifier: FormatSpecifier) -> TlaEvaluationError {
  let flags =
    !specifier.isUpperCase
    ? specifier.flags
    : specifier.flags.hasPrefix("-")
      ? "-^\(specifier.flags.dropFirst())" : "^\(specifier.flags)"
  return TlaEvaluationError("Flags = '\(flags)'")
}

private func checkSpecifier(_ specifier: FormatSpecifier) throws {
  let conversion = specifier.conversion
  let flags = specifier.flags
  if specifier.isDate {
    try checkPrecision(specifier)
    if !dateConversions.contains(conversion) {
      throw TlaEvaluationError("Conversion = 't\(conversion)'")
    }
    try checkFlags(specifier, "#+ 0,(")
    try checkWidth(specifier, "-")
    return
  }
  if "bhs".contains(conversion) {
    if conversion != "s" { try checkFlags(specifier, "#") }
    try checkWidth(specifier, "-")
    try checkFlags(specifier, "+ 0,(")
    return
  }
  if conversion == "c" {
    try checkPrecision(specifier)
    try checkFlags(specifier, "#+ 0,(")
    try checkWidth(specifier, "-")
    return
  }
  if conversion == "%" {
    try checkPrecision(specifier)
    if flags != "" && flags != "-" { throw createFlagsError(specifier) }
    try checkWidth(specifier, "-")
    return
  }
  if conversion == "n" {
    try checkPrecision(specifier)
    if specifier.width != nil { throw TlaEvaluationError(String(specifier.width!)) }
    if flags != "" { throw createFlagsError(specifier) }
    return
  }
  try checkWidth(specifier, "-0")
  if (flags.contains("+") && flags.contains(" "))
    || (flags.contains("-") && flags.contains("0"))
  {
    throw createFlagsError(specifier)
  }
  if "dox".contains(conversion) { try checkPrecision(specifier) }
  try checkFlags(specifier, rejectedNumberFlags[conversion] ?? "")
}

private func parseSpecifier(_ match: SpecifierMatch) throws -> FormatSpecifier {
  let written = match.flags
  let index = try parseIndex(match.index, written)
  var repeated: String?
  for (position, flag) in written.enumerated() {
    if written.prefix(position).contains(flag) {
      repeated = String(flag)
      break
    }
  }
  if repeated != nil { throw TlaEvaluationError("Flags = '\(repeated!)'") }
  let flags = allFlags.filter { written.contains($0) }
  let width = try parseFormatNumber(match.width)
  let precision = try parseFormatNumber(match.precision)
  let isDate = match.time != nil
  if !isDate && !conversions.contains(match.conversion) {
    throw TlaEvaluationError("Conversion = '\(match.conversion)'")
  }
  let conversion = isDate ? match.conversion : match.conversion.lowercased()
  var number = ""
  if case .number(let numberIndex) = index, match.conversion != "%" {
    number = "\(numberIndex)$"
  }
  let specifier = FormatSpecifier(
    text:
      "%\(flags)\(number)\(width.map { String($0) } ?? "")\(precision.map { ".\($0)" } ?? "")\(match.time ?? "")\(match.conversion)",
    index: index,
    flags: flags,
    width: width,
    precision: precision,
    conversion: conversion,
    isDate: isDate,
    isUpperCase: conversion != match.conversion)
  try checkSpecifier(specifier)
  return specifier
}

private func parseTemplate(_ template: [UInt16]) throws -> [TemplatePart] {
  var parts: [TemplatePart] = []
  var position = 0
  while position < template.count {
    let start = template[position...].firstIndex(of: 0x25)
    if start == nil {
      parts.append(.text(template[position...]))
      break
    }
    parts.append(.text(template[position..<start!]))
    let match = matchSpecifier(template, start!)
    if match == nil {
      throw TlaEvaluationError(
        "Conversion = '\(start! + 1 < template.count ? String(decoding: [template[start! + 1]], as: UTF16.self) : "%")'"
      )
    }
    parts.append(.specifier(try parseSpecifier(match!)))
    position = match!.end
  }
  return parts
}

private func convertText(_ specifier: FormatSpecifier, _ text: [UInt16]) throws -> [UInt16] {
  if !specifier.isDate {
    if specifier.conversion == "b" { return Array("true".utf16) }
    if specifier.conversion == "h" {
      return Array(
        String(UInt32(bitPattern: getJavaHashCode(TlaString.get(text))), radix: 16).utf16)
    }
    if specifier.conversion == "s" {
      try checkFlags(specifier, "#")
      return text
    }
  }
  throw TlaEvaluationError("\(specifier.conversion) != java.lang.String")
}

private func justify(_ specifier: FormatSpecifier, _ text: [UInt16]) -> [UInt16] {
  let width = specifier.width ?? 0
  let padding = [UInt16](repeating: 0x20, count: max(0, width - text.count))
  return specifier.flags.contains("-") ? text + padding : padding + text
}

func formatJavaText(_ template: [UInt16], _ args: [[UInt16]]) throws -> [UInt16] {
  var result: [UInt16] = []
  var ordinary = 0
  var last: Int?
  for part in try parseTemplate(template) {
    switch part {
    case .text(let text):
      result += text
      continue
    case .specifier(let specifier):
      if specifier.conversion == "n" && !specifier.isDate {
        result += Array("\n".utf16)
        continue
      }
      if specifier.conversion == "%" {
        result += justify(specifier, Array("%".utf16))
        continue
      }
      if specifier.index == nil {
        last = ordinary
        ordinary += 1
      } else if case .number(let index) = specifier.index! {
        last = index - 1
      }
      if last == nil || last! >= args.count {
        throw TlaEvaluationError("Format specifier '\(specifier.text)'")
      }
      let converted = try convertText(specifier, args[last!])
      let text = Array(converted.prefix(specifier.precision ?? converted.count))
      result += justify(
        specifier,
        specifier.isUpperCase
          ? Array(String(decoding: text, as: UTF16.self).uppercased().utf16) : text)
    }
  }
  return result
}
