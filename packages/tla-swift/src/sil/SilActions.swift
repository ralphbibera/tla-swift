/// A call that can change the state.
struct SilAction {
  enum Argument {
    case sampled(String)
    case fixed(String)
  }
  /// Where the state is after the call.
  enum Change {
    case none
    case parameter(Int)
    case result
  }
  let function: SilFunction
  let arguments: [Argument]
  var change = Change.none
  /// The property of the state that holds the object whose method is called.
  var holder: String?
  /// Whether later calls can take what this one returns.
  var isPooled = true

  var parameters: [(index: Int, type: String)] {
    arguments.enumerated().compactMap { index, argument in
      if case .sampled(let type) = argument { return (index, type) }
      return nil
    }
  }

  func values(_ names: [String]) -> [String] {
    var rest = names[...]
    return arguments.map { argument in
      if case .fixed(let value) = argument { return value }
      return rest.removeFirst()
    }
  }

  /// The name in notes, such as `Shop.sell()`, or `Ledger.refund() on ledger`.
  var label: String {
    function.name.replacingOccurrences(of: ".__allocating_init(", with: ".init(")
      + (holder.map { " on \($0)" } ?? "")
  }
  var isReturningState: Bool {
    if case .result = change { return true }
    return false
  }
}

/// The ways besides its own mutating methods and inits in which code can change or make a state.
struct SilOtherPaths {
  var actions: [SilAction] = []
  var makers: [SilFunction] = []
  /// Functions that can't be called, with the reason.
  var leftOut: [(function: SilFunction, reason: String)] = []
  /// Other code that can change the state.
  var outside: [String] = []
  /// Deinits that change the state, which no check runs.
  var deinits: [SilFunction] = []
  /// Functions of the state that change nothing.
  var readers: [String] = []
}

func silParameters(_ function: SilFunction) -> [(type: String, isInout: Bool)] {
  SilTranslator.parameterTypes(function.type).map(removeAttributes)
}

/// A static function takes its type last, which has no value.
func isSilMetatype(_ type: String) -> Bool { type.hasSuffix(".Type") }

private func mentions(_ type: String, _ name: String) -> Bool {
  type.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".") })
    .contains(Substring(name))
}

/// An init that only sets up an object that its caller already made is not a call of its own.
private func isInit(_ function: SilFunction, of type: String, in module: SilModule) -> Bool {
  if function.name.hasPrefix(type + ".__allocating_init") { return true }
  guard let made = initializedType(function.name) else { return false }
  return made == type || module.nominals[made]?.kind == .object
}

/// Swift marks each access that writes to a property of an object.
func writesObjects(_ function: SilFunction, in module: SilModule) -> Bool {
  findReachable([function.symbol], in: module).contains { reached in
    reached.lines.contains {
      $0.contains("begin_access [modify]") || $0.contains("UnsafeMutablePointer")
    }
  }
}

/// Whether code outside can change what later calls see by calling a function.
private func acts(_ function: SilFunction, in module: SilModule) -> Bool {
  writesObjects(function, in: module) || module.canOverlap(function)
}

/// Getters that code outside can read a state from.
private func stateGetters(_ module: SilModule, _ stateName: String) -> [SilFunction] {
  module.order.compactMap { module.functions[$0] }.filter { function in
    !function.isPrivate && !function.isForeign && !function.isLibrary
      && function.name.hasSuffix(".getter") && !function.name.contains(".$")
      && (function.name.hasPrefix("static ") || function.name.hasPrefix(stateName + "."))
  }
}

