import Foundation

enum PcalValidationResult: String, Hashable {
  case noPluscalExists = "NO_PLUSCAL_EXISTS"
  case noTranslationExists = "NO_TRANSLATION_EXISTS"
  case noPcalChecksumsExist = "NO_PCAL_CHECKSUMS_EXIST"
  case tlaDivergenceExists = "TLA_DIVERGENCE_EXISTS"
  case pcalDivergenceExists = "PCAL_DIVERGENCE_EXISTS"
  case errorEncountered = "ERROR_ENCOUNTERED"
  case noDivergence = "NO_DIVERGENCE"
}

private let pcalSpace = "[ \\t\\n\\x0B\\f\\r]"

private let pcalChecksumPattern = try! NSRegularExpression(
  pattern:
    #"\\\* BEGIN TRANSLATION[ \t\n\x0B\f\r]+\([ \t\n\x0B\f\r]*([cC][hH]([eE][cC])?[kK][sS][uU][mM]\([pP]([lL][uU][sS])?[cC][aA][lL]\))[ \t\n\x0B\f\r]*(=[ \t\n\x0B\f\r]*"(?<pcal>[0-9A-Fa-f]*)"|\\in[ \t\n\x0B\f\r]*STRING)[ \t\n\x0B\f\r]*\/\\[ \t\n\x0B\f\r]*([cC][hH]([eE][cC])?[kK][sS][uU][mM]\([tT][lL][aA]\+?\))[ \t\n\x0B\f\r]*(=[ \t\n\x0B\f\r]*"(?<tla>[0-9A-Fa-f]*)"|\\in[ \t\n\x0B\f\r]*STRING)[ \t\n\x0B\f\r]*\)"#
)

private let pcalCRCTable: [UInt32] = (0..<256).map { value in
  var crc = UInt32(value)
  for _ in 0..<8 {
    crc = (crc & 1) != 0 ? (0xEDB88320 ^ (crc >> 1)) : (crc >> 1)
  }
  return crc
}

func pcalChecksum(_ text: String) -> String {
  var crc: UInt32 = 0xFFFF_FFFF
  for byte in text.utf8 {
    crc = pcalCRCTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
  }
  crc ^= 0xFFFF_FFFF
  return String(crc, radix: 16)
}

private final class PcalSearchLocation {
  var line = 0
  var column = 0
}

private func reportUnrecoverableError(_ session: PcalSession, _ message: String) {
  session.log("\nUnrecoverable error:\n -- \(message).\n")
}

private func reportPcalError(_ session: PcalSession, _ error: PcalError) {
  if let node = error.node, node.line != 0 {
    reportUnrecoverableError(session, "\(error.message)\n    at \(getPcalLocation(node))")
  } else {
    reportUnrecoverableError(session, error.message)
  }
}

private func pcalRemoveTabs(_ lines: [String]) -> [String] {
  lines.map { line in
    if line.contains("\t") {
      var result = ""
      for char in line {
        if char == "\t" {
          let length = result.utf16.count
          result += String(repeating: " ", count: 8 - (length % 8))
        } else {
          result.append(char)
        }
      }
      return result + " "
    }
    return line + " "
  }
}

private func pcalFirstSubstring(_ chars: [Character], _ needle: String) -> Int? {
  let target = Array(needle)
  if target.isEmpty { return 0 }
  if chars.count < target.count { return nil }
  let last = chars.count - target.count
  for index in 0...last where chars[index] == target[0] {
    var offset = 1
    while offset < target.count, chars[index + offset] == target[offset] { offset += 1 }
    if offset == target.count { return index }
  }
  return nil
}

private func pcalFindTokenPair(
  _ lines: [String], _ start: Int, _ first: String, _ second: String
) -> Int {
  if lines.isEmpty { return -1 }
  for index in max(start, 0)..<lines.count {
    let chars = Array(lines[index])
    guard let column = pcalFirstSubstring(chars, first) else { continue }
    let afterFirst = column + Array(first).count
    var spaces = -1
    if afterFirst < chars.count {
      for offset in afterFirst..<chars.count where chars[offset] != " " {
        spaces = offset - afterFirst
        break
      }
    }
    if spaces != -1 && afterFirst + spaces == pcalFirstSubstring(chars, second) {
      return index
    }
  }
  return -1
}

