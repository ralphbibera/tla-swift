/// tla-ts src/prover/tlapm/cache.ts
import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#endif

typealias TlapmCacheFingerprintTable = OrderedMap<String, [OcamlValue]>

private let magicNumber = 20_210_223

private let olderMagicNumber = 20_101_013

private let olderFile = "fingerprint file with an older magic number"

private let recordSize = 23

private let storedProvers: [String] = [
  "zenon",
  "isabelle",
  "smt",
  "z3",
  "cvc5",
  "yices",
  "verit",
  "spass",
  "tptp",
  "ls4",
  "cooper",
  "expandenabled",
  "expandcdot",
  "lambdify",
  "enabledaxioms",
  "levelcomparison",
]

private struct ProverLayout {
  let field: Int
  let tag: Int
  let isConstant: Bool

  init(field: Int, tag: Int, isConstant: Bool = false) {
    self.field = field
    self.tag = tag
    self.isConstant = isConstant
  }
}

private let proverLayouts: [String: ProverLayout] = [
  "zenon": ProverLayout(field: 1, tag: 1),
  "isabelle": ProverLayout(field: 2, tag: 0),
  "cooper": ProverLayout(field: 4, tag: 3, isConstant: true),
  "smt": ProverLayout(field: 10, tag: 8),
  "z3": ProverLayout(field: 11, tag: 9),
  "cvc5": ProverLayout(field: 12, tag: 10),
  "yices": ProverLayout(field: 13, tag: 11),
  "verit": ProverLayout(field: 14, tag: 12),
  "spass": ProverLayout(field: 15, tag: 14),
  "tptp": ProverLayout(field: 16, tag: 15),
  "ls4": ProverLayout(field: 17, tag: 16),
  "expandenabled": ProverLayout(field: 18, tag: 6, isConstant: true),
  "expandcdot": ProverLayout(field: 19, tag: 8, isConstant: true),
  "lambdify": ProverLayout(field: 20, tag: 9, isConstant: true),
  "enabledaxioms": ProverLayout(field: 21, tag: 10, isConstant: true),
  "levelcomparison": ProverLayout(field: 22, tag: 11, isConstant: true),
]

private let failMethod = 5

private let reasons = ["false", "timeout"]

private let cacheVersion = "tla-swift"

private let cacheWriter = "\(cacheVersion) fp2"

private let checkedVersions: [Int: Int] = [
  proverLayouts["zenon"]!.field: 3,
  proverLayouts["isabelle"]!.field: 4,
]

private let historySize = 10

private func getField(_ value: OcamlValue?, _ index: Int) -> OcamlValue? {
  guard case .block(let block)? = value, index >= 0, index < block.fields.count else {
    return nil
  }
  return block.fields[index]
}

private func getFloat(_ value: OcamlValue?) -> Double {
  if case .float(let number)? = value { return number }
  return .infinity
}

private func hashKey(_ key: String) -> Int {
  let bytes = Array(key.utf8)
  func rotate(_ value: UInt32, _ shift: UInt32) -> UInt32 {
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
    let data = rotate(word &* 0xcc9e_2d51, 15) &* 0x1b87_3593
    hash = (rotate(hash ^ data, 13) &* 5) &+ 0xe654_6b64
    index += 4
  }
  let length = UInt32(truncatingIfNeeded: bytes.count)
  let mixed = hash ^ length
  let first = (mixed ^ (mixed >> 16)) &* 0x85eb_ca6b
  let second = (first ^ (first >> 13)) &* 0xc2b2_ae35
  return Int((second ^ (second >> 16)) & 0x3fff_ffff)
}

private func readBucket(_ entry: OcamlValue?) -> [(OcamlValue?, OcamlValue?)] {
  var pairs: [(OcamlValue?, OcamlValue?)] = []
  var current = entry
  while case .block(let block)? = current {
    pairs.append(
      (
        block.fields.count > 0 ? block.fields[0] : nil,
        block.fields.count > 1 ? block.fields[1] : nil
      ))
    current = block.fields.count > 2 ? block.fields[2] : nil
  }
  return pairs
}

private func clearTable<Key: Hashable, Item>(_ table: OrderedMap<Key, Item>) {
  for key in table.entries.map(\.key) { table.delete(key) }
}