func findOtherPaths(
  _ own: [SilFunction], in module: SilModule, stateType: String, stateName: String,
  excluding known: Set<String>, isPublicOnly: Bool
) -> SilOtherPaths {
  var paths = SilOtherPaths()
  let isObject = module.nominals[stateType]?.kind == .object
  let holdsObjects = isObject || module.nominals.canHoldObjects(stateType)
  func isOffered(_ function: SilFunction) -> Bool {
    let name =
      function.name.hasPrefix("static ") ? String(function.name.dropFirst(7)) : function.name
    return !isPublicOnly || module.publicNames.contains(silWithoutArguments(name))
  }
  typealias Parameters = [(type: String, isInout: Bool)]
  func arguments(_ types: Parameters, stateAt place: Int) -> [SilAction.Argument] {
    types.enumerated().map { index, parameter in
      if index == place { return .fixed("state") }
      return isSilMetatype(parameter.type) ? .fixed("0") : .sampled(parameter.type)
    }
  }
  for function in own + stateGetters(module, stateName)
  where !known.contains(function.symbol) && isOffered(function)
    && !isInit(function, of: stateName, in: module)
  {
    let types = silParameters(function)
    let result = returnedType(function)
    let places = types.indices.filter { types[$0].type == stateType }
    let isChanging = places.contains { types[$0].isInout }
    let isReturning = result == stateType || result == "Optional<\(stateType)>"
    if isGeneric(function) {
      let isOnState = types.last.map { $0.isInout && $0.type == "Self" } == true
      let owner = function.name.prefix { $0 != "." }
      if isOnState, module.dispatch.conformances[stateName]?.contains(String(owner)) == true {
        if let reason = module.genericRefusal(function) { paths.leftOut.append((function, reason)) }
      } else if function.name.hasPrefix(stateName + "."), types.last?.isInout == true {
        // The caller already named its own mutating methods.
        continue
      } else if types.contains(where: { $0.isInout && mentions($0.type, stateName) })
        || mentions(result, stateName)
      {
        if let reason = module.genericRefusal(function) { paths.leftOut.append((function, reason)) }
      }
      continue
    }
    for place in places where types[place].isInout {
      paths.actions.append(
        SilAction(
          function: function, arguments: arguments(types, stateAt: place),
          change: .parameter(place)))
    }
    if isReturning, places.isEmpty {
      paths.makers.append(function)
    } else if isReturning {
      for place in places {
        paths.actions.append(
          SilAction(
            function: function, arguments: arguments(types, stateAt: place), change: .result))
      }
    } else if !isChanging, holdsObjects, acts(function, in: module) {
      for place in places {
        paths.actions.append(
          SilAction(function: function, arguments: arguments(types, stateAt: place)))
      }
    }
    let isAction = isChanging || isReturning || acts(function, in: module)
    if !isAction, !places.isEmpty, !function.name.hasSuffix(".getter") {
      paths.readers.append(function.name)
    }
    if !isReturning, mentions(result, stateName) {
      paths.leftOut.append((function, "returns a type that holds the state: \(result)"))
    }
    if let inside = types.first(where: {
      ($0.isInout || isObject) && $0.type != stateType && !isSilMetatype($0.type)
        && mentions($0.type, stateName)
    }) {
      paths.leftOut.append((function, "takes a type that holds the state: \(inside.type)"))
    }
  }
  addHeldObjects(
    to: &paths, own, in: module, stateType: stateType, isObject: isObject, isOffered: isOffered)
  return paths
}

/// Functions besides its inits that make a value of a type.
func findMakers(_ own: [SilFunction], of type: String, in module: SilModule) -> [String] {
  let name = String(type.prefix { $0 != "<" })
  return (own + stateGetters(module, name)).filter { function in
    [type, "Optional<\(type)>"].contains(returnedType(function))
      && initializedType(function.name) != name
  }.map(\.name)
}

/// Code outside can call the methods of an object that a property of the state gives it.
private func addHeldObjects(
  to paths: inout SilOtherPaths, _ own: [SilFunction], in module: SilModule, stateType: String,
  isObject: Bool, isOffered: (SilFunction) -> Bool
) {
  let functions = module.order.compactMap { module.functions[$0] }
  let readable = Set(
    functions.filter { !$0.isPrivate && $0.name.hasSuffix(".getter") && isOffered($0) }.map(\.name))
  var seen: Set<String> = [stateType]
  var pending = [(type: stateType, path: "", value: isObject ? "H[state]" : "state")]
  while !pending.isEmpty {
    let holder = pending.removeFirst()
    for field in module.nominals[holder.type]?.fields ?? []
    where readable.contains("\(holder.type).\(field.name).getter") {
      let path = holder.path + field.name
      guard let held = module.nominals[field.type], held.kind == .object, !held.isForeign else {
        if let inside = findObject(in: field.type, module.nominals) {
          paths.outside.append("code outside that calls a method of the \(inside) in \(path)")
        }
        continue
      }
      let value = "\(holder.value).\(field.name)"
      for function in own where function.name.hasPrefix(field.type + ".") && isOffered(function) {
        let types = silParameters(function)
        guard let last = types.last, last.type == field.type,
          !isInit(function, of: field.type, in: module), acts(function, in: module)
        else { continue }
        paths.actions.append(
          SilAction(
            function: function,
            arguments: types.dropLast().map { .sampled($0.type) } + [.fixed(value)], holder: path))
      }
      let settable = functions.filter {
        !$0.isPrivate && $0.name.hasPrefix(field.type + ".") && $0.name.hasSuffix(".setter")
      }.map { $0.name.dropFirst(field.type.count + 1).dropLast(7) }
        .filter { !held.protectedFields.contains(String($0)) }
      if !settable.isEmpty {
        let names = settable.map { "\(path).\($0)" }.joined(separator: ", ")
        paths.outside.append("code outside that sets \(names) directly")
      }
      if seen.insert(field.type).inserted {
        pending.append((field.type, path + ".", "H[\(value)]"))
      }
    }
  }
}

