struct SemanticError: Error {
  let message: String
  let location: Location
}

struct SemanticWarning: Error {
  let message: String
  let location: Location
}

final class Module {
  let name: String
  var location: Location?
  var constants: [Symbol] = []
  var variables: [Symbol] = []
  var definitions: [Symbol] = []
  var assumptions: [(name: String?, expression: Expression, isAxiom: Bool)] = []
  var theorems: [(name: String, symbol: Symbol)] = []
  var extended: Set<String> = []
  var nestedModules: [String: Module] = [:]
  var ownNestedModules: Set<String> = []
  var usedNestedModules: Set<String> = []
  var dependencies: [String: Module] = [:]
  var instanceLimits: [Symbol: Level] = [:]
  var hasNonconstantTheorem = false

  init(name: String) { self.name = name }

  var symbols: [Symbol] { constants + variables + definitions }
}

/// Finds and resolves the modules of a specification.
final class ModuleLoader {
  private let readModule: (String) -> String?
  private let diagnostics: Diagnostics?
  private var modules: [String: Module] = [:]
  private var loading: Set<String> = []
  private var loadingOrder: [String] = []
  private var additionalModules: [String: SyntaxModule] = [:]
  private(set) var warnings: [SemanticWarning] = []
  private(set) var lintWarnings: [SemanticWarning] = []
  var onSource: ((String, String) -> Void)?
  var onParse: ((String) -> Void)?
  var onSemantic: ((String) -> Void)?

  init(readModule: @escaping (String) -> String?, diagnostics: Diagnostics? = nil) {
    self.readModule = readModule
    self.diagnostics = diagnostics
  }

  func addWarning(_ warning: SemanticWarning) { warnings.append(warning) }
  func register(_ module: Module) { modules[module.name] = module }

  private func lintRecordFields(_ module: Module) {
    let symbols = module.constants + module.definitions
    let builtinLocation = Location(
      module: "--TLA+ BUILTINS--", beginLine: 0, beginColumn: 0, endLine: 0, endColumn: 0)
    func visit(_ expression: Expression) {
      if expression.operation == .record || expression.operation == .setOfRecords {
        for (index, field) in expression.fields.enumerated()
        where index < expression.fieldLocations.count
          && expression.fieldLocations[index].module == module.name
        {
          let location: Location
          if let symbol = symbols.first(where: { $0.name == field }) {
            location = symbol.location
          } else if Resolver.constants[field] != nil || Operation.builtins[field] != nil {
            location = builtinLocation
          } else {
            continue
          }
          let text = """
            The field name "\(field)" in the record constructor is identical to the existing definition or declaration
            named \(field), located at \(location).
            The field in the record will not take the value of the \(field) definition or declaration.
            In TLA+, field names in records are strings, regardless of any similarly named declarations or definitions.
            Therefore, DOMAIN [\(field) |-> ...] = {"\(field)"} holds true.
            """
          lintWarnings.append(
            SemanticWarning(message: text, location: expression.fieldLocations[index]))
        }
      }
      for argument in expression.arguments { visit(argument) }
      for bound in expression.bounds { if let domain = bound.domain { visit(domain) } }
      if let other = expression.other { visit(other) }
      for update in expression.updates {
        for key in update.path { visit(key) }
        visit(update.value)
      }
      for unit in expression.units {
        switch unit {
        case .definition(let definition):
          switch definition.body {
          case .expression(let body): visit(body)
          case .function(_, let body): visit(body)
          case .instance: break
          }
        case .assumption(_, let assumption, _, _): visit(assumption)
        case .theorem(_, let theorem, _): if let theorem { visit(theorem) }
        default: break
        }
      }
    }
    for symbol in module.definitions {
      if let definition = symbol.definition, definition.module == module.name {
        visit(definition.body)
      }
    }
    for (_, expression, _) in module.assumptions { visit(expression) }
    for (_, symbol) in module.theorems {
      if let definition = symbol.definition { visit(definition.body) }
    }
  }

  private func checkExtends(source: String, moduleName: String) throws {
    guard let module = try? parseLegacyModules(source).first else { return }
    func check(_ module: ModuleSyntax) throws {
      for extendee in module.extends {
        if readModule(extendee.name) == nil {
          throw SanyFatalError(
            location: "In module \(moduleName)",
            message:
              "Cannot find source file for module \(extendee.name) imported in module \(moduleName).")
        }
      }
    }
    try check(module)
  }

  func loadedModule(_ name: String) -> Module? { modules[name] }

  func hasAdditionalModule(_ name: String) -> Bool { additionalModules[name] != nil }

  func hasModuleSource(_ name: String) -> Bool { readModule(name) != nil }

  func load(
    _ name: String, at location: Location = .unknown, importedIn importer: String? = nil
  ) throws -> Module {
    if let module = modules[name] { return module }
    guard loading.insert(name).inserted else {
      let start = loadingOrder.firstIndex(of: name) ?? 0
      let cycle = (loadingOrder[start...] + [name]).map { "\($0).tla" }.joined(separator: " --> ")
      throw SanyFatalError(
        location: "Unknown location",
        message: "Circular dependency among .tla files; dependency cycle is:\n  \(cycle)")
    }
    loadingOrder.append(name)
    defer {
      loading.remove(name)
      loadingOrder.removeLast()
    }
    if let importer,
      ["_DotTrace", "_TLAPlusCounterExample", "_TLCActionTrace", "_TLCTESpec", "_TLCTracePlain"]
        .contains(importer), CommunityModules.names.contains(name)
    {
      throw SanyFatalError(
        location: "In module \(importer)",
        message:
          "Cannot find source file for module \(name) imported in module \(importer).")
    }
    guard let source = readModule(name) else {
      if let syntax = additionalModules[name] {
        let module = try Resolver(loader: self, outer: nil, diagnostics: diagnostics).resolve(syntax)
        StandardModules.addBuiltins(to: module)
        lintRecordFields(module)
        modules[name] = module
        return module
      }
      let message =
        importer.map {
          "Cannot find source file for module \(name) imported in module \($0)."
        } ?? "Cannot find source file for module \(name)."
      throw SanyFatalError(
        location: importer.map { "In module \($0)" }, message: message)
    }
    try checkExtends(source: source, moduleName: name)
    onSource?(name, source)
    onParse?(name)
    let syntax: SyntaxModule
    do {
      let parsed = try parseModules(source)
      for extra in parsed.dropFirst() where extra.name != name {
        if additionalModules[extra.name] == nil {
          additionalModules[extra.name] = extra
        }
      }
      guard let first = parsed.first else {
        throw SemanticError(message: "Module \(name) is empty", location: location)
      }
      syntax = first
    } catch let error as SyntaxParseError {
      if let parseError = getSanyParseError(source) {
        throw SanyParseFailure(message: parseError, moduleName: name)
      }
      throw SyntaxError(message: error.message, line: error.line, column: error.column)
    }
    guard syntax.name == name else {
      throw SanyFatalError(
        location: "Unknown location",
        message:
          "File name '\(name)' does not match the name '\(syntax.name)' of the top level module it contains."
      )
    }
    let module = try Resolver(loader: self, outer: nil, diagnostics: diagnostics).resolve(syntax)
    StandardModules.addBuiltins(to: module)
    lintRecordFields(module)
    modules[name] = module
    onSemantic?(name)
    return module
  }
}

final class Scope {
  let outer: Scope?
  var symbols: [String: Symbol] = [:]
  var modules: [String: Module] = [:]

  init(outer: Scope?) { self.outer = outer }

  func find(_ name: String) -> Symbol? { symbols[name] ?? outer?.find(name) }
  func findModule(_ name: String) -> Module? { modules[name] ?? outer?.findModule(name) }
}

/// Replaces names with the symbols they stand for and computes levels.
final class Resolver {
  private let loader: ModuleLoader
  private let diagnostics: Diagnostics?
  private var scope: Scope
  private var moduleName = ""
  private var dependencies: [String: Module] = [:]
  private var currentModule: Module?
  private var hasExceptBase = false
  private var recursiveSymbols: [Symbol] = []
  private var recursiveLevels: [ObjectIdentifier: Int] = [:]
  private var scopeLevel = 0
  private var statements: [(Expression, Location, Bool)] = []
  private var instances: [(Module, [(symbol: Symbol, expression: Expression)], Location)] = []
  private var hasLabelScope = false
  private var isLabelForbidden = false
  private var isInExcept = false
  private var labelFormalParams: [String] = []
  private var seenLabels: Set<String> = []

  static let constants: [String: Value] = [
    "TRUE": .bool(true), "FALSE": .bool(false),
    "BOOLEAN": .set(EnumeratedSet([.bool(false), .bool(true)], isNormalized: true)),
    "STRING": .infinite(InfiniteSet(.strings)),
  ]

  private static func isBuiltin(_ name: String) -> Bool {
    constants[name] != nil || Operation.builtins[name] != nil
  }

  init(loader: ModuleLoader, outer: Scope?, diagnostics: Diagnostics? = nil) {
    self.loader = loader
    self.diagnostics = diagnostics
    scope = Scope(outer: outer)
  }

