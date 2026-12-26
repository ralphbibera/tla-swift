import Foundation

private struct ProofOutput {
  enum Channel { case stderr, stdout, toolbox }
  let channel: Channel
  let text: String
}

private final class ProofSource {
  let file: String
  let lines: [[Character]]
  let tokens: [Token]
  let options: ProofArguments
  var outputs: [ProofOutput] = []
  var modules: [String: ModuleSyntax] = [:]

  init(file: String, text: String, options: ProofArguments) throws {
    self.file = file
    self.options = options
    lines = text.replacingLineEndings().components(separatedBy: "\n").map(Array.init)
    tokens = try Lexer.tokenize(text)
  }

  func locationText(_ first: Token, _ last: Token? = nil, separator: String = " :") -> String {
    "File \"\(file)\", \(ProofSpan(first, last).description)\(separator)"
  }

  func flushOutputs(_ options: ProofArguments) {
    for output in outputs {
      switch output.channel {
      case .stdout:
        FileHandle.standardOutput.write(Data(output.text.utf8))
      case .stderr:
        FileHandle.standardError.write(Data(output.text.utf8))
      case .toolbox:
        if options.toolbox {
          toolboxMessage(["type:warning", "msg:\(output.text)"])
        } else {
          let text = output.text.hasSuffix("\n") ? output.text : output.text + "\n"
          FileHandle.standardError.write(Data(text.utf8))
        }
      }
    }
  }

  func index(line: Int, column: Int) -> Int {
    var lower = 0
    var upper = tokens.count
    while lower < upper {
      let middle = (lower + upper) / 2
      let token = tokens[middle]
      if (token.line, token.column) < (line, column) { lower = middle + 1 } else { upper = middle }
    }
    return lower
  }

  func text(_ first: Token, _ last: Token) -> String {
    (first.line...last.endLine).map { number in
      let line = lines[number - 1]
      let start = number == first.line ? first.column - 1 : 0
      let end = number == last.endLine ? last.endColumn : line.count
      return String(line[start..<end]).trimmingCharacters(in: .whitespaces)
    }.joined(separator: " ")
  }

  func text(_ location: Location) -> String {
    let first = index(line: location.beginLine, column: location.beginColumn)
    let end = index(line: location.endLine, column: location.endColumn + 1)
    return first < end ? text(tokens[first], tokens[end - 1]) : ""
  }





  func definitionSegments(_ list: [Token]) -> [[Token]] {
    var starts: [Int] = []
    var depth = 0
    for (index, token) in list.enumerated() {
      if ["(", "[", "{"].contains(token.text) { depth += 1 }
      if [")", "]", "}"].contains(token.text) { depth = max(0, depth - 1) }
      if depth == 0 && token.text == "==" {
        var start = index - 1
        if start >= 0 && list[start].text == ")" {
          var nesting = 0
          while start >= 0 {
            if list[start].text == ")" { nesting += 1 }
            if list[start].text == "(" { nesting -= 1 }
            if nesting == 0 { break }
            start -= 1
          }
          start -= 1
        }
        if start >= 0 && !starts.contains(start) { starts.append(start) }
      }
    }
    guard !starts.isEmpty else { return [list] }
    return starts.enumerated().map { index, start in
      let end = index + 1 < starts.count ? starts[index + 1] : list.count
      return Array(list[start..<end])
    }
  }

  func splitTokenList(_ list: [Token], separator: String = ",") -> [[Token]] {
    var parts: [[Token]] = []
    var current: [Token] = []
    var depth = 0
    for token in list {
      if ["(", "[", "{"].contains(token.text) { depth += 1 }
      if [")", "]", "}"].contains(token.text) { depth = max(0, depth - 1) }
      if token.text == separator && depth == 0 {
        if !current.isEmpty { parts.append(current); current = [] }
        continue
      }
      current.append(token)
    }
    if !current.isEmpty { parts.append(current) }
    return parts
  }

  func stripOuterParentheses(_ text: String) -> String {
    var value = text.trimmingCharacters(in: .whitespaces)
    while value.hasPrefix("("), value.hasSuffix(")") {
      var depth = 0
      var wraps = true
      let characters = Array(value)
      for (index, character) in characters.enumerated() {
        if character == "(" { depth += 1 }
        if character == ")" { depth -= 1 }
        if depth == 0 && index < characters.count - 1 { wraps = false; break }
      }
      guard wraps else { break }
      value = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
    }
    return value
  }

  func implicationConsequent(_ goal: String) -> String? {
    let text = stripOuterParentheses(goal)
    let characters = Array(text)
    var depth = 0
    var quote = false
    var index = 0
    while index + 1 < characters.count {
      let character = characters[index]
      if character == "\"" { quote.toggle() }
      if quote { index += 1; continue }
      if "([{".contains(character) { depth += 1 }
      if ")]}".contains(character) { depth = max(0, depth - 1) }
      if depth == 0 && character == "=" && characters[index + 1] == ">" {
        let consequent = String(characters[(index + 2)...])
        return stripOuterParentheses(consequent)
      }
      index += 1
    }
    return nil
  }


  func existentialBody(_ goal: String) -> (variable: String, body: String)? {
    let text = stripOuterParentheses(goal)
    guard text.hasPrefix("\\E ") || text.hasPrefix("\\exists ") else { return nil }
    let characters = Array(text)
    var depth = 0
    var colon: Int?
    for (index, character) in characters.enumerated() {
      if "([{".contains(character) { depth += 1 }
      if ")]}".contains(character) { depth = max(0, depth - 1) }
      if depth == 0 && character == ":" { colon = index; break }
    }
    guard let colon else { return nil }
    let quantifierEnd = text.hasPrefix("\\exists ") ? 8 : 3
    let header = String(characters[quantifierEnd..<colon])
      .trimmingCharacters(in: .whitespaces)
    guard !header.contains("\\in") else { return nil }
    let body = String(characters[(colon + 1)...]).trimmingCharacters(in: .whitespaces)
    return (header, body)
  }

