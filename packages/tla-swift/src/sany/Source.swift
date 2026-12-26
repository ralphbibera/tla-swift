struct SanyLocation {
  let file: String
  let beginLine: Int
  let beginColumn: Int
  let endLine: Int
  let endColumn: Int

  static let zero = SanyLocation(
    file: "--TLA+ BUILTINS--", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0)
}

struct SourcePosition {
  let line: Int
  let column: Int
}

struct SourceRange {
  let module: String
  let start: SourcePosition
  let end: SourcePosition
}

struct SourceFile {
  let name: String
  let source: String
  let tokens: [Token]
  let lineOffsets: [Int]
}

private let sourceOpeners: [String: String] = [
  "(": ")", "[": "]", "{": "}", "<<": ">>",
]

private func readAtAsIdentifier(_ token: Token) -> Token {
  guard token.kind == .symbol, token.text == "@" else { return token }
  return Token(
    kind: .identifier, text: token.text, line: token.line, column: token.column,
    endLine: token.endLine, endColumn: token.endColumn)
}

func createSourceFile(
  name: String, source: String, sourceTokens: [Token]? = nil
) throws -> SourceFile {
  let sourceTokens = try sourceTokens ?? Lexer.tokenize(source)
  let tokens = sourceTokens.filter { $0.kind != .endOfFile }.map(readAtAsIdentifier)
  let characters = Array(source)
  var lineOffsets = [0, 0]
  for index in 0..<characters.count {
    if characters[index] == "\n"
      || (characters[index] == "\r"
        && (index + 1 >= characters.count || characters[index + 1] != "\n"))
    {
      lineOffsets.append(index + 1)
    }
  }
  return SourceFile(name: name, source: source, tokens: tokens, lineOffsets: lineOffsets)
}

func isToken(_ file: SourceFile, _ index: Int, _ text: String) -> Bool {
  guard file.tokens.indices.contains(index) else { return false }
  return file.tokens[index].text == text && file.tokens[index].kind != .string
}

private func countTokensBefore(
  _ file: SourceFile, _ position: SourcePosition, isAtCounted: Bool
) -> Int {
  var low = 0
  var high = file.tokens.count
  while low < high {
    let middle = (low + high) / 2
    let token = file.tokens[middle]
    let isBefore =
      token.line < position.line
      || (token.line == position.line
        && (isAtCounted ? token.column <= position.column : token.column < position.column))
    if isBefore {
      low = middle + 1
    } else {
      high = middle
    }
  }
  return low
}

func getTokenIndex(_ file: SourceFile, _ position: SourcePosition) -> Int {
  min(countTokensBefore(file, position, isAtCounted: false), file.tokens.count - 1)
}

private func getEndTokenIndex(_ file: SourceFile, _ position: SourcePosition) -> Int {
  max(countTokensBefore(file, position, isAtCounted: true) - 1, 0)
}

func getMatchingIndex(_ file: SourceFile, _ openIndex: Int) -> Int {
  guard file.tokens.indices.contains(openIndex) else { return openIndex }
  let opener = file.tokens[openIndex].text
  guard let closer = sourceOpeners[opener] else { return openIndex }
  var depth = 0
  for index in openIndex..<file.tokens.count {
    if isToken(file, index, opener) {
      depth += 1
    } else if isToken(file, index, closer) {
      depth -= 1
      if depth == 0 { return index }
    }
  }
  return openIndex
}

struct TokenSpan {
  let start: Int
  let end: Int
}

func getRangeSpan(_ file: SourceFile, _ range: SourceRange) -> TokenSpan {
  TokenSpan(
    start: getTokenIndex(file, range.start),
    end: getEndTokenIndex(file, range.end))
}

func getExpressionSpan(_ file: SourceFile, _ range: SourceRange?) -> TokenSpan {
  guard let range else { return TokenSpan(start: 0, end: 0) }
  return getRangeSpan(file, range)
}

func getParenthesizedSpan(_ file: SourceFile, _ span: TokenSpan) -> TokenSpan {
  let start = span.start - 1
  let end = span.end + 1
  if isToken(file, start, "("), isToken(file, end, ")"),
    getMatchingIndex(file, start) == end
  {
    return getParenthesizedSpan(file, TokenSpan(start: start, end: end))
  }
  return span
}

