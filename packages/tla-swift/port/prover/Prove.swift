/// tla-ts src/prover/prove.ts
import Foundation

let tlapmVersion = "b91fb6c"

// tlapm checks a backend's time limit only once its --wait period has passed.
let backendWaitMs = 3000.0

let failingFrontends: [Prover] = [
  "expandenabled",
  "expandcdot",
  "lambdify",
  "enabledaxioms",
  "levelcomparison",
]

enum ProofStatus: String, Sendable, Equatable {
  case proved
  case trivial
  case failed
  case unsupported
}

enum ProofOutcome: Sendable, Equatable {
  case proved(prover: String)
  case trivial
  case failed(reason: String)
  case unsupported(reason: String)
}

struct ProofObligation: Sendable, Equatable {
  let id: Int
  let location: String
  let text: String
  let status: ProofStatus
  let prover: String?
  let reason: String?
}

struct ProveResult: Sendable, Equatable {
  let obligations: [ProofObligation]
  let missingProofCount: Int
  let omittedProofCount: Int

  init(obligations: [ProofObligation], missingProofCount: Int, omittedProofCount: Int) {
    self.obligations = obligations
    self.missingProofCount = missingProofCount
    self.omittedProofCount = omittedProofCount
  }
}

enum ProveCache: Sendable {
  case disabled
  case directory(String)
}

enum ProveBackends {
  case tlapm
  case list([BackendLimit])
}

struct ProveOptions {
  var source: String
  var loadModule: ((String) -> String?)?
  var signal: CascadeSignal?
  var onObligation: ((ProofObligation) -> Void)?
  var workers: Int?
  var backends: ProveBackends?
  var cache: ProveCache?

  init(source: String = "") {
    self.source = source
  }
}

struct ObligationProofReport {
  let obligation: ProofObligation
  let attempts: [ProofAttempt]
  let warnings: [ObligationWarning]
}

struct BackendSettings {
  var defaultMethods: [Method]?
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
}

struct ProverSettings {
  var defaultMethods: [Method]?
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
  var onInput: ((String, String) -> Void)?
  var onOutput: ((String, String) -> Void)?
  var smtCommand: String?
}

let defaultSettings = ProverSettings()

struct ObligationsOptions {
  var defaultMethods: [Method]?
  var stretch: Double = 1
  var isFlattened: Bool = true
  var smtLogic: String = "UFNIA"
  var smtEncoding: SmtEncoding = SmtEncoding(
    isArithmetic: true, rewriteLevel: 0, isSetExtensional: true, isTyped: false)
  var onInput: ((String, String) -> Void)?
  var onOutput: ((String, String) -> Void)?
  var smtCommand: String?
  var workers: Int?
  var signal: CascadeSignal?
  var onReport: ((ObligationProofReport, PrintedObligation) -> Void)?
  var results: ResultTable?
  var isFingerprinted: ((PrintedObligation) -> Bool)?
  var isProving: Bool?
  var cacheDirectory: String?
}

struct BackendInput {
  let obligation: PrintedObligation
  let sequent: Sequent
  let getShipped: () throws -> Sequent
  let method: Method
  let session: EncodingSession
  let name: String
  let settings: ProverSettings
  let isHeaderOmitted: Bool
  let write: (String) -> Void
}

struct BackendEncoder {
  var encode: (BackendInput) throws -> Void
  var suffix: String
  var getProof: ((Method, String, Decision) -> String?)?
  var getNote: ((Decision) -> String?)?
}

func getEnforcedLimit(_ method: Method) -> Double {
  method.isLimitExact == true ? method.timeLimitMs : max(method.timeLimitMs, backendWaitMs)
}

func shipFirstOrder(_ sequent: Sequent, _ isFlattened: Bool) throws -> Sequent {
  let processed = try processObligation(sequent)
  return isFlattened ? try flatten(processed) : processed
}

func getProofLocation(_ obligation: PrintedObligation) -> String {
  obligation.locus.map { "file \(toJsonText($0.file)), \(getLocusPosition($0))" }
    ?? "<unknown location>"
}

func getMethodObligation(_ obligation: PrintedObligation) throws -> MethodObligation {
  MethodObligation(
    sequent: try obligation.sequent,
    isEnabledAxiomsSound: obligation.isEnabledAxiomsSound,
    method: obligation.method)
}

func getExpandedObligation(_ obligation: PrintedObligation) throws -> ExpandedObligation {
  ExpandedObligation(
    sequent: try obligation.sequent,
    isEnabledAxiomsSound: obligation.isEnabledAxiomsSound,
    method: obligation.method,
    locus: obligation.locus)
}

