/// tla-ts src/tlc/order.ts, lines 146-162, 367-378, 484-529, 545-659, 679-681

private let canonicalOperators: [String: String] = {
  var names: [String: String] = [:]
  for synonyms in sanyOperatorSynonyms {
    for name in synonyms {
      names[name] = synonyms[0]
    }
  }
  return names
}()

func getCanonicalName(_ name: String) -> String {
  if let first = name.utf8.first,
    (first >= 65 && first <= 90) || (first >= 97 && first <= 122) || first == 95
  {
    return name
  }
  return canonicalOperators[name] ?? name
}

func createEntry(_ name: String, _ kind: OrderSymbolKind, _ isLocal: Bool) -> SymbolEntry {
  SymbolEntry(
    key: kind == .module ? "module \(name)" : name,
    name: name,
    hash: Int(getJavaHashCode(TlaString.get(name)) & 0x7fff_ffff),
    kind: kind,
    isLocal: isLocal
  )
}

func getInstancedEntries(_ table: SymbolTable) -> [SymbolEntry] {
  let entries = table.enumerate()
  return entries.filter { $0.kind == .definition } + entries.filter { $0.kind == .theorem }
}

private func getDeclaredName(_ tokens: TokenList, _ start: Int) -> (name: String, end: Int) {
  let first = tokens.getText(start) ?? ""
  let second = tokens.getText(start + 1)
  if first == "_" && tokens.getKind(start + 1) == .operatorToken {
    return tokens.getText(start + 2) == "_"
      ? (name: getCanonicalName(second ?? ""), end: start + 3)
      : (name: second ?? "", end: start + 2)
  }
  if tokens.getKind(start) == .operatorToken {
    return (name: first == "-" ? "-." : getCanonicalName(first), end: start + 2)
  }
  if second != "(" { return (name: first, end: start + 1) }
  var close = start + 2
  while close < tokens.length && tokens.getText(close) != ")" {
    close += 1
  }
  return (name: first, end: close + 1)
}

func getDeclarations(_ tokens: TokenList, _ start: Int) -> [String] {
  var names: [String] = []
  var index = start
  while true {
    let declared = getDeclaredName(tokens, index)
    names.append(declared.name)
    if tokens.getText(declared.end) != "," { return names }
    index = declared.end + 1
  }
}

func getLocation(_ tokens: TokenList, _ index: Int) -> SourceLocation {
  Point(line: tokens.getLine(index), column: tokens.getColumn(index))
}

func getModuleReferences(
  _ tokens: TokenList, _ unit: String?, _ innerModules: OrderedMap<String, ModuleReferences>
) -> ModuleReferences {
  let allExtends = OrderedSet<String>()
  func read(_ start: Int, _ key: String) -> (references: ModuleReferences, end: Int) {
    let references = ModuleReferences(
      key: key,
      unit: unit,
      extends: [],
      instances: [],
      allExtends: allExtends
    )
    var index = start + 1
    while index < tokens.length {
      let kind = tokens.getKind(index)
      let text = tokens.getText(index)
      if kind == .moduleEnd { return (references: references, end: index) }
      if kind == .separator && tokens.getText(index + 1) == "MODULE" {
        let name = tokens.getText(index + 2) ?? ""
        let inner = read(index, "\(key)/\(name)")
        innerModules.set(name, inner.references)
        references.inner.append(inner.references)
        index = inner.end
        index += 1
        continue
      }
      if tokens.getText(index - 1) == "." {
        index += 1
        continue
      }
      if text == "EXTENDS" && tokens.getText(index - 3) == "MODULE" {
        let names = getDeclarations(tokens, index + 1)
        references.extends.append(contentsOf: names)
        for name in names {
          allExtends.add(name)
        }
      } else if text == "INSTANCE" && tokens.getKind(index + 1) == .identifier {
        references.instances.append(tokens.getText(index + 1) ?? "")
      }
      index += 1
    }
    return (references: references, end: tokens.length)
  }
  return read(0, unit ?? "").references
}

private func isAdjacent(_ tokens: TokenList, _ left: Int, _ right: Int) -> Bool {
  right < tokens.length
    && tokens.getLine(right) == tokens.getLine(left)
    && tokens.getColumn(right) == tokens.getColumn(left) + (tokens.getText(left) ?? "").utf16.count
}

private func isStepLevel(_ text: String) -> Bool {
  if text == "*" || text == "+" { return true }
  return !text.isEmpty && text.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
}

func getTokenTexts(_ tokens: TokenList) -> [String] {
  var texts: [String] = []
  var index = 0
  while index < tokens.length {
    let text = tokens.getText(index) ?? ""
    let isStepLabel =
      text == "<" && isAdjacent(tokens, index, index + 1)
      && isStepLevel(tokens.getText(index + 1) ?? "")
      && tokens.getText(index + 2) == ">"
      && isAdjacent(tokens, index + 1, index + 2)
    if isStepLabel {
      index += isAdjacent(tokens, index + 2, index + 3) ? 3 : 2
      index += 1
      continue
    }
    let isHeader = text == "MODULE" && tokens.getKind(index - 1) == .separator
    if isHeader {
      index += 1
      continue
    }
    if tokens.getKind(index) == .string {
      var escaped = ""
      for scalar in text.unicodeScalars {
        switch scalar.value {
        case 92: escaped += "\\\\"
        case 34: escaped += "\\\""
        case 10: escaped += "\\n"
        case 9: escaped += "\\t"
        case 13: escaped += "\\r"
        case 12: escaped += "\\f"
        default: escaped.unicodeScalars.append(scalar)
        }
      }
      texts.append("\"\(escaped)\"")
    } else {
      texts.append(text)
    }
    index += 1
  }
  return texts
}

func getModuleName(_ tokens: TokenList) -> String? {
  tokens.getText(2)
}

func getModuleRange(_ tokens: TokenList, _ ranges: OrderedMap<String, ModuleRange>) -> ModuleRange {
  ranges.get(getModuleName(tokens) ?? "") ?? ModuleRange(start: 0, end: 0)
}

func getStrings(_ tokens: TokenList) -> [String] {
  var strings: [String] = []
  for index in 0..<tokens.length {
    if tokens.getKind(index) == .string {
      strings.append(tokens.getText(index) ?? "")
    }
  }
  return strings
}

func getRanges(_ tokens: TokenList) -> OrderedMap<String, ModuleRange> {
  let ranges = OrderedMap<String, ModuleRange>()
  var open: [(name: String, start: Int)] = []
  for index in 0..<tokens.length {
    let kind = tokens.getKind(index)
    if kind == .separator && tokens.getText(index + 1) == "MODULE" {
      open.append((name: tokens.getText(index + 2) ?? "", start: index))
    }
    let closed = kind == .moduleEnd ? open.popLast() : nil
    if let closed, !ranges.has(closed.name) {
      ranges.set(closed.name, ModuleRange(start: closed.start, end: index + 1))
    }
  }
  return ranges
}

func findModule(_ modules: [Module], _ name: String) -> Module? {
  for module in modules {
    if module.name == name { return module }
  }
  for module in modules {
    if let found = findModule(module.modules, name) { return found }
  }
  return nil
}
