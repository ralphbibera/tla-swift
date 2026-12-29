/// tla-ts src/pcal/validate.ts
import Foundation

enum PcalValidationResult: String {
  case noPluscalExists = "NO_PLUSCAL_EXISTS"
  case noTranslationExists = "NO_TRANSLATION_EXISTS"
  case noPcalChecksumsExist = "NO_PCAL_CHECKSUMS_EXIST"
  case tlaDivergenceExists = "TLA_DIVERGENCE_EXISTS"
  case pcalDivergenceExists = "PCAL_DIVERGENCE_EXISTS"
  case errorEncountered = "ERROR_ENCOUNTERED"
  case noDivergence = "NO_DIVERGENCE"
}

private let space: [UInt16] = [32, 9, 10, 11, 12, 13]

private let checksumPattern = PcalChecksumPattern()

private struct PcalChecksumPattern {
  let prefix = Array("\\* BEGIN TRANSLATION".utf16)

  func exec(_ text: String) -> (pcal: String?, tla: String?)? {
    let units = Array(text.utf16)
    var start = 0
    while let index = indexOfPcalUnits(units, prefix, start) {
      let matcher = PcalChecksumMatcher(units, index + prefix.count)
      if let match = matcher.match() { return match }
      start = index + 1
    }
    return nil
  }
}

private final class PcalChecksumMatcher {
  let units: [UInt16]
  var index: Int

  init(_ units: [UInt16], _ index: Int) {
    self.units = units
    self.index = index
  }

  func skipSpace() -> Int {
    let start = index
    while index < units.count && space.contains(units[index]) { index += 1 }
    return index - start
  }

  func consume(_ token: String, _ isCaseInsensitive: Bool = false) -> Bool {
    let target = token.utf16
    guard target.count <= units.count - index else { return false }
    for (offset, expected) in target.enumerated() {
      let unit = units[index + offset]
      let actual = isCaseInsensitive && unit >= 65 && unit <= 90 ? unit + 32 : unit
      if actual != expected { return false }
    }
    index += target.count
    return true
  }

  func consumeName(_ isPcal: Bool) -> Bool {
    guard consume("ch", true) else { return false }
    _ = consume("ec", true)
    guard consume("ksum(", true) else { return false }
    if isPcal {
      guard consume("p", true) else { return false }
      _ = consume("lus", true)
      guard consume("cal", true) else { return false }
    } else {
      guard consume("tla", true) else { return false }
      _ = consume("+")
    }
    return consume(")")
  }

  func consumeValue() -> (checksum: String?, matched: Bool) {
    _ = skipSpace()
    if consume("=") {
      _ = skipSpace()
      guard consume("\"") else { return (nil, false) }
      let start = index
      while index < units.count {
        let unit = units[index]
        if !(48...57).contains(unit) && !(65...70).contains(unit) && !(97...102).contains(unit) {
          break
        }
        index += 1
      }
      let hex = String(decoding: units[start..<index], as: UTF16.self)
      return (hex, consume("\""))
    }
    if consume("\\in") {
      _ = skipSpace()
      return (nil, consume("STRING"))
    }
    return (nil, false)
  }

  func match() -> (pcal: String?, tla: String?)? {
    guard skipSpace() > 0, consume("(") else { return nil }
    _ = skipSpace()
    guard consumeName(true) else { return nil }
    let (pcal, matchedPcal) = consumeValue()
    guard matchedPcal else { return nil }
    _ = skipSpace()
    guard consume("/\\") else { return nil }
    _ = skipSpace()
    guard consumeName(false) else { return nil }
    let (tla, matchedTla) = consumeValue()
    guard matchedTla else { return nil }
    _ = skipSpace()
    guard consume(")") else { return nil }
    return (pcal: pcal, tla: tla)
  }
}

private func getChecksum(_ text: String) -> String {
  String(nodeZlib.crc32(Array(text.utf8), 0), radix: 16)
}

private func reportUnrecoverableError(_ session: PcalSession, _ message: String) throws {
  try session.log("\nUnrecoverable error:\n -- \(message).\n")
}

private func reportPcalError(_ session: PcalSession, _ error: PcalError) throws {
  if let node = error.node, node.base.line != 0 {
    try reportUnrecoverableError(session, "\(error.message)\n    at \(getPcalLocation(node.base))")
  } else {
    try reportUnrecoverableError(session, error.message)
  }
}

private func removeTabs(_ lines: [String]) -> [String] {
  lines.map { line in
    let units = line.utf16
    if !units.contains(9) { return line + " " }
    var result: [UInt16] = []
    for unit in units {
      if unit == 9 {
        result.append(contentsOf: repeatElement(UInt16(32), count: 8 - (result.count % 8)))
      } else {
        result.append(unit)
      }
    }
    result.append(32)
    return String(decoding: result, as: UTF16.self)
  }
}

