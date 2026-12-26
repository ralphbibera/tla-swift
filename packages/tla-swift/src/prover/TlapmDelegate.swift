import Foundation

enum ProofStatus: String {
  case proved
  case trivial
  case failed
  case unsupported
}

struct ProofObligation {
  let id: Int
  let location: String
  let text: String
  var status: ProofStatus
  var prover: String?
  var reason: String?
}

enum ProofOutcome {
  case proved(prover: String)
  case trivial
  case failed(reason: String)
  case unsupported(reason: String)
}

func makeProofObligation(_ obligation: PrintedObligation, _ outcome: ProofOutcome) -> ProofObligation {
  switch outcome {
  case .proved(let prover):
    return ProofObligation(
      id: obligation.id, location: formatLocus(obligation.locus), text: obligation.text,
      status: .proved, prover: prover)
  case .trivial:
    return ProofObligation(
      id: obligation.id, location: formatLocus(obligation.locus), text: obligation.text,
      status: .trivial)
  case .failed(let reason):
    return ProofObligation(
      id: obligation.id, location: formatLocus(obligation.locus), text: obligation.text,
      status: .failed, reason: reason)
  case .unsupported(let reason):
    return ProofObligation(
      id: obligation.id, location: formatLocus(obligation.locus), text: obligation.text,
      status: .unsupported, reason: reason)
  }
}

struct TlaMissingBackendError: Error, CustomStringConvertible {
  let message: String
  init(_ message: String) { self.message = message }
  var description: String { message }
}

struct TlapmRequest {
  let obligations: [PrintedObligation]
  let modules: [String: String]
  let rootName: String
  var workers: Int?
  var signal: CascadeSignal?
}

typealias ToolboxMessage = [String: String]

private func trimEndWhitespace(_ text: String) -> String {
  var end = text.endIndex
  while end > text.startIndex {
    let previous = text.index(before: end)
    let character = text[previous]
    if character.isWhitespace {
      end = previous
    } else {
      break
    }
  }
  return String(text[..<end])
}

private func readTlapmMessages(_ text: String) -> [ToolboxMessage] {
  text.components(separatedBy: "@!!BEGIN\n").dropFirst().map { chunk in
    let body: String
    if let end = chunk.range(of: "@!!END") {
      body = String(chunk[..<end.lowerBound])
    } else {
      body = chunk
    }
    var message: ToolboxMessage = [:]
    var currentKey: String?
    var currentValue = ""
    func flush() {
      if let key = currentKey {
        message[key] = trimEndWhitespace(currentValue)
      }
    }
    for line in body.components(separatedBy: "\n") {
      if line.hasPrefix("@!!") {
        flush()
        let field = String(line.dropFirst(3))
        if let colon = field.firstIndex(of: ":") {
          currentKey = String(field[..<colon])
          currentValue = String(field[field.index(after: colon)...])
        } else {
          currentKey = nil
          currentValue = ""
        }
      } else if currentKey != nil {
        currentValue += "\n" + line
      }
    }
    flush()
    return message
  }
}

private func getTlapmResult(
  _ obligation: PrintedObligation, _ messages: [ToolboxMessage], _ failure: String?
) -> ProofObligation {
  if let proved = messages.first(where: { $0["status"] == "proved" }) {
    return makeProofObligation(
      obligation, .proved(prover: proved["prover"] ?? "tlapm"))
  }
  if messages.contains(where: { $0["status"] == "trivial" }) {
    return makeProofObligation(obligation, .trivial)
  }
  let failed = messages.filter { $0["status"] == "failed" }
  let reason: String
  if failed.isEmpty {
    reason = "tlapm \(failure ?? "stopped") before it finished this obligation"
  } else {
    reason = failed.map { "\($0["prover"] ?? "tlapm") failed: \($0["reason"] ?? "")" }.joined(
      separator: ", ")
  }
  return makeProofObligation(obligation, .failed(reason: reason))
}

func proveWithTlapm(_ request: TlapmRequest) async throws -> [ProofObligation] {
  guard let tlapm = findTlapm(ProcessInfo.processInfo.environment) else {
    throw TlaMissingBackendError(
      "tlapm is not installed. Get TLAPS from \(TLAPS_WEBSITE) and put tlapm on the PATH.")
  }
  let workspace = try openWorkspace(request.signal)
  defer { workspace.close() }
  for (name, source) in request.modules {
    _ = try workspace.writeFile("\(name).tla", source)
  }
  let workers = request.workers ?? ProcessInfo.processInfo.activeProcessorCount
  let cacheDirectory = (workspace.directory as NSString).appendingPathComponent(".tlacache")
  let rootPath = (workspace.directory as NSString).appendingPathComponent("\(request.rootName).tla")
  let command = ProcessCommand(
    path: tlapm,
    args: [
      "--toolbox", "0", "0", "--threads", String(workers), "--cache-dir", cacheDirectory, "-I",
      workspace.directory, rootPath,
    ])
  let result = try await runPipeline([command], ProcessOptions(signal: workspace.signal))
  var grouped: [String: [ToolboxMessage]] = [:]
  for message in readTlapmMessages(result.errorOutput) {
    let key = "\(message["id"] ?? "") \(message["loc"] ?? "")"
    grouped[key, default: []].append(message)
  }
  return try request.obligations.map { obligation in
    let key = "\(obligation.id) \(formatLocus(obligation.locus))"
    guard let found = grouped[key] else {
      let detail = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
      let output = detail.isEmpty
        ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : detail
      throw TlaProverError(
        "tlapm has no obligation \(obligation.id) at \(formatLocus(obligation.locus)): \(output)")
    }
    return getTlapmResult(obligation, found, result.failure)
  }
}
