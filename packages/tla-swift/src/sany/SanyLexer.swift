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

struct SanyTokenPattern {
  let firsts: String
  let kind: Int
  let regex: NSRegularExpression
}

struct SanyPatternSource {
  let kind: String
  let firsts: String
  let rest: String

  init(_ kind: String, _ firsts: String, _ rest: String) {
    self.kind = kind
    self.firsts = firsts
    self.rest = rest
  }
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

  static let specPatterns: [String: [SanyTokenPattern]] = createPatterns(
    [
      SanyPatternSource("_BM0", "-", beginModule),
      SanyPatternSource("SEPARATOR", "-", "---+"),
      SanyPatternSource("END_MODULE", "=", "===+"),
      SanyPatternSource("NUMBER_LITERAL", digits, "[0-9]*"),
      SanyPatternSource("NUMBER_LITERAL", "\\", "[oO][0-7]+"),
      SanyPatternSource("NUMBER_LITERAL", "\\", "[bB][01]+"),
      SanyPatternSource("NUMBER_LITERAL", "\\", "[hH][0-9a-fA-F]+"),
      SanyPatternSource("STRING_LITERAL", "\"", "(?:[^\"\\n\\r\\\\]|\\\\[ntrf\\\\\"])*\\\""),
    ] + bandPatterns + borPatterns + identifierPatterns + [
      SanyPatternSource("ProofStepLexeme", "<", "[0-9]+>\\w+"),
      SanyPatternSource("ProofImplicitStepLexeme", "<", "[+*]>[A-Za-z0-9]+"),
      SanyPatternSource("ProofStepDotLexeme", "<", step + "\\w+\\.+"),
      SanyPatternSource("BareLevelLexeme", "<", step),
      SanyPatternSource("UnnumberedStepLexeme", "<", step + "(?:\\*\\.*|-\\.*|\\.+)"),
    ])
  static let defaultPatterns: [String: [SanyTokenPattern]] = createPatterns([
    SanyPatternSource("BEGIN_PRAGMA", "-", "-->"),
    SanyPatternSource("_BM1", "-", beginModule),
  ])
  static let pragmaPatterns: [String: [SanyTokenPattern]] = createPatterns(
    [
      SanyPatternSource("NUMBER", digits, "[0-9]*"),
      SanyPatternSource("_BM2", "-", beginModule),
    ] + bandPatterns + borPatterns + identifierPatterns)

  static let digits = "0123456789"
  static let uppercase = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  static let lettersButSW: String = {
    let all = uppercase + uppercase.lowercased()
    return String(all.filter { $0 != "S" && $0 != "W" })
  }()
  static let beginModule = "---+ *MODULE"
  static let identifierPatterns: [SanyPatternSource] = [
    SanyPatternSource("IDENTIFIER", "_", "\\w*[A-Za-z]\\w*"),
    SanyPatternSource("IDENTIFIER", digits, "\\w*[A-Za-z]\\w*"),
    SanyPatternSource("IDENTIFIER", "WS", "(?:[a-zA-EG-Z_0-9]\\w*)?"),
    SanyPatternSource("IDENTIFIER", "WS", "F(?:[A-Za-z0-9]\\w*)?"),
    SanyPatternSource("IDENTIFIER", lettersButSW, "\\w*"),
    SanyPatternSource("IDENTIFIER", "@ℕℤℝ", ""),
  ]
  static func junctionPatterns(_ kind: String, _ junction: String) -> [SanyPatternSource] {
    [
      SanyPatternSource(kind, digits, "[A-Za-z0-9]*\(junction)"),
      SanyPatternSource(kind, "WS", "[a-zA-EG-Z0-9][A-Za-z0-9]*\(junction)"),
      SanyPatternSource(kind, lettersButSW, "[A-Za-z0-9]*\(junction)"),
    ]
  }
  static let bandPatterns = junctionPatterns("BAND", "\\.\\/\\\\")
  static let borPatterns = junctionPatterns("BOR", "\\.\\\\\\/")
  static let step = "(?:[0-9]+|\\+|\\*)>"

  static let stringPrefix = createPattern("\"(?:[^\"\\n\\r\\\\]|\\\\[ntrf\\\\\"])*\\\\?")
  static let literalPrefixes: Set<String> = {
    var prefixes: Set<String> = []
    for image in literalKinds.keys {
      let units = Array(image.utf16)
      if units.count < 2 { continue }
      for length in 1..<units.count {
        prefixes.insert(String(decoding: units[0..<length], as: UTF16.self))
      }
    }
    return prefixes
  }()

