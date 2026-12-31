import Foundation

let silCommandName = "sil"
let silDefaultCalls = 6
/// The most calls of each async function at once, as in tla-ts.
let silDefaultSlots = 2

/// Reads Swift with the Swift compiler and writes the TLA+ module that describes it. A file in a
/// Swift package is compiled with the rest of its module.
func compileSil(
  _ paths: [String], calls: Int?, sourceDirectory: URL? = nil, isDeadlockChecked: Bool = false,
  trace: [ObservedState]? = nil
) throws -> SilModel {
  let models = try compileSilGroups(
    paths, calls: calls, sourceDirectory: sourceDirectory, isDeadlockChecked: isDeadlockChecked,
    trace: trace)
  guard models.count == 1 else {
    let titles = models.compactMap { $0.group?.title }.joined(separator: " and ")
    throw SilError(description: "\(titles) need a check of their own")
  }
  return models[0]
}

/// Makes a model for each state that the rules are about.
func compileSilGroups(
  _ paths: [String], calls: Int?, sourceDirectory: URL? = nil, isDeadlockChecked: Bool = false,
  trace: [ObservedState]? = nil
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
  for path in paths {
    guard let found = try findPackageBuild(path) else { continue }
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
    _ module: SilModule, _ tags: SilTags, isPart: Bool, driver: SilDriver? = nil
  ) throws -> SilModel {
    func make(_ rung: SilRung, isDeferring: Bool) throws -> SilModel {
      var model = try makeSilModel(
        module, tags: tags, driver: driver, calls: calls, isDeadlockChecked: isDeadlockChecked,
        rung: rung, isDeferring: isDeferring, isPart: isPart, trace: isPart ? nil : trace,
        abstractPrograms: abstractPrograms)
      if model.canNarrow, trace == nil,
        let next = model.isScheduled && rung == .all ? .few : rung.next
      {
        model.narrowed = [try make(next, isDeferring: isDeferring)]
      }
      if model.didDefer {
        do { model.strict = [try make(rung, isDeferring: false)] } catch is SilError {}
      }
      return model
    }
    return try make(.all, isDeferring: true)
  }
  var program: SilModule
  do { program = try emitSil(build, in: directory) } catch let error as SilCompileError {
    throw error.asSilError
  }
  /// Compiles the program again together with code that makes the compiler write what was missing.
  func emit(adding source: String, name: String) throws -> SilModule {
    let file = directory.appendingPathComponent(name)
    try Data(source.utf8).write(to: file)
    var extended = SilBuild(
      module: build.module, sources: build.sources + [file.path], flags: build.flags)
    (extended.dependencies, extended.cache) = (build.dependencies, build.cache)
    return try emitSil(extended, in: directory)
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
  func makeModel(_ tags: SilTags, isPart: Bool) throws -> SilModel {
    var program = compiled
    if tags.initial.isEmpty, let state = stateType(program, rules: tags.stateRules),
      var driver = SilDriver(state: state, module: program, isPublicOnly: tags.isPublicOnly)
    {
      let file = "TlaSwiftDriver.swift"
      while true {
        do {
          return try makeModel(
            try emit(adding: driver.source + abstractInits, name: file), tags, isPart: isPart,
            driver: driver)
        } catch let error as SilCompileError {
          guard driver.remove(refusedIn: error.errors, file: file) else { throw error.asSilError }
        }
      }
    }
    var generic = SilGenericCalls(
      program,
      state: stateType(program, rules: tags.stateRules).map { String($0.prefix { $0 != "<" }) },
      isPublicOnly: tags.isPublicOnly)
    while !generic.isEmpty {
      do {
        program = try emit(adding: generic.source + abstractInits, name: SilGenericCalls.file)
        break
      } catch let error as SilCompileError { generic.remove(refusedIn: error.errors) }
    }
    program = generic.name(in: program)
    do {
      return try makeModel(program, tags, isPart: isPart)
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
        return try makeModel(generic.name(in: module), tags, isPart: isPart)
      } catch is SilMissingInit {
        throw SilError(description: "found no init for \(missing.type)")
      }
    }
  }
  let groups = groupRules(program, tags)
  guard groups.count > 1 else { return [try makeModel(tags, isPart: false)] }
  let models = try groups.map { group in
    var model = try makeModel(tags.only(group), isPart: true)
    model.group = group
    return model
  }
  let unused = models.dropFirst().reduce(models[0].unusedTags) { $0.intersection($1.unusedTags) }
  if let name = unused.min() {
    throw SilError(description: "the tagged \(name) must identify one action or init of the state")
  }
  return models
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
  let shown = showsAccesses ? ["-Xllvm", "-sil-print-after=\(silAccessPass)"] : []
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
  let text = try String(contentsOf: output, encoding: .utf8)
  // The listing after a pass leaves out the declarations of types.
  let declarations = text[..<(text.range(of: "\nsil")?.lowerBound ?? text.endIndex)]
  let listing = compiled.errors.components(separatedBy: mark).last ?? ""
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