  func topLevelSplit(_ range: Range<Int>, separator: String = ",") -> [[Token]] {
    var parts: [[Token]] = []
    var current: [Token] = []
    var depth = 0
    for index in range {
      let token = tokens[index]
      if ["(", "[", "{"].contains(token.text) { depth += 1 }
      if [")", "]", "}"].contains(token.text) { depth = max(0, depth - 1) }
      if token.text == separator && depth == 0 {
        if !current.isEmpty { parts.append(current); current = [] }
        continue
      }
      current.append(token)
    }
    if !current.isEmpty { parts.append(current) }
    return parts
  }

  func statement(_ start: Int, _ end: Int) -> (claim: String, assumptions: [String]) {
    var index = start
    if index < end && reservedKeywords.contains(tokens[index].text)
      && ["THEOREM", "LEMMA", "PROPOSITION", "COROLLARY"].contains(tokens[index].text)
    { index += 1 }
    if index + 1 < end, tokens[index].kind == .identifier,
      !reservedKeywords.contains(tokens[index].text), tokens[index + 1].text == "=="
    { index += 2 }
    guard index < end, tokens[index].text == "ASSUME" else {
      return (text(tokens[start], tokens[end - 1]), [])
    }
    var depth = 0
    var prove = end
    var position = index + 1
    while position < end {
      let token = tokens[position]
      if ["(", "[", "{"].contains(token.text) { depth += 1 }
      if [")", "]", "}"].contains(token.text) { depth = max(0, depth - 1) }
      if depth == 0 && token.text == "PROVE" { prove = position; break }
      position += 1
    }
    guard prove < end else { return (text(tokens[start], tokens[end - 1]), []) }
    var assumptions: [String] = []
    for clause in topLevelSplit((index + 1)..<prove) {
      guard let first = clause.first, let last = clause.last else { continue }
      let raw = text(first, last)
      let keyword = first.text
      if keyword == "NEW" {
        if clause.count > 1
          && ["CONSTANT", "VARIABLE", "STATE", "ACTION", "TEMPORAL"].contains(clause[1].text)
        {
          assumptions.append(raw)
        } else if clause.count > 1 {
          assumptions.append("NEW CONSTANT " + text(clause[1], last))
        } else {
          assumptions.append(raw)
        }
      } else if ["CONSTANT", "VARIABLE", "STATE", "ACTION", "TEMPORAL"].contains(keyword) {
        assumptions.append("NEW " + raw)
      } else {
        assumptions.append(raw + " ")
      }
    }
    let claim = prove + 1 < end ? text(tokens[prove + 1], tokens[end - 1]) : "TRUE"
    return (claim, assumptions)
  }

  func displayName(_ declaration: OperatorDeclaration) -> String {
    declaration.arity > 0
      ? "\(declaration.name)(\(Array(repeating: "_", count: declaration.arity).joined(separator: ", ")))"
      : declaration.name
  }

  func scanDefinitions(_ definition: DefinitionSyntax, definitions: [String: String]) {
    guard case .instance(let instance) = definition.body else { return }
    if let module = modules[instance.module.name], module.units.contains(where: {
      if case .theorem = $0 { return true } else { return false }
    }) {
      let start = index(line: instance.location.beginLine, column: instance.location.beginColumn)
      let end = index(line: instance.location.endLine, column: instance.location.endColumn + 1) - 1
      let location = locationText(tokens[start], tokens[end], separator: ":")
      outputs.append(
        ProofOutput(
          channel: .toolbox,
          text: "\(location)\nWarning: Instancing produces parametric theorems.\nSuch theorems will be forcibly hidden and cannot be cited.\n(This warning appears at-most once per INSTANCE declaration.)"
        ))
    }
  }

  func scanActions(_ definition: DefinitionSyntax, definitions: [String: String]) {
    let start = index(line: definition.location.beginLine, column: definition.location.beginColumn)
    let end = index(line: definition.location.endLine, column: definition.location.endColumn + 1)
    var position = start
    while position + 1 < end {
      if tokens[position].text == "ENABLED",
        tokens[position + 1].kind == .identifier,
        definitions[tokens[position + 1].text] != nil
      {
        let target = tokens[position + 1]
        outputs.append(
          ProofOutput(
            channel: .stdout,
            text: "\(locationText(target, separator: ":"))\n[INFO]: Auto-expanding the definition of operator:  \(target.text)\n\n"
          ))
      }
      position += 1
    }
  }