  private func emit(_ error: SemanticError) throws {
    if let diagnostics {
      diagnostics.error(error.message, at: error.location)
    } else {
      throw error
    }
  }

  private func attempt(_ body: () throws -> Void) throws {
    guard diagnostics != nil else {
      try body()
      return
    }
    do {
      try body()
    } catch let error as SemanticError {
      try emit(error)
    }
  }

  func resolve(_ syntax: ModuleSyntax) throws -> Module {
    let module = Module(name: syntax.name.name)
    currentModule = module
    module.location = syntax.location
    moduleName = module.name
    for instance in syntax.proofInstances {
      _ = try loader.load(
        instance.module.name, at: instance.module.location, importedIn: moduleName)
    }
    for name in syntax.extends {
      let extended =
        try scope.findModule(name.name)
        ?? loader.load(name.name, at: name.location, importedIn: moduleName)
      if scope.findModule(name.name) == nil { dependencies[extended.name] = extended }
      module.extended.formUnion(extended.extended.union([extended.name]))
      module.instanceLimits.merge(extended.instanceLimits, uniquingKeysWith: min)
      module.hasNonconstantTheorem = module.hasNonconstantTheorem || extended.hasNonconstantTheorem
      for symbol in extended.symbols where symbol.definition?.isLocal != true {
        if let existing = scope.find(symbol.name) {
          if existing === symbol { continue }
          if symbolClass(existing) != symbolClass(symbol) {
            throw SemanticError(
              message:
                "The \(symbolClassName(symbol)) of '\(symbol.name)' conflicts with \nits \(symbolClassName(existing)) at \(existing.location).",
              location: symbol.location)
          }
          loader.addWarning(
            SemanticWarning(
              message:
                "Warning: the \(symbolClassName(existing)) of '\(symbol.name)' conflicts with \nits \(symbolClassName(existing)) at \(existing.location).",
              location: symbol.location))
          continue
        }
        scope.symbols[symbol.name] = symbol
        switch symbol.kind {
        case .constant: module.constants.append(symbol)
        case .variable: module.variables.append(symbol)
        default: module.definitions.append(symbol)
        }
      }
      for (nestedName, nested) in extended.nestedModules {
        if let existing = scope.modules[nestedName] {
          if existing === nested { continue }
        } else if scope.findModule(nestedName) !== nested {
          scope.modules[nestedName] = nested
          module.nestedModules[nestedName] = nested
        }
      }
      module.assumptions += extended.assumptions
      module.theorems += extended.theorems
    }
    for unit in syntax.units { try attempt { try resolve(unit, in: module) } }
    module.dependencies = dependencies
    if diagnostics?.hasErrors != true {
      let levels = LevelChecker()
      try attempt { try levels.check(module.definitions) }
      for (expression, location, assumption) in statements {
        try attempt {
          try levels.check(expression, at: location, assumption: assumption)
          if !assumption && expression.level != .constant { module.hasNonconstantTheorem = true }
        }
      }
      for (source, substitutions, location) in instances {
        try attempt {
          let limits = try levels.check(source, substitutions: substitutions, at: location)
          module.instanceLimits.merge(limits, uniquingKeysWith: min)
        }
      }
    }
    for symbol in recursiveSymbols where symbol.definition?.body.operation == .name {
      try emit(
        SemanticError(
          message: "Symbol \(symbol.name) declared in RECURSIVE statement but not defined.",
          location: symbol.location))
    }
    for (index, variable) in module.variables.enumerated() { variable.index = index }
    return module
  }
  func resolve(_ syntax: SyntaxModule) throws -> Module {
    let module = Module(name: syntax.name)
    moduleName = module.name
    let extends: [Identifier] = syntax.extends.enumerated().map { index, extendee in
      let location =
        index < syntax.extendsRanges.count
        ? syntaxLowerRange(syntax.extendsRanges[index], moduleName)
        : syntaxLowerLocation(syntax.location, moduleName)
      return Identifier(name: extendee, location: location)
    }
    for name in extends {
      let extended =
        try scope.findModule(name.name)
        ?? loader.load(name.name, at: name.location, importedIn: moduleName)
      if scope.findModule(name.name) == nil { dependencies[extended.name] = extended }
      module.extended.formUnion(extended.extended.union([extended.name]))
      module.instanceLimits.merge(extended.instanceLimits, uniquingKeysWith: min)
      module.hasNonconstantTheorem = module.hasNonconstantTheorem || extended.hasNonconstantTheorem
      for symbol in extended.symbols where symbol.definition?.isLocal != true {
        if let existing = scope.find(symbol.name) {
          if existing === symbol { continue }
          if symbolClass(existing) != symbolClass(symbol) {
            throw SemanticError(
              message:
                "The \(symbolClassName(symbol)) of '\(symbol.name)' conflicts with \nits \(symbolClassName(existing)) at \(existing.location).",
              location: symbol.location)
          }
          loader.addWarning(
            SemanticWarning(
              message:
                "Warning: the \(symbolClassName(existing)) of '\(symbol.name)' conflicts with \nits \(symbolClassName(existing)) at \(existing.location).",
              location: symbol.location))
          continue
        }
        scope.symbols[symbol.name] = symbol
        switch symbol.kind {
        case .constant: module.constants.append(symbol)
        case .variable: module.variables.append(symbol)
        default: module.definitions.append(symbol)
        }
      }
      for (nestedName, nested) in extended.nestedModules {
        if let existing = scope.modules[nestedName] {
          if existing === nested { continue }
        } else if scope.findModule(nestedName) !== nested {
          scope.modules[nestedName] = nested
          module.nestedModules[nestedName] = nested
        }
      }
      module.assumptions += extended.assumptions
      module.theorems += extended.theorems
    }
    for unit in syntax.units {
      try attempt {
        switch unit.kind {
        case .constants:
          for declaration in unit.declarations {
            let location = syntaxLowerLocation(declaration.location, moduleName)
            let symbol = Symbol(
              declaration.name, .constant, arity: declaration.arity, at: location)
            try declare(symbol)
            if scope.symbols[symbol.name] === symbol { module.constants.append(symbol) }
          }
        case .variables:
          for declaration in unit.declarations {
            let location = syntaxLowerLocation(declaration.location, moduleName)
            let symbol = Symbol(declaration.name, .variable, at: location)
            try declare(symbol)
            if scope.symbols[symbol.name] === symbol { module.variables.append(symbol) }
          }
        case .definition:
          if let definition = unit.definition {
            module.definitions += try defineSyntax(definition)
          } else if let lowered = syntaxLowerUnit(unit, moduleName) {
            try resolve(lowered, in: module)
          }
        case .instance:
          if let instance = unit.instance {
            if let name = instance.name {
              module.definitions += try defineInstanceSyntax(instance, name: name)
            } else {
              let resolved = try resolvedInstance(instance)
              let created = try instantiate(
                resolved, prefix: "", parameters: [], isLocal: instance.isLocal,
                location: resolved.location, resolveSubstitutions: false)
              let suppress = module.extended.contains(instance.module)
              for symbol in created {
                if try declareInstance(
                  symbol, from: instance.module, suppressWarnings: suppress
                ) { module.definitions.append(symbol) }
              }
            }
          }
        case .assumption:
          if let assumption = unit.assumption {
            let location = syntaxLowerLocation(assumption.location, moduleName)
            try checkRecursiveSection(location, "An ASSUME")
            let expression: Expression
            if assumption.name != nil {
              expression = try withLabelScope { try resolveExpression(assumption.expression) }
            } else {
              expression = try resolveExpression(assumption.expression)
            }
            statements.append((expression, location, true))
            module.assumptions.append((assumption.name, expression, assumption.isAxiom))
            if let name = assumption.name {
              let identifier = Identifier(name: name, location: location)
              try declareNamed(identifier, expression, location)
              if let symbol = scope.symbols[name],
                !module.definitions.contains(where: { $0 === symbol })
              {
                module.definitions.append(symbol)
              }
            }
          }
        case .theorem:
          if let theorem = unit.theorem,
            let expression = syntaxLowerTheoremExpression(theorem.statement, moduleName)
          {
            let location = syntaxLowerLocation(theorem.location, moduleName)
            try checkRecursiveSection(location, "A THEOREM")
            if theorem.name != nil {
              try withLabelScope { try resolve(expression) }
            } else {
              try resolve(expression)
            }
            statements.append((expression, location, false))
            if let name = theorem.name {
              let identifier = Identifier(name: name, location: location)
              try declareNamed(identifier, expression, location)
              if let symbol = scope.symbols[name] {
                if !module.theorems.contains(where: { $0.symbol === symbol }) {
                  module.theorems.append((name, symbol))
                }
                if !module.definitions.contains(where: { $0 === symbol }) {
                  module.definitions.append(symbol)
                }
              }
            }
          }
        default:
          if let lowered = syntaxLowerUnit(unit, moduleName) {
            try resolve(lowered, in: module)
          }
        }
      }
    }
    module.dependencies = dependencies
    if diagnostics?.hasErrors != true {
      let levels = LevelChecker()
      try attempt { try levels.check(module.definitions) }
      for (expression, location, assumption) in statements {
        try attempt {
          try levels.check(expression, at: location, assumption: assumption)
          if !assumption && expression.level != .constant { module.hasNonconstantTheorem = true }
        }
      }
      for (source, substitutions, location) in instances {
        try attempt {
          let limits = try levels.check(source, substitutions: substitutions, at: location)
          module.instanceLimits.merge(limits, uniquingKeysWith: min)
        }
      }
    }
    for symbol in recursiveSymbols where symbol.definition?.body.operation == .name {
      try emit(
        SemanticError(
          message: "Symbol \(symbol.name) declared in RECURSIVE statement but not defined.",
          location: symbol.location))
    }
    for (index, variable) in module.variables.enumerated() { variable.index = index }
    return module
  }


