/// tla-ts src/prover/tlapm/delegate.ts
import Foundation

struct TlapmRequest {
  let obligations: [PrintedObligation]
  let modules: OrderedMap<String, String>
  let rootName: String
  var workers: Int?
  var signal: CascadeSignal?
}

typealias ToolboxMessage = OrderedMap<String, String>

private let beginMarker = Array("@!!BEGIN\n".utf16)
private let endMarker = Array("@!!END".utf16)
private let fieldMarker = Array("@!!".utf16)

private func isJsLineTerminator(_ unit: UInt16) -> Bool {
  unit == 0x0a || unit == 0x0d || unit == 0x2028 || unit == 0x2029
}

private func isJsWhitespace(_ unit: UInt16) -> Bool {
  (0x09...0x0d).contains(unit) || unit == 0x20 || unit == 0xa0 || unit == 0x1680
    || (0x2000...0x200a).contains(unit) || unit == 0x2028 || unit == 0x2029
    || unit == 0x202f || unit == 0x205f || unit == 0x3000 || unit == 0xfeff
}

private func trimEndJs(_ units: ArraySlice<UInt16>) -> String {
  var end = units.endIndex
  while end > units.startIndex && isJsWhitespace(units[end - 1]) { end -= 1 }
  return String(decoding: units[units.startIndex..<end], as: UTF16.self)
}

private func trimJs(_ text: String) -> String {
  let units = Array(text.utf16)
  var start = 0
  while start < units.count && isJsWhitespace(units[start]) { start += 1 }
  var end = units.count
  while end > start && isJsWhitespace(units[end - 1]) { end -= 1 }
  return String(decoding: units[start..<end], as: UTF16.self)
}

private func findUnits(_ haystack: ArraySlice<UInt16>, _ needle: [UInt16]) -> Int? {
  guard haystack.count >= needle.count else { return nil }
  let limit = haystack.endIndex - needle.count
  var index = haystack.startIndex
  while index <= limit {
    if haystack[index..<(index + needle.count)].elementsEqual(needle) { return index }
    index += 1
  }
  return nil
}

private func splitUnits(_ units: [UInt16], _ separator: [UInt16]) -> [ArraySlice<UInt16>] {
  var parts: [ArraySlice<UInt16>] = []
  var start = 0
  var index = 0
  while index + separator.count <= units.count {
    if units[index..<(index + separator.count)].elementsEqual(separator) {
      parts.append(units[start..<index])
      index += separator.count
      start = index
    } else {
      index += 1
    }
  }
  parts.append(units[start...])
  return parts
}

private func splitFieldLines(_ body: ArraySlice<UInt16>) -> [ArraySlice<UInt16>] {
  var parts: [ArraySlice<UInt16>] = []
  var start = body.startIndex
  var index = body.startIndex
  while index + fieldMarker.count <= body.endIndex {
    let atLineStart = index == body.startIndex || isJsLineTerminator(body[index - 1])
    if atLineStart && body[index..<(index + fieldMarker.count)].elementsEqual(fieldMarker) {
      parts.append(body[start..<index])
      index += fieldMarker.count
      start = index
    } else {
      index += 1
    }
  }
  parts.append(body[start..<body.endIndex])
  return parts
}

private func readMessages(_ text: String) -> [ToolboxMessage] {
  let units = Array(text.utf16)
  return splitUnits(units, beginMarker).dropFirst().map { message in
    let bodyEnd: Int
    if let found = findUnits(message, endMarker) {
      bodyEnd = found
    } else {
      bodyEnd = message.isEmpty ? message.startIndex : message.endIndex - 1
    }
    let result = ToolboxMessage()
    for field in splitFieldLines(message[message.startIndex..<bodyEnd]).dropFirst() {
      if let colon = field.firstIndex(of: 58) {
        let key = String(decoding: field[field.startIndex..<colon], as: UTF16.self)
        let value = trimEndJs(field[field.index(after: colon)..<field.endIndex])
        result.set(key, value)
      } else {
        let keyEnd = field.isEmpty ? field.startIndex : field.endIndex - 1
        let key = String(decoding: field[field.startIndex..<keyEnd], as: UTF16.self)
        result.set(key, trimEndJs(field))
      }
    }
    return result
  }
}

private func getResult(
  _ obligation: PrintedObligation,
  _ messages: [ToolboxMessage],
  _ failure: String?
) throws -> ProofObligation {
  if let proved = messages.first(where: { $0.get("status") == "proved" }) {
    return try makeProofObligation(obligation, .proved(prover: proved.get("prover") ?? "tlapm"))
  }
  if messages.contains(where: { $0.get("status") == "trivial" }) {
    return try makeProofObligation(obligation, .trivial)
  }
  let failed = messages.filter { $0.get("status") == "failed" }
  let reason =
    failed.isEmpty
    ? "tlapm \(failure ?? "stopped") before it finished this obligation"
    : failed.map {
      "\($0.get("prover") ?? "undefined") failed: \($0.get("reason") ?? "undefined")"
    }.joined(separator: ", ")
  return try makeProofObligation(obligation, .failed(reason: reason))
}

func proveWithTlapm(_ request: TlapmRequest) async throws -> [ProofObligation] {
  guard let tlapm = findTlapm(ProcessInfo.processInfo.environment) else {
    throw TlaMissingBackendError(
      "tlapm is not installed. Get TLAPS from \(tlapsWebsite) and put tlapm on the PATH.")
  }
  let workspace = try openWorkspace(request.signal)
  defer { workspace.close() }
  for (name, source) in request.modules.entries {
    _ = try workspace.writeFile("\(name).tla", source)
  }
  let workers = request.workers ?? ProcessInfo.processInfo.activeProcessorCount
  let cacheDirectory = "\(workspace.directory)/.tlacache"
  let rootPath = "\(workspace.directory)/\(request.rootName).tla"
  let result = try await runPipeline(
    [
      ProcessCommand(
        path: tlapm,
        args: [
          "--toolbox", "0", "0",
          "--threads", String(workers),
          "--cache-dir", cacheDirectory,
          "-I", workspace.directory,
          rootPath,
        ])
    ],
    ProcessOptions(signal: workspace.signal))
  let messages = OrderedMap<String, [ToolboxMessage]>()
  for message in readMessages(result.errorOutput) {
    let key = "\(message.get("id") ?? "") \(message.get("loc") ?? "")"
    var group = messages.get(key) ?? []
    group.append(message)
    messages.set(key, group)
  }
  return try request.obligations.map { obligation in
    let locus = formatLocus(obligation.locus)
    let key = "\(obligation.id) \(locus)"
    guard let found = messages.get(key) else {
      let stderr = trimJs(result.errorOutput)
      let detail = stderr.isEmpty ? trimJs(result.output) : stderr
      throw TlaProverError("tlapm has no obligation \(obligation.id) at \(locus): \(detail)")
    }
    return try getResult(obligation, found, result.failure)
  }
}
