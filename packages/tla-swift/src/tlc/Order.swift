import Foundation

enum OrderData {
  static let sanyBuiltins: [String] = [
    "STRING",
    "FALSE",
    "TRUE",
    "BOOLEAN",
    "=",
    "/=",
    ".",
    "'",
    "\\lnot",
    "\\neg",
    "\\land",
    "\\lor",
    "\\equiv",
    "=>",
    "SUBSET",
    "UNION",
    "DOMAIN",
    "\\subseteq",
    "\\in",
    "\\notin",
    "\\",
    "\\intersect",
    "\\union",
    "\\times",
    "~>",
    "[]",
    "<>",
    "ENABLED",
    "UNCHANGED",
    "\\cdot",
    "-+->",
    "$AngleAct",
    "$BoundedChoose",
    "$BoundedExists",
    "$BoundedForall",
    "$CartesianProd",
    "$Case",
    "$ConjList",
    "$DisjList",
    "$Except",
    "$FcnApply",
    "$FcnConstructor",
    "$IfThenElse",
    "$NonRecursiveFcnSpec",
    "$Pair",
    "$RcdConstructor",
    "$RcdSelect",
    "$RecursiveFcnSpec",
    "$Seq",
    "$SetEnumerate",
    "$SetOfAll",
    "$SetOfFcns",
    "$SetOfRcds",
    "$SF",
    "$SquareAct",
    "$SubsetOf",
    "$TemporalExists",
    "$TemporalForall",
    "$TemporalWhile",
    "$Tuple",
    "$UnboundedChoose",
    "$UnboundedExists",
    "$UnboundedForall",
    "$WF",
    "$Nop",
    "$Qed",
    "$Pfcase",
    "$Have",
    "$Take",
    "$Pick",
    "$Witness",
    "$Suffices",
  ]
  static let tlcStartupStrings: [String] = [
    "STRING",
    "FALSE",
    "TRUE",
    "BOOLEAN",
    "=",
    "/=",
    ".",
    "'",
    "\\lnot",
    "\\neg",
    "\\land",
    "\\lor",
    "\\equiv",
    "=>",
    "SUBSET",
    "UNION",
    "DOMAIN",
    "\\subseteq",
    "\\in",
    "\\notin",
    "\\",
    "\\intersect",
    "\\union",
    "\\times",
    "~>",
    "[]",
    "<>",
    "ENABLED",
    "UNCHANGED",
    "\\cdot",
    "-+->",
    "$AngleAct",
    "$BoundedChoose",
    "$BoundedExists",
    "$BoundedForall",
    "$CartesianProd",
    "$Case",
    "$ConjList",
    "$DisjList",
    "$Except",
    "$FcnApply",
    "$FcnConstructor",
    "$IfThenElse",
    "$NonRecursiveFcnSpec",
    "$Pair",
    "$RcdConstructor",
    "$RcdSelect",
    "$RecursiveFcnSpec",
    "$Seq",
    "$SetEnumerate",
    "$SetOfAll",
    "$SetOfFcns",
    "$SetOfRcds",
    "$SF",
    "$SquareAct",
    "$SubsetOf",
    "$TemporalExists",
    "$TemporalForall",
    "$TemporalWhile",
    "$Tuple",
    "$UnboundedChoose",
    "$UnboundedExists",
    "$UnboundedForall",
    "$WF",
    "$Nop",
    "$Qed",
    "$Pfcase",
    "$Have",
    "$Take",
    "$Pick",
    "$Witness",
    "$Suffices",
    "***I do not exist***",
    "--TLA+ BUILTINS--",
    "Formal_0",
    "Formal_1",
    "Formal_2",
    "[",
    "^",
    "/",
    "*",
    "-",
    "-.",
    "+",
    "^+",
    "^*",
    "^#",
    "<",
    "\\leq",
    ">",
    "\\geq",
    "...",
    "..",
    "|",
    "||",
    "&&",
    "&",
    "$$",
    "$",
    "??",
    "%%",
    "%",
    "##",
    "++",
    "--",
    "**",
    "//",
    "^^",
    "@@",
    "!!",
    "|-",
    "|=",
    "-|",
    "=|",
    "<:",
    ":>",
    ":=",
    "::=",
    "\\oplus",
    "\\ominus",
    "\\odot",
    "\\oslash",
    "\\otimes",
    "\\uplus",
    "\\sqcap",
    "\\sqcup",
    "\\div",
    "\\wr",
    "\\star",
    "\\o",
    "\\bigcirc",
    "\\bullet",
    "\\prec",
    "\\succ",
    "\\preceq",
    "\\succeq",
    "\\sim",
    "\\simeq",
    "\\ll",
    "\\gg",
    "\\asymp",
    "\\subset",
    "\\supset",
    "\\supseteq",
    "\\approx",
    "\\cong",
    "\\sqsubset",
    "\\sqsubseteq",
    "\\sqsupset",
    "\\sqsupseteq",
    "\\doteq",
    "\\propto",
    "~",
    "¬",
    "□",
    "◇",
    "/\\",
    "∧",
    "\\/",
    "∨",
    "<=>",
    "≡",
    "⇔",
    "#",
    "≠",
    "<=",
    "=<",
    "≤",
    ">=",
    "≥",
    "\\X",
    "×",
    "\\cap",
    "∩",
    "\\cup",
    "∪",
    "\\circ",
    "∘",
    "(+)",
    "⊕",
    "(-)",
    "⊖",
    "(.)",
    "⊙",
    "(/)",
    "⊘",
    "(\\X)",
    "⊗",
    "≈",
    "≔",
    "≍",
    "◯",
    "⩴",
    "●",
    "⋅",
    "≅",
    "÷",
    "≐",
    "‥",
    "…",
    "‼",
    "≫",
    "⇒",
    "∈",
    "⫤",
    "↝",
    "≪",
    "⊣",
    "∉",
    "⇸",
    "≺",
    "⪯",
    "∝",
    "⁇",
    "⊨",
    "⊢",
    "∼",
    "≃",
    "⊓",
    "⊔",
    "⊏",
    "⊑",
    "⊐",
    "⊒",
    "⋆",
    "⊂",
    "⊆",
    "≻",
    "⪰",
    "⊃",
    "⊇",
    "⊎",
    "‖",
    "≀",
    "⁺",
    "@",
  ]
  static let sanyNodeNames: [String] = [
    "Not a node",
    "N_ActDecl",
    "N_ActionExpr",
    "N_AssumeDecl",
    "N_AssumeProve",
    "N_Assumption",
    "N_BeginModule",
    "N_Body",
    "N_BoundedQuant",
    "N_Case",
    "N_CaseArm",
    "N_CaseStatement",
    "N_ChooseStatement",
    "N_ConjItem",
    "N_ConjList",
    "N_ConsDecl",
    "N_DisjItem",
    "N_DisjList",
    "N_EndModule",
    "N_Except",
    "N_ExceptComponent",
    "N_ExceptSpec",
    "N_Times",
    "N_Extends",
    "N_FairnessExpr",
    "N_FcnAppl",
    "N_FcnConst",
    "N_FieldSet",
    "N_FieldVal",
    "N_FunctionDefinition",
    "N_FunctionParam",
    "N_GeneralId",
    "N_GenInfixOp",
    "N_GenNonExpPrefixOp",
    "N_GenPostfixOp",
    "N_GenPrefixOp",
    "N_IdentDecl",
    "N_Real",
    "N_IdentifierTuple",
    "N_IdentLHS",
    "N_IdPrefix",
    "N_IdPrefixElement",
    "N_IfThenElse",
    "N_InfixDecl",
    "N_InfixExpr",
    "N_InfixLHS",
    "N_InfixOp",
    "N_InnerProof",
    "N_Instance",
    "N_NonLocalInstance",
    "N_Integer",
    "N_LeafProof",
    "N_LetDefinitions",
    "N_LetIn",
    "N_MaybeBound",
    "N_Module",
    "N_ModuleDefinition",
    "N_NonExpPrefixOp",
    "N_Number",
    "N_NumberedAssumeProve",
    "N_OpApplication",
    "N_OpArgs",
    "N_OperatorDefinition",
    "N_OtherArm",
    "N_ParamDecl",
    "N_ParamDeclaration",
    "N_ParenExpr",
    "N_PostfixDecl",
    "N_PostfixExpr",
    "N_PostfixLHS",
    "N_PostfixOp",
    "N_PrefixDecl",
    "N_PrefixExpr",
    "N_PrefixLHS",
    "N_PrefixOp",
    "N_Proof",
    "N_ProofLet",
    "N_ProofName",
    "N_ProofStatement",
    "N_ProofStep",
    "N_QEDStep",
    "N_QuantBound",
    "N_RcdConstructor",
    "N_RecordComponent",
    "N_SetEnumerate",
    "N_SetOfAll",
    "N_SetOfFcns",
    "N_SetOfRcds",
    "N_String",
    "N_SubsetOf",
    "N_Substitution",
    "N_TempDecl",
    "N_Theorem",
    "N_Tuple",
    "N_UnBoundedOrBoundedChoose",
    "N_UnboundedQuant",
    "N_VariableDeclaration",
    "Token =",
    "Token \\in",
    "N_NewSymb",
    "N_Lambda",
    "N_Recursive",
    "N_Label",
    "N_StructOp",
    "N_NumerableStep",
    "N_TerminalProof",
    "N_UseOrHide",
    "N_NonExprBody",
    "N_DefStep",
    "N_HaveStep",
    "N_TakeStep",
    "N_WitnessStep",
    "N_PickStep",
    "N_CaseStep",
    "N_AssertStep",
  ]
  static let sanyOperatorSynonyms: [[String]] = [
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
}

// A port of tla-ts packages/tla-ts/src/tlc/order.ts: TLC's string and symbol order.

enum OrderTokenKind: String {
  case identifier = "Identifier"
  case number = "Number"
  case decimal = "Decimal"
  case string = "String"
  case operatorToken = "Operator"
  case keyword = "Keyword"
  case step = "Step"
  case separator = "Separator"
  case moduleEnd = "ModuleEnd"
  case end = "End"
}

struct OrderToken {
  let kind: OrderTokenKind
  let text: String
  let spelling: String?
  let line: Int
  let column: Int
  let endColumn: Int
}

struct OrderTokenList {
  let tokens: [OrderToken]
  let start: Int
  let end: Int

