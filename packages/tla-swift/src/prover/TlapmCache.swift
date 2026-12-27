import Foundation

typealias FingerprintTable = [String: [OcamlValue]]

private let TLAPM_CACHE_MAGIC_NUMBER = 20210223
private let TLAPM_CACHE_OLDER_MAGIC_NUMBER = 20101013
private let TLAPM_CACHE_OLDER_FILE = "fingerprint file with an older magic number"
private let TLAPM_CACHE_RECORD_SIZE = 23
private let TLAPM_CACHE_VERSION = "tla-swift"
private let TLAPM_CACHE_WRITER = "\(TLAPM_CACHE_VERSION) fp2"

private let TLAPM_STORED_PROVERS: [String] = [
  "zenon", "isabelle", "smt", "z3", "cvc5", "yices", "verit", "spass", "tptp", "ls4",
  "cooper", "expandenabled", "expandcdot", "lambdify", "enabledaxioms", "levelcomparison",
]

private struct TlapmProverField {
  let field: Int
  let tag: Int
  let isConstant: Bool
}

private let TLAPM_PROVERS: [String: TlapmProverField] = [
  "zenon": TlapmProverField(field: 1, tag: 1, isConstant: false),
  "isabelle": TlapmProverField(field: 2, tag: 0, isConstant: false),
  "cooper": TlapmProverField(field: 4, tag: 3, isConstant: true),
  "smt": TlapmProverField(field: 10, tag: 8, isConstant: false),
  "z3": TlapmProverField(field: 11, tag: 9, isConstant: false),
  "cvc5": TlapmProverField(field: 12, tag: 10, isConstant: false),
  "yices": TlapmProverField(field: 13, tag: 11, isConstant: false),
  "verit": TlapmProverField(field: 14, tag: 12, isConstant: false),
  "spass": TlapmProverField(field: 15, tag: 14, isConstant: false),
  "tptp": TlapmProverField(field: 16, tag: 15, isConstant: false),
  "ls4": TlapmProverField(field: 17, tag: 16, isConstant: false),
  "expandenabled": TlapmProverField(field: 18, tag: 6, isConstant: true),
  "expandcdot": TlapmProverField(field: 19, tag: 8, isConstant: true),
  "lambdify": TlapmProverField(field: 20, tag: 9, isConstant: true),
  "enabledaxioms": TlapmProverField(field: 21, tag: 10, isConstant: true),
  "levelcomparison": TlapmProverField(field: 22, tag: 11, isConstant: true),
]

private let TLAPM_FAIL_METHOD = 5
private let TLAPM_REASONS = ["false", "timeout"]
private let TLAPM_CHECKED_VERSIONS: [Int: Int] = [1: 3, 2: 4]
private let TLAPM_HISTORY_SIZE = 10

private func tlapmField(_ value: OcamlValue?, _ index: Int) -> OcamlValue? {
  guard case .block(let block)? = value, index >= 0, index < block.fields.count else {
    return nil
  }
  return block.fields[index]
}

private func tlapmFloat(_ value: OcamlValue?) -> Double {
  if case .float(let number)? = value { return number }
  return .infinity
}

private func tlapmHashKey(_ key: String) -> Int {
  let bytes = Array(key.utf8)
  let rotate: (UInt32, UInt32) -> UInt32 = { value, shift in
    (value << shift) | (value >> (32 - shift))
  }
  var hash: UInt32 = 0
  var index = 0
  while index < bytes.count {
    let b0 = UInt32(bytes[index])
    let b1 = index + 1 < bytes.count ? UInt32(bytes[index + 1]) : 0
    let b2 = index + 2 < bytes.count ? UInt32(bytes[index + 2]) : 0
    let b3 = index + 3 < bytes.count ? UInt32(bytes[index + 3]) : 0
    let word = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    let data = rotate((word &* 0xcc9e2d51), 15) &* 0x1b873593
    hash = (rotate(hash ^ data, 13) &* 5) &+ 0xe6546b64
    index += 4
  }
  let length = UInt32(bytes.count)
  let first = ((hash ^ length ^ ((hash ^ length) >> 16)) &* 0x85ebca6b)
  let second = ((first ^ (first >> 13)) &* 0xc2b2ae35)
  return Int((second ^ (second >> 16)) & 0x3fffffff)
}

private func tlapmReadBucket(_ entry: OcamlValue?) -> [(OcamlValue, OcamlValue)] {
  guard case .block(let block)? = entry, block.fields.count >= 3 else { return [] }
  return [(block.fields[0], block.fields[1])] + tlapmReadBucket(block.fields[2])
}

