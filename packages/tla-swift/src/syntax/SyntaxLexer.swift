import Foundation

enum SyntaxTokenKind: String {
  case identifier = "Identifier"
  case number = "Number"
  case decimal = "Decimal"
  case string = "String"
  case operatorToken = "Operator"
  case keyword = "Keyword"
  case step = "Step"
  case separator = "Separator"
  case moduleEnd = "ModuleEnd"
  case end = "End"
}

struct SyntaxToken {
  var kind: SyntaxTokenKind
  var text: String
  var spelling: String? = nil
  var line: Int
  var column: Int
  var endColumn: Int
}

struct SyntaxLexerError: Error, CustomStringConvertible {
  let message: String
  let reason: String
  let line: Int
  let column: Int
  let isEnd: Bool

  var description: String { message }
}

let syntaxKeywords: Set<String> = Set([
  "ACTION", "ACTIONS", "ASSUME", "ASSUMPTION", "AXIOM", "BY", "CASE", "CHOOSE",
  "CONSTANT", "CONSTANTS", "COROLLARY", "DEF", "DEFINE", "DEFS", "DOMAIN", "ELSE",
  "ENABLED", "EXCEPT", "EXTENDS", "HAVE", "HIDE", "IF", "IN", "INSTANCE", "LAMBDA",
  "LEMMA", "LET", "LOCAL", "MODULE", "NEW", "OBVIOUS", "OMITTED", "ONLY", "OTHER",
  "PICK", "PROOF", "PROPOSITION", "PROVE", "QED", "RECURSIVE", "STATE", "SUBSET",
  "SUFFICES", "TAKE", "TEMPORAL", "TEMPORALS", "THEN", "THEOREM", "UNCHANGED",
  "UNION", "USE", "VARIABLE", "VARIABLES", "WITH", "WITNESS",
])