  var length: Int { end - start }

  func token(_ index: Int) -> OrderToken? {
    index >= 0 && index < length ? tokens[start + index] : nil
  }

  func getKind(_ index: Int) -> OrderTokenKind? { token(index)?.kind }

  func getText(_ index: Int) -> String? {
    guard let token = token(index) else { return nil }
    if token.kind == .separator || token.kind == .moduleEnd {
      return token.spelling ?? token.text
    }
    return token.text
  }

  func getLine(_ index: Int) -> Int { tokens[start + index].line }
  func getColumn(_ index: Int) -> Int { tokens[start + index].column }

  func slice(_ start: Int, _ end: Int) -> OrderTokenList {
    OrderTokenList(tokens: tokens, start: self.start + start, end: self.start + end)
  }
}

enum OrderOperators {
  static let keywords: Set<String> = [
    "ACTION",
    "ACTIONS",
    "ASSUME",
    "ASSUMPTION",
    "AXIOM",
    "BY",
    "CASE",
    "CHOOSE",
    "CONSTANT",
    "CONSTANTS",
    "COROLLARY",
    "DEF",
    "DEFINE",
    "DEFS",
    "DOMAIN",
    "ELSE",
    "ENABLED",
    "EXCEPT",
    "EXTENDS",
    "HAVE",
    "HIDE",
    "IF",
    "IN",
    "INSTANCE",
    "LAMBDA",
    "LEMMA",
    "LET",
    "LOCAL",
    "MODULE",
    "NEW",
    "OBVIOUS",
    "OMITTED",
    "ONLY",
    "OTHER",
    "PICK",
    "PROOF",
    "PROPOSITION",
    "PROVE",
    "QED",
    "RECURSIVE",
    "STATE",
    "SUBSET",
    "SUFFICES",
    "TAKE",
    "TEMPORAL",
    "TEMPORALS",
    "THEN",
    "THEOREM",
    "UNCHANGED",
    "UNION",
    "USE",
    "VARIABLE",
    "VARIABLES",
    "WITH",
    "WITNESS",
  ]

  static let operators: [(spelling: String, text: String)] = [
    ("\\", "\\"),
    ("\\in", "\\in"),
    ("\\notin", "\\notin"),
    ("\\subseteq", "\\subseteq"),
    ("\\subset", "\\subset"),
    ("\\supseteq", "\\supseteq"),
    ("\\supset", "\\supset"),
    ("\\cup", "\\cup"),
    ("\\union", "\\cup"),
    ("\\cap", "\\cap"),
    ("\\intersect", "\\cap"),
    ("\\X", "\\X"),
    ("\\times", "\\X"),
    ("\\o", "\\o"),
    ("\\circ", "\\o"),
    ("\\div", "\\div"),
    ("\\land", "/\\"),
    ("\\lor", "\\/"),
    ("\\lnot", "~"),
    ("\\neg", "~"),
    ("\\equiv", "<=>"),
    ("\\leq", "<="),
    ("\\geq", ">="),
    ("\\A", "\\A"),
    ("\\forall", "\\A"),
    ("\\E", "\\E"),
    ("\\exists", "\\E"),
    ("\\AA", "\\AA"),
    ("\\EE", "\\EE"),
    ("\\cdot", "\\cdot"),
    ("\\sqsubseteq", "\\sqsubseteq"),
    ("\\sqsupseteq", "\\sqsupseteq"),
    ("\\sqsubset", "\\sqsubset"),
    ("\\sqsupset", "\\sqsupset"),
    ("\\sqcap", "\\sqcap"),
    ("\\sqcup", "\\sqcup"),
    ("\\oplus", "\\oplus"),
    ("\\ominus", "\\ominus"),
    ("\\otimes", "\\otimes"),
    ("\\oslash", "\\oslash"),
    ("\\odot", "\\odot"),
    ("\\uplus", "\\uplus"),
    ("\\prec", "\\prec"),
    ("\\preceq", "\\preceq"),
    ("\\succ", "\\succ"),
    ("\\succeq", "\\succeq"),
    ("\\sim", "\\sim"),
    ("\\simeq", "\\simeq"),
    ("\\approx", "\\approx"),
    ("\\cong", "\\cong"),
    ("\\asymp", "\\asymp"),
    ("\\doteq", "\\doteq"),
    ("\\propto", "\\propto"),
    ("\\wr", "\\wr"),
    ("\\star", "\\star"),
    ("\\bullet", "\\bullet"),
    ("\\bigcirc", "\\bigcirc"),
    ("\\ll", "\\ll"),
    ("\\gg", "\\gg"),
    ("-+->", "-+->"),
    ("(\\X)", "\\otimes"),
    ("<=>", "<=>"),
    ("|->", "|->"),
    ("...", "..."),
    ("::=", "::="),
    (">>_", ">>_"),
    ("(+)", "\\oplus"),
    ("(-)", "\\ominus"),
    ("(.)", "\\odot"),
    ("(/)", "\\oslash"),
    ("==", "=="),
    ("=>", "=>"),
    ("=<", "<="),
    ("=|", "=|"),
    ("<<", "<<"),
    ("<=", "<="),
    ("<>", "<>"),
    ("<-", "<-"),
    (">>", ">>"),
    (">=", ">="),
    ("/\\", "/\\"),
    ("\\/", "\\/"),
    ("/=", "#"),
    ("[]", "[]"),
    ("]_", "]_"),
    ("|-", "|-"),
    ("|=", "|="),
    ("||", "||"),
    ("->", "->"),
    ("-|", "-|"),
    ("~>", "~>"),
    ("..", ".."),
    ("::", "::"),
    (":=", ":="),
    (":>", ":>"),
    ("<:", "<:"),
    ("@@", "@@"),
    ("++", "++"),
    ("--", "--"),
    ("-.", "-."),
    ("**", "**"),
    ("//", "//"),
    ("^^", "^^"),
    ("^+", "^+"),
    ("^*", "^*"),
    ("^#", "^#"),
    ("%%", "%%"),
    ("##", "##"),
    ("&&", "&&"),
    ("$$", "$$"),
    ("??", "??"),
    ("!!", "!!"),
    ("=", "="),
    ("<", "<"),
    (">", ">"),
    ("/", "/"),
    ("[", "["),
    ("]", "]"),
    ("(", "("),
    (")", ")"),
    ("{", "{"),
    ("}", "}"),
    ("|", "|"),
    ("-", "-"),
    ("~", "~"),
    (".", "."),
    (":", ":"),
    ("@", "@"),
    (",", ","),
    ("'", "'"),
    ("!", "!"),
    ("#", "#"),
    ("%", "%"),
    ("+", "+"),
    ("*", "*"),
    ("^", "^"),
    ("&", "&"),
    ("$", "$"),
    ("?", "?"),
    ("∃", "\\E"),
    ("∀", "\\A"),
    ("∷", "::"),
    ("≜", "=="),
    ("⟨", "<<"),
    ("⟩_", ">>_"),
    ("⟩", ">>"),
    ("→", "->"),
    ("←", "<-"),
    ("↦", "|->"),
    ("⁺", "^+"),
    ("¬", "~"),
    ("□", "[]"),
    ("◇", "<>"),
    ("∧", "/\\"),
    ("∨", "\\/"),
    ("∈", "\\in"),
    ("≈", "\\approx"),
    ("≔", ":="),
    ("≍", "\\asymp"),
    ("◯", "\\bigcirc"),
    ("⩴", "::="),
    ("●", "\\bullet"),
    ("∩", "\\cap"),
    ("⋅", "\\cdot"),
    ("∘", "\\o"),
    ("≅", "\\cong"),
    ("∪", "\\cup"),
    ("÷", "\\div"),
    ("≐", "\\doteq"),
    ("‥", ".."),
    ("…", "..."),
    ("≡", "<=>"),
    ("‼", "!!"),
    ("≥", ">="),
    ("≫", "\\gg"),
    ("⇔", "<=>"),
    ("⇒", "=>"),
    ("⫤", "=|"),
    ("↝", "~>"),
    ("≤", "<="),
    ("≪", "\\ll"),
    ("⊣", "-|"),
    ("≠", "#"),
    ("∉", "\\notin"),
    ("⊙", "\\odot"),
    ("⊖", "\\ominus"),
    ("⊕", "\\oplus"),
    ("⊘", "\\oslash"),
    ("⊗", "\\otimes"),
    ("⇸", "-+->"),
    ("≺", "\\prec"),
    ("⪯", "\\preceq"),
    ("∝", "\\propto"),
    ("⁇", "??"),
    ("⊨", "|="),
    ("⊢", "|-"),
    ("∼", "\\sim"),
    ("≃", "\\simeq"),
    ("⊓", "\\sqcap"),
    ("⊔", "\\sqcup"),
    ("⊏", "\\sqsubset"),
    ("⊑", "\\sqsubseteq"),
    ("⊐", "\\sqsupset"),
    ("⊒", "\\sqsupseteq"),
    ("⋆", "\\star"),
    ("⊂", "\\subset"),
    ("⊆", "\\subseteq"),
    ("≻", "\\succ"),
    ("⪰", "\\succeq"),
    ("⊃", "\\supset"),
    ("⊇", "\\supseteq"),
    ("×", "\\X"),
    ("⊎", "\\uplus"),
    ("‖", "||"),
    ("≀", "\\wr"),
  ]