  private func symbolClass(_ symbol: Symbol) -> Int {
    switch symbol.kind {
    case .definition, .parameter: return 1
    case .constant, .variable: return 0
    }
  }

  private func symbolClassName(_ symbol: Symbol) -> String {
    symbolClass(symbol) == 1 ? "definition" : "declaration"
  }

  private func declare(_ symbol: Symbol, isInherited: Bool = false) throws {
    if Self.isBuiltin(symbol.name) {
      try emit(
        SemanticError(
          message:
            "Symbol \(symbol.name) is a built-in operator, and cannot be redefined.",
          location: symbol.location))
      return
    }
    if let existing = scope.find(symbol.name), existing !== symbol {
      let isSameSource = existing.location == symbol.location && existing.location != .unknown
      let isRedefinition =
        existing.kind == .definition && symbol.kind == .definition && (isInherited || isSameSource)
      if !isRedefinition && !isSameSource {
        let sameKind = existing.kind == symbol.kind && existing.arity == symbol.arity
        if symbol.kind == .parameter || !sameKind {
          if symbol.kind == .definition, existing.kind == .parameter {
            try emit(
              SemanticError(
                message: "Operator \(symbol.name) already defined or declared.",
                location: symbol.location))
          }
          try emit(
            SemanticError(
              message:
                "Multiply-defined symbol '\(symbol.name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
              location: symbol.location))
        } else {
          let isFunction =
            symbol.definition?.body.operation == .function
            || symbol.definition?.body.operation == .recursiveFunction
          if !isFunction {
            diagnostics?.warning(
              "Multiple declarations or definitions for symbol \(symbol.name).  \nThis duplicates the one at \(existing.location).",
              at: symbol.location)
          }
          if symbol.kind == .definition {
            let message =
              isFunction
              ? "Function name `\(symbol.name)' already defined or declared."
              : "Operator \(symbol.name) already defined or declared."
            try emit(SemanticError(message: message, location: symbol.location))
          }
        }
        return
      }
    }
    scope.symbols[symbol.name] = symbol
  }

  private func declareInstance(
    _ symbol: Symbol, from module: String, suppressWarnings: Bool = false
  ) throws -> Bool {
    if suppressWarnings { return true }
    if let existing = scope.find(symbol.name), existing !== symbol {
      func origin(_ symbol: Symbol) -> Symbol {
        var current = symbol
        while let source = current.instanceSource, source !== current {
          current = source
        }
        return current
      }
      if let left = existing.definition?.module, let right = symbol.definition?.module,
        left == right, right != module
      {
        return true
      }
      if existing.location == symbol.location && existing.location != .unknown {
        return true
      }
      if symbolClass(existing) == symbolClass(symbol) && existing.arity == symbol.arity {
        loader.addWarning(
          SemanticWarning(
            message:
              "Multiple declarations or definitions for symbol \(symbol.name).  \nThis duplicates the one at \(existing.location).",
            location: symbol.location))
        return false
      }
      throw SemanticError(
        message:
          "Multiply-defined symbol '\(symbol.name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
        location: symbol.location)
    }
    scope.symbols[symbol.name] = symbol
    return true
  }

  private func checkRecursiveSection(_ location: Location, _ type: String) throws {
    let hasPending = recursiveSymbols.contains {
      recursiveLevels[ObjectIdentifier($0)] == scopeLevel && $0.definition?.body.operation == .name
    }
    guard hasPending else { return }
    try emit(
      SemanticError(
        message: "\(type) may not appear within a recursive definition section.",
        location: location))
  }

  private func resolve(_ unit: Unit, in module: Module) throws {
    switch unit {
    case .constants(let declarations):
      if let first = declarations.first?.location, let last = declarations.last?.location {
        let location = Location(
          module: first.module, beginLine: first.beginLine,
          beginColumn: max(1, first.beginColumn - 10), endLine: last.endLine,
          endColumn: last.endColumn)
        try checkRecursiveSection(location, "A declaration")
      }
      for declaration in declarations {
        let symbol = Symbol(
          declaration.name, .constant, arity: declaration.arity, at: declaration.location)
        try declare(symbol)
        if scope.symbols[symbol.name] === symbol { module.constants.append(symbol) }
      }
    case .variables(let names):
      if let first = names.first?.location, let last = names.last?.location {
        let location = Location(
          module: first.module, beginLine: first.beginLine,
          beginColumn: max(1, first.beginColumn - 10), endLine: last.endLine,
          endColumn: last.endColumn)
        try checkRecursiveSection(location, "A VARIABLE declaration")
      }
      for name in names {
        let symbol = Symbol(name.name, .variable, at: name.location)
        try declare(symbol)
        if scope.symbols[symbol.name] === symbol { module.variables.append(symbol) }
      }
    case .recursive(let declarations):
      let symbols = try declareRecursive(declarations)
      recursiveSymbols += symbols
      for symbol in symbols { module.definitions.append(symbol) }
    case .definition(let definition):
      module.definitions += try define(definition)
    case .instance(let instance, let isLocal):
      if scope.findModule(instance.module.name) != nil {
        module.usedNestedModules.insert(instance.module.name)
      }
      let created = try instantiate(
        instance, prefix: "", parameters: [], isLocal: isLocal, location: instance.location)
      let suppress = module.extended.contains(instance.module.name)
      for symbol in created {
        if try declareInstance(
          symbol, from: instance.module.name, suppressWarnings: suppress
        ) { module.definitions.append(symbol) }
      }
    case .assumption(let name, let expression, let isAxiom, let location):
      try checkRecursiveSection(location, "An ASSUME")
      if name != nil {
        try withLabelScope { try resolve(expression) }
      } else {
        try resolve(expression)
      }
      statements.append((expression, location, true))
      module.assumptions.append((name?.name, expression, isAxiom))
      if let name {
        try declareNamed(name, expression, location)
        if let symbol = scope.symbols[name.name],
          !module.definitions.contains(where: { $0 === symbol })
        {
          module.definitions.append(symbol)
        }
      }
    case .theorem(let name, let expression, let location):
      guard let expression else { return }
      try checkRecursiveSection(location, "A THEOREM")
      if name != nil {
        try withLabelScope { try resolve(expression) }
      } else {
        try resolve(expression)
      }
      statements.append((expression, location, false))
      if let name {
        try declareNamed(name, expression, location)
        if let symbol = scope.symbols[name.name] {
          if !module.theorems.contains(where: { $0.symbol === symbol }) {
            module.theorems.append((name.name, symbol))
          }
          if !module.definitions.contains(where: { $0 === symbol }) {
            module.definitions.append(symbol)
          }
        }
      }
    case .module(let syntax):
      try checkRecursiveSection(syntax.location, "A MODULE ")
      let nestedName = syntax.name.name
      if let existing = scope.modules[nestedName] ?? module.nestedModules[nestedName] ?? loader.loadedModule(nestedName) {
        try emit(
          SemanticError(
            message:
              "Multiply-defined module '\(nestedName)': this definition or declaration conflicts \nwith the one at \(existing.location ?? .unknown).",
            location: syntax.location))
        return
      }
      let resolver = Resolver(loader: loader, outer: scope, diagnostics: diagnostics)
      let nested = try resolver.resolve(syntax)
      scope.modules[nestedName] = nested
      module.nestedModules[nestedName] = nested
      module.ownNestedModules.insert(nestedName)
      dependencies.merge(resolver.dependencies) { existing, _ in existing }
    }
  }

  private func declareNamed(
    _ name: Identifier, _ expression: Expression, _ location: Location
  ) throws {
    if let existing = scope.find(name.name), existing.kind == .definition {
      if existing.isTheoremOrAssumption {
        loader.addWarning(
          SemanticWarning(
            message:
              "Multiple declarations or definitions for symbol \(name.name).  \nThis duplicates the one at \(existing.location).",
            location: location))
        return
      }
      try emit(
        SemanticError(
          message:
            "Multiply-defined symbol '\(name.name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
          location: location))
      return
    }
    let symbol = Symbol(name.name, .definition, at: location)
    symbol.isTheoremOrAssumption = true
    symbol.definition = OperatorDefinition(
      name: name.name, parameters: [], body: expression, location: location, module: moduleName,
      isLocal: false)
    try declare(symbol)
  }

