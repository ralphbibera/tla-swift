/// tla-ts src/pretty-print.ts.
// TLC prints the original text whenever the parse fails.

extension UInt16 {
  fileprivate init(ascii scalar: Unicode.Scalar) { self = UInt16(scalar.value) }
}

private enum PrintedKind {
  case constant, set, sequence, record, recordPair, function, subset, functionPair
}

private final class PrintedNode {
  let kind: PrintedKind
  var first: Int
  var last: Int
  var children: [PrintedNode] = []

  init(_ kind: PrintedKind, _ first: Int, _ last: Int) {
    self.kind = kind
    self.first = first
    self.last = last
  }
}

private struct Delimiters {
  let open: String
  let close: String
  let pad: String
  let separator: String
  let divider: String
  let dividerPad: String
}

/// What resume returns: undefined, PARSED or a node to parse next.
private enum ParseStep {
  case failed
  case parsed
  case node(PrintedNode)
}

private struct FormatFrame {
  let node: PrintedNode
  let columnWidth: Int
  let trailerWidth: Int
  let leftPad: String
}

private enum PrintedPart {
  case text(String)
  case frame(FormatFrame)
}

private let width = 80

private let maximumRecursionDepth = 1000

private func getDelimiters(_ kind: PrintedKind) -> Delimiters {
  switch kind {
  case .set:
    return Delimiters(
      open: "{ ", close: " }", pad: "  ", separator: ",", divider: "", dividerPad: "")
  case .sequence:
    return Delimiters(
      open: "<< ", close: " >>", pad: "   ", separator: ",", divider: "", dividerPad: "")
  case .subset:
    return Delimiters(
      open: "SUBSET ", close: " ", pad: " ", separator: ",", divider: "", dividerPad: "")
  case .function:
    return Delimiters(
      open: "( ", close: " )", pad: "  ", separator: " @@", divider: " :>", dividerPad: "    ")
  case .record:
    return Delimiters(
      open: "[ ", close: " ]", pad: "  ", separator: ",", divider: " |->", dividerPad: "    ")
  default:
    preconditionFailure("a pair or constant has no delimiters")
  }
}

private func isWhitespace(_ character: UInt16?) -> Bool {
  guard let character else { return false }
  let code = character
  return (code >= 0x09 && code <= 0x0d) || (code >= 0x1c && code <= 0x20)
    || code == 0x1680 || (code >= 0x2000 && code <= 0x200a && code != 0x2007)
    || code == 0x2028 || code == 0x2029 || code == 0x205f || code == 0x3000
}

private func isDigit(_ character: UInt16?) -> Bool {
  guard let character, let scalar = Unicode.Scalar(character) else { return false }
  return scalar.properties.generalCategory == .decimalNumber
}

private func isLetterOrDigit(_ character: UInt16?) -> Bool {
  guard let character, let scalar = Unicode.Scalar(character) else { return false }
  switch scalar.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
    .decimalNumber:
    return true
  default:
    return false
  }
}

private func isComposite(_ node: PrintedNode) -> Bool {
  node.kind != .constant
}

// TLC's parser takes any character after the < that opens a sequence and after the > that closes one.
private func isAfterBracket(_ text: [UInt16], _ index: Int) -> Bool {
  var first = index
  while getCharacter(text, first - 1) == UInt16(ascii: "<") { first -= 1 }
  return getCharacter(text, first - 1) == UInt16(ascii: ">")
    || (index - first) % 2 == 1
}

// TLC's parser fails at an underscore outside a string, since its identifiers have only letters and digits.
private func hasUnparsedUnderscore(_ text: [UInt16]) -> Bool {
  var underscore = findIndex(text, UInt16(ascii: "_"), 0)
  var start = 0
  while underscore != -1 {
    let quote = findIndex(text, UInt16(ascii: "\""), start)
    if quote == -1 || underscore < quote {
      return !isAfterBracket(text, underscore)
    }
    if isAfterBracket(text, quote) { return false }
    start = findIndex(text, UInt16(ascii: "\""), quote + 1) + 1
    if start == 0 { return true }
    if underscore < start { underscore = findIndex(text, UInt16(ascii: "_"), start) }
  }
  return false
}