private func indexOfPcalUnits(_ line: [UInt16], _ token: [UInt16], _ start: Int = 0) -> Int? {
  let last = line.count - token.count
  if start > last { return nil }
  for index in start...last {
    if line[index..<(index + token.count)].elementsEqual(token) { return index }
  }
  return nil
}

private func findTokenPair(_ lines: [String], _ start: Int, _ first: String, _ second: String)
  -> Int
{
  let first = Array(first.utf16)
  let second = Array(second.utf16)
  var index = max(start, 0)
  while index < lines.count {
    let line = Array(lines[index].utf16)
    if let column = indexOfPcalUnits(line, first) {
      let afterFirst = column + first.count
      if let next = line.dropFirst(afterFirst).firstIndex(where: { $0 != 32 }),
        next == indexOfPcalUnits(line, second)
      {
        return index
      }
    }
    index += 1
  }
  return -1
}

private final class PcalSearchLocation {
  var line = 0
  var column = 0
}

private func gotoNextNonSpace(_ lines: [String], _ location: PcalSearchLocation) -> String {
  while location.line < lines.count {
    let line = lines[location.line]
    let units = Array(line.utf16)
    while location.column < units.count && units[location.column] == 32 { location.column += 1 }
    if location.column < units.count { return line }
    location.line += 1
    location.column = 0
  }
  return ""
}

private func getNextDelimiter(_ line: String, _ column: Int, _ delimiters: String) -> Int {
  let units = Array(line.utf16)
  let delimiters = delimiters.utf16
  var end = column
  while end < units.count && !delimiters.contains(units[end]) { end += 1 }
  return end
}

private func isPcalLetter(_ char: Unicode.Scalar) -> Bool {
  switch char.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter:
    return true
  default:
    return false
  }
}

private func isIdChar(_ char: Unicode.Scalar) -> Bool {
  isPcalLetter(char) || char.properties.generalCategory == .decimalNumber || char.value == 95
}

private func pcalValidateFindToken(
  _ lines: [String], _ location: PcalSearchLocation, _ token: String
) -> Bool {
  let token = Array(token.utf16)
  while location.line < lines.count {
    let line = gotoNextNonSpace(lines, location)
    let units = Array(line.utf16)
    let end = location.column + token.count
    if end <= units.count && units[location.column..<end].elementsEqual(token) {
      let isLetterOrUnderscore =
        end < units.count
        && (units[end] == 95 || Unicode.Scalar(units[end]).map(isPcalLetter) == true)
      if !isLetterOrUnderscore {
        location.column = getNextDelimiter(line, end, " ")
        return true
      }
    }
    location.column = getNextDelimiter(line, location.column, " ")
  }
  return false
}

private func reportCommandLineError(_ session: PcalSession, _ message: String) throws {
  try reportUnrecoverableError(session, "Command-line error: \(message).")
}

