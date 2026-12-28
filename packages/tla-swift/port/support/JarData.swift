/// tla-ts src/tlc/jar-data.ts

let sanyOperatorSynonyms: [[String]] = [
  ["\\lnot", "~", "\\neg", "¬"],
  ["[]", "□"],
  ["<>", "◇"],
  ["\\land", "/\\", "∧"],
  ["\\lor", "\\/", "∨"],
  ["\\equiv", "<=>", "≡", "⇔"],
  ["/=", "#", "≠"],
  ["\\leq", "<=", "=<", "≤"],
  ["\\geq", ">=", "≥"],
  ["\\times", "\\X", "×"],
  ["\\intersect", "\\cap", "∩"],
  ["\\union", "\\cup", "∪"],
  ["\\o", "\\circ", "∘"],
  ["\\oplus", "(+)", "⊕"],
  ["\\ominus", "(-)", "⊖"],
  ["\\odot", "(.)", "⊙"],
  ["\\oslash", "(/)", "⊘"],
  ["\\otimes", "(\\X)", "⊗"],
  ["\\approx", "≈"],
  [":=", "≔"],
  ["\\asymp", "≍"],
  ["\\bigcirc", "◯"],
  ["::=", "⩴"],
  ["\\bullet", "●"],
  ["\\cdot", "⋅"],
  ["\\cong", "≅"],
  ["\\div", "÷"],
  ["\\doteq", "≐"],
  ["..", "‥"],
  ["...", "…"],
  ["!!", "‼"],
  ["\\gg", "≫"],
  ["=>", "⇒"],
  ["\\in", "∈"],
  ["=|", "⫤"],
  ["~>", "↝"],
  ["\\ll", "≪"],
  ["-|", "⊣"],
  ["\\notin", "∉"],
  ["-+->", "⇸"],
  ["\\prec", "≺"],
  ["\\preceq", "⪯"],
  ["\\propto", "∝"],
  ["??", "⁇"],
  ["|=", "⊨"],
  ["|-", "⊢"],
  ["\\sim", "∼"],
  ["\\simeq", "≃"],
  ["\\sqcap", "⊓"],
  ["\\sqcup", "⊔"],
  ["\\sqsubset", "⊏"],
  ["\\sqsubseteq", "⊑"],
  ["\\sqsupset", "⊐"],
  ["\\sqsupseteq", "⊒"],
  ["\\star", "⋆"],
  ["\\subset", "⊂"],
  ["\\subseteq", "⊆"],
  ["\\succ", "≻"],
  ["\\succeq", "⪰"],
  ["\\supset", "⊃"],
  ["\\supseteq", "⊇"],
  ["\\uplus", "⊎"],
  ["||", "‖"],
  ["\\wr", "≀"],
  ["^+", "⁺"],
]

private let synonyms: [String: String] = {
  var synonyms: [String: String] = [:]
  for names in sanyOperatorSynonyms {
    for synonym in names.dropFirst() { synonyms[synonym] = names[0] }
  }
  return synonyms
}()

func resolveSynonym(_ name: String) -> String {
  name.split(separator: "!", omittingEmptySubsequences: false)
    .map { synonyms[String($0)] ?? ($0 == "~" ? "\\lnot" : String($0)) }
    .joined(separator: "!")
}
