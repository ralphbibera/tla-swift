import Foundation

typealias SanyPredicate = (SanyParserState) -> Bool
typealias SanyAction = (SanyParserState) -> String?

final class SanySyntaxNode {
  let kind: String
  let heirs: [SanySyntaxNode]
  let first: SanyToken
  let last: SanyToken

  init(kind: String, heirs: [SanySyntaxNode], first: SanyToken, last: SanyToken) {
    self.kind = kind
    self.heirs = heirs
    self.first = first
    self.last = last
  }
}

final class SanyFrame {
  var heirs: [SanySyntaxNode] = []
  var node: SanySyntaxNode?
}

enum SanyFix {
  case prefix, postfix, infix, nfix
}

final class SanyOperator {
  let name: String
  let low: Int
  let high: Int
  let isLeftAssociative: Bool
  let fix: SanyFix

  init(name: String, low: Int, high: Int, isLeftAssociative: Bool, fix: SanyFix) {
    self.name = name
    self.low = low
    self.high = high
    self.isLeftAssociative = isLeftAssociative
    self.fix = fix
  }
}

struct SanyStackElement {
  let node: SanySyntaxNode
  let op: SanyOperator?
}

final class SanyStack {
  var elements: [SanyStackElement] = []
}

struct SanyAnalysis: Equatable {
  var first: Set<Int>
  var isNullable: Bool
  var hasSemanticStart: Bool
}

struct SanyProduction {
  let message: String?
  let body: SanyUnit
  let exit: ((SanyFrame, SanyParserState) -> String?)?
}

final class SanyUnit {
  enum Kind {
    case tokens(Set<Int>)
    case call(String)
    case sequence([SanyUnit])
    case choice([SanyUnit])
    case repeatUnit(String, SanyUnit)
    case action(SanyAction)
    case lookahead(amount: Int, expansion: SanyUnit?, semantic: SanyPredicate?)
  }

  let kind: Kind
  fileprivate(set) var analysis: SanyAnalysis?

  init(_ kind: Kind) {
    self.kind = kind
  }

  func requireAnalysis() -> SanyAnalysis {
    guard let analysis else {
      preconditionFailure("Sany unit has no analysis; productions must be analyzed when built")
    }
    return analysis
  }
}

enum SanyPart: ExpressibleByStringLiteral {
  case text(String)
  case unit(SanyUnit)

  init(stringLiteral value: String) {
    self = .text(value)
  }
}

func U(_ unit: SanyUnit) -> SanyPart { .unit(unit) }

struct SanyLookaheadCall {
  let generation: Int
  let first: SanyToken
  let amount: Int
}

struct SanyStackMessage {
  let name: String
  let token: SanyToken
}

struct SanyJunction {
  let kind: Int
  let column: Int
}

final class SanyCallEntry {
  let expansion: SanyUnit
  var chain: [SanyLookaheadCall]
  init(expansion: SanyUnit, chain: [SanyLookaheadCall]) {
    self.expansion = expansion
    self.chain = chain
  }
}

final class SanyParserState {
  var readToken: () -> SanyToken
  var lexicalError: String?
  var token: SanyToken
  var generation = 0
  var failedSwitchGeneration = -1
  var scanPosition: SanyToken
  var lastPosition: SanyToken
  var remaining = 0
  var isLookingAhead = false
  var isRescanning = false
  var farthestRescan = 0
  var calls: [SanyCallEntry] = []
  var expecting = "nothing"
  var messages: [SanyStackMessage] = []
  var pushedErrors: [String] = []
  var moduleName: String?
  var junctions: [SanyJunction] = []
  var frames: [SanyFrame] = []
  var operatorStacks: [SanyStack] = []
  var lastOperator: SanyOperator?
  var proofLevels: [Int] = []
  var isTerminalProof = false
  var fairnessHook: SanySyntaxNode?
  var isFairnessParenthesized: [Bool] = []
  var report: String?

  init(
    readToken: @escaping () -> SanyToken, lexicalError: String?, token: SanyToken,
    scanPosition: SanyToken, lastPosition: SanyToken
  ) {
    self.readToken = readToken
    self.lexicalError = lexicalError
    self.token = token
    self.scanPosition = scanPosition
    self.lastPosition = lastPosition
  }
}

enum SanyScanResult {
  case matched, failed, done
}

private let unboundedAmount = 2_147_483_647
private let endOfFileKind = getKind("EOF")
private let identifierKind = getKind("IDENTIFIER")
private let defbreakKind = getKind("DEFBREAK")

private func getKindRange(_ first: String, _ last: String) -> [Int] {
  let low = getKind(first)
  let high = getKind(last)
  return Array(low...high)
}

private let operatorKinds = Set(getKindRange("op_57", "op_119"))
private let infixKinds = Set(getKindRange("op_1", "op_119"))
private let postfixKinds = Set(getKindRange("op_57", "op_70"))
private let fieldNameKinds: Set<Int> = {
  var kinds = Set<Int>()
  kinds.formUnion(getKindRange("ACTION", "EXCEPT"))
  kinds.insert(getKind("EXTENDS"))
  kinds.formUnion(getKindRange("IF", "SF"))
  kinds.insert(getKind("STATE"))
  kinds.formUnion(getKindRange("THEN", "WITH"))
  kinds.insert(getKind("US"))
  kinds.formUnion(getKindRange("op_112", "op_116"))
  return kinds
}()