private let syntaxOperatorSpellings: [(String, String)] = [
  ("\\", "\\"), ("\\in", "\\in"), ("\\notin", "\\notin"), ("\\subseteq", "\\subseteq"),
  ("\\subset", "\\subset"), ("\\supseteq", "\\supseteq"), ("\\supset", "\\supset"),
  ("\\cup", "\\cup"), ("\\union", "\\cup"), ("\\cap", "\\cap"),
  ("\\intersect", "\\cap"), ("\\X", "\\X"), ("\\times", "\\X"), ("\\o", "\\o"),
  ("\\circ", "\\o"), ("\\div", "\\div"), ("\\land", "/\\"), ("\\lor", "\\/"),
  ("\\lnot", "~"), ("\\neg", "~"), ("\\equiv", "<=>"), ("\\leq", "<="),
  ("\\geq", ">="), ("\\A", "\\A"), ("\\forall", "\\A"), ("\\E", "\\E"),
  ("\\exists", "\\E"), ("\\AA", "\\AA"), ("\\EE", "\\EE"), ("\\cdot", "\\cdot"),
  ("\\sqsubseteq", "\\sqsubseteq"), ("\\sqsupseteq", "\\sqsupseteq"),
  ("\\sqsubset", "\\sqsubset"), ("\\sqsupset", "\\sqsupset"), ("\\sqcap", "\\sqcap"),
  ("\\sqcup", "\\sqcup"), ("\\oplus", "\\oplus"), ("\\ominus", "\\ominus"),
  ("\\otimes", "\\otimes"), ("\\oslash", "\\oslash"), ("\\odot", "\\odot"),
  ("\\uplus", "\\uplus"), ("\\prec", "\\prec"), ("\\preceq", "\\preceq"),
  ("\\succ", "\\succ"), ("\\succeq", "\\succeq"), ("\\sim", "\\sim"),
  ("\\simeq", "\\simeq"), ("\\approx", "\\approx"), ("\\cong", "\\cong"),
  ("\\asymp", "\\asymp"), ("\\doteq", "\\doteq"), ("\\propto", "\\propto"),
  ("\\wr", "\\wr"), ("\\star", "\\star"), ("\\bullet", "\\bullet"),
  ("\\bigcirc", "\\bigcirc"), ("\\ll", "\\ll"), ("\\gg", "\\gg"), ("-+->", "-+->"),
  ("(\\X)", "\\otimes"), ("<=>", "<=>"), ("|->", "|->"), ("...", "..."),
  ("::=", "::="), (">>_", ">>_"), ("(+)", "\\oplus"), ("(-)", "\\ominus"),
  ("(.)", "\\odot"), ("(/)", "\\oslash"), ("==", "=="), ("=>", "=>"), ("=<", "<="),
  ("=|", "=|"), ("<<", "<<"), ("<=", "<="), ("<>", "<>"), ("<-", "<-"), (">>", ">>"),
  (">=", ">="), ("/\\", "/\\"), ("\\/", "\\/"), ("/=", "#"), ("[]", "[]"),
  ("]_", "]_"), ("|-", "|-"), ("|=", "|="), ("||", "||"), ("->", "->"), ("-|", "-|"),
  ("~>", "~>"), ("..", ".."), ("::", "::"), (":=", ":="), (":>", ":>"), ("<:", "<:"),
  ("@@", "@@"), ("++", "++"), ("--", "--"), ("-.", "-."), ("**", "**"), ("//", "//"),
  ("^^", "^^"), ("^+", "^+"), ("^*", "^*"), ("^#", "^#"), ("%%", "%%"), ("##", "##"),
  ("&&", "&&"), ("$$", "$$"), ("??", "??"), ("!!", "!!"), ("=", "="), ("<", "<"),
  (">", ">"), ("/", "/"), ("[", "["), ("]", "]"), ("(", "("), (")", ")"), ("{", "{"),
  ("}", "}"), ("|", "|"), ("-", "-"), ("~", "~"), (".", "."), (":", ":"), ("@", "@"),
  (",", ","), ("'", "'"), ("!", "!"), ("#", "#"), ("%", "%"), ("+", "+"), ("*", "*"),
  ("^", "^"), ("&", "&"), ("$", "$"), ("?", "?"), ("∃", "\\E"), ("∀", "\\A"),
  ("∷", "::"), ("≜", "=="), ("⟨", "<<"), ("⟩_", ">>_"), ("⟩", ">>"), ("→", "->"),
  ("←", "<-"), ("↦", "|->"), ("⁺", "^+"), ("¬", "~"), ("□", "[]"), ("◇", "<>"),
  ("∧", "/\\"), ("∨", "\\/"), ("∈", "\\in"), ("≈", "\\approx"), ("≔", ":="),
  ("≍", "\\asymp"), ("◯", "\\bigcirc"), ("⩴", "::="), ("●", "\\bullet"),
  ("∩", "\\cap"), ("⋅", "\\cdot"), ("∘", "\\o"), ("≅", "\\cong"), ("∪", "\\cup"),
  ("÷", "\\div"), ("≐", "\\doteq"), ("‥", ".."), ("…", "..."), ("≡", "<=>"),
  ("‼", "!!"), ("≥", ">="), ("≫", "\\gg"), ("⇔", "<=>"), ("⇒", "=>"),
  ("⫤", "=|"), ("↝", "~>"), ("≤", "<="), ("≪", "\\ll"), ("⊣", "-|"),
  ("≠", "#"), ("∉", "\\notin"), ("⊙", "\\odot"), ("⊖", "\\ominus"),
  ("⊕", "\\oplus"), ("⊘", "\\oslash"), ("⊗", "\\otimes"), ("⇸", "-+->"),
  ("≺", "\\prec"), ("⪯", "\\preceq"), ("∝", "\\propto"), ("⁇", "??"),
  ("⊨", "|="), ("⊢", "|-"), ("∼", "\\sim"), ("≃", "\\simeq"), ("⊓", "\\sqcap"),
  ("⊔", "\\sqcup"), ("⊏", "\\sqsubset"), ("⊑", "\\sqsubseteq"), ("⊐", "\\sqsupset"),
  ("⊒", "\\sqsupseteq"), ("⋆", "\\star"), ("⊂", "\\subset"), ("⊆", "\\subseteq"),
  ("≻", "\\succ"), ("⪰", "\\succeq"), ("⊃", "\\supset"), ("⊇", "\\supseteq"),
  ("×", "\\X"), ("⊎", "\\uplus"), ("‖", "||"), ("≀", "\\wr"),
]