private func tlapmReadFingerprints(
  _ table: inout FingerprintTable, _ path: String, _ isSafe: Bool
) throws {
  guard let data = FileManager.default.contents(atPath: path) else {
    throw TlaProofError("corrupted fingerprint file")
  }
  let bytes = Array(data)
  let magic = try readMarshaled(bytes, 0)
  if case .integer(TLAPM_CACHE_OLDER_MAGIC_NUMBER) = magic.value {
    throw TlaProofError(TLAPM_CACHE_OLDER_FILE)
  }
  let contents = try readMarshaled(bytes, magic.next).value
  guard case .integer(TLAPM_CACHE_MAGIC_NUMBER) = magic.value,
    case .block(let contentsBlock) = contents, contentsBlock.tag == 0
  else { throw TlaProofError("corrupted fingerprint file") }
  let buckets = tlapmField(tlapmField(contents, 0), 1)
  func isTrusted(_ result: OcamlValue, _ field: Int) -> Bool {
    guard let versionIndex = TLAPM_CHECKED_VERSIONS[field] else { return true }
    if !isSafe { return true }
    if case .string(let value)? = tlapmField(tlapmField(result, 0), versionIndex) {
      return value == TLAPM_CACHE_VERSION
    }
    return false
  }
  table.removeAll()
  guard case .block(let bucketsBlock)? = buckets else { return }
  for bucket in bucketsBlock.fields {
    for entry in tlapmReadBucket(bucket).reversed() {
      guard case .string(let fingerprint) = entry.0,
        case .block(let recordBlock) = entry.1
      else { throw TlaProofError("corrupted fingerprint file") }
      table[fingerprint] = recordBlock.fields.enumerated().map { field, result in
        isTrusted(result, field) ? result : .integer(0)
      }
    }
  }
}

private func tlapmDecodeResult(
  _ prover: String, _ result: OcamlValue?
) -> ProofAttempt? {
  let status = tlapmField(result, 0)
  let outcome = tlapmField(status, 0)
  let argument = tlapmField(tlapmField(status, 1), 0)
  guard let outcome else { return nil }
  if case .integer(1) = outcome { return nil }
  let timeValue = tlapmField(
    prover == "isabelle" ? tlapmField(argument, 0) : argument, 0)
  let seconds = tlapmFloat(timeValue)
  var tactic: String?
  if prover == "isabelle", case .string(let value)? = tlapmField(argument, 1) {
    tactic = value
  }
  let reasonValue = tlapmField(tlapmField(outcome, 0), 0)
  var reason: String?
  if let reasonValue {
    if case .integer(let number) = reasonValue {
      reason = number >= 0 && number < TLAPM_REASONS.count ? TLAPM_REASONS[number] : nil
    } else if case .string(let text)? = tlapmField(reasonValue, 0) {
      reason = text
    } else {
      reason = String(describing: reasonValue)
    }
  }
  let isLegacy: Bool
  if case .string(let writer)? = tlapmField(result, 2) {
    isLegacy = writer != TLAPM_CACHE_WRITER
  } else {
    isLegacy = true
  }
  let isProved: Bool
  if case .integer(0) = outcome { isProved = true } else { isProved = false }
  return .stored(
    method: ProofMethod(prover: prover, timeLimitMs: seconds * 1000, tactic: tactic),
    isLegacy: isLegacy, isProved: isProved, reason: reason)
}

private func tlapmEncodeResult(_ prover: String, _ attempt: ProofAttempt) -> OcamlBlock {
  let now = Date()
  let calendar = Calendar.current
  let components = calendar.dateComponents(
    [.year, .month, .day, .hour, .minute, .second], from: now)
  let method = attempt.method
  let timeout: OcamlValue = .float(getBudget(method))
  let argument: OcamlValue
  if prover == "zenon" {
    argument = .block(createBlock(0, timeout, .integer(TLAPM_FAIL_METHOD)))
  } else if prover == "isabelle" {
    argument = .block(
      createBlock(0, .block(createBlock(0, timeout)), .string(method.tactic ?? "auto")))
  } else {
    argument = .block(createBlock(0, timeout))
  }
  let failure = getFailureReason(attempt)
  let reasonIndex = failure.map { TLAPM_REASONS.firstIndex(of: $0) ?? -1 } ?? -1
  let reason: OcamlValue
  if let failure {
    reason =
      reasonIndex == -1
      ? .block(createBlock(0, .block(createBlock(0, .string(failure)))))
      : .block(createBlock(0, .integer(reasonIndex)))
  } else {
    reason = .integer(0)
  }
  let field = TLAPM_PROVERS[prover]!
  let proverValue: OcamlValue =
    field.isConstant
    ? .integer(field.tag)
    : .block(createBlock(field.tag, argument))
  let status = createBlock(
    0, isProvedAttempt(attempt) ? .integer(0) : .block(createBlock(0, reason)), proverValue)
  let date = createBlock(
    0, .integer((components.year ?? 1970) - 1900), .integer(components.month ?? 1),
    .integer(components.day ?? 1), .integer(components.hour ?? 0),
    .integer(components.minute ?? 0), .integer(components.second ?? 0))
  return createBlock(
    0,
    .block(
      createBlock(
        0, .block(status), .block(date), .string(TLAPM_CACHE_WRITER),
        .string(TLAPM_CACHE_VERSION), .string(TLAPM_CACHE_VERSION))))
}

