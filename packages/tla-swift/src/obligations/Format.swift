enum FormatBoxKind: String { case h, v, hv, hov, b, fits }

private enum FormatToken {
  case text(String)
  case lineBreak(width: Int, offset: Int)
  case begin(indent: Int, box: FormatBoxKind)
  case end
  case newline
}

private final class FormatQueueElement {
  var size: Int
  let token: FormatToken
  let length: Int

  init(size: Int, token: FormatToken, length: Int) {
    self.size = size
    self.token = token
    self.length = length
  }
}

private struct FormatScanElement {
  let leftTotal: Int
  var element: FormatQueueElement
}

private struct FormatElement {
  let box: FormatBoxKind
  let width: Int
}

private struct Formatter {
  var queue: [FormatQueueElement]
  var queueStart: Int
  var scanStack: [FormatScanElement]
  var formatStack: [FormatElement]
  let margin: Int
  let maxIndent: Int
  var spaceLeft: Int
  var currentIndent: Int
  var isNewLine: Bool
  var leftTotal: Int
  var rightTotal: Int
  var depth: Int
  var output: [String]
}

let formatInfinity = 1000000010
private let formatUnknown = -1

private func formatLength(_ text: String) -> Int {
  for scalar in text.unicodeScalars where scalar.value > 0x7f {
    return text.utf8.count
  }
  return text.count
}

private func formatSentinel() -> FormatScanElement {
  FormatScanElement(
    leftTotal: -1,
    element: FormatQueueElement(size: formatUnknown, token: .text(""), length: 0))
}

private func createFormatter(_ maxIndent: Int) -> Formatter {
  let systemBox = FormatQueueElement(
    size: formatUnknown, token: .begin(indent: 0, box: .hov), length: 0)
  return Formatter(
    queue: [systemBox], queueStart: 0,
    scanStack: [formatSentinel(), FormatScanElement(leftTotal: 1, element: systemBox)],
    formatStack: [], margin: 78, maxIndent: maxIndent, spaceLeft: 78, currentIndent: 0,
    isNewLine: true, leftTotal: 1, rightTotal: 1, depth: 1, output: [])
}

private func formatSpaces(_ count: Int) -> String {
  count <= 0 ? "" : String(repeating: " ", count: count)
}

private func breakNewLine(_ formatter: inout Formatter, _ offset: Int, _ width: Int) {
  formatter.output.append("\n")
  formatter.isNewLine = true
  formatter.currentIndent = min(formatter.maxIndent, formatter.margin - width + offset)
  formatter.spaceLeft = formatter.margin - formatter.currentIndent
  if formatter.currentIndent > 0 {
    formatter.output.append(formatSpaces(formatter.currentIndent))
  }
}

private func breakSameLine(_ formatter: inout Formatter, _ width: Int) {
  formatter.spaceLeft -= width
  if width > 0 { formatter.output.append(formatSpaces(width)) }
}

private func forceBreakLine(_ formatter: inout Formatter) {
  guard let top = formatter.formatStack.last else {
    formatter.output.append("\n")
    return
  }
  if top.width > formatter.spaceLeft && top.box != .fits && top.box != .h {
    breakNewLine(&formatter, 0, top.width)
  }
}

private func formatToken(_ formatter: inout Formatter, _ size: Int, _ token: FormatToken) {
  switch token {
  case .text(let text):
    formatter.spaceLeft -= size
    formatter.output.append(text)
    formatter.isNewLine = false
  case .begin(let indent, let boxKind):
    if formatter.margin - formatter.spaceLeft > formatter.maxIndent { forceBreakLine(&formatter) }
    let width = formatter.spaceLeft - indent
    let box: FormatBoxKind = boxKind == .v || size > formatter.spaceLeft ? boxKind : .fits
    formatter.formatStack.append(FormatElement(box: box, width: width))
  case .end:
    _ = formatter.formatStack.popLast()
  case .newline:
    if let top = formatter.formatStack.last {
      breakNewLine(&formatter, 0, top.width)
    } else {
      formatter.output.append("\n")
    }
  case .lineBreak(let width, let offset):
    guard let top = formatter.formatStack.last else { return }
    let boxWidth = top.width
    switch top.box {
    case .hov:
      if size > formatter.spaceLeft {
        breakNewLine(&formatter, offset, boxWidth)
      } else {
        breakSameLine(&formatter, width)
      }
    case .b:
      if formatter.isNewLine {
        breakSameLine(&formatter, width)
      } else if size > formatter.spaceLeft {
        breakNewLine(&formatter, offset, boxWidth)
      } else if formatter.currentIndent > formatter.margin - boxWidth + offset {
        breakNewLine(&formatter, offset, boxWidth)
      } else {
        breakSameLine(&formatter, width)
      }
    case .hv, .v:
      breakNewLine(&formatter, offset, boxWidth)
    case .fits, .h:
      breakSameLine(&formatter, width)
    }
  }
}

