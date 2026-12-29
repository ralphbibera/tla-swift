/// tla-ts src/cli/same.ts
import Foundation

enum SameAssumption: String, CaseIterable {
  case dense
  case plain
  case object
  case declared
  case narrow

  var description: String {
    switch self {
    case .dense: return "arrays have no holes"
    case .plain: return "no argument has a getter or is a proxy"
    case .object: return "no argument is a function or an array where its type is an object's"
    case .declared:
      return "each object argument has just the properties of its type, in that order"
    case .narrow: return "each argument has a type that both functions take"
    }
  }
}

struct SameFunctionReference {
  let path: String
  let name: String
  let label: String
}

struct SameCallReplay {
  let text: String
  let identities: String
}

enum SameComparison {
  case same(assumptions: Set<SameAssumption>)
  case different(given: String, left: SameCallReplay, right: SameCallReplay)
}

private func parseSameReference(_ text: String) throws -> SameFunctionReference {
  let units = Array(text.utf16)
  guard let split = units.lastIndex(of: 0x3a), split >= 1, split < units.count - 1 else {
    throw TlaError("\(text) isn't a <file>:<function>")
  }
  let filePart = String(decoding: units[..<split], as: UTF16.self)
  let namePart = String(decoding: units[(split + 1)...], as: UTF16.self)
  let resolved = URL(fileURLWithPath: filePart).standardizedFileURL.path
  return SameFunctionReference(path: resolved, name: namePart, label: text)
}

private func formatSameAssumptions(_ assumptions: Set<SameAssumption>) -> [String] {
  var listed = SameAssumption.allCases.filter { assumptions.contains($0) }.map(\.description)
  guard let last = listed.popLast() else { return [] }
  let body = listed.isEmpty ? last : "\(listed.joined(separator: ", ")), and \(last)"
  return ["  Assumed: \(body)."]
}

private func formatSameComparison(_ comparison: SameComparison, _ left: String, _ right: String)
  -> [String]
{
  switch comparison {
  case .same(let assumptions):
    return [
      "same: \(left) and \(right) do the same for every input"
    ] + formatSameAssumptions(assumptions)
  case .different(let given, let leftReplay, let rightReplay):
    var identities: [String] = []
    if !leftReplay.identities.isEmpty {
      identities.append("in \(left) \(leftReplay.identities)")
    }
    if !rightReplay.identities.isEmpty {
      identities.append("in \(right) \(rightReplay.identities)")
    }
    var lines = [
      "different: \(left) and \(right) differ for (\(given))",
      "  \(left) \(leftReplay.text)",
      "  \(right) \(rightReplay.text)",
    ]
    if leftReplay.text == rightReplay.text {
      lines.append("  Same values, but \(identities.joined(separator: ", and ")).")
    }
    return lines
  }
}

func runSame(_ args: [String]) throws -> Int {
  let parsed = sameCommand.parse(args)
  if parsed.positionals.count != 2 || !parsed.unknown.isEmpty {
    throw TlaError("Usage: \(sameCommand.usage)")
  }
  _ = try parsed.positionals.map(parseSameReference)
  let output = SameCommand.run(arguments: parsed.positionals)
  if !output.stdout.isEmpty { writeStdout(output.stdout) }
  if !output.stderr.isEmpty { writeStderr(output.stderr) }
  return Int(output.status)
}