private func tlapmEncodeTable(_ table: FingerprintTable) -> OcamlBlock {
  let size = table.count
  let exponent = size <= 2 ? 9 : max(9, Int(ceil(log2(Double(size) / 2))))
  let length = 1 << exponent
  var buckets: [OcamlValue] = Array(repeating: .integer(0), count: length)
  for (fingerprint, record) in table {
    let index = tlapmHashKey(fingerprint) & (length - 1)
    let recordBlock = OcamlValue.block(OcamlBlock(tag: 0, fields: record))
    buckets[index] = .block(createBlock(0, .string(fingerprint), recordBlock, buckets[index]))
  }
  return createBlock(
    0,
    .block(
      createBlock(
        0, .integer(size), .block(OcamlBlock(tag: 0, fields: buckets)), .integer(0),
        .integer(512))))
}

private func tlapmPad(_ value: Int) -> String {
  value < 10 ? "0\(value)" : String(value)
}

private func tlapmHistoryDirectories(_ path: String) -> [String] {
  let history = path + ".history"
  guard let names = try? FileManager.default.contentsOfDirectory(atPath: history) else {
    return []
  }
  let files = names.map { (history as NSString).appendingPathComponent($0) }
  return files.sorted { left, right in
    let leftDate =
      ((try? FileManager.default.attributesOfItem(atPath: left))?[.modificationDate] as? Date)
      ?? Date.distantPast
    let rightDate =
      ((try? FileManager.default.attributesOfItem(atPath: right))?[.modificationDate] as? Date)
      ?? Date.distantPast
    return leftDate > rightDate
  }
}

func loadFingerprints(
  _ table: inout FingerprintTable, _ path: String, _ isSafe: Bool
) throws -> String? {
  func getFailure(_ file: String) -> String? {
    do {
      try tlapmReadFingerprints(&table, file, isSafe)
      return nil
    } catch let error as TlaProofError {
      return error.message
    } catch {
      return nil
    }
  }
  guard let failure = getFailure(path) else { return nil }
  let suffix = failure == TLAPM_CACHE_OLDER_FILE ? ".old" : ".corrupted"
  let moved = path + suffix
  try? FileManager.default.moveItem(atPath: path, toPath: moved)
  let previous = tlapmHistoryDirectories(path)
    .map { ($0 as NSString).appendingPathComponent("fingerprints") }
    .first { FileManager.default.fileExists(atPath: $0) }
  let previousFailure: String
  if let previous {
    previousFailure = getFailure(previous) ?? ""
  } else {
    previousFailure = "there are no older fingerprints files"
  }
  let previousText: String
  if let previous {
    if previousFailure.isEmpty {
      previousText =
        "previous fingerprints file (\(previous)) loaded (i.e., one with current magic number)"
    } else {
      previousText = "Cannot load older fingerprints file: \(previousFailure)"
    }
  } else {
    previousText = "Cannot load older fingerprints file: \(previousFailure)"
  }
  return
    "Cannot load fingerprints file: \(failure), so moved fingerprints file by appending `\(suffix)` (\(path) -> \(path)\(suffix))\n\(previousText)\n"
}

func saveHistory(_ path: String, _ sources: Set<String>) throws {
  let now = Date()
  let components = Calendar.current.dateComponents(
    [.year, .month, .day, .hour, .minute, .second], from: now)
  let directory =
    path + ".history/"
    + "\(components.year ?? 1970)-\(tlapmPad(components.month ?? 1))-\(tlapmPad(components.day ?? 1))_\(tlapmPad(components.hour ?? 0))_\(tlapmPad(components.minute ?? 0))_\(tlapmPad(components.second ?? 0))"
  try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
  for file in [path] + Array(sources) where FileManager.default.fileExists(atPath: file) {
    let destination = (directory as NSString).appendingPathComponent((file as NSString).lastPathComponent)
    try? FileManager.default.copyItem(atPath: file, toPath: destination)
  }
  let oldDirectories = tlapmHistoryDirectories(path)
  if oldDirectories.count > TLAPM_HISTORY_SIZE {
    for old in oldDirectories.dropFirst(TLAPM_HISTORY_SIZE) {
      try? FileManager.default.removeItem(atPath: old)
    }
  }
}