  private func declareRecursive(_ declarations: [OperatorDeclaration]) throws -> [Symbol] {
    try declarations.map { declaration in
      let symbol = Symbol(
        declaration.name, .definition, arity: declaration.arity, at: declaration.location)
      let parameters = (0..<declaration.arity).map {
        Symbol("_\($0)", .parameter, at: declaration.location)
      }
      let definition = OperatorDefinition(
        name: declaration.name, parameters: parameters,
        body: Expression(.name, at: declaration.location), location: declaration.location,
        module: moduleName, isLocal: false)
      definition.isRecursive = true
      symbol.definition = definition
      if Self.isBuiltin(symbol.name) {
        try emit(
          SemanticError(
            message: "Symbol \(symbol.name) is a built-in operator, and cannot be redefined.",
            location: symbol.location))
      } else if let existing = scope.find(symbol.name), existing !== symbol {
        if symbolClass(existing) == symbolClass(symbol) && existing.arity == symbol.arity {
          loader.addWarning(
            SemanticWarning(
              message:
                "Multiple declarations or definitions for symbol \(symbol.name).  \nThis duplicates the one at \(existing.location).",
              location: symbol.location))
        } else {
          try emit(
            SemanticError(
              message:
                "Multiply-defined symbol '\(symbol.name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
              location: symbol.location))
        }
      } else {
        scope.symbols[symbol.name] = symbol
      }
      recursiveLevels[ObjectIdentifier(symbol)] = scopeLevel
      return symbol
    }
  }

  private func withScope<Result>(_ body: () throws -> Result) rethrows -> Result {
    let outer = scope
    scope = Scope(outer: outer)
    defer { scope = outer }
    return try body()
  }

  private func declareParameters(_ declarations: [OperatorDeclaration]) throws -> [Symbol] {
    try declarations.map {
      let symbol = Symbol($0.name, .parameter, arity: $0.arity, at: $0.location)
      try declare(symbol)
      return symbol
    }
  }

  private func define(_ syntax: DefinitionSyntax) throws -> [Symbol] {
    let name = syntax.name.name
    if scope.find(name) == nil, syntax.parameters.contains(where: { $0.name == name }) {
      try emit(
        SemanticError(
          message: "Operator \(name) already defined or declared.",
          location: syntax.location))
      return []
    }
    if scope.find(name) == nil, Self.isBuiltin(name) {
      let isFunction = syntax.parameters.isEmpty && {
        if case .function = syntax.body { return true }
        return false
      }()
      if isFunction {
        try emit(
          SemanticError(
            message: "Function name `\(name)' already defined or declared.",
            location: syntax.location))
      } else if case .instance = syntax.body {
        try emit(
          SemanticError(
            message:
              "Symbol \(name) is a built-in operator, and cannot be redefined.",
            location: syntax.location))
      } else {
        try emit(
          SemanticError(
            message: "Operator \(name) already defined or declared.",
            location: syntax.location))
        try emit(
          SemanticError(
            message:
              "Symbol \(name) is a built-in operator, and cannot be redefined.",
            location: syntax.location))
      }
      return []
    }
    if case .instance = syntax.body, let existing = scope.find(name),
      let definition = existing.definition, definition.isRecursive,
      definition.body.operation == .name
    {
      try emit(
        SemanticError(
          message:
            "Multiply-defined symbol '\(name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
          location: syntax.location))
      return []
    }
    if case .instance(let instance) = syntax.body {
      if let existing = scope.find(name), existing.kind == .definition {
        try emit(
          SemanticError(
            message:
              "Multiply-defined symbol '\(name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
            location: syntax.location))
        return []
      }
      let instanceSymbol = Symbol(
        name, .definition, arity: syntax.parameters.count, at: syntax.location)
      let parameters = (0..<syntax.parameters.count).map {
        Symbol("_parameter\($0)", .parameter, arity: 0, at: syntax.name.location)
      }
      let placeholder = OperatorDefinition(
        name: name, parameters: parameters, body: Expression(.name, at: syntax.location),
        location: syntax.location, module: moduleName, isLocal: syntax.isLocal)
      placeholder.isInstance = true
      instanceSymbol.definition = placeholder
      try declare(instanceSymbol)
      if scope.findModule(instance.module.name) != nil {
        currentModule?.usedNestedModules.insert(instance.module.name)
      }
      let created = try withScope {
        try instantiate(
          instance, prefix: name + "!", parameters: try declareParameters(syntax.parameters),
          isLocal: syntax.isLocal, location: syntax.location)
      }
      var accepted: [Symbol] = [instanceSymbol]
      for symbol in created {
        if try declareInstance(symbol, from: instance.module.name) {
          scope.symbols[symbol.name] = symbol
          accepted.append(symbol)
        }
      }
      return accepted
    }
    if let existing = scope.find(name), let definition = existing.definition,
      definition.isRecursive, definition.body.operation == .name
    {
      let isFunction: Bool
      if case .function = syntax.body { isFunction = true } else { isFunction = false }
      if recursiveLevels[ObjectIdentifier(existing)] != scopeLevel {
        if !isFunction {
          loader.addWarning(
            SemanticWarning(
              message:
                "Multiple declarations or definitions for symbol \(name).  \nThis duplicates the one at \(existing.location).",
              location: syntax.location))
        }
        try emit(
          SemanticError(
            message:
              "\(isFunction ? "Recursive function" : "Recursive operator") \(name) defined at wrong LET/IN level.",
            location: syntax.location))
        if case .function(let bounds, let expression) = syntax.body {
          try? withScope {
            for bound in bounds {
              if let domain = bound.domain { try resolve(domain) }
            }
            try resolve(expression)
          }
        }
        return []
      }
      guard definition.parameters.count == syntax.parameters.count,
        (syntax.parameters.last?.arity ?? 0) == 0
      else {
        try emit(
          SemanticError(
            message:
              "Definition of \(name) has different arity than its RECURSIVE declaration.",
            location: syntax.location))
        recursiveSymbols.removeAll { $0 === existing }
        return []
      }
      let resolved = try makeDefinition(syntax)
      existing.location = syntax.location
      existing.definition = resolved
      resolved.isRecursive = true
      return []
    }
    let symbol = Symbol(
      name, .definition, arity: syntax.parameters.count, at: syntax.location)
    if let existing = scope.find(name), existing.definition?.isInstance == true {
      try emit(
        SemanticError(
          message: "Operator \(name) already defined or declared.",
          location: syntax.location))
      try emit(
        SemanticError(
          message:
            "Multiply-defined symbol '\(name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
          location: syntax.location))
      return []
    }
    symbol.definition = try makeDefinition(syntax)
    try declare(symbol)
    return [symbol]
  }

  private func withLabelScope<Result>(_ body: () throws -> Result) rethrows -> Result {
    let previousScope = hasLabelScope
    let previousForbidden = isLabelForbidden
    let previousInExcept = isInExcept
    let previousParams = labelFormalParams
    let previousLabels = seenLabels
    hasLabelScope = true
    isLabelForbidden = false
    labelFormalParams = []
    seenLabels = []
    defer {
      hasLabelScope = previousScope
      isLabelForbidden = previousForbidden
      isInExcept = previousInExcept
      labelFormalParams = previousParams
      seenLabels = previousLabels
    }
    return try body()
  }

  private func makeDefinition(_ syntax: DefinitionSyntax) throws -> OperatorDefinition {
    try withScope {
      let parameters = try declareParameters(syntax.parameters)
      let body: Expression
      switch syntax.body {
      case .expression(let expression): body = expression
      case .function(let bounds, let expression):
        body = Expression(.function, [expression], at: expression.location)
        body.bounds = bounds
        let own = Symbol(syntax.name.name, .parameter, at: syntax.name.location)
        scope.symbols[own.name] = own
        try withLabelScope { try resolve(body) }
        try validateValueContexts(body)
        if uses(own, in: expression) {
          body.operation = .recursiveFunction
          body.symbol = own
        }
        let definition = OperatorDefinition(
          name: syntax.name.name, parameters: parameters, body: body, location: syntax.location,
          module: moduleName, isLocal: syntax.isLocal)
        definition.isFunctionDefinition = true
        return definition
      case .instance:
        try emit(SemanticError(message: "Unexpected INSTANCE", location: syntax.location))
        return OperatorDefinition(
          name: syntax.name.name, parameters: parameters,
          body: Expression(.name, at: syntax.location), location: syntax.location,
          module: moduleName, isLocal: syntax.isLocal)
      }
      try withLabelScope { try resolve(body) }
      try validateValueContexts(body)
      return OperatorDefinition(
        name: syntax.name.name, parameters: parameters, body: body, location: syntax.location,
        module: moduleName, isLocal: syntax.isLocal)
    }
  }

  private func labelParameters(_ expression: Expression) -> [(String, Location)] {
    guard let part = expression.parts.first else { return [] }
    return part.arguments.compactMap { argument in
      guard argument.operation == .name, let first = argument.parts.first else { return nil }
      return (first.name, argument.location)
    }
  }