  private static let byFirst: [Character: [(spelling: [Character], text: String)]] = {
    var table: [Character: [(spelling: [Character], text: String)]] = [:]
    for entry in operators {
      let characters = Array(entry.spelling)
      guard let first = characters.first else { continue }
      table[first, default: []].append((characters, entry.text))
    }
    for key in table.keys {
      table[key]!.sort { $0.spelling.count > $1.spelling.count }
    }
    return table
  }()

  static func match(_ chars: [Character], _ index: Int) -> (spelling: String, text: String)? {
    guard index < chars.count else { return nil }
    if let candidates = byFirst[chars[index]] {
      for candidate in candidates {
        if candidate.spelling.count == 1 { continue }
        if index + candidate.spelling.count <= chars.count
          && Array(chars[index..<index + candidate.spelling.count]) == candidate.spelling
        {
          return (String(candidate.spelling), candidate.text)
        }
      }
    }
    if let candidates = byFirst[chars[index]] {
      for candidate in candidates where candidate.spelling.count == 1 {
        return (String(candidate.spelling), candidate.text)
      }
    }
    return nil
  }
}

func orderIsDigit(_ character: Character) -> Bool { character >= "0" && character <= "9" }
func orderIsLetter(_ character: Character) -> Bool {
  (character >= "a" && character <= "z") || (character >= "A" && character <= "Z")
}
func orderIsIdentifierCharacter(_ character: Character) -> Bool {
  orderIsLetter(character) || orderIsDigit(character) || character == "_"
}

private struct OrderScanner {
  let source: [Character]
  var index: Int
  var line: Int
  var lineStart: Int
  var tokens: [OrderToken] = []
  var names: [String: String] = [:]

  init(_ text: String, start: Int, line: Int, lineStart: Int) {
    source = Array(text)
    index = start
    self.line = line
    self.lineStart = lineStart
  }

  var column: Int { index - lineStart + 1 }

  mutating func push(
    _ kind: OrderTokenKind, _ text: String, length: Int, spelling: String? = nil
  ) {
    let column = self.column
    tokens.append(
      OrderToken(
        kind: kind, text: text, spelling: spelling, line: line, column: column,
        endColumn: column + length - 1))
    advance(length)
  }

  mutating func advance(_ length: Int) {
    for _ in 0..<length {
      let character = source[index]
      if character == "\n" || (character == "\r" && (index + 1 >= source.count || source[index + 1] != "\n")) {
        line += 1
        lineStart = index + 1
      }
      index += 1
    }
  }

  func starts(with text: String, at position: Int) -> Bool {
    let characters = Array(text)
    guard position + characters.count <= source.count else { return false }
    return Array(source[position..<position + characters.count]) == characters
  }

  func runLength(_ character: Character, at position: Int) -> Int {
    var count = 0
    while position + count < source.count, source[position + count] == character { count += 1 }
    return count
  }