final class FingerprintStore {
  var table: FingerprintTable

  init(_ table: FingerprintTable = [:]) {
    self.table = table
  }
}

final class KnownFingerprintResults {
  var results: [String: [String: ProofAttempt]]
  private var table: FingerprintTable

  init(table: FingerprintTable) {
    self.table = table
    self.results = [:]
    for (fingerprint, record) in table {
      var attempts: [String: ProofAttempt] = [:]
      for prover in TLAPM_STORED_PROVERS {
        guard let field = TLAPM_PROVERS[prover]?.field, field < record.count else { continue }
        if let attempt = tlapmDecodeResult(prover, tlapmField(record[field], 0)) {
          attempts[prover] = attempt
        }
      }
      results[fingerprint] = attempts
    }
  }

  var currentTable: FingerprintTable { table }

  func save(_ path: String) throws {
    table.removeAll()
    for (fingerprint, attempts) in results {
      var record: [OcamlValue] = Array(
        repeating: .integer(0), count: TLAPM_CACHE_RECORD_SIZE)
      for prover in TLAPM_STORED_PROVERS {
        guard let attempt = attempts[prover], let fieldInfo = TLAPM_PROVERS[prover] else {
          continue
        }
        if fieldInfo.field < record.count {
          record[fieldInfo.field] = .block(tlapmEncodeResult(prover, attempt))
        }
      }
      table[fingerprint] = record
    }
    let encoded = writeMarshaled(.integer(TLAPM_CACHE_MAGIC_NUMBER))
      + writeMarshaled(.block(tlapmEncodeTable(table)))
    try Data(encoded).write(to: URL(fileURLWithPath: path + ".tmp"))
    try? FileManager.default.removeItem(atPath: path)
    try FileManager.default.moveItem(atPath: path + ".tmp", toPath: path)
  }
}

func getKnownResults(_ table: FingerprintTable) -> KnownFingerprintResults {
  KnownFingerprintResults(table: table)
}

func loadTlapmFingerprintTable(_ path: String) throws -> FingerprintTable {
  guard FileManager.default.fileExists(atPath: path) else {
    throw TlaProofError("No fingerprints file at \(path)")
  }
  var table: FingerprintTable = [:]
  try tlapmReadFingerprints(&table, path, false)
  return table
}

func saveTlapmFingerprintTable(_ table: FingerprintTable, _ path: String) throws {
  let encoded = writeMarshaled(.integer(TLAPM_CACHE_MAGIC_NUMBER))
    + writeMarshaled(.block(tlapmEncodeTable(table)))
  try Data(encoded).write(to: URL(fileURLWithPath: path), options: .atomic)
}

func eraseTlapmFingerprintBackend(_ path: String, _ backend: String) throws -> Int {
  guard let field = TLAPM_PROVERS[backend]?.field else {
    throw TlaProofError("Unknown backend \(backend)")
  }
  var table = try loadTlapmFingerprintTable(path)
  var erased = 0
  for (fingerprint, record) in table {
    guard field < record.count else { continue }
    if tlapmDecodeResult(backend, tlapmField(record[field], 0)) != nil {
      erased += 1
    }
    var updated = record
    updated[field] = .integer(0)
    table[fingerprint] = updated
  }
  try saveTlapmFingerprintTable(table, path)
  return erased
}

func formatTlapmFingerprints(_ path: String) throws -> String {
  let table = try loadTlapmFingerprintTable(path)
  let known = getKnownResults(table)
  var lines: [String] = []
  for fingerprint in known.results.keys.sorted() {
    let attempts = known.results[fingerprint] ?? [:]
    if attempts.isEmpty {
      lines.append("\(fingerprint):")
      continue
    }
    lines.append("\(fingerprint):")
    for prover in TLAPM_STORED_PROVERS {
      guard let attempt = attempts[prover] else { continue }
      let status = isProvedAttempt(attempt) ? "proved" : "failed"
      if let reason = getFailureReason(attempt) {
        lines.append("  \(prover): \(status) (\(reason))")
      } else {
        lines.append("  \(prover): \(status)")
      }
    }
  }
  return lines.joined(separator: "\n")
}