  private func checkLabel(_ expression: Expression) throws {
    let params = labelParameters(expression)
    let name = expression.text
    if !hasLabelScope {
      try emit(
        SemanticError(
          message: "Label not in definition or proof step.", location: expression.location))
      return
    }
    if isInExcept {
      try emit(
        SemanticError(
          message: "Labels inside EXCEPT clauses are not yet implemented.",
          location: expression.location))
      return
    }
    var legal: [String] = []
    for (param, location) in params {
      if let symbol = scope.find(param), symbol.kind == .parameter {
        legal.append(param)
      } else {
        try emit(
          SemanticError(
            message: "Illegal parameter \(param) of label `\(name)'.", location: location))
      }
    }
    for (index, param) in legal.enumerated()
    where legal.firstIndex(of: param) != index {
      try emit(
        SemanticError(
          message: "Repeated formal parameter \(param) \nin label `\(name)'.",
          location: expression.location))
    }
    for formal in labelFormalParams where !legal.contains(formal) {
      try emit(
        SemanticError(
          message: "Label \(name) must contain formal parameter `\(formal)'.",
          location: expression.location))
    }
    var extra: [String] = []
    for param in legal where !labelFormalParams.contains(param) && !extra.contains(param) {
      extra.append(param)
    }
    for (param, _) in params where !legal.contains(param) && !extra.contains(param) {
      extra.append(param)
    }
    if !extra.isEmpty {
      try emit(
        SemanticError(
          message:
            "Label \(name) declares extra parameter(s)  \(extra.map { "\($0)  " }.joined())",
          location: expression.location))
    }
    if seenLabels.contains(name) {
      try emit(
        SemanticError(
          message: "Duplicate label `\(name)'.", location: expression.location))
    } else {
      seenLabels.insert(name)
    }
  }

  private func resolvedInstance(_ instance: SyntaxInstance) throws -> InstanceSyntax {
    let built = buildSyntaxInstance(instance, moduleName)
    var substitutions: [(name: Identifier, expression: Expression)] = []
    for substitution in instance.substitutions {
      let name = Identifier(
        name: Operators.canonical(substitution.name),
        location: syntaxLowerLocation(
          SyntaxPoint(
            line: substitution.nameRange.start.line,
            column: substitution.nameRange.start.column,
            range: substitution.nameRange), moduleName))
      substitutions.append((name, try resolveExpression(substitution.expression)))
    }
    return InstanceSyntax(
      module: built.module, substitutions: substitutions, location: built.location)
  }

  private func defineInstanceSyntax(_ instance: SyntaxInstance, name: String) throws -> [Symbol] {
    let location = syntaxLowerLocation(instance.location, moduleName)
    if let existing = scope.find(name), let definition = existing.definition,
      definition.isRecursive, definition.body.operation == .name
    {
      try emit(
        SemanticError(
          message:
            "Multiply-defined symbol '\(name)': this definition or declaration conflicts \nwith the one at \(existing.location).",
          location: location))
      return []
    }
    let parameters = instance.params.map {
      OperatorDeclaration(
        name: $0.name, arity: $0.arity,
        location: syntaxLowerLocation($0.location ?? instance.location, moduleName))
    }
    let instanceSymbol = Symbol(
      name, .definition, arity: parameters.count, at: location)
    let placeholderParameters = (0..<parameters.count).map {
      Symbol("_parameter\($0)", .parameter, arity: 0, at: location)
    }
    let placeholder = OperatorDefinition(
      name: name, parameters: placeholderParameters, body: Expression(.name, at: location),
      location: location, module: moduleName, isLocal: instance.isLocal)
    placeholder.isInstance = true
    instanceSymbol.definition = placeholder
    try declare(instanceSymbol)
    let created = try withScope {
      let parameterSymbols = try declareParameters(parameters)
      let resolved = try resolvedInstance(instance)
      return try instantiate(
        resolved, prefix: name + "!", parameters: parameterSymbols,
        isLocal: instance.isLocal, location: location, resolveSubstitutions: false)
    }
    var accepted: [Symbol] = []
    for symbol in created {
      if try declareInstance(symbol, from: instance.module) {
        scope.symbols[symbol.name] = symbol
        accepted.append(symbol)
      }
    }
    return accepted
  }

  private func defineSyntax(_ syntax: SyntaxDefinition) throws -> [Symbol] {
    let name = Operators.canonical(syntax.name)
    let location = syntaxLowerLocation(syntax.location, moduleName)
    let params = syntax.params.map {
      OperatorDeclaration(
        name: Operators.canonical($0.name), arity: $0.arity,
        location: syntaxLowerLocation($0.location ?? syntax.location, moduleName))
    }
    if scope.find(name) == nil, params.contains(where: { $0.name == name }) {
      try emit(
        SemanticError(
          message: "Operator \(name) already defined or declared.", location: location))
      return []
    }
    if scope.find(name) == nil, Self.isBuiltin(name) {
      if syntax.kind == .function {
        try emit(
          SemanticError(
            message: "Function name `\(name)' already defined or declared.", location: location))
      } else {
        try emit(
          SemanticError(
            message: "Operator \(name) already defined or declared.", location: location))
        try emit(
          SemanticError(
            message: "Symbol \(name) is a built-in operator, and cannot be redefined.",
            location: location))
      }
      return []
    }
    if let existing = scope.find(name), let definition = existing.definition,
      definition.isRecursive, definition.body.operation == .name
    {
      if recursiveLevels[ObjectIdentifier(existing)] != scopeLevel {
        loader.addWarning(
          SemanticWarning(
            message:
              "Multiple declarations or definitions for symbol \(name).  \nThis duplicates the one at \(existing.location).",
            location: location))
        try emit(
          SemanticError(
            message:
              "Recursive operator \(name) defined at wrong LET/IN level.",
            location: location))
        return []
      }
      guard definition.parameters.count == params.count,
        (params.last?.arity ?? 0) == 0
      else {
        try emit(
          SemanticError(
            message:
              "Definition of \(name) has different arity than its RECURSIVE declaration.",
            location: location))
        recursiveSymbols.removeAll { $0 === existing }
        return []
      }
      let resolved = try makeSyntaxDefinition(syntax, params: params)
      existing.location = location
      existing.definition = resolved
      resolved.isRecursive = true
      return []
    }
    let symbol = Symbol(name, .definition, arity: params.count, at: location)
    symbol.definition = try makeSyntaxDefinition(syntax, params: params)
    try declare(symbol)
    return [symbol]
  }

  private func makeSyntaxDefinition(
    _ syntax: SyntaxDefinition, params: [OperatorDeclaration]
  ) throws -> OperatorDefinition {
    try withScope {
      let parameters = try declareParameters(params)
      let location = syntaxLowerLocation(syntax.location, moduleName)
      if syntax.kind == .function {
        let body = buildSyntaxExpression(syntax.body, moduleName)
        let function = Expression(.function, [body], at: location)
        function.bounds = buildSyntaxBounds(syntax.bounds, moduleName)
        let own = Symbol(
          Operators.canonical(syntax.name), .parameter, at: location)
        scope.symbols[own.name] = own
        try withLabelScope { try resolve(function) }
        try validateValueContexts(function)
        if uses(own, in: body) {
          function.operation = .recursiveFunction
          function.symbol = own
        }
        return OperatorDefinition(
          name: Operators.canonical(syntax.name), parameters: parameters, body: function,
          location: location, module: moduleName, isLocal: syntax.isLocal)
      }
      let body = try withLabelScope { try resolveExpression(syntax.body) }
      try validateValueContexts(body)
      return OperatorDefinition(
        name: Operators.canonical(syntax.name), parameters: parameters, body: body,
        location: location, module: moduleName, isLocal: syntax.isLocal)
    }
  }

  private func validateValueContexts(_ expression: Expression) throws {
    if expression.operation == .operatorArgument {
      let name = String((expression.symbol?.name ?? "").split(separator: "!").first ?? "")
      let arity = expression.symbol?.arity ?? 0
      let message =
        name == "LAMBDA"
        ? "LAMBDA expression used where an expression is required."
        : "The operator \(name) requires \(arity) arguments."
      try emit(SemanticError(message: message, location: expression.location))
      return
    }
    if expression.operation == .apply, let definition = expression.symbol?.definition,
      definition.isRecursive, definition.body.operation == .name
    {
      return
    }
    let parameters = expression.operation == .apply
      ? (expression.symbol?.definition?.parameters ?? []) : []
    for (index, argument) in expression.arguments.enumerated() {
      if index < parameters.count && parameters[index].arity > 0 { continue }
      try validateValueContexts(argument)
    }
    for bound in expression.bounds {
      if let domain = bound.domain { try validateValueContexts(domain) }
    }
    if let other = expression.other { try validateValueContexts(other) }
    for update in expression.updates {
      for path in update.path { try validateValueContexts(path) }
      try validateValueContexts(update.value)
    }
  }

  private func uses(_ symbol: Symbol, in expression: Expression) -> Bool {
    if expression.symbol === symbol { return true }
    if let other = expression.other, uses(symbol, in: other) { return true }
    return expression.arguments.contains { uses(symbol, in: $0) }
      || expression.bounds.contains { $0.domain.map { uses(symbol, in: $0) } ?? false }
      || expression.updates.contains { update in
        uses(symbol, in: update.value) || update.path.contains { uses(symbol, in: $0) }
      }
      || expression.definedSymbols.contains {
        $0.definition.map { uses(symbol, in: $0.body) } ?? false
      }
      || expression.substitutions.contains { uses(symbol, in: $0.expression) }
  }

