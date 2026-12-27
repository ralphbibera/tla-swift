import Foundation

struct ObligationInput {
  var file: String
  var source: String
}

final class PrintedObligation {
  let id: Int
  let locus: Locus?
  let kind: ObligationKind
  let method: OldMethod?
  let isEnabledAxiomsSound: Bool?
  private var cachedText: String?
  private let printing: PrinterOptions
  private let readSequent: () -> Sequent

  init(
    obligation: SelectedObligation, id: Int, printing: PrinterOptions?,
    readSequent: @escaping () -> Sequent
  ) {
    self.id = id
    self.locus = obligation.location
    self.kind = obligation.kind
    self.method = obligation.method
    self.isEnabledAxiomsSound = obligation.isEnabledAxiomsSound
    self.printing = printing ?? PrinterOptions()
    self.readSequent = readSequent
    if case .error(let message) = obligation.kind {
      cachedText = message
    }
  }

  var text: String {
    if let cachedText { return cachedText }
    let value = formatObligation(readSequent(), printing) + "\n"
    cachedText = value
    return value
  }

  var sequent: Sequent { readSequent() }
}

struct ModuleObligations {
  var name: String
  var location: Locus?
  var obligations: [PrintedObligation]
  var summary: ModuleSummary
}

let WHOLE_MODULE = LineRange(start: 0, end: Int.max)

struct ObligationOptions {
  var isRecursionOpaque: Bool?
  var lines: LineRange?
  var onWarning: Warn?
  var printing: PrinterOptions?
  var isContextPruned: Bool?
}

func formatLocus(_ locus: Locus?) -> String {
  guard let locus else { return "" }
  return "\(locus.startLine):\(locus.startColumn):\(locus.endLine):\(locus.endColumn)"
}

private func appendProofs(
  _ lines: inout [String], _ kind: String, _ loci: [Locus], _ before: Int
) -> Int {
  if loci.isEmpty { return before }
  lines.append("    \(kind)_proofs_count = \(loci.count)")
  for (index, locus) in loci.enumerated() {
    lines.append("    \(kind)_proof_\(before + index + 1) at \(getLocusPosition(locus))")
  }
  return before + loci.count
}

func formatSummary(_ result: ModuleObligations) -> String {
  let summary = result.summary
  var lines = [
    "---- summary of module \(jsonString(result.name)) ----",
    "  obligations_count = \(summary.total)",
  ]
  if !summary.absent.isEmpty {
    lines.append("  missing_proofs_count = \(summary.absent.count)")
  }
  if !summary.omitted.isEmpty {
    lines.append("  omitted_proofs_count = \(summary.omitted.count)")
  }
  var missing = 0
  var omitted = 0
  for theorem in summary.theorems {
    if theorem.absent.isEmpty && theorem.omitted.isEmpty { continue }
    let start = theorem.location.map(getLocusStart) ?? "<unknown location>"
    lines.append("  ---- incomplete proof of theorem at \(start) ----")
    missing = appendProofs(&lines, "missing", theorem.absent, missing)
    omitted = appendProofs(&lines, "omitted", theorem.omitted, omitted)
    lines.append("  ====")
  }
  lines.append("====")
  return lines.joined(separator: "\n")
}

private func schedule(
  _ modules: [String: Mule], _ dependencies: [String: [String]]
) throws -> [Mule] {
  var seen: Set<String> = []
  var order: [Mule] = []
  func visit(_ name: String) throws {
    if seen.contains(name) { return }
    seen.insert(name)
    guard let module = modules[name] else {
      throw TlaProofError("Module \"\(name)\" not found")
    }
    for item in dependencies[name] ?? [] { try visit(item) }
    order.append(module)
  }
  for name in modules.keys.sorted(by: compareNames) { try visit(name) }
  return order
}

private final class LoadState {
  var modules: [String: Mule]
  var dependencies: [String: [String]] = [:]
  var inputFiles: Set<String> = []
  let counter = Counter()
  let onWarning: Warn

