import Foundation

struct SyntaxPragmaReader {
  let tokens: [SyntaxToken]
  var cursor: Int
  let file: String
  let pragmas: Pragmas

  init(tokens: [SyntaxToken], cursor: Int, file: String, pragmas: Pragmas) {
    self.tokens = tokens
    self.cursor = cursor
    self.file = file
    self.pragmas = pragmas
  }

  private func peek(_ offset: Int = 0) -> SyntaxToken {
    let index = cursor + offset
    if index < tokens.count { return tokens[index] }
    if let last = tokens.last {
      return SyntaxToken(
        kind: .end, text: "", line: last.line, column: last.endColumn, endColumn: last.endColumn)
    }
    return SyntaxToken(kind: .end, text: "", line: 0, column: 0, endColumn: 0)
  }

  private func isAt(_ text: String, _ offset: Int = 0) -> Bool {
    let token = peek(offset)
    return token.text == text && token.kind != .string && token.kind != .end
  }

  private func describe(_ token: SyntaxToken) -> String {
    token.kind == .end ? "end of input" : "\"\(token.text)\""
  }

  private func unexpected(_ message: String, _ token: SyntaxToken? = nil) -> SyntaxParseError {
    let target = token ?? peek()
    return SyntaxParseError(
      "\(message) at line \(target.line), column \(target.column)", reason: message,
      line: target.line, column: target.column, isEnd: target.kind == .end)
  }

  @discardableResult
  private mutating func advance() -> SyntaxToken {
    let token = peek()
    cursor += 1
    return token
  }

  private mutating func accept(_ text: String) -> Bool {
    if !isAt(text) { return false }
    cursor += 1
    return true
  }

  @discardableResult
  private mutating func expect(_ text: String) throws -> SyntaxToken {
    if !accept(text) { throw unexpected("Expected \"\(text)\" but found \(describe(peek()))") }
    return tokens[cursor - 1]
  }

  private mutating func expectExpressionIdentifier() throws -> String {
    let token = peek()
    if token.kind != .identifier {
      throw unexpected("Expected an identifier but found \(describe(token))")
    }
    cursor += 1
    return token.text
  }

  private mutating func expectIdentifier() throws -> String {
    let token = peek()
    if token.kind == .identifier && token.text == "@" {
      throw unexpected(
        "The @ symbol has special syntactic meaning and cannot be used as an ordinary declared identifier",
        token)
    }
    return try expectExpressionIdentifier()
  }

  mutating func readOldMethod(_ owner: AnyObject?) {
    guard isAt("(*{"), isAt("by", 1) else { return }
    let saved = cursor
    do {
      cursor += 2
      var depth = 0
      var outer: OldMethod? = nil
      repeat {
        _ = try expect("(")
        let name = try expectExpressionIdentifier()
        depth += 1
        if name != "zenon" && name != "isabelle" {
          guard let known = pragmas.oldNames[name] else {
            throw unexpected("Expected a prover method", tokens[cursor - 1])
          }
          if outer == nil { outer = OldMethod(name: known, tactic: nil, timeout: nil) }
          break
        }
        if name == "isabelle" {
          if peek().kind != .string { throw unexpected("Expected an Isabelle tactic") }
          let tactic = advance().text
          if outer == nil { outer = OldMethod(name: name, tactic: tactic, timeout: nil) }
        }
        if outer == nil { outer = OldMethod(name: name, tactic: nil, timeout: nil) }
        let number = peek()
        if number.kind == .number || number.kind == .decimal {
          _ = advance()
          if depth == 1 { outer?.timeout = getNumeralValue(number.text) }
        }
        if name == "isabelle" { break }
      } while isAt("(")
      while depth > 0 {
        _ = try expect(")")
        depth -= 1
      }
      _ = try expect("}*)")
      if let outer, let owner {
        pragmas.methods[ObjectIdentifier(owner)] = outer
      }
    } catch {
      cursor = saved
    }
  }

  mutating func readProofMethod(_ owner: AnyObject, _ suppression: SyntaxToken?) {
    if let suppression {
      pragmas.suppressions[ObjectIdentifier(owner)] = SourceASTToken(
        text: suppression.text,
        location: Locus(
          file: file, startLine: suppression.line, startColumn: suppression.column,
          endLine: suppression.line, endColumn: suppression.column))
    }
    readOldMethod(owner)
  }

  private mutating func parseValue() throws -> PragmaValue {
    if accept("@") { return .default }
    let token = peek()
    if token.kind == .string { return .string(advance().text) }
    if token.kind == .number || token.kind == .decimal {
      return .float(getNumeralValue(advance().text))
    }
    throw unexpected("Expected a method value")
  }

  private mutating func parseSetting() throws -> PragmaSetting {
    let hint = try expectIdentifier()
    let token = tokens[cursor - 1]
    _ = try expect(":")
    let value = try parseValue()
    return PragmaSetting(
      hint: hint, value: value,
      location: Locus(
        file: file, startLine: token.line, startColumn: token.column, endLine: token.line,
        endColumn: token.endColumn + 1))
  }

  private mutating func parseSettingList() throws -> [PragmaSetting] {
    var items = [try parseSetting()]
    while isAt(";") {
      let saved = cursor
      cursor += 1
      do {
        items.append(try parseSetting())
      } catch {
        cursor = saved
        break
      }
    }
    return items
  }

  mutating func parseNewMethod() -> [[PragmaSetting]]? {
    let saved = cursor
    do {
      cursor += 1
      var groups: [[PragmaSetting]] = []
      while accept("by") || accept("set") {
        _ = try expect("(")
        groups.append(try parseSettingList())
        _ = try expect(")")
      }
      _ = try expect("}*)")
      return groups
    } catch {
      cursor = saved
      return nil
    }
  }
}
