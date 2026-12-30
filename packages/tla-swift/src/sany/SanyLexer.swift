import Foundation

enum SanyLexerFailure: Error {
  case unknownTokenKind(String)
}

// An emulation of the token manager that JavaCC generates for SANY's grammar, javacc/tla+.jj.

final class SanyToken {
  var kind: Int
  let image: String
  let beginLine: Int
  let beginColumn: Int
  var next: SanyToken?

  init(kind: Int, image: String, beginLine: Int, beginColumn: Int, next: SanyToken? = nil) {
    self.kind = kind
    self.image = image
    self.beginLine = beginLine
    self.beginColumn = beginColumn
    self.next = next
  }
}

struct SanyLexicalError {
  let message: String
  let beginLine: Int
  let endLine: Int
}

enum SanyLexerResult {
  case token(SanyToken)
  case error(SanyLexicalError)
}

enum SanyLexerTables {
  static let kinds: [[String]] = [
    ["EOF"],
    ["BEGIN_PRAGMA"],
    ["_BM1"],
    ["NUMBER"],
    ["_BM2"],
    ["_BM0"],
    ["SEPARATOR"],
    ["END_MODULE"],
    ["ACTION", "ACTION", "ACTIONS"],
    ["ASSUME", "ASSUME"],
    ["BOXASSUME", "[]ASSUME"],
    ["ASSUMPTION", "ASSUMPTION", "AXIOM"],
    ["CASE", "CASE"],
    ["CHOOSE", "CHOOSE"],
    ["CONSTANT", "CONSTANT", "CONSTANTS"],
    ["ELSE", "ELSE"],
    ["EXCEPT", "EXCEPT"],
    ["EXISTS", "\\E", "\\exists", "∃"],
    ["EXTENDS", "EXTENDS"],
    ["FORALL", "\\A", "\\forall", "∀"],
    ["IF", "IF"],
    ["INSTANCE", "INSTANCE"],
    ["LET", "LET"],
    ["LETIN", "IN"],
    ["LOCAL", "LOCAL"],
    ["MODULE", "MODULE"],
    ["NEW", "NEW"],
    ["OTHER", "OTHER"],
    ["PROPOSITION", "PROPOSITION", "LEMMA", "COROLLARY"],
    ["SF", "SF_"],
    ["T_EXISTS", "\\EE"],
    ["T_FORALL", "\\AA"],
    ["THEN", "THEN"],
    ["BY", "BY"],
    ["ONLY", "ONLY"],
    ["DEFINE", "DEFINE"],
    ["DF", "DEF", "DEFS"],
    ["THEOREM", "THEOREM"],
    ["USE", "USE"],
    ["HIDE", "HIDE"],
    ["HAVE", "HAVE"],
    ["OBVIOUS", "OBVIOUS"],
    ["OMITTED", "OMITTED"],
    ["LAMBDA", "LAMBDA"],
    ["TAKE", "TAKE"],
    ["PROOF", "PROOF"],
    ["PROVE", "PROVE"],
    ["BOXPROVE", "[]PROVE"],
    ["QED", "QED"],
    ["RECURSIVE", "RECURSIVE"],
    ["STATE", "STATE"],
    ["TEMPORAL", "TEMPORAL", "TEMPORALS"],
    ["PICK", "PICK"],
    ["WITNESS", "WITNESS"],
    ["SUFFICES", "SUFFICES"],
    ["VARIABLE", "VARIABLE", "VARIABLES"],
    ["WF", "WF_"],
    ["WITH", "WITH"],
    ["COMMA", ","],
    ["COLON", ":"],
    ["COLONCOLON", "::", "∷"],
    ["DOT", "."],
    ["US", "_"],
    ["DEF", "==", "≜"],
    ["LBR", "("],
    ["RBR", ")"],
    ["DEFBREAK", "-|-"],
    ["LSB", "["],
    ["ARSB", "]_"],
    ["RSB", "]"],
    ["LBC", "{"],
    ["RBC", "}"],
    ["LAB", "<<", "⟨"],
    ["ARAB", ">>_", "⟩_"],
    ["RAB", ">>", "⟩"],
    ["BANG", "!"],
    ["ARROW", "->", "→"],
    ["SUBSTITUTE", "<-", "←"],
    ["MAPTO", "|->", "↦"],
    ["NUMBER_LITERAL"],
    ["STRING_LITERAL"],
    ["BAND"],
    ["BOR"],
    ["op_57", "'"],
    ["op_68", "^+", "⁺"],
    ["op_69", "^*"],
    ["op_70", "^#"],
    ["op_76", "-."],
    ["op_26", "\\lnot", "¬"],
    ["op_29", "\\neg"],
    ["op_58", "~"],
    ["CASESEP", "[]", "□"],
    ["op_61", "<>", "◇"],
    ["op_112", "ENABLED"],
    ["op_113", "UNCHANGED"],
    ["op_114", "SUBSET"],
    ["op_115", "UNION"],
    ["op_116", "DOMAIN"],
    ["op_1", "//"],
    ["AND", "/\\", "∧"],
    ["op_3", "/="],
    ["op_4", "/"],
    ["OR", "\\/", "∨"],
    ["infix", "\\approx"],
    ["infix", "\\asymp"],
    ["infix", "\\bigcirc"],
    ["infix", "\\bullet"],
    ["infix", "\\cap"],
    ["infix", "\\cdot"],
    ["infix", "\\circ"],
    ["infix", "\\cong"],
    ["infix", "\\cup"],
    ["infix", "\\div"],
    ["infix", "\\doteq"],
    ["infix", "\\equiv"],
    ["infix", "\\geq"],
    ["infix", "\\gg"],
    ["IN", "\\in", "∈"],
    ["infix", "\\intersect"],
    ["infix", "\\union"],
    ["infix", "\\land"],
    ["infix", "\\leq"],
    ["infix", "\\ll"],
    ["infix", "\\lor"],
    ["infix", "\\o"],
    ["infix", "\\odot"],
    ["infix", "\\ominus"],
    ["infix", "\\oplus"],
    ["infix", "\\oslash"],
    ["infix", "\\otimes"],
    ["infix", "\\prec"],
    ["infix", "\\preceq"],
    ["infix", "\\propto"],
    ["infix", "\\sim"],
    ["infix", "\\simeq"],
    ["infix", "\\sqcap"],
    ["infix", "\\sqcup"],
    ["infix", "\\sqsubset"],
    ["infix", "\\sqsupset"],
    ["infix", "\\sqsubseteq"],
    ["infix", "\\sqsupseteq"],
    ["infix", "\\star"],
    ["infix", "\\subset"],
    ["infix", "\\subseteq"],
    ["infix", "\\succ"],
    ["infix", "\\succeq"],
    ["infix", "\\supset"],
    ["infix", "\\supseteq"],
    ["infix", "\\uplus"],
    ["infix", "\\wr"],
    ["infix", "\\"],
    ["infix", "~>"],
    ["infix", "=>"],
    ["infix", "=<"],
    ["infix", "=|"],
    ["EQUALS", "="],
    ["infix", "##"],
    ["infix", "#"],
    ["infix", "^^"],
    ["infix", "^"],
    ["infix", "--"],
    ["infix", "-|"],
    ["infix", "-+->"],
    ["op_77", "-"],
    ["infix", "**"],
    ["infix", "*"],
    ["infix", "++"],
    ["infix", "+"],
    ["infix", "<=>"],
    ["infix", "<:"],
    ["infix", "<="],
    ["infix", "<"],
    ["infix", ">="],
    ["infix", ">"],
    ["infix", "..."],
    ["infix", ".."],
    ["infix", "||"],
    ["infix", "|"],
    ["infix", "|-"],
    ["infix", "|="],
    ["infix", "&&"],
    ["infix", "&"],
    ["infix", "$$"],
    ["infix", "$"],
    ["infix", "??"],
    ["infix", "%%"],
    ["infix", "%"],
    ["infix", "@@"],
    ["infix", "!!"],
    ["infix", ":>"],
    ["infix", ":="],
    ["infix", "::="],
    ["infix", "(+)"],
    ["infix", "(-)"],
    ["infix", "(.)"],
    ["infix", "(/)"],
    ["infix", "(\\X)"],
    ["infix", "\\notin"],
    ["infix", "≈"],
    ["infix", "≔"],
    ["infix", "≍"],
    ["infix", "◯"],
    ["infix", "⩴"],
    ["infix", "●"],
    ["infix", "∩"],
    ["infix", "⋅"],
    ["infix", "∘"],
    ["infix", "≅"],
    ["infix", "∪"],
    ["infix", "÷"],
    ["infix", "≐"],
    ["infix", "‥"],
    ["infix", "…"],
    ["infix", "≡"],
    ["infix", "‼"],
    ["infix", "≥"],
    ["infix", "≫"],
    ["infix", "⇔"],
    ["infix", "⇒"],
    ["infix", "⫤"],
    ["infix", "↝"],
    ["infix", "≤"],
    ["infix", "≪"],
    ["infix", "⊣"],
    ["infix", "≠"],
    ["infix", "∉"],
    ["infix", "⊙"],
    ["infix", "⊖"],
    ["infix", "⊕"],
    ["infix", "⊘"],
    ["infix", "⊗"],
    ["infix", "⇸"],
    ["infix", "≺"],
    ["infix", "⪯"],
    ["infix", "∝"],
    ["infix", "⁇"],
    ["infix", "⊨"],
    ["infix", "⊢"],
    ["infix", "∼"],
    ["infix", "≃"],
    ["infix", "⊓"],
    ["infix", "⊔"],
    ["infix", "⊏"],
    ["infix", "⊑"],
    ["infix", "⊐"],
    ["infix", "⊒"],
    ["infix", "⋆"],
    ["infix", "⊂"],
    ["infix", "⊆"],
    ["infix", "≻"],
    ["infix", "⪰"],
    ["infix", "⊃"],
    ["infix", "⊇"],
    ["infix", "×"],
    ["infix", "⊎"],
    ["infix", "‖"],
    ["infix", "≀"],
    ["infix", "\\times"],
    ["op_119", "\\X"],
    ["IDENTIFIER"],
    ["ProofStepLexeme"],
    ["ProofImplicitStepLexeme"],
    ["ProofStepDotLexeme"],
    ["BareLevelLexeme"],
    ["UnnumberedStepLexeme"],
  ]
  static let kindNames: [String] = [
    "EOF",
    "BEGIN_PRAGMA",
    "_BM1",
    "NUMBER",
    "_BM2",
    "_BM0",
    "SEPARATOR",
    "END_MODULE",
    "ACTION",
    "ASSUME",
    "BOXASSUME",
    "ASSUMPTION",
    "CASE",
    "CHOOSE",
    "CONSTANT",
    "ELSE",
    "EXCEPT",
    "EXISTS",
    "EXTENDS",
    "FORALL",
    "IF",
    "INSTANCE",
    "LET",
    "LETIN",
    "LOCAL",
    "MODULE",
    "NEW",
    "OTHER",
    "PROPOSITION",
    "SF",
    "T_EXISTS",
    "T_FORALL",
    "THEN",
    "BY",
    "ONLY",
    "DEFINE",
    "DF",
    "THEOREM",
    "USE",
    "HIDE",
    "HAVE",
    "OBVIOUS",
    "OMITTED",
    "LAMBDA",
    "TAKE",
    "PROOF",
    "PROVE",
    "BOXPROVE",
    "QED",
    "RECURSIVE",
    "STATE",
    "TEMPORAL",
    "PICK",
    "WITNESS",
    "SUFFICES",
    "VARIABLE",
    "WF",
    "WITH",
    "COMMA",
    "COLON",
    "COLONCOLON",
    "DOT",
    "US",
    "DEF",
    "LBR",
    "RBR",
    "DEFBREAK",
    "LSB",
    "ARSB",
    "RSB",
    "LBC",
    "RBC",
    "LAB",
    "ARAB",
    "RAB",
    "BANG",
    "ARROW",
    "SUBSTITUTE",
    "MAPTO",
    "NUMBER_LITERAL",
    "STRING_LITERAL",
    "BAND",
    "BOR",
    "op_57",
    "op_68",
    "op_69",
    "op_70",
    "op_76",
    "op_26",
    "op_29",
    "op_58",
    "CASESEP",
    "op_61",
    "op_112",
    "op_113",
    "op_114",
    "op_115",
    "op_116",
    "op_1",
    "AND",
    "op_3",
    "op_4",
    "OR",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "IN",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "EQUALS",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "op_77",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "infix",
    "op_119",
    "IDENTIFIER",
    "ProofStepLexeme",
    "ProofImplicitStepLexeme",
    "ProofStepDotLexeme",
    "BareLevelLexeme",
    "UnnumberedStepLexeme",
  ]

