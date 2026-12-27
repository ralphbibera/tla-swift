import Foundation

struct ProofSpan {
  let first: SyntaxToken
  let last: SyntaxToken
  var after = false

  init(_ first: SyntaxToken, _ last: SyntaxToken? = nil, after: Bool = false) {
    self.first = first
    self.last = last ?? first
    self.after = after
  }

  var coordinates: String {
    "\(first.line):\(first.column):\(last.endLine):\(last.endColumn + 1)"
  }

  var description: String {
    if after { return "line \(last.endLine), character \(last.endColumn + 1)" }
    if first.line != last.endLine {
      return
        "line \(first.line), character \(first.column) to line \(last.endLine), character \(last.endColumn)"
    }
    return first.column == last.endColumn
      ? "line \(first.line), character \(first.column)"
      : "line \(first.line), characters \(first.column)-\(last.endColumn)"
  }
}

struct ProofGap {
  let theorem: SyntaxToken
  let span: ProofSpan
  let omitted: Bool
}

struct ProofGoal {
  let span: ProofSpan
  let context: [String]
  let claim: String
  var text: String {
    context.isEmpty
      ? claim : "ASSUME " + context.joined(separator: ",\n       ") + "\nPROVE  " + claim
  }
}

func toolboxMessage(_ fields: [String]) {
  proofError("@!!BEGIN\n" + fields.map { "@!!\($0)\n" }.joined() + "@!!END\n")
}

struct ProofReport {
  let name: String
  let file: String
  let span: ProofSpan
  var gaps: [ProofGap] = []
  var goals: [ProofGoal?] = []
  var nestedCount = 0
  var nestedGaps: [ProofGap] = []
  var location: String { "File \"\(file)\", \(span.description)" }
  var missing: [ProofGap] {
    (gaps + nestedGaps).filter { !$0.omitted }.sorted { $0.span.first.line < $1.span.first.line }
  }
  var omitted: [ProofGap] {
    (gaps + nestedGaps).filter(\.omitted).sorted { $0.span.first.line < $1.span.first.line }
  }

  func summary() -> String {
    var lines = [
      "---- summary of module \"\(name)\" ----",
      "  obligations_count = \(goals.count + nestedCount)",
    ]
    if !missing.isEmpty { lines.append("  missing_proofs_count = \(missing.count)") }
    if !omitted.isEmpty { lines.append("  omitted_proofs_count = \(omitted.count)") }
    var counts: [String: Int] = [:]
    let groups = Dictionary(grouping: gaps, by: { $0.theorem.line })
    for line in groups.keys.sorted() {
      guard let group = groups[line], let token = group.first?.theorem else { continue }
      lines.append(
        "  ---- incomplete proof of theorem at line \(line), character \(token.column) ----")
      for kind in ["missing", "omitted"] {
        let selected = group.filter { $0.omitted == (kind == "omitted") }
        guard !selected.isEmpty else { continue }
        lines.append("    \(kind)_proofs_count = \(selected.count)")
        for gap in selected.sorted(by: { $0.span.first.line < $1.span.first.line }) {
          counts[kind, default: 0] += 1
          lines.append("    \(kind)_proof_\(counts[kind, default: 0]) at \(gap.span.description)")
        }
      }
      lines.append("  ====")
    }
    lines.append("====")
    return lines.joined(separator: "\n")
  }

  func emit(_ options: ProofArguments) -> Int {
    if options.has("--summary") { print(summary()) }
    let count = goals.compactMap { $0 }.count
    if options.toolbox {
      for (index, goal) in goals.enumerated() {
        guard let goal else { continue }
        var fields = [
          "type:obligation", "id:\(index + 1)", "loc:\(goal.span.coordinates)",
          "status:to be proved",
        ]
        if options.has("--printallobs") { fields.append("obl:\(goal.text)") }
        toolboxMessage(fields)
      }
      toolboxMessage(["type:obligationsnumber", "count:\(count)"])
    }
    guard options.has("--strict") else { return 0 }
    if !options.has("--summary") {
      for gap in missing + omitted {
        proofError(
          "\(gap.omitted ? "Omitted" : "Missing") proof at File \"\(file)\", \(gap.span.description)"
        )
      }
    }
    let incomplete = !gaps.isEmpty || !nestedGaps.isEmpty
    if incomplete {
      proofError(
        "\(location):\n[ERROR]: Proof incomplete in module \"\(name)\": \(missing.count) missing, \(omitted.count) omitted proof step(s)."
      )
    }
    let empty = (options.start > 0 || options.end < .max) && count == 0
    if empty {
      proofError("\(location):\n[ERROR]: No proof obligation found for the selected target.")
    }
    return incomplete ? 11 : empty ? 12 : 0
  }
}
