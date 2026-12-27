import Foundation

struct ProofMethod {
  var prover: String
  var timeLimitMs: Double
  var isLimitExact: Bool?
  var rlimit: Int?
  var tactic: String?
}

func getBudget(_ method: ProofMethod) -> Double {
  method.rlimit.map(Double.init) ?? method.timeLimitMs / 1000
}

let FRONTENDS: Set<String> = [
  "expandenabled", "expandcdot", "autouse", "lambdify", "enabledaxioms", "levelcomparison",
]

private let SMT_SECONDS = 5.0
private let ZENON_SECONDS = 10.0
private let ISABELLE_SECONDS = 30.0
private let LS4_SECONDS = 10.0
private let RLIMIT_BASE = 3_000_000.0
private let MAX_RLIMIT = Double(UInt32.max)

let DEFAULT_METHODS: [ProofMethod] = [
  ProofMethod(prover: "smt", timeLimitMs: SMT_SECONDS * 1000),
  ProofMethod(prover: "zenon", timeLimitMs: ZENON_SECONDS * 1000),
  ProofMethod(prover: "isabelle", timeLimitMs: ISABELLE_SECONDS * 1000, tactic: "auto"),
]

private struct KnownProver {
  let prover: String
  let seconds: Double
  let budget: String
}

private let smtProver = KnownProver(prover: "smt", seconds: SMT_SECONDS, budget: "smt")
private let z3Prover = KnownProver(prover: "z3", seconds: SMT_SECONDS, budget: "smt")
private let cvc5Prover = KnownProver(prover: "cvc5", seconds: SMT_SECONDS, budget: "time")

private let PROVERS: [String: KnownProver] = {
  var provers: [String: KnownProver] = [
    "zenon": KnownProver(prover: "zenon", seconds: ZENON_SECONDS, budget: "time"),
    "isabelle": KnownProver(prover: "isabelle", seconds: ISABELLE_SECONDS, budget: "time"),
    "yices": KnownProver(prover: "yices", seconds: 30, budget: "time"),
    "ls4": KnownProver(prover: "ls4", seconds: LS4_SECONDS, budget: "time"),
    "z3": z3Prover,
    "smt": smtProver,
    "cvc3": cvc5Prover,
    "cvc5": cvc5Prover,
    "cooper": KnownProver(prover: "cooper", seconds: .infinity, budget: "fixed"),
    "fail": KnownProver(prover: "fail", seconds: .infinity, budget: "fixed"),
    "smt2lib": smtProver,
    "smt2z3": z3Prover,
    "smt3": smtProver,
    "z33": z3Prover,
    "cvc33": cvc5Prover,
    "yices3": KnownProver(prover: "yices", seconds: SMT_SECONDS, budget: "time"),
    "verit": KnownProver(prover: "verit", seconds: SMT_SECONDS, budget: "time"),
    "zipper": KnownProver(prover: "zipper", seconds: 30, budget: "time"),
    "spass": KnownProver(prover: "spass", seconds: SMT_SECONDS, budget: "time"),
    "tptp": KnownProver(prover: "tptp", seconds: SMT_SECONDS, budget: "time"),
    "trivial": KnownProver(prover: "trivial", seconds: 0, budget: "fixed"),
  ]
  for name in FRONTENDS {
    provers[name] = KnownProver(prover: name, seconds: 0, budget: "fixed")
  }
  return provers
}()

private struct ProverLimits {
  var timeout: Double?
  var rlimit: Int?
  var tactic: String?
}

private func getProverMethod(_ known: KnownProver, _ limits: ProverLimits) -> ProofMethod {
  let seconds = known.budget == "fixed" ? known.seconds : (limits.timeout ?? known.seconds)
  var method = ProofMethod(
    prover: known.prover,
    timeLimitMs: limits.rlimit != nil ? .infinity : seconds * 1000)
  if let rlimit = limits.rlimit { method.rlimit = rlimit }
  if known.prover == "isabelle" { method.tactic = limits.tactic ?? "auto" }
  return method
}

private func methodJSONQuoted(_ text: String) -> String {
  var result = "\""
  for scalar in text.unicodeScalars {
    switch scalar.value {
    case 0x22: result += "\\\""
    case 0x5c: result += "\\\\"
    case 0x08: result += "\\b"
    case 0x0c: result += "\\f"
    case 0x0a: result += "\\n"
    case 0x0d: result += "\\r"
    case 0x09: result += "\\t"
    case 0..<0x20: result += String(format: "\\u%04x", scalar.value)
    default: result.unicodeScalars.append(scalar)
    }
  }
  return result + "\""
}