  func read(
    _ module: ModuleSyntax, definitions: [String: String], declarations: Set<String> = []
  ) -> [ProofReport] {
    let first = index(line: module.location.beginLine, column: module.location.beginColumn)
    let last = index(line: module.location.endLine, column: module.location.endColumn + 1) - 1
    var report = ProofReport(
      name: module.name.name, file: file, span: ProofSpan(tokens[first], tokens[last]))
    var children: [ProofReport] = []
    var context: [String] = []
    var definitions = definitions
    var declarations = declarations
    var qedLabels: Set<String> = []
    var moduleEvents: [(Int, String)] = []
    for eventIndex in 0..<tokens.count where tokens[eventIndex].kind == .identifier
      && ["USE", "HIDE"].contains(tokens[eventIndex].text)
    {
      if eventIndex > 0 && tokens[eventIndex - 1].line == tokens[eventIndex].line { continue }
      if eventIndex < first || eventIndex > last { continue }
      moduleEvents.append((eventIndex, tokens[eventIndex].text))
    }
    var eventCursor = 0
    func processModuleEvents(before line: Int) {
      while eventCursor < moduleEvents.count && tokens[moduleEvents[eventCursor].0].line < line {
        let (eventIndex, keyword) = moduleEvents[eventCursor]
        eventCursor += 1
        let keywordToken = tokens[eventIndex]
        var stop = eventIndex + 1
        while stop < tokens.count && tokens[stop].line == keywordToken.line { stop += 1 }
        let rest = Array(tokens[(eventIndex + 1)..<stop])
        let defIndex = rest.firstIndex { ["DEF", "DEFS"].contains($0.text) }
        let factTokens = Array(rest[..<(defIndex ?? rest.count)])
        let defTokens = defIndex.map { Array(rest[($0 + 1)...]) } ?? []
        if keyword == "USE" {
          for fact in splitTokenList(factTokens) {
            guard let first = fact.first, let lastToken = fact.last else { continue }
            let claim = text(first, lastToken)
            report.goals.append(
              ProofGoal(span: ProofSpan(keywordToken), context: context, claim: claim))
            context.append(claim + " ")
          }
          for name in defTokens where name.kind == .identifier {
            if let definition = definitions[name.text] { context.append(definition) }
          }
        } else {
          for fact in splitTokenList(factTokens) {
            guard let first = fact.first, let lastToken = fact.last else { continue }
            let claim = text(first, lastToken)
            context.removeAll { $0.trimmingCharacters(in: .whitespaces) == claim }
          }
          for name in defTokens where name.kind == .identifier {
            context.removeAll { $0.hasPrefix(name.text + " == ") }
          }
        }
      }
    }
    for (unitIndex, unit) in module.units.enumerated() {
      switch unit {
      case .constants(let names):
        declarations.formUnion(names.map(\.name))
        context += names.map { "NEW CONSTANT \(displayName($0))" }
      case .variables(let names):
        declarations.formUnion(names.map(\.name))
        context += names.map { "NEW VARIABLE \($0.name)" }
      case .assumption(let name, let body, _, _):
        if let name { declarations.insert(name.name) }
        context.append((name.map { "\($0.name) == " } ?? "") + text(body.location))
      case .definition(let definition):
        scanDefinitions(definition, definitions: definitions)
        scanActions(definition, definitions: definitions)
        definitions[definition.name.name] = text(definition.location)
      case .module(let child):
        let nested = read(child, definitions: definitions, declarations: declarations)
        if let root = nested.first {
          report.nestedCount += root.goals.count + root.nestedCount
          report.nestedGaps += root.gaps + root.nestedGaps
        }
        children += nested
      case .theorem(let name, let body, let location):
        processModuleEvents(before: location.beginLine)
        let start = index(line: location.beginLine, column: location.beginColumn)
        let end = index(line: location.endLine, column: location.endColumn + 1)
        let parsedStatement = statement(start, end)
        let claim = body.map { text($0.location) } ?? parsedStatement.claim
        var cursor = end
        if cursor < last && tokens[cursor].text == "PROOF" { cursor += 1 }
        var steps: [(ProofSpan, String, [String], [Token])] = []
        var active = claim
        var assumptions = context + parsedStatement.assumptions
        var step = ProofSpan(tokens[end - 1], after: true)
        var goal = claim
        while cursor < last {
          let token = tokens[cursor]
          if token.kind == .step {
            var stop = cursor + 1
            while stop < last && tokens[stop].line == token.line
              && !["BY", "OBVIOUS", "OMITTED", "PROOF"].contains(tokens[stop].text)
            { stop += 1 }
            step = ProofSpan(token, tokens[stop - 1])
            let body = tokens[(cursor + 1)..<stop]
            if body.first?.text == "QED" { qedLabels.insert(String(token.text.reversed().drop { $0 == "." }.reversed())) }
            if body.first?.text == "TAKE" {
              let level = token.text.prefix { $0 != ">" } + ">"
              let label = "\(level)_a\(unitIndex + 2)"
              let cited = assumptions + [label + " "]
              if token.line >= options.start && token.line <= options.end {
                steps.append((step, label, cited, [token]))
                steps.append((step, active, cited, [token]))
              }
              let declaration = body.count > 1
                ? text(body[body.startIndex + 1], tokens[stop - 1]) : ""
              let declarationParts = declaration.components(separatedBy: "\\in")
              let newNames = (declarationParts.first ?? "")
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
              let domainSuffix = declarationParts.count > 1
                ? " \\in " + declarationParts.dropFirst().joined(separator: "\\in")
                  .trimmingCharacters(in: .whitespaces) : ""
              if domainSuffix.isEmpty {
                for name in newNames { assumptions.append("NEW CONSTANT " + name) }
              } else if newNames.count == 1 {
                assumptions.append("NEW CONSTANT " + newNames[0] + domainSuffix)
              } else {
                for name in newNames { assumptions.append("NEW CONSTANT " + name + domainSuffix) }
              }
              var remaining = active
              var substitutions: [(String, String)] = []
              var nameIndex = 0
              while nameIndex < newNames.count {
                let stripped = stripOuterParentheses(remaining)
                guard stripped.hasPrefix("\\A ") || stripped.hasPrefix("\\exists ")
                  || stripped.hasPrefix("\\forall ") || stripped.hasPrefix("\\exists ")
                else { break }
                let quantifierLength = stripped.hasPrefix("\\exists ") ? 8
                  : stripped.hasPrefix("\\forall ") ? 8 : 3
                let characters = Array(stripped)
                var depth = 0
                var colon: Int?
                for (index, character) in characters.enumerated() {
                  if "([{".contains(character) { depth += 1 }
                  if ")]}".contains(character) { depth = max(0, depth - 1) }
                  if depth == 0 && character == ":" { colon = index; break }
                }
                guard let colon else { break }
                let header = String(characters[quantifierLength..<colon])
                  .trimmingCharacters(in: .whitespaces)
                let headerParts = header.components(separatedBy: "\\in")
                var variables = headerParts[0].split(separator: ",")
                  .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let domain = headerParts.count > 1
                  ? " \\in " + headerParts.dropFirst().joined(separator: "\\in")
                    .trimmingCharacters(in: .whitespaces) : ""
                var consumed: [String] = []
                while nameIndex < newNames.count && !variables.isEmpty {
                  let old = variables.removeFirst()
                  substitutions.append((old, newNames[nameIndex]))
                  consumed.append(old)
                  nameIndex += 1
                }
                let quantifier = String(characters[0..<quantifierLength]).trimmingCharacters(in: .whitespaces)
                let inner = String(characters[(colon + 1)...]).trimmingCharacters(in: .whitespaces)
                if variables.isEmpty {
                  remaining = inner
                } else {
                  remaining = "\(quantifier) \(variables.joined(separator: ", "))\(domain) : \(inner)"
                }
              }
              var substituted = stripOuterParentheses(remaining)
              for (old, new) in substitutions {
                substituted = substituted.replacingOccurrences(
                  of: "\\b" + NSRegularExpression.escapedPattern(for: old) + "\\b",
                  with: new, options: .regularExpression)
              }
              active = substituted
              cursor = stop
              continue
            }
            let isQedStep = body.first?.text == "QED" || body.isEmpty
            var stepAssumptions = assumptions
            var sufficesAssumptions: [String] = []
            var pickAssumptions: [String] = []
            var isSuffices = false
            var isCase = false
            if body.first?.text == "USE" || body.first?.text == "HIDE" {
              let isUse = body.first?.text == "USE"
              let rest = Array(tokens[(cursor + 2)..<stop])
              var position = 0
              var only = false
              if position < rest.count && rest[position].text == "ONLY" {
                only = true
                position += 1
              }
              let defIndex = rest[position...].firstIndex { ["DEF", "DEFS"].contains($0.text) }
              let factTokens = Array(rest[position..<(defIndex ?? rest.count)])
              let defTokens = defIndex.map { Array(rest[($0 + 1)...]) } ?? []
              if isUse && only {
                assumptions = assumptions.filter { $0.hasPrefix("NEW ") }
              }
              if isUse {
                for fact in splitTokenList(factTokens) {
                  guard let first = fact.first, let last = fact.last else { continue }
                  let claim = text(first, last)
                  if token.line >= options.start && token.line <= options.end {
                    steps.append((step, claim, assumptions, [first, last]))
                  }
                  assumptions.append(claim + " ")
                }
              } else {
                for fact in splitTokenList(factTokens) {
                  guard let first = fact.first, let last = fact.last else { continue }
                  let claim = text(first, last)
                  assumptions.removeAll {
                    $0.trimmingCharacters(in: .whitespaces) == claim
                  }
                }
              }
              for name in defTokens where name.kind == .identifier {
                if isUse {
                  if let definition = definitions[name.text] { assumptions.append(definition) }
                } else {
                  assumptions.removeAll { $0.hasPrefix(name.text + " == ") }
                }
              }
              cursor = stop
              continue
            }
            if body.first?.text == "DEFINE"
              || body.contains(where: { $0.text == "==" })
            {
              var definitionTokens = Array(body)
              if definitionTokens.first?.text == "DEFINE" { definitionTokens.removeFirst() }
              for segment in definitionSegments(definitionTokens) {
                guard let first = segment.first, let last = segment.last else { continue }
                assumptions.append(text(first, last))
              }
              cursor = stop
              continue
            }
            if body.first?.text == "WITNESS", let parsed = existentialBody(active) {
              let witness = text(tokens[cursor + 2], tokens[stop - 1])
              let substituted = parsed.body.replacingOccurrences(
                of: "\\b" + NSRegularExpression.escapedPattern(for: parsed.variable) + "\\b",
                with: witness, options: .regularExpression)
              let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
              let level = normalized.prefix { $0 != ">" } + ">"
              let isAnonymous = normalized == level
              let label = isAnonymous ? "\(level)_a\(unitIndex + 2)" : normalized
              let cited = assumptions + [label + " "]
              if token.line >= options.start && token.line <= options.end {
                steps.append((step, active, cited, [token]))
              }
              active = substituted
              cursor = stop
              continue
            }
            if body.first?.text == "CASE" {
              let expression = text(tokens[cursor + 2], tokens[stop - 1])
              let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
              let level = normalized.prefix { $0 != ">" } + ">"
              let isAnonymous = normalized == level
              if isAnonymous { stepAssumptions.append(expression + " ") }
              goal = active
              isCase = true
            }
            if body.first?.text == "HAVE" {
              let expression = text(tokens[cursor + 2], tokens[stop - 1])
              if let consequent = implicationConsequent(active) {
                let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
                let level = normalized.prefix { $0 != ">" } + ">"
                let isAnonymous = normalized == level
                let label = isAnonymous ? "\(level)_a\(unitIndex + 2)" : normalized
                let cited = assumptions + [label + " "]
                if token.line >= options.start && token.line <= options.end {
                  steps.append((step, label, cited, [token]))
                  steps.append((step, active, cited, [token]))
                }
                if isAnonymous { assumptions.append(expression + " ") }
                active = consequent
                cursor = stop
                continue
              }
            }
            if body.first?.text == "PICK" {
              let rest = text(tokens[cursor + 2], tokens[stop - 1])
              goal = "\\E " + rest
              let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
              if parts.count == 2 {
                pickAssumptions.append(
                  "NEW CONSTANT " + parts[0].trimmingCharacters(in: .whitespaces))
                pickAssumptions.append(
                  parts[1].trimmingCharacters(in: .whitespaces) + " ")
              }
            } else if body.first?.text == "SUFFICES" {
              var start = cursor + 2
              if start < stop && tokens[start].text == "SUFFICES" { start += 1 }
              let parsed: (claim: String, assumptions: [String])
              if start < stop && ["ASSUME", "PROVE"].contains(tokens[start].text) {
                parsed = statement(start, stop)
              } else {
                parsed = (claim: text(tokens[start], tokens[stop - 1]), assumptions: [])
              }
              let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
              let level = normalized.prefix { $0 != ">" } + ">"
              let isAnonymous = normalized == level
              let label = isAnonymous ? "\(level)_a\(unitIndex + 2)" : normalized
              let oldActive = active
              goal = oldActive
              active = parsed.claim
              stepAssumptions += [label + " "]
              sufficesAssumptions = parsed.assumptions
              isSuffices = true
            } else if body.first?.text == "ASSUME" {
              let parsed = statement(cursor + 1, stop)
              goal = parsed.claim
              stepAssumptions += parsed.assumptions
            } else if isCase {
              goal = active
            } else {
              goal = isQedStep ? active : text(tokens[cursor + 1], tokens[stop - 1])
            }
            cursor = stop
            if cursor < last && tokens[cursor].text == "PROOF" { cursor += 1 }
            if cursor < last && tokens[cursor].kind == .step && isQedStep {
              continue
            }
            let proofStart = cursor
            if cursor < last && ["BY", "OBVIOUS", "OMITTED"].contains(tokens[cursor].text) {
              cursor += 1
              if tokens[proofStart].text == "BY" {
                while cursor < last
                  && (tokens[cursor].line == tokens[proofStart].line || tokens[cursor - 1].text == ","
                    || tokens[cursor - 1].text == "BY")
                { cursor += 1 }
              }
            }
            steps.append((step, goal, stepAssumptions, Array(tokens[proofStart..<cursor])))
            if isSuffices {
              assumptions += sufficesAssumptions
            } else if !pickAssumptions.isEmpty {
              assumptions += pickAssumptions
            } else if isCase {
              let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
              let level = normalized.prefix { $0 != ">" } + ">"
              if normalized == level { assumptions.append("\(level)_a\(unitIndex + 2) ") }
            } else if !isQedStep {
              let normalized = String(token.text.reversed().drop { $0 == "." }.reversed())
              let level = normalized.prefix { $0 != ">" } + ">"
              let isAnonymous = normalized == level
              if isAnonymous {
                assumptions.append("\(level)_a\(unitIndex + 2) ")
              }
            }
            if cursor >= last || tokens[cursor].kind != .step { break }
            continue
          }
          let proofStart = cursor
          if cursor < last && ["BY", "OBVIOUS", "OMITTED"].contains(tokens[cursor].text) {
            cursor += 1
            if tokens[proofStart].text == "BY" {
              while cursor < last
                && (tokens[cursor].line == tokens[proofStart].line || tokens[cursor - 1].text == ","
                  || tokens[cursor - 1].text == "BY")
              { cursor += 1 }
            }
          }
          steps.append((step, goal, assumptions, Array(tokens[proofStart..<cursor])))
          if cursor >= last || tokens[cursor].kind != .step { break }
        }
        if steps.isEmpty { steps.append((step, claim, context, [])) }
        for (step, goal, assumptions, proof) in steps.reversed() {
          let locus: ProofSpan
          if let firstProof = proof.first {
            if firstProof.kind == .step {
              locus = step
            } else if ["BY", "OBVIOUS", "OMITTED"].contains(firstProof.text) {
              locus = ProofSpan(firstProof)
            } else {
              locus = ProofSpan(firstProof, proof.last)
            }
          } else {
            locus = step
          }
          guard locus.first.line >= options.start && locus.last.endLine <= options.end else {
            continue
          }
          if proof.isEmpty || proof.first?.text == "OMITTED" {
            report.gaps.append(
              ProofGap(theorem: tokens[start], span: locus, omitted: !proof.isEmpty))
            report.goals.append(nil)
            continue
          }
          let isPlainSupport = proof.first?.kind != .step
            && !["BY", "OBVIOUS", "OMITTED"].contains(proof.first?.text ?? "")
          if isPlainSupport {
            report.goals.append(ProofGoal(span: locus, context: assumptions, claim: goal))
            continue
          }
          var visible = assumptions
          let references = proof.dropFirst().filter { $0.text != "ONLY" }
          let defIndex = references.firstIndex { ["DEF", "DEFS"].contains($0.text) }
          let facts = defIndex.map { references[..<$0] } ?? references[...]
          if let defIndex {
            for reference in references[references.index(after: defIndex)...]
            where reference.text != "," && reference.text != "MODULE" {
              if let definition = definitions[reference.text] {
                visible.append(definition)
              } else if declarations.contains(reference.text) {
                outputs.append(
                  ProofOutput(
                    channel: .toolbox,
                    text: "\(locationText(reference))\n\"\(reference.text)\" is not a definition and cannot be used in a DEF clause."
                  ))
              } else if reference.kind == .identifier {
                outputs.append(
                  ProofOutput(
                    channel: .stderr,
                    text: "\(locationText(reference))\nIgnored unexpandable identifier \"\(reference.text)\" in BY DEF.\n"
                  ))
              }
            }
          }
          var support: [ProofGoal] = []
          for fact in facts.split(whereSeparator: { $0.text == "," }) {
            guard let first = fact.first, let last = fact.last else { continue }
            var assertion = text(first, last)
            if first.kind == .step && qedLabels.contains(assertion) {
              outputs.append(
                ProofOutput(
                  channel: .toolbox,
                  text: "\(locationText(first, last))\nWarning: \(assertion) does not introduce any assumptions. It does not make sense to use it here.\n"
                ))
              assertion = "TRUE"
            }
            support.append(
              ProofGoal(span: ProofSpan(first, last), context: visible, claim: assertion))
            visible.append(assertion + " ")
          }
          report.goals.append(ProofGoal(span: locus, context: visible, claim: goal))
          report.goals += support.map(Optional.some)
        }
        if let name { definitions[name.name] = "\(name.name) == \(claim)" }
      default: break
      }
    }
    processModuleEvents(before: Int.max)
    return [report] + children
  }
}

