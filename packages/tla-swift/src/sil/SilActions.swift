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
  var label: String { function.name + (holder.map { " on \($0)" } ?? "") }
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
      && function.name.hasSuffix(".getter")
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

/// Methods of the objects in global variables that code outside can call but no called function does.
func findUncalledMethods(
  _ own: [SilFunction], called: [SilFunction], in module: SilModule
) -> [SilFunction] {
  let reached = Set(findReachable(called.map(\.symbol), in: module).map(\.symbol))
  let held = Set(module.globals.map(\.type).compactMap { findObject(in: $0, module.nominals) })
  return own.filter { function in
    guard !reached.contains(function.symbol), !function.name.hasPrefix("static "),
      let owner = held.first(where: { function.name.hasPrefix($0 + ".") })
    else { return false }
    return !isInit(function, of: owner, in: module) && acts(function, in: module)
  }
}
