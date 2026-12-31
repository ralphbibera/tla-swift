/// tla-ts src/tlc/order.ts, lines 758-954

private func readModuleText(
  _ text: String?,
  _ sharedTokens: [Token]? = nil,
  _ sharedModule: Module? = nil
) throws -> ModuleText {
  let tokens: [Token]
  if let sharedTokens = sharedTokens {
    tokens = sharedTokens
  } else if let text = text {
    tokens = try tokenize(text)
  } else {
    tokens = []
  }
  let list = TokenList(tokens)
  let ranges = getRanges(list)
  var parsedModule = sharedModule
  return ModuleText(
    tokens: list,
    ranges: ranges,
    getModule: {
      if let parsedModule = parsedModule { return parsedModule }
      let module: Module
      if let text = text {
        module = try parse(text, .tlc, sourceTokens: tokens)
      } else {
        module = try parseModule("")
      }
      parsedModule = module
      return module
    }
  )
}

func createModuleSet(
  _ source: ModuleSource,
  _ loadModule: ModuleLoader?,
  _ parsedSources: OrderedMap<String, ParsedSource>
) throws -> ModuleSet {
  let modules = ModuleSet(source, loadModule, parsedSources)
  _ = try modules.getFile(nil)
  return modules
}

extension ModuleSet {
  // The parser reads \X(a, b) as a product only outside SANY's mode, so such a text is parsed again.
  private func readSharedText(_ text: String?) throws -> ModuleText {
    let parsed = text == nil ? nil : parsedSources.get(text!)
    var isProductRead = false
    if let parsed = parsed {
      for (index, token) in parsed.tokens.enumerated() {
        if token.text == "\\X" && getItem(parsed.tokens, index + 1)?.text == "(" {
          isProductRead = true
          break
        }
      }
    }
    return try readModuleText(text, parsed?.tokens, isProductRead ? nil : parsed?.module)
  }

  fileprivate func getFile(_ name: String?) throws -> ParsedModule {
    if let cached = files.get(name ?? "") { return cached }
    if name == nil, case .module(let module) = source {
      let file = ParsedModule(
        tokens: TokenList([]),
        start: 0,
        end: 0,
        isNested: false,
        isTreeOnly: true,
        isStandard: false,
        getModule: { module },
        text: nil,
        loaded: nil
      )
      files.set("", file)
      return file
    }
    var loaded: String? = nil
    if let name = name {
      if let value = try loadModule?(name) { loaded = value }
    }
    if loaded == nil, let name = name, sanyStandardModuleNames.contains(name) {
      let text = getSanyStandardModuleText(name)
      let moduleText = try readSharedText(text)
      let range = getModuleRange(moduleText.tokens, moduleText.ranges)
      let file = ParsedModule(
        tokens: moduleText.tokens,
        start: range.start,
        end: range.end,
        isNested: false,
        isTreeOnly: false,
        isStandard: true,
        getModule: {
          if let text = text {
            return try parseWithSanyError(moduleText.getModule, text, name)
          }
          return try moduleText.getModule()
        },
        text: text,
        loaded: nil
      )
      files.set(name, file)
      return file
    }
    let rootText: String?
    if case .text(let text) = source { rootText = text } else { rootText = nil }
    let text: String?
    if let name = name {
      if let loaded = loaded {
        text = loaded
      } else if let standard = getSanyStandardModuleText(name) {
        text = standard
      } else if let rootText = rootText {
        text = extractModule(rootText, name)
      } else {
        text = nil
      }
    } else {
      text = rootText
    }
    let moduleText = try readSharedText(text)
    let range = getModuleRange(moduleText.tokens, moduleText.ranges)
    let file = ParsedModule(
      tokens: moduleText.tokens,
      start: range.start,
      end: range.end,
      isNested: false,
      isTreeOnly: false,
      isStandard: false,
      getModule: {
        if let name = name, let text = text {
          return try parseWithSanyError(moduleText.getModule, text, name)
        }
        return try moduleText.getModule()
      },
      text: text,
      loaded: loaded
    )
    files.set(name ?? "", file)
    for entry in moduleText.ranges.entries {
      let nestedName = entry.key
      let nestedRange = entry.value
      if nestedRange.start == range.start || nestedModules.has(nestedName) { continue }
      nestedModules.set(
        nestedName,
        ParsedModule(
          tokens: moduleText.tokens,
          start: nestedRange.start,
          end: nestedRange.end,
          isNested: true,
          isTreeOnly: false,
          isStandard: false,
          getModule: {
            let found = findModule(try file.getModule().modules, nestedName)
            return try found ?? file.getModule()
          },
          text: nil,
          loaded: nil
        )
      )
    }
    return file
  }

  func getParsed(_ name: String?) throws -> ParsedModule {
    if let name = name, let nested = nestedModules.get(name) { return nested }
    return try getFile(name)
  }

  func getModule(_ name: String?, _ text: String) throws -> Module {
    let file = try getFile(name)
    return file.text == text ? try file.getModule() : try readModuleText(text).getModule()
  }

  func parseFile(_ text: String, _ name: String) throws -> Module {
    let file = try getFile(name)
    return file.text == text
      ? try file.getModule()
      : try parseWithSanyError(try readModuleText(text).getModule, text, name)
  }

  func getLoadedSource(_ name: String) throws -> String? {
    try getFile(name).loaded
  }
}

/// TLC reports a file that fails to parse as SANY's parse error in the module it names.
private func parseWithSanyError(
  _ getModule: () throws -> Module,
  _ text: String,
  _ name: String
) throws -> Module {
  do {
    return try getModule()
  } catch let error as TlaSyntaxError {
    guard let parseError = getSanyParseError(text) else { throw error }
    throw createSanyError(
      [
        SanyError(
          location: "In module \(name)",
          message: "Could not parse module \(name) from file \(name).tla")
      ],
      isFatal: true,
      parseError: parseError
    )
  }
}