  static let kindIndexes: [String: Int] = {
    var indexes: [String: Int] = [:]
    for (index, name) in kindNames.enumerated().reversed() where indexes[name] == nil {
      indexes[name] = index
    }
    return indexes
  }()

  static let literalKinds: [String: Int] = [
    "ACTION": 8,
    "ACTIONS": 8,
    "ASSUME": 9,
    "[]ASSUME": 10,
    "ASSUMPTION": 11,
    "AXIOM": 11,
    "CASE": 12,
    "CHOOSE": 13,
    "CONSTANT": 14,
    "CONSTANTS": 14,
    "ELSE": 15,
    "EXCEPT": 16,
    "\\E": 17,
    "\\exists": 17,
    "∃": 17,
    "EXTENDS": 18,
    "\\A": 19,
    "\\forall": 19,
    "∀": 19,
    "IF": 20,
    "INSTANCE": 21,
    "LET": 22,
    "IN": 23,
    "LOCAL": 24,
    "MODULE": 25,
    "NEW": 26,
    "OTHER": 27,
    "PROPOSITION": 28,
    "LEMMA": 28,
    "COROLLARY": 28,
    "SF_": 29,
    "\\EE": 30,
    "\\AA": 31,
    "THEN": 32,
    "BY": 33,
    "ONLY": 34,
    "DEFINE": 35,
    "DEF": 36,
    "DEFS": 36,
    "THEOREM": 37,
    "USE": 38,
    "HIDE": 39,
    "HAVE": 40,
    "OBVIOUS": 41,
    "OMITTED": 42,
    "LAMBDA": 43,
    "TAKE": 44,
    "PROOF": 45,
    "PROVE": 46,
    "[]PROVE": 47,
    "QED": 48,
    "RECURSIVE": 49,
    "STATE": 50,
    "TEMPORAL": 51,
    "TEMPORALS": 51,
    "PICK": 52,
    "WITNESS": 53,
    "SUFFICES": 54,
    "VARIABLE": 55,
    "VARIABLES": 55,
    "WF_": 56,
    "WITH": 57,
    ",": 58,
    ":": 59,
    "::": 60,
    "∷": 60,
    ".": 61,
    "_": 62,
    "==": 63,
    "≜": 63,
    "(": 64,
    ")": 65,
    "-|-": 66,
    "[": 67,
    "]_": 68,
    "]": 69,
    "{": 70,
    "}": 71,
    "<<": 72,
    "⟨": 72,
    ">>_": 73,
    "⟩_": 73,
    ">>": 74,
    "⟩": 74,
    "!": 75,
    "->": 76,
    "→": 76,
    "<-": 77,
    "←": 77,
    "|->": 78,
    "↦": 78,
    "'": 83,
    "^+": 84,
    "⁺": 84,
    "^*": 85,
    "^#": 86,
    "-.": 87,
    "\\lnot": 88,
    "¬": 88,
    "\\neg": 89,
    "~": 90,
    "[]": 91,
    "□": 91,
    "<>": 92,
    "◇": 92,
    "ENABLED": 93,
    "UNCHANGED": 94,
    "SUBSET": 95,
    "UNION": 96,
    "DOMAIN": 97,
    "//": 98,
    "/\\": 99,
    "∧": 99,
    "/=": 100,
    "/": 101,
    "\\/": 102,
    "∨": 102,
    "\\approx": 103,
    "\\asymp": 104,
    "\\bigcirc": 105,
    "\\bullet": 106,
    "\\cap": 107,
    "\\cdot": 108,
    "\\circ": 109,
    "\\cong": 110,
    "\\cup": 111,
    "\\div": 112,
    "\\doteq": 113,
    "\\equiv": 114,
    "\\geq": 115,
    "\\gg": 116,
    "\\in": 117,
    "∈": 117,
    "\\intersect": 118,
    "\\union": 119,
    "\\land": 120,
    "\\leq": 121,
    "\\ll": 122,
    "\\lor": 123,
    "\\o": 124,
    "\\odot": 125,
    "\\ominus": 126,
    "\\oplus": 127,
    "\\oslash": 128,
    "\\otimes": 129,
    "\\prec": 130,
    "\\preceq": 131,
    "\\propto": 132,
    "\\sim": 133,
    "\\simeq": 134,
    "\\sqcap": 135,
    "\\sqcup": 136,
    "\\sqsubset": 137,
    "\\sqsupset": 138,
    "\\sqsubseteq": 139,
    "\\sqsupseteq": 140,
    "\\star": 141,
    "\\subset": 142,
    "\\subseteq": 143,
    "\\succ": 144,
    "\\succeq": 145,
    "\\supset": 146,
    "\\supseteq": 147,
    "\\uplus": 148,
    "\\wr": 149,
    "\\": 150,
    "~>": 151,
    "=>": 152,
    "=<": 153,
    "=|": 154,
    "=": 155,
    "##": 156,
    "#": 157,
    "^^": 158,
    "^": 159,
    "--": 160,
    "-|": 161,
    "-+->": 162,
    "-": 163,
    "**": 164,
    "*": 165,
    "++": 166,
    "+": 167,
    "<=>": 168,
    "<:": 169,
    "<=": 170,
    "<": 171,
    ">=": 172,
    ">": 173,
    "...": 174,
    "..": 175,
    "||": 176,
    "|": 177,
    "|-": 178,
    "|=": 179,
    "&&": 180,
    "&": 181,
    "$$": 182,
    "$": 183,
    "??": 184,
    "%%": 185,
    "%": 186,
    "@@": 187,
    "!!": 188,
    ":>": 189,
    ":=": 190,
    "::=": 191,
    "(+)": 192,
    "(-)": 193,
    "(.)": 194,
    "(/)": 195,
    "(\\X)": 196,
    "\\notin": 197,
    "≈": 198,
    "≔": 199,
    "≍": 200,
    "◯": 201,
    "⩴": 202,
    "●": 203,
    "∩": 204,
    "⋅": 205,
    "∘": 206,
    "≅": 207,
    "∪": 208,
    "÷": 209,
    "≐": 210,
    "‥": 211,
    "…": 212,
    "≡": 213,
    "‼": 214,
    "≥": 215,
    "≫": 216,
    "⇔": 217,
    "⇒": 218,
    "⫤": 219,
    "↝": 220,
    "≤": 221,
    "≪": 222,
    "⊣": 223,
    "≠": 224,
    "∉": 225,
    "⊙": 226,
    "⊖": 227,
    "⊕": 228,
    "⊘": 229,
    "⊗": 230,
    "⇸": 231,
    "≺": 232,
    "⪯": 233,
    "∝": 234,
    "⁇": 235,
    "⊨": 236,
    "⊢": 237,
    "∼": 238,
    "≃": 239,
    "⊓": 240,
    "⊔": 241,
    "⊏": 242,
    "⊑": 243,
    "⊐": 244,
    "⊒": 245,
    "⋆": 246,
    "⊂": 247,
    "⊆": 248,
    "≻": 249,
    "⪰": 250,
    "⊃": 251,
    "⊇": 252,
    "×": 253,
    "⊎": 254,
    "‖": 255,
    "≀": 256,
    "\\times": 257,
    "\\X": 258,
  ]

