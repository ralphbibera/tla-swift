/// tla-ts src/typescript/same/solve.ts
import Foundation

final class SamePortComparisonError: TlaError, @unchecked Sendable {}

enum SamePortAnswer {
  case impossible
  case possible(SamePortAssignment)
  case unknown
}

typealias SamePortSolve = ([SamePortTerm]) async throws -> SamePortAnswer

let samePortDefaultWorkLimit = 20_000_000

private func compileRegex(
  _ pattern: String, options: NSRegularExpression.Options = []
) throws -> NSRegularExpression {
  do {
    return try NSRegularExpression(pattern: pattern, options: options)
  } catch {
    throw TlaInvariantError("Invalid regex pattern \(pattern): \(error)")
  }
}

private func readFloat(_ text: String) throws -> Double {
  if text.contains("NaN") { return .nan }
  if text.contains("+oo") { return .infinity }
  if text.contains("-oo") { return -.infinity }
  if text.contains("+zero") { return 0 }
  if text.contains("-zero") { return -0.0 }
  var bits = ""
  let nsText = text as NSString
  let bitChunkPattern = try compileRegex(#"#([bx])([0-9a-f]+)"#)
  let matches = bitChunkPattern.matches(
    in: text, range: NSRange(location: 0, length: nsText.length))
  for match in matches {
    let prefix = nsText.substring(with: match.range(at: 1))
    let digits = nsText.substring(with: match.range(at: 2))
    if prefix == "b" {
      bits += digits
    } else {
      for unit in digits.utf8 {
        guard let nibble = Int(String(UnicodeScalar(unit)), radix: 16) else { continue }
        let binary = String(nibble, radix: 2)
        bits += String(repeating: "0", count: max(0, 4 - binary.count)) + binary
      }
    }
  }
  if bits.count != 64 {
    throw TlaInvariantError("The solver's number \(text) has no 64 bits")
  }
  guard let pattern = UInt64(bits, radix: 2) else {
    throw TlaInvariantError("The solver's number \(text) has no 64 bits")
  }
  return Double(bitPattern: pattern)
}

private func decodeSmtString(_ text: String) throws -> [UInt16] {
  let units = Array(text.utf16)
  guard units.count >= 2 else { return [] }
  let inner = String(decoding: units[1..<(units.count - 1)], as: UTF16.self)
  let unescapedQuotes = inner.replacingOccurrences(of: "\"\"", with: "\"")
  let nsText = unescapedQuotes as NSString
  let unicodeEscapePattern = try compileRegex(#"\\u\{([0-9a-f]+)\}"#)
  let matches = unicodeEscapePattern.matches(
    in: unescapedQuotes, range: NSRange(location: 0, length: nsText.length))
  if matches.isEmpty { return Array(unescapedQuotes.utf16) }
  var result: [UInt16] = []
  var cursor = 0
  for match in matches {
    let full = match.range
    if full.location > cursor {
      let chunk = nsText.substring(with: NSRange(location: cursor, length: full.location - cursor))
      result.append(contentsOf: chunk.utf16)
    }
    let hex = nsText.substring(with: match.range(at: 1))
    if let code = UInt16(hex, radix: 16) {
      result.append(code)
    }
    cursor = full.location + full.length
  }
  if cursor < nsText.length {
    result.append(contentsOf: nsText.substring(from: cursor).utf16)
  }
  return result
}

private func readConstant(_ term: SamePortTerm, _ text: String) throws -> SamePortConstant {
  if term.sort == .bool { return .bool(text == "true") }
  if term.sort == .num { return .number(try readFloat(text)) }
  return .string(try decodeSmtString(text))
}

private func readAssignment(
  _ output: String, _ symbols: [SamePortTerm]
) throws -> SamePortAssignment {
  let nsOutput = output as NSString
  let assignmentSplitPattern = try compileRegex(#"^\(\("#, options: [.anchorsMatchLines])
  let matches = assignmentSplitPattern.matches(
    in: output, range: NSRange(location: 0, length: nsOutput.length))
  var values: [String] = []
  for index in 0..<matches.count {
    let start = matches[index].range.location + matches[index].range.length
    let end = index + 1 < matches.count ? matches[index + 1].range.location : nsOutput.length
    values.append(nsOutput.substring(with: NSRange(location: start, length: end - start)))
  }
  let assignment = SamePortAssignment()
  for (index, symbol) in symbols.enumerated() {
    guard index < values.count else {
      throw TlaInvariantError("Missing solver value for \(samePortGetName(symbol))")
    }
    var trimmed = values[index]
    while let last = trimmed.last,
      last == " " || last == "\t" || last == "\n" || last == "\r"
    {
      trimmed.removeLast()
    }
    let units = Array(trimmed.utf16)
    let start = samePortGetName(symbol).utf16.count + 1
    let end = units.count - 2
    let text =
      (start <= end && start >= 0 && end <= units.count)
      ? String(decoding: units[start..<end], as: UTF16.self) : ""
    assignment.set(symbol, try readConstant(symbol, text))
  }
  return assignment
}

struct SamePortSolver {
  let solve: SamePortSolve
  let close: () -> Void
}

private final class SamePortSolverState {
  var workLeft: Int
  let z3: InstalledSolver
  let workspace: ProverWorkspace
  let subject: String

  init(_ workLimit: Int, _ z3: InstalledSolver, _ workspace: ProverWorkspace, _ subject: String) {
    workLeft = workLimit
    self.z3 = z3
    self.workspace = workspace
    self.subject = subject
  }

  private func runZ3(
    _ script: String, _ isReadingValues: Bool
  ) async throws -> (status: String, work: Int, rest: String) {
    let path = try workspace.writeFile("query.smt2", script)
    let commands = getCommands(.installed(z3), path: path)
    let result: ProcessResult
    do {
      result = try await runPipeline(commands, ProcessOptions(signal: workspace.signal))
    } catch let error as TlaProverError {
      throw SamePortComparisonError("\(subject): it can't run Z3: \(try error.message)")
    }
    let nsOutput = result.output as NSString
    let statusPattern = try compileRegex(#"^(sat|unsat|unknown)\r?\n\(:rlimit (\d+)\)\r?\n"#)
    let found = statusPattern.firstMatch(
      in: result.output, range: NSRange(location: 0, length: nsOutput.length))
    guard result.ending == .complete, result.failure == nil, let found else {
      let detail =
        result.failure == nil
        ? "stopped before the end of its answer" : describeFailure(result)
      throw SamePortComparisonError("\(subject): Z3 \(detail)")
    }
    let status = nsOutput.substring(with: found.range(at: 1))
    let work = Int(nsOutput.substring(with: found.range(at: 2))) ?? 0
    let rest = nsOutput.substring(from: found.range.location + found.range.length)
    if !isReadingValues && !rest.isEmpty {
      throw SamePortComparisonError("\(subject): Z3 wrote more than its answer")
    }
    return (status, work, rest)
  }

  private func run(
    _ claims: [SamePortTerm], _ terms: [SamePortTerm], _ isExact: Bool
  ) async throws -> SamePortAnswer {
    if workLeft <= 0 { return .unknown }
    var lines = [
      "(set-option :encoding bmp)",
      "(set-option :rlimit \(workLeft))",
      samePortFormatScript(terms, isExact),
    ]
    for claim in claims { lines.append("(assert \(samePortGetName(claim)))") }
    lines.append("(check-sat)")
    lines.append("(get-info :rlimit)\n")
    let script = lines.joined(separator: "\n")
    let checked = try await runZ3(script, false)
    workLeft -= checked.work
    if checked.status == "unsat" { return .impossible }
    if checked.status == "unknown" { return .unknown }
    let symbols = terms.filter {
      if case .symbol = $0.kind { return true }
      return false
    }
    let reads = symbols.map { "(get-value (\(samePortGetName($0))))\n" }.joined()
    let valued = try await runZ3(script + reads, true)
    return valued.status == "sat"
      ? .possible(try readAssignment(valued.rest, symbols)) : .unknown
  }

  func solve(_ claims: [SamePortTerm]) async throws -> SamePortAnswer {
    let terms = samePortGetSubterms(claims)
    if samePortHasCostlyTerms(terms) {
      let answer = try await run(claims, terms, false)
      if case .impossible = answer { return answer }
      if case .possible(let assignment) = answer {
        let values = try samePortEvaluateTerms(terms, assignment)
        if claims.allSatisfy({ values.get($0)?.isTrue == true }) { return answer }
      }
    }
    return try await run(claims, terms, true)
  }
}

func samePortCreateSolver(_ workLimit: Int, _ subject: String) throws -> SamePortSolver {
  let lookups = findSolvers(ProcessInfo.processInfo.environment)
  guard case .installed(let z3)? = lookups["z3"] else {
    throw SamePortComparisonError("\(subject): \(getMissingMessage("z3"))")
  }
  let workspace = try openWorkspace(nil)
  let state = SamePortSolverState(workLimit, z3, workspace, subject)
  return SamePortSolver(
    solve: { claims in try await state.solve(claims) },
    close: { workspace.close() })
}