/// A class of the program whose objects a value of the type can hold.
func findObject(
  in type: String, _ nominals: SilNominals, within: Set<String> = []
) -> String? {
  let words = type.split(whereSeparator: {
    !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".")
  }).map(String.init)
  for word in words where !within.contains(word) {
    guard let nominal = nominals[word], !nominal.isForeign else { continue }
    if nominal.kind == .object { return word }
    for part in nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload) {
      if let found = findObject(in: part, nominals, within: within.union([word])) { return found }
    }
  }
  return nil
}

/// Names of code that another function in the list of writers stands for: what sets a property runs
/// its observers, and `__allocating_init` runs `init`.
private func isInnerCode(_ function: SilFunction, in module: SilModule) -> Bool {
  let name = function.name
  if isSilCopy(function.symbol) || function.isForeign { return true }
  if function.isPrivate, !isClosure(function), !name.hasSuffix(".deinit") { return true }
  if [
    "protocol witness ", "key path ", "@objc ", "one-time ", "initial ", "default argument ",
    "variable initialization expression ", "globalinit", "property wrapper backing initializer ",
  ].contains(where: name.hasPrefix) {
    return true
  }
  if [".didset", ".willset", "deallocating_deinit"].contains(where: name.hasSuffix) { return true }
  if name.hasSuffix(".modify") || name.hasSuffix(".read") {
    let property = name[..<(name.lastIndex(of: ".") ?? name.startIndex)]
    return module.functions.values.contains { $0.name == property + ".setter" }
  }
  return !name.contains(".__allocating_init")
    && initializedType(name).flatMap { module.nominals[$0] }?.kind == .object
}

private func isClosure(_ function: SilFunction) -> Bool {
  function.name.hasPrefix("closure #") || function.name.hasPrefix("implicit closure #")
}

/// Whether code outside can get a closure of the program and run it.
private func givesClosures(_ module: SilModule) -> Bool {
  module.globals.contains { !$0.isPrivate && $0.type.contains(" -> ") }
    || module.functions.values.contains { function in
      !function.isPrivate && !function.isLibrary && !function.isForeign
        && returnedType(function).contains(" -> ")
    }
}

private let closureReason = "is a closure that code outside can run"

/// Every class of the program whose objects values of the types can hold.
private func heldClasses(_ types: [String], _ nominals: SilNominals) -> [SilNominal] {
  var seen: Set<String> = []
  var found: [SilNominal] = []
  var pending = types
  while let type = pending.popLast() {
    for word in type.split(whereSeparator: {
      !($0.isLetter || $0.isNumber || $0 == "_" || $0 == ".")
    }) where seen.insert(String(word)).inserted {
      guard let nominal = nominals[String(word)], !nominal.isForeign else { continue }
      if nominal.kind == .object { found.append(nominal) }
      pending += nominal.fields.map(\.type) + nominal.cases.compactMap(\.payload)
    }
  }
  return found
}

