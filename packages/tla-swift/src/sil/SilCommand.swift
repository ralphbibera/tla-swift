import Foundation

let silCommandName = "sil"
/// Checks that run one after the other share the order of their strings.
let silEngineLock = NSLock()
let silStepNoteEnd = " or change nothing there"
let silDefaultCalls = 6
/// The most calls of each async function at once, as in tla-ts.
let silDefaultSlots = 2

/// Reads Swift with the Swift compiler and writes the TLA+ module that describes it. A file in a
/// Swift package is compiled with the rest of its module.
func compileSil(
  _ paths: [String], calls: Int?, sourceDirectory: URL? = nil, isDeadlockChecked: Bool = false,
  trace: [ObservedState]? = nil, isStrictAboutThrows: Bool = false
) throws -> SilModel {
  let models = try compileSilGroups(
    paths, calls: calls, sourceDirectory: sourceDirectory, isDeadlockChecked: isDeadlockChecked,
    trace: trace, isStrictAboutThrows: isStrictAboutThrows)
  guard models.count == 1 else {
    let titles = models.compactMap(\.title).joined(separator: " and ")
    throw SilError(description: "\(titles) need a check of their own")
  }
  return models[0]
}

/// Makes a model for each state that the rules are about.
func compileSilGroups(
  _ paths: [String], calls: Int?, sourceDirectory: URL? = nil, isDeadlockChecked: Bool = false,
  trace: [ObservedState]? = nil, isStrictAboutThrows: Bool = false,
  onPackage: (String) -> Void = { _ in }
) throws -> [SilModel] {
  do {
    return try makeSilGroups(
      paths, calls: calls, sourceDirectory: sourceDirectory, isDeadlockChecked: isDeadlockChecked,
      trace: trace, isStrictAboutThrows: isStrictAboutThrows, onPackage: onPackage)
  } catch let error as SilError {
    throw SilError(description: silWritten(error.description))
  } catch let error as TlaTraceError {
    throw TlaTraceError(silWritten(error.message))
  }
}

