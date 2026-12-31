/// tla-ts src/prover/prep/methods.ts
import Foundation

typealias Prover = String

struct Method: Sendable {
  var prover: Prover
  var timeLimitMs: Double
  var isLimitExact: Bool?
  var rlimit: Int?
  var tactic: String?
}

func getBudget(_ method: Method) -> Double {
  method.rlimit.map(Double.init) ?? method.timeLimitMs / 1000
}

var frontends: OrderedSet<Prover> {
  OrderedSet([
    "expandenabled", "expandcdot", "autouse", "lambdify", "enabledaxioms", "levelcomparison",
  ])
}

private let smtSeconds: Double = 5
private let zenonSeconds: Double = 10
private let isabelleSeconds: Double = 30
private let ls4Seconds: Double = 10
private let rlimitBase: Double = 3_000_000
private let maxRlimit: Double = 0xffff_ffff

let defaultMethods: [Method] = [
  Method(prover: "smt", timeLimitMs: smtSeconds * 1000),
  Method(prover: "zenon", timeLimitMs: zenonSeconds * 1000),
  Method(prover: "isabelle", timeLimitMs: isabelleSeconds * 1000, tactic: "auto"),
]

private struct KnownProver: Sendable {
  enum Budget: Sendable { case time, smt, fixed }
  var prover: Prover
  var seconds: Double
  var budget: Budget
}

private let smtProver = KnownProver(prover: "smt", seconds: smtSeconds, budget: .smt)
private let z3Prover = KnownProver(prover: "z3", seconds: smtSeconds, budget: .smt)
// Deviation from tlapm: it runs CVC4, which has no more releases. Its commit 451dd89 also moves these names to cvc5.
private let cvc5Prover = KnownProver(prover: "cvc5", seconds: smtSeconds, budget: .time)
private let provers: [String: KnownProver] = {
  var result: [String: KnownProver] = [
    "zenon": KnownProver(prover: "zenon", seconds: zenonSeconds, budget: .time),
    "isabelle": KnownProver(prover: "isabelle", seconds: isabelleSeconds, budget: .time),
    "yices": KnownProver(prover: "yices", seconds: 30, budget: .time),
    "ls4": KnownProver(prover: "ls4", seconds: ls4Seconds, budget: .time),
    "z3": z3Prover, "smt": smtProver, "cvc3": cvc5Prover, "cvc5": cvc5Prover,
    "cooper": KnownProver(prover: "cooper", seconds: .infinity, budget: .fixed),
    "fail": KnownProver(prover: "fail", seconds: .infinity, budget: .fixed),
    "smt2lib": smtProver, "smt2z3": z3Prover, "smt3": smtProver, "z33": z3Prover,
    "cvc33": cvc5Prover,
    "yices3": KnownProver(prover: "yices", seconds: smtSeconds, budget: .time),
    "verit": KnownProver(prover: "verit", seconds: smtSeconds, budget: .time),
    "zipper": KnownProver(prover: "zipper", seconds: 30, budget: .time),
    "spass": KnownProver(prover: "spass", seconds: smtSeconds, budget: .time),
    "tptp": KnownProver(prover: "tptp", seconds: smtSeconds, budget: .time),
    "trivial": KnownProver(prover: "trivial", seconds: 0, budget: .fixed),
  ]
  for name in frontends { result[name] = KnownProver(prover: name, seconds: 0, budget: .fixed) }
  return result
}()

private struct ProverLimits {
  var timeout: Double?
  var rlimit: Int?
  var tactic: String?
}

private func getProverMethod(_ known: KnownProver, _ limits: ProverLimits) -> Method {
  let seconds = known.budget == .fixed ? known.seconds : limits.timeout ?? known.seconds
  var method = Method(
    prover: known.prover, timeLimitMs: limits.rlimit != nil ? .infinity : seconds * 1000)
  if let rlimit = limits.rlimit { method.rlimit = rlimit }
  if known.prover == "isabelle" { method.tactic = limits.tactic ?? "auto" }
  return method
}

private let budgetForms =
  "a number of seconds (wall-clock timeout), or a deterministic Z3 rlimit budget of the form \"rN\" (e.g. \"r5\")"

private func ocamlIsSpace(_ unit: UInt16) -> Bool { (9...13).contains(unit) || unit == 32 }