/// Whatever else can change the global variables or the objects in them.
func findGlobalWriters(
  in module: SilModule, called: [SilFunction], excluding known: Set<String>,
  readable: SilReadableObjects, isOffered: (SilFunction) -> Bool
) -> SilOtherPaths {
  var paths = SilOtherPaths()
  let coverage = SilProofCoverage(module)
  // The compiler and the library have variables of their own, such as the empty array.
  let globals = module.globals.filter {
    !$0.type.hasPrefix("Builtin.") && $0.symbol.hasPrefix("@$s") && !$0.name.hasPrefix("outlined ")
  }
  let symbols = Set(globals.filter { !$0.isConstant }.map(\.symbol))
  let held = heldClasses(globals.map(\.type), module.nominals)
  let reached = Set(findReachable(called.map(\.symbol), in: module).map(\.symbol))
  let writers = Set(
    coverage.functionsToCall { coverage.writesGlobal(symbols, $0) }.map(\.symbol))
  let hasClosures = givesClosures(module)
  var settable: [String] = []
  let functions = coverage.functionsToCall { function in
    coverage.writesGlobal(symbols, function)
      || held.contains { nominal in
        !isInit(function, of: nominal.name, in: module)
          && coverage.writesType(nominal, except: [], function)
      }
  }
  let stored = Set(module.globals.map { $0.name + ".setter" })
  /// Setting a variable is not a call, unless the variable has an observer.
  func isPlainSetter(_ function: SilFunction) -> Bool {
    stored.contains(function.name)
      && !module.functions.values.contains { other in
        [".didset", ".willset"].contains { function.name.dropLast(7) + $0 == other.name }
      }
  }
  for function in functions
  where !known.contains(function.symbol) && !isInnerCode(function, in: module)
    && !module.protectedSetters.contains(function.name) && !isPlainSetter(function)
    && (isOffered(function) || isClosure(function) || function.name.hasSuffix(".deinit"))
  {
    if isClosure(function) {
      if hasClosures { paths.leftOut.append((function, closureReason)) }
      continue
    }
    if function.name.hasSuffix(".deinit") {
      if isWrittenDeinit(function) { paths.deinits.append(function) }
      continue
    }
    if isGeneric(function) {
      if let reason = module.genericRefusal(function) { paths.leftOut.append((function, reason)) }
      continue
    }
    let types = silParameters(function)
    let owner = types.last.flatMap { module.nominals[$0.type] }
    let isMethod = owner?.kind == .object && function.name.hasPrefix((owner?.name ?? "") + ".")
    let places = isMethod ? readable.places[types.last?.type ?? ""] ?? [] : []
    if function.name.hasSuffix(".setter"), let owner,
      let field = owner.fields.first(where: { "\(owner.name).\($0.name).setter" == function.name })
    {
      if owner.isActor { continue }
      if !writers.contains(function.symbol) {
        settable += places.map { "\($0.path).\(field.name)" }
        continue
      }
    }
    let isReached = reached.contains(function.symbol)
    if isMethod, places.isEmpty, isReached, !writers.contains(function.symbol) { continue }
    if isReached, module.canOverlap(function) {
      paths.outside.append(
        "code outside that calls \(function.name) itself, which is tried only as a part of other calls"
      )
      continue
    }
    let given = types.map { type, _ -> SilAction.Argument in
      isSilMetatype(type) ? .fixed("0") : .sampled(type)
    }
    // A method that changes only its object is called on the objects that code outside can read.
    let direct = places.compactMap { place in
      place.object.map { (object: $0, path: place.path) }
    }
    guard isMethod, direct.count == places.count, !places.isEmpty,
      !writers.contains(function.symbol) || owner?.isActor == true
    else {
      paths.actions.append(SilAction(function: function, arguments: given, isPooled: false))
      continue
    }
    for (object, path) in direct {
      paths.actions.append(
        SilAction(
          function: function, arguments: given.dropLast() + [.fixed(object)], holder: path,
          isPooled: false))
    }
  }
  if !settable.isEmpty {
    paths.outside.append("code outside that sets \(settable.joined(separator: ", ")) directly")
  }
  return paths
}

