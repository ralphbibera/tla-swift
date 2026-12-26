import XCTest
@testable import TLA

final class TlapmLibraryTests: XCTestCase {
  func testStandardLibraryModules() {
    let expected: [String: String] = [
      "TLAPS": "b6d75ad96a2f664b16f785e68dda8728",
      "Bags": "94c8ee27f7236daed7fa64de3b188883",
      "BagsTheorems": "3016d418808bad056d402fffa1fcc353",
      "FiniteSets": "307d069e66c075fc52736ffd511eadbb",
      "FiniteSetTheorems": "c3139fae965290804fa75f63d572fda9",
      "Folds": "108754b1274a0dc387eabbdbce37d0aa",
      "Functions": "6ab2fe013c3e22903411d9c1b980b0ea",
      "FunctionTheorems": "9f4f5094524fe9163bf1e59393fbf707",
      "NaturalsInduction": "6850f40dd51c332ca9d76edc92ef56f8",
      "RealTime": "f3d1f6dc31297847ec3df9814673e838",
      "SequenceTheorems": "6257dde1d492f465e3ed43171c8937c3",
      "WellFoundedInduction": "2a44b055e55cd52a28883cc174a68361",
    ]
    XCTAssertEqual(Set(TLAPM_LIBRARY.keys), Set(expected.keys))
    for (name, digest) in expected {
      let source = TLAPM_LIBRARY[name]
      XCTAssertNotNil(source, name)
      XCTAssertEqual(getMd5(source ?? ""), digest, name)
    }
  }
}
