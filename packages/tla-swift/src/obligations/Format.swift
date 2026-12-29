/// tla-ts src/obligations/format.ts

import Foundation

enum BoxKind { case h, v, hv, hov, b, fits }

private enum FormatterToken {
  case text(String)
  case breakAt(width: Int, offset: Int)
  case begin(indent: Int, box: BoxKind)
  case end
  case newline
}

private final class QueueElement {
  var size: Int
  let token: FormatterToken
  let length: Int

  init(size: Int, token: FormatterToken, length: Int) {
    self.size = size
    self.token = token
    self.length = length
  }
}

private struct ScanElement {
  let leftTotal: Int
  let element: QueueElement
}

private struct FormatElement {
  let box: BoxKind
  let width: Int
}

private final class Formatter {
  var queue: [QueueElement]
  var queueStart: Int
  var scanStack: [ScanElement]
  var formatStack: [FormatElement]
  var margin: Int
  var maxIndent: Int
  var spaceLeft: Int
  var currentIndent: Int
  var isNewLine: Bool
  var leftTotal: Int
  var rightTotal: Int
  var depth: Int
  var output: String

  init(systemBox: QueueElement, maxIndent: Int) {
    self.queue = [systemBox]
    self.queueStart = 0
    self.scanStack = [getSentinel(), ScanElement(leftTotal: 1, element: systemBox)]
    self.formatStack = []
    self.margin = 78
    self.maxIndent = maxIndent
    self.spaceLeft = 78
    self.currentIndent = 0
    self.isNewLine = true
    self.leftTotal = 1
    self.rightTotal = 1
    self.depth = 1
    self.output = ""
  }
}

private let infinity = 1_000_000_010

private let unknown = -1

private func getLength(_ text: String) -> Int {
  text.utf8.count
}

private func getSentinel() -> ScanElement {
  ScanElement(leftTotal: -1, element: QueueElement(size: unknown, token: .text(""), length: 0))
}

private func createFormatter(_ maxIndent: Int) -> Formatter {
  let systemBox = QueueElement(size: unknown, token: .begin(indent: 0, box: .hov), length: 0)
  return Formatter(systemBox: systemBox, maxIndent: maxIndent)
}

private func enqueue(_ formatter: Formatter, _ element: QueueElement) {
  formatter.rightTotal += element.length
  formatter.queue.append(element)
}

private func getSpaces(_ n: Int) -> String {
  n <= 0 ? "" : String(repeating: " ", count: n)
}

private func breakNewLine(_ formatter: Formatter, _ offset: Int, _ width: Int) {
  formatter.output += "\n"
  formatter.isNewLine = true
  formatter.currentIndent = min(formatter.maxIndent, formatter.margin - width + offset)
  formatter.spaceLeft = formatter.margin - formatter.currentIndent
  if formatter.currentIndent > 0 { formatter.output += getSpaces(formatter.currentIndent) }
}

private func breakSameLine(_ formatter: Formatter, _ width: Int) {
  formatter.spaceLeft -= width
  if width > 0 { formatter.output += getSpaces(width) }
}

private func forceBreakLine(_ formatter: Formatter) {
  guard let top = formatter.formatStack.last else {
    formatter.output += "\n"
    return
  }
  if top.width > formatter.spaceLeft && top.box != .fits && top.box != .h {
    breakNewLine(formatter, 0, top.width)
  }
}

