enum ObligationFixity { case nonfix, prefix, postfix, infixLeft, infixNon, infixRight }

struct ObligationOperator {
  let name: String
  let low: Int
  let high: Int
  let fixity: ObligationFixity
}

private let obligationOperatorRows: [(String, Int, Int, ObligationFixity, [String])] = [
  ("=>", 1, 1, .infixNon, []),
  ("<=>", 2, 2, .infixNon, ["\\equiv"]),
  ("/\\", 3, 3, .infixLeft, ["\\land"]),
  ("\\/", 3, 3, .infixLeft, ["\\lor"]),
  ("~", 4, 4, .prefix, ["\\neg", "\\lnot"]),
  ("=", 5, 5, .infixNon, []),
  ("#", 5, 5, .infixNon, ["/="]),
  ("SUBSET", 8, 8, .prefix, []),
  ("UNION", 8, 8, .prefix, []),
  ("DOMAIN", 9, 9, .prefix, []),
  ("\\subseteq", 5, 5, .infixNon, []),
  ("\\in", 5, 5, .infixNon, []),
  ("\\notin", 5, 5, .infixNon, []),
  ("\\", 8, 8, .infixNon, []),
  ("\\cap", 8, 8, .infixLeft, ["\\intersect"]),
  ("\\cup", 8, 8, .infixLeft, ["\\union"]),
  ("\\X", 10, 13, .prefix, ["\\times"]),
  ("'", 15, 15, .postfix, []),
  ("~>", 2, 2, .infixNon, ["\\leadsto"]),
  ("ENABLED", 4, 15, .prefix, []),
  ("UNCHANGED", 4, 15, .prefix, []),
  ("\\cdot", 5, 14, .infixLeft, []),
  ("-+->", 2, 2, .infixNon, []),
  ("[]", 4, 15, .prefix, []),
  ("<>", 4, 15, .prefix, []),
  ("^", 14, 14, .infixNon, []),
  ("/", 13, 13, .infixNon, []),
  ("*", 13, 13, .infixLeft, []),
  ("-.", 12, 12, .prefix, ["-"]),
  ("-", 11, 11, .infixLeft, []),
  ("+", 10, 10, .infixLeft, []),
  ("^+", 15, 15, .postfix, []),
  ("^*", 15, 15, .postfix, []),
  ("^#", 15, 15, .postfix, []),
  ("<", 5, 5, .infixNon, []),
  ("=<", 5, 5, .infixNon, ["<=", "\\leq"]),
  (">", 5, 5, .infixNon, []),
  (">=", 5, 5, .infixNon, ["\\geq"]),
  ("...", 9, 9, .infixNon, []),
  ("..", 9, 9, .infixNon, []),
  ("|", 10, 11, .infixLeft, []),
  ("||", 10, 11, .infixLeft, []),
  ("&&", 13, 13, .infixLeft, []),
  ("&", 13, 13, .infixLeft, []),
  ("$$", 9, 13, .infixLeft, []),
  ("$", 9, 13, .infixLeft, []),
  ("??", 9, 13, .infixLeft, []),
  ("%%", 10, 11, .infixLeft, []),
  ("%", 10, 11, .infixLeft, ["\\mod"]),
  ("##", 9, 13, .infixLeft, []),
  ("++", 10, 10, .infixLeft, []),
  ("--", 11, 11, .infixLeft, []),
  ("**", 13, 13, .infixLeft, []),
  ("//", 13, 13, .infixNon, []),
  ("^^", 14, 14, .infixNon, []),
  ("@@", 6, 6, .infixLeft, []),
  ("!!", 9, 13, .infixNon, []),
  ("|-", 5, 5, .infixNon, []),
  ("|=", 5, 5, .infixNon, []),
  ("-|", 5, 5, .infixNon, []),
  ("=|", 5, 5, .infixNon, []),
  ("<:", 7, 7, .infixNon, []),
  (":>", 7, 7, .infixNon, []),
  (":=", 5, 5, .infixNon, []),
  ("::=", 5, 5, .infixNon, []),
  ("(+)", 10, 10, .infixLeft, ["\\oplus"]),
  ("(-)", 11, 11, .infixLeft, ["\\ominus"]),
  ("(.)", 13, 13, .infixLeft, ["\\odot"]),
  ("(/)", 13, 13, .infixNon, ["\\oslash"]),
  ("(\\X)", 13, 13, .infixLeft, ["\\otimes"]),
  ("\\uplus", 9, 13, .infixLeft, []),
  ("\\sqcap", 9, 13, .infixLeft, []),
  ("\\sqcup", 9, 13, .infixLeft, []),
  ("\\div", 13, 13, .infixNon, []),
  ("\\wr", 9, 14, .infixNon, []),
  ("\\star", 13, 13, .infixLeft, []),
  ("\\o", 13, 13, .infixLeft, ["\\circ"]),
  ("\\bigcirc", 13, 13, .infixLeft, []),
  ("\\bullet", 13, 13, .infixLeft, []),
  ("\\prec", 5, 5, .infixNon, []),
  ("\\succ", 5, 5, .infixNon, []),
  ("\\preceq", 5, 5, .infixNon, []),
  ("\\succeq", 5, 5, .infixNon, []),
  ("\\sim", 5, 5, .infixNon, []),
  ("\\simeq", 5, 5, .infixNon, []),
  ("\\ll", 5, 5, .infixNon, []),
  ("\\gg", 5, 5, .infixNon, []),
  ("\\asymp", 5, 5, .infixNon, []),
  ("\\subset", 5, 5, .infixNon, []),
  ("\\supset", 5, 5, .infixNon, []),
  ("\\supseteq", 5, 5, .infixNon, []),
  ("\\approx", 5, 5, .infixNon, []),
  ("\\cong", 5, 5, .infixNon, []),
  ("\\sqsubset", 5, 5, .infixNon, []),
  ("\\sqsubseteq", 5, 5, .infixNon, []),
  ("\\sqsupset", 5, 5, .infixNon, []),
  ("\\sqsupseteq", 5, 5, .infixNon, []),
  ("\\doteq", 5, 5, .infixNon, []),
  ("\\propto", 5, 5, .infixNon, []),
]