private func gotoNextNonSpace(_ lines: [String], _ location: PcalSearchLocation) -> String {
  while location.line < lines.count {
    let chars = Array(lines[location.line])
    while location.column < chars.count && chars[location.column] == " " {
      location.column += 1
    }
    if location.column < chars.count { return lines[location.line] }
    location.line += 1
    location.column = 0
  }
  return ""
}

private func getNextDelimiter(_ line: String, _ column: Int, _ delimiters: String) -> Int {
  let chars = Array(line)
  var end = column
  while end < chars.count && !delimiters.contains(chars[end]) { end += 1 }
  return end
}

private func isIdChar(_ char: Character) -> Bool {
  char.isLetter || char.isNumber || char == "_"
}

private func findToken(_ lines: [String], _ location: PcalSearchLocation, _ token: String) -> Bool {
  let tokenChars = Array(token)
  while location.line < lines.count {
    let chars = Array(lines[location.line])
    while location.column < chars.count {
      while location.column < chars.count && chars[location.column] == " " {
        location.column += 1
      }
      if location.column >= chars.count { break }
      if location.column + tokenChars.count <= chars.count {
        var matched = true
        for offset in 0..<tokenChars.count
        where chars[location.column + offset] != tokenChars[offset] {
          matched = false
          break
        }
        if matched {
          let end = location.column + tokenChars.count
          if end >= chars.count || !(chars[end].isLetter || chars[end] == "_") {
            location.column = end
            while location.column < chars.count && chars[location.column] != " " {
              location.column += 1
            }
            return true
          }
        }
      }
      while location.column < chars.count && chars[location.column] != " " {
        location.column += 1
      }
    }
    location.line += 1
    location.column = 0
  }
  return false
}

private func reportCommandLineError(_ session: PcalSession, _ message: String) {
  reportUnrecoverableError(session, "Command-line error: \(message).")
}

private func isValidLabelRoot(_ text: String) -> Bool {
  let chars = Array(text)
  guard let first = chars.first else { return false }
  guard (first >= "a" && first <= "z") || (first >= "A" && first <= "Z") else { return false }
  for char in chars.dropFirst() {
    let isLetter = (char >= "a" && char <= "z") || (char >= "A" && char <= "Z")
    let isDigit = char >= "0" && char <= "9"
    if !(isLetter || isDigit || char == "_") { return false }
  }
  return true
}

private func isValidLineWidth(_ text: String) -> Bool {
  let chars = Array(text)
  guard !chars.isEmpty else { return false }
  var index = 0
  if chars[0] == "+" || chars[0] == "-" { index = 1 }
  if index >= chars.count { return false }
  for char in chars[index...] where !(char >= "0" && char <= "9") { return false }
  return true
}

private func processOptionArguments(_ session: PcalSession, _ args: [String]) {
  let params = session.params
  var isFirstFairness = true
  var isExplicitNof = false
  func setFairness(_ option: String) -> Bool {
    if isFirstFairness {
      params.fairnessOption = ""
      isFirstFairness = false
    }
    if params.fairnessOption != "" {
      reportCommandLineError(
        session, "Can only have one of -wf, -sf, -wfNext, and -nof options")
      return false
    }
    params.fairnessOption = option
    return true
  }
  var index = 0
  while index < args.count {
    let option = args[index]
    let argument: String? = index + 1 < args.count ? args[index + 1] : nil
    switch option {
    case "-spec", "spec", "-myspec", "myspec":
      let isMyspec = option.hasSuffix("myspec")
      if isMyspec {
        params.myspecOption = true
      } else {
        params.specOption = true
      }
      if params.specOption && params.myspecOption {
        reportCommandLineError(
          session,
          "\nCan have at most one of the options -spec, -myspec, -spec2, -myspec2, writeAST")
        return
      }
      if argument == nil {
        reportCommandLineError(
          session, "Specification name must follow `-\(isMyspec ? "myspec" : "spec")' option")
        return
      }
      index += 1
    case "-termination", "termination":
      params.checkTermination = true
    case "-noold", "-nocfg", "-noDoneDisjunct", "noDoneDisjunct":
      break
    case "-wf", "wf", "-sf", "sf", "-wfNext", "wfNext", "-nof", "nof":
      let cleaned = option.hasPrefix("-") ? String(option.dropFirst()) : option
      if !setFairness(cleaned) { return }
      if option.hasSuffix("nof") { isExplicitNof = true }
    case "-label", "label":
      params.labelFlag = true
    case "-labelRoot", "labelRoot":
      guard let argument else {
        reportCommandLineError(session, "Label root must follow `-labelRoot' option")
        return
      }
      if !isValidLabelRoot(argument) {
        reportCommandLineError(
          session,
          "Label root must be a valid PlusCal identifier (must start with a letter and contain only letters, numbers, and underscores)"
        )
        return
      }
      params.labelRoot = argument
      index += 1
    case "-version", "version":
      guard let argument else {
        reportCommandLineError(session, "Version number must follow `-version' option")
        return
      }
      let version = getPcalVersionNumber(argument)
      if version < 0 || version > PcalVersionWeight {
        reportUnrecoverableError(
          session,
          version < 0
            ? "Illegal version \(argument) specified."
            : "Specified version \(argument) later than current version 1.12")
        reportCommandLineError(session, "Bad version number")
        return
      }
      params.inputVersionNumber = version
      index += 1
    case "-lineWidth":
      if argument == nil || !isValidLineWidth(argument!) || Int(argument!)! < 60 {
        reportCommandLineError(
          session, "Integer value at least 60 must follow `-lineWidth' option")
        return
      }
      index += 1
    default:
      reportCommandLineError(
        session, "Unknown or illegal option in options statement: \(option)")
      return
    }
    index += 1
  }
  if params.checkTermination && params.fairnessOption == "" && !isExplicitNof {
    params.fairnessOption = "wf"
  }
}

