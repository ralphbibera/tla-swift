import XCTest

@testable import TLA

final class SanyLexerTests: XCTestCase {
  private func lex(_ source: String, mode: String = "SPEC") -> [SanyToken] {
    let readToken = createSanyLexer(source, startMode: mode)
    var tokens: [SanyToken] = []
    while true {
      switch readToken() {
      case .token(let token):
        tokens.append(token)
        if token.kind == getKind("EOF") { return tokens }
      case .error(let error):
        XCTFail("Unexpected lexical error: \(error.message)")
        return tokens
      }
    }
  }

  func testEveryLiteralKindLexesToItsKind() {
    var seen: Set<Int> = []
    for (kind, entry) in SanyLexerTables.kinds.enumerated() {
      for image in entry.dropFirst() {
        guard SanyLexerTables.literalKinds[image] == kind else { continue }
        let tokens = lex(image)
        XCTAssertEqual(tokens.first?.kind, kind, "literal \(image) of kind \(entry[0])")
        XCTAssertEqual(tokens.first?.image, image, "literal \(image)")
        seen.insert(kind)
      }
    }
    XCTAssertFalse(seen.isEmpty)
  }

  func testIdentifierAndNumberKinds() {
    XCTAssertEqual(lex("_x1")[0].kind, getKind("IDENTIFIER"))
    XCTAssertEqual(lex("3abc")[0].kind, getKind("IDENTIFIER"))
    XCTAssertEqual(lex("Foo")[0].kind, getKind("IDENTIFIER"))
    XCTAssertEqual(lex("123")[0].kind, getKind("NUMBER_LITERAL"))
    XCTAssertEqual(lex("\\o17")[0].kind, getKind("NUMBER_LITERAL"))
    XCTAssertEqual(lex("\\b101")[0].kind, getKind("NUMBER_LITERAL"))
    XCTAssertEqual(lex("\\h1f")[0].kind, getKind("NUMBER_LITERAL"))
    XCTAssertEqual(lex("\"hi\\n\"")[0].kind, getKind("STRING_LITERAL"))
    XCTAssertEqual(lex("---- MODULE M ----", mode: "DEFAULT")[0].kind, getKind("_BM1"))
    XCTAssertEqual(lex("(* c *) x")[0].kind, getKind("IDENTIFIER"))
    XCTAssertEqual(lex("\\* c\nx")[0].kind, getKind("IDENTIFIER"))
  }

  func testTokenPositionsAndTabs() {
    let tokens = lex("---- MODULE M ----", mode: "DEFAULT")
    XCTAssertEqual(tokens[0].kind, getKind("_BM1"))
    XCTAssertEqual(tokens[0].beginLine, 1)
    XCTAssertEqual(tokens[0].beginColumn, 1)
    let tabbed = lex("\tx")
    XCTAssertEqual(tabbed[0].beginColumn, 9)
    XCTAssertEqual(getTabStop(0), 8)
    XCTAssertEqual(getTabStop(8), 16)
    XCTAssertEqual(getEndOfFile("ab\ncd").line, 2)
    XCTAssertEqual(getEndOfFile("ab\ncd").column, 2)
  }

  func testEscapeLexeme() {
    XCTAssertEqual(escapeLexeme("a\tb"), "a\\tb")
    XCTAssertEqual(escapeLexeme("\u{0}"), "")
    XCTAssertEqual(escapeLexeme("é"), "\\u00e9")
    XCTAssertEqual(escapeLexeme("\"x\""), "\\\"x\\\"")
  }

  func testLexicalErrors() {
    let readToken = createSanyLexer("¬ é", startMode: "SPEC")
    guard case .token = readToken() else { return XCTFail("missing first token") }
    guard case .error(let error) = readToken() else { return XCTFail("missing error") }
    XCTAssertTrue(error.message.hasPrefix("Lexical error at line 1"), error.message)
    let comment = createSanyLexer("(* open", startMode: "SPEC")
    guard case .error(let commentError) = comment() else { return XCTFail("missing comment error") }
    XCTAssertTrue(commentError.message.hasPrefix("Lexical error at line 1"), commentError.message)
  }

  func testSany174LexicalError() {
    let source = "---- MODULE M ----\nVARIABLE x\n===\n"
    XCTAssertNil(getSany174LexicalError(source))
    let bad = "---- MODULE M ----\nVARIABLE x\nS == \"\u{0101}\"\n===\n"
    XCTAssertNotNil(getSany174LexicalError(bad))
  }
}