  static let literalLengths: [String: [Int]] = [
    "A": [10, 7, 6, 5],
    "[": [8, 7, 2, 1],
    "C": [9, 8, 6, 4],
    "E": [7, 6, 4],
    "\\": [11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1],
    "∃": [1],
    "∀": [1],
    "I": [8, 2],
    "L": [6, 5, 3],
    "M": [6],
    "N": [3],
    "O": [7, 5, 4],
    "P": [11, 5, 4],
    "S": [8, 6, 5, 3],
    "T": [9, 8, 7, 4],
    "B": [2],
    "D": [6, 4, 3],
    "U": [9, 5, 3],
    "H": [4],
    "Q": [3],
    "R": [9],
    "W": [7, 4, 3],
    "V": [9, 8],
    ",": [1],
    ":": [3, 2, 1],
    "∷": [1],
    ".": [3, 2, 1],
    "_": [1],
    "=": [2, 1],
    "≜": [1],
    "(": [4, 3, 1],
    ")": [1],
    "-": [4, 3, 2, 1],
    "]": [2, 1],
    "{": [1],
    "}": [1],
    "<": [3, 2, 1],
    "⟨": [1],
    ">": [3, 2, 1],
    "⟩": [2, 1],
    "!": [2, 1],
    "→": [1],
    "←": [1],
    "|": [3, 2, 1],
    "↦": [1],
    "'": [1],
    "^": [2, 1],
    "⁺": [1],
    "¬": [1],
    "~": [2, 1],
    "□": [1],
    "◇": [1],
    "/": [2, 1],
    "∧": [1],
    "∨": [1],
    "∈": [1],
    "#": [2, 1],
    "*": [2, 1],
    "+": [2, 1],
    "&": [2, 1],
    "$": [2, 1],
    "?": [2],
    "%": [2, 1],
    "@": [2],
    "≈": [1],
    "≔": [1],
    "≍": [1],
    "◯": [1],
    "⩴": [1],
    "●": [1],
    "∩": [1],
    "⋅": [1],
    "∘": [1],
    "≅": [1],
    "∪": [1],
    "÷": [1],
    "≐": [1],
    "‥": [1],
    "…": [1],
    "≡": [1],
    "‼": [1],
    "≥": [1],
    "≫": [1],
    "⇔": [1],
    "⇒": [1],
    "⫤": [1],
    "↝": [1],
    "≤": [1],
    "≪": [1],
    "⊣": [1],
    "≠": [1],
    "∉": [1],
    "⊙": [1],
    "⊖": [1],
    "⊕": [1],
    "⊘": [1],
    "⊗": [1],
    "⇸": [1],
    "≺": [1],
    "⪯": [1],
    "∝": [1],
    "⁇": [1],
    "⊨": [1],
    "⊢": [1],
    "∼": [1],
    "≃": [1],
    "⊓": [1],
    "⊔": [1],
    "⊏": [1],
    "⊑": [1],
    "⊐": [1],
    "⊒": [1],
    "⋆": [1],
    "⊂": [1],
    "⊆": [1],
    "≻": [1],
    "⪰": [1],
    "⊃": [1],
    "⊇": [1],
    "×": [1],
    "⊎": [1],
    "‖": [1],
    "≀": [1],
  ]