private func processOptionArguments(_ session: PcalSession, _ args: [String]) throws {
  var isFirstFairness = true
  var isExplicitNof = false
  func setFairness(_ option: String) throws -> Bool {
    if isFirstFairness {
      session.params.fairnessOption = ""
      isFirstFairness = false
    }
    if !session.params.fairnessOption.isEmpty {
      try reportCommandLineError(
        session, "Can only have one of -wf, -sf, -wfNext, and -nof options")
      return false
    }
    session.params.fairnessOption = option
    return true
  }

  var index = 0
  while index < args.count {
    let option = args[index]
    let argument = index + 1 < args.count ? args[index + 1] : nil
    index += 1
    switch option {
    case "-spec", "spec", "-myspec", "myspec":
      let isMyspec = option.utf16.suffix(6).elementsEqual("myspec".utf16)
      if isMyspec {
        session.params.myspecOption = true
      } else {
        session.params.specOption = true
      }
      if session.params.specOption && session.params.myspecOption {
        try reportCommandLineError(
          session,
          "\nCan have at most one of the options -spec, -myspec, -spec2, -myspec2, writeAST")
        return
      }
      if argument == nil {
        try reportCommandLineError(
          session, "Specification name must follow `-\(isMyspec ? "myspec" : "spec")' option")
        return
      }
      index += 1
    case "-termination", "termination":
      session.params.checkTermination = true
    case "-noold", "-nocfg", "-noDoneDisjunct", "noDoneDisjunct":
      continue
    case "-wf", "wf", "-sf", "sf", "-wfNext", "wfNext", "-nof", "nof":
      let units = option.utf16
      let fairness =
        units.first == 45 ? String(decoding: units.dropFirst(), as: UTF16.self) : option
      if try !setFairness(fairness) { return }
      if units.suffix(3).elementsEqual("nof".utf16) { isExplicitNof = true }
    case "-label", "label":
      session.params.labelFlag = true
    case "-labelRoot", "labelRoot":
      guard let argument else {
        try reportCommandLineError(session, "Label root must follow `-labelRoot' option")
        return
      }
      let units = argument.utf16
      func isLetter(_ unit: UInt16) -> Bool {
        (65...90).contains(unit) || (97...122).contains(unit)
      }
      guard let first = units.first, isLetter(first),
        units.dropFirst().allSatisfy({ isLetter($0) || (48...57).contains($0) || $0 == 95 })
      else {
        try reportCommandLineError(
          session,
          "Label root must be a valid PlusCal identifier (must start with a letter and contain only letters, numbers, and underscores)"
        )
        return
      }
      session.params.labelRoot = argument
      index += 1
    case "-version", "version":
      guard let argument else {
        try reportCommandLineError(session, "Version number must follow `-version' option")
        return
      }
      let version = getPcalVersionNumber(argument)
      if version < 0 || version > pcalVersionWeight {
        try reportUnrecoverableError(
          session,
          version < 0
            ? "Illegal version \(argument) specified."
            : "Specified version \(argument) later than current version 1.12")
        try reportCommandLineError(session, "Bad version number")
        return
      }
      session.params.inputVersionNumber = version
      index += 1
    case "-lineWidth":
      let units = (argument ?? "").utf16
      let digits = units.dropFirst(units.first == 43 || units.first == 45 ? 1 : 0)
      if digits.isEmpty || !digits.allSatisfy({ (48...57).contains($0) })
        || (Double(argument ?? "") ?? .nan) < 60
      {
        try reportCommandLineError(
          session, "Integer value at least 60 must follow `-lineWidth' option")
        return
      }
      index += 1
    default:
      try reportCommandLineError(
        session, "Unknown or illegal option in options statement: \(option)")
      return
    }
  }
  if session.params.checkTermination && session.params.fairnessOption.isEmpty && !isExplicitNof {
    session.params.fairnessOption = "wf"
  }
}

private func processOptions(
  _ session: PcalSession, _ lines: [String], _ location: PcalSearchLocation
) throws {
  _ = gotoNextNonSpace(lines, location)
  location.column += "options".utf16.count
  let afterOptions = gotoNextNonSpace(lines, location)
  if afterOptions.utf16.dropFirst(location.column).first != 40 {
    try reportUnrecoverableError(session, "`PlusCal options' not followed by '('")
    return
  }
  location.column += 1
  var args: [String] = []
  while true {
    let line = gotoNextNonSpace(lines, location)
    let units = Array(line.utf16)
    if location.line >= lines.count || units[location.column] == 41 { break }
    if units[location.column] == 44 {
      location.column += 1
      continue
    }
    let end = getNextDelimiter(line, location.column, " ,)")
    args.append(String(decoding: units[location.column..<end], as: UTF16.self))
    location.column = end
  }
  if location.line >= lines.count {
    try reportUnrecoverableError(session, "No closing ')' found in options statement")
    return
  }
  try processOptionArguments(session, args)
}

private func uncomment(_ lines: inout [String], _ startLine: Int, _ startColumn: Int) -> PcalError?
{
  var depth = 0
  var isDone = false
  var isInString = false
  var index = startLine
  while !isDone && index < lines.count {
    let line = Array(lines[index].utf16)
    let start = index == startLine ? startColumn : 0
    var output = Array(line.prefix(start))
    isInString = false
    var column = start
    while !isDone && column < line.count {
      let char = line[column]
      let next = column + 1 < line.count ? line[column + 1] : nil
      if char == 40 && next == 42 && !isInString {
        depth += 1
        output.append(contentsOf: [32, 32])
        column += 2
        continue
      }
      if char == 42 && next == 41 && !isInString && depth == 0 {
        output.append(contentsOf: [42, 41])
        isDone = true
        continue
      }
      if char == 42 && next == 41 && !isInString {
        depth -= 1
        output.append(contentsOf: [32, 32])
        column += 2
        continue
      }
      if depth > 0 {
        output.append(32)
        column += 1
        continue
      }
      if isInString && char == 92, let next {
        output.append(contentsOf: [char, next])
        column += 2
        continue
      }
      if !isInString && char == 92 && next == 42 {
        output.append(32)
        break
      }
      if char == 34 { isInString.toggle() }
      output.append(char)
      column += 1
    }
    if isInString { return PcalError("Unterminated string in line \(index + 1)") }
    lines[index] = String(decoding: output, as: UTF16.self)
    index += 1
  }
  return nil
}