private func encodeSmtProblem(_ input: BackendInput) throws {
  let shipped = try input.getShipped()
  let encoding = try encodeSmt(
    shipped, input.session,
    SmtHeader(
      version: tlapmVersion, id: input.obligation.id,
      location: getProofLocation(input.obligation), logic: input.settings.smtLogic),
    input.settings.smtEncoding, input.isHeaderOmitted)
  let header: String
  if input.isHeaderOmitted {
    header = ""
  } else {
    let printed = renderDoc(try printSequent(shipped))
    let commented = printed.split(separator: "\n", omittingEmptySubsequences: false)
      .map { ";;\t\($0)" }.joined(separator: "\n")
    header = ";; Proof obligation:\n\(commented)\n"
  }
  let rlimit = input.method.rlimit.map { "(set-option :rlimit \($0))\n" } ?? ""
  input.write(header + rlimit + encoding)
}

private func getSmtNote(_ decision: Decision) -> String? {
  if decision.output.hasPrefix("sat") || decision.output.hasPrefix("unknown") {
    return "\n(* SMT failed with status = \(decision.output) *)\n"
  }
  return nil
}

private func withUninterpretedSettings(_ settings: ProverSettings) -> ProverSettings {
  var next = settings
  next.smtLogic = "UF"
  next.smtEncoding = SmtEncoding(
    isArithmetic: false, rewriteLevel: settings.smtEncoding.rewriteLevel,
    isSetExtensional: settings.smtEncoding.isSetExtensional, isTyped: false)
  return next
}

private func encodeUninterpreted(_ input: BackendInput) throws {
  let next = BackendInput(
    obligation: input.obligation, sequent: input.sequent, getShipped: input.getShipped,
    method: input.method, session: input.session, name: input.name,
    settings: withUninterpretedSettings(input.settings), isHeaderOmitted: input.isHeaderOmitted,
    write: input.write)
  try encodeSmtProblem(next)
}

// Deviation from tlapm: it sends SPASS and E SMT-LIB, which they can't read, and Zipperposition THF.
private func encodeTptp(_ input: BackendInput) throws {
  var chunks: [String] = []
  let next = BackendInput(
    obligation: input.obligation, sequent: input.sequent, getShipped: input.getShipped,
    method: input.method, session: input.session, name: input.name, settings: input.settings,
    isHeaderOmitted: input.isHeaderOmitted, write: { chunks.append($0) })
  try encodeUninterpreted(next)
  input.write(try convertToTptp(chunks.joined()))
}

private let smtEncoder = BackendEncoder(
  encode: encodeSmtProblem, suffix: "", getProof: nil, getNote: getSmtNote)

private func getEncoderForBackend(_ backend: Backend) -> BackendEncoder {
  switch backend {
  case "z3":
    var encoder = smtEncoder
    encoder.suffix = ".smt2"
    return encoder
  case "cvc5":
    var encoder = smtEncoder
    encoder.suffix = ".smt"
    return encoder
  case "verit":
    var encoder = smtEncoder
    encoder.suffix = ".smt2"
    encoder.encode = { input in
      var settings = input.settings
      settings.smtLogic = settings.smtEncoding.isArithmetic ? "UFLIA" : "UF"
      let next = BackendInput(
        obligation: input.obligation, sequent: input.sequent, getShipped: input.getShipped,
        method: input.method, session: input.session, name: input.name, settings: settings,
        isHeaderOmitted: input.isHeaderOmitted, write: input.write)
      try encodeSmtProblem(next)
    }
    return encoder
  // Deviation from tlapm: Yices rejects quantifiers next to arithmetic.
  case "yices":
    var encoder = smtEncoder
    encoder.suffix = ".ys"
    encoder.encode = encodeUninterpreted
    return encoder
  case "spass", "tptp":
    return BackendEncoder(encode: encodeTptp, suffix: ".tptp", getProof: nil, getNote: nil)
  case "zipper":
    return BackendEncoder(encode: encodeTptp, suffix: ".p", getProof: nil, getNote: nil)
  case "zenon":
    return BackendEncoder(
      encode: { input in input.write(try encodeZenon(input.obligation.id, try input.getShipped()))
      },
      suffix: ".znn",
      getProof: { _, input, decision in
        "\n(* BEGIN ZENON INPUT\n;; zenon -p0 -x tla -oisar -max-time 1d\n\(input)\nEND ZENON  INPUT *)\n\(decision.output)"
      },
      getNote: nil)
  case "isabelle":
    return BackendEncoder(
      encode: { input in
        try encodeIsabelle(
          input.obligation.id, try input.getShipped(), input.method.tactic ?? "auto", input.name,
          IsabelleObligationSource(
            location: getProofLocation(input.obligation),
            fingerprint: try getIsabelleFingerprint(try input.obligation.sequent)),
          input.write)
      },
      suffix: ".thy",
      getProof: { method, _, _ in "using assms by \(method.tactic ?? "auto")\n" },
      getNote: nil)
  case "ls4":
    return BackendEncoder(
      encode: { input in input.write(try encodePtl(input.sequent)) },
      suffix: ".ls4",
      getProof: nil,
      getNote: nil)
  default:
    return smtEncoder
  }
}