  static let eofKind = getKind("EOF")
  static let beginPragmaKind = getKind("BEGIN_PRAGMA")
  static let bm0Kind = getKind("_BM0")
  static let bm1Kind = getKind("_BM1")
  static let bm2Kind = getKind("_BM2")
  static let separatorKind = getKind("SEPARATOR")
  static let endModuleKind = getKind("END_MODULE")
  static let numberKind = getKind("NUMBER")
  static let numberLiteralKind = getKind("NUMBER_LITERAL")
  static let stringLiteralKind = getKind("STRING_LITERAL")
  static let bandKind = getKind("BAND")
  static let borKind = getKind("BOR")
  static let identifierKind = getKind("IDENTIFIER")
  static let proofStepKind = getKind("ProofStepLexeme")
  static let proofImplicitStepKind = getKind("ProofImplicitStepLexeme")
  static let proofStepDotKind = getKind("ProofStepDotLexeme")
  static let bareLevelKind = getKind("BareLevelLexeme")
  static let unnumberedStepKind = getKind("UnnumberedStepLexeme")
  static let moduleUnits: [UInt16] = [0x4d, 0x4f, 0x44, 0x55, 0x4c, 0x45]

  static let literalsByFirst: [UInt16: [([UInt16], Int)]] = {
    var result: [UInt16: [([UInt16], Int)]] = [:]
    for (image, kind) in literalKinds {
      let units = Array(image.utf16)
      guard let first = units.first else { continue }
      result[first, default: []].append((units, kind))
    }
    for first in result.keys {
      result[first]?.sort { left, right in
        if left.0.count != right.0.count { return left.0.count > right.0.count }
        return left.1 < right.1
      }
    }
    return result
  }()
}

