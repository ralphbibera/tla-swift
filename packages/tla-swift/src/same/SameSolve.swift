import Foundation

enum SameModelValue: Equatable {
  case int(SameIntegerValue)
  case bool(Bool)
  case string(String)
}

enum SameSolveResult {
  case unsat
  case sat([String: SameModelValue])
  case unknown
  case unavailable(String)
}

struct SameSolver {
  static let workLimit = 20_000_000

  static func solve(bad: SameTerm, symbols: [SameSymbol]) async -> SameSolveResult {
    let session: SolvingSession
    do {
      session = try startSolving(SolvingOptions(workers: 1))
    } catch {
      return .unavailable("it can't start a solver: \(error)")
    }
    defer { session.close() }

    guard case .installed(let installed) = session.solvers["z3"] else {
      return .unavailable(getMissingMessage("z3"))
    }

    var script: [String] = []
    script.append("(set-option :rlimit \(workLimit))")
    for symbol in symbols {
      switch symbol.sort {
      case .int: script.append("(declare-const \(symbol.name) Int)")
      case .bool: script.append("(declare-const \(symbol.name) Bool)")
      case .string: script.append("(declare-const \(symbol.name) String)")
      case .array(.int), .array(.bool):
        script.append("(declare-const \(symbol.name) (Array Int Int))")
        script.append("(assert (>= (select \(symbol.name) (- 1)) 0))")
      case .array:
        return .unavailable("it doesn't model arrays of these values in a proof yet")
      case .record:
        script.append("(declare-const \(symbol.name) (Array Int Int))")
      case .tuple:
        script.append("(declare-const \(symbol.name) (Array Int Int))")
      case .optional(.int), .optional(.bool):
        script.append("(declare-const \(symbol.name) Int)")
      case .optional:
        return .unavailable("it doesn't model optionals of these values in a proof yet")
      case .dictionary(let keySort, let valueSort):
        guard valueSort == .int || valueSort == .bool else {
          return .unavailable("it doesn't model dictionaries with these values in a proof yet")
        }
        if keySort == .string {
          script.append("(declare-const \(symbol.name) (Array String Int))")
        } else if keySort == .int || keySort == .bool {
          script.append("(declare-const \(symbol.name) (Array Int Int))")
        } else {
          return .unavailable("it doesn't model dictionaries with these keys in a proof yet")
        }
      }
    }
    for symbol in symbols where symbol.sort == .int {
      let integerType = symbol.integerType ?? .signed64
      let lower = SameTerm.integer(integerType.minimumText).smt()
      let upper = SameTerm.integer(integerType.maximumText).smt()
      script.append("(assert (and (>= \(symbol.name) \(lower)) (<= \(symbol.name) \(upper))))")
    }
    script.append("(assert \(bad.smt()))")
    script.append("(check-sat)")
    if !symbols.isEmpty {
      script.append("(get-value (\(symbols.map(\.name).joined(separator: " "))))")
    }
    let text = script.joined(separator: "\n") + "\n"

    do {
      let request = SolveRequest(
        backend: "z3",
        launch: .installed(installed),
        file: "same.smt2",
        text: text,
        timeLimitMs: 30_000,
        rlimit: workLimit,
        signal: CascadeSignal())
      let decision = try await session.solve(request)
      switch decision.verdict {
      case .unsat:
        return .unsat
      case .sat:
        return .sat(parseValues(decision.output, symbols: symbols))
      case .unknown:
        return .unknown
      }
    } catch {
      return .unknown
    }
  }

  private static func parseValues(
    _ output: String, symbols: [SameSymbol]
  ) -> [String: SameModelValue] {
    let pattern = #"\(([A-Za-z_][A-Za-z0-9_]*)\s+(\(-\s*\d+\)|-?\d+|true|false|"(?:[^"]|"")*")\)"#
    guard let expression = try? NSRegularExpression(pattern: pattern) else { return [:] }
    let range = NSRange(output.startIndex..., in: output)
    var result: [String: SameModelValue] = [:]
    for match in expression.matches(in: output, range: range) {
      guard let nameRange = Range(match.range(at: 1), in: output),
        let valueRange = Range(match.range(at: 2), in: output)
      else { continue }
      let name = String(output[nameRange])
      var value = String(output[valueRange])
      if value.hasPrefix("(-") {
        value = value.replacingOccurrences(of: " ", with: "")
        value = String(value.dropFirst(2).dropLast(1))
      }
      if value == "true" {
        result[name] = .bool(true)
      } else if value == "false" {
        result[name] = .bool(false)
      } else if value.hasPrefix("\"") && value.hasSuffix("\"") {
        let text = String(value.dropFirst().dropLast()).replacingOccurrences(
          of: "\"\"", with: "\"")
        result[name] = .string(text)
      } else if let number = Int64(value) {
        result[name] = .int(.signed(number))
      } else if let number = UInt64(value) {
        result[name] = .int(.unsigned(number))
      }
    }
    for symbol in symbols where result[symbol.name] == nil { return [:] }
    return result
  }
}
