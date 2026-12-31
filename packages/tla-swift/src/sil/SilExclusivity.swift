import Foundation

/// The compiler pass after which every access that a debug build checks is marked. Later passes drop
/// marks of code that they inline, and a release build doesn't check those.
let silAccessPass = "access-enforcement-selection"

/// Finds calls that Swift can stop because two accesses to one variable or property overlap (SE-0176).
/// It reads the program as it is after `silAccessPass`.
final class SilExclusivity {
  /// What Swift checks as one: a global variable, a stored property of a class for all of its
  /// objects, or a captured variable by the value that holds its box.
  private enum Storage: Hashable {
    case named(String)
    case box(Int)
  }

  private struct Access {
    let storage: Storage
    let isChanging: Bool
    /// Whether an accessor keeps the access while it lends the value.
    var isLoan = false
  }

  private struct Site {
    let open: [Access]
    let callees: [String]
    let closures: [String]
    /// Whether the call can run a closure that the function was given.
    let runsGivenClosure: Bool
    let name: String
  }

  private var early: SilModule
  private let final: SilModule
  private var definitions: [String: [Int: SilInstruction]] = [:]
  private var direct: [String: [Access]] = [:]
  private var reached: [String: Set<String>] = [:]
  private var sites: [String: [Site]] = [:]
  private var boxUses: [String: Bool?] = [:]
  private var conflicts: [String: String?] = [:]

  init(early: SilModule, final: SilModule) {
    self.early = early
    self.final = final
    self.early.collectClosures()
  }

  /// Why Swift can stop in a function, or in one that the compiler has put into it.
  func conflict(in symbol: String) -> String? {
    var seen: Set<String> = []
    var pending = [final.copies[symbol]?.base ?? symbol]
    while let next = pending.popLast() {
      guard seen.insert(next).inserted, let function = function(next) else { continue }
      if let reason = findConflict(next) { return reason }
      pending += references(function).filter { final.functions[$0] == nil }
    }
    return nil
  }

  private func function(_ symbol: String) -> SilFunction? {
    early.functions[symbol] ?? final.functions[symbol]
  }

  private func references(_ function: SilFunction) -> [String] {
    (early.functions[function.symbol] == nil ? final : early).references(function)
  }

  // MARK: One function

  private func definitions(_ function: SilFunction) -> [Int: SilInstruction] {
    if let known = definitions[function.symbol] { return known }
    var made: [Int: SilInstruction] = [:]
    for instruction in function.blocks.flatMap(\.instructions) {
      for id in instruction.results { made[id] = instruction }
    }
    definitions[function.symbol] = made
    return made
  }

  private static let passedOn: Set<String> = [
    "copy_value", "begin_borrow", "move_value", "mark_dependence", "mark_uninitialized",
    "convert_function", "convert_escape_to_noescape", "thin_to_thick_function",
  ]

  /// The value that this one is a copy of, or a view of.
  private func root(_ id: Int, _ made: [Int: SilInstruction]) -> Int {
    var id = id
    while let instruction = made[id], Self.passedOn.contains(instruction.name),
      let source = instruction.operands.first
    {
      id = source
    }
    return id
  }

  private func storage(_ address: Int, _ made: [Int: SilInstruction]) -> Storage? {
    guard let instruction = made[address], let source = instruction.operands.first else {
      return made[address]?.name == "global_addr"
        ? made[address].map { .named(String($0.text.prefix { $0 != " " })) } : nil
    }
    switch instruction.name {
    case "ref_element_addr":
      let path = instruction.text.components(separatedBy: "#").last ?? ""
      return .named("#" + path.prefix { $0.isLetter || $0.isNumber || "_.$".contains($0) })
    case "global_addr": return .named(String(instruction.text.prefix { $0 != " " }))
    case "project_box": return .box(root(source, made))
    case "begin_access": return storage(source, made)
    case "pointer_to_address":
      // The accessor of a global variable returns its address.
      guard let call = made[root(source, made)], call.name == "apply",
        let callee = call.operands.first.flatMap({ made[$0] }), callee.name == "function_ref",
        let accessor = function(symbol(of: callee)), accessor.isGlobalAccessor
      else { return nil }
      return accessor.blocks.flatMap(\.instructions).last { $0.name == "global_addr" }.map {
        .named(String($0.text.prefix { $0 != " " }))
      }
    default: return nil
    }
  }