private func advanceLeft(_ formatter: inout Formatter) {
  while formatter.queueStart < formatter.queue.count {
    let element = formatter.queue[formatter.queueStart]
    let isKnown = element.size >= 0
    if !isKnown && formatter.rightTotal - formatter.leftTotal < formatter.spaceLeft { return }
    formatter.queueStart += 1
    formatToken(&formatter, isKnown ? element.size : formatInfinity, element.token)
    formatter.leftTotal += element.length
  }
  formatter.queue.removeAll()
  formatter.queueStart = 0
}

private func enqueue(_ formatter: inout Formatter, _ element: FormatQueueElement) {
  formatter.rightTotal += element.length
  formatter.queue.append(element)
}

private func enqueueAdvance(_ formatter: inout Formatter, _ element: FormatQueueElement) {
  enqueue(&formatter, element)
  advanceLeft(&formatter)
}

private func setSize(_ formatter: inout Formatter, isBreak: Bool) {
  guard let index = formatter.scanStack.indices.last else { return }
  var top = formatter.scanStack[index]
  if top.leftTotal < formatter.leftTotal {
    formatter.scanStack = [formatSentinel()]
    return
  }
  let matches: Bool
  if case .lineBreak = top.element.token {
    matches = isBreak
  } else if case .begin = top.element.token {
    matches = !isBreak
  } else {
    matches = false
  }
  if matches {
    top.element.size = formatter.rightTotal + top.element.size
    formatter.scanStack[index] = top
    _ = formatter.scanStack.popLast()
  }
}

private func scanPush(_ formatter: inout Formatter, isBreak: Bool, _ element: FormatQueueElement) {
  enqueue(&formatter, element)
  if isBreak { setSize(&formatter, isBreak: true) }
  formatter.scanStack.append(
    FormatScanElement(leftTotal: formatter.rightTotal, element: element))
}

private func openBox(_ formatter: inout Formatter, _ box: FormatBoxKind, _ indent: Int) {
  formatter.depth += 1
  scanPush(
    &formatter, isBreak: false,
    FormatQueueElement(
      size: -formatter.rightTotal, token: .begin(indent: indent, box: box), length: 0))
}

private func closeBox(_ formatter: inout Formatter) {
  if formatter.depth <= 1 { return }
  enqueue(&formatter, FormatQueueElement(size: 0, token: .end, length: 0))
  setSize(&formatter, isBreak: true)
  setSize(&formatter, isBreak: false)
  formatter.depth -= 1
}

private func printAs(_ formatter: inout Formatter, _ size: Int, _ text: String) {
  enqueueAdvance(
    &formatter, FormatQueueElement(size: size, token: .text(text), length: size))
}

private func printBreak(_ formatter: inout Formatter, _ width: Int, _ offset: Int) {
  scanPush(
    &formatter, isBreak: true,
    FormatQueueElement(
      size: -formatter.rightTotal, token: .lineBreak(width: width, offset: offset),
      length: width))
}

private func forceNewline(_ formatter: inout Formatter) {
  enqueueAdvance(&formatter, FormatQueueElement(size: 0, token: .newline, length: 0))
}

private func flushFormatter(_ formatter: inout Formatter) -> String {
  while formatter.depth > 1 { closeBox(&formatter) }
  formatter.rightTotal = formatInfinity
  advanceLeft(&formatter)
  return formatter.output.joined()
}

private func flushNewline(_ formatter: inout Formatter) {
  while formatter.depth > 1 { closeBox(&formatter) }
  formatter.rightTotal = formatInfinity
  advanceLeft(&formatter)
  formatter.output.append("\n")
  let systemBox = FormatQueueElement(
    size: formatUnknown, token: .begin(indent: 0, box: .hov), length: 0)
  formatter.queue = [systemBox]
  formatter.queueStart = 0
  formatter.scanStack = [
    formatSentinel(), FormatScanElement(leftTotal: 1, element: systemBox),
  ]
  formatter.formatStack = []
  formatter.spaceLeft = 78
  formatter.currentIndent = 0
  formatter.isNewLine = true
  formatter.leftTotal = 1
  formatter.rightTotal = 1
  formatter.depth = 1
}

enum FormatCommand {
  case open(FormatBoxKind, Int)
  case close
  case text(String, Int)
  case lineBreak(Int, Int)
  case newline
  case flush
}

indirect enum Doc {
  case command(FormatCommand)
  case group([Doc])
}

protocol FormatValue {
  var formatDoc: Doc { get }
}

extension String: FormatValue {
  var formatDoc: Doc { text(self) }
}

extension Doc: FormatValue {
  var formatDoc: Doc { self }
}

func text(_ value: String) -> Doc {
  value.isEmpty ? .group([]) : getTextDoc(value)
}

private func getTextDoc(_ value: String) -> Doc {
  .command(.text(value, formatLength(value)))
}

let formatSpace = FormatCommand.lineBreak(1, 0)
let formatCut = FormatCommand.lineBreak(0, 0)
let formatCommaSpace: Doc = .group([getTextDoc(","), .command(formatSpace)])
private let openB0 = FormatCommand.open(.b, 0)