private func formatToken(_ formatter: Formatter, _ size: Int, _ token: FormatterToken) {
  switch token {
  case .text(let text):
    formatter.spaceLeft -= size
    formatter.output += text
    formatter.isNewLine = false
    return
  case .begin(let indent, let box):
    if formatter.margin - formatter.spaceLeft > formatter.maxIndent { forceBreakLine(formatter) }
    let width = formatter.spaceLeft - indent
    let kept = (box == .v || size > formatter.spaceLeft) ? box : .fits
    formatter.formatStack.append(FormatElement(box: kept, width: width))
    return
  case .end:
    _ = formatter.formatStack.popLast()
    return
  case .newline:
    if let top = formatter.formatStack.last {
      breakNewLine(formatter, 0, top.width)
    } else {
      formatter.output += "\n"
    }
    return
  case .breakAt(width: let tokenWidth, offset: let tokenOffset):
    guard let top = formatter.formatStack.last else { return }
    let width = top.width
    switch top.box {
    case .hov:
      if size > formatter.spaceLeft {
        breakNewLine(formatter, tokenOffset, width)
      } else {
        breakSameLine(formatter, tokenWidth)
      }
      return
    case .b:
      if formatter.isNewLine {
        breakSameLine(formatter, tokenWidth)
      } else if size > formatter.spaceLeft {
        breakNewLine(formatter, tokenOffset, width)
      } else if formatter.currentIndent > formatter.margin - width + tokenOffset {
        breakNewLine(formatter, tokenOffset, width)
      } else {
        breakSameLine(formatter, tokenWidth)
      }
      return
    case .hv, .v:
      breakNewLine(formatter, tokenOffset, width)
      return
    case .fits, .h:
      breakSameLine(formatter, tokenWidth)
      return
    }
  }
}

private func advanceLeft(_ formatter: Formatter) {
  while formatter.queueStart < formatter.queue.count {
    let element = formatter.queue[formatter.queueStart]
    let isKnown = element.size >= 0
    if !isKnown && formatter.rightTotal - formatter.leftTotal < formatter.spaceLeft { return }
    formatter.queueStart += 1
    formatToken(formatter, isKnown ? element.size : infinity, element.token)
    formatter.leftTotal += element.length
  }
  formatter.queue.removeAll(keepingCapacity: true)
  formatter.queueStart = 0
}

private func enqueueAdvance(_ formatter: Formatter, _ element: QueueElement) {
  enqueue(formatter, element)
  advanceLeft(formatter)
}

private func setSize(_ formatter: Formatter, _ isBreak: Bool) {
  guard let top = formatter.scanStack.last else { return }
  if top.leftTotal < formatter.leftTotal {
    formatter.scanStack = [getSentinel()]
    return
  }
  let matches: Bool
  switch top.element.token {
  case .breakAt:
    matches = isBreak
  case .begin:
    matches = !isBreak
  default:
    matches = false
  }
  if matches {
    top.element.size = formatter.rightTotal + top.element.size
    _ = formatter.scanStack.popLast()
  }
}

private func scanPush(_ formatter: Formatter, _ isBreak: Bool, _ element: QueueElement) {
  enqueue(formatter, element)
  if isBreak { setSize(formatter, true) }
  formatter.scanStack.append(ScanElement(leftTotal: formatter.rightTotal, element: element))
}

private func openBox(_ formatter: Formatter, _ box: BoxKind, _ indent: Int) {
  formatter.depth += 1
  let element = QueueElement(
    size: -formatter.rightTotal, token: .begin(indent: indent, box: box), length: 0)
  scanPush(formatter, false, element)
}

private func closeBox(_ formatter: Formatter) {
  if formatter.depth <= 1 { return }
  enqueue(formatter, QueueElement(size: 0, token: .end, length: 0))
  setSize(formatter, true)
  setSize(formatter, false)
  formatter.depth -= 1
}

private func printAs(_ formatter: Formatter, _ size: Int, _ text: String) {
  enqueueAdvance(formatter, QueueElement(size: size, token: .text(text), length: size))
}

private func printBreak(_ formatter: Formatter, _ width: Int, _ offset: Int) {
  let element = QueueElement(
    size: -formatter.rightTotal, token: .breakAt(width: width, offset: offset), length: width)
  scanPush(formatter, true, element)
}

private func forceNewline(_ formatter: Formatter) {
  enqueueAdvance(formatter, QueueElement(size: 0, token: .newline, length: 0))
}