private func makeSilGroups(
  _ paths: [String], calls: Int?, sourceDirectory: URL?, isDeadlockChecked: Bool,
  trace: [ObservedState]?, isStrictAboutThrows: Bool, onPackage: (String) -> Void
) throws -> [SilModel] {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("tla-sil-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do { try FileManager.default.removeItem(at: directory) } catch {
      logStderr("Could not remove \(directory.path): \(error)")
    }
  }
  var build = SilBuild(module: "Program", sources: paths, flags: [])
  var isInPackage = false
  for path in paths {
    guard let found = try findPackageBuild(path, onStart: onPackage) else { continue }
    isInPackage = true
    let own = Set(found.sources)
    build = SilBuild(
      module: found.module,
      sources: found.sources
        + paths.filter { !own.contains(URL(fileURLWithPath: $0).standardizedFileURL.path) },
      flags: found.flags)
    (build.dependencies, build.cache) = (found.dependencies, found.cache)
    break
  }
  let texts = try paths.map { try String(contentsOfFile: $0, encoding: .utf8) }
  var tags = SilTags()
  tags.isStrictAboutThrows = isStrictAboutThrows
  for (path, text) in zip(paths, texts) {
    try tags.read(
      text, directory: sourceDirectory ?? URL(fileURLWithPath: path).deletingLastPathComponent(),
      file: URL(fileURLWithPath: path).lastPathComponent)
  }
  if build.sources == paths {
    var files = paths
    for (index, text) in texts.enumerated() {
      let prepared = tags.prepare(text)
      if prepared != text {
        let file = directory.appendingPathComponent("Input\(index).swift")
        try Data(prepared.utf8).write(to: file)
        files[index] = file.path
      }
    }
    var prepared = SilBuild(module: build.module, sources: files, flags: build.flags)
    (prepared.dependencies, prepared.cache) = (build.dependencies, build.cache)
    build = prepared
  }
  let checkedFiles = paths.map { path -> String in
    let url = URL(fileURLWithPath: path)
    let original = sourceDirectory?.appendingPathComponent(url.lastPathComponent) ?? url
    return original.standardizedFileURL.path
  }
  let abstractPrograms = try tags.readAbstractPrograms(checking: checkedFiles)
  let abstractFiles = abstractPrograms.keys.filter { !build.sources.contains($0) }.sorted()
  if !abstractFiles.isEmpty {
    var extended = SilBuild(
      module: build.module, sources: build.sources + abstractFiles, flags: build.flags)
    (extended.dependencies, extended.cache) = (build.dependencies, build.cache)
    build = extended
  }
  func makeModel(
    _ module: SilModule, _ tags: SilTags, isPart: Bool, isFollowed: Bool,
    driver: SilDriver? = nil, subject: SilSubject? = nil
  ) throws -> SilModel {
    func make(_ rung: SilRung, isDeferring: Bool) throws -> SilModel {
      var model = try makeSilModel(
        module, tags: tags, driver: driver, calls: calls, isDeadlockChecked: isDeadlockChecked,
        rung: rung, isDeferring: isDeferring, isPart: isPart, trace: isFollowed ? trace : nil,
        abstractPrograms: abstractPrograms, subject: subject)
      if model.canNarrow, trace == nil,
        let next = model.isScheduled && rung == .all ? .few : rung.next
      {
        model.narrowed = [try make(next, isDeferring: isDeferring)].filter {
          model.watched.intersection(tags.neverThrowing).isSubset(of: $0.watched)
        }
      }
      if model.didDefer {
        do {
          model.strict = [try make(rung, isDeferring: false)].filter {
            model.watched.intersection(tags.neverThrowing).isSubset(of: $0.watched)
          }
        } catch is SilError {}
      }
      return model
    }
    return try make(.all, isDeferring: true)
  }
  var program: SilModule
  let firstValues = SilLazyGlobals.Answers()
  let isPart = Set(build.sources) != Set(paths)
  let givenWords =
    isPart
    ? Set(
      texts.joined(separator: "\n")
        .split { !($0.isLetter || $0.isNumber || $0 == "_") }) : nil
  // The order of main.swift and the code of an abstract program decide more than the words say.
  let isLimited =
    isPart && abstractFiles.isEmpty
    && !build.sources.contains { URL(fileURLWithPath: $0).lastPathComponent == "main.swift" }
  func emitGiven(_ build: SilBuild) throws -> SilModule {
    var module = try emitSil(build, in: directory)
    module.givenWords = givenWords
    module.sourceText = texts.joined(separator: "\n")
    // A variable without a value isn't Swift yet. The model gives these files their first values at
    // the start, in order.
    if !tags.initial.isEmpty { return module }
    let globals = SilLazyGlobals(module)
    let marked = globals.mark(
      try globals.find(firstValues, isLimited: isLimited), in: module, isLimited: isLimited)
    try checkMainFile(build.sources, marked)
    return marked
  }
  do { program = try emitGiven(build) } catch let error as SilCompileError {
    throw error.asSilError
  }
  /// Compiles the program again together with code that makes the compiler write what was missing.
  func emit(adding source: String, name: String) throws -> SilModule {
    let file = directory.appendingPathComponent(name)
    try Data(silWritten(source).utf8).write(to: file)
    var extended = SilBuild(
      module: build.module, sources: build.sources + [file.path], flags: build.flags)
    (extended.dependencies, extended.cache) = (build.dependencies, build.cache)
    return try emitGiven(extended)
  }
  // Without a call, the compiler can write only the memberwise init of an abstract state, and then
  // every value would be a first one.
  var abstractInits = ""
  for (index, type) in abstractStates(program, tags: tags).enumerated() {
    let source = abstractInits + "func tlaSwiftAbstractInit\(index)() { _ = \(type)() }\n"
    do {
      program = try emit(adding: source, name: "TlaSwiftInit.swift")
      abstractInits = source
    } catch is SilCompileError { continue }
  }
  let compiled = program
  func makeModel(
    _ tags: SilTags, isPart: Bool, isFollowed: Bool = true, subject: SilSubject? = nil
  ) throws -> SilModel {
    var program = compiled
    let state = subject == nil ? stateType(program, rules: tags.stateRules) : subject?.type
    if tags.initial.isEmpty, let state,
      var driver = SilDriver(state: state, module: program, isPublicOnly: tags.isPublicOnly)
    {
      let file = "TlaSwiftDriver.swift"
      while true {
        do {
          return try makeModel(
            try emit(adding: driver.source + abstractInits, name: file), tags, isPart: isPart,
            isFollowed: isFollowed, driver: driver, subject: subject)
        } catch let error as SilCompileError {
          guard driver.remove(refusedIn: error.errors, file: file) else { throw error.asSilError }
        }
      }
    }
    var generic = SilGenericCalls(
      program, state: state.map { String($0.prefix { $0 != "<" }) }, isPublicOnly: tags.isPublicOnly
    )
    while !generic.isEmpty {
      do {
        program = try emit(adding: generic.source + abstractInits, name: SilGenericCalls.file)
        break
      } catch let error as SilCompileError { generic.remove(refusedIn: error.errors) }
    }
    program = generic.name(in: program)
    do {
      return try makeModel(
        program, tags, isPart: isPart, isFollowed: isFollowed, subject: subject)
    } catch let missing as SilMissingInit {
      let module: SilModule
      do {
        module = try emit(
          adding: generic.source + abstractInits
            + "func tlaSwiftInit() { _ = \(missing.type)() }\n",
          name: "TlaSwiftInit.swift")
      } catch is SilCompileError {
        throw SilError(description: "\(missing.type) has no init that takes no arguments")
      }
      do {
        return try makeModel(
          generic.name(in: module), tags, isPart: isPart, isFollowed: isFollowed, subject: subject)
      } catch is SilMissingInit {
        throw SilError(description: "found no init for \(missing.type)")
      }
    }
  }
  try SilThrowRules(program, tags).checkTags()
  /// A tag on a function that no search calls would look like a promise that was kept.
  func checkWatched(_ models: [SilModel]) throws {
    let watched = models.reduce(into: Set<String>()) { $0.formUnion($1.watched) }
    guard let name = tags.neverThrowing.subtracting(watched).min() else { return }
    let reason = models.flatMap { $0.notes + $0.fileNotes }.first {
      $0.contains("NOT COVERED") && $0.contains(name.prefix { $0 != "(" })
    }
    throw SilError(
      description:
        "@neverThrows on \(name) is not checked"
        + (reason.map { ": \($0)" } ?? ", because it doesn't use the state of the rules"))
  }
  func countGiven(_ models: [SilModel]) -> [SilModel] {
    guard isInPackage else { return models }
    let files = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
    let given = countGivenCalls(
      models, in: program, isPublicOnly: tags.isPublicOnly, files: files)
    return models.map { model in
      var model = model
      model.given = given
      return model
    }
  }
  guard tags.rules.isEmpty, tags.linearizable == nil, tags.initial.isEmpty else {
    let models = try checkGroups()
    try checkWatched(models)
    return try countGiven(
      nameUncalled(models, SilSubjects(program, isPublicOnly: tags.isPublicOnly), in: program))
  }
  for name in tags.bounds.keys.sorted() {
    let tagged = callableFunctions(program).filter {
      (silInitKey($0.name) ?? SilTranslator.identifier($0.name)) == name
    }
    guard tagged.count == 1 else {
      throw SilError(
        description: "the tagged \(name) must be one function that code outside can call")
    }
  }
  let subjects = SilSubjects(program, isPublicOnly: tags.isPublicOnly, findsOtherCode: true)
  let followed = subjects.all.filter { $0 != .functions }
  let models = try combineSubjects(subjects) {
    try makeModel(
      tags, isPart: subjects.all.count > 1, isFollowed: followed == [$0], subject: $0)
  }
  try checkWatched(models)
  return countGiven(models)

  func checkGroups() throws -> [SilModel] {
    let groups = groupRules(program, tags)
    guard groups.count > 1 else { return [try makeModel(tags, isPart: false)] }
    let followed = groups.map(\.state).filter { $0 != .values }
    let models = try groups.map { group in
      var part = tags.only(group)
      part.hasGlobalCheck = group.state != .globals && groups.contains { $0.state == .globals }
      var model = try makeModel(part, isPart: true, isFollowed: followed == [group.state])
      model.group = group
      return model
    }
    let unused = models.dropFirst().reduce(models[0].unusedTags) {
      $0.intersection($1.unusedTags)
    }
    if let name = unused.min() {
      throw SilError(
        description: "the tagged \(name) must identify one action or init of the state")
    }
    return models
  }
}