func getArgumentSpan(_ file: SourceFile, _ span: TokenSpan) -> TokenSpan {
  let start = span.start - 1
  let end = span.end + 1
  let isParenthesized =
    isToken(file, start, "(") && getMatchingIndex(file, start) == end
    && (isToken(file, start - 1, "(") || isToken(file, start - 1, ","))
  return isParenthesized
    ? getArgumentSpan(file, TokenSpan(start: start, end: end)) : span
}

func getSpanLocation(_ file: SourceFile, _ span: TokenSpan) -> SanyLocation {
  SanyLocation(
    file: file.name,
    beginLine: file.tokens[span.start].line,
    beginColumn: file.tokens[span.start].column,
    endLine: file.tokens[span.end].line,
    endColumn: file.tokens[span.end].endColumn)
}

func getTokenLocation(_ file: SourceFile, _ index: Int) -> SanyLocation {
  getSpanLocation(file, TokenSpan(start: index, end: index))
}

private func sourceTabStop(_ column: Int) -> Int {
  column + 8 - (column % 8)
}

private func getOffset(_ file: SourceFile, _ line: Int, _ column: Int) -> Int {
  let characters = Array(file.source)
  var width = 0
  var offset = file.lineOffsets[min(line, file.lineOffsets.count - 1)]
  while offset < characters.count {
    width = characters[offset] == "\t" ? sourceTabStop(width) : width + 1
    if width >= column { return offset }
    offset += 1
  }
  return offset
}

func getTokenSource(_ file: SourceFile, _ index: Int) -> String {
  let token = file.tokens[index]
  let characters = Array(file.source)
  let start = getOffset(file, token.line, token.column)
  let end = min(getOffset(file, token.line, token.endColumn) + 1, characters.count)
  return String(characters[start..<max(start, end)])
}

func getPreComments(_ file: SourceFile, _ index: Int) -> [String] {
  let characters = Array(file.source)
  let token = file.tokens[index]
  let previous = index > 0 ? file.tokens[index - 1] : nil
  let start =
    previous.map { getOffset(file, $0.line, $0.endColumn) + 1 } ?? 0
  let end = getOffset(file, token.line, token.column)
  let gap = Array(characters[min(start, end)..<end])
  var comments: [String] = []
  var offset = 0
  func matches(_ text: String) -> Bool {
    let prefix = Array(text)
    guard offset + prefix.count <= gap.count else { return false }
    for (position, character) in prefix.enumerated()
    where gap[offset + position] != character {
      return false
    }
    return true
  }
  while offset < gap.count {
    if matches("\\*") {
      var lineEnd = offset
      while lineEnd < gap.count, gap[lineEnd] != "\n" { lineEnd += 1 }
      let end = lineEnd == gap.count ? gap.count : lineEnd + 1
      comments.append(String(gap[offset..<end]))
      offset = end
    } else if matches("(*") {
      var depth = 1
      var segmentStart = offset
      var end = offset + 2
      while depth > 0 && end < gap.count {
        if matches("(*") {
          depth += 1
          end += 2
          comments.append(String(gap[segmentStart..<end]))
          segmentStart = end
        } else if matches("*)") {
          depth -= 1
          end += 2
          comments.append(String(gap[segmentStart..<end]))
          segmentStart = end
        } else {
          end += 1
        }
        offset = end
      }
      if segmentStart < end { comments.append(String(gap[segmentStart..<end])) }
      offset = end
    } else {
      offset += 1
    }
  }
  return comments
}

func findNameTokens(
  _ file: SourceFile, _ start: Int, _ end: Int, _ names: [String]
) -> [Int] {
  var found: [Int] = []
  var index = start
  while index < end && found.count < names.count {
    let token = file.tokens[index]
    if token.kind == .identifier, token.text == names[found.count] {
      found.append(index)
    }
    index += 1
  }
  return found
}

func findToken(_ file: SourceFile, _ start: Int, _ end: Int, _ text: String) -> Int {
  if start <= end {
    for index in start...end where isToken(file, index, text) { return index }
  }
  return -1
}