private func syntaxUnits(_ text: String) -> [UInt16] { Array(text.utf16) }

private func syntaxSubstring(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  let from = max(0, min(start, units.count))
  let to = max(from, min(end, units.count))
  return String(decoding: units[from..<to], as: UTF16.self)
}

private func syntaxCode(_ units: [UInt16], _ index: Int) -> Int {
  index >= 0 && index < units.count ? Int(units[index]) : -1
}

private func syntaxStartsWith(_ units: [UInt16], _ text: String, _ index: Int) -> Bool {
  let target = syntaxUnits(text)
  if index < 0 || index + target.count > units.count { return false }
  for offset in 0..<target.count where units[index + offset] != target[offset] { return false }
  return true
}

private func syntaxIndexOf(_ units: [UInt16], _ byte: Int, _ from: Int) -> Int {
  var index = max(0, from)
  while index < units.count {
    if Int(units[index]) == byte { return index }
    index += 1
  }
  return -1
}

private func getBasedLiteral(_ text: String) -> String {
  let units = syntaxUnits(text)
  let second = units.count > 1 ? String(UnicodeScalar(Int(units[1]))!) : ""
  let flag = second == "h" || second == "H" ? "x" : second.lowercased()
  return "0\(flag)" + syntaxSubstring(units, 2, units.count)
}

private func parseBasedLiteral(_ text: String) -> (UInt64, Int)? {
  let literal = getBasedLiteral(text)
  guard literal.count > 2 else { return nil }
  let prefix = String(literal.prefix(2))
  let digits = String(literal.dropFirst(2))
  let radix = prefix == "0x" ? 16 : prefix == "0o" ? 8 : prefix == "0b" ? 2 : 10
  return UInt64(digits, radix: radix).map { ($0, radix) }
}

func getNumeralValue(_ text: String) -> Double {
  if text.hasPrefix("\\") {
    guard let (value, _) = parseBasedLiteral(text) else { return 0 }
    return Double(value)
  }
  return Double(text) ?? 0
}

let MODULE_HEADER = try! NSRegularExpression(pattern: "-{4,} *MODULE")

private let codeTab = 9
private let codeNewline = 10
private let codeReturn = 13
private let codeSpace = 32
private let codeQuote = 34
private let codeOpenParen = 40
private let codeStar = 42
private let codeDash = 45
private let codeDot = 46
private let codeLessThan = 60
private let codeEquals = 61
private let codeBackslash = 92
private let codeUnderscore = 95

private let digitClass = 1
private let letterClass = 2
private let underscoreClass = 4
private let binaryDigitClass = 8
private let octalDigitClass = 16
private let hexDigitClass = 32
private let identifierClass = digitClass | letterClass | underscoreClass

private let lowercase = Array("abcdefghijklmnopqrstuvwxyz")
private let characterClasses: [Int] = {
  var classes = [Int](repeating: 0, count: 128)
  func mark(_ text: String, _ characterClass: Int) {
    for scalar in text.unicodeScalars where scalar.value < 128 {
      classes[Int(scalar.value)] |= characterClass
    }
  }
  mark("0123456789", digitClass | hexDigitClass)
  mark("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ", letterClass)
  mark("_", underscoreClass)
  mark("01", binaryDigitClass)
  mark("01234567", octalDigitClass)
  mark("abcdefABCDEF", hexDigitClass)
  return classes
}()