private func readFingerprints(_ table: TlapmCacheFingerprintTable, _ path: String, _ isSafe: Bool)
  throws
{
  let bytes = Array(try Data(contentsOf: URL(fileURLWithPath: path)))
  let magic = try readMarshaled(bytes, 0)
  if case .number(olderMagicNumber) = magic.value { throw TlaProofError(olderFile) }
  let contents = try readMarshaled(bytes, magic.next).value
  guard case .number(magicNumber) = magic.value,
    case .block(let contentsBlock) = contents, contentsBlock.tag == 0
  else { throw TlaProofError("corrupted fingerprint file") }
  let buckets = getField(getField(contents, 0), 1)
  func isTrusted(_ result: OcamlValue, _ field: Int) -> Bool {
    guard let index = checkedVersions[field] else { return true }
    if !isSafe { return true }
    if case .string(let version)? = getField(getField(result, 0), index) {
      return version == cacheVersion
    }
    return false
  }
  clearTable(table)
  let bucketFields: [OcamlValue]
  if case .block(let bucketsBlock)? = buckets {
    bucketFields = bucketsBlock.fields
  } else {
    bucketFields = []
  }
  for bucket in bucketFields {
    for entry in readBucket(bucket).reversed() {
      guard case .string(let key)? = entry.0,
        case .block(let recordBlock)? = entry.1
      else { throw TlaProofError("corrupted fingerprint file") }
      table.set(
        key,
        recordBlock.fields.enumerated().map { field, result in
          isTrusted(result, field) ? result : .number(0)
        })
    }
  }
}

private func formatOcamlValue(_ value: OcamlValue?) -> String {
  guard let value else { return "undefined" }
  switch value {
  case .string(let text): return text
  case .number(let number): return String(number)
  case .float(let number): return getNumberText(number)
  case .block: return "[object Object]"
  }
}

private func decodeResult(_ prover: String, _ result: OcamlValue?) -> ProofAttempt? {
  let status = getField(result, 0)
  let outcome = getField(status, 0)
  let argument = getField(getField(status, 1), 0)
  guard let outcome else { return nil }
  if case .number(1) = outcome { return nil }
  let seconds = getFloat(getField(prover == "isabelle" ? getField(argument, 0) : argument, 0))
  var tactic: String?
  if prover == "isabelle", case .string(let value)? = getField(argument, 1) {
    tactic = value
  }
  let reasonValue = getField(getField(outcome, 0), 0)
  var reason: String?
  if let reasonValue {
    if case .number(let number) = reasonValue {
      reason = number >= 0 && number < reasons.count ? reasons[number] : nil
    } else {
      reason = formatOcamlValue(getField(reasonValue, 0))
    }
  }
  let isLegacy: Bool
  if case .string(let writer)? = getField(result, 2) {
    isLegacy = writer != cacheWriter
  } else {
    isLegacy = true
  }
  let isProved: Bool
  if case .number(0) = outcome { isProved = true } else { isProved = false }
  return .stored(
    method: Method(prover: prover, timeLimitMs: seconds * 1000, tactic: tactic),
    isLegacy: isLegacy,
    isProved: isProved,
    reason: reason)
}

private func getAttemptMethod(_ attempt: ProofAttempt) -> Method {
  switch attempt {
  case .decided(let method, _, _, _, _, _, _),
    .error(let method),
    .refused(let method, _),
    .unencoded(let method, _),
    .unavailable(let method, _, _),
    .skipped(let method, _),
    .missing(let method, _, _),
    .cached(let method, _, _),
    .stored(let method, _, _, _),
    .reused(let method, _, _, _):
    return method
  }
}

