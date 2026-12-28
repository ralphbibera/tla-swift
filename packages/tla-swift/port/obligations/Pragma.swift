import Foundation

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

private let oldMethods: [String: String] = [
  "smt": "smt", "cvc3": "cvc3", "yices": "yices", "z3": "z3", "cooper": "cooper",
  "presburger": "cooper", "fail": "fail", "smt2lib": "smt", "smt2z3": "z3", "smt3": "smt",
  "z33": "z3", "cvc33": "cvc33", "yices3": "yices3", "verit": "verit", "zipper": "zipper",
  "spass": "spass", "tptp": "tptp", "ls4": "ls4", "expandenabled": "expandenabled",
  "expandcdot": "expandcdot", "autouse": "autouse", "lambdify": "lambdify",
  "enabledaxioms": "enabledaxioms", "levelcomparison": "levelcomparison", "trivial": "trivial",
]

final class Pragmas {
  let file: String
  let oldNames: [String: String] = oldMethods
  let settings = WeakMap<Definition, [[PragmaSetting]]>()
  let methods = WeakMap<AnyObject, OldMethod>()
  let suppressions = WeakMap<AnyObject, Token>()

  init(file: String) { self.file = file }
}

func createPragmas(_ file: String) -> Pragmas {
  Pragmas(file: file)
}