func getKind(_ name: String) -> Int {
  SanyLexerTables.kindIndexes[name] ?? -1
}

private struct SanyTokenMatch {
  let kind: Int
  let length: Int
}

private func getLongerMatch(_ best: SanyTokenMatch, _ match: SanyTokenMatch) -> SanyTokenMatch {
  match.length > best.length || (match.length == best.length && match.kind < best.kind)
    ? match : best
}

@inline(__always)
private func isSanyDigit(_ unit: UInt16) -> Bool {
  unit >= 0x30 && unit <= 0x39
}

@inline(__always)
private func isSanyAsciiLetter(_ unit: UInt16) -> Bool {
  (unit >= 0x41 && unit <= 0x5a) || (unit >= 0x61 && unit <= 0x7a)
}

@inline(__always)
private func isSanyWord(_ unit: UInt16) -> Bool {
  isSanyAsciiLetter(unit) || isSanyDigit(unit) || unit == 0x5f
}

@inline(__always)
private func isSanyAlnum(_ unit: UInt16) -> Bool {
  isSanyAsciiLetter(unit) || isSanyDigit(unit)
}

@inline(__always)
private func isSanyLetterButSW(_ unit: UInt16) -> Bool {
  isSanyAsciiLetter(unit) && unit != 0x53 && unit != 0x57
}

@inline(__always)
private func isSanyWsSecond(_ unit: UInt16) -> Bool {
  isSanyWord(unit) && unit != 0x46
}

@inline(__always)
private func isSanyJunctionWsSecond(_ unit: UInt16) -> Bool {
  isSanyAlnum(unit) && unit != 0x46
}

@inline(__always)
private func isSanyOctal(_ unit: UInt16) -> Bool {
  unit >= 0x30 && unit <= 0x37
}

@inline(__always)
private func isSanyBinary(_ unit: UInt16) -> Bool {
  unit == 0x30 || unit == 0x31
}

@inline(__always)
private func isSanyHex(_ unit: UInt16) -> Bool {
  isSanyDigit(unit) || (unit >= 0x41 && unit <= 0x46) || (unit >= 0x61 && unit <= 0x66)
}

@inline(__always)
private func isSanyStringEscape(_ unit: UInt16) -> Bool {
  unit == 0x6e || unit == 0x74 || unit == 0x72 || unit == 0x66 || unit == 0x5c || unit == 0x22
}

private func unitsMatch(_ units: [UInt16], _ offset: Int, _ expected: [UInt16]) -> Bool {
  guard offset + expected.count <= units.count else { return false }
  for index in 0..<expected.count where units[offset + index] != expected[index] {
    return false
  }
  return true
}

private func matchBeginModule(_ units: [UInt16], _ offset: Int) -> Int {
  var index = offset
  while index < units.count && units[index] == 0x2d { index += 1 }
  guard index - offset >= 4 else { return 0 }
  while index < units.count && units[index] == 0x20 { index += 1 }
  guard unitsMatch(units, index, SanyLexerTables.moduleUnits) else { return 0 }
  return index + SanyLexerTables.moduleUnits.count - offset
}

private func matchRepeated(_ units: [UInt16], _ offset: Int, _ unit: UInt16, _ minCount: Int) -> Int
{
  var index = offset
  while index < units.count && units[index] == unit { index += 1 }
  let length = index - offset
  return length >= minCount ? length : 0
}

private func matchStringLiteral(_ units: [UInt16], _ offset: Int, allowIncomplete: Bool) -> Int {
  guard offset < units.count && units[offset] == 0x22 else { return 0 }
  var index = offset + 1
  while index < units.count {
    let unit = units[index]
    if unit == 0x22 { return allowIncomplete ? index - offset : index + 1 - offset }
    if unit == 0x0a || unit == 0x0d { return allowIncomplete ? index - offset : 0 }
    if unit == 0x5c {
      if index + 1 < units.count && isSanyStringEscape(units[index + 1]) {
        index += 2
        continue
      }
      return allowIncomplete ? index + 1 - offset : 0
    }
    index += 1
  }
  return allowIncomplete ? index - offset : 0
}

private func matchStep(_ units: [UInt16], _ offset: Int) -> Int {
  guard offset < units.count else { return 0 }
  let first = units[offset]
  var index = offset
  if isSanyDigit(first) {
    while index < units.count && isSanyDigit(units[index]) { index += 1 }
  } else if first == 0x2b || first == 0x2a {
    index += 1
  } else {
    return 0
  }
  guard index < units.count && units[index] == 0x3e else { return 0 }
  return index + 1 - offset
}

private func matchJunctionSuffix(_ units: [UInt16], _ index: Int, _ best: inout SanyTokenMatch) {
  guard index + 2 < units.count && units[index] == 0x2e else { return }
  let second = units[index + 1]
  let third = units[index + 2]
  if second == 0x2f && third == 0x5c {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.bandKind, length: index + 3))
  } else if second == 0x5c && third == 0x2f {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.borKind, length: index + 3))
  }
}

