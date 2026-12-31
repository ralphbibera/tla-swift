/// tla-ts src/obligations/index.ts
import Foundation

struct ObligationSource {
  var file: String
  var source: String
}

final class PrintedObligation {
  let id: Int
  let locus: Locus?
  let kind: ObligationKind
  let method: OldMethod?
  let isEnabledAxiomsSound: Bool?
  private let lock = NSLock()
  private var cachedText: String?
  private let printing: PrinterOptions?
  private let readSequent: () throws -> Sequent

  init(
    id: Int,
    locus: Locus?,
    initialText: String?,
    kind: ObligationKind,
    printing: PrinterOptions?,
    readSequent: @escaping () throws -> Sequent,
    method: OldMethod?,
    isEnabledAxiomsSound: Bool?
  ) {
    self.id = id
    self.locus = locus
    self.cachedText = initialText
    self.kind = kind
    self.printing = printing
    self.readSequent = readSequent
    self.method = method
    self.isEnabledAxiomsSound = isEnabledAxiomsSound
  }

  var text: String {
    get throws {
      lock.lock()
      if let cachedText {
        lock.unlock()
        return cachedText
      }
      lock.unlock()
      let formatted = "\(try formatObligation(readSequent(), printing ?? PrinterOptions()))\n"
      lock.lock()
      cachedText = formatted
      lock.unlock()
      return formatted
    }
  }

  var sequent: Sequent {
    get throws { try readSequent() }
  }
}

struct ModuleObligations {
  var name: String
  var location: Locus?
  var obligations: [PrintedObligation]
  var summary: ModuleSummary
}

let wholeModule = LineRange(start: 0, end: Int.max)

struct ObligationOptions {
  var isRecursionOpaque = false
  var lines: LineRange?
  var onWarning: Warn?
  var printing: PrinterOptions?
  /// Whether to drop the definitions and hidden facts that a goal doesn't reach and the citations that a fact states, which tlapm keeps, and generate each sequent when it's read.
  var isContextPruned = false
}

func formatLocus(_ locus: Locus?) -> String {
  guard let locus else { return "" }
  return "\(locus.startLine):\(locus.startColumn):\(locus.endLine):\(locus.endColumn)"
}

private enum SyntaxOutcome<Value> {
  case value(Value)
  case failure(SyntaxFailure)
}

private func catchSyntaxFailure<Value>(_ read: () throws -> Value) throws -> SyntaxOutcome<Value> {
  do {
    return .value(try read())
  } catch let error as TlaSyntaxError {
    guard let failure = error.failure else { throw error }
    return .failure(failure)
  }
}

private enum ObligationParsedSource {
  case parsed(module: Module, pragmas: Pragmas)
  case failures([SyntaxFailure])
}

private func parseSource(_ source: String, _ file: String) throws -> ObligationParsedSource {
  let tokenOutcome = try catchSyntaxFailure { try tokenize(source, isTlapm: true) }
  guard case .value(let tokens) = tokenOutcome else {
    if case .failure(let failure) = tokenOutcome { return .failures([failure]) }
    throw TlapmBugError()
  }
  let pragmas = createPragmas(file)
  let moduleOutcome = try catchSyntaxFailure {
    try parse(source, .tlapm, sourceTokens: tokens, pragmas: pragmas)
  }
  guard case .failure(let failure) = moduleOutcome else {
    if case .value(let module) = moduleOutcome { return .parsed(module: module, pragmas: pragmas) }
    throw TlapmBugError()
  }
  guard let end = tokens.last, failure.isEnd, end.spelling == "\t" else {
    return .failures([failure])
  }
  return .failures([
    SyntaxFailure(
      reason: "Unexpected TAB character. TLAPS does not handle TAB characters in source files.",
      line: end.line,
      column: end.column,
      isEnd: false
    ),
    failure,
  ])
}

private func normalizeNewlines(_ input: String) -> String {
  let units = Array(input.utf16)
  var out: [UInt16] = []
  out.reserveCapacity(units.count)
  var index = 0
  while index < units.count {
    let unit = units[index]
    if unit == 13 {
      out.append(10)
      if index &+ 1 < units.count && units[index &+ 1] == 10 { index &+= 1 }
    } else {
      out.append(unit)
    }
    index &+= 1
  }
  return String(utf16CodeUnits: out, count: out.count)
}