private let obligationOperatorTable: [String: ObligationOperator] = {
  var table: [String: ObligationOperator] = [:]
  for (name, low, high, fixity, aliases) in obligationOperatorRows {
    let entry = ObligationOperator(name: name, low: low, high: high, fixity: fixity)
    for spelling in [name] + aliases { table[spelling] = entry }
  }
  return table
}()

func lookupOperator(_ name: String) -> ObligationOperator {
  obligationOperatorTable[name] ?? ObligationOperator(name: name, low: -1, high: -1, fixity: .nonfix)
}

private let obligationStandardNames: [ObligationBuiltin: String] = [
  .implies: "=>", .equiv: "<=>", .conj: "/\\", .disj: "\\/", .neg: "~", .eq: "=",
  .neq: "#", .subset: "SUBSET", .union: "UNION", .domain: "DOMAIN", .subseteq: "\\subseteq",
  .mem: "\\in", .notmem: "\\notin", .setminus: "\\", .cap: "\\cap", .cup: "\\cup",
  .prime: "'", .strongPrime: "'", .leadsto: "~>", .enabled: "ENABLED",
  .unchanged: "UNCHANGED", .cdot: "\\cdot", .actplus: "-+->", .boxTrue: "[]",
  .boxFalse: "[]", .diamond: "<>", .plus: "+", .minus: "-", .times: "*", .ratio: "/",
  .quotient: "\\div", .remainder: "%", .exp: "^", .lteq: "=<", .lt: "<",
  .gteq: ">=", .gt: ">", .range: "..", .cat: "\\o", .oneArg: ":>", .extend: "@@",
]

func getStandardForm(_ builtin: ObligationBuiltin) -> ObligationOperator {
  if builtin == .divides {
    return ObligationOperator(name: "?|", low: 10, high: 11, fixity: .infixNon)
  }
  if builtin == .uminus {
    var value = lookupOperator("-.")
    value = ObligationOperator(name: "-", low: value.low, high: value.high, fixity: value.fixity)
    return value
  }
  let name = obligationStandardNames[builtin]
  return name.map(lookupOperator) ?? ObligationOperator(name: builtin.rawValue, low: -1, high: -1, fixity: .nonfix)
}