private func ocamlIsJsSpace(_ unit: UInt16) -> Bool {
  ocamlIsSpace(unit) || unit == 0xa0 || unit == 0x1680 || (0x2000...0x200a).contains(unit)
    || (0x2028...0x2029).contains(unit) || unit == 0x202f || unit == 0x205f
    || unit == 0x3000 || unit == 0xfeff
}

private func ocamlLower(_ unit: UInt16) -> UInt16 {
  (65...90).contains(unit) ? unit + 32 : unit
}

private func ocamlDigit(_ unit: UInt16) -> Int? {
  if (48...57).contains(unit) { return Int(unit - 48) }
  let unit = ocamlLower(unit)
  if (97...102).contains(unit) { return Int(unit - 87) }
  return nil
}

private func scanOcamlDecimal(_ units: [UInt16], _ start: Int) -> Int {
  var index = start
  if index < units.count && (units[index] == 43 || units[index] == 45) { index += 1 }
  let before = index
  while index < units.count && (48...57).contains(units[index]) { index += 1 }
  let integerCount = index - before
  if index < units.count && units[index] == 46 {
    index += 1
    let fraction = index
    while index < units.count && (48...57).contains(units[index]) { index += 1 }
    if integerCount == 0 && index == fraction { return start }
  } else if integerCount == 0 {
    return start
  }
  if index < units.count && ocamlLower(units[index]) == 101 {
    let exponent = index
    index += 1
    if index < units.count && (units[index] == 43 || units[index] == 45) { index += 1 }
    let digits = index
    while index < units.count && (48...57).contains(units[index]) { index += 1 }
    if digits == index { return exponent }
  }
  return index
}

func parseOcamlFloat(_ text: String) -> Double? {
  let units = text.utf16.filter { $0 != 95 }
  var index = 0
  while index < units.count && ocamlIsSpace(units[index]) { index += 1 }
  let start = index
  let sign: Double = index < units.count && units[index] == 45 ? -1 : 1
  if index < units.count && (units[index] == 43 || units[index] == 45) { index += 1 }
  if index + 1 < units.count && units[index] == 48 && ocamlLower(units[index + 1]) == 120 {
    index += 2
    var hex: [UInt16] = []
    while index < units.count && ocamlDigit(units[index]) != nil {
      hex.append(units[index])
      index += 1
    }
    let before = hex.count
    if index < units.count && units[index] == 46 { index += 1 }
    while index < units.count && ocamlDigit(units[index]) != nil {
      hex.append(units[index])
      index += 1
    }
    guard !hex.isEmpty else { return nil }
    var exponent: Double = 0
    if index < units.count && ocamlLower(units[index]) == 112 {
      index += 1
      while index < units.count && ocamlIsSpace(units[index]) { index += 1 }
      let first = index
      if index < units.count && (units[index] == 43 || units[index] == 45) { index += 1 }
      let digits = index
      while index < units.count && (48...57).contains(units[index]) { index += 1 }
      guard digits != index,
        let value = Double(String(decoding: units[first..<index], as: UTF16.self))
      else { return nil }
      exponent = value
    }
    guard index == units.count else { return nil }
    let mantissaText = String(decoding: hex, as: UTF16.self)
    let mantissa = Double("0x\(mantissaText)p0") ?? .infinity
    return mantissa == 0 ? 0 : sign * mantissa * pow(2, exponent - 4 * Double(hex.count - before))
  }
  let tail = units[index...].map(ocamlLower)
  if tail == Array("inf".utf16) || tail == Array("infinity".utf16) { return sign * .infinity }
  if tail == Array("nan".utf16) { return .nan }
  if tail.count >= 5 && tail.prefix(4).elementsEqual("nan(".utf16) && tail.last == 41
    && !tail.dropFirst(4).dropLast().contains(41)
  {
    return .nan
  }
  let end = scanOcamlDecimal(units, start)
  guard end == units.count && end > start else { return nil }
  return Double(String(decoding: units[start..<end], as: UTF16.self))
}