/// The checks that a trace or a dump can follow, or all of them. A trace leaves out the ones without state.
func selectChecks(_ models: [SilModel], isTraced: Bool, isDumped: Bool) throws -> [SilModel] {
  let followed = models.filter { !$0.isStateless }
  if isTraced || isDumped, followed.count > 1 {
    let titles = followed.compactMap(\.title).map(silWritten).joined(separator: " and ")
    throw TlaError("--trace, -dump and -dumpTrace follow one state, but the file has \(titles)")
  }
  if isTraced { return [try selectTraced(models)] }
  guard isDumped, let title = followed.first?.title.map(silWritten) else { return models }
  var models = models
  for index in models.indices where models[index].isStateless {
    models[index].fileNotes.append(
      "-dump and -dumpTrace write nothing about this check: they follow \(title)")
  }
  return models
}

/// The check that a trace can follow, which names the rules of the others.
private func selectTraced(_ models: [SilModel]) throws -> SilModel {
  guard var traced = models.first(where: { !$0.isStateless }) else {
    throw TlaError("--trace follows a state, but the file has no state to check")
  }
  traced.fileNotes = models.flatMap(\.fileNotes)
  for model in models where model.isStateless {
    let title = model.title ?? ""
    let rules = model.group.map { ": \($0.names)" } ?? ""
    traced.fileNotes.append(
      "NOT COVERED by this result: \(silWritten(title + rules)). They have no state to follow, so check them without --trace"
    )
    let unwatched = model.watched.subtracting(traced.watched).map(silWritten).sorted()
    if !unwatched.isEmpty {
      traced.fileNotes.append(
        "NOT COVERED by this result: an error that these throw: \(unwatched.joined(separator: ", "))"
      )
    }
  }
  return traced
}