private func matchWordOrJunction(
  _ units: [UInt16], _ offset: Int, _ best: inout SanyTokenMatch, _ isNumberMode: Bool
) {
  let count = units.count
  let first = units[offset]
  if first == 0x5f {
    var index = offset + 1
    var hasLetter = false
    while index < count && isSanyWord(units[index]) {
      if isSanyAsciiLetter(units[index]) { hasLetter = true }
      index += 1
    }
    if hasLetter {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: index - offset))
    }
    return
  }
  if first == 0x40 || first == 0x2115 || first == 0x2124 || first == 0x211d {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: 1))
    return
  }
  if isSanyDigit(first) {
    var numEnd = offset + 1
    while numEnd < count && isSanyDigit(units[numEnd]) { numEnd += 1 }
    best = getLongerMatch(
      best,
      SanyTokenMatch(
        kind: isNumberMode ? SanyLexerTables.numberKind : SanyLexerTables.numberLiteralKind,
        length: numEnd - offset))
    var alnumEnd = offset + 1
    while alnumEnd < count && isSanyAlnum(units[alnumEnd]) { alnumEnd += 1 }
    var junctionMatch = SanyTokenMatch(kind: -1, length: 0)
    matchJunctionSuffix(units, alnumEnd, &junctionMatch)
    if junctionMatch.length > 0 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: junctionMatch.kind, length: junctionMatch.length - offset))
    }
    var wordEnd = offset + 1
    var hasLetter = false
    while wordEnd < count && isSanyWord(units[wordEnd]) {
      if isSanyAsciiLetter(units[wordEnd]) { hasLetter = true }
      wordEnd += 1
    }
    if hasLetter {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: wordEnd - offset))
    }
    return
  }
  if first == 0x57 || first == 0x53 {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: 1))
    if offset + 1 < count {
      let second = units[offset + 1]
      if isSanyWsSecond(second) {
        var wordEnd = offset + 2
        while wordEnd < count && isSanyWord(units[wordEnd]) { wordEnd += 1 }
        best = getLongerMatch(
          best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: wordEnd - offset))
        if isSanyJunctionWsSecond(second) {
          var alnumEnd = offset + 2
          while alnumEnd < count && isSanyAlnum(units[alnumEnd]) { alnumEnd += 1 }
          var junctionMatch = SanyTokenMatch(kind: -1, length: 0)
          matchJunctionSuffix(units, alnumEnd, &junctionMatch)
          if junctionMatch.length > 0 {
            best = getLongerMatch(
              best, SanyTokenMatch(kind: junctionMatch.kind, length: junctionMatch.length - offset))
          }
        }
      } else if second == 0x46 {
        var wordEnd = offset + 2
        if wordEnd < count && isSanyAlnum(units[wordEnd]) {
          wordEnd += 1
          while wordEnd < count && isSanyWord(units[wordEnd]) { wordEnd += 1 }
        }
        best = getLongerMatch(
          best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: wordEnd - offset))
      }
    }
    return
  }
  if isSanyLetterButSW(first) {
    var alnumEnd = offset + 1
    while alnumEnd < count && isSanyAlnum(units[alnumEnd]) { alnumEnd += 1 }
    var junctionMatch = SanyTokenMatch(kind: -1, length: 0)
    matchJunctionSuffix(units, alnumEnd, &junctionMatch)
    if junctionMatch.length > 0 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: junctionMatch.kind, length: junctionMatch.length - offset))
    }
    var wordEnd = alnumEnd
    while wordEnd < count && isSanyWord(units[wordEnd]) { wordEnd += 1 }
    best = getLongerMatch(
      best, SanyTokenMatch(kind: SanyLexerTables.identifierKind, length: wordEnd - offset))
  }
}

private func matchDefaultPatterns(_ units: [UInt16], _ offset: Int) -> SanyTokenMatch {
  guard offset < units.count && units[offset] == 0x2d else {
    return SanyTokenMatch(kind: -1, length: 0)
  }
  var best = SanyTokenMatch(kind: -1, length: 0)
  if offset + 2 < units.count && units[offset + 1] == 0x2d && units[offset + 2] == 0x3e {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.beginPragmaKind, length: 3))
  }
  let bmLength = matchBeginModule(units, offset)
  if bmLength > 0 {
    best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.bm1Kind, length: bmLength))
  }
  return best
}

private func matchPragmaPatterns(_ units: [UInt16], _ offset: Int) -> SanyTokenMatch {
  guard offset < units.count else { return SanyTokenMatch(kind: -1, length: 0) }
  var best = SanyTokenMatch(kind: -1, length: 0)
  if units[offset] == 0x2d {
    let bmLength = matchBeginModule(units, offset)
    if bmLength > 0 {
      best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.bm2Kind, length: bmLength))
    }
    return best
  }
  matchWordOrJunction(units, offset, &best, true)
  return best
}

