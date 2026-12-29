/// tla-ts src/prover/proof-cache.ts
import Foundation

struct CachedResult {
  let budget: Double
  let failure: String?
}

private func sha256Hex(_ text: String) -> String {
  let k: [UInt32] = [
    0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4,
    0xab1c_5ed5, 0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe,
    0x9bdc_06a7, 0xc19b_f174, 0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f,
    0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da, 0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7,
    0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967, 0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc,
    0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85, 0xa2bf_e8a1, 0xa81a_664b,
    0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070, 0x19a4_c116,
    0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
    0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7,
    0xc671_78f2,
  ]
  var h: [UInt32] = [
    0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab,
    0x5be0_cd19,
  ]
  var bytes = Array(text.utf8)
  let bitLength = UInt64(bytes.count) * 8
  bytes.append(0x80)
  while bytes.count % 64 != 56 { bytes.append(0) }
  for shift in stride(from: 56, through: 0, by: -8) {
    bytes.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
  }
  func rotr(_ value: UInt32, _ amount: UInt32) -> UInt32 {
    (value >> amount) | (value << (32 - amount))
  }
  var offset = 0
  while offset < bytes.count {
    var w = Array(repeating: UInt32(0), count: 64)
    for index in 0..<16 {
      let base = offset + index * 4
      w[index] =
        (UInt32(bytes[base]) << 24) | (UInt32(bytes[base + 1]) << 16)
        | (UInt32(bytes[base + 2]) << 8) | UInt32(bytes[base + 3])
    }
    for index in 16..<64 {
      let s0 = rotr(w[index - 15], 7) ^ rotr(w[index - 15], 18) ^ (w[index - 15] >> 3)
      let s1 = rotr(w[index - 2], 17) ^ rotr(w[index - 2], 19) ^ (w[index - 2] >> 10)
      w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
    }
    var a = h[0]
    var b = h[1]
    var c = h[2]
    var d = h[3]
    var e = h[4]
    var f = h[5]
    var g = h[6]
    var hh = h[7]
    for index in 0..<64 {
      let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
      let ch = (e & f) ^ (~e & g)
      let temp1 = hh &+ s1 &+ ch &+ k[index] &+ w[index]
      let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 &+ maj
      hh = g
      g = f
      f = e
      e = d &+ temp1
      d = c
      c = b
      b = a
      a = temp1 &+ temp2
    }
    h[0] = h[0] &+ a
    h[1] = h[1] &+ b
    h[2] = h[2] &+ c
    h[3] = h[3] &+ d
    h[4] = h[4] &+ e
    h[5] = h[5] &+ f
    h[6] = h[6] &+ g
    h[7] = h[7] &+ hh
    offset += 64
  }
  return h.map { String(format: "%08x", $0) }.joined()
}

private let proofCacheBuildId = ""

private struct SolverIdentity {
  let path: String
  let size: Int
  let mtimeMs: Double
}

private func identifySolver(_ lookup: SolverLookup) throws -> [SolverIdentity]? {
  guard case .installed(let installed) = lookup else { return nil }
  return try installed.paths.map { path in
    let attributes = try FileManager.default.attributesOfItem(atPath: path)
    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
    let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return SolverIdentity(path: path, size: size, mtimeMs: modified * 1000)
  }
}