// tlapm's Fpfile.fp_writes counts the date's months from 0.
private func encodeResult(_ prover: String, _ attempt: ProofAttempt) -> OcamlValue {
  let components = Calendar(identifier: .gregorian).dateComponents(
    [.year, .month, .day, .hour, .minute, .second], from: Date())
  let method = getAttemptMethod(attempt)
  let timeout = OcamlValue.float(getBudget(method))
  let argument: OcamlValue
  if prover == "zenon" {
    argument = .block(createBlock(0, [timeout, .number(failMethod)]))
  } else if prover == "isabelle" {
    argument = .block(
      createBlock(0, [.block(createBlock(0, [timeout])), .string(method.tactic ?? "auto")]))
  } else {
    argument = .block(createBlock(0, [timeout]))
  }
  let failure = getFailureReason(attempt)
  let reasonIndex = failure.flatMap { reasons.firstIndex(of: $0) } ?? -1
  let reason: OcamlValue
  if let failure {
    reason =
      reasonIndex == -1
      ? .block(createBlock(0, [.block(createBlock(0, [.string(failure)]))]))
      : .block(createBlock(0, [.number(reasonIndex)]))
  } else {
    reason = .number(0)
  }
  let layout = proverLayouts[prover]!
  let proverValue: OcamlValue =
    layout.isConstant
    ? .number(layout.tag)
    : .block(createBlock(layout.tag, [argument]))
  let status = createBlock(
    0, [isProvedAttempt(attempt) ? .number(0) : .block(createBlock(0, [reason])), proverValue])
  let date = createBlock(
    0,
    [
      .number(components.year ?? 1970),
      .number((components.month ?? 1) - 1),
      .number(components.day ?? 1),
      .number(components.hour ?? 0),
      .number(components.minute ?? 0),
      .number(components.second ?? 0),
    ])
  return .block(
    createBlock(
      0,
      [
        .block(
          createBlock(
            0,
            [
              .block(status),
              .block(date),
              .string(cacheWriter),
              .string(cacheVersion),
              .string(cacheVersion),
            ]))
      ]))
}

private func encodeTable(_ table: TlapmCacheFingerprintTable) -> OcamlValue {
  let size = table.size
  let exponent = size <= 2 ? 9 : max(9, Int(ceil(log2(Double(size) / 2))))
  let length = 1 << exponent
  var buckets = Array(repeating: OcamlValue.number(0), count: length)
  for (fingerprint, record) in table.entries {
    let index = hashKey(fingerprint) & (length - 1)
    buckets[index] = .block(
      createBlock(0, [.string(fingerprint), .block(createBlock(0, record)), buckets[index]]))
  }
  return .block(
    createBlock(
      0,
      [
        .block(
          createBlock(
            0,
            [.number(size), .block(createBlock(0, buckets)), .number(0), .number(512)]))
      ]))
}

private func padTwoDigits(_ value: Int) -> String {
  value < 10 ? "0\(value)" : String(value)
}

private func joinPath(_ directory: String, _ name: String) -> String {
  if directory.isEmpty { return name }
  return directory.hasSuffix("/") ? directory + name : "\(directory)/\(name)"
}

private func getBaseName(_ path: String) -> String {
  URL(fileURLWithPath: path).lastPathComponent
}

private func renamePath(_ from: String, _ to: String) throws {
  guard rename(from, to) == 0 else {
    throw TlaProofError("cannot rename \(from) to \(to): \(String(cString: strerror(errno)))")
  }
}

private func getHistory(_ path: String) throws -> [String] {
  let history = "\(path).history"
  let manager = FileManager.default
  guard manager.fileExists(atPath: history) else { return [] }
  let entries = try manager.contentsOfDirectory(atPath: history).map { joinPath(history, $0) }
  var dated: [(path: String, mtimeMs: Double)] = []
  dated.reserveCapacity(entries.count)
  for entry in entries {
    let attributes = try manager.attributesOfItem(atPath: entry)
    let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    dated.append((path: entry, mtimeMs: modified * 1000))
  }
  return try ArraySort.sort(dated) { left, right in
    if right.mtimeMs > left.mtimeMs { return 1 }
    if right.mtimeMs < left.mtimeMs { return -1 }
    return 0
  }.map(\.path)
}

func loadFingerprints(_ table: TlapmCacheFingerprintTable, _ path: String, _ isSafe: Bool) throws
  -> String?
{
  func getFailure(_ file: String) throws -> String? {
    do {
      try readFingerprints(table, file, isSafe)
      return nil
    } catch let error as TlaProofError {
      return try error.message
    }
  }
  guard let failure = try getFailure(path) else { return nil }
  let suffix = failure == olderFile ? ".old" : ".corrupted"
  try renamePath(path, "\(path)\(suffix)")
  let previous = try getHistory(path)
    .map { joinPath($0, "fingerprints") }
    .first { FileManager.default.fileExists(atPath: $0) }
  let previousFailure: String?
  if let previous {
    previousFailure = try getFailure(previous)
  } else {
    previousFailure = "there are no older fingerprints files"
  }
  let detail: String
  if let previousFailure {
    detail = "Cannot load older fingerprints file: \(previousFailure)"
  } else {
    detail =
      "previous fingerprints file (\(previous ?? "")) loaded (i.e., one with current magic number)"
  }
  return
    "Cannot load fingerprints file: \(failure), so moved fingerprints file by appending `\(suffix)` (\(path) -> \(path)\(suffix))\n\(detail)\n"
}