  init(_ modules: [String: Mule], _ onWarning: @escaping Warn) {
    self.modules = modules
    self.onWarning = onWarning
  }

  func loadMule(
    _ input: ObligationInput, _ isMain: Bool, _ errorPrefix: String
  ) throws -> Mule {
    let source = input.source.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
    guard moduleHeader.firstMatch(in: source, range: NSRange(location: 0, length: source.utf16.count)) != nil else {
      throw TlaProofError("No tokens in file")
    }
    let pragmas = createPragmas(input.file)
    let module: SyntaxModule
    do {
      module = try parseObligationSource(source, pragmas, isMain)
    } catch let failure as SyntaxParseError {
      let proofStop = failure.proofStop
      let locus = Locus(
        file: input.file, startLine: failure.line, startColumn: failure.column,
        endLine: proofStop?.line ?? failure.line,
        endColumn: proofStop?.column ?? failure.column + 1)
      if let proofPrinted = failure.proofPrinted {
        onWarning(getErrorNote(locus, proofPrinted))
        onWarning(getErrorSetting(locus, failure.reason))
        throw TlaProofError(failure.reason, failure: failure.proofException)
      }
      let message = "\(getLocusText(locus))\n\(failure.reason)"
      onWarning(ObligationWarning(text: message, channel: .stderr, locus: nil))
      onWarning(ObligationWarning(text: message + "\n", channel: .toolboxOnly, locus: nil))
      onWarning(getErrorSetting(locus, failure.reason + "\n"))
      let parseMessage = "Could not parse \(jsonString(input.file)) successfully."
      onWarning(
        ObligationWarning(text: "\(errorPrefix)Error: \(parseMessage)", channel: .stderr, locus: nil))
      throw TlaProofError(parseMessage, failure: "Module.Parser.parse_file")
    } catch {
      let parseMessage = "Could not parse \(jsonString(input.file)) successfully."
      onWarning(
        ObligationWarning(text: "\(errorPrefix)Error: \(parseMessage)", channel: .stderr, locus: nil))
      throw TlaProofError(parseMessage, failure: "Module.Parser.parse_file")
    }
    let mule = createModuleConverter(pragmas, source, counter, isMain)(module)
    let fileName = URL(fileURLWithPath: input.file).lastPathComponent
    let name = fileName.replacingOccurrences(of: "\\.tla$", with: "", options: .regularExpression)
    if mule.name == name { return mule }
    onWarning(
      ObligationWarning(
        text: "\(getLocusPrefix(mule.location))Warning: module name \(jsonString(mule.name)) does not match file name \(jsonString(fileName)).",
        channel: .toolbox, locus: nil))
    var copy = mule
    copy.name = name
    return copy
  }

  func loadModuleDependencies(_ loadModule: (String) -> ObligationInput?) throws {
    var queue = modules.values.sorted { compareNames($0.name, $1.name) }
    var requested: [String: Locus?] = [:]
    var requestedOrder: [String] = []
    var index = 0
    while index < queue.count {
      let module = queue[index]
      index += 1
      let result = getDependencies(module)
      dependencies[module.name] = result.dependencies
      for (name, submodule) in result.submodules {
        requested.removeValue(forKey: name)
        if modules[name] != nil { continue }
        modules[name] = submodule
        dependencies[submodule.name] = getDependencies(submodule).dependencies
      }
      for name in result.dependencies {
        if modules[name] != nil && STANDARD_MODULES[name] == nil { continue }
        guard let input = loadModule(name) else {
          if modules[name] == nil && requested[name] == nil {
            requested[name] = result.locations[name] ?? nil
            requestedOrder.append(name)
          }
          continue
        }
        let loaded = try loadMule(input, false, getAtPrefix(result.locations[name] ?? nil))
        modules[name] = loaded
        queue.append(loaded)
      }
    }
    let missing = Array(Set(requested.keys)).sorted(by: compareNames)
    for name in missing {
      warnError(onWarning, requested[name] ?? nil, "Unknown module \(jsonString(name))")
    }
    if let first = missing.first {
      throw TlaProofError("Unknown module \(jsonString(first))", failure: "Module.Parser.load_module")
    }
    _ = requestedOrder
  }