private func matchSpecPatterns(_ units: [UInt16], _ offset: Int) -> SanyTokenMatch {
  let count = units.count
  guard offset < count else { return SanyTokenMatch(kind: -1, length: 0) }
  let first = units[offset]
  var best = SanyTokenMatch(kind: -1, length: 0)
  switch first {
  case 0x2d:
    let bmLength = matchBeginModule(units, offset)
    if bmLength > 0 {
      best = getLongerMatch(best, SanyTokenMatch(kind: SanyLexerTables.bm0Kind, length: bmLength))
    }
    let sepLength = matchRepeated(units, offset, 0x2d, 4)
    if sepLength > 0 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.separatorKind, length: sepLength))
    }
  case 0x3d:
    let endLength = matchRepeated(units, offset, 0x3d, 4)
    if endLength > 0 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.endModuleKind, length: endLength))
    }
  case 0x5c:
    guard offset + 2 < count else { break }
    let base = units[offset + 1]
    var index = offset + 2
    if base == 0x6f || base == 0x4f {
      while index < count && isSanyOctal(units[index]) { index += 1 }
    } else if base == 0x62 || base == 0x42 {
      while index < count && isSanyBinary(units[index]) { index += 1 }
    } else if base == 0x68 || base == 0x48 {
      while index < count && isSanyHex(units[index]) { index += 1 }
    } else {
      break
    }
    if index > offset + 2 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.numberLiteralKind, length: index - offset))
    }
  case 0x22:
    let strLength = matchStringLiteral(units, offset, allowIncomplete: false)
    if strLength > 0 {
      best = getLongerMatch(
        best, SanyTokenMatch(kind: SanyLexerTables.stringLiteralKind, length: strLength))
    }
  case 0x3c:
    if offset + 1 < count {
      let second = units[offset + 1]
      if isSanyDigit(second) {
        var digitsEnd = offset + 1
        while digitsEnd < count && isSanyDigit(units[digitsEnd]) { digitsEnd += 1 }
        if digitsEnd < count && units[digitsEnd] == 0x3e {
          var wordEnd = digitsEnd + 1
          while wordEnd < count && isSanyWord(units[wordEnd]) { wordEnd += 1 }
          if wordEnd > digitsEnd + 1 {
            best = getLongerMatch(
              best, SanyTokenMatch(kind: SanyLexerTables.proofStepKind, length: wordEnd - offset))
          }
        }
      } else if (second == 0x2b || second == 0x2a) && offset + 2 < count
        && units[offset + 2] == 0x3e
      {
        var alnumEnd = offset + 3
        while alnumEnd < count && isSanyAlnum(units[alnumEnd]) { alnumEnd += 1 }
        if alnumEnd > offset + 3 {
          best = getLongerMatch(
            best,
            SanyTokenMatch(kind: SanyLexerTables.proofImplicitStepKind, length: alnumEnd - offset))
        }
      }
      let stepLen = matchStep(units, offset + 1)
      if stepLen > 0 {
        let afterStep = offset + 1 + stepLen
        best = getLongerMatch(
          best, SanyTokenMatch(kind: SanyLexerTables.bareLevelKind, length: afterStep - offset))
        var wordEnd = afterStep
        while wordEnd < count && isSanyWord(units[wordEnd]) { wordEnd += 1 }
        if wordEnd > afterStep && wordEnd < count && units[wordEnd] == 0x2e {
          var dotEnd = wordEnd
          while dotEnd < count && units[dotEnd] == 0x2e { dotEnd += 1 }
          best = getLongerMatch(
            best,
            SanyTokenMatch(kind: SanyLexerTables.proofStepDotKind, length: dotEnd - offset))
        }
        if afterStep < count {
          let tail = units[afterStep]
          if tail == 0x2a || tail == 0x2d {
            var dotEnd = afterStep + 1
            while dotEnd < count && units[dotEnd] == 0x2e { dotEnd += 1 }
            best = getLongerMatch(
              best,
              SanyTokenMatch(kind: SanyLexerTables.unnumberedStepKind, length: dotEnd - offset))
          } else if tail == 0x2e {
            var dotEnd = afterStep + 1
            while dotEnd < count && units[dotEnd] == 0x2e { dotEnd += 1 }
            best = getLongerMatch(
              best,
              SanyTokenMatch(kind: SanyLexerTables.unnumberedStepKind, length: dotEnd - offset))
          }
        }
      }
    }
  default:
    matchWordOrJunction(units, offset, &best, false)
  }
  return best
}

private func matchSpecToken(_ units: [UInt16], _ offset: Int) -> SanyTokenMatch {
  var best = matchSpecPatterns(units, offset)
  if let literals = SanyLexerTables.literalsByFirst[units[offset]] {
    for (literalUnits, kind) in literals {
      if unitsMatch(units, offset, literalUnits) {
        best = getLongerMatch(best, SanyTokenMatch(kind: kind, length: literalUnits.count))
        break
      }
    }
  }
  return best
}

func getTabStop(_ column: Int) -> Int { column + 8 - (column % 8) }

private struct SanyPositions {
  let lines: [Int]
  let columns: [Int]
}

private func getPositions(_ units: [UInt16]) -> SanyPositions {
  var lines: [Int] = []
  var columns: [Int] = []
  lines.reserveCapacity(units.count)
  columns.reserveCapacity(units.count)
  var line = 1
  var column = 0
  var isAfterCr = false
  var isAfterLf = false
  for unit in units {
    column += 1
    if isAfterLf {
      isAfterLf = false
      line += 1
      column = 1
    } else if isAfterCr {
      isAfterCr = false
      if unit == 0x0a {
        isAfterLf = true
      } else {
        line += 1
        column = 1
      }
    }
    if unit == 0x0d {
      isAfterCr = true
    } else if unit == 0x0a {
      isAfterLf = true
    } else if unit == 0x09 {
      column = getTabStop(column - 1)
    }
    lines.append(line)
    columns.append(column)
  }
  return SanyPositions(lines: lines, columns: columns)
}

// SANY's JavaCC lexer places the end of the file at the file's last character.
func getEndOfFile(_ source: String) -> (line: Int, column: Int) {
  let units = Array(source.utf16)
  let positions = getPositions(units)
  let index = units.count - 1
  if index < 0 { return (0, 0) }
  return (
    line: positions.lines[index],
    column: positions.columns[index]
  )
}

private func getTokenPrefixLength(_ units: [UInt16], _ offset: Int) -> Int {
  var length = 0
  if let literals = SanyLexerTables.literalsByFirst[units[offset]] {
    for (literalUnits, _) in literals {
      let limit = min(literalUnits.count - 1, units.count - offset)
      if limit <= length { continue }
      var matched = 0
      while matched < limit && units[offset + matched] == literalUnits[matched] {
        matched += 1
      }
      if matched > length { length = matched }
    }
  }
  let stringLength = matchStringLiteral(units, offset, allowIncomplete: true)
  return max(length, stringLength)
}

private let lexemeEscapes: [UInt16: String] = [
  0x08: "\\b", 0x09: "\\t", 0x0a: "\\n", 0x0c: "\\f", 0x0d: "\\r",
  0x22: "\\\"", 0x27: "\\'", 0x5c: "\\\\",
]

func escapeLexeme(_ text: String) -> String {
  var out = ""
  for unit in text.utf16 {
    let needsEscape =
      unit <= 0x1f || unit == 0x22 || unit == 0x27 || unit == 0x5c
      || (unit >= 0x7f && unit <= 0xffff)
    if !needsEscape {
      out.unicodeScalars.append(UnicodeScalar(unit)!)
      continue
    }
    if let escape = lexemeEscapes[unit] {
      out += escape
    } else if unit == 0 {
      continue
    } else {
      let hex = String(unit, radix: 16)
      out += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
    }
  }
  return out
}

private func formatLexicalError(
  _ line: Int, _ column: Int, _ character: String?, _ after: String
) -> String {
  let encountered: String
  if let character {
    let code = character.utf16.first ?? 0
    encountered = "\"\(escapeLexeme(character))\" (\(code)), "
  } else {
    encountered = "<EOF> "
  }
  return
    "Lexical error at line \(line), column \(column).  Encountered: \(encountered)after : \"\(escapeLexeme(after))\""
}