func parseOcamlInt(_ text: String) -> Int? {
  let units = Array(text.utf16)
  var index = 0
  let isNegative = units.first == 45
  if isNegative || units.first == 43 { index += 1 }
  var base: UInt64 = 10
  var isSigned = true
  if index + 1 < units.count && units[index] == 48 {
    switch ocamlLower(units[index + 1]) {
    case 120: base = 16
    case 111: base = 8
    case 98: base = 2
    case 117: base = 10
    default: break
    }
    if base != 10 || ocamlLower(units[index + 1]) == 117 {
      index += 2
      isSigned = false
    }
  }
  guard index < units.count, let first = ocamlDigit(units[index]), UInt64(first) < base else {
    return nil
  }
  let limit: UInt64 = isSigned ? (1 << 62) - (isNegative ? 0 : 1) : (1 << 63) - 1
  var magnitude: UInt64 = 0
  while index < units.count {
    let unit = units[index]
    index += 1
    if unit == 95 { continue }
    guard let digit = ocamlDigit(unit), UInt64(digit) < base,
      magnitude <= (limit - UInt64(digit)) / base
    else { return nil }
    magnitude = magnitude * base + UInt64(digit)
  }
  let bits = (isNegative ? 0 &- magnitude : magnitude) & ((1 << 63) - 1)
  let signed = Int64(bitPattern: bits & (1 << 62) == 0 ? bits : bits | (1 << 63))
  return Int(Double(signed))
}

private func getRlimit(_ budget: String, _ locus: Locus?) throws -> Int {
  let units = Array(budget.utf16)
  let count = parseOcamlFloat(String(decoding: units.dropFirst(), as: UTF16.self))
  guard units.count >= 2, units[0] == 114 || units[0] == 82, let count, count.isFinite, count > 0
  else {
    throw TlaMethodError(
      "Invalid SMT budget \(toJsonText(budget)): expected \(budgetForms).", locus)
  }
  return max(1, Int(min(count * rlimitBase, maxRlimit)))
}

private func computeMethod(_ settings: [PragmaSetting], _ args: [Expr], _ use: Locus?) throws
  -> Method
{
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
    var string: String?
    var float: Double?
    if let argument {
      switch argument.core {
      case .string(let value): string = value
      case .num(let integer, let fraction) where setting.hint == "timeout":
        float = Double("\(integer).\(fraction)") ?? .nan
      default: break
      }
    } else {
      switch setting.value {
      case .string(let value): string = value
      case .float(let value): float = value
      case .default: break
      }
    }
    if setting.hint == "timeout" {
      if let string {
        limits.rlimit = try getRlimit(
          string, argument == nil ? setting.location : argument?.location)
      } else if let float {
        limits.timeout = float
      } else {
        throw TlaMethodError("This argument should be \(budgetForms)", argument?.location)
      }
      continue
    }
    if float != nil { throw TlaMethodError("Argument should be a string or @", setting.location) }
    guard let string else {
      let kind = setting.hint == "prover" ? "prover name" : "proof tactic"
      throw TlaMethodError("This argument should be a string (\(kind))", argument?.location)
    }
    if setting.hint == "tactic" {
      limits.tactic = string
      continue
    }
    prover = string
    proverLocus = argument == nil ? setting.location : use
  }
  if argumentIndex < args.count { throw TlaMethodError("Too many arguments", use) }
  guard let prover else { throw TlaMethodError("Missing prover name", settings.first?.location) }
  guard let known = provers[prover] else {
    throw TlaMethodError("Unknown prover: \(prover)", proverLocus)
  }
  if limits.rlimit != nil && known.budget != .smt {
    throw TlaMethodError(
      "A Z3 rlimit budget (\"rN\") is only supported by the SMT and Z3 backends.", use)
  }
  return getProverMethod(known, limits)
}

private func getNamedMethod(_ method: OldMethod) throws -> Method {
  guard let known = provers[method.name] else {
    throw TlaProverError("Unknown prover: \(method.name)")
  }
  return getProverMethod(known, ProverLimits(timeout: method.timeout, tactic: method.tactic))
}

private func getCitedMethods(_ sequent: Sequent) throws -> [Method] {
  var methods: [Method] = []
  var useLocation: Locus?? = nil
  for (index, hyp) in sequent.context.enumerated() {
    guard case .fact(let fact) = hyp.core, fact.visibility == .visible else { continue }
    let expression = fact.expression
    if case .with(_, let method) = expression.core {
      methods.append(try getNamedMethod(method))
      continue
    }
    guard let cited = getCitedDefinition(sequent.context, index, expression),
      case .defn(let definitionHyp) = cited.core
    else { continue }
    let definition = definitionHyp.definition
    if case .bpragma(_, _, let groups) = definition.core {
      if .some(fact.useLocation) != useLocation {
        methods = []
        useLocation = .some(fact.useLocation)
      }
      let args: [Expr]
      if case .apply(_, let arguments) = expression.core { args = arguments } else { args = [] }
      for group in groups { methods.append(try computeMethod(group, args, expression.location)) }
      continue
    }
    guard definitionHyp.visibility == .visible, case .operator(_, let body, _) = definition.core,
      case .with(_, let method) = body.core
    else { continue }
    if case .apply = expression.core { throw TlapmBugError() }
    methods.append(try getNamedMethod(method))
  }
  return methods
}