func getEncoder(_ backend: Backend, _ solver: Solver) -> BackendEncoder {
  if backend == "smt" {
    var adjusted = getEncoderForBackend(solver)
    adjusted.suffix = ".smt"
    return adjusted
  }
  return getEncoderForBackend(backend)
}

func getTemporaryName() -> String {
  String(format: "tlapm_%06x", Int.random(in: 0..<0x1000000))
}

private func isModuleWhitespace(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func isModuleWord(_ unit: UInt16) -> Bool {
  (48...57).contains(unit) || (65...90).contains(unit) || (97...122).contains(unit) || unit == 95
}

func getModuleName(_ source: String) -> String {
  let units = Array(source.utf16)
  let keyword = Array("MODULE".utf16)
  var index = 0
  while index < units.count {
    if units[index] != 45 {
      index += 1
      continue
    }
    var dashes = 0
    while index < units.count && units[index] == 45 {
      dashes += 1
      index += 1
    }
    guard dashes >= 4 else { continue }
    while index < units.count && isModuleWhitespace(units[index]) { index += 1 }
    guard index + keyword.count <= units.count,
      units[index..<(index + keyword.count)].elementsEqual(keyword)
    else { continue }
    index += keyword.count
    let wsStart = index
    while index < units.count && isModuleWhitespace(units[index]) { index += 1 }
    guard index > wsStart else { continue }
    let nameStart = index
    while index < units.count && isModuleWord(units[index]) { index += 1 }
    if index > nameStart {
      return String(decoding: units[nameStart..<index], as: UTF16.self)
    }
  }
  return "Main"
}

func makeProofObligation(
  _ obligation: PrintedObligation, _ outcome: ProofOutcome
) throws -> ProofObligation {
  let text = try obligation.text
  let location = formatLocus(obligation.locus)
  switch outcome {
  case .proved(let prover):
    return ProofObligation(
      id: obligation.id, location: location, text: text,
      status: .proved, prover: prover, reason: nil)
  case .trivial:
    return ProofObligation(
      id: obligation.id, location: location, text: text,
      status: .trivial, prover: nil, reason: nil)
  case .failed(let reason):
    return ProofObligation(
      id: obligation.id, location: location, text: text,
      status: .failed, prover: nil, reason: reason)
  case .unsupported(let reason):
    return ProofObligation(
      id: obligation.id, location: location, text: text,
      status: .unsupported, prover: nil, reason: reason)
  }
}

func getUnprovedReport(
  _ obligation: PrintedObligation, _ status: ProofStatus, _ reason: String,
  _ attempts: [ProofAttempt] = []
) throws -> (obligation: ProofObligation, attempts: [ProofAttempt]) {
  let outcome: ProofOutcome =
    status == .unsupported ? .unsupported(reason: reason) : .failed(reason: reason)
  return (try makeProofObligation(obligation, outcome), attempts)
}

func formatNormalized(
  _ obligation: PrintedObligation, _ attempt: ProofAttempt, _ options: PrinterOptions
) throws -> String {
  let isReused: Bool
  if case .reused = attempt { isReused = true } else { isReused = false }
  let sequent: Sequent
  if isReused || frontends.has(attempt.method.prover) {
    sequent = try normalizeSequent(try expandDefs(try obligation.sequent, !isReused))
  } else {
    sequent = try normalizeExpand(
      try getExpandedObligation(obligation), nil, { _ in }, options.isShowingHidden)
  }
  return "\(try formatObligation(sequent, options))\n"
}

func encodeProofTheory(
  _ name: String, _ reports: [ObligationProofReport], _ obligations: [PrintedObligation],
  _ settings: BackendSettings
) throws -> String {
  var proofs: [IsabelleProof] = []
  for (index, report) in reports.enumerated() {
    for attempt in report.attempts {
      guard case .decided(_, _, _, _, let proof, _, _) = attempt, let proof, !proof.isEmpty else {
        continue
      }
      let sequent = try normalizeExpand(try getExpandedObligation(obligations[index]))
      proofs.append(
        IsabelleProof(
          id: report.obligation.id,
          sequent: try shipFirstOrder(sequent, settings.isFlattened),
          proof: proof))
    }
  }
  return try encodeIsabelleTheory(name, proofs)
}

func encodeForBackend(
  _ obligation: PrintedObligation, _ prover: Backend, _ session: EncodingSession
) throws -> String {
  let methods = try findMethods(try getMethodObligation(obligation))
  let method =
    methods.provers.first(where: { $0.prover == prover })
    ?? Method(prover: prover, timeLimitMs: .infinity)
  var chunks: [String] = []
  let sequent = try normalizeExpand(try getExpandedObligation(obligation), methods)
  let input = BackendInput(
    obligation: obligation, sequent: sequent,
    getShipped: { try shipFirstOrder(sequent, defaultSettings.isFlattened) },
    method: method, session: session, name: getTemporaryName(), settings: defaultSettings,
    isHeaderOmitted: false, write: { chunks.append($0) })
  try getEncoder(prover, "z3").encode(input)
  return chunks.joined()
}