  private func symbol(of reference: SilInstruction) -> String {
    String(reference.text.prefix { $0 != " " })
  }

  private func isChecked(_ instruction: SilInstruction) -> Bool {
    ["begin_access", "begin_unpaired_access"].contains(instruction.name)
      && instruction.text.contains("[dynamic]")
  }

  private func access(_ instruction: SilInstruction, _ made: [Int: SilInstruction]) -> Access? {
    instruction.operands.first.flatMap { storage($0, made) }.map {
      Access(storage: $0, isChanging: !instruction.text.hasPrefix("[read]"))
    }
  }

  /// The accesses that Swift checks in the function itself.
  private func directAccesses(_ symbol: String) -> [Access] {
    if let known = direct[symbol] { return known }
    guard let function = function(symbol) else { return [] }
    let made = definitions(function)
    var found: [Access] = []
    for instruction in function.blocks.flatMap(\.instructions) {
      if isChecked(instruction), let access = access(instruction, made) { found.append(access) }
      // Reading or writing through a key path is an access as well.
      if instruction.name == "keypath" {
        let isWritable = !instruction.text.hasPrefix("$KeyPath<")
        for part in instruction.text.components(separatedBy: "stored_property #").dropFirst() {
          let path = part.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
          found.append(Access(storage: .named("#" + path), isChanging: isWritable))
        }
      }
    }
    direct[symbol] = found
    return found
  }

  /// The accesses that an accessor keeps while it lends a value.
  private func loans(_ symbol: String) -> [Access] {
    guard let function = function(symbol), function.type.contains("@yields ") else { return [] }
    let made = definitions(function)
    var found: [Access] = []
    walk(function) { open, instruction in
      guard instruction.name == "yield" else { return }
      found += open
    }
    // An accessor can pass on what another one lends.
    for instruction in function.blocks.flatMap(\.instructions)
    where instruction.name == "begin_apply" {
      for callee in callees(instruction, made) where callee != symbol { found += loans(callee) }
    }
    return found
  }

  /// Visits the instructions with the accesses that are open at each.
  private func walk(
    _ function: SilFunction, lending: ((String) -> [Access])? = nil,
    _ visit: ([Access], SilInstruction) -> Void
  ) {
    let made = definitions(function)
    var before: [String: [(id: Int, access: Access)]] = [:]
    var pending = function.blocks.first.map { [$0.label] } ?? []
    if let first = pending.first { before[first] = [] }
    var seen: Set<String> = []
    while let label = pending.popLast() {
      guard seen.insert(label).inserted,
        let block = function.blocks.first(where: { $0.label == label })
      else { continue }
      var open = before[label] ?? []
      for instruction in block.instructions {
        visit(open.map(\.access), instruction)
        if isChecked(instruction), let id = instruction.results.first,
          let access = access(instruction, made)
        {
          open.append((id, access))
        }
        if ["end_access", "end_apply", "abort_apply"].contains(instruction.name),
          let id = instruction.operands.first
        {
          open.removeAll { $0.id == id }
        }
        if instruction.name == "begin_apply", let lending {
          for callee in callees(instruction, made) {
            for var access in lending(callee) {
              access.isLoan = true
              open += instruction.results.dropFirst().map { ($0, access) }
            }
          }
        }
      }
      for target in function.targets(block, in: function.blocks) where before[target] == nil {
        before[target] = open
        pending.append(target)
      }
    }
  }

  // MARK: Calls

