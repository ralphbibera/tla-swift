import XCTest

@testable import TLA

final class IsabelleEncodeTests: XCTestCase {
  private func internalBuiltin(_ builtin: ProofBuiltin) -> Expr {
    Expr(.internal(builtin))
  }

  private func freshSequence() -> Sequent {
    let fresh = Hyp(
      .fresh(
        FreshHyp(
          name: "x", shape: 0, level: .constant, domain: internalBuiltin(.nat),
          domainVisibility: .visible)))
    let equality = Expr(
      .apply(
        operator: internalBuiltin(.eq),
        args: [Expr(.ix(1)), internalBuiltin(.nat)]))
    return Sequent(context: [fresh], active: equality)
  }

  func testIsabelleEncoding() throws {
    let header = """
      (* automatically generated -- do not edit manually *)
      theory Test imports Constant Zenon begin
      consts
        "isReal" :: c
        "isa_slas_a" :: "[c,c] => c"
        "isa_bksl_diva" :: "[c,c] => c"
        "isa_perc_a" :: "[c,c] => c"
        "isa_peri_peri_a" :: "[c,c] => c"
        "isInfinity" :: c
        "isa_lbrk_rbrk_a" :: "[c] => c"
        "isa_less_more_a" :: "[c] => c"
      """
    var output = ""
    try encodeIsabelle(
      7, freshSequence(), "simp", "Test",
      IsabelleObligationSource(location: "file.tla:1", fingerprint: "abc"),
      { output += $0 })
    XCTAssertEqual(
      output,
      header + "\n\n" + """
        (* Generated from file.tla:1 *)
        lemma ob'7: (* abc *)
        fixes x
        assumes x_in : "(x \\<in> (Nat))"
        shows "(((x) = (Nat)))"(is "PROP ?ob'7")
        proof -
        show "PROP ?ob'7"
        using assms by simp
        qed
        end
        """ + "\n")
  }
}