extension SilModel {
  /// The lines that a check prints before it starts.
  func getShownNotes(isTraced: Bool, isRandom: Bool = false) -> [String] {
    fileNotes.map(silWritten)
      + notes.compactMap { note in
        // A trace holds its own values, whatever a search would try.
        let isAboutSearch = ["search:", "tried:", "NOT COVERED by this result: other values of"]
          .contains(where: note.hasPrefix)
        if isTraced && isAboutSearch { return nil }
        return isRandom && note.hasPrefix("search:")
          ? "search: random runs, which can miss reachable states" : note
      }
  }
}

/// Whether a line of a check says what the result leaves out or takes for granted. This lists the
/// lines that only describe the program, so a new line counts until it is added here.
func isLimitNote(_ note: String) -> Bool {
  let descriptions = [
    "state: ", "actions: ", "actions of ", "starts: ", "rules: ", "search: all reachable states",
    "starts from a value of every case", "called in every state to find a crash: ",
    "called with each value tried to find a crash: ",
    "not called because nothing in them can crash: ",
    "an error that these throw fails the check: ", "\(silLeakRule): ", "\(silOrderRule): ",
  ]
  if note.hasPrefix("rules: none") { return true }
  return !descriptions.contains(where: note.hasPrefix) && !note.hasSuffix(silStepNoteEnd)
}

/// The note in a line that the search itself prints, when the values of a check turn out to say nothing.
func getPrintedNote(_ text: String) -> String? {
  guard text.hasPrefix("\"NOT COVERED by this result: "), text.hasSuffix("\"") else { return nil }
  return silWritten(String(text.dropFirst().dropLast()))
}

/// Swift computes the variables of main.swift in order when the program starts.
private func checkMainFile(_ sources: [String], _ module: SilModule) throws {
  for path in sources where path.hasSuffix("/main.swift") || path == "main.swift" {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    let words = text.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") })
    for global in module.globals where global.mark != nil && !global.name.contains(".") {
      let name = silWritten(global.name)
      let isDeclared = zip(words, words.dropFirst()).contains {
        ["let", "var"].contains($0) && $1 == name
      }
      guard isDeclared else { continue }
      throw SilError(
        description:
          "main.swift declares \(name), whose first value depends on when Swift computes it. In this file that is at the start, in order, and the checker computes it when it is first used. Move it to another file"
      )
    }
  }
}