private func processOptions(
  _ session: PcalSession, _ lines: [String], _ location: PcalSearchLocation
) {
  _ = gotoNextNonSpace(lines, location)
  location.column += "options".count
  let afterOptions = gotoNextNonSpace(lines, location)
  let afterChars = Array(afterOptions)
  let rest =
    location.column < afterChars.count
    ? String(afterChars[location.column...]) : ""
  if !rest.hasPrefix("(") {
    reportUnrecoverableError(session, "`PlusCal options' not followed by '('")
    return
  }
  location.column += 1
  var args: [String] = []
  while true {
    let line = gotoNextNonSpace(lines, location)
    if location.line >= lines.count { break }
    let chars = Array(line)
    if location.column < chars.count && chars[location.column] == ")" { break }
    if location.column < chars.count && chars[location.column] == "," {
      location.column += 1
      continue
    }
    let end = getNextDelimiter(line, location.column, " ,)")
    args.append(String(chars[location.column..<end]))
    location.column = end
  }
  if location.line >= lines.count {
    reportUnrecoverableError(session, "No closing ')' found in options statement")
    return
  }
  processOptionArguments(session, args)
}

private func uncomment(
  _ lines: inout [String], _ startLine: Int, _ startColumn: Int
) -> PcalError? {
  var depth = 0
  var isDone = false
  var index = startLine
  while !isDone && index < lines.count {
    let chars = Array(lines[index])
    let start = index == startLine ? startColumn : 0
    var output = String(chars[0..<min(start, chars.count)])
    var isInString = false
    var column = start
    while !isDone && column < chars.count {
      let pair =
        String(chars[column]) + (column + 1 < chars.count ? String(chars[column + 1]) : "")
      if pair == "(*" && !isInString {
        depth += 1
        output += "  "
        column += 2
        continue
      }
      if pair == "*)" && !isInString && depth == 0 {
        output += pair
        isDone = true
        continue
      }
      if pair == "*)" && !isInString {
        depth -= 1
        output += "  "
        column += 2
        continue
      }
      if depth > 0 {
        output.append(" ")
        column += 1
        continue
      }
      if isInString && chars[column] == "\\" && pair.count == 2 {
        output += pair
        column += 2
        continue
      }
      if !isInString && pair == "\\*" {
        output.append(" ")
        break
      }
      if chars[column] == "\"" { isInString.toggle() }
      output.append(chars[column])
      column += 1
    }
    if isInString { return PcalError("Unterminated string in line \(index + 1)") }
    lines[index] = output
    index += 1
  }
  return nil
}

private func pcalIndexOutOfBounds(_ index: Int, _ size: Int) -> PcalRuntimeError {
  var capacity = 10
  while capacity < size { capacity *= 2 }
  return PcalRuntimeError(
    "java.lang.ArrayIndexOutOfBoundsException: Index \(index) out of bounds for length \(capacity)")
}