private let BUDGET_FORMS =
  "a number of seconds (wall-clock timeout), or a deterministic Z3 rlimit budget of the form \"rN\" (e.g. \"r5\")"

private let HEX_FLOAT =
  "^[\\t-\\r ]*[+-]?0x(?=\\.?[\\da-f])([\\da-f]*)\\.?([\\da-f]*)(?:p([\\t-\\r ]*[+-]?\\d+))?$"
private let DECIMAL_FLOAT = "^[\\t-\\r ]*[+-]?(?:\\d+\\.?\\d*|\\.\\d+)(?:e[+-]?\\d+)?$"
private let SPECIAL_FLOAT = "^[\\t-\\r ]*[+-]?(?:(inf(?:inity)?)|nan(?:\\([^)]*\\))?)$"

private func firstMatch(_ pattern: String, _ text: String, caseInsensitive: Bool = false)
  -> [String]?
{
  var options: NSRegularExpression.Options = []
  if caseInsensitive { options.insert(.caseInsensitive) }
  guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
  let ns = text as NSString
  guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
  else { return nil }
  return (0..<match.numberOfRanges).map { index in
    let range = match.range(at: index)
    return range.location == NSNotFound ? "" : ns.substring(with: range)
  }
}

func parseOcamlFloat(_ text: String) -> Double? {
  let digits = text.replacingOccurrences(of: "_", with: "")
  let trimmedLeading = digits.drop { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
  let sign = trimmedLeading.first == "-" ? -1.0 : 1.0
  if let hex = firstMatch(HEX_FLOAT, digits, caseInsensitive: true) {
    let mantissaText = hex[1] + hex[2]
    guard let mantissaValue = UInt64(mantissaText.isEmpty ? "0" : mantissaText, radix: 16)
    else { return nil }
    let mantissa = Double(mantissaValue)
    if mantissa == 0 { return 0 }
    let exponent = hex[3].isEmpty ? 0 : Int(hex[3].replacingOccurrences(of: " ", with: "")) ?? 0
    return sign * mantissa * pow(2, Double(exponent - 4 * hex[2].count))
  }
  if let special = firstMatch(SPECIAL_FLOAT, digits, caseInsensitive: true) {
    return special[1].isEmpty ? .nan : sign * .infinity
  }
  guard firstMatch(DECIMAL_FLOAT, digits, caseInsensitive: true) != nil else { return nil }
  return Double(digits.trimmingCharacters(in: .whitespacesAndNewlines))
}

private let OCAML_INT =
  "^([+-]?)(?:0x([\\da-f][\\da-f_]*)|0o([0-7][0-7_]*)|0b([01][01_]*)|(0u)?(\\d[\\d_]*))$"

func parseOcamlInt(_ text: String) -> Int? {
  guard let match = firstMatch(OCAML_INT, text, caseInsensitive: true) else { return nil }
  let isNegative = match[1] == "-"
  let prefixed: String
  if !match[2].isEmpty { prefixed = "0x" + match[2] }
  else if !match[3].isEmpty { prefixed = "0o" + match[3] }
  else if !match[4].isEmpty { prefixed = "0b" + match[4] }
  else { prefixed = match[6] }
  let digits = prefixed.replacingOccurrences(of: "_", with: "")
  let radix: Int
  let body: String
  if digits.hasPrefix("0x") {
    radix = 16
    body = String(digits.dropFirst(2))
  } else if digits.hasPrefix("0o") {
    radix = 8
    body = String(digits.dropFirst(2))
  } else if digits.hasPrefix("0b") {
    radix = 2
    body = String(digits.dropFirst(2))
  } else {
    radix = 10
    body = digits
  }
  guard let magnitude = UInt64(body, radix: radix) else { return nil }
  let isSigned = prefixed == match[6] && match[5].isEmpty
  let limit: UInt64 = isSigned
    ? (UInt64(1) << 62) - (isNegative ? 0 : 1)
    : (UInt64(1) << 63) - 1
  if magnitude > limit { return nil }
  return isNegative ? -Int(magnitude) : Int(magnitude)
}

private func getStringArgumentLocus(_ locus: Locus?) -> Locus? {
  guard var adjusted = locus else { return nil }
  adjusted.startColumn = max(adjusted.startColumn, adjusted.endColumn - 1)
  return adjusted
}

private func getRlimit(_ budget: String, _ locus: Locus?) throws -> Int {
  let body = String(budget.dropFirst())
  let count = parseOcamlFloat(body)
  guard let first = budget.first, first == "r" || first == "R", budget.count > 1,
    let count, count.isFinite, count > 0
  else {
    throw TlaMethodError(
      "Invalid SMT budget \(methodJSONQuoted(budget)): expected \(BUDGET_FORMS).", locus)
  }
  return max(1, Int(min(count * RLIMIT_BASE, MAX_RLIMIT)))
}

private func computeMethod(
  _ settings: [PragmaSetting], _ args: [Expr], _ use: Locus?
) throws -> ProofMethod {
  var limits = ProverLimits()
  var prover: String?
  var proverLocus: Locus?
  var argumentIndex = 0
  for setting in settings {
    var argument: Expr?
    if case .default = setting.value {
      if argumentIndex < args.count { argument = args[argumentIndex] }
      argumentIndex += 1
    }
    if setting.hint != "prover" && setting.hint != "tactic" && setting.hint != "timeout" {
      throw TlaMethodError(
        "Unknown keyword in proof method definition: \(setting.hint)", setting.location)
    }
    if case .default = setting.value, argument == nil {
      throw TlaMethodError("Some arguments are missing", use)
    }
    if setting.hint == "timeout" {
      if let argument {
        switch argument.kind {
        case .string(let value):
          limits.rlimit = try getRlimit(value, getStringArgumentLocus(argument.location))
        case .num(let integer, let fraction):
          limits.timeout = Double("\(integer).\(fraction)")
        default:
          throw TlaMethodError("This argument should be \(BUDGET_FORMS)", argument.location)
        }
      } else {
        switch setting.value {
        case .string(let value):
          limits.rlimit = try getRlimit(value, setting.location)
        case .float(let value):
          limits.timeout = value
        case .default:
          break
        }
      }
      continue
    }
    let value: String
    if let argument {
      guard case .string(let stringValue) = argument.kind else {
        throw TlaMethodError(
          "This argument should be a string (\(setting.hint == "prover" ? "prover name" : "proof tactic"))",
          argument.location)
      }
      value = stringValue
    } else {
      switch setting.value {
      case .float:
        throw TlaMethodError("Argument should be a string or @", setting.location)
      case .string(let stringValue):
        value = stringValue
      case .default:
        continue
      }
    }
    if setting.hint == "tactic" {
      limits.tactic = value
      continue
    }
    prover = value
    proverLocus = argument != nil ? use : setting.location
  }
  if argumentIndex < args.count { throw TlaMethodError("Too many arguments", use) }
  guard let prover else { throw TlaMethodError("Missing prover name", settings[0].location) }
  guard let known = PROVERS[prover] else {
    throw TlaMethodError("Unknown prover: \(prover)", proverLocus)
  }
  if limits.rlimit != nil && known.budget != "smt" {
    throw TlaMethodError(
      "A Z3 rlimit budget (\"rN\") is only supported by the SMT and Z3 backends.", use)
  }
  return getProverMethod(known, limits)
}

private func getNamedMethod(_ method: OldMethod) throws -> ProofMethod {
  guard let known = PROVERS[method.name] else {
    throw TlaProverError("Unknown prover: \(method.name)")
  }
  return getProverMethod(
    known, ProverLimits(timeout: method.timeout, tactic: method.tactic))
}

private func getCitedHyp(
  _ context: [Hyp], _ index: Int, _ expression: Expr
) -> (definition: Defn, visibility: ObligationVisibility)? {
  let operatorExpr: Expr
  if case .apply(let op, _) = expression.kind { operatorExpr = op } else { operatorExpr = expression }
  guard case .ix(let operatorIndex) = operatorExpr.kind, operatorIndex >= 1 else { return nil }
  let targetIndex = index - operatorIndex
  guard targetIndex >= 0, targetIndex < context.count else { return nil }
  guard case .defn(let definition, _, let visibility, _, _) = context[targetIndex].kind else {
    return nil
  }
  return (definition, visibility)
}

private func getCitedMethods(_ sequent: Sequent) throws -> [ProofMethod] {
  var methods: [ProofMethod] = []
  var useLocation: Locus?
  var hasUseLocation = false
  for (index, hyp) in sequent.context.enumerated() {
    guard case .fact(let expression, let visibility, _, let hypUseLocation) = hyp.kind,
      visibility == .visible
    else { continue }
    if case .with(_, let method) = expression.kind {
      methods.append(try getNamedMethod(method))
      continue
    }
    guard let cited = getCitedHyp(sequent.context, index, expression) else { continue }
    let definition = cited.definition
    if case .bpragma(_, _, let groups) = definition.kind {
      if !hasUseLocation || hypUseLocation != useLocation {
        methods = []
        useLocation = hypUseLocation
        hasUseLocation = true
      }
      let args: [Expr]
      if case .apply(_, let appliedArgs) = expression.kind { args = appliedArgs } else { args = [] }
      for group in groups {
        methods.append(try computeMethod(group, args, expression.location))
      }
      continue
    }
    guard cited.visibility == .visible, case .operator(_, let body, _) = definition.kind,
      case .with(_, let method) = body.kind
    else { continue }
    if case .apply = expression.kind { throw TlapmBugError() }
    methods.append(try getNamedMethod(method))
  }
  return methods
}

struct MethodObligation {
  var sequent: Sequent
  var isEnabledAxiomsSound: Bool?
  var method: OldMethod?
}

struct FoundMethods {
  let frontends: Set<String>
  let provers: [ProofMethod]
  let isEnabledAxiomsSound: Bool?
}

func findMethods(
  _ obligation: MethodObligation, defaultMethods: [ProofMethod] = DEFAULT_METHODS
) throws -> FoundMethods {
  let methods: [ProofMethod]
  if let method = obligation.method {
    methods = [try getNamedMethod(method)]
  } else {
    methods = try getCitedMethods(obligation.sequent)
  }
  var frontends: Set<String> = []
  var provers: [ProofMethod] = []
  for method in methods {
    if FRONTENDS.contains(method.prover) { frontends.insert(method.prover) }
    else { provers.append(method) }
  }
  let isEnabledAxiomsSound: Bool?
  if let provided = obligation.isEnabledAxiomsSound {
    isEnabledAxiomsSound = provided
  } else if frontends.contains("enabledaxioms"),
    try getAssumptionLevel(obligation.sequent.context) > 1
  {
    isEnabledAxiomsSound = false
  } else {
    isEnabledAxiomsSound = nil
  }
  return FoundMethods(
    frontends: frontends,
    provers: provers.isEmpty ? defaultMethods : provers,
    isEnabledAxiomsSound: isEnabledAxiomsSound)
}

private let DEFAULT_METHOD_NAMES: [String: String] = [
  "zenon": "zenon", "smt": "smt", "z3": "z3", "cvc4": "cvc5", "cvc5": "cvc5",
  "yices": "yices3", "verit": "verit", "zipper": "zipper", "spass": "spass",
  "tptp": "tptp", "ls4": "ls4", "fail": "fail",
]

func parseDefaultMethods(_ text: String) throws -> [ProofMethod] {
  try text.components(separatedBy: ",").map { entry in
    let separator = entry.firstIndex(of: ":")
    let name = separator == nil ? entry : String(entry[..<separator!])
    var seconds: Double?
    if let separator {
      let parsed = Double(entry[entry.index(after: separator)...])
      guard let parsed, !parsed.isNaN else {
        throw TlaProverError("--method: bad timeout specification: not a number")
      }
      seconds = parsed
    }
    if name == "auto" || name == "blast" || name == "force" {
      return try getNamedMethod(OldMethod(name: "isabelle", tactic: name, timeout: seconds))
    }
    guard let known = DEFAULT_METHOD_NAMES[name] else {
      throw TlaProverError("--method: unknown method \(methodJSONQuoted(name))")
    }
    return try getNamedMethod(OldMethod(name: known, timeout: seconds))
  }
}

/// A prover backend and its time limit in milliseconds.
public struct BackendLimit: Sendable, Equatable {
  public let name: Backend
  public let timeLimitMs: Double

  public init(name: Backend, timeLimitMs: Double) {
    self.name = name
    self.timeLimitMs = timeLimitMs
  }
}

func getBackendMethod(_ backend: Backend) throws -> ProofMethod {
  try getNamedMethod(OldMethod(name: backend.rawValue))
}

func getBackendMethod(_ limit: BackendLimit) throws -> ProofMethod {
  let method = try getNamedMethod(OldMethod(name: limit.name.rawValue))
  guard limit.timeLimitMs > 0 else {
    throw TlaProverError("timeLimitMs must be a positive number, not \(limit.timeLimitMs)")
  }
  var adjusted = method
  adjusted.timeLimitMs = limit.timeLimitMs
  adjusted.isLimitExact = true
  return adjusted
}