private func startsWith(_ text: [UInt16], _ part: String, _ index: Int) -> Bool {
  let units = Array(part.utf16)
  if index < 0 || index + units.count > text.count { return false }
  for offset in 0..<units.count where text[index + offset] != units[offset] { return false }
  return true
}

private func getCharacter(_ text: [UInt16], _ index: Int) -> UInt16? {
  if index < 0 || index >= text.count { return nil }
  return text[index]
}

private func findIndex(_ text: [UInt16], _ character: UInt16, _ start: Int) -> Int {
  var index = start
  while index < text.count {
    if text[index] == character { return index }
    index += 1
  }
  return -1
}

private func skipWhile(_ text: [UInt16], _ index: Int, _ isMatch: (UInt16?) -> Bool) -> Int {
  var end = index
  while end < text.count && isMatch(text[end]) { end += 1 }
  return end
}

private struct PrintedParser {
  let text: [UInt16]

  func skipWhitespace(_ index: Int) -> Int? {
    let end = skipWhile(text, index, isWhitespace)
    return getCharacter(text, end) == nil ? nil : end
  }

  func resumeItems(
    _ node: PrintedNode, _ item: PrintedNode?, _ close: UInt16, _ pairKind: PrintedKind?,
    _ separator: String
  ) -> ParseStep {
    if let item {
      node.children.append(item)
      let afterItem = skipWhitespace(item.last + 1)
      if afterItem == nil { return .failed }
      node.last =
        startsWith(text, separator, afterItem!) ? afterItem! + separator.utf16.count : afterItem!
    }
    let position = skipWhitespace(node.last)
    if position == nil { return .failed }
    if getCharacter(text, position!) != close {
      return pairKind == nil
        ? parseStep(position!) : .node(PrintedNode(pairKind!, position!, position!))
    }
    node.last = position!
    return .parsed
  }

  func resumePair(_ node: PrintedNode, _ part: PrintedNode?, _ divider: String) -> ParseStep {
    guard let part else { return parseStep(node.last) }
    if node.children.count == 1 {
      node.children = [node.children[0], part]
      node.last = part.last
      return .parsed
    }
    node.children = [part]
    let dividerIndex = skipWhitespace(part.last + 1)
    if dividerIndex == nil || !startsWith(text, divider, dividerIndex!) { return .failed }
    let rightIndex = skipWhitespace(dividerIndex! + divider.utf16.count)
    return rightIndex == nil ? .failed : parseStep(rightIndex!)
  }

  func resume(_ node: PrintedNode, _ child: PrintedNode?) -> ParseStep {
    switch node.kind {
    case .set:
      return resumeItems(node, child, UInt16(ascii: "}"), nil, ",")
    case .sequence:
      let step = resumeItems(node, child, UInt16(ascii: ">"), nil, ",")
      guard case .parsed = step else { return step }
      if node.last + 1 >= text.count { return .failed }
      node.last += 1
      return .parsed
    case .record:
      return resumeItems(node, child, UInt16(ascii: "]"), .recordPair, ",")
    case .recordPair:
      return resumePair(node, child, "|->")
    case .function:
      return resumeItems(node, child, UInt16(ascii: ")"), .functionPair, "@@")
    case .subset:
      if let child {
        node.children = [child]
        node.last = child.last
        return .parsed
      }
      let elementIndex = skipWhitespace(node.last)
      return elementIndex == nil ? .failed : parseStep(elementIndex!)
    case .functionPair:
      return resumePair(node, child, ":>")
    default:
      return .failed
    }
  }

  func parseInterval(_ first: Int) -> PrintedNode? {
    let lowEnd = skipWhile(text, first, isDigit)
    if !startsWith(text, "..", lowEnd) || !isDigit(getCharacter(text, lowEnd + 2)) {
      return nil
    }
    return PrintedNode(.constant, first, skipWhile(text, lowEnd + 2, isDigit) - 1)
  }