private func cacheJSONString(_ text: String) -> String {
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

private func cacheJSONNumber(_ value: Double) -> String {
  if value.isFinite && value == value.rounded() && abs(value) < 1e15 {
    return String(Int64(value))
  }
  return String(value)
}

private func proofCacheKey(
  _ fingerprint: String, _ method: Method, _ identity: [SolverIdentity]?
) -> String? {
  guard let identity else { return nil }
  let identityJSON =
    "["
    + identity.map {
      "[\(cacheJSONString($0.path)),\(cacheJSONNumber(Double($0.size))),\(cacheJSONNumber($0.mtimeMs))]"
    }.joined(separator: ",") + "]"
  let tactic = method.tactic.map(cacheJSONString) ?? "null"
  let rlimitChoice = method.rlimit == nil ? cacheJSONString("seconds") : cacheJSONString("steps")
  let source =
    "[\(cacheJSONString(proofCacheBuildId)),\(cacheJSONString(fingerprint)),\(cacheJSONString(method.prover)),\(tactic),\(rlimitChoice),\(identityJSON)]"
  return sha256Hex(source)
}

private func isLowerHexByte(_ byte: UInt8) -> Bool {
  (48...57).contains(byte) || (97...102).contains(byte)
}

private func isBudgetByte(_ byte: UInt8) -> Bool {
  (48...57).contains(byte) || byte == 46
}

private func readProofCacheResults(_ path: String) throws -> [String: CachedResult] {
  var results: [String: CachedResult] = [:]
  guard FileManager.default.fileExists(atPath: path) else { return results }
  let text = try String(contentsOfFile: path, encoding: .utf8)
  for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
    let bytes = Array(line.utf8)
    guard bytes.count >= 66, bytes[64] == 32,
      bytes[0..<64].allSatisfy(isLowerHexByte)
    else { continue }
    let key = String(decoding: bytes[0..<64], as: UTF8.self)
    let suffix = bytes[65...]
    if suffix.elementsEqual("proved".utf8) {
      results[key] = CachedResult(budget: 0, failure: nil)
      continue
    }
    let failedPrefix = Array("failed ".utf8)
    guard suffix.count > failedPrefix.count,
      suffix.prefix(failedPrefix.count).elementsEqual(failedPrefix)
    else { continue }
    let rest = Array(suffix.dropFirst(failedPrefix.count))
    guard let space = rest.firstIndex(of: 32), space > 0, space + 1 < rest.count else { continue }
    let budgetBytes = rest[..<space]
    guard budgetBytes.allSatisfy(isBudgetByte),
      let budget = Double(String(decoding: budgetBytes, as: UTF8.self))
    else { continue }
    let failure = String(decoding: rest[(space + 1)...], as: UTF8.self)
    results[key] = CachedResult(budget: budget, failure: failure)
  }
  return results
}

// Mutable state is guarded by lock; identities and results are immutable after init.
final class ProofCache: @unchecked Sendable {
  let directory: String
  let path: String
  private let lock = NSLock()
  private let identities: [Prover: [SolverIdentity]?]
  private let results: [String: CachedResult]
  private var isWritable = true
  private var isDirectoryCreated = false

  private func warn(_ action: String, _ error: any Error) {
    let message = "tla-swift can't \(action) \(path): \(error)\n"
    FileHandle.standardError.write(Data(message.utf8))
  }

  init(directory: String, solvers: SolverLookups) {
    self.directory = directory
    self.path = (directory as NSString).appendingPathComponent("results")
    var identities: [Prover: [SolverIdentity]?] = [:]
    for backend in backends {
      let lookup =
        backend == "smt"
        ? findSmtSolver(solvers)
        : (solvers[backend]
          ?? .missing(MissingSolver(solver: backend, executable: backend, searchPath: "")))
      do {
        identities[backend] = try identifySolver(lookup)
      } catch {
        identities[backend] = nil
      }
    }
    self.identities = identities
    var loaded: [String: CachedResult] = [:]
    do {
      loaded = try readProofCacheResults(path)
    } catch {
      let message = "tla-swift can't read \(path): \(error)\n"
      FileHandle.standardError.write(Data(message.utf8))
    }
    self.results = loaded
  }

  private func key(_ fingerprint: String, _ method: Method) -> String? {
    guard let entry = identities[method.prover], let identity = entry else { return nil }
    return proofCacheKey(fingerprint, method, identity)
  }

  func find(_ fingerprint: String, _ method: Method) -> CachedResult? {
    guard let key = key(fingerprint, method), let result = results[key] else { return nil }
    return result.failure == nil || result.budget >= getBudget(method) ? result : nil
  }

  func add(_ fingerprint: String, _ method: Method, _ failure: String?) {
    guard let key = key(fingerprint, method) else { return }
    lock.lock()
    defer { lock.unlock() }
    guard isWritable else { return }
    let result = failure.map { "failed \(getBudget(method)) \($0)" } ?? "proved"
    do {
      if !isDirectoryCreated {
        try FileManager.default.createDirectory(
          atPath: directory, withIntermediateDirectories: true)
        isDirectoryCreated = true
      }
      // Node can stop halfway through a line, so each result starts on a new one.
      let line = "\n\(key) \(result)"
      if FileManager.default.fileExists(atPath: path) {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line.utf8))
      } else {
        try Data(line.utf8).write(to: URL(fileURLWithPath: path))
      }
    } catch {
      isWritable = false
      warn("write", error)
    }
  }
}

func openProofCache(_ directory: String, _ solvers: SolverLookups) -> ProofCache {
  ProofCache(directory: directory, solvers: solvers)
}
