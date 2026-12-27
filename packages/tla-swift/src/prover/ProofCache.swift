import Foundation

struct CachedResult {
  let budget: Double
  let failure: String?
}

private func sha256Hex(_ text: String) -> String {
  let k: [UInt32] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
    0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
    0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
    0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
    0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
    0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
    0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
    0xc67178f2,
  ]
  var h: [UInt32] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
    0x5be0cd19,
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
    var a = h[0], b = h[1], c = h[2], d = h[3]
    var e = h[4], f = h[5], g = h[6], hh = h[7]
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

private let PROOF_CACHE_BUILD_ID = ""

private struct SolverIdentity {
  let path: String
  let size: Int
  let mtimeMs: Double
}

private func identifySolver(_ lookup: SolverLookup) -> [SolverIdentity]? {
  guard case .installed(let installed) = lookup else { return nil }
  return installed.paths.map { path in
    let attributes = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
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
  _ fingerprint: String, _ method: ProofMethod, _ identity: [SolverIdentity]?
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
    "[\(cacheJSONString(PROOF_CACHE_BUILD_ID)),\(cacheJSONString(fingerprint)),\(cacheJSONString(method.prover)),\(tactic),\(rlimitChoice),\(identityJSON)]"
  return sha256Hex(source)
}

private func readProofCacheResults(_ path: String) -> [String: CachedResult] {
  var results: [String: CachedResult] = [:]
  guard FileManager.default.fileExists(atPath: path),
    let text = try? String(contentsOfFile: path, encoding: .utf8)
  else { return results }
  for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
    let lineText = String(line)
    guard lineText.count >= 66 else { continue }
    let prefix = String(lineText.prefix(64))
    guard prefix.allSatisfy({ $0.isHexDigit && $0.isLowercase || $0.isNumber }),
      lineText.dropFirst(64).first == " "
    else { continue }
    let suffix = String(lineText.dropFirst(65))
    if suffix == "proved" {
      results[prefix] = CachedResult(budget: 0, failure: nil)
      continue
    }
    guard suffix.hasPrefix("failed ") else { continue }
    let rest = String(suffix.dropFirst("failed ".count))
    guard let space = rest.firstIndex(of: " ") else { continue }
    guard let budget = Double(rest[..<space]) else { continue }
    results[prefix] = CachedResult(budget: budget, failure: String(rest[rest.index(after: space)...]))
  }
  return results
}

final class ProofCache {
  let directory: String
  let path: String
  private let identities: [Backend: [SolverIdentity]?]
  private let results: [String: CachedResult]
  private var isWritable = true
  private var isDirectoryCreated = false

  init(directory: String, solvers: SolverLookups) {
    self.directory = directory
    self.path = (directory as NSString).appendingPathComponent("results")
    var identities: [Backend: [SolverIdentity]?] = [:]
    for backend in BACKENDS {
      let lookup = backend == .smt ? findSmtSolver(solvers) : solvers[backend.solver!]!
      identities[backend] = identifySolver(lookup)
    }
    self.identities = identities
    self.results = readProofCacheResults(path)
  }

  private func key(_ fingerprint: String, _ method: ProofMethod) -> String? {
    guard let backend = Backend(rawValue: method.prover) else {
      if method.prover == "smt" { return proofCacheKey(fingerprint, method, identities[.smt]!) }
      return nil
    }
    return proofCacheKey(fingerprint, method, identities[backend]!)
  }

  func find(_ fingerprint: String, _ method: ProofMethod) -> CachedResult? {
    guard let key = key(fingerprint, method), let result = results[key] else { return nil }
    return result.failure == nil || result.budget >= getBudget(method) ? result : nil
  }

  func add(_ fingerprint: String, _ method: ProofMethod, _ failure: String?) {
    guard let key = key(fingerprint, method), isWritable else { return }
    let result = failure == nil ? "proved" : "failed \(getBudget(method)) \(failure!)"
    do {
      if !isDirectoryCreated {
        try FileManager.default.createDirectory(
          atPath: directory, withIntermediateDirectories: true)
        isDirectoryCreated = true
      }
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
    }
  }
}

func openProofCache(_ directory: String, _ solvers: SolverLookups) -> ProofCache {
  ProofCache(directory: directory, solvers: solvers)
}