  func parseConstant(_ first: Int) -> PrintedNode? {
    let character = getCharacter(text, first)
    if character == UInt16(ascii: "\"") {
      let closing = findIndex(text, UInt16(ascii: "\""), first + 1)
      return closing == -1 ? nil : PrintedNode(.constant, first, closing)
    }
    let interval = isDigit(character) ? parseInterval(first) : nil
    if let interval { return interval }
    if character == UInt16(ascii: "-") {
      if first + 1 >= text.count { return nil }
      return PrintedNode(.constant, first, skipWhile(text, first + 1, isDigit) - 1)
    }
    if !isLetterOrDigit(character) { return nil }
    return PrintedNode(.constant, first, skipWhile(text, first, isLetterOrDigit) - 1)
  }

  func parse(_ index: Int) -> PrintedNode? {
    let first = skipWhitespace(index)
    guard let first else { return nil }
    let character = getCharacter(text, first)
    if character == UInt16(ascii: "{") { return PrintedNode(.set, first, first + 1) }
    if character == UInt16(ascii: "<") { return PrintedNode(.sequence, first, first + 2) }
    if character == UInt16(ascii: "[") { return PrintedNode(.record, first, first + 1) }
    if character == UInt16(ascii: "(") { return PrintedNode(.function, first, first + 1) }
    return startsWith(text, "SUBSET", first)
      ? PrintedNode(.subset, first, first + 6) : parseConstant(first)
  }

  func parseStep(_ index: Int) -> ParseStep {
    guard let node = parse(index) else { return .failed }
    return .node(node)
  }

  func parseComposite(_ first: PrintedNode, _ depth: Int) -> PrintedNode? {
    var child: PrintedNode?
    if depth < maximumRecursionDepth {
      while true {
        let step = resume(first, child)
        switch step {
        case .parsed:
          return first
        case .failed:
          return nil
        case .node(let stepNode):
          child = isComposite(stepNode) ? parseComposite(stepNode, depth + 1) : stepNode
        }
        if child == nil { return nil }
      }
    }
    var opened = [first]
    while let node = opened.last {
      let step = resume(node, child)
      switch step {
      case .failed:
        return nil
      case .parsed:
        _ = opened.popLast()
        child = node
        continue
      case .node(let stepNode):
        if !isComposite(stepNode) {
          child = stepNode
          continue
        }
        opened.append(stepNode)
        child = nil
      }
    }
    return child
  }

  func parseTree() -> PrintedNode? {
    let tree = parse(0)
    return tree != nil && isComposite(tree!) ? parseComposite(tree!, 0) : tree
  }
}

private final class PrintedFormatter {
  let text: [UInt16]
  var formatted = ""
  var depth = 0
  var pending: [PrintedPart]?

  init(_ text: [UInt16]) {
    self.text = text
  }

  func getText(_ node: PrintedNode) -> String {
    String(
      decoding: text[node.first..<Swift.min(node.last + 1, text.count)], as: UTF16.self)
  }

  func getLength(_ node: PrintedNode) -> Int {
    node.last - node.first + 1
  }

  func write(_ part: String) {
    if pending == nil {
      formatted += part
    } else {
      pending!.append(.text(part))
    }
  }

  func formatInner(
    _ node: PrintedNode, _ columnWidth: Int, _ trailerWidth: Int, _ leftPad: String
  ) -> Bool {
    if pending != nil {
      pending!.append(
        .frame(
          FormatFrame(
            node: node, columnWidth: columnWidth, trailerWidth: trailerWidth, leftPad: leftPad)))
      return true
    }
    if depth < maximumRecursionDepth {
      depth += 1
      let isFormatted = format(node, columnWidth, trailerWidth, leftPad)
      depth -= 1
      return isFormatted
    }
    pending = [
      .frame(
        FormatFrame(
          node: node, columnWidth: columnWidth, trailerWidth: trailerWidth, leftPad: leftPad))
    ]
    while let part = pending!.popLast() {
      switch part {
      case .text(let text):
        formatted += text
      case .frame(let frame):
        let start = pending!.count
        if !format(frame.node, frame.columnWidth, frame.trailerWidth, frame.leftPad) {
          return false
        }
        pending![start...].reverse()
      }
    }
    pending = nil
    return true
  }