/// Says which loop invariants none of the checks of a file tests.
private func nameUntestedLoops(_ models: [SilModel]) -> [SilModel] {
  guard models.count > 1 else { return models }
  let untested = models.dropFirst().reduce(models[0].untestedLoops) {
    $0.intersection($1.untestedLoops)
  }
  var models = models
  models[0].fileNotes += describeUntestedLoops(untested)
  return models
}

/// Says which functions no rule is about, because the checks of the rules don't call them.
private func nameUncalled(
  _ models: [SilModel], _ subjects: SilSubjects, in module: SilModule
) throws -> [SilModel] {
  var models = nameUntestedLoops(models)
  let considered = models.reduce(into: Set<String>()) { $0.formUnion($1.considered) }
  let states = Set(models.compactMap(\.state).map(silWithoutArguments))
  let others = (subjects.globals + subjects.plain).filter {
    !considered.contains(silPlainName($0.name))
  }
  // A check can call the function with other values, and says nothing about this code then.
  var crashing = others.filter {
    $0.name.hasPrefix("default argument ") && mayCrash($0, in: module, isExact: true)
  }
  if !crashing.isEmpty {
    let starts = SilLazyGlobals(module)
    crashing = try crashing.filter { try !starts.alwaysEnds($0) }
  }
  for function in crashing {
    models[0].fileNotes.append("NOT COVERED by this result: a crash in \(function.name)")
  }
  var names = others.filter { one in !crashing.contains { $0.symbol == one.symbol } }
    .map { $0.name.replacingOccurrences(of: ".getter", with: "") }
  for type in subjects.types.map(silWithoutArguments) where !states.contains(type) {
    let checked = (subjects.subclasses[type] ?? []).filter(states.contains)
    names.append(
      "the functions of \(type)"
        + (checked.isEmpty ? "" : " on an object that isn't a \(checked.joined(separator: " or "))")
    )
  }
  guard !names.isEmpty else { return models }
  models[0].fileNotes.append(
    "not called, because no rule is about what they use: \(names.joined(separator: ", "))")
  return models
}

/// Checks each subject of a file without rules on its own, and says which can't be checked.
private func combineSubjects(
  _ subjects: SilSubjects, _ compile: (SilSubject) throws -> SilModel
) throws -> [SilModel] {
  var models: [SilModel] = []
  var refused: [String] = []
  for subject in subjects.all {
    do { models.append(try compile(subject)) } catch let error as SilError {
      let family = subject.type.flatMap { subjects.subclasses[$0] } ?? []
      let title = ([subject.title] + family).joined(separator: ", ")
      refused.append("\(title): \(error.description)")
    }
  }
  let considered = models.reduce(into: Set<String>()) { $0.formUnion($1.considered) }
  refused += subjects.leftOut.filter { code in code.name.map(considered.contains) != true }.map(
    \.text)
  guard !models.isEmpty else {
    let reason =
      refused.isEmpty
      ? "it has no function that code outside can call" : refused.joined(separator: "; ")
    throw SilError(
      description:
        "no rule to check, and no crash to look for: \(reason). Put /// @always above a function that returns Bool"
    )
  }
  models[0].notes += refused.map { "NOT COVERED by this result: \($0)" }
  return nameUntestedLoops(models)
}

/// What the compiler said about a program that it refused.
private struct SilCompileError: Error {
  let errors: String
  var asSilError: SilError {
    SilError(description: "the Swift compiler can't compile this:\n\(errors)")
  }
}