  private func callees(_ call: SilInstruction, _ made: [Int: SilInstruction]) -> [String] {
    guard let callee = call.operands.first else { return [] }
    if let instruction = made[callee], instruction.name != "partial_apply" {
      if instruction.name == "function_ref" { return [symbol(of: instruction)] }
      if let method = silLookedUpMethod(instruction) {
        return early.implementations(method).map(\.symbol)
      }
      if instruction.name == "witness_method" {
        return early.dispatch.targets(instruction).map(\.symbol)
      }
    }
    let known = closures(callee, made)
    return known.isEmpty ? early.dispatch.targets(call).map(\.symbol) : known
  }

  /// The closure that a value is, with those that it captured.
  private func closures(_ id: Int, _ made: [Int: SilInstruction]) -> [String] {
    guard let instruction = made[root(id, made)] else { return [] }
    if instruction.name == "function_ref" { return [symbol(of: instruction)] }
    guard instruction.name == "partial_apply" else { return [] }
    return instruction.operands.flatMap { closures($0, made) }
  }

  private func isClosureType(_ type: String) -> Bool { type.contains("@callee_guaranteed ") }

  private func findSites(_ symbol: String) -> [Site] {
    if let known = sites[symbol] { return known }
    guard let function = function(symbol) else { return [] }
    let made = definitions(function)
    var found: [Site] = []
    walk(function, lending: loans) { open, instruction in
      guard ["apply", "try_apply", "begin_apply"].contains(instruction.name),
        let callee = instruction.operands.first
      else { return }
      let called = callees(instruction, made)
      let arguments = Array(instruction.operands.dropFirst())
      let types =
        instruction.text.range(of: ") : $").map {
          SilTranslator.parameterTypes(String(instruction.text[$0.upperBound...]))
        } ?? []
      let given = zip(arguments.suffix(types.count), types).filter { isClosureType($0.1) }
      let isUnknown =
        called.isEmpty || given.contains { closures($0.0, made).isEmpty }
        || arguments.contains { argument in
          made[root(argument, made)]?.name == "partial_apply"
            && capturesGivenClosure(argument, function, made)
        }
      let name =
        called.first.map(nameOf)
        ?? (made[callee] == nil ? "a closure" : "a call")
      found.append(
        Site(
          open: open, callees: called, closures: arguments.flatMap { closures($0, made) },
          runsGivenClosure: isUnknown, name: name))
    }
    sites[symbol] = found
    return found
  }

  /// Whether a closure captured one that the function got from its caller.
  private func capturesGivenClosure(
    _ id: Int, _ function: SilFunction, _ made: [Int: SilInstruction]
  ) -> Bool {
    let parameters = Dictionary(
      (function.blocks.first?.parameters ?? []).map { ($0.id, $0.type) }
    ) { first, _ in first }
    guard let instruction = made[root(id, made)], instruction.name == "partial_apply" else {
      return parameters[root(id, made)].map(isClosureType) == true
    }
    return instruction.operands.dropFirst().contains { capturesGivenClosure($0, function, made) }
  }

  private func nameOf(_ symbol: String) -> String {
    function(symbol)?.name ?? early.externalNames[symbol] ?? final.externalNames[symbol] ?? symbol
  }

  private func reach(_ symbols: [String]) -> Set<String> {
    var all: Set<String> = []
    for symbol in Set(symbols) {
      if let known = reached[symbol] {
        all.formUnion(known)
        continue
      }
      var seen: Set<String> = []
      var pending = [symbol]
      while let next = pending.popLast() {
        guard seen.insert(next).inserted, let function = function(next) else { continue }
        pending += references(function)
      }
      reached[symbol] = seen
      all.formUnion(seen)
    }
    return all
  }

  /// Whether a closure changes or reads the variable that it captured in this place, or nil.
  private func useOfBox(_ symbol: String, _ place: Int, _ within: Set<String> = []) -> Bool? {
    let key = "\(symbol) \(place)"
    if let known = boxUses[key] { return known }
    guard !within.contains(key), let function = function(symbol),
      let parameters = function.blocks.first?.parameters, parameters.indices.contains(place)
    else { return nil }
    let box = parameters[place].id
    var use = directAccesses(symbol).filter { $0.storage == .box(box) }.map(\.isChanging)
    for (closure, inner) in captures(of: box, in: function) {
      if let inside = useOfBox(closure, inner, within.union([key])) { use.append(inside) }
    }
    let result = use.isEmpty ? nil : use.contains(true)
    boxUses[key] = .some(result)
    return result
  }

