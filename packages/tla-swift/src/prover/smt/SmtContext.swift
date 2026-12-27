import Foundation

struct SmtIdentifier: Equatable {
  var base: String
  var salt: Int
  var name: String
}

private func getSaltedName(_ base: String, _ salt: Int) -> String {
  salt == 0 ? base : "\(base)_\(salt)"
}

final class SmtContext {
  var names: Set<String> = []
  var salts: [String: Int] = [:]

  func adjoin(_ raw: String) -> SmtIdentifier {
    let base = formatName(raw)
    var salt = (salts[base] ?? -1) + 1
    var name = getSaltedName(base, salt)
    while names.contains(name) {
      salt += 1
      name = getSaltedName(base, salt)
    }
    return SmtIdentifier(base: base, salt: salt, name: name)
  }

  func enter(_ identifier: SmtIdentifier) -> () -> Void {
    let previous = salts[identifier.base]
    salts[identifier.base] = identifier.salt
    names.insert(identifier.name)
    return { [weak self] in
      guard let self else { return }
      self.names.remove(identifier.name)
      if let previous {
        self.salts[identifier.base] = previous
      } else {
        self.salts.removeValue(forKey: identifier.base)
      }
    }
  }

  func adjoinPermanent(_ raw: String) -> SmtIdentifier {
    let base = formatName(raw)
    var salt = (salts[base] ?? -1) + 1
    var name = salt == 0 ? base : "\(base)_\(salt)"
    while names.contains(name) {
      salt += 1
      name = "\(base)_\(salt)"
    }
    salts[base] = salt
    names.insert(name)
    return SmtIdentifier(base: base, salt: salt, name: name)
  }
}

func createSmtContext() -> SmtContext {
  SmtContext()
}

private func isWhitespaceCode(_ code: UInt16) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13 || code == 12 || code == 11
}

private func contextUnits(_ text: String) -> [UInt16] {
  Array(text.utf16)
}

private func contextSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
  if start >= end || start < 0 || start >= units.count { return "" }
  return String(decoding: units[start..<min(end, units.count)], as: UTF16.self)
}

private func contextCode(_ units: [UInt16], _ index: Int) -> UInt16 {
  index >= 0 && index < units.count ? units[index] : 0
}

private func contextStartsWith(_ units: [UInt16], _ text: String, _ at: Int) -> Bool {
  let target = Array(text.utf16)
  if at < 0 || at + target.count > units.count { return false }
  return Array(units[at..<(at + target.count)]) == target
}

private func contextIndexOf(_ units: [UInt16], _ text: String, from start: Int) -> Int {
  let target = Array(text.utf16)
  if target.isEmpty { return start }
  if start < 0 || start >= units.count { return -1 }
  var i = start
  while i + target.count <= units.count {
    if Array(units[i..<(i + target.count)]) == target { return i }
    i += 1
  }
  return -1
}

private func lastIndexInUnits(_ units: [UInt16], _ value: UInt16, startingAt start: Int) -> Int {
  if start < 0 || units.isEmpty { return -1 }
  var i = min(start, units.count - 1)
  while i >= 0 {
    if units[i] == value { return i }
    i -= 1
  }
  return -1
}