private func flush(_ formatter: Formatter) -> String {
  while formatter.depth > 1 { closeBox(formatter) }
  formatter.rightTotal = infinity
  advanceLeft(formatter)
  return formatter.output
}

private func flushNewline(_ formatter: Formatter) {
  while formatter.depth > 1 { closeBox(formatter) }
  formatter.rightTotal = infinity
  advanceLeft(formatter)
  formatter.output += "\n"
  let systemBox = QueueElement(size: unknown, token: .begin(indent: 0, box: .hov), length: 0)
  formatter.queue = [systemBox]
  formatter.queueStart = 0
  formatter.scanStack = [getSentinel(), ScanElement(leftTotal: 1, element: systemBox)]
  formatter.formatStack = []
  formatter.spaceLeft = 78
  formatter.currentIndent = 0
  formatter.isNewLine = true
  formatter.leftTotal = 1
  formatter.rightTotal = 1
  formatter.depth = 1
}

enum FormatCommand {
  case open(box: BoxKind, indent: Int)
  case close
  case text(String, size: Int)
  case breakAt(width: Int, offset: Int)
  case newline, flush
}

enum DocEntry {
  case command(FormatCommand)
  case doc([DocEntry])
}

typealias Doc = [DocEntry]

protocol FormatArgument {}

extension String: FormatArgument {}

extension Array: FormatArgument where Element == DocEntry {}

private let boxKinds: [String: BoxKind] = ["h": .h, "v": .v, "hv": .hv, "hov": .hov, "b": .b]

private func getText(_ value: String) -> FormatCommand {
  .text(value, size: getLength(value))
}

func text(_ value: String) -> Doc {
  value.isEmpty ? [] : [.command(getText(value))]
}

private let space: FormatCommand = .breakAt(width: 1, offset: 0)

private let cut: FormatCommand = .breakAt(width: 0, offset: 0)

private let close: FormatCommand = .close

private let newline: FormatCommand = .newline

private let flushCommand: FormatCommand = .flush

private let openB0: FormatCommand = .open(box: .b, indent: 0)

let commaSpace: Doc = [.command(getText(",")), .command(space)]

private func parseOpen(_ directive: String) -> FormatCommand {
  let units = Array(directive.utf8)
  let split = units.firstIndex(where: { $0 >= 48 && $0 <= 57 }) ?? units.count
  let name = String(decoding: units[..<split], as: UTF8.self)
  let number = Int(String(decoding: units[split...], as: UTF8.self)) ?? 0
  return .open(box: boxKinds[name] ?? .h, indent: number)
}

private enum CompiledPart {
  case command(FormatCommand)
  case argument
  case sizedArgument(size: Int)
}

// Guarded by lock for concurrent formatting across prover tasks.
private final class CompiledPatternCache: @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [String: [CompiledPart]] = [:]

  func get(_ pattern: String) -> [CompiledPart]? {
    lock.lock()
    defer { lock.unlock() }
    return entries[pattern]
  }

  func set(_ pattern: String, _ parts: [CompiledPart]) {
    lock.lock()
    defer { lock.unlock() }
    if entries.count < 512 { entries[pattern] = parts }
  }
}

private let compiledPatterns = CompiledPatternCache()