  func format(
    _ node: PrintedNode, _ columnWidth: Int, _ trailerWidth: Int, _ leftPad: String
  ) -> Bool {
    if getLength(node) <= columnWidth - trailerWidth || node.kind == .constant {
      write(getText(node))
      return true
    }
    if node.kind == .recordPair || node.kind == .functionPair { return false }
    let delimiters = getDelimiters(node.kind)
    let innerWidth =
      columnWidth - max(delimiters.open.utf16.count, delimiters.pad.utf16.count)
    let innerTrailer = trailerWidth + delimiters.close.utf16.count
    let innerPad = leftPad + delimiters.pad
    write(delimiters.open)
    let isFormatted =
      node.kind == .function || node.kind == .record
      ? formatPairs(node.children, innerWidth, innerTrailer, innerPad, delimiters)
      : formatItems(node.children, innerWidth, innerTrailer, innerPad, delimiters.separator)
    write(delimiters.close)
    return isFormatted
  }

  func formatItems(
    _ items: [PrintedNode], _ columnWidth: Int, _ trailerWidth: Int, _ leftPad: String,
    _ separator: String
  ) -> Bool {
    for index in 0..<items.count {
      let isLast = index == items.count - 1
      if !formatInner(
        items[index], columnWidth, isLast ? trailerWidth : separator.utf16.count, leftPad)
      {
        return false
      }
      if !isLast { write("\(separator)\n\(leftPad)") }
    }
    return true
  }

  func formatPairs(
    _ pairs: [PrintedNode], _ columnWidth: Int, _ trailerWidth: Int, _ leftPad: String,
    _ delimiters: Delimiters
  ) -> Bool {
    for index in 0..<pairs.count {
      let isLast = index == pairs.count - 1
      let left = pairs[index].children[0]
      let right = pairs[index].children[1]
      let ending = isLast ? "" : "\(delimiters.separator)\n\(leftPad)"
      let pairLength = getLength(left) + delimiters.divider.utf16.count + 1 + getLength(right)
      let fitsOnOneLine =
        isLast
        ? pairLength <= columnWidth - trailerWidth
        : pairLength + delimiters.separator.utf16.count <= columnWidth
      if fitsOnOneLine {
        write("\(getText(left))\(delimiters.divider) \(getText(right))\(ending)")
        continue
      }
      if getLength(left) + delimiters.divider.utf16.count <= columnWidth {
        write(getText(left))
      } else if !formatInner(
        left, columnWidth, trailerWidth + delimiters.divider.utf16.count, leftPad)
      {
        return false
      }
      write("\(delimiters.divider)\n\(leftPad)\(delimiters.dividerPad)")
      if !formatInner(
        right,
        columnWidth - delimiters.dividerPad.utf16.count,
        isLast ? trailerWidth : delimiters.separator.utf16.count,
        leftPad + delimiters.dividerPad)
      {
        return false
      }
      write(ending)
    }
    return true
  }
}

// Deviation from TLC: tlc2.pprint's Parse and Format recurse once per nesting level, so TLC at its default stack can overflow printing a value about 1,700 levels deep, at a depth its JIT decides, and drops the rest of the trace.
func prettyPrint(_ text: String) -> String {
  let units = Array(text.utf16)
  let isOneLine = units.count <= width && !isWhitespace(getCharacter(units, 0))
  if isOneLine || hasUnparsedUnderscore(units) { return text }
  guard let tree = PrintedParser(text: units).parseTree(), tree.last >= units.count - 1 else {
    return text
  }
  let formatter = PrintedFormatter(units)
  return formatter.format(tree, width, 0, "") ? formatter.formatted : text
}

// TLC writes the value of PrintT to -userFile with a line break, which PrettyPrint#mypp leaves unformatted.
func prettyPrintT(_ text: String, _ hasUserFile: Bool) -> String {
  hasUserFile ? text : prettyPrint(text)
}