enum SanyParseErrorTables {
  static let canonicalOperators: [String: SanyOperator] = [
    "[": SanyOperator(name: "[", low: 160, high: 160, isLeftAssociative: true, fix: .postfix),
    "'": SanyOperator(name: "'", low: 150, high: 150, isLeftAssociative: false, fix: .postfix),
    "^+": SanyOperator(name: "^+", low: 150, high: 150, isLeftAssociative: false, fix: .postfix),
    "^*": SanyOperator(name: "^*", low: 150, high: 150, isLeftAssociative: false, fix: .postfix),
    "^#": SanyOperator(name: "^#", low: 150, high: 150, isLeftAssociative: false, fix: .postfix),
    "-.": SanyOperator(name: "-.", low: 120, high: 120, isLeftAssociative: false, fix: .prefix),
    "SUBSET": SanyOperator(
      name: "SUBSET", low: 80, high: 80, isLeftAssociative: false, fix: .prefix),
    "UNION": SanyOperator(name: "UNION", low: 80, high: 80, isLeftAssociative: false, fix: .prefix),
    "DOMAIN": SanyOperator(
      name: "DOMAIN", low: 90, high: 90, isLeftAssociative: false, fix: .prefix),
    "[]": SanyOperator(name: "[]", low: 40, high: 150, isLeftAssociative: false, fix: .prefix),
    "<>": SanyOperator(name: "<>", low: 40, high: 150, isLeftAssociative: false, fix: .prefix),
    "ENABLED": SanyOperator(
      name: "ENABLED", low: 40, high: 150, isLeftAssociative: false, fix: .prefix),
    "UNCHANGED": SanyOperator(
      name: "UNCHANGED", low: 40, high: 150, isLeftAssociative: false, fix: .prefix),
    "\\lnot": SanyOperator(
      name: "\\lnot", low: 40, high: 40, isLeftAssociative: true, fix: .prefix),
    "\\times": SanyOperator(
      name: "\\times", low: 100, high: 130, isLeftAssociative: true, fix: .nfix),
    "^": SanyOperator(name: "^", low: 140, high: 140, isLeftAssociative: false, fix: .infix),
    "^^": SanyOperator(name: "^^", low: 140, high: 140, isLeftAssociative: false, fix: .infix),
    "/": SanyOperator(name: "/", low: 130, high: 130, isLeftAssociative: false, fix: .infix),
    "//": SanyOperator(name: "//", low: 130, high: 130, isLeftAssociative: false, fix: .infix),
    "\\oslash": SanyOperator(
      name: "\\oslash", low: 130, high: 130, isLeftAssociative: false, fix: .infix),
    "\\div": SanyOperator(
      name: "\\div", low: 130, high: 130, isLeftAssociative: false, fix: .infix),
    "*": SanyOperator(name: "*", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "&&": SanyOperator(name: "&&", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "&": SanyOperator(name: "&", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "**": SanyOperator(name: "**", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\odot": SanyOperator(
      name: "\\odot", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\otimes": SanyOperator(
      name: "\\otimes", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\star": SanyOperator(
      name: "\\star", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\o": SanyOperator(name: "\\o", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\bigcirc": SanyOperator(
      name: "\\bigcirc", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "\\bullet": SanyOperator(
      name: "\\bullet", low: 130, high: 130, isLeftAssociative: true, fix: .infix),
    "-": SanyOperator(name: "-", low: 110, high: 110, isLeftAssociative: true, fix: .infix),
    "--": SanyOperator(name: "--", low: 110, high: 110, isLeftAssociative: true, fix: .infix),
    "\\ominus": SanyOperator(
      name: "\\ominus", low: 110, high: 110, isLeftAssociative: true, fix: .infix),
    "|": SanyOperator(name: "|", low: 100, high: 110, isLeftAssociative: true, fix: .infix),
    "||": SanyOperator(name: "||", low: 100, high: 110, isLeftAssociative: true, fix: .infix),
    "%%": SanyOperator(name: "%%", low: 100, high: 110, isLeftAssociative: true, fix: .infix),
    "%": SanyOperator(name: "%", low: 100, high: 110, isLeftAssociative: false, fix: .infix),
    "+": SanyOperator(name: "+", low: 100, high: 100, isLeftAssociative: true, fix: .infix),
    "++": SanyOperator(name: "++", low: 100, high: 100, isLeftAssociative: true, fix: .infix),
    "\\oplus": SanyOperator(
      name: "\\oplus", low: 100, high: 100, isLeftAssociative: true, fix: .infix),
    "\\wr": SanyOperator(name: "\\wr", low: 90, high: 140, isLeftAssociative: false, fix: .infix),
    "$$": SanyOperator(name: "$$", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "$": SanyOperator(name: "$", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "??": SanyOperator(name: "??", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "##": SanyOperator(name: "##", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "\\uplus": SanyOperator(
      name: "\\uplus", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "\\sqcap": SanyOperator(
      name: "\\sqcap", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "\\sqcup": SanyOperator(
      name: "\\sqcup", low: 90, high: 130, isLeftAssociative: true, fix: .infix),
    "!!": SanyOperator(name: "!!", low: 90, high: 130, isLeftAssociative: false, fix: .infix),
    "...": SanyOperator(name: "...", low: 90, high: 90, isLeftAssociative: false, fix: .infix),
    "..": SanyOperator(name: "..", low: 90, high: 90, isLeftAssociative: false, fix: .infix),
    "\\intersect": SanyOperator(
      name: "\\intersect", low: 80, high: 80, isLeftAssociative: true, fix: .infix),
    "\\union": SanyOperator(
      name: "\\union", low: 80, high: 80, isLeftAssociative: true, fix: .infix),
    "\\": SanyOperator(name: "\\", low: 80, high: 80, isLeftAssociative: false, fix: .infix),
    "<:": SanyOperator(name: "<:", low: 70, high: 70, isLeftAssociative: false, fix: .infix),
    ":>": SanyOperator(name: ":>", low: 70, high: 70, isLeftAssociative: false, fix: .infix),
    "@@": SanyOperator(name: "@@", low: 60, high: 60, isLeftAssociative: true, fix: .infix),
    "\\cdot": SanyOperator(
      name: "\\cdot", low: 50, high: 140, isLeftAssociative: true, fix: .infix),
    "=": SanyOperator(name: "=", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "/=": SanyOperator(name: "/=", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "<": SanyOperator(name: "<", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    ">": SanyOperator(name: ">", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\in": SanyOperator(name: "\\in", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\notin": SanyOperator(
      name: "\\notin", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\leq": SanyOperator(name: "\\leq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\geq": SanyOperator(name: "\\geq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\subseteq": SanyOperator(
      name: "\\subseteq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\subset": SanyOperator(
      name: "\\subset", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\supseteq": SanyOperator(
      name: "\\supseteq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\supset": SanyOperator(
      name: "\\supset", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\sqsubseteq": SanyOperator(
      name: "\\sqsubseteq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\sqsubset": SanyOperator(
      name: "\\sqsubset", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\sqsupseteq": SanyOperator(
      name: "\\sqsupseteq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\sqsupset": SanyOperator(
      name: "\\sqsupset", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\prec": SanyOperator(
      name: "\\prec", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\preceq": SanyOperator(
      name: "\\preceq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\succ": SanyOperator(
      name: "\\succ", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\succeq": SanyOperator(
      name: "\\succeq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\sim": SanyOperator(name: "\\sim", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\simeq": SanyOperator(
      name: "\\simeq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\approx": SanyOperator(
      name: "\\approx", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\cong": SanyOperator(
      name: "\\cong", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\asymp": SanyOperator(
      name: "\\asymp", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\doteq": SanyOperator(
      name: "\\doteq", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\propto": SanyOperator(
      name: "\\propto", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\ll": SanyOperator(name: "\\ll", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\gg": SanyOperator(name: "\\gg", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "|-": SanyOperator(name: "|-", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "|=": SanyOperator(name: "|=", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "-|": SanyOperator(name: "-|", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "=|": SanyOperator(name: "=|", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    ":=": SanyOperator(name: ":=", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "::=": SanyOperator(name: "::=", low: 50, high: 50, isLeftAssociative: false, fix: .infix),
    "\\land": SanyOperator(name: "\\land", low: 30, high: 30, isLeftAssociative: true, fix: .infix),
    "\\lor": SanyOperator(name: "\\lor", low: 30, high: 30, isLeftAssociative: true, fix: .infix),
    "~>": SanyOperator(name: "~>", low: 20, high: 20, isLeftAssociative: false, fix: .infix),
    "\\equiv": SanyOperator(
      name: "\\equiv", low: 20, high: 20, isLeftAssociative: false, fix: .infix),
    "-+->": SanyOperator(name: "-+->", low: 20, high: 20, isLeftAssociative: false, fix: .infix),
    "=>": SanyOperator(name: "=>", low: 10, high: 10, isLeftAssociative: false, fix: .infix),
  ]

  static let operatorSynonyms: [[String]] = [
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

  static let operators: [String: SanyOperator] = {
    var map = canonicalOperators
    for group in operatorSynonyms {
      guard let first = group.first, let canonical = canonicalOperators[first] else { continue }
      for synonym in group.dropFirst() { map[synonym] = canonical }
    }
    return map
  }()

  static let fcnOperator: SanyOperator? = operators["["]
  static let voidOperator = SanyOperator(
    name: "$$_void", low: 0, high: 0, isLeftAssociative: false, fix: .infix)
}

private func tokens(_ kinds: Set<Int>) -> SanyUnit { SanyUnit(.tokens(kinds)) }
private func tokens(_ kinds: [Int]) -> SanyUnit { SanyUnit(.tokens(Set(kinds))) }

private func toUnit(_ part: SanyPart) -> SanyUnit {
  switch part {
  case .unit(let unit):
    return unit
  case .text(let text):
    if text.hasPrefix("<") {
      return tokens([getKind(String(text.dropFirst().dropLast()))])
    }
    return SanyUnit(.call(text))
  }
}

private func sequence(_ parts: [SanyPart]) -> SanyUnit {
  SanyUnit(.sequence(parts.map(toUnit)))
}

private func sequence(_ parts: SanyPart...) -> SanyUnit {
  sequence(parts)
}

private func choice(_ parts: [SanyPart]) -> SanyUnit {
  let alternatives: [SanyUnit] = parts.map { part in
    if case .unit(let unit) = part, case .sequence = unit.kind { return unit }
    return sequence(part)
  }
  return SanyUnit(.choice(alternatives))
}

private func choice(_ parts: SanyPart...) -> SanyUnit {
  choice(parts)
}

private func repeatUnit(_ type: String, _ parts: [SanyPart]) -> SanyUnit {
  SanyUnit(.repeatUnit(type, sequence(parts)))
}

private func zeroOrMore(_ parts: [SanyPart]) -> SanyUnit { repeatUnit("zeroOrMore", parts) }
private func zeroOrMore(_ parts: SanyPart...) -> SanyUnit { repeatUnit("zeroOrMore", parts) }
private func oneOrMore(_ parts: [SanyPart]) -> SanyUnit { repeatUnit("oneOrMore", parts) }
private func oneOrMore(_ parts: SanyPart...) -> SanyUnit { repeatUnit("oneOrMore", parts) }
private func optional(_ parts: [SanyPart]) -> SanyUnit { repeatUnit("optional", parts) }
private func optional(_ parts: SanyPart...) -> SanyUnit { repeatUnit("optional", parts) }

private func action(_ run: @escaping SanyAction) -> SanyUnit {
  SanyUnit(.action(run))
}

private func voidAction(_ run: @escaping (SanyParserState) -> Void) -> SanyUnit {
  SanyUnit(
    .action { state in
      run(state)
      return nil
    })
}

private func expect(_ expecting: String) -> SanyPart {
  .unit(
    voidAction { state in
      state.expecting = expecting
    })
}

private struct SanyLookaheadOptions {
  var amount: Int?
  var expansion: [SanyPart]?
  var semantic: SanyPredicate?

  init(amount: Int? = nil, expansion: [SanyPart]? = nil, semantic: SanyPredicate? = nil) {
    self.amount = amount
    self.expansion = expansion
    self.semantic = semantic
  }
}

private func lookahead(_ options: SanyLookaheadOptions) -> SanyPart {
  let amount = options.amount ?? (options.expansion != nil ? unboundedAmount : 0)
  let expansion = options.expansion.map { sequence($0) }
  return .unit(
    SanyUnit(.lookahead(amount: amount, expansion: expansion, semantic: options.semantic)))
}

private func getNext(_ state: SanyParserState, _ token: SanyToken) -> SanyToken {
  if token.next == nil { token.next = state.readToken() }
  return token.next!
}

private func getToken(_ state: SanyParserState, _ index: Int) -> SanyToken {
  var token = state.isLookingAhead ? state.scanPosition : state.token
  for _ in 0..<index {
    token = getNext(state, token)
  }
  return token
}

private func isNextKind(_ names: String...) -> SanyPredicate {
  let kinds = names.map(getKind)
  return { state in
    kinds.contains(getToken(state, 1).kind)
  }
}

private func isAboveCurrent(_ state: SanyParserState, column: Int? = nil) -> Bool {
  let resolved = column ?? getToken(state, 1).beginColumn
  guard let junction = state.junctions.last else { return true }
  return junction.column < resolved
}

private func isNewBullet(_ state: SanyParserState) -> Bool {
  let token = getToken(state, 1)
  guard let junction = state.junctions.last else { return false }
  return junction.column == token.beginColumn && junction.kind == token.kind
}

private func isCaseSeparator(_ state: SanyParserState) -> Bool {
  isNextKind("CASESEP")(state) && isAboveCurrent(state)
}

private func setFieldName(_ state: SanyParserState) {
  let token = getToken(state, 1)
  if fieldNameKinds.contains(token.kind) { token.kind = identifierKind }
}

private func formatLocation(
  _ state: SanyParserState, _ first: SanyToken, _ last: SanyToken? = nil
) -> String {
  let resolved = last ?? first
  let endColumn = resolved.beginColumn + resolved.image.utf16.count - 1
  return
    "line \(first.beginLine), col \(first.beginColumn) to line \(resolved.beginLine), col \(endColumn) of module \(state.moduleName.map { "\($0)" } ?? "undefined")"
}

private func createNode(_ kind: String, _ heirs: [SanySyntaxNode]) -> SanySyntaxNode {
  SanySyntaxNode(
    kind: kind, heirs: heirs, first: heirs[0].first, last: heirs[heirs.count - 1].last)
}

private func getHeir(_ state: SanyParserState, _ offset: Int) -> SanySyntaxNode {
  let heirs = state.frames[state.frames.count - 1].heirs
  return heirs[heirs.count - offset]
}

private func getOperatorStack(_ state: SanyParserState) -> SanyStack {
  state.operatorStacks[state.operatorStacks.count - 1]
}

private func isTighter(_ left: SanyOperator, _ right: SanyOperator) -> Bool {
  left.low > right.high
}

private func isLooser(_ left: SanyOperator, _ right: SanyOperator) -> Bool {
  left.high < right.low
}

private func getMixfix(_ op: SanyOperator) -> SanyOperator? {
  op.fix == .prefix ? op : SanyParseErrorTables.operators[op.name + "."]
}

private func reducePostfix(_ stack: inout [SanyStackElement], _ top: Int) {
  let operand = stack[top - 2].node
  let postfix = stack[top - 1]
  let node: SanySyntaxNode
  if postfix.op === SanyParseErrorTables.fcnOperator {
    node = createNode("FcnAppl", [operand] + postfix.node.heirs)
  } else {
    node = createNode("PostfixExpr", [operand, postfix.node])
  }
  stack.replaceSubrange((top - 2)..<top, with: [SanyStackElement(node: node, op: nil)])
}

private func reduceOperator(_ stack: inout [SanyStackElement], _ op: SanyOperator) {
  let top = stack.count - 1
  if op.fix != .infix && op.fix != .nfix {
    let node = createNode("PrefixExpr", [stack[top - 2].node, stack[top - 1].node])
    stack.replaceSubrange((top - 2)..<top, with: [SanyStackElement(node: node, op: nil)])
    return
  }
  let left = stack[top - 3].node
  let isTimes = op.fix == .nfix
  let heirs: [SanySyntaxNode] =
    (isTimes && left.kind == "Times" ? left.heirs : [left])
    + [stack[top - 2].node, stack[top - 1].node]
  let node = createNode(isTimes ? "Times" : "InfixExpr", heirs)
  stack.replaceSubrange((top - 3)..<top, with: [SanyStackElement(node: node, op: nil)])
}

private func reduceStack(_ state: SanyParserState) -> String? {
  let stackBox = getOperatorStack(state)
  let stack = stackBox.elements
  let top = stack.count - 1
  guard top >= 0 else { return nil }
  let right = stack[top]
  let middle: SanyStackElement? = top >= 1 ? stack[top - 1] : nil
  let left: SanyStackElement? = top >= 2 ? stack[top - 2] : nil
  guard let rightOp = right.op, rightOp.fix != .prefix else { return nil }
  if middle?.op?.fix == .postfix {
    reducePostfix(&stackBox.elements, top)
    return reduceStack(state)
  }
  if let middle, let middleOp = middle.op {
    guard let mixfix = getMixfix(rightOp), isTighter(middleOp, mixfix) else { return nil }
    return
      "\n  Precedence conflict between ops \(middleOp.name) in block \(formatLocation(state, middle.node.first, middle.node.last)) and \(mixfix.name)."
  }
  guard let left else { return nil }
  guard let leftOp = left.op else {
    let middleElement = middle!
    return
      "Expression at location \(formatLocation(state, left.node.first, left.node.last)) and expression at location \(formatLocation(state, middleElement.node.first, middleElement.node.last)) follow each other without any intervening operator."
  }
  if rightOp.fix == .postfix {
    if isLooser(leftOp, rightOp) { return nil }
    if !isTighter(leftOp, rightOp) {
      return
        "Precedence conflict between ops \(leftOp.name) in block \(formatLocation(state, right.node.first, right.node.last)) and \(rightOp.name)."
    }
    reduceOperator(&stackBox.elements, leftOp)
    return reduceStack(state)
  }
  let mixfix = getMixfix(leftOp)
  let op =
    mixfix != nil && (top == 2 || stack[top - 3].op != nil) ? mixfix! : leftOp
  if isLooser(op, rightOp) { return nil }
  if !isTighter(op, rightOp) && !(op === rightOp && op.isLeftAssociative) {
    return
      "\n  Precedence conflict between ops \(op.name) in block \(formatLocation(state, left.node.first, left.node.last)) and \(rightOp.name)."
  }
  if op.fix != .postfix {
    reduceOperator(&stackBox.elements, op)
    return reduceStack(state)
  }
  let location = formatLocation(state, left.node.first, left.node.last)
  if left.node.first.beginLine < middle!.node.first.beginLine && rightOp.name == "=" {
    return
      "\n  *** Hint *** You may have mistyped ==\n  Illegal combination of operators \(op.name) in block \(location) and =."
  }
  return right.op === SanyParseErrorTables.voidOperator
    ? "\n Error following expression at  \(location), missing operator or separator."
    : "\n  Illegal combination of operators \(op.name) in block \(location) and \(rightOp.name)."
}

private func pushOnStack(_ isOperator: @escaping (SanySyntaxNode) -> Bool) -> SanyUnit {
  action { state in
    let stack = getOperatorStack(state)
    let node = getHeir(state, 1)
    if !isOperator(node) {
      stack.elements.append(SanyStackElement(node: node, op: nil))
      return nil
    }
    stack.elements.append(SanyStackElement(node: node, op: state.lastOperator))
    return stack.elements.count == 1 ? nil : reduceStack(state)
  }
}

private let pushOperand = pushOnStack { _ in false }
private let pushOperator = pushOnStack { _ in true }

private let setLastOperator = voidAction { state in
  state.lastOperator = SanyParseErrorTables.operators[state.token.image]
}

private func isUnprefixedId(_ node: SanySyntaxNode) -> Bool {
  node.kind == "GeneralId" && node.heirs[0].kind != "IdPrefix"
}

private func isLabel(_ node: SanySyntaxNode) -> Bool {
  (isUnprefixedId(node)
    && node.heirs[node.heirs.count - 1].first.kind == identifierKind)
    || (node.kind == "OpApplication" && isUnprefixedId(node.heirs[0])
      && node.heirs[1].heirs.enumerated().allSatisfy { index, argument in
        index % 2 == 0 || isUnprefixedId(argument)
      })
}

private func rejectAtLabel(_ state: SanyParserState, _ node: SanySyntaxNode) -> String? {
  let isApplication = node.kind == "OpApplication"
  let parameter: SanySyntaxNode? =
    isApplication
    ? node.heirs[1].heirs.enumerated()
      .filter { index, argument in index % 2 == 1 && argument.kind == "GeneralId" }
      .map { _, argument in argument.heirs[argument.heirs.count - 1] }
      .first { argumentId in argumentId.first.image == "@" }
    : nil
  if let parameter {
    return
      "The @ symbol has special syntactic meaning and cannot be used as a label parameter at \(formatLocation(state, parameter.first, parameter.last))."
  }
  let generalId = isApplication ? node.heirs[0] : node
  let name = generalId.heirs[generalId.heirs.count - 1]
  return name.first.image == "@"
    ? "The @ symbol has special syntactic meaning and cannot be used as a label name at \(formatLocation(state, name.first, name.last))."
    : nil
}

private func rejectAtField(_ state: SanyParserState) -> String? {
  state.token.image == "@"
    ? "The @ symbol has special syntactic meaning and cannot be used as a record field selector at \(formatLocation(state, state.token))."
    : nil
}

private func getMisindentedNode(
  _ state: SanyParserState, _ node: SanySyntaxNode
) -> SanySyntaxNode? {
  for child in node.heirs {
    if child.kind == "Junctions" { continue }
    if !isAboveCurrent(state, column: child.first.beginColumn) { return child }
    if let misindented = getMisindentedNode(state, child) { return misindented }
  }
  return nil
}

private func belchDef(_ state: SanyParserState) {
  let stops = ["EOF", "THEOREM", "PROPOSITION", "ASSUMPTION", "END_MODULE"].map(getKind)
  func isKind(_ token: SanyToken, _ names: String...) -> Bool {
    names.contains { token.kind == getKind($0) }
  }
  func isOperator(_ token: SanyToken?) -> Bool {
    guard let token else { return false }
    return operatorKinds.contains(token.kind)
  }
  func isFieldName(_ token: SanyToken, _ before: SanyToken?, _ after: SanyToken?) -> Bool {
    guard fieldNameKinds.contains(token.kind) else { return false }
    if before?.image == "." { return true }
    guard let after else { return false }
    return isKind(after, "MAPTO", "COLON")
  }
  var previous: SanyToken? = state.token
  var current = getNext(state, previous!)
  previous!.next = nil
  var next = getNext(state, current)
  current.next = previous
  while true {
    var nextIsStop = stops.contains(next.kind)
    if nextIsStop && fieldNameKinds.contains(next.kind) {
      let afterNext = getNext(state, next)
      if isFieldName(next, current, afterNext) { nextIsStop = false }
    }
    let currentIsStop =
      isKind(current, "THEOREM", "PROPOSITION") && !isFieldName(current, previous, next)
    if nextIsStop || currentIsStop { break }
    if isKind(current, "DEF") {
      var head: SanyToken? = previous
      if let first = head, isKind(first, "RBR", "RSB") {
        var depth = 1
        while head!.next != nil {
          head = head!.next
          if isKind(head!, "LBR", "LSB") && depth == 1 { break }
          if isKind(head!, "LBR", "LSB") && depth > 1 { depth -= 1 }
          if isKind(head!, "RBR", "RSB") { depth += 1 }
        }
        if head!.next == nil {
          head = nil
        } else if head!.next!.kind == identifierKind {
          head = head!.next
        }
      } else if let first = head, first.kind == identifierKind {
        let op = first.next
        if let op,
          isOperator(op) && !postfixKinds.contains(op.kind)
            && (!infixKinds.contains(op.kind) || op.next?.kind == identifierKind)
        {
          if op.next?.kind == getKind("SUBSTITUTE") {
            head = previous
          } else {
            head = infixKinds.contains(op.kind) ? op.next : op
          }
        }
      } else if isOperator(head) {
        head = head!.next
      }
      if let head, head.next?.kind != defbreakKind {
        head.next = SanyToken(
          kind: defbreakKind, image: "Beginning of definition", beginLine: head.beginLine,
          beginColumn: head.beginColumn, next: head.next)
      }
      break
    }
    previous = current
    current = next
    next = getNext(state, current)
    current.next = previous
  }
  while previous != nil {
    current.next = next
    next = current
    current = previous!
    previous = current.next
  }
  current.next = next
}

private func matchFcnConst(_ state: SanyParserState) -> Bool {
  var token = getToken(state, 1)
  if token.kind == getKind("LAB") {
    var depth = 1
    var hasAt = false
    while depth != 0 {
      token = getNext(state, token)
      if token.kind == getKind("LAB") { depth += 1 }
      if token.kind == getKind("RAB") { depth -= 1 }
      if token.kind == identifierKind && token.image == "@" { hasAt = true }
      if token.kind == endOfFileKind { return false }
    }
    if hasAt { return false }
    return getNext(state, token).kind == getKind("IN")
  }
  if token.kind != identifierKind || token.image == "@" { return false }
  token = getNext(state, token)
  while token.kind == getKind("COMMA") {
    token = getNext(state, token)
    if token.kind != identifierKind || token.image == "@" { return false }
    token = getNext(state, token)
  }
  return token.kind == getKind("IN")
}

private func matchBraceFcnConst(_ state: SanyParserState) -> Bool {
  var token = getToken(state, 1)
  if token.kind == getKind("LAB") {
    var depth = 1
    var isIdentifierTuple = true
    while depth != 0 {
      token = getNext(state, token)
      if token.kind == getKind("LAB") { depth += 1 }
      if token.kind == getKind("RAB") { depth -= 1 }
      if depth != 0 && token.kind != identifierKind && token.kind != getKind("COMMA") {
        isIdentifierTuple = false
      }
      if token.kind == identifierKind && token.image == "@" { isIdentifierTuple = false }
      if token.kind == endOfFileKind { return false }
    }
    if !isIdentifierTuple { return false }
    return getNext(state, token).kind == getKind("IN")
  }
  if token.kind != identifierKind || token.image == "@" { return false }
  token = getNext(state, token)
  return token.kind == getKind("IN")
}

private func getStepLevel(_ token: SanyToken) -> Int {
  let units = Array(token.image.utf16)
  guard units.count > 1 else { return -1 }
  if units[1] == 0x2a { return -1 }
  if units[1] == 0x2b { return -2 }
  var index = 1
  var value = 0
  var found = false
  while index < units.count && units[index] >= 0x30 && units[index] <= 0x39 {
    value = value * 10 + Int(units[index] - 0x30)
    found = true
    index += 1
  }
  return found ? value : -1
}

private func getProofLevel(_ state: SanyParserState) -> Int {
  state.proofLevels.last ?? -1
}

private func beginsProof(_ state: SanyParserState) -> Bool {
  let token = getToken(state, 1)
  if token.image.utf16.count < 2 { return false }
  let second = Array(token.image.utf16)[1]
  if second == 0x2a { return state.proofLevels.isEmpty }
  if second == 0x2b { return true }
  if isNextKind(
    "ProofStepLexeme", "BareLevelLexeme", "UnnumberedStepLexeme", "ProofStepDotLexeme")(state)
  {
    if state.proofLevels.isEmpty { return true }
    return getProofLevel(state) >= 0 && getStepLevel(token) > getProofLevel(state)
  }
  return isNextKind("BY", "PROOF", "OBVIOUS", "OMITTED")(state)
}

private func isCorrectLevel(_ state: SanyParserState, _ token: SanyToken) -> Bool {
  let level = getStepLevel(token)
  let depth = state.proofLevels.count - 1
  let outerLevel = depth - 1 >= 0 ? state.proofLevels[depth - 1] : -1
  let isFirstStep = state.proofLevels[depth] < 0
  if isFirstStep { state.proofLevels[depth] = level < 0 ? outerLevel + 1 : level }
  if level == -1 { return true }
  if level == -2 { return isFirstStep }
  return isFirstStep ? level > outerLevel : state.proofLevels[depth] == level
}

private func checkStepLevel(_ problem: String) -> SanyUnit {
  action { state in
    isCorrectLevel(state, state.token)
      ? nil : "\(formatLocation(state, state.token)): \(problem)"
  }
}

private let prefixOperator = tokens(
  [
    "op_26", "op_29", "op_58", "CASESEP", "op_61", "op_112", "op_113", "op_114", "op_115",
    "op_116",
  ].map(getKind))
private let nonexpPrefixOperator = tokens(
  [
    "op_26", "op_29", "op_58", "CASESEP", "op_61", "op_112", "op_113", "op_114", "op_115",
    "op_116", "op_76",
  ].map(getKind))
private let infixOperator = tokens(infixKinds)
private let postfixOperator = tokens(postfixKinds)
private let stepStart = tokens(
  [
    "ProofStepLexeme", "ProofImplicitStepLexeme", "ProofStepDotLexeme", "BareLevelLexeme",
    "UnnumberedStepLexeme",
  ].map(getKind))

private func getPrefixOperators() -> SanyUnit {
  zeroOrMore(
    lookahead(
      .init(
        expansion: [U(choice(U(prefixOperator), "<op_77>"))],
        semantic: isAboveCurrentSemantic)),
    U(choice("PrefixOp", "InfixOp")),
    U(pushOperator))
}

private func getOperand() -> SanyUnit {
  choice(
    U(
      sequence(
        lookahead(.init(expansion: ["OpenStart"], semantic: isAboveCurrentSemantic)),
        "OpenExpression",
        U(pushOperand))),
    U(sequence(lookahead(.init(semantic: isAboveCurrentSemantic)), "ExtendableExpr")))
}

private func getUseItem() -> SanyUnit {
  choice(U(sequence("<MODULE>", expect("identifier"), "Identifier")), "Expression")
}

private func getAssumeProveItem() -> SanyUnit {
  choice(
    U(
      sequence(
        lookahead(
          .init(semantic: { state in
            isNextKind("ASSUME", "BOXASSUME")(state)
              || (getToken(state, 2).kind == getKind("COLONCOLON")
                && [getKind("ASSUME"), getKind("BOXASSUME")].contains(getToken(state, 3).kind))
          })),
        "AssumeProve")),
    "NewSymb",
    "Expression")
}

private func getJunctionList() -> [SanyPart] {
  [
    "JuncItem",
    U(zeroOrMore(lookahead(.init(semantic: isNewBullet)), "JuncItem")),
  ]
}

private func setFieldNameExpecting(_ expecting: String) -> SanyUnit {
  voidAction { state in
    state.expecting = expecting
    setFieldName(state)
  }
}

private func setTerminalProof(_ isTerminalProof: Bool) -> SanyUnit {
  voidAction { state in
    state.isTerminalProof = isTerminalProof
  }
}

private func definition(_ expecting: String, _ parts: SanyPart...) -> SanyUnit {
  var all = Array(parts.dropLast())
  all.append(expect("=="))
  all.append("<DEF>")
  all.append(
    U(
      action { state in
        belchDef(state)
        state.expecting = expecting
        return nil
      }))
  if let last = parts.last { all.append(last) }
  return sequence(all)
}

private func production(
  _ message: String?, _ parts: [SanyPart],
  _ exit: ((SanyFrame, SanyParserState) -> String?)? = nil
) -> SanyProduction {
  SanyProduction(message: message, body: sequence(parts), exit: exit)
}

private let isAboveCurrentSemantic: SanyPredicate = { state in isAboveCurrent(state) }

@_optimize(none)
private func buildProductions() -> [String: SanyProduction] {
  var table: [String: SanyProduction] = [:]

  table["CompilationUnit"] = production(
    nil, [U(voidAction(belchDef)), U(optional("Prelude")), "Module"])

  table["Prelude"] = production(
    nil,
    [
      "<BEGIN_PRAGMA>",
      U(zeroOrMore(U(choice("<NUMBER>", "<IDENTIFIER>")))),
    ])

  table["Module"] = production(
    "Module definition",
    [
      expect("---- MODULE"),
      "BeginModule",
      expect("EXTENDS clause or module body"),
      "Extends",
      expect("Module body"),
      "Body",
      expect("==== or more Module body"),
      "EndModule",
    ])

  table["BeginModule"] = production(
    "Begin module",
    [
      expect("---- MODULE (beginning of module)"),
      U(choice("<_BM0>", "<_BM1>", "<_BM2>")),
      U(setFieldNameExpecting("Identifier")),
      "Identifier",
      U(
        action { state in
          state.moduleName = state.moduleName ?? state.token.image
          state.expecting = "----"
          return nil
        }),
      "<SEPARATOR>",
    ])

  table["EndModule"] = production(nil, ["<END_MODULE>"])

  table["Extends"] = production(
    "Extends",
    [
      U(
        optional(
          "<EXTENDS>",
          U(setFieldNameExpecting("Identifier")),
          "Identifier",
          expect("comma or module body"),
          U(zeroOrMore("<COMMA>", U(setFieldNameExpecting("Identifier")), "Identifier"))))
    ])

  table["Body"] = production(
    "Module body",
    [
      expect(
        "LOCAL, INSTANCE, PROOF, ASSUMPTION, THEOREM, RECURSIVE, declaration, or definition"),
      U(
        zeroOrMore(
          U(
            choice(
              "<SEPARATOR>",
              "VariableDeclaration",
              "ParamDeclaration",
              U(sequence(lookahead(.init(amount: 2)), "OperatorOrFunctionDefinition")),
              "Recursive",
              U(sequence(lookahead(.init(amount: 2)), "Instance")),
              U(sequence(lookahead(.init(amount: 2)), "Assumption")),
              U(sequence(lookahead(.init(amount: 2)), "Theorem")),
              U(sequence(lookahead(.init(amount: 1)), "Module", U(voidAction(belchDef)))),
              U(
                sequence(
                  lookahead(
                    .init(semantic: { state in
                      (isNextKind("USE")(state) && getToken(state, 2).kind != getKind("ONLY"))
                        || isNextKind("HIDE")(state)
                    })),
                  "UseOrHideOrBy"))
            )))),
    ])

  table["VariableDeclaration"] = production(
    "variable declaration",
    [
      "<VARIABLE>",
      expect("Identifier"),
      "Identifier",
      expect("comma or module body"),
      U(zeroOrMore("<COMMA>", expect("Identifier"), "Identifier")),
    ])

  table["ParamDeclaration"] = production(
    "Parameter declaration",
    [
      expect("CONSTANT"),
      "ParamSubDecl",
      expect("Identifier, operator or _"),
      "ConstantDeclarationItems",
      expect(","),
      U(
        zeroOrMore(
          "<COMMA>", expect("Identifier, operator or _"), "ConstantDeclarationItems")),
    ])

  table["ParamSubDecl"] = production("Parameter declaration item", ["<CONSTANT>"])

  table["Recursive"] = production(
    "Recursive",
    [
      expect("RECURSIVE"),
      "<RECURSIVE>",
      expect("Identifier, operator or _"),
      "ConstantDeclarationItems",
      expect(","),
      U(
        zeroOrMore(
          "<COMMA>", expect("Identifier, operator or _"), "ConstantDeclarationItems",
          expect("`,' or `)'"))),
    ])

  table["ConstantDeclarationItems"] = production(
    "Constant declaration items",
    [
      expect("Identifier, _ or prefix op"),
      U(
        choice(
          U(
            sequence(
              "Identifier",
              expect("(, comma, or Module Body"),
              U(
                optional(
                  lookahead(.init(amount: 2)),
                  "<LBR>",
                  expect("_"),
                  "<US>",
                  expect("comma or )"),
                  U(zeroOrMore("<COMMA>", expect("_"), "<US>", expect("comma or )"))),
                  "<RBR>")))),
          U(sequence("NonExpPrefixOp", expect("_"), "<US>")),
          U(
            sequence(
              "<US>",
              expect("prefix or postfix operator"),
              U(
                choice(
                  U(sequence("InfixOp", expect("_"), "<US>")),
                  "PostfixOp")))))),
    ])

  table["OperatorOrFunctionDefinition"] = production(
    "Definition",
    [
      expect("LOCAL, Identifier or Operator Symbol"),
      U(optional("<LOCAL>")),
      "<DEFBREAK>",
      expect("LOCAL, Identifier or Operator Symbol"),
      U(
        choice(
          U(
            definition(
              "Expression",
              lookahead(.init(expansion: ["<IDENTIFIER>", "<LSB>"])),
              "Identifier",
              expect("["),
              "<LSB>",
              expect("Identifier"),
              "QuantBound",
              expect("COMMA or ]"),
              U(zeroOrMore("<COMMA>", expect("Identifier"), "QuantBound")),
              "<RSB>",
              "Expression")),
          U(
            definition(
              "Expression",
              lookahead(.init(expansion: ["<IDENTIFIER>", U(postfixOperator)])),
              "PostfixLHS",
              "Expression")),
          U(
            definition(
              "Expression",
              lookahead(.init(expansion: ["<IDENTIFIER>", U(infixOperator)])),
              "InfixLHS",
              "Expression")),
          U(
            definition(
              "Expression or Instance",
              lookahead(.init(expansion: ["<IDENTIFIER>", U(choice("<LBR>", "<DEF>"))])),
              "IdentLHS",
              U(choice("Expression", "Instantiation")))),
          U(definition("Expression", "PrefixLHS", "Expression")))),
    ])

  table["IdentifierTuple"] = production(
    "Identifier tuple",
    [
      "<LAB>",
      expect("Identifier or >>"),
      U(
        optional(
          "Identifier",
          expect("COMMA or >>"),
          U(zeroOrMore("<COMMA>", expect("COMMA or >>"), "Identifier", expect("COMMA or >>"))))),
      "<RAB>",
    ])

  table["IdentLHS"] = production(
    "Identifier LHS",
    [
      "Identifier",
      expect("( or =="),
      U(
        optional(
          "<LBR>",
          expect("Identifier Declaration, prefix op, _ or )"),
          U(choice("IdentDecl", "SomeFixDecl")),
          expect("COMMA or )"),
          U(
            zeroOrMore(
              "<COMMA>",
              expect("Identifier Declaration, prefix op or _"),
              U(choice("IdentDecl", "SomeFixDecl")),
              expect("COMMA or )"))),
          "<RBR>")),
    ])

  table["PrefixLHS"] = production(
    "Prefix LHS",
    [
      U(nonexpPrefixOperator), expect("Identifier"), "Identifier",
    ])

  table["InfixLHS"] = production("Infix LHS", ["Identifier", U(infixOperator), "Identifier"])

  table["PostfixLHS"] = production("Postfix LHS", ["Identifier", U(postfixOperator)])

  table["IdentDecl"] = production(
    "Identifier Declation",
    [
      "Identifier",
      expect("( or ..."),
      U(
        optional(
          "<LBR>",
          expect("_"),
          "<US>",
          expect("COMMA or )"),
          U(zeroOrMore("<COMMA>", expect("_"), "<US>", expect("COMMA or )"))),
          "<RBR>")),
    ])

  table["SomeFixDecl"] = production(
    "Op. Symbol Declaration",
    [
      U(
        choice(
          U(sequence("NonExpPrefixOp", expect("_"), "<US>")),
          U(
            sequence(
              "<US>",
              expect("infix or postfix operator"),
              U(
                choice(
                  U(sequence("InfixOp", expect("_"), "<US>")),
                  "PostfixOp"))))
        ))
    ])

  table["Instance"] = production(
    "Instance",
    [
      expect("LOCAL or instance"),
      U(optional("<LOCAL>")),
      "Instantiation",
      expect("COMMA or Module Body"),
    ])

  table["Instantiation"] = production(
    "NonLocalInstance",
    [
      "<INSTANCE>",
      U(setFieldNameExpecting("Module identifier")),
      "Identifier",
      expect("WITH or another definition."),
      U(
        optional(
          "<WITH>",
          expect(""),
          "Substitution",
          expect(""),
          U(
            zeroOrMore(
              lookahead(.init(amount: 3)), "<COMMA>", expect(""), "Substitution", expect(""))))),
    ])

  table["Substitution"] = production(
    "Substitution",
    [
      U(choice("Identifier", "NonExpPrefixOp", "InfixOp", "PostfixOp")),
      expect("<-"),
      "<SUBSTITUTE>",
      expect("Expression or Op. Symbol"),
      "OpOrExpr",
    ])

  table["PrefixOp"] = production(nil, [U(prefixOperator), U(setLastOperator)])
  table["NonExpPrefixOp"] = production(nil, [U(nonexpPrefixOperator), U(setLastOperator)])
  table["InfixOp"] = production("Infix Op", [U(infixOperator), U(setLastOperator)])
  table["PostfixOp"] = production(nil, [U(postfixOperator), U(setLastOperator)])

  table["Identifier"] = production(
    nil,
    [
      "<IDENTIFIER>",
      U(
        action { state in
          state.token.image == "@"
            ? "The @ symbol has special syntactic meaning and cannot be used as an ordinary declared identifier at line \(state.token.beginLine), column \(state.token.beginColumn)."
            : nil
        }),
    ])

  table["ExprIdentifier"] = production(nil, ["<IDENTIFIER>"])

  table["Assumption"] = production(
    "Assumption",
    [
      expect("ASSUM..."),
      U(choice("<ASSUMPTION>", "<ASSUME>")),
      U(
        optional(
          lookahead(.init(amount: 2)), U(optional("<DEFBREAK>")), "Identifier", expect("=="),
          "<DEF>")),
      U(
        action { state in
          belchDef(state)
          state.expecting = "Expression"
          return nil
        }),
      "Expression",
    ])

  table["AssumeProve"] = production(
    "Assume-Prove",
    [
      U(
        choice(
          U(sequence("Identifier", "<COLONCOLON>", "AssumeProve")),
          U(
            sequence(
              U(choice("<ASSUME>", "<BOXASSUME>")),
              expect("Expression, Declaration, or AssumeProve"),
              U(getAssumeProveItem()),
              expect("PROVE or `,'"),
              U(
                zeroOrMore(
                  "<COMMA>",
                  expect("Expression, Declaration, or AssumeProve"),
                  U(getAssumeProveItem()),
                  expect("PROVE or `,'"))),
              U(choice("<PROVE>", "<BOXPROVE>")),
              expect("Expression"),
              "Expression"))))
    ])

  table["NewSymb"] = production(
    "NEW symbol declaration",
    [
      expect("NEW, CONSTANT, VARIABLE, STATE, ACTION, or TEMPORAL"),
      U(
        choice(
          U(
            sequence(
              lookahead(.init(amount: 2)),
              U(
                choice(
                  U(sequence(lookahead(.init(amount: 2)), "<NEW>", "<CONSTANT>")), "<NEW>",
                  "<CONSTANT>")),
              expect("Constant declaration"),
              U(
                choice(
                  U(
                    sequence(
                      lookahead(.init(amount: 2)),
                      "IdentDecl",
                      U(
                        optional(
                          "<IN>",
                          U(
                            action { state in
                              let declaration = getHeir(state, 2)
                              return declaration.heirs.count > 1
                                ? "declared symbol with arguments before \\in at \(formatLocation(state, declaration.first, declaration.last))"
                                : nil
                            }),
                          expect("Expression"),
                          "Expression")))),
                  "SomeFixDecl")))),
          U(
            sequence(
              lookahead(.init(amount: 2)),
              U(optional("<NEW>")),
              "<VARIABLE>",
              expect("Identifier"),
              "Identifier")),
          U(
            sequence(
              lookahead(.init(amount: 2)),
              U(optional("<NEW>")),
              U(choice("<STATE>", "<ACTION>", "<TEMPORAL>")),
              expect("Declaration"),
              U(choice("IdentDecl", "SomeFixDecl")))))),
    ])

  table["MaybeBound"] = production(
    "Domain binding",
    [
      U(optional("<IN>", expect("Expression"), "Expression"))
    ])

  table["Theorem"] = production(
    "Theorem",
    [
      expect("THEOREM, PROPOSITION"),
      U(choice("<THEOREM>", "<PROPOSITION>")),
      expect("Identifier, Assume-Prove or Expression"),
      U(optional(lookahead(.init(amount: 2)), "Identifier", expect("=="), "<DEF>")),
      U(voidAction(belchDef)),
      U(
        choice(
          U(
            sequence(
              lookahead(.init(amount: 3)),
              lookahead(.init(semantic: isNextKind("ASSUME", "BOXASSUME"))),
              "AssumeProve")),
          "Expression")),
      U(optional(lookahead(.init(semantic: beginsProof)), "Proof")),
    ])

  table["Proof"] = production(
    "Proof",
    [
      U(
        voidAction { state in
          state.proofLevels.append(-1)
        }),
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(semantic: { state in
                  isNextKind("BY")(state) || getToken(state, 2).kind == getKind("BY")
                })),
              "UseOrHideOrBy")),
          U(
            sequence(
              lookahead(.init(amount: 2)), U(optional("<PROOF>")),
              U(choice("<OBVIOUS>", "<OMITTED>")))),
          U(
            sequence(
              U(optional(lookahead(.init(amount: 2)), "<PROOF>")),
              U(
                zeroOrMore(
                  lookahead(
                    .init(semantic: { state in getToken(state, 2).kind != getKind("QED") })),
                  "Step",
                  expect("a proof step"))),
              "QEDStep")))),
      U(
        voidAction { state in
          state.proofLevels.removeLast()
        }),
    ])

  table["UseOrHideOrBy"] = production(
    "UseOrHideOrBy",
    [
      U(
        choice(
          U(
            sequence(
              U(optional("<PROOF>")), "<BY>", U(setTerminalProof(true)), U(optional("<ONLY>")))),
          U(sequence("<USE>", U(setTerminalProof(false)), U(optional("<ONLY>")))),
          U(sequence("<HIDE>", U(setTerminalProof(false)))))),
      expect("an expression, `MODULE' or `DEF'"),
      U(
        optional(
          U(getUseItem()),
          U(
            zeroOrMore(
              "<COMMA>",
              expect("MODULE or expression"),
              U(getUseItem()),
              U(
                voidAction { state in
                  state.expecting =
                    state.isTerminalProof ? "comma, DEF, or [.]" : "comma, DEF, or proof step"
                }))))),
      U(
        optional(
          "<DF>",
          expect("MODULE or expression"),
          U(getUseItem()),
          U(
            zeroOrMore(
              "<COMMA>",
              expect("MODULE or expression"),
              U(getUseItem()),
              U(
                voidAction { state in
                  state.expecting = state.isTerminalProof ? "comma or [.]" : "comma or proof step"
                }))))),
      U(
        voidAction { state in
          if state.isTerminalProof { state.expecting = "[.]" }
        }),
    ])

  table["QEDStep"] = production(
    "QED step",
    [
      expect("Step number"),
      U(stepStart),
      U(checkStepLevel("QED step's number has bad level.")),
      expect("QED"),
      "<QED>",
      U(optional(lookahead(.init(semantic: beginsProof)), "Proof")),
    ])

  table["Step"] = production(
    "Step",
    [
      expect("Step number"),
      U(stepStart),
      U(checkStepLevel("step's number has bad level.")),
      expect("proof step"),
      U(
        choice(
          U(sequence(lookahead(.init(semantic: isNextKind("USE", "HIDE"))), "UseOrHideOrBy")),
          U(sequence(lookahead(.init(semantic: isNextKind("INSTANCE"))), "Instantiation")),
          U(sequence(lookahead(.init(semantic: isNextKind("DEFBREAK", "DEFINE"))), "DefStep")),
          "HaveStep",
          "TakeStep",
          "WitnessStep",
          "PickStep",
          "CaseStep",
          "AssertStep")),
      U(
        optional(
          lookahead(.init(semantic: beginsProof)),
          U(
            action { state in
              let step = getHeir(state, 1)
              return ["PickStep", "CaseStep", "AssertStep"].contains(step.kind)
                ? nil
                : "\(formatLocation(state, step.first, step.last)): proof of step that does not take a proof."
            }),
          "Proof")),
    ])

  table["DefStep"] = production(
    "DefStep",
    [
      U(optional("<DEFINE>")),
      U(oneOrMore(lookahead(.init(amount: 2)), "OperatorOrFunctionDefinition")),
    ])

  table["HaveStep"] = production("HaveStep", ["<HAVE>", expect("expression"), "Expression"])

  table["TakeStep"] = production(
    "TakeStep",
    [
      "<TAKE>",
      expect("identifier"),
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(expansion: [
                  U(
                    choice(
                      U(
                        sequence(
                          "<IDENTIFIER>", U(zeroOrMore("<COMMA>", "<IDENTIFIER>")), "<IN>")),
                      "<LAB>"))
                ])),
              "QuantBound",
              expect("comma or step"),
              U(
                zeroOrMore(
                  "<COMMA>",
                  expect("identifier or tuple of identifiers"),
                  "QuantBound",
                  expect("comma or proof step"))))),
          U(
            sequence(
              "Identifier",
              expect("comma or proof step"),
              U(
                zeroOrMore(
                  "<COMMA>", expect("identifier"), "Identifier", expect("comma or proof step"))))))),
    ])

  table["WitnessStep"] = production(
    "WitnessStep",
    [
      "<WITNESS>",
      expect("expression"),
      "Expression",
      U(zeroOrMore("<COMMA>", expect("expression"), "Expression", expect("comma or colon"))),
    ])

  table["PickStep"] = production(
    "PickStep",
    [
      "<PICK>",
      expect("identifier"),
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(expansion: [
                  "<IDENTIFIER>", U(zeroOrMore("<COMMA>", "<IDENTIFIER>")), "<COLON>",
                ])),
              "Identifier",
              expect("comma, or colon"),
              U(zeroOrMore("<COMMA>", expect("identifier"), "Identifier", expect("comma or colon")))
            )),
          U(
            sequence(
              "QuantBound",
              expect("comma or colon"),
              U(
                zeroOrMore(
                  "<COMMA>",
                  expect("identifier or tuple of identifiers"),
                  "QuantBound",
                  expect("comma or colon"))))))),
      "<COLON>",
      expect("expression"),
      "Expression",
    ])

  table["CaseStep"] = production("CaseStep", ["<CASE>", expect("expression"), "Expression"])

  table["AssertStep"] = production(
    "AssertStep",
    [
      U(optional("<SUFFICES>", expect("expression or ASSUME/PROVE"))),
      U(
        choice(
          "Expression",
          U(sequence(lookahead(.init(semantic: isNextKind("ASSUME", "BOXASSUME"))), "AssumeProve")))
      ),
    ])

  table["ParenthesesExpression"] = production(
    nil,
    [
      U(choice("ParenExpr", "BraceCases", "SBracketCases", "TupleOrAction", "FairnessExpr"))
    ])

  table["OpenExpression"] = production(
    nil,
    [
      U(choice("SomeQuant", "SomeTQuant", "IfThenElse", "Case", "LetIn", "UnboundOrBoundChoose"))
    ])

  table["String"] = production("String", ["<STRING_LITERAL>"])

  table["Number"] = production(
    nil,
    [
      "<NUMBER_LITERAL>",
      U(optional(lookahead(.init(amount: 2)), "<DOT>", "<NUMBER_LITERAL>")),
    ])

  table["OpArgs"] = production(
    "Optional Arguments",
    [
      "<LBR>",
      "OpOrExpr",
      U(zeroOrMore("<COMMA>", "OpOrExpr")),
      "<RBR>",
    ])

  table["OpOrExpr"] = production(
    nil,
    [
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(
                  amount: 2,
                  expansion: [
                    U(choice(U(nonexpPrefixOperator), U(infixOperator), U(postfixOperator))),
                    U(
                      tokens(
                        [
                          "COMMA", "RBR", "DEFBREAK", "LOCAL", "INSTANCE", "THEOREM", "PROPOSITION",
                          "ASSUME", "END_MODULE", "SEPARATOR", "_BM0", "ASSUMPTION", "CONSTANT",
                          "VARIABLE", "RECURSIVE",
                        ].map(getKind))),
                  ],
                  semantic: isAboveCurrentSemantic)),
              U(
                choice(
                  "NonExpPrefixOp",
                  U(
                    sequence(
                      "InfixOp",
                      U(
                        action { state in
                          state.token.image == "\\X" || state.token.image == "\\times"
                            ? "\(formatLocation(state, state.token)): \\X may not be used as an infix operator."
                            : nil
                        }))),
                  "PostfixOp")))),
          U(
            sequence(
              lookahead(.init(expansion: ["<LAMBDA>"], semantic: isAboveCurrentSemantic)), "Lambda")
          ),
          "Expression"))
    ],
    { frame, _ in
      frame.node = frame.heirs[0]
      return nil
    }
  )

  table["ParenExpr"] = production(nil, ["<LBR>", "Expression", "<RBR>"])

  table["SomeQuant"] = production(
    "Quantified form",
    [
      U(choice("<EXISTS>", "<FORALL>")),
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(expansion: [
                  "<IDENTIFIER>", U(zeroOrMore("<COMMA>", "<IDENTIFIER>")), "<COLON>",
                ])),
              "Identifier",
              U(zeroOrMore("<COMMA>", "Identifier")))),
          U(sequence("QuantBound", U(zeroOrMore("<COMMA>", "QuantBound")))))),
      "<COLON>",
      "Expression",
    ])

  table["SomeTQuant"] = production(
    "Bound Quantified Expression",
    [
      U(choice("<T_EXISTS>", "<T_FORALL>")),
      "Identifier",
      U(zeroOrMore("<COMMA>", "Identifier")),
      "<COLON>",
      "Expression",
    ])

  table["QuantBound"] = production(
    "Quant Bound",
    [
      U(
        choice(
          "IdentifierTuple",
          U(
            sequence(
              "Identifier",
              U(zeroOrMore("<COMMA>", "Identifier", expect(", or \\in"))))))),
      "<IN>",
      "Expression",
    ])

  table["BraceCases"] = production(
    "Some { } form",
    [
      "<LBC>",
      U(
        optional(
          U(
            choice(
              U(
                sequence(
                  lookahead(.init(semantic: matchBraceFcnConst)),
                  U(choice("IdentifierTuple", "Identifier")),
                  expect("\\in"),
                  "<IN>",
                  "Expression",
                  expect("':', ',' or '}'"),
                  U(
                    optional(
                      U(
                        choice(
                          U(sequence("<COLON>", "Expression")),
                          U(oneOrMore("<COMMA>", "Expression"))
                        ))))
                )),
              U(
                sequence(
                  lookahead(
                    .init(expansion: [U(choice("IdentifierTuple", "<IDENTIFIER>")), "<COMMA>"])),
                  "Expression",
                  U(zeroOrMore("<COMMA>", "Expression"))
                )),
              U(
                sequence(
                  lookahead(
                    .init(expansion: [U(choice("IdentifierTuple", "<IDENTIFIER>")), "<COLON>"])),
                  "Expression",
                  "<COLON>",
                  "QuantBound",
                  U(zeroOrMore("<COMMA>", "QuantBound"))
                )),
              U(
                sequence(
                  "Expression",
                  U(
                    optional(
                      U(
                        choice(
                          U(
                            sequence(
                              "<COLON>",
                              U(
                                action { state in
                                  let expression = getHeir(state, 2)
                                  return expression.kind == "InfixExpr"
                                    && expression.heirs[1].first.image == "\\in"
                                    ? "Form {a \\in b : c \\in d }, at line \(state.token.beginLine), is not allowed"
                                    : nil
                                }),
                              "QuantBound",
                              U(zeroOrMore("<COMMA>", "QuantBound"))
                            )),
                          U(oneOrMore("<COMMA>", "Expression"))
                        ))))
                ))
            )))),
      "<RBC>",
    ])

  table["SBracketCases"] = production(
    "Some [] Form",
    [
      "<LSB>",
      U(
        choice(
          U(
            sequence(
              lookahead(.init(semantic: matchFcnConst)),
              "QuantBound",
              U(zeroOrMore("<COMMA>", "QuantBound")),
              "<MAPTO>",
              "Expression",
              "<RSB>"
            )),
          U(
            sequence(
              lookahead(.init(expansion: ["<IDENTIFIER>", "<MAPTO>"])),
              "FieldVal",
              U(zeroOrMore("<COMMA>", "FieldVal")),
              "<RSB>"
            )),
          U(
            sequence(
              lookahead(
                .init(semantic: { state in
                  getToken(state, 2).kind == getKind("MAPTO")
                    && fieldNameKinds.contains(getToken(state, 1).kind)
                })),
              U(
                voidAction { state in
                  getToken(state, 1).kind = identifierKind
                }),
              "FieldVal",
              U(zeroOrMore("<COMMA>", "FieldVal")),
              "<RSB>"
            )),
          U(
            sequence(
              lookahead(.init(expansion: ["<IDENTIFIER>", "<COLON>"])),
              "FieldSet",
              U(zeroOrMore("<COMMA>", "FieldSet")),
              "<RSB>"
            )),
          U(
            sequence(
              "Expression",
              U(
                choice(
                  U(
                    sequence(
                      U(zeroOrMore("<COMMA>", "Expression")),
                      "<RSB>",
                      U(
                        voidAction { state in
                          let frame = state.frames[state.frames.count - 1]
                          frame.node = createNode("FcnAppl", frame.heirs)
                          state.lastOperator = SanyParseErrorTables.fcnOperator
                        })
                    )),
                  U(sequence("<ARROW>", "Expression", "<RSB>")),
                  U(
                    sequence(
                      "<EXCEPT>", "ExceptSpec", U(zeroOrMore("<COMMA>", "ExceptSpec")), "<RSB>")),
                  U(sequence("<ARSB>", "ReducedExpression"))
                ))
            ))
        )),
    ])

  table["FieldVal"] = production("Field Value", ["Identifier", "<MAPTO>", "Expression"])
  table["FieldSet"] = production("Field Set", ["Identifier", "<COLON>", "Expression"])

  table["ExceptSpec"] = production(
    "Except Spec",
    [
      "<BANG>",
      U(oneOrMore("ExceptComponent", expect("= or ,"))),
      "<EQUALS>",
      "Expression",
    ])

  table["ExceptComponent"] = production(
    "Except Component",
    [
      U(
        choice(
          U(
            sequence(
              "<DOT>", U(voidAction(setFieldName)), "ExprIdentifier", U(action(rejectAtField)))),
          U(sequence("<LSB>", "Expression", U(zeroOrMore("<COMMA>", "Expression")), "<RSB>"))))
    ])

  table["TupleOrAction"] = production(
    "Some << -- >> or >>_ Form",
    [
      "<LAB>",
      U(optional("Expression", U(zeroOrMore("<COMMA>", "Expression")))),
      U(choice("<RAB>", U(sequence("<ARAB>", "ReducedExpression")))),
    ])

  table["NoOpExtension"] = production(
    nil,
    [
      "ExprIdentifier",
      U(optional(lookahead(.init(amount: 2)), "OpArgs")),
      U(
        choice(
          U(sequence("<BANG>", "NoOpExtension")),
          U(
            voidAction { state in
              state.fairnessHook = state.frames.last?.heirs.first(where: { $0.kind == "OpArgs" })
            }))),
    ])

  table["ReducedExpression"] = production(
    "restricted form of expression",
    [
      U(choice("NoOpExtension", "ParenExpr", "BraceCases", "SBracketCases", "TupleOrAction"))
    ])

  table["FairnessExpr"] = production(
    "Fairness Expression",
    [
      U(
        voidAction { state in
          state.fairnessHook = nil
          state.isFairnessParenthesized.append(false)
        }),
      U(choice("<WF>", "<SF>")),
      "ReducedExpression",
      U(
        optional(
          lookahead(.init(amount: 2)),
          "<LBR>",
          "Expression",
          "<RBR>",
          U(
            voidAction { state in
              state.isFairnessParenthesized[state.isFairnessParenthesized.count - 1] = true
            }))),
    ],
    { frame, state in
      let token = frame.heirs[0].first
      if state.isFairnessParenthesized.popLast() == true { return nil }
      guard let hook = state.fairnessHook else {
        return
          "Ill-structured fairness expression at line \(token.beginLine), column \(token.beginColumn)"
      }
      if hook.heirs.count != 3 {
        state.pushedErrors.append(
          "Error in fairness expression at \(token.beginLine): \(token.beginColumn)\n")
      }
      return nil
    }
  )

  table["IfThenElse"] = production(
    "IF THEN ELSE",
    [
      "<IF>", "Expression", "<THEN>", "Expression", "<ELSE>", "Expression",
    ])

  table["Case"] = production(
    "CASE Expression",
    [
      "<CASE>",
      "CaseArm",
      U(
        zeroOrMore(
          lookahead(
            .init(semantic: { state in
              isCaseSeparator(state) && getToken(state, 2).kind != getKind("OTHER")
            })),
          "<CASESEP>",
          "CaseArm")),
      U(optional(lookahead(.init(semantic: isCaseSeparator)), "<CASESEP>", "OtherArm")),
    ])

  table["CaseArm"] = production("Case Arm", ["Expression", "<ARROW>", "Expression"])
  table["OtherArm"] = production("Case Other Arm", ["<OTHER>", "<ARROW>", "Expression"])
  table["LetIn"] = production(
    "Case Other Arm", ["<LET>", "LetDefinitions", "<LETIN>", "Expression"])

  table["LetDefinitions"] = production(
    "Let Definitions",
    [
      U(oneOrMore(U(choice("OperatorOrFunctionDefinition", "Recursive"))))
    ])

  table["Junctions"] = production(
    "AND-OR Junction",
    [
      U(
        voidAction { state in
          let token = getToken(state, 1)
          state.junctions.append(SanyJunction(kind: token.kind, column: token.beginColumn))
        }),
      U(
        choice(
          U(sequence([lookahead(.init(expansion: ["<OR>"]))] + getJunctionList())),
          U(sequence([lookahead(.init(expansion: ["<AND>"]))] + getJunctionList())))),
      U(
        voidAction { state in
          state.junctions.removeLast()
        }),
    ])

  table["JuncItem"] = production(
    "Junction Item",
    [U(choice("<OR>", "<AND>")), "Expression"],
    { frame, state in
      guard let item = getMisindentedNode(state, frame.heirs[1]) else { return nil }
      return
        "Item at \(formatLocation(state, item.first, item.last)) is not properly indented inside conjunction or  disjunction list item at \(formatLocation(state, frame.heirs[0].first, frame.heirs[1].last))"
    }
  )

  table["UnboundOrBoundChoose"] = production(
    "(Un)Bounded Choose",
    [
      "<CHOOSE>",
      U(choice("Identifier", "IdentifierTuple")),
      "MaybeBound",
      "<COLON>",
      "Expression",
    ])

  table["Lambda"] = production(
    "Lambda",
    [
      "<LAMBDA>",
      expect("Identifier"),
      "Identifier",
      expect("`,' or `:'"),
      U(zeroOrMore("<COMMA>", expect("Identifier"), "Identifier", expect("`,' or `:'"))),
      "<COLON>",
      expect("Expression"),
      "Expression",
    ])

  table["Expression"] = production(
    "Expression",
    [
      U(
        voidAction { state in
          state.operatorStacks.append(SanyStack())
        }),
      U(getPrefixOperators()),
      U(getOperand()),
    ],
    { frame, state in
      let stack = getOperatorStack(state)
      stack.elements.append(
        SanyStackElement(node: frame.heirs[0], op: SanyParseErrorTables.voidOperator))
      let message = reduceStack(state)
      frame.node = stack.elements[0].node
      state.operatorStacks.removeLast()
      return message
    }
  )

  table["ExtendableExpr"] = production(
    "ExtendableExpr",
    [
      U(
        choice(
          U(
            sequence(
              lookahead(
                .init(
                  expansion: [U(choice("<AND>", "<OR>"))],
                  semantic: { state in
                    guard let top = state.operatorStacks.last?.elements.last else { return true }
                    return top.op != nil && top.op!.fix != .postfix
                  })),
              "Junctions")),
          "ParenthesesExpression",
          "PrimitiveExp")),
      U(pushOperand),
      U(
        zeroOrMore(
          U(
            choice(
              U(
                sequence(
                  lookahead(.init(expansion: ["PostfixOp"], semantic: isAboveCurrentSemantic)),
                  "PostfixOp",
                  U(pushOperator))),
              U(
                sequence(
                  lookahead(.init(expansion: ["<DOT>"], semantic: isAboveCurrentSemantic)),
                  "<DOT>",
                  U(voidAction(setFieldName)),
                  lookahead(.init(semantic: isAboveCurrentSemantic)),
                  "ExprIdentifier",
                  U(action(rejectAtField)),
                  U(
                    voidAction { state in
                      let stack = getOperatorStack(state)
                      let count = stack.elements.count
                      if stack.elements[count - 1].op != nil {
                        reducePostfix(&stack.elements, count)
                      }
                      let last = stack.elements.count - 1
                      stack.elements[last] = SanyStackElement(
                        node: createNode(
                          "RecordComponent",
                          [stack.elements[last].node, getHeir(state, 2), getHeir(state, 1)]),
                        op: nil)
                    }))),
              U(
                sequence(
                  lookahead(.init(expansion: ["<LSB>"], semantic: isAboveCurrentSemantic)),
                  expect("function argument"),
                  "SBracketCases",
                  U(pushOnStack { node in node.kind == "FcnAppl" }))))))),
      U(
        optional(
          U(
            choice(
              U(
                sequence(
                  lookahead(.init(expansion: ["InfixOp"], semantic: isAboveCurrentSemantic)),
                  "InfixOp",
                  U(pushOperator),
                  U(getPrefixOperators()),
                  U(getOperand()))),
              U(
                sequence(
                  lookahead(.init(expansion: ["<COLONCOLON>"], semantic: isAboveCurrentSemantic)),
                  "<COLONCOLON>",
                  U(
                    action { state in
                      let stack = getOperatorStack(state)
                      let label = stack.elements[stack.elements.count - 1].node
                      if !isLabel(label) {
                        return
                          "`::' at \(formatLocation(state, state.token)) does not follow a label."
                      }
                      stack.elements.removeLast()
                      return rejectAtLabel(state, label)
                    }),
                  "Expression",
                  U(
                    action { state in
                      let stack = getOperatorStack(state)
                      let labeled = getHeir(state, 1)
                      let op = stack.elements.last?.op
                      if labeled.kind == "InfixExpr" || labeled.kind == "PostfixExpr",
                        let op, let lastOperator = state.lastOperator, !isLooser(op, lastOperator)
                      {
                        let label = getHeir(state, 3)
                        return
                          "Removing label at \(formatLocation(state, label.first, label.last)) would change expression parsing."
                      }
                      stack.elements.append(
                        SanyStackElement(
                          node: createNode(
                            "Label", [getHeir(state, 3), getHeir(state, 2), labeled]), op: nil))
                      return nil
                    }))))))),
    ])

  table["PrimitiveExp"] = production(
    "Primitive expression",
    [
      U(
        choice(
          U(
            sequence(
              lookahead(.init(expansion: ["String"], semantic: isAboveCurrentSemantic)), "String")),
          U(
            sequence(
              lookahead(.init(expansion: ["<NUMBER_LITERAL>"], semantic: isAboveCurrentSemantic)),
              "Number")),
          U(
            sequence(
              U(
                choice(
                  "ExprIdentifier",
                  U(
                    sequence(
                      U(choice("<ProofStepLexeme>", "<ProofImplicitStepLexeme>")),
                      U(
                        action { state in
                          if getProofLevel(state) < 0 && state.proofLevels.count <= 1 {
                            return
                              "\(formatLocation(state, state.token)): Step number used outside proof."
                          }
                          let units = Array(state.token.image.utf16)
                          return units.count > 1 && units[1] == 0x2b
                            ? "\(formatLocation(state, state.token)): <+> step number used in an expression."
                            : nil
                        }))),
                  "InfixOp",
                  "PostfixOp",
                  U(sequence(lookahead(.init(expansion: ["<op_76>"])), "NonExpPrefixOp")))),
              U(optional(lookahead(.init(amount: 2)), "OpArgs")),
              U(zeroOrMore("BangExt"))))))
    ],
    { frame, _ in
      let heirs = frame.heirs
      let head = heirs[0]
      if head.kind == "String" || head.kind == "Number" {
        frame.node = head
        return nil
      }
      let opArgs: SanySyntaxNode? =
        heirs.count > 1 && heirs[1].kind == "OpArgs" ? heirs[1] : nil
      let bangs = Array(heirs.dropFirst(opArgs == nil ? 1 : 2))
      if bangs.isEmpty {
        let generalId = createNode("GeneralId", [head])
        frame.node =
          opArgs == nil ? generalId : createNode("OpApplication", [generalId, opArgs!])
        return nil
      }
      var elements: [SanySyntaxNode] = [
        createNode(
          "IdPrefixElement",
          opArgs == nil ? [head, bangs[0].heirs[0]] : [head, opArgs!, bangs[0].heirs[0]])
      ]
      for index in 0..<(bangs.count - 1) {
        elements.append(
          createNode(
            "IdPrefixElement",
            Array(bangs[index].heirs.dropFirst()) + [bangs[index + 1].heirs[0]]))
      }
      let last = bangs[bangs.count - 1].heirs
      let generalId = createNode("GeneralId", [createNode("IdPrefix", elements), last[1]])
      frame.node =
        last.count == 2 ? generalId : createNode("OpApplication", [generalId, last[2]])
      return nil
    }
  )

  table["BangExt"] = production(
    "Bang Extension",
    [
      "<BANG>",
      U(
        choice(
          U(
            sequence(
              U(
                choice(
                  U(
                    sequence(
                      lookahead(
                        .init(
                          expansion: ["Identifier"],
                          semantic: { state in
                            getToken(state, 1).image != "@"
                          })),
                      "Identifier")),
                  "NonExpPrefixOp",
                  "InfixOp",
                  "PostfixOp")),
              U(optional(lookahead(.init(amount: 2)), "OpArgs")))),
          "OpArgs",
          "StructOp")),
    ])

  table["StructOp"] = production(
    "StructOp",
    [
      expect("`<<' , `>>' , `:' , `@' , or number"),
      U(
        choice(
          "<LAB>", "<RAB>", "<COLON>", "Number",
          U(
            sequence(
              lookahead(.init(semantic: { state in getToken(state, 1).image == "@" })),
              "<IDENTIFIER>")))),
    ],
    { frame, state in
      let number = frame.heirs[0]
      return number.kind == "Number" && number.heirs.count > 1
        ? "Illegal structural term at \(formatLocation(state, number.first, number.last))" : nil
    }
  )

  table["OpenStart"] = production(
    nil,
    [
      U(
        choice(
          "<CASE>", "<CHOOSE>", "<EXISTS>", "<FORALL>", "<IF>", "<LET>", "<T_EXISTS>", "<T_FORALL>")
      )
    ])

  analyzeProductions(table)
  return table
}

private let productionsTable = buildProductions()

private func sequenceUnits(_ unit: SanyUnit) -> [SanyUnit] {
  if case .sequence(let units) = unit.kind { return units }
  return [unit]
}

private func computeAnalysis(
  _ unit: SanyUnit, _ table: [String: SanyProduction]
) -> SanyAnalysis {
  switch unit.kind {
  case .tokens(let kinds):
    return SanyAnalysis(first: kinds, isNullable: false, hasSemanticStart: false)
  case .call(let name):
    guard let production = table[name] else {
      preconditionFailure("Sany production \(name) has no definition")
    }
    return production.body.requireAnalysis()
  case .lookahead(_, _, let semantic):
    return SanyAnalysis(first: [], isNullable: true, hasSemanticStart: semantic != nil)
  case .action:
    return SanyAnalysis(first: [], isNullable: true, hasSemanticStart: false)
  case .sequence(let units):
    var first: Set<Int> = []
    var nullable = true
    var hasSemanticStart = false
    if let head = units.first, case .lookahead(_, _, let semantic) = head.kind {
      hasSemanticStart = semantic != nil
    }
    for (index, inner) in units.enumerated() {
      if index == 0, case .lookahead = inner.kind { continue }
      let innerAnalysis = inner.requireAnalysis()
      first.formUnion(innerAnalysis.first)
      hasSemanticStart = hasSemanticStart || innerAnalysis.hasSemanticStart
      if !innerAnalysis.isNullable {
        nullable = false
        break
      }
    }
    return SanyAnalysis(
      first: first, isNullable: nullable, hasSemanticStart: hasSemanticStart)
  case .choice(let alternatives):
    var first: Set<Int> = []
    var nullable = false
    var hasSemanticStart = false
    for alternative in alternatives {
      let analysis = alternative.requireAnalysis()
      first.formUnion(analysis.first)
      nullable = nullable || analysis.isNullable
      hasSemanticStart = hasSemanticStart || analysis.hasSemanticStart
    }
    return SanyAnalysis(
      first: first, isNullable: nullable, hasSemanticStart: hasSemanticStart)
  case .repeatUnit(let type, let body):
    let analysis = body.requireAnalysis()
    return SanyAnalysis(
      first: analysis.first, isNullable: analysis.isNullable || type != "oneOrMore",
      hasSemanticStart: analysis.hasSemanticStart)
  }
}

private func analyzeProductions(_ table: [String: SanyProduction]) {
  var units: [SanyUnit] = []
  var seen = Set<ObjectIdentifier>()
  func collect(_ unit: SanyUnit) {
    guard seen.insert(ObjectIdentifier(unit)).inserted else { return }
    units.append(unit)
    switch unit.kind {
    case .tokens, .action:
      break
    case .call(let name):
      guard let production = table[name] else {
        preconditionFailure("Sany production \(name) has no definition")
      }
      collect(production.body)
    case .sequence(let inner), .choice(let inner):
      inner.forEach(collect)
    case .repeatUnit(_, let body):
      collect(body)
    case .lookahead(_, let expansion, _):
      if let expansion { collect(expansion) }
    }
  }
  for production in table.values {
    collect(production.body)
  }
  for unit in units {
    let analysis: SanyAnalysis
    switch unit.kind {
    case .tokens(let kinds):
      analysis = SanyAnalysis(first: kinds, isNullable: false, hasSemanticStart: false)
    case .lookahead(_, _, let semantic):
      analysis = SanyAnalysis(first: [], isNullable: true, hasSemanticStart: semantic != nil)
    default:
      analysis = SanyAnalysis(first: [], isNullable: true, hasSemanticStart: false)
    }
    unit.analysis = analysis
  }
  while true {
    var changed = false
    for unit in units {
      let analysis = computeAnalysis(unit, table)
      if unit.analysis != analysis {
        unit.analysis = analysis
        changed = true
      }
    }
    if !changed { break }
  }
}

private func evaluateSemantic(_ state: SanyParserState, _ semantic: SanyPredicate) -> Bool {
  state.isLookingAhead = true
  let isPassed = semantic(state)
  state.isLookingAhead = false
  return isPassed
}

private func scanToken(_ state: SanyParserState, _ kinds: Set<Int>) -> SanyScanResult {
  if state.scanPosition === state.lastPosition {
    state.remaining -= 1
    state.lastPosition = getNext(state, state.scanPosition)
  }
  state.scanPosition = getNext(state, state.scanPosition)
  if state.isRescanning {
    var position = 0
    var token: SanyToken? = state.token
    while let current = token, current !== state.scanPosition {
      position += 1
      token = current.next
    }
    if token != nil && position < 100 {
      state.farthestRescan = max(state.farthestRescan, position)
    }
  }
  if !kinds.contains(state.scanPosition.kind) { return .failed }
  return state.remaining == 0 && state.scanPosition === state.lastPosition ? .done : .matched
}

private func scan(_ state: SanyParserState, _ unit: SanyUnit) -> SanyScanResult {
  switch unit.kind {
  case .tokens(let kinds):
    return scanToken(state, kinds)
  case .call(let name):
    return scan(state, productionsTable[name]!.body)
  case .action:
    return .matched
  case .lookahead(_, _, let semantic):
    if let semantic {
      return evaluateSemantic(state, semantic) ? .matched : .failed
    }
    return .matched
  case .sequence(let units):
    for (index, inner) in units.enumerated() {
      if index == 0, case .lookahead = inner.kind { continue }
      let result = scan(state, inner)
      if result != .matched { return result }
    }
    return .matched
  case .choice(let alternatives):
    let start = state.scanPosition
    for alternative in alternatives {
      let head = sequenceUnits(alternative).first
      var isPassed = true
      if let head, case .lookahead(_, _, let semantic) = head.kind, let semantic {
        isPassed = evaluateSemantic(state, semantic)
      }
      let result = isPassed ? scan(state, alternative) : .failed
      if result != .failed { return result }
      state.scanPosition = start
    }
    return .failed
  case .repeatUnit(let type, let body):
    let start = state.scanPosition
    let first = scan(state, body)
    if first == .failed {
      state.scanPosition = start
      return type == "oneOrMore" ? .failed : .matched
    }
    if first == .done || type == "optional" { return first }
    while true {
      let iterationStart = state.scanPosition
      let result = scan(state, body)
      if result == .done { return result }
      if result == .failed {
        state.scanPosition = iterationStart
        return .matched
      }
    }
  }
}

private func scanAhead(_ state: SanyParserState, _ amount: Int, _ expansion: SanyUnit) -> Bool {
  state.remaining = amount
  state.scanPosition = state.token
  state.lastPosition = state.token
  let isMatched = scan(state, expansion) != .failed
  let call = SanyLookaheadCall(
    generation: state.generation + amount - state.remaining, first: state.token, amount: amount)
  var entry = state.calls.first { $0.expansion === expansion }
  if entry == nil {
    let created = SanyCallEntry(expansion: expansion, chain: [])
    state.calls.append(created)
    entry = created
  }
  let chain = entry!
  if let staleIndex = chain.chain.firstIndex(where: { $0.generation <= state.generation }) {
    chain.chain[staleIndex] = call
  } else {
    chain.chain.append(call)
  }
  return isMatched
}

private func decide(_ state: SanyParserState, _ alternatives: [SanyUnit]) -> Int {
  alternatives.firstIndex { alternative in
    let units = sequenceUnits(alternative)
    let head = units.first
    var explicitAmount: Int?
    var explicitExpansion: SanyUnit?
    var explicitSemantic: SanyPredicate?
    if let head, case .lookahead(let amount, let expansion, let semantic) = head.kind {
      explicitAmount = amount
      explicitExpansion = expansion
      explicitSemantic = semantic
    }
    let amount = explicitAmount ?? 1
    let expansion = explicitExpansion ?? alternative
    let semantic = explicitSemantic
    let expansionAnalysis = expansion.requireAnalysis()
    if amount == 0 || expansionAnalysis.isNullable {
      return semantic == nil || semantic!(state)
    }
    if amount == 1 && semantic == nil && !expansionAnalysis.hasSemanticStart {
      if expansionAnalysis.first.contains(getToken(state, 1).kind) { return true }
      state.failedSwitchGeneration = state.generation
      return false
    }
    return scanAhead(state, amount, expansion) && (semantic == nil || semantic!(state))
  } ?? -1
}

private func getEncountered(_ state: SanyParserState) -> String {
  state.isRescanning = true
  for entry in state.calls {
    for call in entry.chain.filter({ $0.generation > state.generation }) {
      state.remaining = call.amount
      state.scanPosition = call.first
      state.lastPosition = call.first
      if scan(state, entry.expansion) == .done { break }
    }
  }
  state.isRescanning = false
  let length = max(
    state.failedSwitchGeneration == state.generation ? 1 : 0,
    state.farthestRescan)
  var images: [String] = []
  let next = getNext(state, state.token)
  var token = next
  for index in 0..<length {
    if token.kind == endOfFileKind {
      images.append("<EOF>")
      break
    }
    images.append(token.image)
    if index < length - 1 { token = getNext(state, token) }
  }
  return
    "Encountered \"\(images.joined(separator: " "))\" at line \(next.beginLine), column \(next.beginColumn) and token \"\(escapeLexeme(state.token.image))\" "
}

@discardableResult
private func recordParseException(_ state: SanyParserState, _ message: String? = nil) -> Bool {
  let expecting = state.expecting == "" ? "" : "Was expecting \"\(state.expecting)\"\n"
  let stack = state.messages.suffix(5).reversed().map { entry in
    "\(entry.name) starting at line \(entry.token.beginLine), column \(entry.token.beginColumn).\n"
  }.joined()
  state.report =
    "\(expecting)\(message ?? getEncountered(state))\n\nResidual stack trace follows:\n\(stack)"
  return false
}

private func consume(_ state: SanyParserState, _ kinds: Set<Int>) -> Bool {
  let next = getNext(state, state.token)
  if !kinds.contains(next.kind) {
    state.failedSwitchGeneration = state.generation
    return recordParseException(state)
  }
  state.token = next
  state.generation += 1
  state.frames[state.frames.count - 1].heirs.append(
    SanySyntaxNode(kind: "token", heirs: [], first: next, last: next))
  return true
}

private func parseProduction(_ state: SanyParserState, _ name: String) -> Bool {
  let innerProduction = productionsTable[name]!
  if let message = innerProduction.message {
    state.messages.append(SanyStackMessage(name: message, token: getToken(state, 1)))
    state.expecting = ""
  }
  let frame = SanyFrame()
  state.frames.append(frame)
  if !parse(state, innerProduction.body) { return false }
  state.frames.removeLast()
  if innerProduction.message != nil {
    state.messages.removeLast()
    state.expecting = ""
  }
  if let exit = innerProduction.exit, let message = exit(frame, state) {
    return recordParseException(state, message)
  }
  let node =
    frame.node ?? (frame.heirs.isEmpty ? nil : createNode(name, frame.heirs))
  if let node {
    state.frames.last?.heirs.append(node)
  }
  return true
}

private func parse(_ state: SanyParserState, _ unit: SanyUnit) -> Bool {
  switch unit.kind {
  case .tokens(let kinds):
    return consume(state, kinds)
  case .call(let name):
    return parseProduction(state, name)
  case .action(let run):
    if let message = run(state) {
      return recordParseException(state, message)
    }
    return true
  case .lookahead(_, _, let semantic):
    if let semantic {
      return semantic(state) || recordParseException(state)
    }
    return true
  case .sequence(let units):
    for (index, inner) in units.enumerated() {
      if index == 0, case .lookahead = inner.kind { continue }
      if !parse(state, inner) { return false }
    }
    return true
  case .choice(let alternatives):
    let index = decide(state, alternatives)
    return index == -1
      ? recordParseException(state) : parse(state, alternatives[index])
  case .repeatUnit(let type, let body):
    if type == "oneOrMore" && !parse(state, body) { return false }
    if type == "optional" {
      return decide(state, [body]) == -1 || parse(state, body)
    }
    while decide(state, [body]) == 0 {
      if !parse(state, body) { return false }
    }
    return true
  }
}

func getSanyParseError(_ source: String) -> String? {
  let readToken = createSanyLexer(source)
  let start = SanyToken(kind: endOfFileKind, image: "", beginLine: 0, beginColumn: 0)
  let state = SanyParserState(
    readToken: { start }, lexicalError: nil, token: start, scanPosition: start,
    lastPosition: start)
  state.readToken = { [unowned state] in
    let result = readToken()
    switch result {
    case .token(let token):
      return token
    case .error(let error):
      if state.lexicalError == nil {
        state.lexicalError =
          error.message.contains("EOF") && error.beginLine != error.endLine
          ? "Lexical {error: EOF reached, possibly open comment starting around line \(error.beginLine)"
          : error.message
      }
      return SanyToken(kind: endOfFileKind, image: "", beginLine: 0, beginColumn: 0)
    }
  }
  let isParsed = parse(state, SanyUnit(.call("CompilationUnit")))
  if let lexicalError = state.lexicalError { return lexicalError }
  var errors = state.pushedErrors
  if !isParsed, let report = state.report {
    errors.append("***Parse Error***\n\(report)")
  }
  return errors.isEmpty ? nil : errors.joined(separator: "\n")
}