private func stripSuffix(_ raw: String) -> String {
  let units = contextUnits(raw)
  let hash = lastIndexInUnits(units, 35, startingAt: units.count - 1)
  if hash == -1 || hash == units.count - 1 { return raw }
  for i in (hash + 1)..<units.count {
    let c = units[i]
    if c < 48 || c > 57 { return raw }
  }
  var end = hash
  let colon = lastIndexInUnits(units, 58, startingAt: hash - 1)
  if colon != -1 && colon < hash - 1 {
    var isAllWord = true
    for i in (colon + 1)..<hash {
      let c = units[i]
      if !((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95) {
        isAllWord = false
        break
      }
    }
    if isAllWord { end = colon }
  }
  return contextSlice(units, 0, end)
}

private struct SmtLetScope {
  var depth: Int
  var names: [Int]
}

private func getLetNames(_ tokens: [String], _ start: Int) -> (names: [Int], end: Int) {
  var names: [Int] = []
  var position = start
  var depth = 0
  repeat {
    let token = position < tokens.count ? tokens[position] : ""
    if token == "(" {
      depth += 1
      if depth == 2 { names.append(position + 1) }
    } else if token == ")" {
      depth -= 1
    }
    position += 1
  } while depth > 0
  return (names, position - 1)
}

struct SmtPreResolved {
  let resolved: String
  let boundNames: [String]
}

func preResolveStaticFormula(_ formula: String) -> SmtPreResolved {
  let printer = createSmtPrinter([:])
  let resolved = printer.resolve(formula)
  var boundNames: [String] = []
  var seen = Set<String>()
  let units = contextUnits(resolved)
  let len = units.count
  for keyword in ["(forall (", "(exists ("] {
    var pos = contextIndexOf(units, keyword, from: 0)
    let keywordLen = Array(keyword.utf16).count
    while pos != -1 {
      var i = pos + keywordLen
      while i < len {
        while i < len && isWhitespaceCode(units[i]) { i += 1 }
        if i >= len || units[i] != 40 { break }
        i += 1
        while i < len && isWhitespaceCode(units[i]) { i += 1 }
        let start = i
        while i < len {
          let ch = units[i]
          if isWhitespaceCode(ch) || ch == 40 || ch == 41 { break }
          i += 1
        }
        let name = contextSlice(units, start, i)
        if !seen.contains(name) {
          seen.insert(name)
          boundNames.append(name)
        }
        while i < len && units[i] != 41 { i += 1 }
        if i < len { i += 1 }
      }
      pos = contextIndexOf(units, keyword, from: pos + keywordLen)
    }
  }
  return SmtPreResolved(resolved: resolved, boundNames: boundNames)
}

private final class RenameStack {
  var values: [String] = []
}

final class SmtPrinter {
  private let context: SmtContext
  private let declared: [String: SmtIdentifier]
  private var printed: [String: String] = NATIVE_OPERATORS
  private var printedFirstChar = [Int](repeating: 0, count: 128)
  private var renameFirstChar = [Int](repeating: 0, count: 128)
  private var hasNonSmtPrint = false
  private var hasNonTlaSmtPrint = false
  private var hasCustomTlaPrint = false
  private let tlaTintPrefix = "\(TLA_PREFIX)TInt"

  init(context: SmtContext, declared: [String: SmtIdentifier]) {
    self.context = context
    self.declared = declared
    for key in printed.keys {
      guard let first = key.utf16.first else { continue }
      let bucket = first < 127 ? Int(first) : 127
      printedFirstChar[bucket] += 1
    }
  }

  private func incrementPrintedBucket(_ c: Int) {
    let bucket = c < 127 ? c : 127
    printedFirstChar[bucket] += 1
  }

  private func resolveNoLet(_ line: String) -> String {
    let units = contextUnits(line)
    let len = units.count
    let canHitPrinted = hasNonSmtPrint || hasNonTlaSmtPrint || hasCustomTlaPrint
      || line.contains(tlaTintPrefix)
    var hasSmtRename = false
    var scopeDepths: [Int] = []
    var scopeExitStarts: [Int] = []
    var exitNames: [String] = []
    var exitBases: [String] = []
    var exitPrevSalts: [Int?] = []
    var exitStacks: [RenameStack] = []
    var exitBuckets: [Int] = []
    var renames: [String: RenameStack] = [:]

    var out = ""
    var lastEnd = 0
    var depth = 0
    var i = 0

    func bindRaw(_ varStart: Int, _ varEnd: Int) {
      let raw = contextSlice(units, varStart, varEnd)
      let rawLen = varEnd - varStart
      if !hasSmtRename && rawLen >= 5 && raw.hasPrefix("smt__") { hasSmtRename = true }
      let base: String
      if rawLen == 1 {
        let ch = units[varStart]
        base = (ch >= 97 && ch <= 122) || (ch >= 65 && ch <= 90) ? "smt__\(raw)" : formatName(raw)
      } else {
        base = formatName(stripSuffix(raw))
      }
      var salt = (context.salts[base] ?? -1) + 1
      var name = salt == 0 ? base : "\(base)_\(salt)"
      while context.names.contains(name) {
        salt += 1
        name = "\(base)_\(salt)"
      }
      let stack: RenameStack
      if let existing = renames[raw] {
        existing.values.append(name)
        stack = existing
      } else {
        let created = RenameStack()
        created.values = [name]
        renames[raw] = created
        stack = created
      }
      let prevSalt = context.salts[base]
      context.salts[base] = salt
      context.names.insert(name)
      let c0 = rawLen > 0 ? Int(units[varStart]) : 0
      let bucket = c0 < 127 ? c0 : 127
      renameFirstChar[bucket] += 1
      exitNames.append(name)
      exitBases.append(base)
      exitPrevSalts.append(prevSalt)
      exitStacks.append(stack)
      exitBuckets.append(bucket)
      if name != raw {
        out += contextSlice(units, lastEnd, varStart) + name
        lastEnd = varEnd
      }
    }

    while i < len {
      let c = units[i]
      if isWhitespaceCode(c) {
        i += 1
        continue
      }
      if c == 40 {
        depth += 1
        i += 1
        var j = i
        while j < len && isWhitespaceCode(units[j]) { j += 1 }
        let c1 = contextCode(units, j)
        if (c1 == 102 && contextStartsWith(units, "forall", j))
          || (c1 == 101 && contextStartsWith(units, "exists", j))
        {
          var k = j + 6
          if k < len && (isWhitespaceCode(units[k]) || units[k] == 40) {
            while k < len && isWhitespaceCode(units[k]) { k += 1 }
            if k < len && units[k] == 40 {
              scopeDepths.append(depth)
              scopeExitStarts.append(exitNames.count)
              k += 1
              while true {
                while k < len && isWhitespaceCode(units[k]) { k += 1 }
                if k >= len || units[k] != 40 { break }
                k += 1
                while k < len && isWhitespaceCode(units[k]) { k += 1 }
                let varStart = k
                if k < len && units[k] == 124 {
                  let close = contextIndexOf(units, "|", from: k + 1)
                  k = close != -1 ? close + 1 : k + 1
                } else {
                  while k < len {
                    let ch = units[k]
                    if isWhitespaceCode(ch) || ch == 40 || ch == 41 || ch == 124 { break }
                    k += 1
                  }
                }
                bindRaw(varStart, k)
                while k < len && isWhitespaceCode(units[k]) { k += 1 }
                while k < len {
                  let ch = units[k]
                  if isWhitespaceCode(ch) || ch == 40 || ch == 41 { break }
                  k += 1
                }
                while k < len && isWhitespaceCode(units[k]) { k += 1 }
                if k < len && units[k] == 41 { k += 1 }
              }
              if k < len && units[k] == 41 { k += 1 }
              i = k
              continue
            }
          }
        }
        continue
      }
      if c == 41 {
        let topIdx = scopeDepths.count - 1
        if topIdx >= 0 && scopeDepths[topIdx] == depth {
          scopeDepths.removeLast()
          let exitStart = scopeExitStarts.removeLast()
          if exitNames.count > exitStart {
            for e in stride(from: exitNames.count - 1, through: exitStart, by: -1) {
              exitStacks[e].values.removeLast()
              context.names.remove(exitNames[e])
              renameFirstChar[exitBuckets[e]] -= 1
              if let previous = exitPrevSalts[e] {
                context.salts[exitBases[e]] = previous
              } else {
                context.salts.removeValue(forKey: exitBases[e])
              }
            }
          }
          let removeCount = exitNames.count - exitStart
          if removeCount > 0 {
            exitNames.removeLast(removeCount)
            exitBases.removeLast(removeCount)
            exitPrevSalts.removeLast(removeCount)
            exitStacks.removeLast(removeCount)
            exitBuckets.removeLast(removeCount)
          }
        }
        depth -= 1
        i += 1
        continue
      }
      let start = i
      if c == 124 {
        let close = contextIndexOf(units, "|", from: i + 1)
        if close != -1 {
          i = close + 1
          if renameFirstChar[124] > 0 || printedFirstChar[124] > 0 {
            let tok = contextSlice(units, start, i)
            var rep: String?
            if renameFirstChar[124] > 0, let stack = renames[tok], let last = stack.values.last {
              rep = last
            }
            if rep == nil && printedFirstChar[124] > 0 { rep = printed[tok] }
            if let replacement = rep, replacement != tok {
              out += contextSlice(units, lastEnd, start) + replacement
              lastEnd = i
            }
          }
          continue
        }
        i += 1
        continue
      }
      i += 1
      while i < len {
        let ch = units[i]
        if isWhitespaceCode(ch) || ch == 40 || ch == 41 || ch == 124 { break }
        i += 1
      }
      let bucket = c < 127 ? Int(c) : 127
      let isSmtPrefixed = c == 115 && i - start >= 5
        && contextCode(units, start + 1) == 109 && contextCode(units, start + 2) == 116
        && contextCode(units, start + 3) == 95 && contextCode(units, start + 4) == 95
      let hasRename = renameFirstChar[bucket] > 0 && (hasSmtRename || !isSmtPrefixed)
      let maybePrinted = canHitPrinted && printedFirstChar[bucket] > 0
        && (hasNonSmtPrint || hasNonTlaSmtPrint
          || (hasCustomTlaPrint
            ? isSmtPrefixed && i - start > 12 && contextStartsWith(units, TLA_PREFIX, start)
            : isSmtPrefixed && i - start > 16 && contextCode(units, start + 12) == 84
              && contextCode(units, start + 13) == 73
              && contextStartsWith(units, tlaTintPrefix, start)))
      if hasRename || maybePrinted {
        let tok = contextSlice(units, start, i)
        var rep: String?
        var bound = false
        if hasRename, let stack = renames[tok], let last = stack.values.last {
          rep = last
          bound = true
        }
        if !bound && maybePrinted { rep = printed[tok] }
        if let replacement = rep, replacement != tok {
          out += contextSlice(units, lastEnd, start) + replacement
          lastEnd = i
        }
      }
    }
    if exitNames.count > 0 {
      for e in stride(from: exitNames.count - 1, through: 0, by: -1) {
        exitStacks[e].values.removeLast()
        context.names.remove(exitNames[e])
        renameFirstChar[exitBuckets[e]] -= 1
        if let previous = exitPrevSalts[e] {
          context.salts[exitBases[e]] = previous
        } else {
          context.salts.removeValue(forKey: exitBases[e])
        }
      }
    }
    return lastEnd == 0 ? line : out + contextSlice(units, lastEnd, len)
  }

  func resolve(_ line: String) -> String {
    let units = contextUnits(line)
    let len = units.count
    if contextCode(units, 1) == 100 && contextStartsWith(units, "(declare-fun ", 0) {
      var end = 13
      while end < len && !isWhitespaceCode(units[end]) { end += 1 }
      if end > 13 {
        let declaration = contextSlice(units, 13, end)
        let dUnits = contextUnits(declaration)
        if contextCode(dUnits, 5) == 84
          && (isKnownTlaName(declaration) || isPlainStrLitSymbol(declaration))
          && !context.names.contains(declaration)
          && context.salts[declaration] == nil
        {
          context.salts[declaration] = 0
          context.names.insert(declaration)
          return line
        }
        let name = contextCode(dUnits, 5) == 84 ? getTlaName(declaration) : nil
        let identifier: SmtIdentifier?
        if let name {
          identifier = context.adjoin("TLA__\(name)")
        } else {
          identifier = declared[declaration]
        }
        guard let identifier else {
          context.names.insert(declaration)
          return line
        }
        context.salts[identifier.base] = identifier.salt
        context.names.insert(identifier.name)
        if identifier.name == declaration { return line }
        printed[declaration] = identifier.name
        if !declaration.isEmpty {
          incrementPrintedBucket(Int(dUnits[0]))
        }
        if !declaration.hasPrefix("smt__") {
          hasNonSmtPrint = true
        } else if !declaration.hasPrefix(TLA_PREFIX) {
          hasNonTlaSmtPrint = true
        } else {
          hasCustomTlaPrint = true
        }
        return "(declare-fun \(identifier.name)\(contextSlice(units, end, len))"
      }
    }
    if !line.contains("(let") {
      if !line.contains("(forall") && !line.contains("(exists") {
        if !hasNonSmtPrint {
          if !hasNonTlaSmtPrint {
            if !hasCustomTlaPrint {
              return line.contains(tlaTintPrefix)
                ? replaceTokens(line, printed, onlyPrefix: tlaTintPrefix) : line
            }
            return replaceTokens(line, printed, onlyPrefix: TLA_PREFIX)
          }
          return replaceTokens(line, printed, onlyPrefix: "smt__")
        }
        return replaceTokens(line, printed)
      }
      return resolveNoLet(line)
    }

    var tokTexts: [String] = []
    var tokStarts: [Int] = []
    var tokEnds: [Int] = []
    var i = 0
    while i < len {
      let c = units[i]
      if isWhitespaceCode(c) {
        i += 1
        continue
      }
      if c == 40 {
        tokTexts.append("(")
        tokStarts.append(i)
        i += 1
        tokEnds.append(i)
        continue
      }
      if c == 41 {
        tokTexts.append(")")
        tokStarts.append(i)
        i += 1
        tokEnds.append(i)
        continue
      }
      if c == 124 {
        let start = i
        let close = contextIndexOf(units, "|", from: i + 1)
        if close != -1 {
          i = close + 1
          tokTexts.append(contextSlice(units, start, i))
          tokStarts.append(start)
          tokEnds.append(i)
          continue
        }
        i += 1
        continue
      }
      let start = i
      i += 1
      while i < len {
        let ch = units[i]
        if isWhitespaceCode(ch) || ch == 40 || ch == 41 || ch == 124 { break }
        i += 1
      }
      tokTexts.append(contextSlice(units, start, i))
      tokStarts.append(start)
      tokEnds.append(i)
    }
    let tokCount = tokTexts.count
    var tokReps = [String?](repeating: nil, count: tokCount)
    var repCount = 0
    var renames: [String: RenameStack] = [:]
    var scopeDepths: [Int] = []
    var scopeExitStarts: [Int] = []
    var exitNames: [String] = []
    var exitBases: [String] = []
    var exitPrevSalts: [Int?] = []
    var exitStacks: [RenameStack] = []
    var lets: [Int: SmtLetScope]?

    func bindName(_ index: Int) {
      let raw = tokTexts[index]
      let identifier = context.adjoin(stripSuffix(raw))
      let stack: RenameStack
      if let existing = renames[raw] {
        existing.values.append(identifier.name)
        stack = existing
      } else {
        let created = RenameStack()
        created.values = [identifier.name]
        renames[raw] = created
        stack = created
      }
      let prevSalt = context.salts[identifier.base]
      context.salts[identifier.base] = identifier.salt
      context.names.insert(identifier.name)
      exitNames.append(identifier.name)
      exitBases.append(identifier.base)
      exitPrevSalts.append(prevSalt)
      exitStacks.append(stack)
      tokReps[index] = identifier.name
      repCount += 1
    }

    var position = 0
    var depth = 0
    while position < tokCount {
      let token = tokTexts[position]
      if token == "(" {
        let nextTok = position + 1 < tokCount ? tokTexts[position + 1] : ""
        if nextTok == "let" {
          let found = getLetNames(tokTexts, position + 2)
          if lets == nil { lets = [:] }
          lets?[found.end] = SmtLetScope(depth: depth + 1, names: found.names)
        } else if (nextTok == "forall" || nextTok == "exists")
          && position + 2 < tokCount && tokTexts[position + 2] == "("
        {
          depth += 1
          scopeDepths.append(depth)
          scopeExitStarts.append(exitNames.count)
          position += 3
          while position < tokCount && tokTexts[position] == "(" {
            bindName(position + 1)
            position += 4
          }
          position += 1
          continue
        }
        depth += 1
      } else if token == ")" {
        let topIdx = scopeDepths.count - 1
        if topIdx >= 0 && scopeDepths[topIdx] == depth {
          scopeDepths.removeLast()
          let exitStart = scopeExitStarts.removeLast()
          if exitNames.count > exitStart {
            for e in stride(from: exitNames.count - 1, through: exitStart, by: -1) {
              exitStacks[e].values.removeLast()
              context.names.remove(exitNames[e])
              if let previous = exitPrevSalts[e] {
                context.salts[exitBases[e]] = previous
              } else {
                context.salts.removeValue(forKey: exitBases[e])
              }
            }
          }
          let removeCount = exitNames.count - exitStart
          if removeCount > 0 {
            exitNames.removeLast(removeCount)
            exitBases.removeLast(removeCount)
            exitPrevSalts.removeLast(removeCount)
            exitStacks.removeLast(removeCount)
          }
        }
        depth -= 1
      } else if !renames.isEmpty {
        if let stack = renames[token], let last = stack.values.last {
          tokReps[position] = last
          repCount += 1
        }
      }
      if let lets, let letScope = lets[position] {
        scopeDepths.append(letScope.depth)
        scopeExitStarts.append(exitNames.count)
        if !letScope.names.isEmpty {
          for idx in stride(from: letScope.names.count - 1, through: 0, by: -1) {
            bindName(letScope.names[idx])
          }
        }
      }
      position += 1
    }
    if repCount == 0 {
      if !hasNonSmtPrint && !line.contains("smt__") { return line }
      return replaceTokens(line, printed)
    }
    var out = ""
    var lastEnd = 0
    for idx in 0..<tokCount {
      let rep = tokReps[idx] ?? printed[tokTexts[idx]]
      if let rep {
        out += contextSlice(units, lastEnd, tokStarts[idx]) + rep
        lastEnd = tokEnds[idx]
      }
    }
    return out + contextSlice(units, lastEnd, len)
  }

  func callAsFunction(_ line: String) -> String {
    resolve(line)
  }

  func canUsePreResolved(_ boundNames: [String]) -> Bool {
    if hasNonSmtPrint || hasNonTlaSmtPrint || hasCustomTlaPrint { return false }
    for name in boundNames {
      if context.names.contains(name) || context.salts[name] != nil { return false }
    }
    return true
  }
}

func createSmtPrinter(_ declared: [String: SmtIdentifier]) -> SmtPrinter {
  SmtPrinter(context: createSmtContext(), declared: declared)
}