  private func instantiate(
    _ syntax: InstanceSyntax, prefix: String, parameters: [Symbol], isLocal: Bool,
    location: Location, resolveSubstitutions: Bool = true
  ) throws -> [Symbol] {
    let name = syntax.module.name
    let inScope = scope.findModule(name)
    let module =
      try inScope
      ?? loader.load(name, at: syntax.module.location, importedIn: moduleName)
    if inScope == nil { dependencies[module.name] = module }
    for (nestedName, nested) in module.nestedModules
    where module.ownNestedModules.contains(nestedName) && !module.usedNestedModules.contains(nestedName) {
      if let existing = try? loader.load(
        nestedName, at: nested.location ?? .unknown, importedIn: moduleName), existing !== nested
      {
        try emit(
          SemanticError(
            message:
              "Multiply-defined module '\(nestedName)': this definition or declaration conflicts \nwith the one at \(existing.location ?? .unknown).",
            location: nested.location ?? .unknown))
      }
    }
    let declarations = module.constants + module.variables
    var given: [String: Expression] = [:]
    for substitution in syntax.substitutions {
      let target = substitution.name
      guard let declared = declarations.first(where: { $0.name == target.name }) else {
        try emit(
          SemanticError(
            message:
              "Identifier '\(target.name)' is not a legal target of a substitution. \nA legal target must be a declared CONSTANT or VARIABLE in the module being instantiated. \n(Also, check for warnings about multiple declarations of this same identifier.)",
            location: target.location))
        continue
      }
      if resolveSubstitutions
        && (declared.arity == 0
          || substitution.expression.operation == .operatorArgument
          || substitution.expression.operation == .lambda
          || (substitution.expression.operation == .name
            && substitution.expression.parts.allSatisfy { $0.arguments.isEmpty }))
      {
        try resolve(substitution.expression, isOperator: declared.arity > 0)
      }
      if given[target.name] != nil {
        throw SemanticError(
          message: "Multiple substitutions for symbol '\(target.name)' in substitution.",
          location: substitution.expression.location)
      }
      try validateSubstitution(
        substitution.expression, target: declared, location: substitution.expression.location)
      given[target.name] = substitution.expression
    }
    var substitutions: [(symbol: Symbol, expression: Expression)] = []
    for symbol in declarations {
      if let expression = given[symbol.name] {
        substitutions.append((symbol, asArgument(expression, for: symbol)))
      } else if let own = scope.find(symbol.name) {
        guard own !== symbol else { continue }
        if symbol.arity == 0 {
          guard own.arity == 0 else {
            throw SemanticError(
              message:
                "Wrong number of arguments (0) given to operator '\(own.name)', \nwhich requires \(own.arity) arguments.",
              location: location)
          }
          let expression = Expression(.apply, at: syntax.location)
          expression.symbol = own
          substitutions.append((symbol, expression))
        } else {
          guard own.arity == symbol.arity,
            own.kind != .constant, own.kind != .variable
          else {
            throw SemanticError(
              message:
                "An operator must be substituted for symbol '\(symbol.name)', and it must have arity \(symbol.arity).",
              location: location)
          }
          let expression = Expression(.operatorArgument, at: syntax.location)
          expression.symbol = own
          substitutions.append((symbol, expression))
        }
      } else {
        try emit(
          SemanticError(
            message: "Substitution missing for symbol \(symbol.name) declared at \(symbol.location) \nand instantiated in module \(moduleName).",
            location: syntax.location))
      }
    }
    instances.append((module, substitutions, syntax.location))
    return module.definitions.compactMap { symbol in
      guard let definition = symbol.definition, !definition.isLocal else { return nil }
      if prefix.isEmpty, substitutions.isEmpty, !isLocal { return symbol }
      let body: Expression
      if substitutions.isEmpty {
        body = definition.body
      } else {
        body = Expression(.substitution, [definition.body], at: location)
        body.substitutions = substitutions
      }
      let created = OperatorDefinition(
        name: prefix + definition.name, parameters: parameters + definition.parameters, body: body,
        location: location, module: definition.module, isLocal: isLocal)
      created.isRecursive = definition.isRecursive
      created.isInstance = definition.isInstance
      if let builtin = definition.builtin {
        let count = parameters.count
        created.builtin = { try builtin(BuiltinArguments(Array($0.dropFirst(count)))) }
      }
      let result = Symbol(
        created.name, .definition, arity: created.parameters.count, at: location)
      result.definition = created
      result.instanceSource = symbol
      if parameters.isEmpty { result.replacement = symbol.replacement }
      return result
    }
  }

  private func declareBounds(_ bounds: [Bound], arity: Int = 0) throws {
    for bound in bounds {
      bound.symbols = try bound.names.map {
        let symbol = Symbol($0.name, .parameter, arity: arity, at: $0.location)
        try declare(symbol)
        return symbol
      }
    }
  }

  private func resolveExpression(_ syntax: SyntaxExpression) throws -> Expression {
    let expression = buildSyntaxExpression(syntax, moduleName)
    try resolve(expression)
    return expression
  }

  private func resolve(_ expression: Expression, isOperator: Bool = false) throws {
    if expression.operation == .record || expression.operation == .setOfRecords {
      var seen: Set<String> = []
      for (index, field) in expression.fields.enumerated() {
        if !seen.insert(field).inserted {
          let location: Location
          if index < expression.fieldLocations.count {
            location = expression.fieldLocations[index]
          } else {
            location = expression.location
          }
          try emit(
            SemanticError(message: "Non-unique fields in constructor.", location: location))
          return
        }
      }
    }
    if expression.operation != .name, expression.operation != .and,
      expression.operation != .or, !expression.text.isEmpty,
      let operation = Operation.builtins[expression.text], operation == expression.operation,
      let info = Operators.table[expression.text]
    {
      let expected = info.fixity == .infix ? 2 : 1
      if expression.arguments.count != expected {
        let location = expression.argumentLocation ?? expression.location
        try emit(
          SemanticError(
            message: "The operator \(expression.text) requires \(expected) arguments.",
            location: location))
        return
      }
    }
    switch expression.operation {
    case .name:
      try resolveName(expression, isOperator: isOperator)
      return
    case .numeral:
      do {
        expression.value = try parseNumeral(expression)
      } catch let error as SemanticError {
        try emit(error)
      }
      return
    case .decimal:
      throw ConfigError(Code.cantHandleRealNumbers, expression.text)
    case .string:
      expression.value = .string(expression.text)
      return
    case .at:
      guard hasExceptBase else {
        try emit(
          SemanticError(
            message: "@ used where its meaning is not defined.", location: expression.location))
        return
      }
      return
    case .label:
      expression.labelParameterSymbols = labelParameters(expression).map { name in
        guard let symbol = scope.find(name.0), symbol.kind == .parameter else { return nil }
        return symbol
      }.compactMap { $0 }
      try checkLabel(expression)
      let previousParams = labelFormalParams
      let previousLabels = seenLabels
      labelFormalParams = []
      seenLabels = []
      defer {
        labelFormalParams = previousParams
        seenLabels = previousLabels
      }
      try attempt { try resolve(expression.arguments[0]) }
      return
    case .lambda: return try resolveLambda(expression)
    case .letIn:
      scopeLevel += 1
      defer { scopeLevel -= 1 }
      try withScope {
        for unit in expression.units {
          try attempt {
            switch unit {
            case .recursive(let declarations):
              let symbols = try declareRecursive(declarations)
              recursiveSymbols += symbols
              expression.definedSymbols += symbols
            case .definition(let definition): expression.definedSymbols += try define(definition)
            default: break
            }
          }
        }
        try attempt { try resolve(expression.arguments[0]) }
      }
      return
    case .except: return try resolveExcept(expression)
    case .functionApply:
      for argument in expression.arguments { try resolve(argument) }
      if let function = expression.arguments.first, let symbol = function.symbol,
        let definition = symbol.definition, definition.isFunctionDefinition
      {
        let expected = definition.body.bounds.reduce(0) {
          $0 + $1.symbols.count
        }
        let supplied: Int
        if expression.arguments.count > 1 {
          let argument = expression.arguments[1]
          supplied = argument.operation == .tuple ? argument.arguments.count : 1
        } else {
          supplied = 0
        }
        if expected != supplied {
          throw SemanticError(
            message:
              "Function '\(symbol.name)' is defined with \(expected) parameters, but is applied to \(supplied) arguments.",
            location: expression.location)
        }
      }
      return
    default: break
    }
    if expression.bounds.isEmpty {
      for argument in expression.arguments { try attempt { try resolve(argument) } }
    } else {
      for bound in expression.bounds {
        if let domain = bound.domain { try attempt { try resolve(domain) } }
      }
      try withScope {
        try declareBounds(expression.bounds)
        let names = expression.bounds.flatMap { $0.names.map(\.name) }
        let previous = labelFormalParams
        labelFormalParams = previous + names
        defer { labelFormalParams = previous }
        for argument in expression.arguments { try attempt { try resolve(argument) } }
      }
    }
    if let other = expression.other { try attempt { try resolve(other) } }
  }

