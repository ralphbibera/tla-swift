struct PragmaSetting {
  let hint: String
  let value: PragmaValue
  let location: Locus
}

enum PragmaValue {
  case `default`
  case string(String)
  case float(Double)
}

struct OldMethod {
  var name: String
  var tactic: String?
  var timeout: Double?
}

let OLD_METHODS: [String: String] = [
  "smt": "smt", "cvc3": "cvc3", "yices": "yices", "z3": "z3", "cooper": "cooper",
  "presburger": "cooper", "fail": "fail", "smt2lib": "smt", "smt2z3": "z3", "smt3": "smt",
  "z33": "z3", "cvc33": "cvc33", "yices3": "yices3", "verit": "verit", "zipper": "zipper",
  "spass": "spass", "tptp": "tptp", "ls4": "ls4", "expandenabled": "expandenabled",
  "expandcdot": "expandcdot", "autouse": "autouse", "lambdify": "lambdify",
  "enabledaxioms": "enabledaxioms", "levelcomparison": "levelcomparison", "trivial": "trivial",
]

typealias PragmaSettings = [PragmaSetting]

struct SourceASTToken {
  var text: String
  var location: Locus?
}

final class Pragmas {
  let file: String
  var oldNames: [String: String] = OLD_METHODS
  var settings: [ObjectIdentifier: [[PragmaSetting]]] = [:]
  var methods: [ObjectIdentifier: OldMethod] = [:]
  var suppressions: [ObjectIdentifier: SourceASTToken] = [:]

  init(file: String) { self.file = file }
}

func createPragmas(_ file: String) -> Pragmas {
  Pragmas(file: file)
}