private func loadMule(
  _ input: ObligationSource,
  _ counter: Counter,
  _ isMain: Bool,
  _ onWarning: Warn,
  _ errorPrefix: String
) throws -> Mule {
  if moduleHeader.firstMatch(
    in: input.source, range: NSRange(location: 0, length: (input.source as NSString).length)
  ) == nil {
    throw TlaProofError("No tokens in file")
  }
  let source = normalizeNewlines(input.source)
  let parsed = try parseSource(source, input.file)
  guard case .parsed(let module, let pragmas) = parsed else {
    if case .failures(let failures) = parsed {
      for failure in failures {
        let proof = failure.proof
        let locus = Locus(
          file: input.file,
          startLine: failure.line,
          startColumn: failure.column,
          endLine: proof?.stop.line ?? failure.line,
          endColumn: proof?.stop.column ?? (failure.column &+ 1)
        )
        if let proof {
          onWarning(getErrorNote(locus, proof.printed))
          onWarning(getErrorSetting(locus, failure.reason))
          throw TlaProofError(failure.reason, failure: proof.exception)
        }
        let text = "\(getLocusText(locus))\n\(failure.reason)"
        onWarning(ObligationWarning(text: text, channel: .stderr, locus: nil))
        onWarning(ObligationWarning(text: "\(text)\n", channel: .toolboxOnly, locus: nil))
        onWarning(getErrorSetting(locus, "\(failure.reason)\n"))
      }
    }
    let message = "Could not parse \(toJsonText(input.file)) successfully."
    onWarning(
      ObligationWarning(text: "\(errorPrefix)Error: \(message)", channel: .stderr, locus: nil))
    throw TlaProofError(message, failure: "Module.Parser.parse_file")
  }
  var mule = try createModuleConverter(pragmas, source, counter, isMain)(module)
  let fileName: String
  if let slash = input.file.lastIndex(of: "/") {
    fileName = String(input.file[input.file.index(after: slash)...])
  } else {
    fileName = input.file
  }
  let name = fileName.hasSuffix(".tla") ? String(fileName.dropLast(4)) : fileName
  if mule.name == name { return mule }
  onWarning(
    ObligationWarning(
      text:
        "\(getLocusPrefix(mule.location))Warning: module name \(toJsonText(mule.name)) does not match file name \(toJsonText(fileName)).",
      channel: .toolbox, locus: nil
    )
  )
  mule.name = name
  return mule
}

private func schedule(
  _ modules: OrderedMap<String, Mule>, _ dependencies: [String: [String]]
) throws -> [Mule] {
  var seen = Set<String>()
  var order: [Mule] = []
  func visit(_ name: String) throws {
    if seen.contains(name) { return }
    seen.insert(name)
    guard let module = modules.get(name) else {
      throw TlaProofError("Module \"\(name)\" not found")
    }
    for item in dependencies[module.name] ?? [] { try visit(item) }
    order.append(module)
  }
  for item in try ArraySort.sort(modules.entries.map(\.key), compareNames) { try visit(item) }
  return order
}

private func appendProofs(
  _ lines: inout [String], _ kind: String, _ loci: [Locus], _ before: Int
) -> Int {
  if loci.isEmpty { return before }
  lines.append("    \(kind)_proofs_count = \(loci.count)")
  for index in loci.indices {
    lines.append("    \(kind)_proof_\(before &+ index &+ 1) at \(getLocusPosition(loci[index]))")
  }
  return before &+ loci.count
}