private func collectModules(_ module: ModuleSyntax, into modules: inout [String: ModuleSyntax]) {
  modules[module.name.name] = module
  for unit in module.units {
    if case .module(let child) = unit { collectModules(child, into: &modules) }
  }
}


private let standardModuleNames: Set<String> = [
  "Naturals", "Integers", "Reals", "Sequences", "FiniteSets", "TLC", "TLAPS",
  "Bags", "Json", "Randomization", "RealTime", "TLCExt", "Toolbox",
]

private let reservedKeywords: Set<String> = [
  "ASSUME", "ASSUMPTION", "AXIOM", "CASE", "CHOOSE", "CONSTANT", "CONSTANTS", "ELSE", "EXCEPT",
  "EXTENDS", "IF", "IN", "INSTANCE", "LET", "LOCAL", "MODULE", "OTHER", "THEN", "THEOREM",
  "LEMMA", "PROPOSITION", "COROLLARY", "VARIABLE", "VARIABLES", "WITH", "DOMAIN", "ENABLED",
  "SUBSET", "UNCHANGED", "UNION", "BY", "HAVE", "HIDE", "LAMBDA", "NEW", "OBVIOUS", "OMITTED",
  "PICK", "PROOF", "PROVE", "QED", "RECURSIVE", "STATE", "SUFFICES", "TAKE", "TEMPORAL", "USE",
  "WITNESS", "ACTION", "DEFINE", "ONLY", "DEF", "DEFS",
]