  /// The closures that captured a variable, and the place of its box in each.
  private func captures(of box: Int, in function: SilFunction) -> [(symbol: String, place: Int)] {
    let made = definitions(function)
    return function.blocks.flatMap(\.instructions).flatMap { closure -> [(String, Int)] in
      guard closure.name == "partial_apply",
        let callee = closure.operands.first.flatMap({ made[$0] }),
        callee.name == "function_ref",
        let target = self.function(symbol(of: callee)), let entry = target.blocks.first
      else { return [] }
      let captured = Array(closure.operands.dropFirst())
      let first = entry.parameters.count - captured.count
      return captured.enumerated().filter { root($0.element, made) == box }
        .map { (target.symbol, first + $0.offset) }
    }
  }

  // MARK: Conflicts

  private func isUsed(_ access: Access, in symbols: Set<String>, by function: SilFunction) -> Bool {
    func overlaps(_ isChanging: Bool) -> Bool { isChanging || access.isChanging }
    if case .box(let box) = access.storage {
      return captures(of: box, in: function).contains { closure, place in
        symbols.contains(closure) && useOfBox(closure, place).map(overlaps) == true
      }
    }
    return symbols.contains { symbol in
      directAccesses(symbol).contains {
        $0.storage == access.storage && overlaps($0.isChanging)
      }
    }
  }

  private func findConflict(_ symbol: String) -> String? {
    if let known = conflicts[symbol] { return known }
    var reason: String?
    if let function = function(symbol) {
      for site in findSites(symbol) where reason == nil {
        let closures = reach(site.closures)
        let called = reach(site.callees)
        if !site.open.isEmpty {
          let all = closures.union(called)
          if let access = site.open.first(where: { isUsed($0, in: all, by: function) }) {
            reason = describe(access, function, site)
            continue
          }
        }
        guard !closures.isEmpty else { continue }
        // The called function runs the closure while it accesses something itself.
        for callee in called.sorted() {
          guard let other = self.function(callee) else { continue }
          let held = findSites(callee).filter(\.runsGivenClosure).flatMap(\.open)
          if let access = held.first(where: { access in
            if case .box = access.storage { return false }
            return isUsed(access, in: closures, by: other)
          }) {
            reason =
              "\(name(access, other)) is used by a closure that \(other.name) runs while it accesses \(name(access, other)), which Swift can stop at"
            break
          }
        }
      }
    }
    conflicts[symbol] = .some(reason)
    return reason
  }

  private func describe(_ access: Access, _ function: SilFunction, _ site: Site) -> String {
    let name = name(access, function)
    if access.isLoan {
      return "\(name) is lent by its accessor and also used directly, which Swift can stop at"
    }
    let isOwn = site.callees.contains { self.function($0)?.isLibrary == false }
    if isOwn, access.isChanging {
      return
        "\(site.name) is given \(name) by address and also uses it directly, which Swift can stop at"
    }
    let verb = access.isChanging ? "changes" : "reads"
    return "\(name) is used directly while \(site.name) \(verb) it, which Swift can stop at"
  }

  private func name(_ access: Access, _ function: SilFunction) -> String {
    switch access.storage {
    case .box(let box):
      let text = definitions(function)[box]?.text ?? ""
      return silBetween(text, "name \"", "\"") ?? "a captured variable"
    case .named(let path):
      guard path.hasPrefix("#"), let dot = path.lastIndex(of: ".") else {
        return final.globals.first { $0.symbol == path }?.name ?? path
      }
      let field = String(path[path.index(after: dot)...])
      let fields = final.nominals[String(path[..<dot].dropFirst())]?.fields.map(\.name) ?? []
      let own = String(field.dropFirst())
      return field.hasPrefix("_") && !fields.contains(field) && fields.contains(own) ? own : field
    }
  }
}