private func isInClass(_ code: Int, _ characterClass: Int) -> Bool {
  code >= 0 && code < 128 && (characterClasses[code] & characterClass) != 0
}

private func skipClass(_ units: [UInt16], _ index: Int, _ characterClass: Int) -> Int {
  var end = index
  while isInClass(syntaxCode(units, end), characterClass) { end += 1 }
  return end
}

private struct SyntaxLexerOperator {
  let spelling: String
  let text: String
  let units: [UInt16]
}

private func getOperatorPrefix(_ units: [UInt16], _ index: Int) -> Int {
  let first = syntaxCode(units, index)
  let second = syntaxCode(units, index + 1)
  return ((first < 0 ? 0 : first) << 16) | (second < 0 ? 0 : second)
}

private let singleOperators: [Int: SyntaxLexerOperator] = {
  var result: [Int: SyntaxLexerOperator] = [:]
  for (spelling, text) in syntaxOperatorSpellings {
    let spellingUnits = syntaxUnits(spelling)
    if spellingUnits.count == 1 {
      result[Int(spellingUnits[0])] = SyntaxLexerOperator(
        spelling: spelling, text: text, units: spellingUnits)
    }
  }
  return result
}()

private let longOperators: [Int: [SyntaxLexerOperator]] = {
  var result: [Int: [SyntaxLexerOperator]] = [:]
  for (spelling, text) in syntaxOperatorSpellings {
    let spellingUnits = syntaxUnits(spelling)
    if spellingUnits.count == 1 { continue }
    let prefix = getOperatorPrefix(spellingUnits, 0)
    var candidates = result[prefix] ?? []
    candidates.append(
      SyntaxLexerOperator(spelling: spelling, text: text, units: spellingUnits))
    result[prefix] = candidates
  }
  for (prefix, candidates) in result {
    result[prefix] = candidates.enumerated().sorted { left, right in
      if left.element.units.count == right.element.units.count {
        return left.offset < right.offset
      }
      return left.element.units.count > right.element.units.count
    }.map(\.element)
  }
  return result
}()

private func matchOperator(_ units: [UInt16], _ index: Int) -> SyntaxLexerOperator? {
  if let candidates = longOperators[getOperatorPrefix(units, index)] {
    for candidate in candidates {
      if candidate.units.count == 2 || syntaxStartsWith(units, candidate.spelling, index) {
        return candidate
      }
    }
  }
  let code = syntaxCode(units, index)
  return code >= 0 ? singleOperators[code] : nil
}

private let unicodeNames: Set<String> = ["ℕ", "ℤ", "ℝ"]

func syntaxSkipWhile(
  _ source: String, _ index: Int, _ isMatch: (Character) -> Bool
) -> Int {
  let characters = Array(source)
  var end = index
  while end < characters.count && isMatch(characters[end]) { end += 1 }
  return end
}

private func matchStep(_ units: [UInt16], _ index: Int, _ isTlapm: Bool) -> Int {
  let next = syntaxCode(units, index + 1)
  let isImplicit = next == 43 || next == 42
  let levelEnd = isImplicit ? index + 2 : skipClass(units, index + 1, digitClass)
  if levelEnd == index + 1 || syntaxCode(units, levelEnd) != 62 { return 0 }
  let isNamed = !isImplicit || !isTlapm
  let nameEnd = isNamed ? skipClass(units, levelEnd + 1, identifierClass) : levelEnd + 1
  let isDash =
    isNamed && nameEnd == levelEnd + 1
    && (syntaxCode(units, nameEnd) == 42 || syntaxCode(units, nameEnd) == 45)
  let start = isDash ? nameEnd + 1 : nameEnd
  var end = start
  while syntaxCode(units, end) == 46 { end += 1 }
  return end - index
}

func readAtAsIdentifier(_ token: SyntaxToken) -> SyntaxToken {
  if token.kind == .operatorToken && token.text == "@" {
    var result = token
    result.kind = .identifier
    return result
  }
  return token
}