private func compilePattern(_ pattern: String) -> [CompiledPart] {
  let units = Array(pattern.utf8)
  var parts: [CompiledPart] = []
  var textStart = -1
  func flushText(_ end: Int) {
    if textStart == -1 { return }
    if end > textStart {
      parts.append(.command(getText(String(decoding: units[textStart..<end], as: UTF8.self))))
    }
    textStart = -1
  }
  var index = 0
  while index < units.count {
    let code = units[index]
    if code == 37 {
      flushText(index)
      parts.append(.argument)
      index += 1
      index += 1
      continue
    }
    if code != 64 {
      if textStart == -1 { textStart = index }
      index += 1
      continue
    }
    flushText(index)
    let next = index + 1 < units.count ? units[index + 1] : 0
    switch next {
    case 91:
      let next2 = index + 2 < units.count ? units[index + 2] : 0
      if next2 != 60 {
        parts.append(.command(openB0))
        index += 1
      } else {
        let end = units[index...].firstIndex(of: 62) ?? -1
        parts.append(.command(parseOpen(String(decoding: units[(index + 3)..<end], as: UTF8.self))))
        index = end
      }
    case 93:
      parts.append(.command(close))
      index += 1
    case 32:
      parts.append(.command(space))
      index += 1
    case 44:
      parts.append(.command(cut))
      index += 1
    case 10:
      parts.append(.command(newline))
      index += 1
    case 46:
      parts.append(.command(flushCommand))
      index += 1
    case 59:
      let end = units[index...].firstIndex(of: 62) ?? -1
      let values = String(decoding: units[(index + 3)..<end], as: UTF8.self).split(
        separator: " ", omittingEmptySubsequences: false)
      parts.append(.command(.breakAt(width: Int(values[0]) ?? 0, offset: Int(values[1]) ?? 0)))
      index = end
    case 60:
      let end = units[index...].firstIndex(of: 62) ?? -1
      parts.append(
        .sizedArgument(size: Int(String(decoding: units[(index + 2)..<end], as: UTF8.self)) ?? 0))
      index = end + 2
    default:
      break
    }
    index += 1
  }
  flushText(units.count)
  return parts
}

func format(_ pattern: String, _ args: any FormatArgument...) -> Doc {
  let parts: [CompiledPart]
  if let cached = compiledPatterns.get(pattern) {
    parts = cached
  } else {
    let compiled = compilePattern(pattern)
    compiledPatterns.set(pattern, compiled)
    parts = compiled
  }
  if args.isEmpty {
    return parts.compactMap { part -> DocEntry? in
      if case .command(let command) = part { return .command(command) }
      return nil
    }
  }
  var doc: Doc = []
  var argumentIndex = 0
  for part in parts {
    if case .argument = part {
      let argument = args[argumentIndex]
      argumentIndex += 1
      if let string = argument as? String {
        if string != "" { doc.append(.command(getText(string))) }
      } else if let inner = argument as? Doc {
        doc.append(.doc(inner))
      }
    } else if case .sizedArgument(size: let size) = part {
      let argument = args[argumentIndex]
      argumentIndex += 1
      let string = argument as? String ?? ""
      doc.append(.command(.text(string, size: size)))
    } else if case .command(let command) = part {
      doc.append(.command(command))
    }
  }
  return doc
}

func formatDelimited<Item>(
  _ items: [Item], _ formatItem: (Item) throws -> Doc, _ separator: Doc = commaSpace
) rethrows -> Doc {
  let len = items.count
  if len == 0 { return [] }
  if len == 1 { return [.doc(try formatItem(items[0]))] }
  var out: Doc = [.doc(try formatItem(items[0]))]
  for index in 1..<len {
    out.append(.doc(separator))
    out.append(.doc(try formatItem(items[index])))
  }
  return out
}

private func renderInto(_ formatter: Formatter, _ doc: Doc) {
  for entry in doc {
    switch entry {
    case .doc(let inner):
      renderInto(formatter, inner)
    case .command(let command):
      switch command {
      case .open(let box, let indent):
        openBox(formatter, box, indent)
      case .close:
        closeBox(formatter)
      case .text(let text, let size):
        printAs(formatter, size, text)
      case .breakAt(let width, let offset):
        printBreak(formatter, width, offset)
      case .newline:
        forceNewline(formatter)
      case .flush:
        flushNewline(formatter)
      }
    }
  }
}

func renderDoc(_ doc: Doc, _ maxIndent: Int = 68) -> String {
  let formatter = createFormatter(maxIndent)
  renderInto(formatter, doc)
  return flush(formatter)
}