func validatePcalModule(
  _ session: PcalSession, _ specificationText: [String], _ version: String? = nil
) throws -> Set<PcalValidationResult> {
  let hasAlgorithm = specificationText.contains { line in
    guard let index = pcalFirstSubstring(Array(line), "algorithm") else { return false }
    return index > 0
  }
  if !hasAlgorithm { return [.noPluscalExists] }
  var lines = pcalRemoveTabs(specificationText)
  let searchLocation = PcalSearchLocation()
  while findToken(lines, searchLocation, "PlusCal") {
    let line = gotoNextNonSpace(lines, searchLocation)
    let chars = Array(line)
    let restChars =
      searchLocation.column < chars.count ? Array(chars[searchLocation.column...]) : []
    let rest = String(restChars)
    let idEnd = restChars.firstIndex { !isIdChar($0) } ?? restChars.count
    if rest.hasPrefix("options") && idEnd == 7 {
      processOptions(session, lines, searchLocation)
      break
    }
  }
  var beginLine = 0
  var beginColumn = -1
  var isFair = false
  while beginLine < lines.count {
    let line = lines[beginLine]
    let chars = Array(line)
    if !chars.isEmpty && chars.allSatisfy({ $0 == "=" }) { break }
    if let algorithmColumn = pcalFirstSubstring(chars, "--algorithm") {
      beginColumn = algorithmColumn + "--algorithm".count
      break
    }
    if let fairColumn = pcalFirstSubstring(chars, "--fair") {
      beginColumn = fairColumn + "--fair".count
      isFair = true
      break
    }
    beginLine += 1
  }
  var results = Set<PcalValidationResult>()
  let translationLine = pcalFindTokenPair(lines, 0, "BEGIN", "TRANSLATION")
  if translationLine == -1 { results.insert(.noTranslationExists) }
  let endTranslationLine = pcalFindTokenPair(lines, translationLine + 1, "END", "TRANSLATION")
  if endTranslationLine == -1 { results.insert(.noTranslationExists) }
  if translationLine == -1 && endTranslationLine == -1 { return results }
  if beginColumn == -1 {
    results.insert(.noPluscalExists)
    return results
  }
  if let uncommentError = uncomment(&lines, beginLine, beginColumn) {
    reportPcalError(session, uncommentError)
    return [.errorEncountered]
  }
  var ast: PcalAlgorithm?
  do {
    let result = try parsePcalAlgorithm(
      session, PcalCharReader(lines: lines, firstLine: beginLine, firstColumn: beginColumn),
      isFair)
    ast = result.ast
    try translatePcalAlgorithm(result, session.log)
  } catch let error as PcalError {
    reportPcalError(session, error)
  }
  if translationLine == -1 { throw pcalIndexOutOfBounds(-1, lines.count) }
  let line = lines[translationLine]
  let nsLine = line as NSString
  guard let match = pcalChecksumPattern.firstMatch(
    in: line, range: NSRange(location: 0, length: nsLine.length))
  else {
    results.insert(.noPcalChecksumsExist)
    return results
  }
  func group(_ name: String) -> String? {
    let range = match.range(withName: name)
    if range.location == NSNotFound { return nil }
    guard let swiftRange = Range(range, in: line) else { return nil }
    return String(line[swiftRange])
  }
  let pcalChecksumValue = group("pcal")
  let tlaChecksumValue = group("tla")
  let algorithmText: String?
  if isFair && version != "1.7.4" {
    algorithmText = "fair"
  } else if let ast {
    algorithmText = formatPcalNode(ast, session.params.inputVersionNumber, version)
  } else {
    algorithmText = nil
  }
  if let pcalChecksumValue,
    algorithmText == nil || pcalChecksumValue != pcalChecksum(algorithmText!)
  {
    results.insert(.pcalDivergenceExists)
  }
  if let tlaChecksumValue {
    if endTranslationLine == -1 {
      throw PcalRuntimeError(
        "java.lang.IllegalArgumentException: fromIndex(\(translationLine + 1)) > toIndex(-1)")
    }
    let translation =
      specificationText[(translationLine + 1)..<endTranslationLine].joined()
    if tlaChecksumValue != pcalChecksum(translation) {
      results.insert(.tlaDivergenceExists)
    }
  }
  return results.isEmpty ? [.noDivergence] : results
}