  private func parseNumeral(_ expression: Expression) throws -> Value {
    let text = expression.text.lowercased()
    let number: Int32?
    if text.hasPrefix("\\b") {
      number = Int32(text.dropFirst(2), radix: 2)
    } else if text.hasPrefix("\\o") {
      number = Int32(text.dropFirst(2), radix: 8)
    } else if text.hasPrefix("\\h") {
      number = Int32(text.dropFirst(2), radix: 16)
    } else {
      number = Int32(text)
    }
    guard let number else {
      throw ConfigError(Code.integerTooBig, expression.text)
    }
    return .integer(number)
  }

  private func resolveLambda(_ expression: Expression) throws {
    try withScope {
      try declareBounds(expression.bounds)
      let names = expression.bounds.flatMap { $0.names.map(\.name) }
      let previous = labelFormalParams
      labelFormalParams = previous + names
      defer { labelFormalParams = previous }
      try attempt { try resolve(expression.arguments[0]) }
    }
    let body = expression.arguments[0]
    let symbol = Symbol(
      "LAMBDA", .definition, arity: expression.bounds[0].symbols.count, at: expression.location)
    symbol.definition = OperatorDefinition(
      name: "LAMBDA", parameters: expression.bounds[0].symbols, body: body,
      location: expression.location, module: moduleName, isLocal: false)
    expression.operation = .operatorArgument
    expression.symbol = symbol
    expression.bounds = []
  }

  private func resolveExcept(_ expression: Expression) throws {
    try attempt { try resolve(expression.arguments[0]) }
    let hadBase = hasExceptBase
    defer { hasExceptBase = hadBase }
    for update in expression.updates {
      hasExceptBase = hadBase
      for key in update.path {
        try attempt { try resolve(key) }
      }
      hasExceptBase = true
      let previousInExcept = isInExcept
      isInExcept = true
      defer { isInExcept = previousInExcept }
      try attempt { try resolve(update.value) }
    }
  }

  private func validateSubstitution(
    _ expression: Expression, target: Symbol, location: Location
  ) throws {
    if target.arity == 0 {
      if expression.operation == .operatorArgument {
        let name = expression.symbol?.name ?? ""
        if name == "LAMBDA" {
          throw SemanticError(
            message: "LAMBDA expression used where an expression is required.",
            location: expression.location)
        }
        let arity = expression.symbol?.arity ?? 0
        if arity > 0 {
          throw SemanticError(
            message: "The operator \(name) requires \(arity) arguments.",
            location: expression.location)
        }
      }
      return
    }
    let arity = expression.operation == .operatorArgument ? (expression.symbol?.arity ?? 0) : 0
    if arity != target.arity {
      let isLambda = expression.symbol?.name == "LAMBDA"
      if !isLambda {
        let message =
          expression.operation == .operatorArgument
          ? "Expected arity \(target.arity) but found operator of arity \(arity)."
          : "Arity \(target.arity) operator (not an expression) is expected \nto substitute for CONSTANT '\(target.name)'."
        try emit(SemanticError(message: message, location: expression.location))
      }
      try emit(
        SemanticError(
          message:
            "An operator must be substituted for symbol '\(target.name)', and it must have arity \(target.arity).",
          location:
            isLambda
            ? expression.location
            : Location(
              module: "--TLA+ BUILTINS--", beginLine: 0, beginColumn: 0, endLine: 0,
              endColumn: 0)))
    }
  }

  private func asArgument(_ expression: Expression, for parameter: Symbol) -> Expression {
    guard parameter.arity > 0, expression.operation == .apply, expression.arguments.isEmpty else {
      return expression
    }
    expression.operation = .operatorArgument
    return expression
  }

  private static func builtinArity(_ name: String) -> Int? {
    guard name == "\\times" || Operation.builtins[name] != nil,
      let info = Operators.table[name]
    else { return nil }
    return info.fixity == .infix ? 2 : 1
  }

  private func resolveName(_ expression: Expression, isOperator: Bool = false) throws {
    let name = expression.parts.map(\.name).joined(separator: "!")
    let canonicalName = Operators.canonical(name)
    let arguments = expression.parts.flatMap(\.arguments)
    if scope.find(name) == nil, expression.parts.count > 1 {
      try resolveSelectedName(expression, isOperator: isOperator)
      return
    }
    if arguments.isEmpty, let value = Self.constants[name] {
      expression.value = value
      return
    }
    if Self.constants[name] != nil {
      let location =
        expression.parts.last(where: { !$0.arguments.isEmpty })?.argumentLocation
        ?? expression.location
      try emit(
        SemanticError(
          message: "The operator \(name) requires 0 arguments.", location: location))
      return
    }
    if !arguments.isEmpty, Operation.builtins[name] != nil,
      Operators.table[name] != nil
    {
      let info = Operators.table[name]!
      let arity = info.fixity == .infix ? 2 : 1
      if arguments.count != arity {
        let location =
          expression.argumentLocation
          ?? expression.parts.last(where: { !$0.arguments.isEmpty })?.argumentLocation
          ?? expression.location
        try emit(
          SemanticError(
            message: "The operator \(name) requires \(arity) arguments.",
            location: location))
        return
      }
    }
    guard let symbol = scope.find(name) else {
      if let selected = try selectSubexpression(expression) {
        return try adopt(selected, into: expression)
      }
      if let arity = Self.builtinArity(canonicalName), arguments.isEmpty, !isOperator {
        let location = expression.parts.first?.location ?? expression.location
        try emit(
          SemanticError(
            message: "The operator \(canonicalName) requires \(arity) arguments.",
            location: location))
        return
      }
      if let operation = Operation.builtins[name], arguments.isEmpty {
        return try resolveBuiltinArgument(expression, name, operation)
      }
      if Operators.table[name]?.fixity == .prefix {
        let location = expression.location
        try emit(
          SemanticError(
            message: "Could not find declaration or definition of symbol '\(canonicalName)'.",
            location: Location(
              module: location.module, beginLine: location.beginLine,
              beginColumn: location.beginColumn, endLine: location.beginLine,
              endColumn: location.beginColumn)))
        try emit(
          SemanticError(
            message: "Couldn't resolve prefix operator symbol `\(canonicalName)'.",
            location: location))
        return
      }
      if Operators.table[name]?.fixity == .infix, !arguments.isEmpty,
        expression.argumentLocation == nil,
        expression.parts.first?.argumentLocation == nil
      {
        let operatorLocation = expression.parts.first?.location ?? expression.location
        try emit(
          SemanticError(
            message:
              "Could not find declaration or definition of symbol '\(canonicalName)'.",
            location: operatorLocation))
        try emit(
          SemanticError(
            message: "Couldn't resolve infix operator symbol `\(canonicalName)'.",
            location: expression.location))
        return
      }
      let unknownLocation =
        expression.parts.count == 1 && !(expression.parts.first?.arguments.isEmpty ?? true)
        ? (expression.parts.first?.location ?? expression.location)
        : expression.location
      try emit(
        SemanticError(
          message: "Unknown operator: `\(canonicalName)'.", location: unknownLocation))
      return
    }
    let argumentParameters = symbol.definition?.parameters ?? []
    for (index, argument) in arguments.enumerated() {
      try attempt {
        try resolve(
          argument,
          isOperator: index < argumentParameters.count && argumentParameters[index].arity > 0)
      }
    }
    expression.operation = .apply
    expression.symbol = symbol
    guard symbol.arity == arguments.count else {
      if arguments.isEmpty {
        expression.operation = .operatorArgument
        return
      }
      let location =
        expression.parts.last(where: { !$0.arguments.isEmpty })?.argumentLocation
        ?? expression.argumentLocation
        ?? expression.location
      let operatorName = expression.parts.first?.name ?? name
      try emit(
        SemanticError(
          message: "The operator \(operatorName) requires \(symbol.arity) arguments.",
          location: location))
      return
    }
    if symbol.definition?.isInstance == true {
      let nameLocation = expression.parts.last?.location ?? expression.location
      try emit(
        SemanticError(
          message: "Operator name \(name) is incomplete.", location: nameLocation))
      expression.arguments = arguments
      return
    }
    let parameters = symbol.definition?.parameters ?? []
    var resolvedArguments: [Expression] = []
    for (index, argument) in arguments.enumerated() {
      guard index < parameters.count else {
        resolvedArguments.append(argument)
        continue
      }
      let parameter = parameters[index]
      let converted = asArgument(argument, for: parameter)
      if parameter.arity > 0 {
        let operatorLocation = expression.parts.first?.location ?? expression.location
        let actualArity = converted.operation == .operatorArgument
          ? (converted.symbol?.arity ?? 0) : 0
        let isLambda = converted.operation == .operatorArgument && converted.symbol?.name == "LAMBDA"
        let hasHigherOrder = converted.symbol?.definition?.parameters.contains {
          $0.arity > 0
        } ?? false
        let isMatching = converted.operation == .operatorArgument
          && actualArity == parameter.arity
        if !isMatching {
          let isIncompleteInstance = argument.symbol?.definition?.isInstance == true
          let isUnknownName = argument.symbol == nil
            && argument.operation != .numeral && argument.operation != .decimal
            && argument.operation != .string && argument.operation != .tuple
            && argument.operation != .setEnumeration && argument.operation != .record
          if !isIncompleteInstance && !isUnknownName {
            if converted.symbol?.definition?.isSelection == true {
              try emit(
                SemanticError(
                  message:
                    "Expected arity \(parameter.arity) but found operator of arity \(actualArity).",
                  location: argument.location))
            } else if converted.operation != .operatorArgument {
              if argument.operation == .apply, argument.symbol != nil {
                try emit(
                  SemanticError(
                    message:
                      "Expected arity \(parameter.arity) but found operator of arity 0.",
                    location: argument.location))
              } else {
                try emit(
                  SemanticError(
                    message:
                      "An expression appears as argument number \(index + 1) (counting from 1) to operator '\(symbol.name)', in a position an operator is required.",
                    location: argument.location))
              }
            } else if isLambda {
            try emit(
              SemanticError(
                message:
                  "Lambda expression with arity \(actualArity) used as argument \(index + 1) of operator `\(symbol.name)', \nbut an operator of arity \(parameter.arity) is required.",
                location: operatorLocation))
          } else if converted.symbol?.kind == .definition,
            Operators.table[converted.symbol?.name ?? ""] != nil
          {
            let argumentName = converted.symbol?.name ?? ""
            let definitionLocation = symbol.definition?.location.description ?? ""
            try emit(
              SemanticError(
                message:
                  "Operator with incorrect arity passed as argument. \nOperator '\(argumentName)' of arity \(actualArity) is argument number \(index + 1) (counting from 1) to operator `\(definitionLocation)', \nbut an operator of arity \(parameter.arity) was expected.",
                location: operatorLocation))
          } else {
            try emit(
              SemanticError(
                message:
                  "Expected arity \(parameter.arity) but found operator of arity \(actualArity).",
                location: argument.location))
            }
          }
          try emit(
            SemanticError(
              message:
                "Argument number \(index + 1) to operator '\(symbol.name)' \nshould be a \(parameter.arity)-parameter operator.",
              location: expression.location))
        } else if hasHigherOrder {
          try emit(
            SemanticError(
              message:
                "Argument number \(index + 1) to operator '\(symbol.name)' \nshould be a \(parameter.arity)-parameter operator.",
              location: expression.location))
        }
      }
      resolvedArguments.append(converted)
    }
    expression.arguments = resolvedArguments
  }