private func emitSil(_ build: SilBuild, in directory: URL) throws -> SilModule {
  // Without testing enabled, older compilers leave out what nothing in the module calls.
  var program = SilBuild(
    module: build.module, sources: build.sources, flags: build.flags + ["-enable-testing"])
  program.cache = build.cache
  let compiled = try compileModule(
    program, to: directory.appendingPathComponent("program.sil"), showsAccesses: true)
  var module = try parseSil(compiled.text)
  module.addPublicDefaultArguments()
  var early = try parseSil(compiled.early)
  for dependency in build.dependencies {
    guard let cache = build.cache else { continue }
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let settings = try getTemporaryName(
      (dependency.flags + dependency.sources).joined(separator: "\n"))
    let kept = cache.appendingPathComponent("\(dependency.module)-\(settings).sil")
    func changed(_ path: String) throws -> Date {
      try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        ?? .distantFuture
    }
    let isCurrent =
      try FileManager.default.fileExists(atPath: kept.path)
      && dependency.sources.allSatisfy { try changed($0) < (try changed(kept.path)) }
    let part = try parseSil(
      isCurrent
        ? try String(contentsOf: kept, encoding: .utf8)
        : try compileModule(dependency, to: kept).text)
    module.add(part)
    early.add(part)
  }
  let modules = Set(
    module.imports + build.dependencies.map(\.module) + [
      build.module, "Swift", "__C", "FoundationEssentials",
    ])
  let copies = Set(module.order + module.externalNames.keys).filter(isSilCopy).sorted()
  module.copies = try readCopies(copies, modules: modules)
  try module.readLibraryNames()
  module.exclusivity = SilExclusivity(early: early, final: module)
  return module
}

/// `early` is the program after `silAccessPass`, if it is wanted.
private func compileModule(
  _ build: SilBuild, to output: URL, showsAccesses: Bool = false
) throws -> (text: String, early: String) {
  let arguments =
    try [
      "swiftc", "-emit-sil", "-wmo", "-parse-as-library", "-module-name", build.module,
      "-suppress-warnings", "-o", output.path,
    ] + readSpecializingOptions(in: output.deletingLastPathComponent()) + build.flags
    + build.sources
  let hasPublicCode =
    try showsAccesses
    && build.sources.contains { path in
      let text = try String(contentsOfFile: path, encoding: .utf8)
      return ["public", "open", "package"].contains(where: text.contains)
    }
  let shown =
    (showsAccesses ? ["-Xllvm", "-sil-print-after=\(silAccessPass)"] : [])
    + (hasPublicCode ? ["-Xllvm", "-sil-print-before=\(silRemovalPass)"] : [])
  let compiled = try runSwiftTool(arguments + shown)
  guard compiled.status == 0 else {
    // The errors come after a listing of the whole program.
    throw SilCompileError(
      errors: shown.isEmpty ? compiled.errors : try runSwiftTool(arguments).errors)
  }
  let mark = "*** SIL module after "
  guard !showsAccesses || compiled.errors.contains(mark) else {
    throw SilError(description: "the Swift compiler doesn't show the accesses of a program")
  }
  var text = try String(contentsOf: output, encoding: .utf8)
  // The listing after a pass leaves out the declarations of types.
  let declarations = text[..<(text.range(of: "\nsil")?.lowerBound ?? text.endIndex)]
  let parts = compiled.errors.components(separatedBy: "*** SIL module before ")
  let listing = parts[0].components(separatedBy: mark).last ?? ""
  if let whole = parts.dropFirst().last {
    text = restoreDefaultArguments(in: text, from: whole, early: listing)
  }
  return (text, declarations + "\n" + listing)
}

/// Asks to read Swift files as compiled, whatever their rules look like.
struct SilRequest {
  /// Where to keep the module and its configuration.
  let directory: String?
}

/// Writes the module that describes a program, and its configuration.
func write(_ model: SilModel, to directory: String) throws {
  let folder = URL(fileURLWithPath: directory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  for (name, text) in [
    ("Program.tla", model.module), ("Program.cfg", model.config),
  ] + model.modules.sorted(by: { $0.key < $1.key }).map({ ("\($0.key).tla", $0.value) }) {
    try Data(text.utf8).write(to: folder.appendingPathComponent(name))
  }
}

func readSilProgram(
  _ paths: [String], prepare: (String) -> String = { $0 }
) throws -> SilModule {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer {
    do { try FileManager.default.removeItem(at: directory) } catch {
      logStderr("Could not remove \(directory.path): \(error)")
    }
  }
  do {
    let sources = try paths.enumerated().map { index, path -> String in
      let text = try String(contentsOfFile: path, encoding: .utf8)
      let prepared = prepare(text)
      if prepared == text { return path }
      let file = directory.appendingPathComponent("Input\(index).swift")
      try Data(prepared.utf8).write(to: file)
      return file.path
    }
    return try emitSil(SilBuild(module: "Program", sources: sources, flags: []), in: directory)
  } catch let error as SilCompileError {
    throw error.asSilError
  }
}