private let builtinNames: Set<String> = [
  "TRUE", "FALSE", "BOOLEAN", "STRING", "Nat", "Int", "Real", "Seq", "Len", "Append", "Head",
  "Tail", "SubSeq", "SelectSeq", "DOMAIN", "SUBSET", "UNION", "ENABLED", "UNCHANGED", "Print",
  "PrintT", "Assert", "TLCGet", "TLCSet", "Permutations", "SortSeq", "RandomElement", "Any",
  "ToString", "Cardinality", "IsFiniteSet", "Max", "Min", "Range", "BSeq", "Cat", "IsInfinite",
]

private func writeStderr(_ text: String) {
  FileHandle.standardError.write(Data(text.utf8))
}

private func abnormalFailure(_ options: ProofArguments, _ failure: String, notes: [String]) -> Int {
  var text = notes.map { $0.hasSuffix("\n") ? $0 : $0 + "\n" }.joined()
  text += " tlapm ending abnormally with Failure(\"\(failure)\")\n\n"
  writeStderr(text)
  if options.toolbox {
    let message = notes.joined(separator: "\n")
    toolboxMessage(["type:warning", "msg:\(message)"])
  }
  return 3
}

private func referenceSpan(_ source: ProofSource, _ first: Token, _ last: Token) -> String {
  "File \"\(source.file)\", \(ProofSpan(first, last).description):"
}