  private func resolveSelectedName(_ expression: Expression, isOperator: Bool) throws {
    let parts = expression.parts
    let head = parts[0]
    if isOperator {
      for (offset, selector) in parts.dropFirst().enumerated() {
        let hasArguments = !selector.arguments.isEmpty
        if hasArguments {
          let name = selector.name == "()" ? "!(...)" : selector.name
          var location = selector.location
          let index = offset + 1
          if selector.name == "()" {
            if index == parts.count - 1 {
              location = Location(
                module: location.module, beginLine: location.beginLine,
                beginColumn: location.beginColumn, endLine: expression.location.endLine,
                endColumn: expression.location.endColumn)
            } else {
              let next = parts[index + 1].location
              let endColumn = max(location.beginColumn, next.beginColumn - 2)
              location = Location(
                module: location.module, beginLine: next.beginLine, beginColumn: location.beginColumn,
                endLine: next.beginLine, endColumn: endColumn)
            }
          }
          try emit(
            SemanticError(
              message: "Selector `\(name)' should not have argument(s).",
              location: location))
          return
        }
      }
    }
    let canonicalHead = Operators.canonical(head.name)
    let isBuiltinHead =
      Self.constants[canonicalHead] != nil || Operation.builtins[canonicalHead] != nil
      || canonicalHead == "\\times"
    if let symbol = scope.find(head.name), symbol.kind != .definition {
      try emit(
        SemanticError(
          message: "Cannot take subexpression of `\(head.name)'.", location: head.location))
      return
    }
    if isBuiltinHead {
      try emit(
        SemanticError(
          message: "Cannot take subexpression of `\(canonicalHead)'.", location: head.location))
      return
    }
    let run = Subexpressions.SelectionRun(
      reference: expression,
      isOperator: isOperator,
      lookup: { [scope] name in
        guard let symbol = scope.find(name), symbol.definition != nil,
          symbol.kind == .definition
        else { return nil }
        return symbol
      },
      resolveArgument: { [self] argument, isOperatorArgument in
        try self.resolve(argument, isOperator: isOperatorArgument)
      },
      emit: { [self] message, location in
        try self.emit(SemanticError(message: message, location: location))
      },
      moduleName: moduleName)
    switch try run.run() {
    case .selected(let selected):
      try adopt(selected, into: expression)
    case .failed:
      break
    }
  }

  private func selectSubexpression(_ expression: Expression) throws -> Expression? {
    let parts = expression.parts
    guard parts.count > 1 else { return nil }
    var prefixCount = 0
    for count in stride(from: parts.count - 1, through: 1, by: -1) {
      let name = parts.prefix(count).map(\.name).joined(separator: "!")
      if let symbol = scope.find(name), symbol.definition?.isInstance != true {
        prefixCount = count
        break
      }
    }
    guard prefixCount > 0 else { return nil }
    let base = Expression(.name, at: expression.location)
    base.parts = Array(parts.prefix(prefixCount))
    try resolveName(base)
    guard let symbol = base.symbol, let definition = symbol.definition,
      !definition.isRecursive
    else { return nil }
    var current = definition.body
    var substitutions: [(Symbol, Expression)] = []
    if current.operation == .substitution {
      substitutions.append(contentsOf: current.substitutions)
      current = current.arguments[0]
    }
    if !base.arguments.isEmpty, base.arguments.count == definition.parameters.count {
      substitutions =
        zip(definition.parameters, base.arguments).map { ($0, $1) } + substitutions
    }
    var selectors = Array(parts.dropFirst(prefixCount))
    while !selectors.isEmpty {
      let part = selectors.removeFirst()
      if let index = Subexpressions.isOperandName(part.name) {
        guard let selected = Subexpressions.plainOperand(of: current, index: index) else {
          return nil
        }
        current = selected
      } else if part.name == "<<" {
        guard let selected = Subexpressions.plainOperand(of: current, index: 1) else {
          return nil
        }
        current = selected
      } else if part.name == ">>" {
        let body = Subexpressions.unwrap(current).body
        guard let selected = Subexpressions.plainOperand(of: current, index: body.arguments.count)
        else { return nil }
        current = selected
      } else if part.name == ":" {
        current = Subexpressions.unwrap(current).body
      } else if let label = Subexpressions.findLabel(current, named: part.name) {
        current = label
      } else if let local = Subexpressions.findLetDefinition(current, named: part.name),
        let localDefinition = local.definition
      {
        current = localDefinition.body
        for argument in part.arguments { try resolve(argument) }
        if !part.arguments.isEmpty,
          part.arguments.count == localDefinition.parameters.count
        {
          substitutions =
            zip(localDefinition.parameters, part.arguments).map { ($0, $1) } + substitutions
        }
      } else {
        return nil
      }
    }
    let substitution = Expression(.substitution, [current], at: definition.location)
    substitution.substitutions = substitutions
    return Expression(.label, [substitution], at: definition.location)
  }

  private func adopt(_ source: Expression, into target: Expression) throws {
    target.isSelectedSubexpression = true
    target.operation = source.operation
    target.arguments = source.arguments
    target.symbol = source.symbol
    target.text = source.text
    target.parts = source.parts
    target.bounds = source.bounds
    target.fields = source.fields
    target.fieldLocations = source.fieldLocations
    target.fieldValues = source.fieldValues
    target.updates = source.updates
    target.caseLocations = source.caseLocations
    target.other = source.other
    target.units = source.units
    target.definedSymbols = source.definedSymbols
    target.substitutions = source.substitutions
    target.value = source.value
    target.level = source.level
  }

  /// Wraps a built-in operator passed by name, as in `Reduce(\cup, S)`, in a definition.
  private func resolveBuiltinArgument(
    _ expression: Expression, _ name: String, _ operation: Operation
  ) throws {
    let location = expression.location
    let count = Operators.table[name]?.fixity == .infix ? 2 : 1
    let parameters = (0..<count).map { Symbol("_\($0)", .parameter, at: location) }
    let uses = parameters.map { parameter -> Expression in
      let use = Expression(.apply, at: location)
      use.symbol = parameter
      return use
    }
    let body = Expression(operation, uses, at: location)
    let symbol = Symbol(name, .definition, arity: count, at: location)
    symbol.definition = OperatorDefinition(
      name: name, parameters: parameters, body: body, location: location, module: moduleName,
      isLocal: false)
    expression.operation = .operatorArgument
    expression.symbol = symbol
  }
}