struct MethodObligation {
  var sequent: Sequent
  var isEnabledAxiomsSound: Bool?
  var method: OldMethod?
}

struct FindMethods {
  var frontends: OrderedSet<Prover>
  var provers: [Method]
  var isEnabledAxiomsSound: Bool?
}

func findMethods(_ obligation: MethodObligation, _ defaultMethods: [Method] = defaultMethods) throws
  -> FindMethods
{
  let methods: [Method]
  if let method = obligation.method {
    methods = [try getNamedMethod(method)]
  } else {
    methods = try getCitedMethods(obligation.sequent)
  }
  let frontendMethods = OrderedSet<Prover>()
  var proverMethods: [Method] = []
  for method in methods {
    if frontends.has(method.prover) {
      frontendMethods.add(method.prover)
    } else {
      proverMethods.append(method)
    }
  }
  // Deviation from tlapm: USE can itself require a proof under ENABLEDaxioms.
  let isEnabledAxiomsSound =
    try obligation.isEnabledAxiomsSound
    ?? (frontendMethods.has("enabledaxioms") && getAssumptionLevel(obligation.sequent.context) > 1
      ? false : nil)
  return FindMethods(
    frontends: frontendMethods, provers: proverMethods.isEmpty ? defaultMethods : proverMethods,
    isEnabledAxiomsSound: isEnabledAxiomsSound)
}

private let defaultMethodNames: [String: String] = [
  "zenon": "zenon", "smt": "smt", "z3": "z3", "cvc4": "cvc5", "cvc5": "cvc5",
  "yices": "yices3", "verit": "verit", "zipper": "zipper", "spass": "spass",
  "tptp": "tptp", "ls4": "ls4", "fail": "fail",
]

func parseDefaultMethods(_ text: String) throws -> [Method] {
  try text.utf16.split(separator: 44, omittingEmptySubsequences: false).map { entry in
    let separator = entry.firstIndex(of: 58)
    let name = String(decoding: entry.prefix(upTo: separator ?? entry.endIndex), as: UTF16.self)
    var seconds: Double?
    if let separator {
      let units = Array(
        entry.suffix(from: entry.index(after: separator)).drop(while: ocamlIsJsSpace))
      let sign = units.first == 45 ? -1.0 : 1.0
      let start = units.first == 45 || units.first == 43 ? 1 : 0
      if units.dropFirst(start).prefix(8).elementsEqual("Infinity".utf16) {
        seconds = sign * .infinity
      } else {
        seconds = Double(String(decoding: units.prefix(scanOcamlDecimal(units, 0)), as: UTF16.self))
        if seconds == nil {
          throw TlaProverError("--method: bad timeout specification: not a number")
        }
      }
    }
    if name == "auto" || name == "blast" || name == "force" {
      return try getNamedMethod(OldMethod(name: "isabelle", tactic: name, timeout: seconds))
    }
    guard let known = defaultMethodNames[name] else {
      throw TlaProverError("--method: unknown method \(toJsonText(name))")
    }
    return try getNamedMethod(OldMethod(name: known, timeout: seconds))
  }
}

/// A backend with its own time limit instead of tlapm's default for it.
struct BackendLimit {
  var name: Backend
  var timeLimitMs: Double?
}

func getBackendMethod(_ backend: Backend) throws -> Method {
  guard isBackend(backend) else { throw TlaProverError("Unknown backend: \(backend)") }
  return try getNamedMethod(OldMethod(name: backend))
}

func getBackendMethod(_ backend: BackendLimit) throws -> Method {
  var method = try getBackendMethod(backend.name)
  guard let timeLimitMs = backend.timeLimitMs else { return method }
  if !(timeLimitMs > 0) {
    throw TlaProverError("timeLimitMs must be a positive number, not \(getNumberText(timeLimitMs))")
  }
  method.timeLimitMs = timeLimitMs
  method.isLimitExact = true
  return method
}