  private static func escapeFirsts(_ firsts: String) -> String {
    var out = ""
    for character in firsts {
      if character == "\\" || character == "]" || character == "^" || character == "-" {
        out.append("\\")
      }
      out.append(character)
    }
    return out
  }

  private static func createPatterns(_ patterns: [SanyPatternSource]) -> [String:
    [SanyTokenPattern]]
  {
    let tokenPatterns = patterns.map { pattern -> SanyTokenPattern in
      let body = pattern.rest.replacingOccurrences(of: "\\w", with: "[A-Za-z0-9_]")
      let source = "[\(escapeFirsts(pattern.firsts))]\(body)"
      return SanyTokenPattern(
        firsts: pattern.firsts,
        kind: getKind(pattern.kind),
        regex: createPattern(source))
    }
    var result: [String: [SanyTokenPattern]] = [:]
    var seen: Set<String> = []
    for pattern in patterns {
      for character in pattern.firsts where seen.insert(String(character)).inserted {
        result[String(character)] = tokenPatterns.filter { $0.firsts.contains(character) }
      }
    }
    return result
  }
}

func getKind(_ name: String) -> Int {
  guard let kind = SanyLexerTables.kindIndexes[name] else {
    fatalError("Unknown SANY token kind \(name)")
  }
  return kind
}

private func getMatchLength(_ pattern: NSRegularExpression, _ text: String, _ offset: Int) -> Int {
  let length = text.utf16.count
  guard offset >= 0, offset <= length else { return 0 }
  let range = NSRange(location: offset, length: length - offset)
  guard let match = pattern.firstMatch(in: text, options: [.anchored], range: range) else {
    return 0
  }
  guard match.range.location == offset else { return 0 }
  return match.range.length
}

private struct SanyTokenMatch {
  let kind: Int
  let length: Int
}

private func getLongerMatch(_ best: SanyTokenMatch, _ match: SanyTokenMatch) -> SanyTokenMatch {
  match.length > best.length || (match.length == best.length && match.kind < best.kind)
    ? match : best
}

private func matchPatterns(
  _ patterns: [String: [SanyTokenPattern]], _ ns: NSString, _ text: String, _ offset: Int
) -> SanyTokenMatch {
  guard offset >= 0, offset < ns.length else { return SanyTokenMatch(kind: -1, length: 0) }
  let first = ns.substring(with: NSRange(location: offset, length: 1))
  guard let candidates = patterns[first] else { return SanyTokenMatch(kind: -1, length: 0) }
  return candidates.reduce(SanyTokenMatch(kind: -1, length: 0)) { best, pattern in
    getLongerMatch(
      best,
      SanyTokenMatch(kind: pattern.kind, length: getMatchLength(pattern.regex, text, offset)))
  }
}

private func matchSpecToken(_ ns: NSString, _ text: String, _ offset: Int) -> SanyTokenMatch {
  let first = ns.substring(with: NSRange(location: offset, length: 1))
  var literalLength: Int?
  for length in SanyLexerTables.literalLengths[first] ?? [] {
    let clamped = min(length, ns.length - offset)
    let image = ns.substring(with: NSRange(location: offset, length: clamped))
    if SanyLexerTables.literalKinds[image] != nil {
      literalLength = clamped
      break
    }
  }
  let pattern = matchPatterns(SanyLexerTables.specPatterns, ns, text, offset)
  guard let literalLength else { return pattern }
  let image = ns.substring(with: NSRange(location: offset, length: literalLength))
  return getLongerMatch(
    pattern,
    SanyTokenMatch(kind: SanyLexerTables.literalKinds[image] ?? -1, length: literalLength))
}

func getTabStop(_ column: Int) -> Int { column + 8 - (column % 8) }

private struct SanyPositions {
  let lines: [Int]
  let columns: [Int]
}