private func validateTab(_ source: ProofSource, _ options: ProofArguments) -> Int? {
  guard let line = source.lines.enumerated().first(where: { $0.element.contains("\t") }) else {
    return nil
  }
  let column = (line.element.firstIndex(of: "\t") ?? 0) + 1
  let location = "File \"\(source.file)\", line \(line.offset + 1), character \(column)"
  let notes = [
    "\(location)\nUnexpected TAB character. TLAPS does not handle TAB characters in source files.",
    "\(location)\nUnexpected EOF",
    "File \"<unknown>\":\nError: Could not parse \"\(source.file)\" successfully.",
  ]
  return abnormalFailure(options, "Module.Parser.parse_file", notes: notes)
}

private func validateRecursive(_ source: ProofSource, _ options: ProofArguments) -> Int? {
  for index in 1..<max(source.tokens.count, 1) - 1 where source.tokens[index].text == "RECURSIVE" {
    let previous = source.tokens[0..<index].last(where: { $0.line == source.tokens[index].line })
    if let previous, previous.text == "LET" {
      let notes = [
        "File \"\(source.file)\", line \(previous.line), character \(max(1, previous.column - 1))\nUnexpected keyword RECURSIVE",
        "File \"<unknown>\":\nError: Could not parse \"\(source.file)\" successfully.",
      ]
      return abnormalFailure(options, "Module.Parser.parse_file", notes: notes)
    }
  }
  return nil
}

