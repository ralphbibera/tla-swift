struct PrettyPrinter {
  private enum Shape { case constant, set, sequence, record, function, subset, pair }

  private struct Node {
    let shape: Shape
    let first: Int
    let last: Int
    var children: [Node] = []
    var length: Int { last - first + 1 }
  }

  private struct Style {
    let open: String
    let close: String
    let pad: String
    let separator: String
    var divider = ""
  }

  private struct Unparsable: Error {}

  private static let width = 80
  private static let maximumDepth = 500
  private let units: [UInt16]

  static func format(_ text: String) -> String {
    guard text.utf8.count > width else { return text }
    let printer = PrettyPrinter(units: Array(text.utf16))
    guard let tree = try? printer.parse(0, depth: 0), tree.last >= printer.units.count - 1 else {
      return text
    }
    return printer.format(tree, width: width, trailer: 0, padding: "")
  }

  private func character(at index: Int) throws -> UInt16 {
    guard index < units.count else { throw Unparsable() }
    return units[index]
  }

  private func has(_ text: String, at index: Int) -> Bool {
    index + text.utf16.count <= units.count && units[index...].starts(with: text.utf16)
  }

  private func skipSpace(_ index: Int) throws -> Int {
    var index = index
    while [32, 9, 10, 13].contains(try character(at: index)) { index += 1 }
    return index
  }

  private func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }

  private func isAlphanumeric(_ unit: UInt16) -> Bool {
    isDigit(unit) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit > 191
  }

  private func parse(_ start: Int, depth: Int) throws -> Node {
    guard depth < Self.maximumDepth else { throw Unparsable() }
    let index = try skipSpace(start)
    switch try character(at: index) {
    case UInt16(UInt8(ascii: "{")):
      return try parseList(.set, index, open: 1, close: "}", separator: ",", depth: depth)
    case UInt16(UInt8(ascii: "<")):
      return try parseList(.sequence, index, open: 2, close: ">", separator: ",", depth: depth)
    case UInt16(UInt8(ascii: "[")):
      return try parseList(
        .record, index, open: 1, close: "]", separator: ",", divider: "|->", depth: depth)
    case UInt16(UInt8(ascii: "(")):
      return try parseList(
        .function, index, open: 1, close: ")", separator: "@@", divider: ":>", depth: depth)
    default: break
    }
    if has("SUBSET", at: index) {
      let element = try parse(index + 6, depth: depth + 1)
      return Node(shape: .subset, first: index, last: element.last, children: [element])
    }
    return try parseConstant(index)
  }

  private func parseList(
    _ shape: Shape, _ first: Int, open: Int, close: Character, separator: String,
    divider: String? = nil, depth: Int
  ) throws -> Node {
    var last = try skipSpace(first + open)
    var children: [Node] = []
    let closing = close.utf16.first!
    while try character(at: last) != closing {
      let child: Node
      if let divider {
        let key = try parse(last, depth: depth + 1)
        let position = try skipSpace(key.last + 1)
        guard has(divider, at: position) else { throw Unparsable() }
        let value = try parse(position + divider.utf16.count, depth: depth + 1)
        child = Node(shape: .pair, first: last, last: value.last, children: [key, value])
      } else {
        child = try parse(last, depth: depth + 1)
      }
      children.append(child)
      last = try skipSpace(child.last + 1)
      if has(separator, at: last) { last += separator.utf16.count }
      last = try skipSpace(last)
    }
    if shape == .sequence { last += 1 }
    return Node(shape: shape, first: first, last: last, children: children)
  }

  private func parseConstant(_ first: Int) throws -> Node {
    var last = first
    if units[first] == UInt16(UInt8(ascii: "\"")) {
      repeat { last += 1 } while try character(at: last) != UInt16(UInt8(ascii: "\""))
      return Node(shape: .constant, first: first, last: last)
    }
    if isDigit(units[first]) {
      while last < units.count, isDigit(units[last]) { last += 1 }
      if has("..", at: last), last + 2 < units.count, isDigit(units[last + 2]) {
        last += 2
        while last < units.count, isDigit(units[last]) { last += 1 }
        return Node(shape: .constant, first: first, last: last - 1)
      }
      last = first
    }
    if units[first] == UInt16(UInt8(ascii: "-")) {
      last += 1
      while last < units.count, isDigit(units[last]) { last += 1 }
      return Node(shape: .constant, first: first, last: last - 1)
    }
    while last < units.count, isAlphanumeric(units[last]) { last += 1 }
    guard last > first else { throw Unparsable() }
    return Node(shape: .constant, first: first, last: last - 1)
  }

  private func text(_ node: Node) -> String {
    String(decoding: units[node.first..<min(node.last + 1, units.count)], as: UTF16.self)
  }

  private func format(_ node: Node, width: Int, trailer: Int, padding: String) -> String {
    if node.length <= width - trailer { return text(node) }
    let style: Style
    switch node.shape {
    case .constant, .pair: return text(node)
    case .set: style = Style(open: "{ ", close: " }", pad: "  ", separator: ",")
    case .sequence: style = Style(open: "<< ", close: " >>", pad: "   ", separator: ",")
    case .function:
      style = Style(open: "( ", close: " )", pad: "  ", separator: " @@", divider: " :>")
    case .record:
      style = Style(open: "[ ", close: " ]", pad: "  ", separator: ",", divider: " |->")
    case .subset: style = Style(open: "SUBSET ", close: " ", pad: " ", separator: ",")
    }
    let innerWidth = width - max(style.open.count, style.pad.count)
    let innerTrailer = trailer + style.close.count
    let innerPadding = padding + style.pad
    var result = style.open
    for (index, child) in node.children.enumerated() {
      let isLast = index == node.children.count - 1
      if child.shape == .pair {
        result += formatPair(
          child, style: style, width: innerWidth, trailer: innerTrailer, padding: innerPadding,
          isLast: isLast)
      } else {
        result += format(
          child, width: innerWidth, trailer: isLast ? innerTrailer : style.separator.count,
          padding: innerPadding)
      }
      if !isLast { result += style.separator + "\n" + innerPadding }
    }
    return result + style.close
  }

  private func formatPair(
    _ pair: Node, style: Style, width: Int, trailer: Int, padding: String, isLast: Bool
  ) -> String {
    let key = pair.children[0]
    let value = pair.children[1]
    let valueTrailer = isLast ? trailer : style.separator.count
    if key.length + style.divider.count + 1 + value.length + valueTrailer <= width {
      return text(key) + style.divider + " " + text(value)
    }
    let keyText =
      key.length + style.divider.count <= width
      ? text(key)
      : format(key, width: width, trailer: trailer + style.divider.count, padding: padding)
    return keyText + style.divider + "\n" + padding + "    "
      + format(value, width: width - 4, trailer: valueTrailer, padding: padding + "    ")
  }
}
