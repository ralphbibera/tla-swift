import Foundation

private struct ModelRun: Equatable {
  let exitCode: Int32?
  let output: [String]
}

private struct ModelMode {
  var isTraced = false
  var workers = 1
  var handover: String?
}

private struct ModelReport {
  var isAccepted = false
  var isViolated = false
  var handoverCount = 0
  var differences: [String] = []
}

/// Compares the typed engine with the general engine on `count` random models, from model `start` on.
func compareTypedModels(
  checker: [String], count: Int, seed: Int, start: Int, jobs: Int
) throws -> Bool {
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-typed-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  var random = SeededRandom(seed: seed)
  let models = (0..<count).map { ($0, generateModel(&random)) }.dropFirst(start)
  var total = ModelReport()
  for first in stride(from: models.startIndex, to: models.endIndex, by: 200) {
    let batch = Array(models[first..<min(first + 200, models.endIndex)])
    let reports = try runInParallel(batch, jobs: jobs) { item in
      let (index, model) = item
      let folder = directory.appendingPathComponent("\(index)")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: folder) }
      return try compare(model, index, checker, in: folder)
    }
    for report in reports {
      for text in report.differences.prefix(max(5 - total.differences.count, 0)) { print(text) }
      total.differences += report.differences
      total.handoverCount += report.handoverCount
    }
    let accepted = reports.filter(\.isAccepted).count
    let violated = reports.filter(\.isViolated).count
    print(
      "models \(batch[0].0) to \(batch[batch.count - 1].0): \(accepted) typed, \(violated) violated, \(total.handoverCount) handovers and \(total.differences.count) differences so far"
    )
    total.isAccepted = total.isAccepted || accepted > 0
  }
  return total.differences.isEmpty && total.isAccepted && total.handoverCount > 0
}

private func compare(
  _ model: TypedModel, _ index: Int, _ checker: [String], in directory: URL
) throws -> ModelReport {
  var report = ModelReport()
  var modes = [
    ModelMode(), ModelMode(handover: model.handover), ModelMode(workers: model.workers),
    ModelMode(workers: model.workers, handover: model.handover),
  ]
  if index % 4 == 0 { modes.append(ModelMode(isTraced: true)) }
  var general: [Int: ModelRun] = [:]
  for mode in modes {
    let typed = try run(model, checker, in: directory, isTyped: true, mode)
    let expected: ModelRun
    if !mode.isTraced, let known = general[mode.workers] {
      expected = known
    } else {
      expected = try run(model, checker, in: directory, isTyped: false, mode).run
      if !mode.isTraced { general[mode.workers] = expected }
    }
    if mode.workers == 1 && mode.handover == nil && !mode.isTraced {
      report.isAccepted = typed.errors.contains("TLA_TYPED_ACCEPTED")
      report.isViolated = expected.exitCode != 0
    }
    if typed.errors.contains("TLA_TYPED_HANDED_OVER") { report.handoverCount += 1 }
    if typed.run == expected && typed.run.exitCode != nil { continue }
    var lines = ["DIFFERENCE \(index) \(mode)\n\(model.source)\(model.configuration)"]
    lines.append("typed exit \(typed.run.exitCode ?? -1)")
    lines.append("general exit \(expected.exitCode ?? -1)")
    for change in typed.run.output.difference(from: expected.output) {
      switch change {
      case .insert(_, let line, _): lines.append("typed   \(line)")
      case .remove(_, let line, _): lines.append("general \(line)")
      }
    }
    report.differences.append(lines.joined(separator: "\n"))
  }
  return report
}

private func run(
  _ model: TypedModel, _ checker: [String], in directory: URL, isTyped: Bool, _ mode: ModelMode
) throws -> (run: ModelRun, errors: String) {
  let source = directory.appendingPathComponent("M.tla")
  let configuration = directory.appendingPathComponent("M.cfg")
  let states = directory.appendingPathComponent("states")
  try writeText(model.source, to: source)
  try writeText(model.configuration, to: configuration)
  try? FileManager.default.removeItem(at: states)
  let environment =
    ["env", "-u", "TLA_DISABLE_TYPED", "-u", "TLA_TYPED_HANDOVER", "TLA_TYPED_DIAGNOSTICS=1"]
    + (isTyped ? [] : ["TLA_DISABLE_TYPED=1"])
    + (mode.handover.map { isTyped ? ["TLA_TYPED_HANDOVER=\($0)"] : [] } ?? [])
  let result = try runCommand(
    environment + checker + (mode.isTraced ? [] : ["-noGenerateSpecTE"]) + [
      "-fp", "0", "-seed", "1", "-lncheck", "final", "-workers", "\(mode.workers)", "-config",
      configuration.path,
      "-metadir", states.path, source.path,
    ], in: directory, timeout: 60)
  return (
    ModelRun(exitCode: result.exitCode, output: try withoutVaryingTexts(result.output, mode)),
    result.errorOutput
  )
}

/// The output without the texts that differ from run to run.
private func withoutVaryingTexts(_ output: String, _ mode: ModelMode) throws -> [String] {
  var replacements = [
    (#"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#, "<time>"),
    (#"Finished in \d+s at .*"#, "Finished in <duration>"),
    (#"seed -?\d+"#, "seed <seed>"),
    (#"\[pid: \d+\]"#, "[pid]"),
    (#"TLC2 Version .*"#, "TLC2 Version"),
    (#"TTrace_\d+"#, "TTrace_<time>"),
  ]
  if mode.workers > 1 {
    // The worker that comes first to a state counts it, so the runs of one engine differ too.
    replacements.append((#"The average outdegree of .*"#, "The average outdegree"))
  }
  var text = output
  for (pattern, replacement) in replacements {
    text = try Pattern(pattern).replacingMatches(in: text, with: replacement)
  }
  // A run of more than three seconds reports its progress.
  return lines(of: text).filter { !($0.hasPrefix("Progress(") && $0.contains(" s/min)")) }
}
