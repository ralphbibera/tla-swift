/// tla-ts src/typescript/spec/export-lines.ts

struct ExportCounts {
  let called: Int
  let functions: Int
  let calledOnLiterals: Int
  let partlyChecked: Int
}

let skippedExportPrefix = "tla-ts calls no "

func getExportLines(_ counts: ExportCounts, _ name: String) -> (uncalled: String?, skipped: String?)
{
  var reasons: [String] = []
  if counts.called != 0 {
    if counts.called + counts.partlyChecked < counts.functions {
      reasons.append(
        "why it calls none of the \(counts.partlyChecked > 0 ? "rest" : "others")")
    }
    if counts.partlyChecked > 0 {
      reasons.append(
        "which \(counts.partlyChecked) it called only in the first states of their class")
    }
    if counts.calledOnLiterals > 0 {
      reasons.append(
        "which \(counts.calledOnLiterals) it calls only on the program's own literal calls")
    }
  }
  let uncalled: String?
  if counts.called != 0 {
    uncalled = nil
  } else if counts.partlyChecked > 0 {
    uncalled =
      "tla-ts can't check any export of \(name) in every state, for the reasons above"
  } else if counts.functions == 0 {
    uncalled =
      "tla-ts can't check any export of \(name): it calls only the functions that a module exports by name, and \(name) exports none"
  } else {
    uncalled =
      "tla-ts can't check any export of \(name): it calls no function that it exports, for the reasons above"
  }
  let skipped: String? =
    reasons.isEmpty
    ? nil
    : "tla-ts checks \(counts.called) of the \(counts.functions) functions that \(name) exports: the lines above say \(reasons.joined(separator: ", and "))"
  return (uncalled: uncalled, skipped: skipped)
}