private func throwIndexOutOfBounds(_ index: Int, _ size: Int) throws -> Never {
  let capacity = UInt64(10 * pow(2, max(0, ceil(log2(Double(size) / 10)))))
  throw PcalRuntimeError(
    "java.lang.ArrayIndexOutOfBoundsException: Index \(index) out of bounds for length \(capacity)")
}

func validatePcalModule(
  _ session: PcalSession, _ specificationText: [String], _ version: TlcVersion? = nil
) throws -> OrderedSet<PcalValidationResult> {
  let algorithm = Array("algorithm".utf16)
  if !specificationText.contains(where: { (indexOfPcalUnits(Array($0.utf16), algorithm) ?? -1) > 0 }
  ) {
    return OrderedSet([.noPluscalExists])
  }
  var lines = removeTabs(specificationText)
  let searchLocation = PcalSearchLocation()
  while pcalValidateFindToken(lines, searchLocation, "PlusCal") {
    let line = gotoNextNonSpace(lines, searchLocation)
    let rest = String(decoding: line.utf16.dropFirst(searchLocation.column), as: UTF16.self)
    let scalars = Array(rest.unicodeScalars)
    let idEnd = scalars.firstIndex { !isIdChar($0) } ?? rest.utf16.count
    if rest.utf16.starts(with: "options".utf16) && idEnd == 7 {
      try processOptions(session, lines, searchLocation)
      break
    }
  }
  var beginLine = 0
  var beginColumn = -1
  var isFair = false
  let algorithmToken = Array("--algorithm".utf16)
  let fairToken = Array("--fair".utf16)
  while beginLine < lines.count {
    let line = Array(lines[beginLine].utf16)
    if !line.isEmpty && line.allSatisfy({ $0 == 61 }) { break }
    let algorithmColumn = indexOfPcalUnits(line, algorithmToken)
    let fairColumn = indexOfPcalUnits(line, fairToken)
    if let algorithmColumn {
      beginColumn = algorithmColumn + algorithmToken.count
      break
    }
    if let fairColumn {
      beginColumn = fairColumn + fairToken.count
      isFair = true
      break
    }
    beginLine += 1
  }
  let results = OrderedSet<PcalValidationResult>()
  let translationLine = findTokenPair(lines, 0, "BEGIN", "TRANSLATION")
  if translationLine == -1 { results.add(.noTranslationExists) }
  let endTranslationLine = findTokenPair(lines, translationLine + 1, "END", "TRANSLATION")
  if endTranslationLine == -1 { results.add(.noTranslationExists) }
  if translationLine == -1 && endTranslationLine == -1 { return results }
  if beginColumn == -1 {
    results.add(.noPluscalExists)
    return results
  }
  if let uncommentError = uncomment(&lines, beginLine, beginColumn) {
    try reportPcalError(session, uncommentError)
    return OrderedSet([.errorEncountered])
  }
  var ast: PcalAlgorithm?
  // HACK: Validator reports these exceptions and goes on to compare the checksums.
  do {
    let result = try parsePcalAlgorithm(
      session, createPcalCharReader(lines, beginLine, beginColumn), isFair)
    ast = result.ast
    try translatePcalAlgorithm(result, session.log)
  } catch let error as PcalError {
    try reportPcalError(session, error)
  }
  if translationLine == -1 { try throwIndexOutOfBounds(-1, lines.count) }
  guard let match = checksumPattern.exec(lines[translationLine]) else {
    results.add(.noPcalChecksumsExist)
    return results
  }
  let pcalChecksum = match.pcal
  // The Java checksums the string "fair" for a --fair algorithm, unlike TLC 1.7.4's.
  let algorithmText =
    isFair && version != .v174
    ? "fair" : ast.map { formatPcalNode($0, session.params.inputVersionNumber, version) }
  if let pcalChecksum, algorithmText.map(getChecksum) != pcalChecksum {
    results.add(.pcalDivergenceExists)
  }
  let tlaChecksum = match.tla
  if let tlaChecksum {
    if endTranslationLine == -1 {
      throw PcalRuntimeError(
        "java.lang.IllegalArgumentException: fromIndex(\(translationLine + 1)) > toIndex(-1)")
    }
    let translation = specificationText[(translationLine + 1)..<endTranslationLine].joined()
    if tlaChecksum != getChecksum(translation) { results.add(.tlaDivergenceExists) }
  }
  return results.size == 0 ? OrderedSet([.noDivergence]) : results
}
