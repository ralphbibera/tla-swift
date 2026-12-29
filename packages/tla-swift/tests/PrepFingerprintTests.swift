import XCTest

@testable import TLA

final class PrepFingerprintTests: XCTestCase {
  private func num(_ integer: String) -> Expr { Expr(.num(integer: integer, fraction: "")) }

  func testFingerprintsMatchReferenceHashes() throws {
    let freshX = getFresh("x", .state)
    let fact3 = getFact(
      obApply(obInternal(.eq), [obIx(1), num("3")]), .visible, .now, nil)
    let s1 = Sequent(context: [freshX], active: obInternal(.true))
    let s2 = Sequent(
      context: [freshX, fact3],
      active: obApply(obInternal(.eq), [num("1"), num("2")]))
    let conjunction = obApply(
      obInternal(.conj),
      [
        obApply(obInternal(.eq), [num("1"), num("1")]),
        obApply(obInternal(.eq), [num("2"), num("2")]),
      ])
    let s3 = Sequent(
      context: [getFact(conjunction, .visible, .now, nil)], active: obInternal(.true))
    let definition = Defn(.operator(name: "A", body: obInternal(.true), shouldBindSelf: false))
    let hiddenDefn = Hyp(
      .defn(
        DefnHyp(
          definition: definition, whereDefined: .user, visibility: .hidden, isLocal: false)))
    let s4 = Sequent(
      context: [hiddenDefn], active: obApply(obInternal(.eq), [obIx(1), num("1")]))

    let cases: [(Sequent, String)] = [
      (s1, "89b94dbc59b2ff31da91da96fb58617d"),
      (s2, "e7940a146fe7b5da6d4fc1660772f9ce"),
      (s3, "21e7208880dbf2a28a2d73e9a71e9054"),
      (s4, "c75e25c8f9104e508044bf97fa672111"),
    ]
    for (sequent, expected) in cases {
      XCTAssertEqual(try getIsabelleFingerprint(sequent), expected)
      let printed = PrintedObligation(
        id: 1, locus: nil, initialText: nil, kind: .main, printing: nil,
        readSequent: { sequent }, method: nil, isEnabledAxiomsSound: nil)
      XCTAssertEqual(try getFingerprint(printed).key, expected)
    }
  }
}