func saveHistory(_ path: String, _ sources: OrderedSet<String>) throws {
  let components = Calendar(identifier: .gregorian).dateComponents(
    [.year, .month, .day, .hour, .minute, .second], from: Date())
  let stamp =
    "\(components.year ?? 1970)-\(padTwoDigits(components.month ?? 1))-\(padTwoDigits(components.day ?? 1))_\(padTwoDigits(components.hour ?? 0))_\(padTwoDigits(components.minute ?? 0))_\(padTwoDigits(components.second ?? 0))"
  let directory = joinPath("\(path).history", stamp)
  let manager = FileManager.default
  try manager.createDirectory(atPath: directory, withIntermediateDirectories: true)
  for file in [path] + sources.items where manager.fileExists(atPath: file) {
    let destination = joinPath(directory, getBaseName(file))
    if manager.fileExists(atPath: destination) { try manager.removeItem(atPath: destination) }
    try manager.copyItem(atPath: file, toPath: destination)
  }
  let history = try getHistory(path)
  if history.count > historySize {
    for old in history.dropFirst(historySize) {
      if manager.fileExists(atPath: old) { try manager.removeItem(atPath: old) }
    }
  }
}

private struct StoredResultEntry {
  let attempt: ProofAttempt
  let value: OcamlValue
}

private func isSameStoredAttempt(_ left: ProofAttempt, _ right: ProofAttempt) -> Bool {
  guard case .stored(let lm, let ll, let lp, let lr) = left,
    case .stored(let rm, let rl, let rp, let rr) = right
  else { return false }
  if lm.prover != rm.prover { return false }
  if lm.timeLimitMs != rm.timeLimitMs { return false }
  if lm.isLimitExact != rm.isLimitExact { return false }
  if lm.rlimit != rm.rlimit { return false }
  if lm.tactic != rm.tactic { return false }
  return ll == rl && lp == rp && lr == rr
}

func getKnownResults(_ table: TlapmCacheFingerprintTable) -> (
  results: OrderedMap<String, OrderedMap<String, ProofAttempt>>,
  save: (String) throws -> Void
) {
  var storedResults: [String: [String: StoredResultEntry]] = [:]
  var storedRecords: [ObjectIdentifier: [OcamlValue]] = [:]
  let results = OrderedMap<String, OrderedMap<String, ProofAttempt>>()
  for (fingerprint, record) in table.entries {
    let attempts = OrderedMap<String, ProofAttempt>()
    var storedForFingerprint: [String: StoredResultEntry] = [:]
    for prover in storedProvers {
      let field = proverLayouts[prover]!.field
      guard field < record.count else { continue }
      let stored = record[field]
      if let result = decodeResult(prover, getField(stored, 0)) {
        storedForFingerprint[prover] = StoredResultEntry(attempt: result, value: stored)
        attempts.set(prover, result)
      }
    }
    storedResults[fingerprint] = storedForFingerprint
    storedRecords[ObjectIdentifier(attempts)] = record
    results.set(fingerprint, attempts)
  }
  let save: (String) throws -> Void = { path in
    clearTable(table)
    for (fingerprint, attempts) in results.entries {
      var record =
        storedRecords[ObjectIdentifier(attempts)]
        ?? Array(repeating: OcamlValue.number(0), count: recordSize)
      let storedForFingerprint = storedResults[fingerprint]
      for prover in storedProvers {
        guard let attempt = attempts.get(prover) else { continue }
        let field = proverLayouts[prover]!.field
        if let stored = storedForFingerprint?[prover], isSameStoredAttempt(stored.attempt, attempt)
        {
          record[field] = stored.value
        } else {
          record[field] = encodeResult(prover, attempt)
        }
      }
      table.set(fingerprint, record)
    }
    let temporary = "\(path).tmp"
    let payload = writeMarshaled(.number(magicNumber)) + writeMarshaled(encodeTable(table))
    try Data(payload).write(to: URL(fileURLWithPath: temporary))
    try renamePath(temporary, path)
  }
  return (results: results, save: save)
}
