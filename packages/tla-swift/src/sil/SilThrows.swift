/// How the message starts when a call throws an error that `-strictThrows` or `@neverThrows` forbids.
let silThrowMessage = "Swift throws "

/// Which functions must not throw.
struct SilThrowRules {
  private let module: SilModule
  private let tags: SilTags

  init(_ module: SilModule, _ tags: SilTags) {
    (self.module, self.tags) = (module, tags)
  }

  var isActive: Bool { tags.isStrictAboutThrows || !tags.neverThrowing.isEmpty }

  /// The name that a tag keeps a function by.
  static func key(_ function: SilFunction) -> String {
    silInitKey(function.name)
      ?? SilTranslator.identifier(silWithoutArguments(function.name))
  }

  func isTagged(_ function: SilFunction) -> Bool {
    errorType(function) != nil && tags.neverThrowing.contains(Self.key(function))
  }

  func forbids(_ function: SilFunction) -> Bool {
    isTagged(function)
      || tags.isStrictAboutThrows && errorType(function) != nil && !onlyRethrows(function)
  }

  /// Whether every error of the function comes from a closure that its caller gives it.
  func onlyRethrows(_ function: SilFunction) -> Bool {
    var name = silWithoutArguments(function.name)
    if silGenericTypes(function.name) != nil, let end = name.firstIndex(of: ")") {
      name = String(name[...end])
    }
    if name.hasPrefix("static ") { name.removeFirst(7) }
    return module.declarations.contains {
      $0.text.contains(" rethrows") && SilSignature($0.text)?.name(in: $0.owner) == name
    }
  }

  /// Refuses a tag that says nothing, because no call could break it.
  func checkTags() throws {
    let functions = callableFunctions(module)
    for name in tags.neverThrowing.sorted() {
      let found = functions.filter { Self.key($0) == name && errorType($0) != nil }
      guard !found.isEmpty else {
        throw SilError(
          description:
            "@neverThrows on \(name) needs a function that can throw and that code outside can call"
        )
      }
      // An override keeps the promise of the method that it overrides.
      let owners = found.compactMap(module.classOf)
      let roots = Set(owners.compactMap { module.superclasses($0).last })
      let isFamily =
        owners.count == found.count && Set(owners).count == found.count && roots.count == 1
      guard found.count == 1 || isFamily else {
        throw SilError(
          description:
            "@neverThrows on \(name) must name one function, and \(found.count) have that name")
      }
      if found.contains(where: onlyRethrows) {
        throw SilError(
          description:
            "@neverThrows on \(name): it rethrows, so only the closure that its caller gives it can throw"
        )
      }
    }
  }

  /// What must hold after a call that TLA+ names `answer`, with the error in `error`.
  func condition(_ function: SilFunction, _ answer: String, error: String? = nil) -> String {
    "(\(answer).k = \"throw\" => Assert(FALSE, \"\(silThrowMessage)\" \\o \(describe(error ?? "\(answer).r", function))))"
  }

  /// The error as Swift code, such as `ParseError.empty`.
  private func describe(_ error: String, _ function: SilFunction) -> String {
    func hasCases(_ type: String) -> Bool {
      module.nominals[type]?.kind == .enumeration && !tags.symmetric.contains(type)
    }
    let type = errorType(function) ?? "any Error"
    guard type == "any Error" else {
      return hasCases(type) ? "\"\(type).\" \\o \(error).t" : "\"\(type)\""
    }
    let enums = module.nominals.declared.map(\.key).filter {
      hasCases($0) && module.dispatch.conformances[$0]?.contains("Error") == true
    }
    guard !enums.isEmpty else { return "\(error).t" }
    let names = enums.map { "\"\($0)\"" }.joined(separator: ", ")
    return "\(error).t \\o (IF \(error).t \\in {\(names)} THEN \".\" \\o \(error).v.t ELSE \"\")"
  }
}

/// Whether the function starts a task that can end with an error. Swift drops it if nothing reads it.
func startsThrowingTask(_ function: SilFunction) -> Bool {
  function.blocks.flatMap(\.instructions).contains { instruction in
    let symbol = String(instruction.text.prefix { $0 != " " })
    return instruction.name == "function_ref" && isSilTaskInit(symbol)
      && !symbol.contains("s5NeverO")
  }
}