/// Functions that change or make a state in a way that `known` doesn't show.
func findHiddenWriters(
  of nominal: SilNominal, in module: SilModule, excluding known: Set<String>,
  isOffered: (SilFunction) -> Bool
) -> (leftOut: [(function: SilFunction, reason: String)], deinits: [SilFunction]) {
  let coverage = SilProofCoverage(module)
  let symbols = Set(module.globals.map(\.symbol).filter { $0.hasPrefix("@$s") })
  let hidden = module.functions.values.filter(\.isPrivate)
  /// The functions that code outside can run, and that write themselves or through `inner` code.
  func writers(through inner: [SilFunction]) -> [SilFunction] {
    coverage.functionsToCover(uncovered: Set(inner.map(\.name)), assuming: []) {
      coverage.writesType(nominal, except: [], $0)
    }
  }
  let found = writers(through: hidden)
  let closures =
    givesClosures(module)
    ? writers(through: hidden.filter { !isClosure($0) }).filter { isClosure($0) && !$0.isForeign }
    : []
  let deinits = coverage.functions.filter { function in
    function.name.hasSuffix(".deinit") && function.name != nominal.name + ".deinit"
      && isWrittenDeinit(function) && coverage.writesType(nominal, except: [], function)
  }
  let leftOut =
    found
    .compactMap { function -> (function: SilFunction, reason: String)? in
      guard !known.contains(function.symbol), !isClosure(function),
        !isInnerCode(function, in: module),
        !module.protectedSetters.contains(function.name)
      else { return nil }
      if nominal.isActor, function.name.hasPrefix(nominal.name + "."),
        function.name.hasSuffix(".setter")
      {
        return nil
      }
      guard !function.name.hasSuffix(".deinit"), isOffered(function),
        !isInit(function, of: nominal.name, in: module)
      else { return nil }
      let isShown =
        silParameters(function).contains { mentions($0.type, nominal.name) }
        || mentions(returnedType(function), nominal.name)
      guard
        isShown || coverage.writesGlobal(symbols, function) || writesObjects(function, in: module)
      else { return nil }
      return (function, "changes or makes a \(nominal.name) that the checker doesn't follow")
    }
  return (leftOut + closures.map { ($0, closureReason) }, deinits)
}

/// What a rule changes that is still there after it.
enum SilRuleWrite {
  case none
  /// The variable or property.
  case certain(String)
  /// The class of an object that can be one that the rule made for itself.
  case possible(String)
}

/// A rule may fill what it made itself, but only read what it was given.
func findWrite(of rule: SilFunction, in module: SilModule) -> SilRuleWrite {
  let coverage = SilProofCoverage(module)
  var bodies = coverage.reached(from: rule)
  // An object that the rule makes goes away with it, and then its deinit runs.
  var made: Set<String> = []
  while let type = bodies.flatMap(\.blocks).flatMap(\.instructions).lazy
    .filter({ $0.name == "alloc_ref" })
    .compactMap({ $0.text.split(separator: "$").last.map(String.init) })
    .first(where: { !made.contains($0) })
  {
    made.insert(type)
    for ending in coverage.functions where ending.name == type + ".deinit" {
      bodies += coverage.reached(from: ending)
    }
  }
  let used = Set(
    bodies.flatMap(\.blocks).flatMap(\.instructions).filter { $0.name == "global_addr" }
      .map { String($0.text.prefix { $0 != " " }) })
  let globals = module.globals.filter {
    used.contains($0.symbol) && $0.symbol.hasPrefix("@$s") && !$0.type.hasPrefix("Builtin.")
  }
  for global in globals where !global.isConstant {
    if bodies.contains(where: { coverage.writesGlobal([global.symbol], $0) }) {
      return .certain(global.name)
    }
  }
  let given = silParameters(rule)
  if let parameter = given.first(where: \.isInout) { return .certain("its \(parameter.type)") }
  let holdsObjects = (given.map(\.type) + globals.map(\.type)).contains {
    module.nominals.canHoldObjects($0)
  }
  var possible: String?
  for (type, nominal) in module.nominals.declared
  where nominal.kind == .object && !nominal.isForeign {
    for body in bodies
    where !isInit(body, of: type, in: module) && body.name != type + ".deinit" {
      guard let field = coverage.writtenField(of: nominal, body) else { continue }
      if !made.contains(type) { return .certain("\(type).\(field)") }
      if holdsObjects { possible = possible ?? type }
    }
  }
  return possible.map { .possible($0) } ?? .none
}

func requireReadOnly(_ rule: SilFunction, in module: SilModule) throws {
  if case .certain(let name) = findWrite(of: rule, in: module) {
    throw SilError(
      description: "a rule may only read the state, and \(rule.name) changes \(name)")
  }
}