private let stringEscapes: [String: String] = ["n": "\n", "t": "\t", "r": "\r", "f": "\u{0c}"]

private let basedNumberDigits: [String: Int] = [
  "b": binaryDigitClass, "o": octalDigitClass, "h": hexDigitClass,
]

private func matchBasedNumber(_ units: [UInt16], _ index: Int, _ isTlapm: Bool) -> Int {
  let baseCode = syntaxCode(units, index + 1)
  guard baseCode >= 0 else { return 0 }
  let base = String(UnicodeScalar(baseCode)!)
  guard let digits = basedNumberDigits[isTlapm ? base : base.lowercased()] else { return 0 }
  let end = skipClass(units, index + 2, digits)
  return end == index + 2 ? 0 : end - index
}

private func syntaxGetTabStop(_ column: Int) -> Int {
  column + 8 - (column % 8)
}

func syntaxGetEndOfFile(_ source: String) -> (line: Int, column: Int) {
  var lines: [Int] = []
  var columns: [Int] = []
  var line = 1
  var column = 0
  var isAfterCr = false
  var isAfterLf = false
  for scalar in source.unicodeScalars {
    let character = String(scalar)
    let unitCount = scalar.value > 0xFFFF ? 2 : 1
    for _ in 0..<unitCount {
      column += 1
      if isAfterLf {
        isAfterLf = false
        line += 1
        column = 1
      } else if isAfterCr {
        isAfterCr = false
        if character == "\n" {
          isAfterLf = true
        } else {
          line += 1
          column = 1
        }
      }
      if character == "\r" {
        isAfterCr = true
      } else if character == "\n" {
        isAfterLf = true
      } else if character == "\t" {
        column = syntaxGetTabStop(column - 1)
      }
      lines.append(line)
      columns.append(column)
    }
  }
  let index = source.utf16.count - 1
  if index < 0 { return (0, 0) }
  return (lines[index], columns[index])
}

private func syntaxJSONString(_ text: String) -> String {
  var result = "\""
  for scalar in text.unicodeScalars {
    switch scalar {
    case "\"": result += "\\\""
    case "\\": result += "\\\\"
    case "\n": result += "\\n"
    case "\r": result += "\\r"
    case "\t": result += "\\t"
    default:
      if scalar.value < 0x20 {
        result += String(format: "\\u%04x", scalar.value)
      } else {
        result.unicodeScalars.append(scalar)
      }
    }
  }
  return result + "\""
}

private final class SyntaxLexer {
  var tokens: [SyntaxToken] = []
  let units: [UInt16]
  var index: Int
  var line: Int
  var columnBase: Int
  var nextTab: Int

  init(units: [UInt16], index: Int, line: Int, lineStart: Int) {
    self.units = units
    self.index = index
    self.line = line
    columnBase = lineStart
    nextTab = syntaxIndexOf(units, codeTab, lineStart)
  }

  func getColumn() -> Int {
    while nextTab != -1 && nextTab <= index {
      let tab = nextTab
      if tab >= columnBase {
        columnBase = tab + 1 - syntaxGetTabStop(tab - columnBase)
      }
      nextTab = syntaxIndexOf(units, codeTab, max(tab + 1, columnBase))
    }
    return index - columnBase + 1
  }

  func pushToken(_ kind: SyntaxTokenKind, _ text: String, _ length: Int, _ spelling: String? = nil) {
    let column = getColumn()
    tokens.append(
      SyntaxToken(
        kind: kind, text: text, spelling: spelling, line: line, column: column,
        endColumn: column + length - 1))
    index += length
  }

  func advanceOver(_ length: Int) {
    for _ in 0..<length {
      let code = syntaxCode(units, index)
      if code == codeNewline
        || (code == codeReturn && syntaxCode(units, index + 1) != codeNewline)
      {
        line += 1
        columnBase = index + 1
      }
      index += 1
    }
  }

