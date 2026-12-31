import Foundation

private struct ModelRun: Equatable {
  let exitCode: Int32?
  let output: [String]
}

/// Compares the typed engine with the general engine on `count` random models, from model `start` on.
func compareTypedModels(checker: URL, count: Int, seed: Int, start: Int) throws -> Bool {
  let files = FileManager.default
  let directory = files.temporaryDirectory.appendingPathComponent("tla-typed-\(UUID().uuidString)")
  try files.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? files.removeItem(at: directory) }
  var random = SeededRandom(seed: seed)
  var acceptedCount = 0
  var differences = 0
  for index in 0..<count {
    let model = generateModel(&random)
    if index < start { continue }
    let typed = try run(model, checker, in: directory, isTyped: true)
    let general = try run(model, checker, in: directory, isTyped: false)
    if typed.isAccepted {
      acceptedCount += 1
      if typed.run.exitCode == 0 {
        let traced = try run(model, checker, in: directory, isTyped: true, generateTrace: true)
        let tracedGeneral = try run(
          model, checker, in: directory, isTyped: false, generateTrace: true)
        if !traced.isAccepted || traced.run != tracedGeneral.run {
          differences += 1
          print(
            "DIFFERENCE \(index) with trace generation, typed engine used: \(traced.isAccepted)")
          print(model.source)
          print("traced \(traced.run)\ngeneral \(tracedGeneral.run)")
        }
      }
    }
    if typed.run != general.run || typed.run.exitCode == nil {
      differences += 1
      if differences <= 5 {
        print("DIFFERENCE \(index), typed engine used: \(typed.isAccepted)")
        print(model.source)
        print("typed \(typed.run)\ngeneral \(general.run)")
      }
    }
    if (index + 1) % 200 == 0 {
      print("\(index + 1)/\(count): \(acceptedCount) typed, \(differences) differences")
    }
  }
  print("checked \(count) models; typed accepted \(acceptedCount); differences \(differences)")
  return differences == 0 && acceptedCount > 0
}

private func run(
  _ model: TypedModel, _ checker: URL, in directory: URL, isTyped: Bool, generateTrace: Bool = false
) throws -> (
  run: ModelRun, isAccepted: Bool
) {
  let source = directory.appendingPathComponent("M.tla")
  let configuration = directory.appendingPathComponent("M.cfg")
  let states = directory.appendingPathComponent("states")
  try writeText(model.source, to: source)
  try writeText(model.configuration, to: configuration)
  try? FileManager.default.removeItem(at: states)
  let environment =
    ["env", "-u", "TLA_VERIFY_FAST", "-u", "TLA_VERIFY_FASTPATH", "-u", "TLA_DISABLE_TYPED"]
    + ["TLA_TYPED_DIAGNOSTICS=1"] + (isTyped ? [] : ["TLA_DISABLE_TYPED=1"])
  let result = try runCommand(
    environment + [checker.path] + (generateTrace ? [] : ["-noGenerateSpecTE"]) + [
      "-fp", "0", "-seed", "1", "-config", configuration.path,
      "-metadir", states.path, source.path,
    ], in: directory, timeout: 20)
  return (
    ModelRun(exitCode: result.exitCode, output: try withoutTimes(result.output)),
    result.errorOutput.contains("TLA_TYPED_ACCEPTED")
  )
}

/// The output without the texts that differ from run to run.
private func withoutTimes(_ output: String) throws -> [String] {
  let replacements = [
    (#"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#, "<time>"),
    (#"Finished in \d+s at .*"#, "Finished in <duration>"),
    (#"seed -?\d+"#, "seed <seed>"),
    (#"\[pid: \d+\]"#, "[pid]"),
    (#"TLC2 Version .*"#, "TLC2 Version"),
  ]
  var text = output
  for (pattern, replacement) in replacements {
    text = try Pattern(pattern).replacingMatches(in: text, with: replacement)
  }
  return lines(of: text)
}