  func skipClass(_ start: Int, _ matches: (Character) -> Bool) -> Int {
    var end = start
    while end < source.count, matches(source[end]) { end += 1 }
    return end
  }

mutating func scan() throws -> [OrderToken] {
    var moduleDepth = 0
    scanLoop: while index < source.count {
      let code = source[index]
      if code == " " || code == "\t" {
        while index < source.count, source[index] == " " || source[index] == "\t" { index += 1 }
        continue
      }
      if code == "\n" || code == "\r" { advance(1); continue }
      if code == "\\" {
        if index + 1 < source.count, source[index + 1] == "*" {
          while index < source.count, source[index] != "\n", source[index] != "\r" { index += 1 }
          continue
        }
        if index + 1 < source.count {
          let base = source[index + 1]
          let digits: String?
          switch base {
          case "b", "B": digits = "01"
          case "o", "O": digits = "01234567"
          case "h", "H": digits = "0123456789abcdefABCDEF"
          default: digits = nil
          }
          if let digits {
            var end = index + 2
            while end < source.count, digits.contains(source[end]) { end += 1 }
            if end > index + 2 {
              let numeral = String(source[index..<end])
              push(.number, numeral, length: end - index)
              continue
            }
          }
        }
      }
      if code == "(" && index + 1 < source.count && source[index + 1] == "*" {
        var depth = 0
        while true {
          guard index < source.count else {
            throw SyntaxError(message: "Lexical error: Unterminated comment", line: line, column: column)
          }
          if starts(with: "(*", at: index) {
            depth += 1
            advance(2)
          } else if starts(with: "*)", at: index) {
            depth -= 1
            advance(2)
            if depth == 0 { break }
          } else if source[index] == "\n" || source[index] == "\r" {
            advance(1)
          } else {
            index += 1
          }
        }
        continue
      }
      if code == "-" && starts(with: "----", at: index) {
        let length = runLength("-", at: index)
        var keyword = index + length
        while keyword < source.count, source[keyword] == " " { keyword += 1 }
        let isHeader = starts(with: "MODULE", at: keyword)
        let imageEnd = isHeader ? keyword + 6 : index + length
        let image = String(source[index..<imageEnd])
        push(.separator, "----", length: length, spelling: image == "----" ? nil : image)
        if !isHeader { continue }
        moduleDepth += 1
        advance(keyword - index)
        push(.keyword, "MODULE", length: 6)
        continue
      }
      if code == "=" && starts(with: "====", at: index) {
        let length = runLength("=", at: index)
        let image = String(source[index..<index + length])
        push(.moduleEnd, "====", length: length, spelling: length == 4 ? nil : image)
        moduleDepth -= 1
        if moduleDepth <= 0 { break scanLoop }
        continue
      }
      if code == "\"" {
        let startLine = line
        let startColumn = column
        advance(1)
        var characters = ""
        while true {
          guard index < source.count else {
            throw SyntaxError(message: "Lexical error: Unterminated string", line: line, column: column)
          }
          let next = source[index]
          if next == "\"" { break }
          if next == "\n" || next == "\r" {
            throw SyntaxError(message: "Lexical error: Unterminated string", line: line, column: column)
          }
          if next == "\\" {
            guard index + 1 < source.count else {
              throw SyntaxError(message: "Lexical error: Invalid escape in string", line: line, column: column)
            }
            let escaped = source[index + 1]
            switch escaped {
            case "n": characters.append("\n")
            case "t": characters.append("\t")
            case "r": characters.append("\r")
            case "f": characters.append("\u{0C}")
            case "\\": characters.append("\\")
            case "\"": characters.append("\"")
            default:
              throw SyntaxError(message: "Lexical error: Invalid escape in string", line: line, column: column)
            }
            advance(2)
            continue
          }
          var end = index + 1
          while end < source.count {
            let inner = source[end]
            if inner == "\"" || inner == "\\" || inner == "\n" || inner == "\r" { break }
            end += 1
          }
          characters += String(source[index..<end])
          index = end
        }
        advance(1)
        tokens.append(
          OrderToken(
            kind: .string, text: characters, spelling: nil, line: startLine, column: startColumn,
            endColumn: column - 1))
        continue
      }
      if orderIsIdentifierCharacter(code) {
        let firstLetter = skipClass(index) { orderIsDigit($0) || $0 == "_" }
        if firstLetter >= source.count || !orderIsLetter(source[firstLetter]) {
          var position = index
          while position < firstLetter {
            if source[position] == "_" {
              let saved = index
              index = position
              push(.operatorToken, "_", length: 1)
              position += 1
              index = position
              _ = saved
              continue
            }
            let end = skipClass(position) { orderIsDigit($0) }
            let number = String(source[position..<end])
            index = position
            push(.number, number, length: end - position)
            position = end
            index = position
          }
          index = firstLetter
          continue
        }
        if starts(with: "WF_", at: index) || starts(with: "SF_", at: index) {
          push(.keyword, String(source[index..<index + 3]), length: 3)
          continue
        }
        let end = skipClass(firstLetter + 1) { orderIsIdentifierCharacter($0) }
        let word = String(source[index..<end])
        let known = names[word]
        let name = known ?? word
        if known == nil { names[word] = word }
        push(
          OrderOperators.keywords.contains(word) ? .keyword : .identifier, name,
          length: end - index)
        continue
      }
      if code.unicodeScalars.count == 1, "ℕℤℝ".contains(code) {
        push(.identifier, String(code), length: 1)
        continue
      }
      if code == "<" {
        let isImplicit = index + 1 < source.count && (source[index + 1] == "+" || source[index + 1] == "*")
        let levelEnd = isImplicit ? index + 2 : skipClass(index + 1) { orderIsDigit($0) }
        if levelEnd > index + 1, levelEnd < source.count, source[levelEnd] == ">" {
          let isNamed = true
          let nameEnd = isNamed ? skipClass(levelEnd + 1) { orderIsIdentifierCharacter($0) } : levelEnd + 1
          let isDash =
            isNamed && nameEnd == levelEnd + 1 && nameEnd < source.count
            && (source[nameEnd] == "*" || source[nameEnd] == "-")
          var end = isDash ? nameEnd + 1 : nameEnd
          while end < source.count, source[end] == "." { end += 1 }
          let text = String(source[index..<end])
          push(.step, text, length: end - index)
          continue
        }
      }
      if let match = OrderOperators.match(source, index) {
        let spelling = match.spelling
        let length = spelling.count
        push(
          .operatorToken, match.text, length: length,
          spelling: spelling == match.text ? nil : spelling)
        continue
      }
      throw SyntaxError(
        message: "Lexical error: Unexpected character \(code)", line: line, column: column)
    }
    tokens.append(
      OrderToken(
        kind: .end, text: "", spelling: nil, line: line, column: column, endColumn: column))
    return tokens
  }
}

private func findModuleHeader(_ characters: [Character]) -> Int? {
  var index = 0
  while index + 4 < characters.count {
    if characters[index] == "-" {
      var end = index
      while end < characters.count, characters[end] == "-" { end += 1 }
      if end - index >= 4 {
        var keyword = end
        while keyword < characters.count, characters[keyword] == " " { keyword += 1 }
        if keyword + 6 <= characters.count,
          String(characters[keyword..<keyword + 6]) == "MODULE"
        {
          return index
        }
      }
      index = end
      continue
    }
    index += 1
  }
  return nil
}

func scanOrderTokens(_ source: String) throws -> [OrderToken] {
  let cache = CheckSession.current.parsedSources?.standard
  if let tokens = cache?.orderTokens[Data(source.utf8)] { return tokens }
  let characters = Array(source)
  guard let header = findModuleHeader(characters) else {
    throw SyntaxError(
      message: "Expected a module header such as ---- MODULE Name ----", line: 1, column: 1)
  }
  var line = 1
  var lineStart = 0
  for index in 0..<header {
    if characters[index] == "\n" {
      line += 1
      lineStart = index + 1
    }
  }
  var scanner = OrderScanner(source, start: header, line: line, lineStart: lineStart)
  let tokens = try scanner.scan()
  if let cache, cache.sources.contains(Data(source.utf8)) {
    cache.orderTokens[Data(source.utf8)] = tokens
  }
  return tokens
}

private let orderStringEscapes: [Character: String] = [
  "\\": "\\\\", "\"": "\\\"", "\n": "\\n", "\t": "\\t", "\r": "\\r", "\u{0C}": "\\f",
]

private func orderEscapeString(_ text: String) -> String {
  var result = ""
  for character in text {
    if let escaped = orderStringEscapes[character] { result += escaped } else { result.append(character) }
  }
  return result
}

private func orderListTokens(_ tokens: [OrderToken]) -> OrderTokenList {
  var list = tokens
  for index in list.indices where list[index].kind == .separator || list[index].kind == .moduleEnd {
    let original = tokens[index]
    let text = original.spelling ?? original.text
    list[index] = OrderToken(
      kind: original.kind, text: text, spelling: original.spelling, line: original.line,
      column: original.column, endColumn: original.endColumn)
  }
  return OrderTokenList(tokens: list, start: 0, end: list.count)
}

private func orderIsAdjacent(_ tokens: OrderTokenList, _ left: Int, _ right: Int) -> Bool {
  guard right < tokens.length else { return false }
  return tokens.getLine(right) == tokens.getLine(left)
    && tokens.getColumn(right)
      == tokens.getColumn(left) + (tokens.getText(left) ?? "").utf16.count
}

private func orderGetTokenTexts(_ tokens: OrderTokenList) -> [String] {
  var texts: [String] = []
  var index = 0
  while index < tokens.length {
    let text = tokens.getText(index) ?? ""
    let next = index + 1 < tokens.length ? tokens.getText(index + 1) ?? "" : ""
    let isStep =
      text == "<" && orderIsAdjacent(tokens, index, index + 1)
      && (next.allSatisfy({ orderIsDigit($0) }) && !next.isEmpty || next == "*" || next == "+")
      && tokens.getText(index + 2) == ">" && orderIsAdjacent(tokens, index + 1, index + 2)
    if isStep {
      index += orderIsAdjacent(tokens, index + 2, index + 3) ? 3 : 2
      continue
    }
    let isHeader = text == "MODULE" && tokens.getKind(index - 1) == .separator
    if isHeader {
      index += 1
      continue
    }
    if tokens.getKind(index) == .string {
      texts.append("\"\(orderEscapeString(text))\"")
    } else {
      texts.append(text)
    }
    index += 1
  }
  return texts
}

struct OrderModuleTexts {
  let parsed: [String]
  let strings: [String]
}

func getParsedTexts(_ tokens: [OrderToken]) -> [String] {
  orderGetTokenTexts(orderListTokens(tokens))
}

private func orderDistinct(_ values: [String]) -> [String] {
  var result: [String] = []
  var seen = Set<String>()
  for value in values where seen.insert(value).inserted { result.append(value) }
  return result
}

private func orderGetStrings(_ tokens: OrderTokenList) -> [String] {
  var strings: [String] = []
  for index in 0..<tokens.length where tokens.getKind(index) == .string {
    strings.append(tokens.getText(index) ?? "")
  }
  return strings
}

private func orderGetDistinctTexts(_ unit: OrderTokenList) -> OrderModuleTexts {
  OrderModuleTexts(
    parsed: orderDistinct(orderGetTokenTexts(unit)),
    strings: orderDistinct(orderGetStrings(unit)))
}

func getUnitTexts(_ tokens: [OrderToken]) -> OrderModuleTexts {
  orderGetDistinctTexts(orderListTokens(tokens))
}

private struct OrderModuleRange {
  let start: Int
  let end: Int
}

private func orderGetRanges(_ tokens: OrderTokenList) -> [String: OrderModuleRange] {
  var ranges: [String: OrderModuleRange] = [:]
  var open: [(name: String, start: Int)] = []
  if tokens.length == 0 { return ranges }
  for index in 0..<tokens.length {
    let kind = tokens.getKind(index)
    if kind == .separator && tokens.getText(index + 1) == "MODULE" {
      open.append((name: tokens.getText(index + 2) ?? "", start: index))
    }
    if kind == .moduleEnd, let closed = open.popLast(), ranges[closed.name] == nil {
      ranges[closed.name] = OrderModuleRange(start: closed.start, end: index + 1)
    }
  }
  return ranges
}

func getModuleTexts(_ tokens: [OrderToken]) -> OrderModuleTexts {
  let list = orderListTokens(tokens)
  let ranges = orderGetRanges(list)
  let name = list.getText(2) ?? ""
  let range = ranges[name] ?? OrderModuleRange(start: 0, end: 0)
  return orderGetDistinctTexts(list.slice(range.start, range.end))
}

private func orderModuleName(_ tokens: OrderTokenList) -> String? { tokens.getText(2) }

private func orderGetModuleRange(
  _ tokens: OrderTokenList, _ ranges: [String: OrderModuleRange]
) -> OrderModuleRange {
  ranges[orderModuleName(tokens) ?? ""] ?? OrderModuleRange(start: 0, end: 0)
}

private func orderFindModule(_ modules: [SimpleOrderModule], _ name: String) -> SimpleOrderModule? {
  for module in modules {
    if module.name == name { return module }
    if let found = orderFindModule(module.modules, name) { return found }
  }
  return nil
}

final class ParsedOrderModule {
  let tokens: OrderTokenList
  let start: Int
  let end: Int
  let isNested: Bool
  let isTreeOnly: Bool
  let isStandard: Bool
  let text: String?
  var texts: OrderModuleTexts?
  private var syntax: [SyntaxModule]?
  private var cachedModule: SimpleOrderModule?
  private let sourceName: String?

