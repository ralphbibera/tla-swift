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

/// Compares the typed engine with the general engine on `count` random models, from model `start` on.
func compareTypedModels(checker: [String], count: Int, seed: Int, start: Int) throws -> Bool {
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-typed-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  var random = SeededRandom(seed: seed)
  var acceptedCount = 0
  var handoverCount = 0
  var violatedCount = 0
  var differences = 0
  for index in 0..<count {
    let model = generateModel(&random)
    if index < start { continue }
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
        if typed.errors.contains("TLA_TYPED_ACCEPTED") { acceptedCount += 1 }
        if expected.exitCode != 0 { violatedCount += 1 }
      }
      if typed.errors.contains("TLA_TYPED_HANDED_OVER") { handoverCount += 1 }
      if typed.run == expected && typed.run.exitCode != nil { continue }
      differences += 1
      if differences <= 5 {
        print("DIFFERENCE \(index) \(mode)\n\(model.source)\(model.configuration)")
        print("typed exit \(typed.run.exitCode ?? -1)\ngeneral exit \(expected.exitCode ?? -1)")
        for change in typed.run.output.difference(from: expected.output) {
          switch change {
          case .insert(_, let line, _): print("typed   \(line)")
          case .remove(_, let line, _): print("general \(line)")
          }
        }
      }
    }
    if (index + 1) % 200 == 0 {
      print("\(index + 1)/\(count): \(acceptedCount) typed, \(differences) differences")
    }
  }
  print(
    "checked \(count - start) models; typed accepted \(acceptedCount); handed over in \(handoverCount) runs; violated \(violatedCount); differences \(differences)"
  )
  return differences == 0 && acceptedCount > 0 && handoverCount > 0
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
      "-fp", "0", "-seed", "1", "-workers", "\(mode.workers)", "-config", configuration.path,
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
  return lines(of: text)
}