  func buildPipeline(_ options: ObligationOptions) -> Pipeline {
    var pipeline: Pipeline!
    pipeline = Pipeline(
      anonymizer: createAnonymizer(
        { "_a\(getUnique(self.counter))" },
        { scope, definition in try expandInstance(pipeline, scope, definition) },
        onWarning,
        isRecursionOpaque: options.isRecursionOpaque ?? false),
      simplify: createSimplifier(counter),
      salts: Counter(),
      latestModules: LatestModulesBox(),
      onWarning: onWarning)
    pipeline.latestModules.modules = modules
    return pipeline
  }
}

private let moduleHeader = (try? NSRegularExpression(pattern: "----"))!

private func parseObligationSource(
  _ source: String, _ pragmas: Pragmas, _ isMain: Bool
) throws -> SyntaxModule {
  _ = isMain
  return try parse(source, .tlapm, pragmas: pragmas)
}

private func createPrinted(
  _ obligation: SelectedObligation,
  _ id: Int,
  _ printing: PrinterOptions?,
  _ readSequent: @escaping () -> Sequent
) -> PrintedObligation {
  PrintedObligation(
    obligation: obligation, id: id, printing: printing, readSequent: readSequent)
}

private struct GeneratedModule {
  var module: Mule
  var inputFiles: Set<String>
}

private func generateModuleObligations(
  _ source: GeneratedModule, _ lines: LineRange,
  _ keepSequent: @escaping (Sequent, ObligationKind) -> Sequent?,
  _ onWarning: @escaping Warn
) -> (summary: ModuleSummary, obligations: [(obligation: SelectedObligation, id: Int)]) {
  var obligations: [Obligation] = []
  let summary = createGenerator(source.inputFiles, lines, onWarning, keepSequent)
    .generateModule([], source.module, &obligations)
  var entries: [(obligation: SelectedObligation, id: Int)] = []
  for (index, obligation) in obligations.enumerated() {
    if case .selected(let selected) = obligation {
      entries.append((obligation: selected, id: index + 1))
    }
  }
  return (summary, entries)
}

private let SLICE_STEPS = 400

private func getStepLines(_ module: Mule, _ lines: LineRange) -> [Int] {
  var starts: [Int] = []
  func visit(_ proof: Proof) {
    guard case .steps(let steps, let qed) = proof.kind else { return }
    for step in steps {
      guard case .assert(let sequent, _) = step.kind else {
        if case .suffices(let sequent, _) = step.kind {
          let line = step.location?.startLine ?? 0
          if line > (starts.last ?? lines.start) && line <= lines.end { starts.append(line) }
          _ = sequent
          switch step.kind {
          case .suffices(_, let innerProof): visit(innerProof)
          default: break
          }
        }
        continue
      }
      _ = sequent
      let line = step.location?.startLine ?? 0
      if line > (starts.last ?? lines.start) && line <= lines.end { starts.append(line) }
      switch step.kind {
      case .assert(_, let innerProof), .suffices(_, let innerProof): visit(innerProof)
      default: break
      }
    }
    visit(qed.proof)
  }
  for unit in module.body {
    if case .theorem(_, _, _, let proof) = unit.kind { visit(proof) }
  }
  return starts
}

private let DROPPED = Sequent(context: [], active: AT_NOWHERE)

private func isUnstated(_ sequent: Sequent, _ kind: ObligationKind) -> Bool {
  if case .support = kind { return !isStated(sequent) }
  return true
}

private func createPruned(_ sequent: Sequent) -> () -> Sequent {
  var pruned: Sequent?
  return {
    if let pruned { return pruned }
    let result = pruneSequent(sequent)
    pruned = result
    return result
  }
}