private func syntaxFailure(
  _ source: ProofSource, _ error: SyntaxError, _ options: ProofArguments
) -> Int {
  let tokens = source.tokens
  let position = tokens.firstIndex {
    $0.line > error.line || ($0.line == error.line && $0.column >= error.column)
  } ?? max(0, tokens.count - 1)
  let token = tokens.isEmpty ? Token(
    kind: .endOfFile, text: "<EOF>", line: error.line, column: error.column,
    endLine: error.line, endColumn: error.column) : tokens[position]
  let previous = position > 0 ? tokens[position - 1] : token
  var line = token.line
  var column = token.column
  var message = "Unexpected \(token.text)"
  if token.text == "====" || token.kind == .moduleEnd || token.kind == .separator {
    line = previous.line
    column = previous.endColumn + 1
    message = "Unexpected \(token.text)"
  } else if reservedKeywords.contains(token.text) {
    column = max(1, token.column - 1)
    message = "Unexpected keyword \(token.text)"
  } else if token.text == "=", previous.text == "!",
    let equals = tokens[..<position].last(where: { $0.line == token.line && $0.text == "==" })
  {
    line = equals.line
    column = equals.endColumn + 1
    message = "Unexpected operator ="
  }
  let notes = [
    "File \"\(source.file)\", line \(line), character \(column)\n\(message)",
    "File \"<unknown>\":\nError: Could not parse \"\(source.file)\" successfully.",
  ]
  return abnormalFailure(options, "Module.Parser.parse_file", notes: notes)
}

private func unitDefinitions(_ module: ModuleSyntax) -> (definitions: Set<String>, declarations: Set<String>, labels: Set<String>) {
  var definitions = Set<String>()
  var declarations = Set<String>()
  for unit in module.units {
    switch unit {
    case .constants(let names): declarations.formUnion(names.map(\.name))
    case .variables(let names): declarations.formUnion(names.map(\.name))
    case .definition(let definition): definitions.insert(definition.name.name)
    case .assumption(let name, _, _, _): if let name { declarations.insert(name.name) }
    default: break
    }
  }
  return (definitions, declarations, [])
}

private func validateModules(
  _ source: ProofSource, _ module: ModuleSyntax, known: [String: ModuleSyntax],
  directories: [String], options: ProofArguments
) -> Int? {
  var missing: [(String, Identifier)] = []
  for dependency in module.extends {
    if standardModuleNames.contains(dependency.name) || known[dependency.name] != nil { continue }
    if locate(dependency.name, directories: directories) != nil { continue }
    missing.append((dependency.name, dependency))
  }
  guard !missing.isEmpty else { return nil }
  var notes: [String] = []
  for (name, identifier) in missing.sorted(by: { $0.0 < $1.0 }) {
    let first = source.index(line: identifier.location.beginLine, column: identifier.location.beginColumn)
    let end = source.index(
      line: identifier.location.endLine, column: identifier.location.endColumn + 1) - 1
    notes.append(
      "\(referenceSpan(source, source.tokens[first], source.tokens[end]))\nError: Unknown module \"\(name)\"")
  }
  return abnormalFailure(options, "Module.Parser.load_module", notes: notes)
}

private func validateReferences(
  _ source: ProofSource, _ module: ModuleSyntax, options: ProofArguments
) -> Int? {
  let tokens = source.tokens
  let known = unitDefinitions(module)
  var labels = Set<String>()
  for index in 1..<max(tokens.count - 1, 1) where tokens[index].text == "::" {
    labels.insert(tokens[index - 1].text)
  }
  var definitions = known.definitions
  var declarations = known.declarations
  for unit in module.units {
    if case .constants(let names) = unit { declarations.formUnion(names.map(\.name)) }
    if case .definition(let definition) = unit { definitions.insert(definition.name.name) }
    if case .theorem(let name, _, _) = unit, let name { declarations.insert(name.name) }
  }
  for index in 1..<max(tokens.count - 1, 1) where tokens[index].text == "!" {
    let operatorToken = tokens[index - 1]
    let selector = tokens[index + 1]
    guard operatorToken.kind == .identifier, selector.kind != .symbol || selector.text != "!" else {
      continue
    }
    if !definitions.contains(operatorToken.text) && !declarations.contains(operatorToken.text)
      && !builtinNames.contains(operatorToken.text)
    {
      let note =
        "\(referenceSpan(source, operatorToken, selector))\nError: Operator \"\(operatorToken.text)\" not found"
      return abnormalFailure(options, "Expr.Anon: 1NUM", notes: [note])
    }
    if selector.kind == .identifier && !labels.contains(selector.text)
      && selector.text.first?.isUppercase != true
    {
      let location = referenceSpan(source, operatorToken, selector)
      let notes = [
        "\(location)\nError: Could not find label \(selector.text)",
        "\(location)\nError: Could not resolve subexpression reference",
      ]
      return abnormalFailure(options, "Expr.Anon: 2", notes: notes)
    }
  }
  return nil
}