private final class SanyLexerState {
  let units: [UInt16]
  let positions: SanyPositions
  var nextOffset = 0
  var mode: String

  init(source: String, startMode: String) {
    let units = Array(source.utf16)
    self.units = units
    self.positions = getPositions(units)
    self.mode = startMode
  }

  func createToken(_ kind: Int, _ start: Int, _ length: Int) -> SanyToken {
    let image: String
    if start < 0 || length <= 0 || start >= units.count {
      image = ""
    } else {
      let end = min(start + length, units.count)
      image = String(decoding: units[start..<end], as: UTF16.self)
    }
    let beginLine = start >= 0 && start < positions.lines.count ? positions.lines[start] : 0
    let beginColumn = start >= 0 && start < positions.columns.count ? positions.columns[start] : 0
    return SanyToken(
      kind: kind, image: image, beginLine: beginLine, beginColumn: beginColumn, next: nil)
  }

  func createEndOfFile() -> SanyToken {
    createToken(SanyLexerTables.eofKind, units.count - 1, 0)
  }

  func getLexicalError(_ start: Int, _ end: Int, _ after: String) -> SanyLexicalError {
    let index = end - 1
    let line = index >= 0 && index < positions.lines.count ? positions.lines[index] : 0
    let column = index >= 0 && index < positions.columns.count ? positions.columns[index] : 0
    let unit = index >= 0 && index < units.count ? units[index] : nil
    let message: String
    if end < units.count, let unit {
      let character = String(decoding: [unit], as: UTF16.self)
      message = formatLexicalError(line, column, character, after)
    } else if unit == 0x0a || unit == 0x0d {
      message = formatLexicalError(line + 1, 0, nil, after)
    } else {
      message = formatLexicalError(line, column + 1, nil, after)
    }
    let beginLine = start >= 0 && start < positions.lines.count ? positions.lines[start] : 0
    return SanyLexicalError(message: message, beginLine: beginLine, endLine: line)
  }

  @inline(__always)
  private func startsWithPair(_ first: UInt16, _ second: UInt16, _ offset: Int) -> Bool {
    offset >= 0 && offset + 1 < units.count && units[offset] == first
      && units[offset + 1] == second
  }

  func skipComment() -> SanyLexicalError? {
    let start = nextOffset
    if startsWithPair(0x5c, 0x2a, start) {
      var end = -1
      var index = start + 2
      while index < units.count {
        let unit = units[index]
        if unit == 0x0a || unit == 0x0d {
          end = index - start
          break
        }
        index += 1
      }
      if end == -1 { return getLexicalError(start, units.count, "") }
      nextOffset += end + 1
      return nil
    }
    var depth = 0
    var chainStart = start
    var offset = start
    while offset < units.count {
      if startsWithPair(0x28, 0x2a, offset) {
        depth += 1
        offset += 2
        if depth > 1 { chainStart = offset }
      } else if startsWithPair(0x2a, 0x29, offset) {
        depth -= 1
        offset += 2
        chainStart = offset
        if depth == 0 {
          nextOffset = offset
          return nil
        }
      } else {
        offset += 1
      }
    }
    nextOffset = offset
    return chainStart == units.count ? nil : getLexicalError(chainStart, offset, "")
  }

  private func getSkippingToken(_ matcher: ([UInt16], Int) -> SanyTokenMatch) -> SanyLexerResult {
    while nextOffset < units.count {
      let match = matcher(units, nextOffset)
      if match.length > 0 {
        let token = createToken(match.kind, nextOffset, match.length)
        nextOffset += match.length
        let name = SanyLexerTables.kindNames[match.kind]
        if name.hasPrefix("_BM") { mode = "SPEC" }
        if name == "BEGIN_PRAGMA" { mode = "PRAGMA" }
        return .token(token)
      }
      nextOffset += 1
    }
    return .token(createEndOfFile())
  }

  func getNextToken() -> SanyLexerResult {
    if mode == "DEFAULT" { return getSkippingToken(matchDefaultPatterns) }
    if mode == "PRAGMA" { return getSkippingToken(matchPragmaPatterns) }
    while nextOffset < units.count {
      let offset = nextOffset
      let unit = units[offset]
      if unit == 0x20 || unit == 0x09 || unit == 0x0a || unit == 0x0d {
        nextOffset += 1
      } else if startsWithPair(0x28, 0x2a, offset) || startsWithPair(0x5c, 0x2a, offset) {
        if let error = skipComment() { return .error(error) }
      } else {
        let match = matchSpecToken(units, offset)
        if match.length == 0 {
          let prefixLength = getTokenPrefixLength(units, offset)
          let end = min(offset + prefixLength + 1, units.count)
          let after =
            end < units.count
            ? String(decoding: units[offset..<(offset + prefixLength)], as: UTF16.self)
            : (end - offset > 1
              ? String(decoding: units[offset..<end], as: UTF16.self) : "")
          return .error(getLexicalError(offset, end, after))
        }
        let token = createToken(match.kind, offset, match.length)
        nextOffset += match.length
        return .token(token)
      }
    }
    return .token(createEndOfFile())
  }
}

func createSanyLexer(_ source: String, startMode: String = "DEFAULT") -> () -> SanyLexerResult {
  let state = SanyLexerState(source: source, startMode: startMode)
  return { state.getNextToken() }
}

func getSany174LexicalError(_ source: String) -> String? {
  let readToken = createSanyLexer(source)
  while true {
    let result = readToken()
    guard case .token(let token) = result else { return nil }
    if token.kind == getKind("EOF") { return nil }
    let units = Array(token.image.utf16)
    var index = -1
    for (offset, unit) in units.enumerated() {
      if unit > 0xff && (unit & 0xff) < 0x80 {
        index = offset
        break
      }
    }
    if index == -1 { continue }
    var column = token.beginColumn
    for unit in units[1..<(index + 1)] {
      column = unit == 0x09 ? getTabStop(column) : column + 1
    }
    let character = String(decoding: units[index..<(index + 1)], as: UTF16.self)
    let before = String(decoding: units[0..<index], as: UTF16.self)
    return formatLexicalError(token.beginLine, column, character, before)
  }
}