private final class SliceReader {
  let source: GeneratedModule
  let lines: LineRange
  let starts: [Int]
  var counts: [Int]
  var recent: [(index: Int, sequents: [() -> Sequent])] = []

  init(_ source: GeneratedModule, _ lines: LineRange) {
    self.source = source
    self.lines = lines
    let stepLines = getStepLines(source.module, lines).enumerated().filter {
      $0.offset % SLICE_STEPS == SLICE_STEPS - 1
    }.map(\.element)
    self.starts = [lines.start] + stepLines
    self.counts = Array(repeating: 0, count: starts.count)
  }

  private func readSlice(_ index: Int) -> [() -> Sequent] {
    if let known = recent.first(where: { $0.index == index }) { return known.sequents }
    let end = index + 1 < starts.count ? starts[index + 1] - 1 : lines.end
    let generated = generateModuleObligations(
      source, LineRange(start: starts[index], end: end),
      { sequent, kind in isUnstated(sequent, kind) ? sequent : nil }, { _ in })
    let sequents = generated.obligations.map { createPruned($0.obligation.sequent) }
    recent = [(index: index, sequents: sequents)] + recent.prefix(1)
    return sequents
  }

  func reader(_ location: Locus?) -> () -> Sequent {
    let line = location?.startLine ?? 0
    var index = 0
    for (position, start) in starts.enumerated() where start <= line { index = position }
    let position = counts[index]
    counts[index] += 1
    return {
      let sequents = self.readSlice(index)
      return sequents[position]()
    }
  }
}

private func useModules<Result>(
  _ mains: [ObligationInput],
  _ loadModule: (String) -> ObligationInput?,
  _ options: ObligationOptions,
  _ use: (Set<String>, Mule) -> Result
) throws -> [Result] {
  let onWarning = options.onWarning ?? { _ in }
  let state = LoadState(STANDARD_MODULES, onWarning)
  for main in mains {
    state.inputFiles.insert(main.file)
    var module = try state.loadMule(main, true, "File \"<unknown>\":\n")
    module.isImportant = true
    state.modules[module.name] = module
  }
  try state.loadModuleDependencies(loadModule)
  let pipeline = state.buildPipeline(options)
  let order = try schedule(state.modules, state.dependencies).map { module in
    if module.isStandard == true { return module }
    return flatten(state.modules, module, [])
  }
  var normalized: [String: Mule] = [:]
  for module in order { normalized[module.name] = module }
  var results: [Result] = []
  for module in order {
    if module.isStandard == true { continue }
    let result = try normalize(pipeline, &normalized, nil, module)
    if module.isImportant { results.append(use(state.inputFiles, result)) }
  }
  return results
}

func getObligations(
  _ mains: [ObligationInput],
  _ loadModule: @escaping (String) -> ObligationInput?,
  _ options: ObligationOptions = ObligationOptions()
) throws -> [ModuleObligations] {
  try useModules(mains, loadModule, options) { inputFiles, module in
    let lines = options.lines ?? WHOLE_MODULE
    let source = GeneratedModule(module: module, inputFiles: inputFiles)
    let sliceReader =
      options.isContextPruned == true ? SliceReader(source, lines) : nil
    let keepSequent: (Sequent, ObligationKind) -> Sequent? = { sequent, kind in
      guard let sliceReader else { return sequent }
      _ = sliceReader
      return isUnstated(sequent, kind) ? DROPPED : nil
    }
    let onWarning = options.onWarning ?? { _ in }
    let generated = generateModuleObligations(source, lines, keepSequent, onWarning)
    return ModuleObligations(
      name: module.name,
      location: module.location,
      obligations: generated.obligations.map { entry in
        let readSequent: () -> Sequent
        if let sliceReader {
          readSequent = sliceReader.reader(entry.obligation.location)
        } else {
          readSequent = { entry.obligation.sequent }
        }
        return createPrinted(entry.obligation, entry.id, options.printing, readSequent)
      },
      summary: generated.summary)
  }
}