private func validateHide(
  _ source: ProofSource, _ module: ModuleSyntax, options: ProofArguments
) -> Int? {
  let tokens = source.tokens
  let theoremRanges = module.units.compactMap { unit -> ClosedRange<Int>? in
    if case .theorem(_, _, let location) = unit {
      return location.beginLine...location.endLine
    }
    return nil
  }
  let contextTexts: [String] = module.units.flatMap { unit -> [String] in
    switch unit {
    case .constants(let names): return names.map(\.name)
    case .variables(let names): return names.map(\.name)
    case .definition(let definition): return [definition.name.name]
    case .assumption(let name, let body, _, _):
      return [name?.name ?? ""] + [source.text(body.location)]
    default: return []
    }
  }
  for index in 0..<tokens.count where tokens[index].text == "HIDE" {
    let line = tokens[index].line
    if theoremRanges.contains(where: { $0.contains(line) }) { continue }
    if index > 0 && tokens[index - 1].line == line { continue }
    if index + 1 < tokens.count && ["DEF", "DEFS"].contains(tokens[index + 1].text) { continue }
    var stop = index + 1
    while stop < tokens.count && tokens[stop].line == line && tokens[stop].kind != .separator
      && tokens[stop].kind != .moduleEnd
    { stop += 1 }
    guard stop > index + 1 else { continue }
    let first = tokens[index + 1]
    let last = tokens[stop - 1]
    let fact = source.text(first, last)
    if contextTexts.contains(where: { $0 == fact || $0.hasSuffix("== \(fact)") }) { continue }
    let note =
      "\(referenceSpan(source, first, last))\nError: This expression does not appear in the context and cannot be hidden.\n"
    return abnormalFailure(options, "proof.Gen.set_expr", notes: [note, ""])
  }
  return nil
}

private func validateUnbound(
  _ source: ProofSource, _ module: ModuleSyntax, options: ProofArguments
) -> Int? {
  let known = unitDefinitions(module)
  for unit in module.units {
    guard case .theorem(_, let body, _) = unit, let body, body.operation == .name else { continue }
    let name = source.text(body.location)
    guard name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else {
      continue
    }
    if known.definitions.contains(name) || known.declarations.contains(name)
      || builtinNames.contains(name) || standardModuleNames.contains(name)
    { continue }
    let span = referenceSpan(source, source.tokens[source.index(
      line: body.location.beginLine, column: body.location.beginColumn)], source.tokens[source.index(
      line: body.location.endLine, column: body.location.endColumn + 1) - 1])
    return abnormalFailure(
      options, "Expr.Anon: 1NUM",
      notes: ["\(span)\nError: Operator \"\(name)\" not found"])
  }
  return nil
}

private func locate(_ name: String, directories: [String]) -> String? {
  let file = name.hasSuffix(".tla") ? name : name + ".tla"
  let explicit = file.hasPrefix("/") || file.hasPrefix("./") || file.hasPrefix("../")
  let paths = explicit ? [file] : directories.map { ($0 as NSString).appendingPathComponent(file) }
  return paths.first(where: FileManager.default.fileExists)
}

func inspectProofs(_ options: ProofArguments) throws -> Int {
  let directories =
    ["."] + options.includes + options.files.map { ($0 as NSString).deletingLastPathComponent }
  var reports: [ProofReport] = []
  for file in options.files.reversed() {
    guard let path = locate(file, directories: directories) else {
      proofError(
        "File \"<unknown>\":\nError: File \"\(file)\" not found\n tlapm ending abnormally with Failure(\"Module.Parser.parse_file\")\n"
      )
      if options.toolbox {
        toolboxMessage(["type:warning", "msg:File \"<unknown>\"\n\nFile \(file) not found\n\n"])
      }
      return 3
    }
    let input = try String(contentsOfFile: path, encoding: .utf8)
    let source: ProofSource
    do { source = try ProofSource(file: path, text: input, options: options) } catch let error as SyntaxError {
      return abnormalFailure(
        options, "Module.Parser.parse_file",
        notes: [
          "File \"\(path)\", line \(error.line), character \(error.column)\n\(error.message)",
          "File \"<unknown>\":\nError: Could not parse \"\(path)\" successfully.",
        ])
    }
    if let status = validateTab(source, options) { return status }
    if let status = validateRecursive(source, options) { return status }
    let parsedModules: [ModuleSyntax]
    do { parsedModules = try Parser.parseFile(input) } catch let error as SyntaxError {
      return syntaxFailure(source, error, options)
    }
    for module in parsedModules {
      var knownModules: [String: ModuleSyntax] = [:]
      collectModules(module, into: &knownModules)
      var definitions: [String: String] = [:]
      for dependency in module.extends {
        guard let dependencyPath = locate(dependency.name, directories: directories) else { continue }
        let dependencyInput = try String(contentsOfFile: dependencyPath, encoding: .utf8)
        let dependencySource = try ProofSource(
          file: dependencyPath, text: dependencyInput, options: options)
        for dependencyModule in try Parser.parseFile(dependencyInput) {
          collectModules(dependencyModule, into: &knownModules)
          for unit in dependencyModule.units {
            if case .definition(let definition) = unit {
              definitions[definition.name.name] = dependencySource.text(definition.location)
            }
          }
        }
      }
      for (name, known) in knownModules { source.modules[name] = known }
      if let status = validateModules(
        source, module, known: knownModules, directories: directories, options: options)
      { return status }
      if let status = validateReferences(source, module, options: options) { return status }
      if let status = validateHide(source, module, options: options) { return status }
      if let status = validateUnbound(source, module, options: options) { return status }
      let modules = source.read(module, definitions: definitions)
      source.flushOutputs(options)
      if let report = modules.first,
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent != report.name
      {
        let message =
          "\(report.location) :\nWarning: module name \"\(report.name)\" does not match file name \"\((path as NSString).lastPathComponent)\"."
        if options.toolbox {
          toolboxMessage(["type:warning", "msg:\(message)"])
        } else {
          proofError(message)
        }
      }
      reports += modules
    }
  }
  let statuses = reports.map { $0.emit(options) }
  if options.processing {
    proofError("Error: proof verification requires TLAPM. Install TLAPS and put tlapm on the PATH.")
    return 3
  }
  return statuses.filter { $0 != 0 }.min() ?? 0
}