private func parseOpen(_ directive: String) -> FormatCommand {
  let characters = Array(directive)
  var split = 0
  while split < characters.count && !characters[split].isNumber { split += 1 }
  let boxName = String(characters[..<split])
  let box = FormatBoxKind(rawValue: boxName) ?? .b
  let number = split < characters.count ? Int(String(characters[split...])) ?? 0 : 0
  return .open(box, number)
}

private enum CompiledPart {
  case command(FormatCommand)
  case argument
  case sizedArgument(Int)
}

private var compiledPatterns: [String: [CompiledPart]] = [:]

private func compilePattern(_ pattern: String) -> [CompiledPart] {
  var parts: [CompiledPart] = []
  let characters = Array(pattern)
  var textStart = -1
  func flushText(_ end: Int) {
    if textStart == -1 { return }
    if end > textStart {
      parts.append(.command(.text(String(characters[textStart..<end]), 0)))
      if case .command(.text(let value, _)) = parts[parts.count - 1] {
        parts[parts.count - 1] = .command(.text(value, formatLength(value)))
      }
    }
    textStart = -1
  }
  var index = 0
  while index < characters.count {
    let character = characters[index]
    if character == "%" {
      flushText(index)
      parts.append(.argument)
      index += 2
      continue
    }
    if character != "@" {
      if textStart == -1 { textStart = index }
      index += 1
      continue
    }
    flushText(index)
    let next = index + 1 < characters.count ? characters[index + 1] : "\0"
    switch next {
    case "[":
      if index + 2 >= characters.count || characters[index + 2] != "<" {
        parts.append(.command(openB0))
        index += 2
      } else {
        var end = index
        while end < characters.count && characters[end] != ">" { end += 1 }
        let directive = String(characters[(index + 3)..<min(end, characters.count)])
        parts.append(.command(parseOpen(directive)))
        index = end + 1
      }
    case "]":
      parts.append(.command(.close))
      index += 2
    case " ":
      parts.append(.command(formatSpace))
      index += 2
    case ",":
      parts.append(.command(formatCut))
      index += 2
    case "\n":
      parts.append(.command(.newline))
      index += 2
    case ".":
      parts.append(.command(.flush))
      index += 2
    case ";":
      var end = index
      while end < characters.count && characters[end] != ">" { end += 1 }
      let values = String(characters[(index + 3)..<min(end, characters.count)])
        .split(separator: " ").map { Int($0) ?? 0 }
      parts.append(.command(.lineBreak(values.first ?? 0, values.count > 1 ? values[1] : 0)))
      index = end + 1
    case "<":
      var end = index
      while end < characters.count && characters[end] != ">" { end += 1 }
      let size = Int(String(characters[(index + 2)..<min(end, characters.count)])) ?? 0
      parts.append(.sizedArgument(size))
      index = end + 1
    default:
      index += 1
    }
  }
  flushText(characters.count)
  return parts
}

func format(_ pattern: String, _ arguments: FormatValue...) -> Doc {
  format(pattern, arguments.map { $0.formatDoc })
}

func format(_ pattern: String, _ arguments: [Doc]) -> Doc {
  let parts: [CompiledPart]
  if let cached = compiledPatterns[pattern] {
    parts = cached
  } else {
    parts = compilePattern(pattern)
    if compiledPatterns.count < 512 { compiledPatterns[pattern] = parts }
  }
  if arguments.isEmpty {
    return .group(parts.map { part -> Doc in
      if case .command(let command) = part { return .command(command) }
      return .group([])
    })
  }
  var index = 0
  var result: [Doc] = []
  for part in parts {
    switch part {
    case .argument:
      if index < arguments.count {
        let argument = arguments[index]
        index += 1
        switch argument {
        case .group(let items) where items.count == 1:
          result.append(contentsOf: items)
        default:
          result.append(argument)
        }
      }
    case .sizedArgument(let size):
      if index < arguments.count {
        result.append(.command(.text("", size)))
        index += 1
      }
    case .command(let command):
      result.append(.command(command))
    }
  }
  return .group(result)
}

func formatDelimited<Item>(
  _ items: [Item], _ formatItem: (Item) -> Doc, separator: Doc = formatCommaSpace
) -> Doc {
  if items.isEmpty { return .group([]) }
  if items.count == 1 { return formatItem(items[0]) }
  var output: [Doc] = [formatItem(items[0])]
  for index in 1..<items.count {
    output.append(separator)
    output.append(formatItem(items[index]))
  }
  return .group(output)
}

private func renderInto(_ formatter: inout Formatter, _ doc: Doc) {
  switch doc {
  case .group(let items):
    for item in items { renderInto(&formatter, item) }
  case .command(let command):
    switch command {
    case .open(let box, let indent): openBox(&formatter, box, indent)
    case .close: closeBox(&formatter)
    case .text(let value, let size): printAs(&formatter, size, value)
    case .lineBreak(let width, let offset): printBreak(&formatter, width, offset)
    case .newline: forceNewline(&formatter)
    case .flush: flushNewline(&formatter)
    }
  }
}

func renderDoc(_ doc: Doc, maxIndent: Int = 68) -> String {
  var formatter = createFormatter(maxIndent)
  renderInto(&formatter, doc)
  return flushFormatter(&formatter)
}