  init(
    tokens: OrderTokenList, start: Int, end: Int, isNested: Bool, isTreeOnly: Bool,
    isStandard: Bool, text: String?, syntax: [SyntaxModule]?, sourceName: String?
  ) {
    self.tokens = tokens
    self.start = start
    self.end = end
    self.isNested = isNested
    self.isTreeOnly = isTreeOnly
    self.isStandard = isStandard
    self.text = text
    self.syntax = syntax
    self.sourceName = sourceName
  }

  func unitTokens() -> OrderTokenList { tokens.slice(start, end) }

  func getModule() -> SimpleOrderModule {
    if let cachedModule { return cachedModule }
    var found: SyntaxModule?
    let name = orderModuleName(tokens.slice(start, end)) ?? sourceName ?? ""
    if let syntax {
      if let top = syntax.first {
        if top.name == name {
          found = top
        } else {
          found = orderFindModuleSyntax(top.units, name)
        }
      }
    }
    let module: SimpleOrderModule
    if let found {
      module = SimpleOrderModule.build(found, tokens: tokens, start: start, end: end)
    } else {
      module = SimpleOrderModule(name: name)
    }
    cachedModule = module
    return module
  }
}

private func orderFindModuleSyntax(_ units: [SyntaxModuleUnit], _ name: String) -> SyntaxModule? {
  for unit in units where unit.kind == .module {
    if let syntax = unit.module {
      if syntax.name == name { return syntax }
      if let found = orderFindModuleSyntax(syntax.units, name) { return found }
    }
  }
  return nil
}

final class OrderModuleSet {
  let rootSource: String
  let loadModule: ((String) -> String?)?
  private var cache: [String: ParsedOrderModule] = [:]
  private var nested: [String: ParsedOrderModule] = [:]
  private(set) var root: ParsedOrderModule!
  private var loadedSources: [String: String] = [:]

  init(source: String, loadModule: ((String) -> String?)?) {
    self.rootSource = source
    self.loadModule = loadModule
    root = parseSource(name: nil, source: source, isStandard: false)
  }

  private func parseSource(name: String?, source: String, isStandard: Bool) -> ParsedOrderModule {
    let tokens: [OrderToken]
    do {
      tokens = try scanOrderTokens(source)
    } catch {
      tokens = []
    }
    let list = orderListTokens(tokens)
    let ranges = orderGetRanges(list)
    let range = orderGetModuleRange(list, ranges)
    let syntax = try? parseModules(source)
    let module = ParsedOrderModule(
      tokens: list, start: range.start, end: range.end, isNested: false, isTreeOnly: false,
      isStandard: isStandard, text: source, syntax: syntax, sourceName: name)
    if let name { cache[name] = module }
    let topName = orderModuleName(list) ?? ""
    for (nestedName, nestedRange) in ranges {
      if nestedRange.start == range.start || nestedName == topName { continue }
      if nested[nestedName] != nil { continue }
      let nestedModule = ParsedOrderModule(
        tokens: list, start: nestedRange.start, end: nestedRange.end, isNested: true,
        isTreeOnly: false, isStandard: isStandard, text: source, syntax: syntax,
        sourceName: nestedName)
      nested[nestedName] = nestedModule
    }
    return module
  }

  func getParsed(_ name: String?) -> ParsedOrderModule {
    guard let name else { return root }
    if let module = nested[name] { return module }
    if let cached = cache[name] { return cached }
    var isStandard = false
    var source = loadModule?(name)
    if source == nil {
      source = getSanyStandardModuleText(name)
      isStandard = source != nil
    }
    if let source {
      loadedSources[name] = source
      let module = parseSource(name: name, source: source, isStandard: isStandard)
      return module
    }
    let empty = ParsedOrderModule(
      tokens: OrderTokenList(tokens: [], start: 0, end: 0), start: 0, end: 0, isNested: false,
      isTreeOnly: false, isStandard: false, text: nil, syntax: nil, sourceName: name)
    cache[name] = empty
    return empty
  }

  func getLoadedSource(_ name: String) -> String? {
    if let source = loadedSources[name] { return source }
    return loadModule?(name)
  }

  func parseModuleText(_ source: String, name: String) -> SimpleOrderModule {
    let parsed = parseSource(name: name, source: source, isStandard: false)
    return parsed.getModule()
  }
}

struct OrderLocation {
  let line: Int
  let column: Int
}

struct OrderDefinition {
  let name: String
  let isLocal: Bool
  let location: OrderLocation
}

struct OrderDeclaration {
  let name: String
}

struct OrderInstance {
  let name: String?
  let module: String
  let isLocal: Bool
  let location: OrderLocation
}

struct OrderAssumption {
  let name: String?
  let location: OrderLocation
}

struct OrderTheorem {
  let name: String?
  let location: OrderLocation
}

struct OrderUnit {
  let kind: String
  let names: [String]
  let location: OrderLocation
}

final class SimpleOrderModule {
  let name: String
  var extends: [String] = []
  var definitions: [OrderDefinition] = []
  var constants: [OrderDeclaration] = []
  var variables: [OrderDeclaration] = []
  var assumptions: [OrderAssumption] = []
  var theorems: [OrderTheorem] = []
  var instances: [OrderInstance] = []
  var modules: [SimpleOrderModule] = []
  var units: [OrderUnit] = []
  var recursiveNames: Set<String> = []

  init(name: String) { self.name = name }

  private static func orderLocation(_ location: Location) -> OrderLocation {
    OrderLocation(line: location.beginLine, column: location.beginColumn)
  }

  static func build(_ syntax: SyntaxModule, tokens: OrderTokenList?, start: Int, end: Int)
    -> SimpleOrderModule
  {
    let module = SimpleOrderModule(name: syntax.name)
    module.extends = syntax.extends
    func orderLocation(_ location: SyntaxSourceLocation) -> OrderLocation {
      OrderLocation(line: location.line, column: location.column)
    }
    func orderLocation(_ location: Location) -> OrderLocation {
      OrderLocation(line: location.beginLine, column: location.beginColumn)
    }
    func visit(_ units: [SyntaxModuleUnit]) {
      for unit in units {
        switch unit.kind {
        case .constants:
          let names = unit.declarations.map(\.name)
          module.constants.append(contentsOf: names.map { OrderDeclaration(name: $0) })
          module.units.append(
            OrderUnit(
              kind: "Constants", names: names,
              location: unit.declarations.first.map { orderLocation($0.location) }
                ?? OrderLocation(line: 0, column: 0)))
        case .variables:
          let names = unit.declarations.map(\.name)
          module.variables.append(contentsOf: names.map { OrderDeclaration(name: $0) })
          module.units.append(
            OrderUnit(
              kind: "Variables", names: names,
              location: unit.declarations.first.map { orderLocation($0.location) }
                ?? OrderLocation(line: 0, column: 0)))
        case .recursive:
          let names = unit.declarations.map { Operators.canonical($0.name) }
          module.recursiveNames.formUnion(names)
          module.units.append(
            OrderUnit(
              kind: "Recursive", names: names,
              location: unit.declarations.first.map { orderLocation($0.location) }
                ?? OrderLocation(line: 0, column: 0)))
          for declaration in unit.declarations {
            module.definitions.append(
              OrderDefinition(
                name: Operators.canonical(declaration.name), isLocal: false,
                location: orderLocation(declaration.location)))
          }
        case .definition:
          if let definition = unit.definition {
            let location = orderLocation(definition.location)
            let name = Operators.canonical(definition.name)
            module.definitions.append(
              OrderDefinition(
                name: name, isLocal: definition.isLocal, location: location))
            module.units.append(
              OrderUnit(kind: "Definition", names: [name], location: location))
          }
        case .instance:
          if let instance = unit.instance {
            let location = orderLocation(instance.location)
            let name = instance.name.map { Operators.canonical($0) }
            if let name {
              module.definitions.append(
                OrderDefinition(name: name, isLocal: instance.isLocal, location: location))
              module.units.append(
                OrderUnit(kind: "Definition", names: [name], location: location))
            } else {
              module.units.append(OrderUnit(kind: "Instance", names: [], location: location))
            }
            module.instances.append(
              OrderInstance(
                name: name, module: instance.module, isLocal: instance.isLocal,
                location: location))
          }
        case .assumption:
          if let assumption = unit.assumption {
            let point = orderLocation(assumption.location)
            module.assumptions.append(
              OrderAssumption(name: assumption.name, location: point))
            module.units.append(OrderUnit(kind: "Assumption", names: [], location: point))
          }
        case .theorem:
          if let theorem = unit.theorem {
            let point = orderLocation(theorem.location)
            module.theorems.append(OrderTheorem(name: theorem.name, location: point))
            module.units.append(OrderUnit(kind: "Theorem", names: [], location: point))
          }
        case .module:
          if let nested = unit.module {
            let built = SimpleOrderModule.build(nested, tokens: tokens, start: start, end: end)
            module.modules.append(built)
            module.units.append(
              OrderUnit(
                kind: "Module", names: [built.name], location: orderLocation(nested.location)))
          }
        case .use:
          break
        }
      }
    }
    visit(syntax.units)
    return module
  }
}

enum OrderSymbolKind: String {
  case builtin, constant, variable, definition, theorem, module
}

final class OrderSymbolEntry {
  let key: String
  let name: String
  let hash: Int32
  let kind: OrderSymbolKind
  let isLocal: Bool

