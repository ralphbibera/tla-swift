enum Fixity { case prefix, infix, postfix }

struct OperatorInfo {
  let low: Int
  let high: Int
  let isLeftAssociative: Bool
  let fixity: Fixity
}

enum Operators {
  static let table: [String: OperatorInfo] = {
    var table: [String: OperatorInfo] = [:]
    func add(_ fixity: Fixity, _ low: Int, _ high: Int, left: Bool = false, _ names: String) {
      for name in names.split(separator: " ") {
        table[String(name)] = OperatorInfo(
          low: low, high: high, isLeftAssociative: left, fixity: fixity)
      }
    }
    add(.postfix, 150, 150, "' ^+ ^* ^#")
    add(.prefix, 120, 120, "-.")
    add(.prefix, 40, 40, left: true, "\\lnot")
    add(.prefix, 40, 150, "[] <> ENABLED UNCHANGED")
    add(.prefix, 80, 80, "SUBSET UNION")
    add(.prefix, 90, 90, "DOMAIN")
    add(.infix, 140, 140, "^ ^^")
    add(.infix, 130, 130, "/ //")
    add(.infix, 130, 130, left: true, "* ** && & \\odot \\otimes")
    add(.infix, 130, 130, "\\oslash \\div")
    add(.infix, 110, 110, left: true, "- -- \\ominus")
    add(.infix, 100, 100, left: true, "+ ++ \\oplus")
    add(.infix, 100, 110, left: true, "| || %%")
    add(.infix, 100, 110, "%")
    add(.infix, 50, 50, "= /= < > \\leq \\geq \\in \\notin \\subseteq |- |= -| =| := ::=")
    add(
      .infix, 50, 50,
      "\\prec \\preceq \\succ \\succeq \\ll \\gg \\sim \\simeq \\asymp \\subset \\supset \\supseteq")
    add(
      .infix, 50, 50,
      "\\approx \\cong \\sqsubset \\sqsubseteq \\sqsupset \\sqsupseteq \\doteq \\propto")
    add(.infix, 30, 30, left: true, "\\land \\lor")
    add(.infix, 20, 20, "~> \\equiv -+->")
    add(.infix, 10, 10, "=>")
    add(.infix, 50, 140, left: true, "\\cdot")
    add(.infix, 100, 130, left: true, "\\times")
    add(.infix, 80, 80, "\\")
    add(.infix, 80, 80, left: true, "\\intersect \\union")
    add(.infix, 90, 90, "... ..")
    add(.infix, 90, 130, left: true, "$$ $ ?? ##")
    add(.infix, 90, 130, "!!")
    add(.infix, 60, 60, left: true, "@@")
    add(.infix, 70, 70, "<: :>")
    add(.infix, 130, 130, left: true, "\\o \\star \\bullet \\bigcirc")
    add(.infix, 90, 130, left: true, "\\sqcap \\sqcup \\uplus")
    add(.infix, 90, 140, "\\wr")
    return table
  }()

  private static let synonyms: [String: String] = [
    "~": "\\lnot", "\\neg": "\\lnot", "¬": "\\lnot", "□": "[]", "◇": "<>", "/\\": "\\land",
    "∧": "\\land", "\\/": "\\lor", "∨": "\\lor", "<=>": "\\equiv", "≡": "\\equiv", "⇔": "\\equiv",
    "#": "/=", "≠": "/=", "<=": "\\leq", "=<": "\\leq", "≤": "\\leq", ">=": "\\geq", "≥": "\\geq",
    "\\X": "\\times", "×": "\\times", "\\cap": "\\intersect", "∩": "\\intersect",
    "\\cup": "\\union", "∪": "\\union", "\\circ": "\\o", "∘": "\\o", "(+)": "\\oplus",
    "⊕": "\\oplus", "(-)": "\\ominus", "⊖": "\\ominus", "(.)": "\\odot", "⊙": "\\odot",
    "(/)": "\\oslash", "⊘": "\\oslash", "(\\X)": "\\otimes", "⊗": "\\otimes", "≈": "\\approx",
    "≔": ":=", "≍": "\\asymp", "◯": "\\bigcirc", "⩴": "::=", "●": "\\bullet", "⋅": "\\cdot",
    "≅": "\\cong", "÷": "\\div", "≐": "\\doteq", "‥": "..", "…": "...", "‼": "!!", "≫": "\\gg",
    "⇒": "=>", "∈": "\\in", "⫤": "=|", "↝": "~>", "≪": "\\ll", "⊣": "-|", "∉": "\\notin",
    "⇸": "-+->", "≺": "\\prec", "⪯": "\\preceq", "∝": "\\propto", "⁇": "??", "⊨": "|=", "⊢": "|-",
    "∼": "\\sim", "≃": "\\simeq", "⊓": "\\sqcap", "⊔": "\\sqcup", "⊏": "\\sqsubset",
    "⊑": "\\sqsubseteq", "⊐": "\\sqsupset", "⊒": "\\sqsupseteq", "⋆": "\\star", "⊂": "\\subset",
    "⊆": "\\subseteq", "≻": "\\succ", "⪰": "\\succeq", "⊃": "\\supset", "⊇": "\\supseteq",
    "⊎": "\\uplus", "‖": "||", "≀": "\\wr", "⁺": "^+",
    "≜": "==", "∃": "\\E", "\\exists": "\\E", "∀": "\\A", "\\forall": "\\A", "→": "->", "←": "<-",
    "↦": "|->", "〈": "<<", "⟨": "<<", "〉": ">>", "⟩": ">>", "∷": "::", "λ": "LAMBDA",
  ]

  static func canonical(_ name: String) -> String { synonyms[name] ?? name }
}