  func createError(_ message: String) -> SyntaxLexerError {
    let column = getColumn()
    return SyntaxLexerError(
      message: "\(message) at line \(line), column \(column)", reason: message, line: line,
      column: column, isEnd: index >= units.count)
  }
}

func scanTokens(_ input: String, _ isTlapm: Bool) throws -> [SyntaxToken] {
  let nsInput = input as NSString
  guard let headerMatch = MODULE_HEADER.firstMatch(
    in: input, range: NSRange(location: 0, length: nsInput.length))
  else {
    let end = syntaxGetEndOfFile(input)
    let reason = "Expected a module header such as ---- MODULE Name ----"
    throw SyntaxLexerError(
      message: "\(reason) at line \(end.line), column \(end.column)", reason: reason,
      line: end.line, column: end.column, isEnd: true)
  }
  let headerIndex = headerMatch.range.location
  let inputUnits = syntaxUnits(input)
  let tab = isTlapm ? syntaxIndexOf(inputUnits, codeTab, headerIndex) : -1
  let sourceUnits: [UInt16]
  if tab == -1 {
    sourceUnits = inputUnits
  } else {
    sourceUnits = Array(inputUnits[0..<tab])
  }
  let names = Set<String>()
  var prefixLineCount = 1
  var lastLineStart = 0
  var prefixIndex = 0
  while prefixIndex < headerIndex {
    let c = syntaxCode(sourceUnits, prefixIndex)
    if c == codeNewline {
      prefixLineCount += 1
      lastLineStart = prefixIndex + 1
    } else if c == codeReturn {
      if syntaxCode(sourceUnits, prefixIndex + 1) == codeNewline {
        prefixIndex += 1
      }
      prefixLineCount += 1
      lastLineStart = prefixIndex + 1
    }
    prefixIndex += 1
  }
  let prefixLastLength = headerIndex - lastLineStart
  let lexer = SyntaxLexer(
    units: sourceUnits, index: headerIndex, line: prefixLineCount,
    lineStart: headerIndex - prefixLastLength)
  var moduleDepth = 0

  scanLoop: while lexer.index < sourceUnits.count {
    let index = lexer.index
    let code = syntaxCode(sourceUnits, index)

    if code == codeSpace || code == codeTab {
      var end = index + 1
      while syntaxCode(sourceUnits, end) == codeSpace || syntaxCode(sourceUnits, end) == codeTab {
        end += 1
      }
      lexer.index = end
      continue
    }
    if code == codeNewline || code == codeReturn {
      lexer.advanceOver(1)
      continue
    }
    if code == codeBackslash {
      if syntaxCode(sourceUnits, index + 1) == codeStar {
        var end = index
        while end < sourceUnits.count && syntaxCode(sourceUnits, end) != codeNewline
          && syntaxCode(sourceUnits, end) != codeReturn
        {
          end += 1
        }
        lexer.index = end
        continue
      }
      let basedLength = matchBasedNumber(sourceUnits, index, isTlapm)
      if basedLength > 0 {
        let numeral = syntaxSubstring(sourceUnits, index, index + basedLength)
        let text =
          isTlapm ? String(parseBasedLiteral(numeral)?.0 ?? 0) : numeral
        lexer.pushToken(.number, text, basedLength)
        continue
      }
    }
    if code == codeOpenParen && syntaxCode(sourceUnits, index + 1) == codeStar {
      if isTlapm && syntaxCode(sourceUnits, index + 2) == 123 {
        lexer.pushToken(.operatorToken, "(*{", 3)
        continue
      }
      var depth = 0
      var unterminated = false
      repeat {
        var markIndex = lexer.index
        var mark: String? = nil
        while markIndex < sourceUnits.count {
          let c = syntaxCode(sourceUnits, markIndex)
          let next = syntaxCode(sourceUnits, markIndex + 1)
          if c == codeOpenParen && next == codeStar {
            mark = "(*"
            markIndex += 2
            break
          }
          if c == codeStar && next == 41 {
            mark = "*)"
            markIndex += 2
            break
          }
          if c == codeNewline {
            mark = "\n"
            markIndex += 1
            break
          }
          if c == codeReturn {
            if next == codeNewline {
              mark = "\n"
              markIndex += 2
              break
            }
            mark = "\r"
            markIndex += 1
            break
          }
          markIndex += 1
        }
        guard let mark else {
          lexer.index = sourceUnits.count
          if lexer.index == tab { break scanLoop }
          unterminated = true
          break
        }
        lexer.index = markIndex
        if mark == "(*" {
          depth += 1
        } else if mark == "*)" {
          depth -= 1
        } else {
          lexer.line += 1
          lexer.columnBase = lexer.index
        }
      } while depth > 0
      if unterminated { throw lexer.createError("Unterminated comment") }
      continue
    }
    if code == codeDash && syntaxStartsWith(sourceUnits, "----", index) {
      var end = index
      while syntaxCode(sourceUnits, end) == codeDash { end += 1 }
      let length = end - index
      var keyword = index + length
      while syntaxCode(sourceUnits, keyword) == codeSpace { keyword += 1 }
      let isHeader = syntaxStartsWith(sourceUnits, "MODULE", keyword)
      let image = syntaxSubstring(
        sourceUnits, index, isHeader ? keyword + 6 : index + length)
      lexer.pushToken(
        .separator, "----", length, image == "----" ? nil : image)
      if !isHeader { continue }
      moduleDepth += 1
      lexer.advanceOver(keyword - lexer.index)
      lexer.pushToken(.keyword, "MODULE", 6)
      continue
    }
    if code == codeEquals && syntaxStartsWith(sourceUnits, "====", index) {
      var end = index
      while syntaxCode(sourceUnits, end) == codeEquals { end += 1 }
      let length = end - index
      lexer.pushToken(
        .moduleEnd, "====", length,
        length == 4 ? nil : syntaxSubstring(sourceUnits, index, index + length))
      moduleDepth -= 1
      if moduleDepth <= 0 { break }
      continue
    }
    if code == codeQuote {
      let startLine = lexer.line
      let column = lexer.getColumn()
      var characters: [String]? = isTlapm ? nil : []
      lexer.advanceOver(1)
      while syntaxCode(sourceUnits, lexer.index) != codeQuote {
        let next = syntaxCode(sourceUnits, lexer.index)
        if lexer.index >= sourceUnits.count || next == codeNewline || next == codeReturn {
          if lexer.index == tab { break scanLoop }
          throw lexer.createError("Unterminated string")
        }
        if next == codeBackslash {
          let escaped = syntaxCode(sourceUnits, lexer.index + 1)
          if characters == nil {
            let escapedChar = escaped >= 0 ? String(UnicodeScalar(escaped)!) : ""
            lexer.index += escapedChar == "\"" || escapedChar == "\\" ? 2 : 1
            continue
          }
          let escapedChar = escaped >= 0 ? String(UnicodeScalar(escaped)!) : ""
          if escaped < 0 || !"ntrf\\\"".contains(escapedChar) {
            throw lexer.createError("Invalid escape in string")
          }
          characters?.append(stringEscapes[escapedChar] ?? escapedChar)
          lexer.advanceOver(2)
          continue
        }
        var end = lexer.index + 1
        while end < sourceUnits.count {
          let inner = syntaxCode(sourceUnits, end)
          if inner == codeQuote || inner == codeBackslash || inner == codeNewline
            || inner == codeReturn
          {
            break
          }
          end += 1
        }
        if characters != nil {
          characters?.append(syntaxSubstring(sourceUnits, lexer.index, end))
        }
        lexer.index = end
      }
      lexer.advanceOver(1)
      lexer.tokens.append(
        SyntaxToken(
          kind: .string,
          text: characters?.joined() ?? syntaxSubstring(sourceUnits, index + 1, lexer.index - 1),
          spelling: nil, line: startLine, column: column,
          endColumn: lexer.getColumn() - 1))
      continue
    }
    if isInClass(code, identifierClass) {
      let firstLetter = skipClass(sourceUnits, index, digitClass | underscoreClass)
      if !isInClass(syntaxCode(sourceUnits, firstLetter), letterClass) {
        while lexer.index < firstLetter {
          let start = lexer.index
          if syntaxCode(sourceUnits, start) == codeUnderscore {
            lexer.pushToken(.operatorToken, "_", 1)
            continue
          }
          let end = skipClass(sourceUnits, start, digitClass)
          let fractionEnd =
            isTlapm && syntaxCode(sourceUnits, end) == codeDot
            ? skipClass(sourceUnits, end + 1, digitClass) : end
          let isDecimal = fractionEnd > end + 1
          let number = syntaxSubstring(
            sourceUnits, start, isDecimal ? fractionEnd : end)
          lexer.pushToken(isDecimal ? .decimal : .number, number, number.utf16.count)
        }
        continue
      }
      if syntaxStartsWith(sourceUnits, "WF_", index)
        || syntaxStartsWith(sourceUnits, "SF_", index)
      {
        lexer.pushToken(
          .keyword, syntaxSubstring(sourceUnits, index, index + 3), 3)
        continue
      }
      let wordEnd = skipClass(sourceUnits, firstLetter + 1, identifierClass)
      let word = syntaxSubstring(sourceUnits, index, wordEnd)
      let name = names.contains(word) ? word : word
      if !names.contains(word) {
        // The reference interns identifiers, but spelling is unchanged.
      }
      lexer.pushToken(
        syntaxKeywords.contains(word) ? .keyword : .identifier, name, word.utf16.count)
      continue
    }
    let characterCode = code
    let character =
      characterCode >= 0 ? String(UnicodeScalar(characterCode)!) : ""
    if isTlapm
      && (character == ";"
        || (character == "}" && syntaxStartsWith(sourceUnits, "}*)", index)))
    {
      let text = character == ";" ? ";" : "}*)"
      lexer.pushToken(.operatorToken, text, text.utf16.count)
      continue
    }
    if code >= 128 && unicodeNames.contains(character) {
      lexer.pushToken(.identifier, character, 1)
      continue
    }
    if code == codeLessThan {
      let stepLength = matchStep(sourceUnits, index, isTlapm)
      if stepLength > 0 {
        lexer.pushToken(
          .step, syntaxSubstring(sourceUnits, index, index + stepLength), stepLength)
        continue
      }
    }
    if let op = matchOperator(sourceUnits, index) {
      let spelling = op.spelling
      lexer.pushToken(
        .operatorToken, op.text, op.units.count,
        spelling == op.text ? nil : spelling)
      continue
    }
    throw lexer.createError("Unexpected character \(syntaxJSONString(character))")
  }

  let endColumn = lexer.getColumn()
  lexer.tokens.append(
    SyntaxToken(
      kind: .end, text: "", spelling: lexer.index == tab ? "\t" : nil,
      line: lexer.line, column: endColumn, endColumn: endColumn))
  return lexer.tokens
}

func tokenizeSyntax(_ source: String, isTlapm: Bool = false) throws -> [SyntaxToken] {
  guard !isTlapm, let cache = CheckSession.current.parsedSources else {
    return try scanTokens(source, isTlapm)
  }
  let key = Data(source.utf8)
  if let tokens = cache.tokens[key] ?? cache.standard?.tokens[key] { return tokens }
  let tokens = try scanTokens(source, false)
  if let standard = cache.standard, standard.sources.contains(key) {
    standard.tokens[key] = tokens
  } else {
    cache.tokens[key] = tokens
  }
  return tokens
}


extension SyntaxToken {
  var endLine: Int {
    line + text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 }
  }
}