func formatSummary(_ result: ModuleObligations) -> String {
  let summary = result.summary
  var lines = [
    "---- summary of module \(toJsonText(result.name)) ----",
    "  obligations_count = \(summary.total)",
  ]
  if !summary.absent.isEmpty { lines.append("  missing_proofs_count = \(summary.absent.count)") }
  if !summary.omitted.isEmpty { lines.append("  omitted_proofs_count = \(summary.omitted.count)") }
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

private func useModules<Result>(
  _ mains: [ObligationSource],
  _ loadModule: (String) -> ObligationSource?,
  _ options: ObligationOptions,
  _ use: (Set<String>, Mule) throws -> Result
) throws -> [Result] {
  let onWarning: Warn = options.onWarning ?? { _ in }
  let counter = Counter(value: 0)
  let obligationStandardModules = createObligationStandardModules()
  let modules = obligationStandardModules.copy()
  var inputFiles = Set<String>()
  for main in mains {
    inputFiles.insert(main.file)
    var module = try loadMule(main, counter, true, onWarning, "File \"<unknown>\":\n")
    module.isImportant = true
    modules.set(module.name, module)
  }
  var queue = try ArraySort.sort(modules.entries.map(\.value)) { left, right in
    compareNames(left.name, right.name)
  }
  let requested = OrderedMap<String, Locus?>()
  var dependencies: [String: [String]] = [:]
  var index = 0
  while index < queue.count {
    let module = queue[index]
    index &+= 1
    let result = try getDependencies(module)
    dependencies[module.name] = result.dependencies
    for (name, submodule) in result.submodules.entries {
      requested.delete(name)
      if modules.has(name) { continue }
      modules.set(name, submodule)
      dependencies[submodule.name] = try getDependencies(submodule).dependencies
    }
    for name in result.dependencies {
      if modules.has(name) && !obligationStandardModules.has(name) { continue }
      guard let input = loadModule(name) else {
        if !modules.has(name) && !requested.has(name) {
          requested.set(name, result.locations.get(name) ?? nil)
        }
        continue
      }
      let loaded = try loadMule(
        input, counter, false, onWarning, getAtPrefix(result.locations.get(name) ?? nil)
      )
      modules.set(name, loaded)
      queue.append(loaded)
    }
  }
  let missing = try ArraySort.sort(requested.entries.map(\.key), compareNames)
  for name in missing {
    warnError(onWarning, requested.get(name) ?? nil, "Unknown module \(toJsonText(name))")
  }
  if let first = missing.first {
    throw TlaProofError("Unknown module \(toJsonText(first))", failure: "Module.Parser.load_module")
  }
  var pipelineBox: Pipeline?
  let anonymizer = createAnonymizer(
    { "_a\(getUnique(counter))" },
    { scope, definition in
      guard let pipeline = pipelineBox else { throw TlapmBugError() }
      return try expandInstance(pipeline, scope, definition)
    },
    onWarning,
    AnonymizerOptions(isRecursionOpaque: options.isRecursionOpaque)
  )
  let pipeline = Pipeline(
    anonymizer: anonymizer,
    simplify: createSimplifier(counter),
    salts: Counter(value: 0),
    latestModules: OrderedMap(),
    onWarning: onWarning
  )
  pipelineBox = pipeline
  let order = try schedule(modules, dependencies).map { module in
    module.isStandard == true ? module : try flatten(modules, module, OrderedSet())
  }
  let normalized = OrderedMap(order.map { (key: $0.name, value: $0) })
  var results: [Result] = []
  for module in order {
    if module.isStandard == true { continue }
    let result = try normalize(pipeline, normalized, nil, module)
    if module.isImportant { results.append(try use(inputFiles, result)) }
  }
  return results
}

private func createPrinted(
  _ obligation: SelectedObligation,
  _ id: Int,
  _ printing: PrinterOptions?,
  _ readSequent: @escaping () throws -> Sequent
) -> PrintedObligation {
  let initialText: String?
  if case .error(let message) = obligation.kind {
    initialText = message
  } else {
    initialText = nil
  }
  return PrintedObligation(
    id: id,
    locus: obligation.location,
    initialText: initialText,
    kind: obligation.kind,
    printing: printing,
    readSequent: readSequent,
    method: obligation.method,
    isEnabledAxiomsSound: obligation.isEnabledAxiomsSound
  )
}

private struct GeneratedModule {
  var module: Mule
  var inputFiles: Set<String>
}

private func generate(
  _ source: GeneratedModule,
  _ lines: LineRange,
  _ keepSequent: @escaping (Sequent, ObligationKind) throws -> Sequent?,
  _ onWarning: @escaping Warn = { _ in }
) throws -> (summary: ModuleSummary, obligations: [(obligation: SelectedObligation, id: Int)]) {
  var obligations: [Obligation] = []
  let summary = try createGenerator(source.inputFiles, lines, onWarning, keepSequent)(
    [], source.module, &obligations
  )
  var selected: [(obligation: SelectedObligation, id: Int)] = []
  for (index, obligation) in obligations.enumerated() {
    if case .selected(let item) = obligation {
      selected.append((item, index &+ 1))
    }
  }
  return (summary, selected)
}

private let sliceSteps = 400

private func getStepLines(_ module: Mule, _ lines: LineRange) -> [Int] {
  var starts: [Int] = []
  func visit(_ proof: ObligationProof) {
    guard case .steps(let steps, let qed) = proof.core else { return }
    for step in steps {
      let innerProof: ObligationProof
      switch step.core {
      case .assert(_, let proof), .suffices(_, let proof): innerProof = proof
      default: continue
      }
      let line = step.props.location?.startLine ?? 0
      if line > (starts.last ?? lines.start) && line <= lines.end { starts.append(line) }
      visit(innerProof)
    }
    visit(qed.proof)
  }
  for unit in module.body {
    if case .theorem(_, _, _, let proof) = unit.core { visit(proof) }
  }
  return starts
}

private func makeDroppedSequent() -> Sequent {
  Sequent(context: [], active: atNowhere)
}

private func isUnstated(_ sequent: Sequent, _ kind: ObligationKind) throws -> Bool {
  if case .support = kind { return try !isStated(sequent) }
  return true
}

private final class PrunedSequent {
  private let sequent: Sequent
  private var pruned: Sequent?

  init(_ sequent: Sequent) {
    self.sequent = sequent
  }

  func read() throws -> Sequent {
    if let pruned { return pruned }
    let value = try pruneSequent(sequent)
    pruned = value
    return value
  }
}

private func createPruned(_ sequent: Sequent) -> () throws -> Sequent {
  PrunedSequent(sequent).read
}

private final class SliceReader {
  private let source: GeneratedModule
  private let lines: LineRange
  private let starts: [Int]
  private var counts: [Int]
  private var recent: [(index: Int, sequents: [() throws -> Sequent])] = []

  init(_ source: GeneratedModule, _ lines: LineRange) {
    self.source = source
    self.lines = lines
    var starts = [lines.start]
    for (index, line) in getStepLines(source.module, lines).enumerated()
    where index % sliceSteps == sliceSteps - 1 {
      starts.append(line)
    }
    self.starts = starts
    counts = [Int](repeating: 0, count: starts.count)
  }

  private func readSlice(_ index: Int) throws -> [() throws -> Sequent] {
    if let known = recent.first(where: { $0.index == index }) { return known.sequents }
    let end = index &+ 1 < starts.count ? starts[index &+ 1] &- 1 : lines.end
    let generated = try generate(source, LineRange(start: starts[index], end: end)) {
      sequent, kind in
      try isUnstated(sequent, kind) ? sequent : nil
    }
    let sequents = generated.obligations.map { createPruned($0.obligation.sequent) }
    var next = [(index: index, sequents: sequents)]
    if let first = recent.first { next.append(first) }
    recent = next
    return sequents
  }

  func read(_ location: Locus?) -> () throws -> Sequent {
    let line = location?.startLine ?? 0
    let index = starts.lastIndex(where: { $0 <= line }) ?? 0
    let position = counts[index]
    counts[index] &+= 1
    return {
      let sequents = try self.readSlice(index)
      guard sequents.indices.contains(position) else { throw TlapmBugError() }
      return try sequents[position]()
    }
  }
}

private func createSliceReader(_ source: GeneratedModule, _ lines: LineRange) -> SliceReader {
  SliceReader(source, lines)
}

func getObligations(
  _ mains: [ObligationSource],
  _ loadModule: (String) -> ObligationSource?,
  _ options: ObligationOptions = ObligationOptions()
) throws -> [ModuleObligations] {
  try withLargeStack { try generateModules(mains, loadModule, options) }
}

private func generateModules(
  _ mains: [ObligationSource], _ loadModule: (String) -> ObligationSource?,
  _ options: ObligationOptions
) throws -> [ModuleObligations] {
  try useModules(mains, loadModule, options) { inputFiles, module in
    let lines = options.lines ?? wholeModule
    let source = GeneratedModule(module: module, inputFiles: inputFiles)
    let sliceReader = options.isContextPruned ? createSliceReader(source, lines) : nil
    let generated = try generate(
      source,
      lines,
      { sequent, kind in
        if sliceReader == nil { return sequent }
        return try isUnstated(sequent, kind) ? makeDroppedSequent() : nil
      },
      options.onWarning ?? { _ in }
    )
    let obligations = generated.obligations.map { entry in
      let reader: () throws -> Sequent =
        sliceReader?.read(entry.obligation.location)
        ?? { entry.obligation.sequent }
      return createPrinted(entry.obligation, entry.id, options.printing, reader)
    }
    return ModuleObligations(
      name: module.name,
      location: module.location,
      obligations: obligations,
      summary: generated.summary
    )
  }
}
