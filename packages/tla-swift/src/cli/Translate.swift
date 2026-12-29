/// tla-ts src/cli/translate.ts
import Foundation

private let translateMark = "\\* Written by tla translate\n"

private func translateFile(_ path: String) throws {
  guard isLanguageFile(path) else {
    throw TlaError("\(path) isn't a .tla.ts file that imports TLA")
  }
  let program = try readLanguageFile(path)
  if program.isContract {
    throw TlaError(
      "\(path) holds contracts of a TypeScript module: tla translate writes specifications"
    )
  }
  let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
  let outputs = program.modules.map { module in
    (
      path: directory.appendingPathComponent("\(module.name).tla").path,
      text: "\(translateMark)\(module.text)"
    )
  }
  let fileManager = FileManager.default
  for output in outputs {
    guard fileManager.fileExists(atPath: output.path) else { continue }
    let existing = try String(contentsOfFile: output.path, encoding: .utf8)
    if !existing.hasPrefix(translateMark) {
      throw TlaError(
        "\(output.path) exists and tla translate didn't write it: move it or delete it first"
      )
    }
  }
  for output in outputs {
    try Data(output.text.utf8).write(to: URL(fileURLWithPath: output.path))
    let name = URL(fileURLWithPath: output.path).lastPathComponent
    logStdout("Wrote \(name)")
  }
}

func runTranslate(_ args: [String]) throws -> Int {
  let parsed = translateCommand.parse(args)
  if parsed.positionals.isEmpty || !parsed.unknown.isEmpty {
    throw TlaError("Usage: \(translateCommand.usage)")
  }
  for path in parsed.positionals {
    try translateFile(path)
  }
  return ExitStatus.success
}