private func getPositions(_ ns: NSString) -> SanyPositions {
  var lines: [Int] = []
  var columns: [Int] = []
  var line = 1
  var column = 0
  var isAfterCr = false
  var isAfterLf = false
  for index in 0..<ns.length {
    let unit = ns.character(at: index)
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
  let ns = source as NSString
  let positions = getPositions(ns)
  let index = ns.length - 1
  if index < 0 { return (0, 0) }
  return (
    line: positions.lines[index],
    column: positions.columns[index]
  )
}

private func getTokenPrefix(_ ns: NSString, _ text: String, _ offset: Int) -> String {
  var length = 0
  while true {
    let end = offset + length + 1
    if end > ns.length { break }
    if !SanyLexerTables.literalPrefixes.contains(
      ns.substring(with: NSRange(location: offset, length: length + 1)))
    {
      break
    }
    length += 1
  }
  let stringLength = getMatchLength(SanyLexerTables.stringPrefix, text, offset)
  let total = max(length, stringLength)
  return ns.substring(with: NSRange(location: offset, length: total))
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
  let text: String
  let ns: NSString
  let positions: SanyPositions
  var nextOffset = 0
  var mode: String

  init(source: String, startMode: String) {
    self.text = source
    self.ns = source as NSString
    self.positions = getPositions(source as NSString)
    self.mode = startMode
  }

  func createToken(_ kind: Int, _ start: Int, _ length: Int) -> SanyToken {
    let image: String
    if start < 0 || length <= 0 || start >= ns.length {
      image = ""
    } else {
      image = ns.substring(with: NSRange(location: start, length: min(length, ns.length - start)))
    }
    let beginLine = start >= 0 && start < positions.lines.count ? positions.lines[start] : 0
    let beginColumn = start >= 0 && start < positions.columns.count ? positions.columns[start] : 0
    return SanyToken(
      kind: kind, image: image, beginLine: beginLine, beginColumn: beginColumn, next: nil)
  }

  func createEndOfFile() -> SanyToken {
    createToken(getKind("EOF"), ns.length - 1, 0)
  }

  func getLexicalError(_ start: Int, _ end: Int, _ after: String) -> SanyLexicalError {
    let index = end - 1
    let line = index >= 0 && index < positions.lines.count ? positions.lines[index] : 0
    let column = index >= 0 && index < positions.columns.count ? positions.columns[index] : 0
    let character =
      index >= 0 && index < ns.length
      ? ns.substring(with: NSRange(location: index, length: 1)) : ""
    let message: String
    if end < ns.length {
      message = formatLexicalError(line, column, character, after)
    } else if character == "\n" || character == "\r" {
      message = formatLexicalError(line + 1, 0, nil, after)
    } else {
      message = formatLexicalError(line, column + 1, nil, after)
    }
    let beginLine = start >= 0 && start < positions.lines.count ? positions.lines[start] : 0
    return SanyLexicalError(message: message, beginLine: beginLine, endLine: line)
  }

  private func startsWith(_ prefix: String, _ offset: Int) -> Bool {
    let units = Array(prefix.utf16)
    guard offset >= 0, offset + units.count <= ns.length else { return false }
    for (index, unit) in units.enumerated() where ns.character(at: offset + index) != unit {
      return false
    }
    return true
  }

  func skipComment() -> SanyLexicalError? {
    let start = nextOffset
    if startsWith("\\*", start) {
      var end = -1
      var index = start + 2
      while index < ns.length {
        let unit = ns.character(at: index)
        if unit == 0x0a || unit == 0x0d {
          end = index - start
          break
        }
        index += 1
      }
      if end == -1 { return getLexicalError(start, ns.length, "") }
      nextOffset += end + 1
      return nil
    }
    var depth = 0
    var chainStart = start
    var offset = start
    while offset < ns.length {
      if startsWith("(*", offset) {
        depth += 1
        offset += 2
        if depth > 1 { chainStart = offset }
      } else if startsWith("*)", offset) {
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
    return chainStart == ns.length ? nil : getLexicalError(chainStart, offset, "")
  }

  private func getSkippingToken(_ patterns: [String: [SanyTokenPattern]]) -> SanyLexerResult {
    while nextOffset < ns.length {
      let match = matchPatterns(patterns, ns, text, nextOffset)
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
    if mode == "DEFAULT" { return getSkippingToken(SanyLexerTables.defaultPatterns) }
    if mode == "PRAGMA" { return getSkippingToken(SanyLexerTables.pragmaPatterns) }
    while nextOffset < ns.length {
      let offset = nextOffset
      let unit = ns.character(at: offset)
      if unit == 0x20 || unit == 0x09 || unit == 0x0a || unit == 0x0d {
        nextOffset += 1
      } else if startsWith("(*", offset) || startsWith("\\*", offset) {
        if let error = skipComment() { return .error(error) }
      } else {
        let match = matchSpecToken(ns, text, offset)
        if match.length == 0 {
          let prefix = getTokenPrefix(ns, text, offset)
          let end = min(offset + prefix.utf16.count + 1, ns.length)
          let read = ns.substring(with: NSRange(location: offset, length: end - offset))
          let after = end < ns.length ? prefix : (read.utf16.count > 1 ? read : "")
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