  init(key: String, name: String, hash: Int32, kind: OrderSymbolKind, isLocal: Bool) {
    self.key = key
    self.name = name
    self.hash = hash
    self.kind = kind
    self.isLocal = isLocal
  }
}

let orderSemanticPrelude = ["LAMBDA", "$$InAssume", "nullODN", "nullOpArg", "nullLabelNode"]
let orderTheoremKeywords: Set<String> = ["THEOREM", "LEMMA", "COROLLARY", "PROPOSITION"]

private let orderCanonicalOperators: [String: String] = {
  var map: [String: String] = [:]
  for synonyms in OrderData.sanyOperatorSynonyms {
    for name in synonyms { map[name] = synonyms[0] }
  }
  return map
}()

func orderGetCanonicalName(_ name: String) -> String {
  if let first = name.unicodeScalars.first {
    let value = first.value
    if (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || value == 95 {
      return name
    }
  }
  return orderCanonicalOperators[name] ?? name
}

func orderCreateEntry(_ name: String, _ kind: OrderSymbolKind, _ isLocal: Bool)
  -> OrderSymbolEntry
{
  OrderSymbolEntry(
    key: kind == .module ? "module \(name)" : name, name: name,
    hash: getJavaHashCode(name) & 0x7fffffff, kind: kind, isLocal: isLocal)
}

private let orderBuiltinEntries: [OrderSymbolEntry] = OrderData.sanyBuiltins.reversed().map {
  orderCreateEntry($0, .builtin, false)
}
private let orderBuiltinNames = Set(OrderData.sanyBuiltins)

final class OrderSymbolTable {
  var capacity: Int
  var heads: [Int32]
  var next: [Int32]
  var hashes: [Int32]
  var threshold: Int
  var inserted: [OrderSymbolEntry]
  var ownStart = 0
  var hasLocal = false
  var isNested = false

  init(
    capacity: Int = 11, heads: [Int32]? = nil, next: [Int32]? = nil, hashes: [Int32]? = nil,
    inserted: [OrderSymbolEntry]? = nil, threshold: Int? = nil
  ) {
    self.capacity = capacity
    self.heads = heads ?? Array(repeating: -1, count: capacity)
    self.next = next ?? Array(repeating: 0, count: 16)
    self.hashes = hashes ?? Array(repeating: 0, count: 16)
    self.threshold = threshold ?? 8
    self.inserted = inserted ?? []
  }

  private func rehash() {
    let newCapacity = capacity * 2 + 1
    var newHeads = Array(repeating: Int32(-1), count: newCapacity)
    var bucket = capacity - 1
    while bucket >= 0 {
      var current = heads[bucket]
      while current != -1 {
        let after = next[Int(current)]
        let target = Int(hashes[Int(current)] % Int32(newCapacity))
        next[Int(current)] = newHeads[target]
        newHeads[target] = current
        current = after
      }
      bucket -= 1
    }
    capacity = newCapacity
    heads = newHeads
    threshold = capacity * 3 / 4
  }

  func put(_ entry: OrderSymbolEntry) {
    var bucket = Int(entry.hash % Int32(capacity))
    var current = heads[bucket]
    while current != -1 {
      if hashes[Int(current)] == entry.hash && inserted[Int(current)].key == entry.key { return }
      current = next[Int(current)]
    }
    let index = inserted.count
    if index >= threshold {
      rehash()
      bucket = Int(entry.hash % Int32(capacity))
    }
    if index >= next.count {
      let nextLength = next.count * 2
      next += Array(repeating: 0, count: nextLength - next.count)
      hashes += Array(repeating: 0, count: nextLength - hashes.count)
    }
    next[index] = heads[bucket]
    hashes[index] = entry.hash
    heads[bucket] = Int32(index)
    inserted.append(entry)
    if entry.isLocal { hasLocal = true }
  }

  func clone() -> OrderSymbolTable {
    let copy = OrderSymbolTable(
      capacity: capacity, heads: heads, next: next, hashes: hashes, inserted: inserted,
      threshold: threshold)
    copy.hasLocal = hasLocal
    copy.isNested = isNested
    copy.ownStart = ownStart
    return copy
  }

  func enumerate() -> [OrderSymbolEntry] {
    var entries: [OrderSymbolEntry] = []
    entries.reserveCapacity(inserted.count)
    var bucket = capacity - 1
    while bucket >= 0 {
      var current = heads[bucket]
      while current != -1 {
        entries.append(inserted[Int(current)])
        current = next[Int(current)]
      }
      bucket -= 1
    }
    return entries
  }
}

func getHashtableOrder(_ names: [String]) -> [String] {
  let table = OrderSymbolTable()
  for name in names { table.put(orderCreateEntry(name, .definition, false)) }
  return table.enumerate().map(\.name)
}

private func orderGetInstancedEntries(_ table: OrderSymbolTable) -> [OrderSymbolEntry] {
  let entries = table.enumerate()
  return entries.filter { $0.kind == .definition } + entries.filter { $0.kind == .theorem }
}

private func orderGetDeclaredName(_ tokens: OrderTokenList, _ start: Int) -> (name: String, end: Int) {
  let first = tokens.getText(start) ?? ""
  let second = tokens.getText(start + 1)
  if first == "_" && tokens.getKind(start + 1) == .operatorToken {
    return tokens.getText(start + 2) == "_"
      ? (orderGetCanonicalName(second ?? ""), start + 3)
      : (second ?? "", start + 2)
  }
  if tokens.getKind(start) == .operatorToken {
    return (first == "-" ? "-." : orderGetCanonicalName(first), start + 2)
  }
  if second != "(" { return (first, start + 1) }
  var close = start + 2
  while close < tokens.length && tokens.getText(close) != ")" { close += 1 }
  return (first, close + 1)
}

private let orderDeclarationKinds: [String: OrderSymbolKind] = [
  "CONSTANT": .constant, "CONSTANTS": .constant, "VARIABLE": .variable, "VARIABLES": .variable,
]

private func orderGetDeclarations(_ tokens: OrderTokenList, _ start: Int) -> [String] {
  var names: [String] = []
  var index = start
  while true {
    let declared = orderGetDeclaredName(tokens, index)
    names.append(declared.name)
    if tokens.getText(declared.end) != "," { return names }
    index = declared.end + 1
  }
}

private func orderGetLocation(_ tokens: OrderTokenList, _ index: Int) -> OrderLocation {
  OrderLocation(line: tokens.getLine(index), column: tokens.getColumn(index))
}

private final class OrderExtendsSet {
  var names: Set<String> = []
}

private final class OrderModuleReferences {
  let key: String
  let unit: String?
  var extends: [String]
  var instances: [String]
  var inner: [OrderModuleReferences]
  let allExtends: OrderExtendsSet

  init(
    key: String, unit: String?, extends: [String] = [], allExtends: OrderExtendsSet = OrderExtendsSet()
  ) {
    self.key = key
    self.unit = unit
    self.extends = extends
    self.instances = []
    self.inner = []
    self.allExtends = allExtends
  }
}

private func orderGetModuleReferences(
  _ tokens: OrderTokenList, _ unit: String?,
  _ innerModules: inout [String: OrderModuleReferences]
) -> OrderModuleReferences {
  let allExtends = OrderExtendsSet()
  func read(_ start: Int, _ key: String) -> (references: OrderModuleReferences, end: Int) {
    let references = OrderModuleReferences(
      key: key, unit: unit, extends: [], allExtends: allExtends)
    var index = start + 1
    while index < tokens.length {
      let kind = tokens.getKind(index)
      let text = tokens.getText(index) ?? ""
      if kind == .moduleEnd { return (references, index) }
      if kind == .separator && tokens.getText(index + 1) == "MODULE" {
        let name = tokens.getText(index + 2) ?? ""
        let inner = read(index, "\(key)/\(name)")
        innerModules[name] = inner.references
        references.inner.append(inner.references)
        index = inner.end
        continue
      }
      if tokens.getText(index - 1) == "." {
        index += 1
        continue
      }
      if text == "EXTENDS" && tokens.getText(index - 3) == "MODULE" {
        let names = orderGetDeclarations(tokens, index + 1)
        references.extends.append(contentsOf: names)
        for name in names { allExtends.names.insert(name) }
      } else if text == "INSTANCE" && tokens.getKind(index + 1) == .identifier {
        references.instances.append(tokens.getText(index + 1) ?? "")
      }
      index += 1
    }
    return (references, tokens.length)
  }
  return read(0, unit ?? "").references
}

private func orderIsBefore(_ left: OrderLocation, _ right: OrderLocation) -> Bool {
  left.line != right.line ? left.line < right.line : left.column < right.column
}

private struct OrderStaticUnit {
  let location: OrderLocation
  let entry: OrderSymbolEntry?
  let apply: ((OrderSymbolTable) -> Void)?
}

private func orderSortUnits(_ units: [OrderStaticUnit]) -> [OrderStaticUnit] {
  var isSorted = true
  if units.count > 1 {
    for index in 1..<units.count
    where orderIsBefore(units[index].location, units[index - 1].location) {
      isSorted = false
      break
    }
  }
  if isSorted { return units }
  return units.sorted {
    orderIsBefore($0.location, $1.location) ? true
      : orderIsBefore($1.location, $0.location) ? false : false
  }
}

private final class OrderContexts {
  let moduleSet: OrderModuleSet
  private var contexts: [String: OrderSymbolTable] = [:]
  private var staticCache: [ObjectIdentifier: [OrderStaticUnit]] = [:]

  init(_ moduleSet: OrderModuleSet) { self.moduleSet = moduleSet }

  private func createStaticUnits(_ unit: ParsedOrderModule, _ module: SimpleOrderModule)
    -> [OrderStaticUnit]
  {
    let tokens = unit.tokens
    var units: [OrderStaticUnit] = []
    var statementLocations: [OrderLocation] = []

    func declare(_ index: Int, _ kind: OrderSymbolKind) {
      let names = orderGetDeclarations(tokens, index + 1)
      units.append(
        OrderStaticUnit(
          location: orderGetLocation(tokens, index), entry: nil,
          apply: { table in
            for name in names { table.put(orderCreateEntry(name, kind, false)) }
          }))
    }

    let recursiveNames = module.recursiveNames
    var declarationKeywords: [Int] = []
    var keywordDepth = 0
    var keywordIndex = unit.start
    while keywordIndex < unit.end {
      let kind = tokens.getKind(keywordIndex)
      let text = tokens.getText(keywordIndex) ?? ""
      if kind == .separator && tokens.getText(keywordIndex + 1) == "MODULE" {
        keywordDepth += 1
      } else if kind == .moduleEnd {
        keywordDepth -= 1
      } else if keywordDepth == 1 && kind == .keyword
        && (text == "CONSTANT" || text == "CONSTANTS" || text == "VARIABLE" || text == "VARIABLES")
      {
        declarationKeywords.append(
          tokens.getLine(keywordIndex) * 0x100000 + tokens.getColumn(keywordIndex))
      }
      keywordIndex += 1
    }
    if unit.tokens.length == 0 {
      for moduleUnit in module.units {
        guard moduleUnit.kind == "Constants" || moduleUnit.kind == "Variables"
          || moduleUnit.kind == "Recursive"
        else { continue }
        let names = moduleUnit.names
        let kind: OrderSymbolKind =
          moduleUnit.kind == "Constants" ? .constant : moduleUnit.kind == "Variables" ? .variable : .definition
        if kind == .definition && !names.allSatisfy({ recursiveNames.contains($0) }) { continue }
        units.append(
          OrderStaticUnit(
            location: moduleUnit.location, entry: nil,
            apply: { table in
              for name in names { table.put(orderCreateEntry(name, kind, false)) }
            }))
      }
    }
    var depth = 0
    var index = unit.start
    while index < unit.end {
      let tokenKind = tokens.getKind(index)
      let text = tokens.getText(index) ?? ""
      if tokenKind == .separator && tokens.getText(index + 1) == "MODULE" {
        depth += 1
        if depth == 2 {
          let name = tokens.getText(index + 2) ?? ""
          units.append(
            OrderStaticUnit(
              location: orderGetLocation(tokens, index), entry: nil,
              apply: { table in table.put(orderCreateEntry(name, .module, false)) }))
        }
        index += 1
        continue
      }
      if tokenKind == .moduleEnd { depth -= 1 }
      if depth != 1 || tokenKind != .keyword {
        index += 1
        continue
      }
      if let kind = orderDeclarationKinds[text],
        declarationKeywords.contains(tokens.getLine(index) * 0x100000 + tokens.getColumn(index))
      {
        declare(index, kind)
      }
      if text == "RECURSIVE" {
        let names = orderGetDeclarations(tokens, index + 1)
        if names.allSatisfy({ recursiveNames.contains($0) }) { declare(index, .definition) }
      }
      let isNamedTheorem =
        orderTheoremKeywords.contains(text) && tokens.getKind(index + 1) == .identifier
        && tokens.getText(index + 2) == "=="
      if isNamedTheorem {
        let name = tokens.getText(index + 1) ?? ""
        statementLocations.append(orderGetLocation(tokens, index))
        units.append(
          OrderStaticUnit(
            location: orderGetLocation(tokens, index), entry: nil,
            apply: { table in table.put(orderCreateEntry(name, .theorem, false)) }))
      }
      index += 1
    }
    for assumption in module.assumptions {
      statementLocations.append(assumption.location)
      guard let name = assumption.name else { continue }
      units.append(
        OrderStaticUnit(
          location: assumption.location, entry: nil,
          apply: { table in table.put(orderCreateEntry(name, .theorem, false)) }))
    }
    let hasStatements = !statementLocations.isEmpty
    func isStatement(_ location: OrderLocation) -> Bool {
      hasStatements
        && statementLocations.contains {
          $0.line == location.line && $0.column == location.column
        }
    }
    for definition in module.definitions {
      if isStatement(definition.location) { continue }
      units.append(
        OrderStaticUnit(
          location: definition.location,
          entry: orderCreateEntry(
            orderGetCanonicalName(definition.name), .definition, definition.isLocal),
          apply: nil))
    }
    return orderSortUnits(units)
  }

  private func getStaticUnits(_ unit: ParsedOrderModule, _ module: SimpleOrderModule)
    -> [OrderStaticUnit]
  {
    if unit.tokens.length == 0 { return createStaticUnits(unit, module) }
    let key = ObjectIdentifier(unit)
    if let cached = staticCache[key] { return cached }
    let units = createStaticUnits(unit, module)
    staticCache[key] = units
    return units
  }

  private func getUnits(_ unit: ParsedOrderModule) -> [OrderStaticUnit] {
    let module = unit.getModule()
    let units = getStaticUnits(unit, module)
    if module.instances.isEmpty { return units }
    return orderSortUnits(
      units
        + module.instances.map { instance in
          OrderStaticUnit(
            location: instance.location, entry: nil,
            apply: { table in self.putInstance(table, instance) })
        })
  }

  private func putInstance(_ table: OrderSymbolTable, _ instance: OrderInstance) {
    let prefix = instance.name.map { "\($0)!" } ?? ""
    for entry in orderGetInstancedEntries(getContext(instance.module)) where !entry.isLocal {
      table.put(orderCreateEntry("\(prefix)\(entry.name)", entry.kind, instance.isLocal))
    }
    if let name = instance.name {
      table.put(orderCreateEntry(name, .definition, instance.isLocal))
    }
  }

  func getContext(_ name: String?) -> OrderSymbolTable {
    let cacheKey = name ?? ""
    if let cached = contexts[cacheKey] { return cached }
    let unit = moduleSet.getParsed(name)
    let module = unit.getModule()
    let extended = module.extends
    var table: OrderSymbolTable
    var startExtend = 0
    if !unit.isNested && !extended.isEmpty {
      let firstContext = getContext(extended[0])
      if !firstContext.isNested && !firstContext.hasLocal {
        table = firstContext.clone()
        startExtend = 1
      } else {
        table = OrderSymbolTable()
        for entry in orderBuiltinEntries { table.put(entry) }
      }
    } else {
      table = OrderSymbolTable()
      if !unit.isNested {
        for entry in orderBuiltinEntries { table.put(entry) }
      }
    }
    table.isNested = unit.isNested
    contexts[cacheKey] = table
    for extIndex in startExtend..<extended.count {
      let entries = getContext(extended[extIndex]).inserted
      for entry in entries where !entry.isLocal { table.put(entry) }
    }
    table.ownStart = table.inserted.count
    if unit.tokens.length == 0 && module.instances.isEmpty && module.assumptions.isEmpty
      && module.modules.isEmpty && module.constants.isEmpty && module.variables.isEmpty
      && module.units.count == module.definitions.count
    {
      let defs = module.definitions
      var isSorted = true
      if defs.count > 1 {
        for index in 1..<defs.count
        where orderIsBefore(defs[index].location, defs[index - 1].location) {
          isSorted = false
          break
        }
      }
      if isSorted {
        for definition in defs {
          table.put(
            orderCreateEntry(
              orderGetCanonicalName(definition.name), .definition, definition.isLocal))
        }
        return table
      }
    }
    let items = getUnits(unit)
    for item in items {
      if let entry = item.entry { table.put(entry) } else { item.apply?(table) }
    }
    return table
  }

  func getOwnEntries(_ name: String?) -> [OrderSymbolEntry] {
    let table = getContext(name)
    return Array(table.inserted[table.ownStart...])
  }

  func getLetOrder(_ definitions: [OrderDefinition], _ instances: [OrderInstance]) -> [String] {
    let table = OrderSymbolTable()
    var units: [OrderStaticUnit] = definitions.map { definition in
      OrderStaticUnit(
        location: definition.location,
        entry: orderCreateEntry(
          orderGetCanonicalName(definition.name), .definition, false), apply: nil)
    }
    units += instances.map { instance in
      OrderStaticUnit(
        location: instance.location, entry: nil,
        apply: { letTable in self.putInstance(letTable, instance) })
    }
    for unit in orderSortUnits(units) {
      if let entry = unit.entry { table.put(entry) } else { unit.apply?(table) }
    }
    return table.enumerate().map(\.name)
  }
}

final class TlcOrder {
  private let moduleSet: OrderModuleSet
  private var contexts: OrderContexts?

  init(_ moduleSet: OrderModuleSet) { self.moduleSet = moduleSet }

  private func getContexts() -> OrderContexts {
    if let contexts { return contexts }
    let created = OrderContexts(moduleSet)
    contexts = created
    return created
  }

  private func internConfigValue(_ value: Value, _ intern: (String) -> Void) {
    switch value {
    case .model(let model):
      intern(model.name.text)
    case .string(let string):
      intern(string.text)
    case .set(let set):
      try? set.normalize()
      for element in set.elements { internConfigValue(element, intern) }
    default:
      break
    }
  }

  func collectStringOrder(
    config: Config, runtimeModules: [String] = [], rootExtendees: [String] = [],
    intern: (String) -> Void
  ) {
    for constant in config.constants {
      for argument in constant.arguments { internConfigValue(argument, intern) }
      internConfigValue(constant.value, intern)
    }
    for text in OrderData.tlcStartupStrings { intern(text) }
    let root = moduleSet.getParsed(nil)
    _ = root.getModule()
    let rootTokens = root.unitTokens()
    let rootTokenTexts = orderGetTokenTexts(rootTokens)
    for (index, text) in rootTokenTexts.enumerated() {
      if index == 3 {
        for name in OrderData.sanyNodeNames { intern(name) }
      }
      intern(text)
    }
    var innerModules: [String: OrderModuleReferences] = [:]
    var unitReferences: [String: OrderModuleReferences] = [:]
    func getUnitReferences(_ name: String?) -> OrderModuleReferences {
      let key = name ?? ""
      if let cached = unitReferences[key] { return cached }
      let unit = moduleSet.getParsed(name)
      let references: OrderModuleReferences
      if name == nil {
        references = orderGetModuleReferences(unit.unitTokens(), name, &innerModules)
      } else {
        references = orderGetModuleReferences(unit.unitTokens(), name, &innerModules)
      }
      unitReferences[key] = references
      return references
    }
    func getReferenced(_ name: String) -> OrderModuleReferences {
      innerModules[name] ?? getUnitReferences(name)
    }
    var relations = Set<String>()
    func isResolved(_ module: OrderModuleReferences, _ name: String) -> Bool {
      innerModules[name] != nil || relations.contains("\(module.key)>\(name)")
    }
    typealias Search = (OrderModuleReferences, Set<String>) -> (OrderModuleReferences, String)?
    func searchReferences(
      _ module: OrderModuleReferences, _ visited: Set<String>, _ search: @escaping Search
    ) -> (OrderModuleReferences, String)? {
      let nested =
        module.extends.map(getReferenced)
        + module.instances.filter { isResolved(module, $0) }.map(getReferenced)
        + module.inner
      for item in nested {
        if let found = search(item, visited) { return found }
      }
      return nil
    }
    func createSearch(_ getNames: @escaping (OrderModuleReferences) -> [String]) -> Search {
      return { module, visited in
        if visited.contains(module.key) { return nil }
        var visited = visited
        visited.insert(module.key)
        if let name = getNames(module).first(where: { !isResolved(module, $0) }) {
          return (module, name)
        }
        return searchReferences(module, visited, createSearch(getNames))
      }
    }
    let findExtension = createSearch { $0.extends }
    let findInstantiation = createSearch { $0.instances }
    var parsedUnits: Set<String> = [""]
    var dependencies: [String: [String]] = [:]
    let rootReferences = getUnitReferences(nil)
    rootReferences.extends.append(contentsOf: rootExtendees)
    for name in rootExtendees { rootReferences.allExtends.names.insert(name) }
    while true {
      let found = findExtension(rootReferences, []) ?? findInstantiation(rootReferences, [])
      guard let (moduleRef, name) = found else { break }
      relations.insert("\(moduleRef.key)>\(name)")
      let unitKey = moduleRef.unit ?? ""
      dependencies[unitKey, default: []].append(name)
      if parsedUnits.contains(name) { continue }
      parsedUnits.insert(name)
      let unit = moduleSet.getParsed(name)
      if !unit.isStandard && unit.tokens.length == 0 && !unit.isTreeOnly {
        continue
      }
      if !(unit.isStandard && unit.texts != nil) {
        _ = unit.getModule()
      }
      let parsedTexts = unit.texts?.parsed ?? orderGetTokenTexts(unit.unitTokens())
      for text in parsedTexts { intern(text) }
    }
    for text in orderSemanticPrelude { intern(text) }
    var analyzed = Set<String>()
    func analyze(_ name: String?) {
      let key = name ?? ""
      if analyzed.contains(key) { return }
      analyzed.insert(key)
      let unitDependencies = dependencies[key] ?? []
      let extendees = getUnitReferences(name).allExtends.names
      for dependency in unitDependencies.filter({ extendees.contains($0) })
        + unitDependencies.filter({ !extendees.contains($0) })
      {
        analyze(dependency)
      }
      let unit = moduleSet.getParsed(name)
      let unitStrings = unit.texts?.strings ?? orderGetStrings(unit.unitTokens())
      for string in unitStrings { intern(string) }
    }
    analyze(nil)
    for name in runtimeModules {
      let tokens = moduleSet.getParsed(name).unitTokens()
      for text in orderGetTokenTexts(tokens) { intern(text) }
      for string in orderGetStrings(tokens) { intern(string) }
    }
  }

  func getStringOrder(
    config: Config, runtimeModules: [String] = [], rootExtendees: [String] = []
  ) -> [String] {
    var order: [String] = []
    var seen = Set<String>()
    collectStringOrder(config: config, runtimeModules: runtimeModules, rootExtendees: rootExtendees) {
      if seen.insert($0).inserted { order.append($0) }
    }
    return order
  }

  func getDeclarationOrder(_ kind: String, module: String? = nil) -> [String] {
    let table = getContexts().getContext(module)
    let want: OrderSymbolKind = kind == "constant" ? .constant : .variable
    return table.enumerate().filter { $0.kind == want }.map(\.name).reversed()
  }

  func getDefinitionOrder(_ module: String?) -> [String] {
    getContexts().getContext(module).inserted.filter { $0.kind == .definition }.map(\.name)
  }

  func getInstanceDeclarations(_ module: String?) -> [String] {
    getContexts().getContext(module).enumerate()
      .filter { $0.kind == .constant || $0.kind == .variable }.map(\.name)
  }

  func getInstanceDefinitions(_ module: String?) -> [String] {
    orderGetInstancedEntries(getContexts().getContext(module)).map(\.name)
  }

  func getLetOrder(_ definitions: [OrderDefinition], _ instances: [OrderInstance]) -> [String] {
    getContexts().getLetOrder(definitions, instances)
  }

  func hasInstancedDefinition(_ module: String?) -> Bool {
    orderGetInstancedEntries(getContexts().getContext(module)).contains {
      $0.kind == .definition && !$0.isLocal
    }
  }

  func getInnerModuleOrder(_ module: String?) -> [String] {
    getContexts().getContext(module).enumerate().filter { $0.kind == .module }.map(\.name)
  }

  func getModule(_ name: String?, source: String) -> SimpleOrderModule {
    moduleSet.parseModuleText(source, name: name ?? "")
  }

  func parseFile(_ source: String, name: String) -> SimpleOrderModule {
    moduleSet.parseModuleText(source, name: name)
  }

  func getLoadedSource(_ name: String) -> String? {
    moduleSet.getLoadedSource(name)
  }

  func createDefinitionOrder() -> (String?) -> [String] {
    let moduleContexts = getContexts()
    _ = moduleContexts.getContext(nil)
    return { name in
      moduleContexts.getOwnEntries(name).filter { $0.kind == .definition }.map(\.name)
    }
  }
}

func createTlcOrder(source: String, loadModule: ((String) -> String?)? = nil) -> TlcOrder {
  TlcOrder(OrderModuleSet(source: source, loadModule: loadModule))
}
